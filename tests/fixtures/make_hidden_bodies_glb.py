"""Makes hidden_bodies.glb: an assembly as a DIDSA-CAD backend sends it with `include_hidden=true&include_hidden_bodies=true` (tests/hidden_bodies.gd).
Plate (the root): two boxes, "A" at x 0..10 and "B" at x 30..40, B hidden. Placed in it: "peg", a part whose only
body is hidden; "clip", a component hidden itself.

    python3 tests/fixtures/make_hidden_bodies_glb.py http://127.0.0.1:8000 <key> tests/fixtures/hidden_bodies.glb
"""
import json
import sys
import urllib.request

base, key, out = sys.argv[1:4]


def call(method, path, body=None):
    request = urllib.request.Request(
        base + path, method=method, data=None if body is None else json.dumps(body).encode(),
        headers={"X-API-Key": key, "Content-Type": "application/json", "X-Document-Session": "make-hidden-bodies"},
    )
    with urllib.request.urlopen(request) as answer:
        data = answer.read()
    return data if data[:4] == b"glTF" else json.loads(data or b"null")


def box(part, x, size):
    sketch = call("POST", f"/document/parts/{part}/features/sketch", {"plane": "XY"})
    points = [
        call("POST", f"/sketch/sketches/{sketch['sketch_id']}/points", {"x": px, "y": py})["id"]
        for px, py in [(x, 0), (x + size, 0), (x + size, size), (x, size)]
    ]
    for a, b in zip(points, points[1:] + points[:1]):
        call("POST", f"/sketch/sketches/{sketch['sketch_id']}/lines", {"start_point_id": a, "end_point_id": b})
    return call("POST", f"/document/parts/{part}/extrude-features", {
        "sketch_feature_id": sketch["id"], "extrude_type": "boss", "start_distance": 0.0, "end_distance": size})["id"]


def place(owner, part, occurrence, x, hidden=False):
    call("POST", f"/document/parts/{owner}/occurrences", {
        "id": occurrence, "external_ref": occurrence + ".didsa", "resolved_part_id": part, "hidden": hidden,
        "transform": {"translation": [x, 0.0, 0.0], "rotation_axis": [0.0, 0.0, 1.0], "rotation_angle_degrees": 0.0}})


call("POST", "/document/new")
plate, peg, clip = (call("POST", "/document/parts", {"name": n})["id"] for n in ("Plate", "Peg", "Clip"))
box(plate, 0.0, 10.0)
b = box(plate, 30.0, 10.0)
p = box(peg, 0.0, 4.0)
box(clip, 0.0, 4.0)
place(plate, peg, "occ_peg", 60.0)
place(plate, clip, "occ_clip", 80.0, hidden=True)
call("PATCH", f"/document/parts/{plate}/visibility", {"feature_ids": [b], "hidden": True})
call("PATCH", f"/document/parts/{peg}/visibility", {"feature_ids": [p], "hidden": True})
open(out, "wb").write(call("GET", f"/document/parts/{plate}/assembly-mesh.glb?quality=0.5&include_hidden=true&include_hidden_bodies=true"))
