<#
.SYNOPSIS
Smoke-tests a Godot 4 multiplayer project by running one headless host and N headless clients.

.DESCRIPTION
Starts the host, then the clients, and watches their output. The run passes when every
instance has printed the pass marker, and fails when any instance prints the fail marker,
exits early, or the timeout is reached. All instances are stopped at the end.

Exit code is 0 on pass and 1 on fail, so it can gate a CI job.

.PARAMETER Project
Folder that contains project.godot.

.PARAMETER Godot
Path to the Godot 4 executable. Defaults to the GODOT environment variable.

.PARAMETER Clients
Number of client instances to start. Default 1.

.PARAMETER HostArgs
User arguments passed to the host after "--". "{clients}" is replaced by the client count.

.PARAMETER ClientArgs
User arguments passed to each client after "--". "{index}" is replaced by the client number (1-based).

.PARAMETER PassPattern
Regex that marks an instance as passed. Default "SMOKE_PASS".

.PARAMETER FailPattern
Regex that fails the whole run as soon as any instance prints it. Default "SMOKE_FAIL|SCRIPT ERROR".

.PARAMETER TimeoutSec
Seconds to wait for every instance to pass. Default 30.

.PARAMETER ClientDelayMs
Delay between starting the host and starting the clients. Default 1000.

.PARAMETER LogDir
Where to write the per-instance logs. Defaults to a new folder in the temp directory.

.EXAMPLE
.\mp-smoke.ps1 -Project .\example -Godot C:\Godot\godot.exe -Clients 2
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)] [string] $Project,
    [string] $Godot = $env:GODOT,
    [int] $Clients = 1,
    [string] $HostArgs = '--host --expect={clients}',
    [string] $ClientArgs = '--join',
    [string] $PassPattern = 'SMOKE_PASS',
    [string] $FailPattern = 'SMOKE_FAIL|SCRIPT ERROR',
    [int] $TimeoutSec = 30,
    [int] $ClientDelayMs = 1000,
    [string] $LogDir
)

$ErrorActionPreference = 'Stop'

if (-not $Godot) {
    throw 'Godot executable not set. Pass -Godot or set the GODOT environment variable.'
}
if (-not (Test-Path -LiteralPath $Godot -PathType Leaf)) {
    throw "Godot executable not found: $Godot"
}
if (-not (Test-Path -LiteralPath (Join-Path $Project 'project.godot') -PathType Leaf)) {
    throw "No project.godot in: $Project"
}
if ($Clients -lt 1) {
    throw '-Clients must be at least 1.'
}

$projectPath = (Resolve-Path -LiteralPath $Project).Path.TrimEnd('\')
if (-not $LogDir) {
    $LogDir = Join-Path ([IO.Path]::GetTempPath()) ('mp-smoke-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
}
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
$LogDir = (Resolve-Path -LiteralPath $LogDir).Path

function Start-SmokeInstance {
    param([string] $Name, [string] $UserArgs)

    $outPath = Join-Path $LogDir "$Name.out.log"
    $errPath = Join-Path $LogDir "$Name.err.log"
    $argLine = "--headless --path `"$projectPath`" -- $UserArgs"
    $process = Start-Process -FilePath $Godot -ArgumentList $argLine -PassThru -WindowStyle Hidden `
        -RedirectStandardOutput $outPath -RedirectStandardError $errPath
    # Touching Handle makes ExitCode readable after the process ends.
    $null = $process.Handle

    [pscustomobject]@{
        Name    = $Name
        Process = $process
        Logs    = @(
            [pscustomobject]@{ Path = $outPath; Offset = [long]0 },
            [pscustomobject]@{ Path = $errPath; Offset = [long]0 }
        )
        Passed  = $false
    }
}

# Returns the lines appended to a log since the last call. Half-written lines wait for
# the next call unless -Flush is set.
function Read-NewLogLines {
    param($Log, [switch] $Flush)

    if (-not (Test-Path -LiteralPath $Log.Path)) { return @() }
    $stream = [IO.File]::Open($Log.Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    try {
        $pending = $stream.Length - $Log.Offset
        if ($pending -le 0) { return @() }
        $buffer = New-Object byte[] $pending
        $null = $stream.Seek($Log.Offset, [IO.SeekOrigin]::Begin)
        $read = $stream.Read($buffer, 0, $pending)
    }
    finally {
        $stream.Dispose()
    }

    $take = $read
    if (-not $Flush) {
        $take = [Array]::LastIndexOf($buffer, [byte]10, $read - 1) + 1
    }
    if ($take -le 0) { return @() }
    $Log.Offset += $take
    $text = [Text.Encoding]::UTF8.GetString($buffer, 0, $take)
    return @($text -split "`r?`n" | Where-Object { $_ -ne '' })
}

# Prints new output of one instance and returns 'fail' when the fail marker shows up.
function Update-SmokeInstance {
    param($Instance, [switch] $Flush)

    $result = 'ok'
    foreach ($log in $Instance.Logs) {
        foreach ($line in (Read-NewLogLines -Log $log -Flush:$Flush)) {
            Write-Host "[$($Instance.Name)] $line"
            if ($line -match $FailPattern) { $result = 'fail' }
            elseif ($line -match $PassPattern) { $Instance.Passed = $true }
        }
    }
    return $result
}

$instances = @()
$failure = $null
$stopwatch = [Diagnostics.Stopwatch]::StartNew()

try {
    $instances += Start-SmokeInstance -Name 'host' -UserArgs ($HostArgs.Replace('{clients}', "$Clients"))
    Start-Sleep -Milliseconds $ClientDelayMs
    for ($i = 1; $i -le $Clients; $i++) {
        $instances += Start-SmokeInstance -Name "client$i" -UserArgs ($ClientArgs.Replace('{index}', "$i"))
    }

    while (-not $failure) {
        foreach ($instance in $instances) {
            $exited = $instance.Process.HasExited
            if ((Update-SmokeInstance -Instance $instance -Flush:$exited) -eq 'fail') {
                $failure = "$($instance.Name) printed the fail marker"
                break
            }
            if ($exited -and -not $instance.Passed) {
                $failure = "$($instance.Name) exited with code $($instance.Process.ExitCode) before printing the pass marker"
                break
            }
        }
        if ($failure) { break }
        if (@($instances | Where-Object { -not $_.Passed }).Count -eq 0) { break }
        if ($stopwatch.Elapsed.TotalSeconds -ge $TimeoutSec) {
            $waiting = @($instances | Where-Object { -not $_.Passed } | ForEach-Object { $_.Name }) -join ', '
            $failure = "timed out after $TimeoutSec s waiting for: $waiting"
            break
        }
        Start-Sleep -Milliseconds 200
    }
}
finally {
    foreach ($instance in $instances) {
        if (-not $instance.Process.HasExited) {
            try { $instance.Process.Kill() } catch { }
        }
    }
}

$seconds = [Math]::Round($stopwatch.Elapsed.TotalSeconds, 1)
if ($failure) {
    Write-Host "FAIL: $failure ($seconds s). Logs: $LogDir"
    exit 1
}
Write-Host "PASS: host and $Clients client(s) printed the pass marker ($seconds s). Logs: $LogDir"
exit 0
