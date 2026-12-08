# godot-mp-smoke

A small PowerShell runner that smoke-tests a Godot 4 multiplayer project: it starts one
headless host and N headless clients of the same project, watches their output, and exits
0 only if every instance prints a pass marker.

It is meant for the question "does a client still connect and talk to the host after this
change?", answered in a couple of seconds from a terminal or a CI job, without opening
several editor windows.

## Requirements

- Windows PowerShell 5.1 or PowerShell 7
- A Godot 4 executable (tested with 4.7.2)

## Try it

```powershell
.\mp-smoke.ps1 -Project .\example -Godot "C:\path\to\godot.exe" -Clients 2
```

```
[host] host listening on port 24565, expecting 2 client(s)
[host] peer 1964903852 connected
[host] peer 1580461472 connected
[host] SMOKE_PASS host heard from 2 client(s)
[client1] SMOKE_PASS client 1964903852 answered the host
[client2] SMOKE_PASS client 1580461472 answered the host
PASS: host and 2 client(s) printed the pass marker (1.5 s).
```

Instead of `-Godot` you can set the `GODOT` environment variable.

## Using it with your project

The runner knows nothing about your game. Your project has to:

1. Read its role from the user arguments (`OS.get_cmdline_user_args()`), for example
   `--host` and `--join`.
2. Print `SMOKE_PASS` once its part of the check is done, on the host and on each client.
3. Optionally print `SMOKE_FAIL <reason>` to fail the run right away.

[`example/main.gd`](example/main.gd) is a complete ENet version of this in about 70 lines.

Each instance is started as:

```
godot --headless --path <project> -- <HostArgs or ClientArgs>
```

## Options

| Parameter | Default | Meaning |
| --- | --- | --- |
| `-Project` | required | Folder that contains `project.godot` |
| `-Godot` | `$env:GODOT` | Godot 4 executable |
| `-Clients` | `1` | Number of clients |
| `-HostArgs` | `--host --expect={clients}` | User arguments for the host; `{clients}` becomes the client count |
| `-ClientArgs` | `--join` | User arguments for each client; `{index}` becomes the client number |
| `-PassPattern` | `SMOKE_PASS` | Regex that marks an instance as passed |
| `-FailPattern` | `SMOKE_FAIL\|SCRIPT ERROR` | Regex that fails the run immediately |
| `-TimeoutSec` | `30` | Time allowed for every instance to pass |
| `-ClientDelayMs` | `1000` | Wait between starting the host and the clients |
| `-LogDir` | new temp folder | Where the per-instance logs are written |

The run fails when an instance prints the fail pattern, when an instance exits before
passing, or when the timeout is reached. All instances are stopped at the end either way.

## Notes

- Output is read from the instances' stdout and stderr. Editor and debug builds flush on
  every print; for release export templates enable
  `application/run/flush_stdout_on_print` in the project settings, as the example does.
- New `class_name` scripts are not visible to a plain run until the project has been
  imported once: `godot --headless --path <project> --import`.
- Windows only for now, because the runner is a PowerShell script that starts `.exe`
  instances. It has not been tested on Linux or macOS.

## License

MIT
