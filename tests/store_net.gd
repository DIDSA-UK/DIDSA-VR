extends RefCounted
## H4: a small network for the tests: which fake store (tests/fake_project_store.gd) answers at which address, and which server says what at its /health. It is the transport of
## the cloud manager (`request`) and stands in for main.gd's `_ask_health` (`health`), so one store can be reached at two addresses, be switched off at one of them, or be
## replaced by another. Every request is kept with its address and key.

const Extras := preload("res://scripts/landing/server_extras.gd")

var stores := {} ## address -> fake store
var servers := {} ## address -> {key, services}
var down := {} ## address -> true: does not answer
var asked: Array = [] ## [{url, address, key, method}]
var swap_after: Array = [] ## [part of a url, address, fake store]: from the first answer to such a request on, that store answers at that address
var fail_after: Array = [] ## [part of a url, part of another, status]: after the first answer to the one, the next request to the other is answered with that status
var slow := 0 ## how many frames each answer takes


func _store_at(url: String) -> String:
	for address in stores:
		if url == address or url.begins_with(address + "/"):
			return address
	return ""


func request(method: String, url: String, headers: Dictionary, body: PackedByteArray) -> Dictionary:
	for i in slow:
		await Engine.get_main_loop().process_frame
	var address := _store_at(url)
	asked.append({"url": url, "address": address, "key": str(headers.get("X-API-Key", "")), "method": method})
	if address == "" or down.has(address):
		return {"status": 0, "headers": {}, "body": PackedByteArray(), "unreachable": true, "error": "nothing there"}
	var answer: Dictionary = stores[address].request(method, "http://fake" + url.substr(address.length()), headers, body)
	if not swap_after.is_empty() and swap_after[0] in url:
		stores[swap_after[1]] = swap_after[2]
		swap_after = []
	if not fail_after.is_empty() and fail_after[0] in url:
		stores[address].fail_next(fail_after[1], fail_after[2])
		fail_after = []
	return answer


func health(url: String, key: String) -> Dictionary:
	if servers.has(url):
		for i in slow:
			await Engine.get_main_loop().process_frame
		asked.append({"url": url, "address": url, "key": key, "method": "GET"})
		if down.has(url):
			return {"ok": false, "code": 0}
		if key != servers[url]["key"]:
			return {"ok": false, "code": 401}
		return {"ok": true, "code": 200, "health": Extras.health_of({"status": "ok", "services": servers[url]["services"]})}
	var answer: Dictionary = await request("GET", url + "/health", {"X-API-Key": key}, PackedByteArray())
	var ok := int(answer["status"]) == 200
	return {"ok": ok, "code": int(answer["status"]), "health": Extras.health_of(answer["body"]) if ok else {}}


func asked_at(address: String) -> Array:
	return asked.filter(func(q: Dictionary) -> bool: return q["address"] == address)


func writes() -> Array:
	return asked.filter(func(q: Dictionary) -> bool: return q["method"] in ["PUT", "POST", "DELETE"])
