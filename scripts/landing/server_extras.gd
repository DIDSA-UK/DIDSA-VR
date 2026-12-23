extends RefCounted
## How the headset finds a server's extras (the project store, the session hub, the browser relay) from one address and one key. The rules are DIDSA-CAD's
## docs/slicer-worker-briefs.md, "How an app finds the extras" (DIDSA CAD follows the same ones; docs/one-server-scope.md there), and docs/servers.md here.
## Pure static functions: no nodes, no network. What is saved always wins: nothing here replaces an address or a key, the callers only fill an empty one.

const ServerAddress := preload("res://scripts/landing/server_address.gd")

const KINDS: Array[String] = ["store", "hub", "relay"]
const SERVICE_NAMES := {"store": "store", "hub": "sessions", "relay": "browser"} ## the name in /health's `services`
const WHOLE_ADDRESS_FIELDS := {"store": "project_store", "hub": "session_hub"} ## the older /health fields, complete addresses: for a server that lists no path (offered())
const URL_FIELDS := {"store": "store_url", "hub": "hub_url", "relay": "relay_url"} ## in servers.cfg (and on main.gd)
const KEY_FIELDS := {"store": "store_key", "hub": "hub_key", "relay": "relay_api_key"}
const LABELS := {"store": "Storage", "hub": "Live sessions", "relay": "VR browser"}

static var _PATH := RegEx.create_from_string("\\A/[A-Za-z0-9_-]+\\z") ## the only paths a server may name
static var _ID := RegEx.create_from_string("\\A[A-Za-z0-9_-]{8,128}\\z")
static var _AUTHORITY := RegEx.create_from_string("\\A(\\[[0-9A-Fa-f:.]+\\]|[A-Za-z0-9._-]+)(?::([0-9]{1,5}))?\\z") ## host[:port], nothing that could be read two ways


static func health_of(body: Variant) -> Dictionary:
	## What matters in a /health answer (parsed JSON, or its text): {services: {name: path} or null, project_store: String, session_hub: String}, and from a project
	## store's own /health which one it is: {store_id, instance}, "" when it does not say (an older store) or says something odd.
	## `services` is null for a server that does not say (an older one). Anything that is not text, and any path that is not `/name`, is ignored.
	var data: Variant = body
	if data is PackedByteArray:
		data = (data as PackedByteArray).get_string_from_utf8()
	if data is String:
		var json := JSON.new()
		data = json.data if data != "" and json.parse(data) == OK else null
	var out := {"services": null, "project_store": "", "session_hub": "", "store_id": "", "instance": ""}
	if not data is Dictionary:
		return out
	for field in ["project_store", "session_hub"]:
		var value = (data as Dictionary).get(field, "")
		out[field] = str(value).strip_edges() if value is String else ""
	for field in ["store_id", "instance"]:
		var value = (data as Dictionary).get(field)
		if value is String and _ID.search(value) != null:
			out[field] = value
	var services = (data as Dictionary).get("services")
	if services is Dictionary:
		var named := {}
		for name in SERVICE_NAMES.values():
			var path = (services as Dictionary).get(name)
			if path is String and _PATH.search(path) != null:
				named[name] = path
		out["services"] = named
	return out


static func origin(url: String) -> Dictionary:
	## {scheme, host, port} of an address, with ws read as http and wss as https and the default port filled in; {} when it is not plainly one (a user
	## name, a space, anything odd in the host part), so that it can never be taken for the server's own.
	var text := url.strip_edges()
	var at := text.find("://")
	if at == -1:
		return {}
	var scheme := text.substr(0, at).to_lower()
	scheme = {"http": "http", "https": "https", "ws": "http", "wss": "https"}.get(scheme, "")
	if scheme == "":
		return {}
	var found := _AUTHORITY.search(text.substr(at + 3).get_slice("/", 0))
	if found == null:
		return {}
	var port := 443 if scheme == "https" else 80
	if found.get_string(2) != "":
		port = int(found.get_string(2))
		if port < 1 or port > 65535:
			return {}
	return {"scheme": scheme, "host": found.get_string(1).to_lower(), "port": port}


static func same_origin(server_url: String, extra_url: String) -> bool:
	## The same scheme, host and port: the only place the server's own key may be sent.
	var server := origin(server_url)
	var extra := origin(extra_url)
	return not server.is_empty() and server == extra


static func key_for(server_url: String, server_key: String, extra_url: String, own_key: String) -> String:
	## The key to use with an extra: its own if one is saved, else the server's, but only at the server's own origin. "" when neither applies.
	if own_key.strip_edges() != "":
		return own_key.strip_edges()
	if extra_url.strip_edges() != "" and same_origin(server_url, extra_url):
		return server_key.strip_edges()
	return ""


static func own_key_to_save(server_url: String, server_key: String, extra_url: String, key: String) -> String:
	## The key to save as an extra's own: "" when it is the server's key and would be used there anyway. Saved, it would stay behind when the server's key changes.
	## With no address yet it is kept: the extra may turn out to be elsewhere, where the server's key is never sent by itself.
	var typed := key.strip_edges()
	return "" if typed == server_key.strip_edges() and same_origin(server_url, extra_url) else typed


static func offered(kind: String, server_url: String, health: Dictionary, allow_loopback: bool = false) -> String:
	## Where the server says this extra is, or "" when it does not: the path in `services` added to the server's address (ws:// or wss:// for the hub and the
	## relay), because the server's key opens it there. The complete address in an older field only when the server lists no path, or when it is at the server's
	## own scheme, host and port too; it is refused like a typed one unless it is on the server itself.
	var own := own_address(kind, server_url, health)
	var whole := str(health.get(WHOLE_ADDRESS_FIELDS.get(kind, ""), ""))
	if whole != "":
		var clean := _whole_address(kind, server_url, whole, allow_loopback)
		if clean != "" and (own == "" or same_origin(server_url, clean)):
			return clean
	return own


static func own_address(kind: String, server_url: String, health: Dictionary) -> String:
	## The extra at the server's own address (the path in `services` added to it), or "" when the server does not list it there.
	var services = health.get("services")
	if not services is Dictionary or not (services as Dictionary).has(SERVICE_NAMES[kind]):
		return ""
	var base := ServerAddress.normalise(server_url)
	if origin(base).is_empty() or "?" in base or "#" in base:
		return ""
	var address: String = base + str((services as Dictionary)[SERVICE_NAMES[kind]])
	return address if kind == "store" else as_ws(address)


static func _whole_address(kind: String, server_url: String, raw: String, allow_loopback: bool) -> String:
	var url := ServerAddress.normalise(raw)
	var lower := url.to_lower()
	var http := lower.begins_with("http://") or lower.begins_with("https://")
	if not http and (kind == "store" or not (lower.begins_with("ws://") or lower.begins_with("wss://"))):
		return ""
	if kind != "store":
		url = as_ws(url)
		if url.to_lower().ends_with("/ws"):
			url = url.substr(0, url.length() - 3)
	if same_origin(server_url, url):
		return url
	var checked := ServerAddress.check(url) if kind == "store" else ServerAddress.check_relay(url)
	if checked["level"] != ServerAddress.Level.REFUSED or (allow_loopback and ServerAddress.is_loopback(str(checked["host"]))):
		return url
	return ""


static func as_ws(url: String) -> String:
	var lower := url.to_lower()
	if lower.begins_with("https://"):
		return "wss://" + url.substr(8)
	if lower.begins_with("http://"):
		return "ws://" + url.substr(7)
	return url


static func as_http(url: String) -> String:
	## The http(s):// form of a hub's or relay's address: what its /health is asked at.
	var lower := url.to_lower()
	if lower.begins_with("wss://"):
		return "https://" + url.substr(6)
	if lower.begins_with("ws://"):
		return "http://" + url.substr(5)
	return url


static func status_words(server_url: String, health: Dictionary, addresses: Dictionary, keys: Dictionary, refused: Dictionary = {}, not_allowed: Dictionary = {}, asked: Dictionary = {}) -> String:
	## The line beside a server: "Storage on, Live sessions on, VR browser off on this server". `addresses` and `keys` are by kind (saved, or found and
	## usable); `refused` marks an extra that answered 401, `not_allowed` one whose address the rules refuse, `asked` one that is found but not used yet, with the words for why. An older server (no `services`) says
	## nothing about what it does not have.
	var services = health.get("services")
	var bits: PackedStringArray = []
	for kind in KINDS:
		var url := str(addresses.get(kind, ""))
		var label: String = LABELS[kind]
		var listed: bool = services is Dictionary and (services as Dictionary).has(SERVICE_NAMES[kind])
		if url != "":
			if not_allowed.has(kind):
				bits.append("%s address not allowed" % label)
			elif services is Dictionary and not listed and same_origin(server_url, url) and url.ends_with("/" + str(SERVICE_NAMES[kind])):
				bits.append("%s off on this server" % label)
			elif refused.has(kind) or key_for(server_url, "server", url, str(keys.get(kind, ""))) == "":
				bits.append("%s needs its own key" % label)
			else:
				bits.append("%s on" % label)
		elif asked.has(kind):
			bits.append("%s %s" % [label, asked[kind]])
		elif offered(kind, server_url, health) != "":
			bits.append("%s needs its own key" % label)
		elif services is Dictionary:
			bits.append("%s off on this server" % label)
	return ", ".join(bits)
