extends Node
## Minimal ENet project for mp-smoke: the host pings every client that connects,
## each client answers, and both sides print SMOKE_PASS when their part is done.
##
## User arguments (after "--"):
##   --host [--expect=N] [--port=P]
##   --join [--address=A] [--port=P]

const DEFAULT_PORT := 24565

var _expected := 1
var _pongs := 0


func _ready() -> void:
	var args := _parse_user_args()
	var port := int(args.get("port", DEFAULT_PORT))
	var peer := ENetMultiplayerPeer.new()

	if args.has("host"):
		_expected = int(args.get("expect", 1))
		var error := peer.create_server(port)
		if error != OK:
			_fail("create_server on port %d: %s" % [port, error_string(error)])
			return
		multiplayer.multiplayer_peer = peer
		multiplayer.peer_connected.connect(_on_peer_connected)
		print("host listening on port %d, expecting %d client(s)" % [port, _expected])
	elif args.has("join"):
		var address := str(args.get("address", "127.0.0.1"))
		var error := peer.create_client(address, port)
		if error != OK:
			_fail("create_client to %s:%d: %s" % [address, port, error_string(error)])
			return
		multiplayer.multiplayer_peer = peer
		multiplayer.connection_failed.connect(_fail.bind("could not connect to %s:%d" % [address, port]))
		print("client connecting to %s:%d" % [address, port])
	else:
		_fail("pass --host or --join after --")


func _on_peer_connected(id: int) -> void:
	print("peer %d connected" % id)
	ping.rpc_id(id)


@rpc("authority", "call_remote", "reliable")
func ping() -> void:
	pong.rpc_id(1)
	print("SMOKE_PASS client %d answered the host" % multiplayer.get_unique_id())


@rpc("any_peer", "call_remote", "reliable")
func pong() -> void:
	_pongs += 1
	print("pong from peer %d (%d/%d)" % [multiplayer.get_remote_sender_id(), _pongs, _expected])
	if _pongs == _expected:
		print("SMOKE_PASS host heard from %d client(s)" % _pongs)


func _parse_user_args() -> Dictionary:
	var parsed := {}
	for argument in OS.get_cmdline_user_args():
		var pair := argument.trim_prefix("--").split("=", true, 1)
		parsed[pair[0]] = pair[1] if pair.size() > 1 else ""
	return parsed


func _fail(message: String) -> void:
	print("SMOKE_FAIL " + message)
	get_tree().quit(1)
