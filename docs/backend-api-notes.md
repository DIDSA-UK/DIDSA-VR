# Backend API notes (for the VR client)

Working notes from reading `DIDSA-CAD`'s backend source directly
(`github.com/DIDSA-UK/DIDSA-CAD`, `main` branch) while building this client.
Treat this as a starting map, not gospel — re-read the actual source
(paths given below) before relying on anything here for new work, especially
the parts marked unverified.

## Base URL and routing

All endpoints used so far live under the `/document` prefix:
`backend/app/document/router.py`:
```python
router = APIRouter(prefix="/document", tags=["document"], dependencies=[Depends(bind_session_id)])
```
So the real path is `{backend_url}/document/parts/...`, not `{backend_url}/parts/...`.

## Sessions

The backend is stateless per `X-Document-Session` header — an in-memory
`Document` store per session id (`backend/app/document/store.py`). With no
header sent, requests land in a fixed default session:
`backend/app/session_context.py`:
```python
DEFAULT_SESSION_ID = "default"
```
This client sends no `X-Document-Session` header on any call, so import and
mesh-fetch both land in `"default"` — consistent with each other, but a
*different* session than whatever the Flutter app is using if it's open at
the same time (it sets its own session id per launch).

## Native format (`.didsa` / `.DIDSAprt`)

One file = one `Part` (`id`, `name`, `features`, `occurrences`, `mates`,
`component_patterns`, ...). Export/import logic:
`backend/app/document/native_format.py` (`export_native()` /
`import_native()`). Exported JSON shape:
```json
{
  "schema_version": 2,
  "document": {
    "id": "...",
    "root_part_id": "...",
    "parts": [
      {"id": "...", "occurrences": [{"resolved_part_id": "...", "external_ref": null}], "...": "..."}
    ]
  },
  "sketches": [...]
}
```
`POST /document/import/native` does a full-replace import of this payload
into the current session's Document store. `document.root_part_id` is the
part id to then fetch a mesh for — no separate lookup needed.

**Units: millimetres.** Confirmed via `backend/app/document/models.py`'s
`Mate` docstring ("`value` is the distance (mm)"). No unit conversion
happens anywhere before glTF export (checked `mesh_export.py` / `mesh_data.py`
for conversion code — there is none). A raw glTF coordinate is 1 metre by
spec, so **the VR client must scale the loaded scene by 0.001** or everything
renders ~1000x too large. See `main.gd`'s `spawn_scale`.

**Up-axis: Y-up, matching glTF and Godot — no correction needed.**
`mesh_export.py` writes vertices straight through, `(x, y, z) -> (x, y, z)`,
with no axis remap of any kind — so whatever "up" means in the backend's own
native coordinate system is exactly what a client sees. Confirmed from
DIDSA-CAD's own history (`docs/status.md` there, 2026-07-08 entries): "this
app's camera and backend both already use Y-up, matching glTF's spec" — the
mirroring bug investigated that day turned out to be a specific *imported*
file (from Blender) that itself wasn't correctly Y-up internally, not a
backend/glTF mismatch. Practical effect for this client: any future "standard
views" (front/top/right) can just use Godot's own Y-up axes directly against
a loaded assembly-mesh.glb — no axis-swap step needed first.

## Add a component to the live session (without a full-replace import)

```
POST /document/parts/{root_part_id}/add-component
```
(`backend/app/document/router.py`'s `add_component`, logic in the new
`backend/app/document/add_component.py`)

Built this session to close the gap `docs/status.md`'s "Real-headset testing
round 2" flagged as blocking Mates testing: `POST /import/native` is a
**full replace** — there was no way, once a file was loaded, to open a
*different* file or add a second Part to the one already loaded, so there
was nothing with real placed Occurrences to mate against beyond whatever
single file happened to load at startup. This endpoint is the backend port
of the Flutter client's own `client/lib/assembly/add_component.dart::
mergeComponentIntoDocument` — same merge semantics, same "first Occurrence
gets `fixed=true`" grounding rule — so both clients behave identically, but
callable directly against the live session instead of requiring a client
that can run that Dart code.

Request body:
```json
{
  "component": { "schema_version": 2, "document": {"id": "...", "parts": [...]}, "sketches": [...] },
  "occurrence_id": null,
  "external_ref": null,
  "name_override": null
}
```
`component` is another native file's own already-`export_native`-shaped
payload (read a local file, same as any other native load — this backend
still has no filesystem access of its own, decision #6 in DIDSA-CAD's
`docs/assembly-scope.md` unchanged). `occurrence_id` is optional — leave it
out and the backend mints one (a plain `uuid4`), handed back in the
response so the caller can address the new Occurrence right away (e.g. to
give it a first Mate). Response:
```json
{"document_id": "...", "part_ids": ["...", "..."], "occurrence_id": "..."}
```
404s if `root_part_id` isn't a Part in the current session; 422s for a
schema-version mismatch, an empty/malformed component file, or inserting a
Part into itself.

**What this does and doesn't solve.** This only merges an already-fetched
payload into the *current session's* in-memory Document — it never touches
a filesystem or resolves a path itself. It does **not** implement the
still-unscoped "shared network storage + server-side assembly composition"
item in DIDSA-CAD's `docs/roadmap.md` ("Other open items") — that's a
bigger, separate architecture question (a mounted network share, which
supersedes `docs/assembly-scope.md` decisions #4/#6) this endpoint
deliberately sidesteps. What it *does* give this client: a real, in-VR way
to open a second file and place it as a component of whatever's already
loaded — this client's `main.gd::open_native_file()` (full-replace open of
an arbitrary native file at runtime, not just the one `native_file_path`
started with) and `main.gd::add_component_file()` (this endpoint) are the
two new entry points, both exposed from the wrist tablet's Files tab.

## Assembly mesh (the endpoint this client actually renders)

```
GET /document/parts/{part_id}/assembly-mesh.glb
```
(`backend/app/document/router.py` ~line 8958, encoder in
`backend/app/document/mesh_export.py::encode_assembly_glb`)

- Binary glTF (`.glb`), node-instanced: one mesh per unique `(part_id, resolved
  appearance)`, one node per placed instance with quaternion rotation (reuses
  `assembly_solver._quaternion_from_axis_angle`).
- **Sketch lines** (`?include_sketches=true`; `glb.sketches` in `/health`'s `api_features`; an older server ignores it): the file's own top-level
  `extras.sketches: {part_id: [{feature_id, is_3d, hidden, lines: [[x1,y1,z1, ...], ...]}]}`, mm in the part's frame, and `extras.part_id` on every
  node of such a part. A part without a body is a node without a mesh. `hidden` = saved hidden, or used by a feature. No key when nothing is drawn.
- **Appearance (DIDSA-CAD `docs/appearance-tool-scope.md` V1, branch
  `claude/appearance-and-scenes`):** each instance's material is its resolved
  appearance (`material_for_appearance`: base colour + opacity, metallic,
  roughness, emission with `KHR_materials_emissive_strength`; opacity < 1 is
  `alphaMode: BLEND`, which Godot imports as alpha with a depth pre-pass).
  Colours are written LINEAR (converted from the picked sRGB hex), so Godot's
  importer shows the hex as picked. `material.extras.appearance` lists only the
  fields that were set. A part whose bodies or faces look different is split
  into **one primitive per look**, each with an index accessor into the shared
  position / normal accessors and its own triangles' `face_ids` / `body_ids`
  (topology on the first primitive only): `mesh_identity.gd` joins them in
  surface order, which is `get_faces()` and the trimesh collider's order
  (`tests/appearance_glb.gd` checks it on a real backend glb).
- Every node's `extras` also carries `instance_path`: the full occurrence path
  from the requested Part (`outer/inner/leaf`, a pattern copy's
  `<source>#pattern:<pattern id>:<index>` segment included; `""` = the root's own
  content). `group_index.gd` places pattern copies with it.
- **The node list is flat**: one top-level node per placed instance, sub-assemblies
  included, each at its pose in the requested Part's frame (mm). A Part with no
  geometry of its own (a sub-assembly) is a mesh-less node, which Godot imports as
  a plain `Node3D`; `mesh_identity.gd` tags it with `instance_path` too, and
  `scenes_tool.gd` poses it (`tests/e2e_scenes.gd` checks the order and poses on
  a real backend glb).
- Hidden instances omitted by default; `?include_hidden=true` to include them, with `extras.hidden: true` on the node (VR asks for them since 2026-12-22).
- **Hidden bodies** (a part's saved `hidden_feature_ids`, and the query's) are left out of the mesh; `?include_hidden_bodies=true` (DIDSA-CAD 2026-12-22) keeps
  them and names them in the first primitive's `extras.hidden_body_ids`. An older backend ignores the parameter and leaves them out. `scripts/hidden_bodies.gd`.
- `PATCH /parts/{id}/visibility` `{feature_ids, hidden}` is Hide / Show: saved with the part. The flat app also hides one body of several (`body_ids`; `hidden_body_ids` in the answers and the file, `visibility.bodies` in `api_features`); Hide or Show of the feature clears that. The design table sends each change the user makes (not the load rule's).
- `?quality=0..1` and `?tier=coarse|full` control tessellation density.
- Accessors are unindexed — vertex welding is deliberately deferred
  server-side, so don't expect shared vertices across triangles.
- Built and merged in PR #250; real on-headset payload size for a genuine
  parametric assembly (not a pre-tessellated import) hasn't been measured yet
  — only estimated on the older JSON endpoint (see vision brief).

**Milestone 4 addition (DIDSA-CAD PR #257, merged): occurrence/face identity
as glTF `extras`.** Needed so a client-side raycast hit can be turned into a
real Mate/Measure reference — see `mesh_identity.gd` in this client and that
PR's own commit message for the full reasoning. Per node:
```json
"extras": {"owner_part_id": "...", "occurrence_id": "..."}
```
`occurrence_id: ""` means "this is `owner_part_id`'s own top-level content,
not a placed Occurrence" (root content, or a pattern-derived copy — matches
`MeasureEntityRefSchema.occurrence_id`'s own convention). Per mesh primitive,
parallel to its (unindexed) triangle list:
```json
"extras": {"face_ids": [0, 0, 1, 1, ...], "body_ids": ["<uuid>", "<uuid>", ...]}
```
`(body_ids[i], face_ids[i])` for triangle `i` is a real
`SubShapeRef{body_id, shape_type: "face", index}` (see "Mates" below) — note
glTF JSON round-trips every number as float, so cast `face_ids[i]` back to
`int` before sending it anywhere (`mesh_identity.gd` does this once, at tag
time). **This client's own ray hits correctly resolve to the right face for
geometry that came through `GLTFDocument`'s real import** (confirmed against
real OCCT tessellation) — but Godot's own `PrimitiveMesh` generators (e.g.
`BoxMesh`) use the *opposite* triangle winding, so don't use one as a
stand-in for testing per-triangle face identity; build a real (or
real-shaped) glb instead, as `tests/mesh_identity.gd` does.

**Edge / vertex topology (DIDSA-CAD, with the Measure edge/vertex pick).** The
same primitive's `extras` also carries `"topology"` (default on;
`?topology=false` leaves it out), keyed by `body_id`:
```json
"topology": {"<body_id>": {
  "edges":      [{"i": 3, "k": "circle", "s": [x1,y1,z1, x2,y2,z2, ...]}, ...],
  "vertices":   [{"i": 0, "p": [x, y, z]}, ...],
  "face_edges": [[3, 4, 7, 8], ...],
  "face_kinds": ["plane", "cylinder", "other", ...]
}}
```
`edges[].s` is the edge's polyline as consecutive start/end point pairs and
`vertices[].p` a point, both in the Part's own frame (the same frame as the
triangles, mm); `face_edges[face_id]` lists the edge `i`s on that face's
boundary. **`i` is the raw `SubShapeRef.index`** (the 0-based
`TopTools_IndexedMapOfShape` position `resolve_subshape_from_bodies` uses),
NOT the dense id the flat app's own mesh response draws with: they differ past
any degenerate edge (a sphere pole, a cone apex), so it can be sent straight
back as `{"body_id", "shape_type": "edge"|"vertex", "index": i}`.
`edges[].k` is `"line"` / `"circle"` / `"other"` and `face_kinds[face_id]` is
`"plane"` / `"cylinder"` / `"other"`: exactly what a mate can use
(`assembly_solver._resolve_local_geometry`: a plane's normal, a cylinder's axis,
a straight or circular edge's axis, a vertex's point), so the Mates tool only
offers those. `mesh_identity.gd` converts it once at tag time; `topology_pick.gd` picks from it.

## Mates — a real client to a real, pre-existing API

```
GET    /document/parts/{part_id}/mates
POST   /document/parts/{part_id}/mates
PATCH  /document/parts/{part_id}/mates/{mate_id}
DELETE /document/parts/{part_id}/mates/{mate_id}
POST   /document/parts/{part_id}/occurrences/{occurrence_id}/solve
POST   /document/parts/{part_id}/occurrences/{occurrence_id}/mate-motion
```
(`backend/app/document/router.py`, `create_mate`/`list_mates`/`update_mate`/
`delete_mate`/`solve_for_occurrence`/`mate_motion`; schemas in `schemas.py`:
`MateCreate`/`MateResponse`/`MateUpdate`.)

`part_id` here is the **owning** Part — whichever Part's own `.occurrences`
list contains both referenced Occurrences, not necessarily the loaded
assembly's root (a sub-assembly can own its own Mates). A Mate can only
reference a **top-level** Occurrence of that owning Part — this client
enforces that client-side too (`mates_tool.gd`'s pick validation), since a
solved Mate's local-to-parent transform is only directly usable as-is for a
top-level Occurrence (see below).

`POST .../mates` body (`MateCreate`):
```json
{
  "type": "coincident",
  "references": [
    {"occurrence_id": "...", "subshape_ref": {"body_id": "...", "shape_type": "face", "index": 0}},
    {"occurrence_id": "...", "subshape_ref": {"body_id": "...", "shape_type": "face", "index": 0}}
  ],
  "value": null,
  "flipped": false,
  "allow_rotation": true
}
```
`type` is one of `coincident`/`concentric`/`parallel`/`distance`/`angle`;
`value` is required (mm for distance, degrees for angle) for the last two,
omit otherwise. `shape_type` is one of `"face"`/`"edge"`/`"vertex"`/`"body"`
(`SubShapeType` in `models.py`) — the **Mates** and **Measure** tools send
`"edge"` and `"vertex"` as well as `"face"`: a ray only hits a face, so
`topology_pick.gd` takes the nearest of the HIT FACE's own boundary edges /
corners within a small angular reach of the hit point (see "Edge / vertex
topology" above). Mates only offers what the solver can use (planar /
cylindrical faces, straight / circular edges, corners); Measure takes any.
Verified against a real backend by `tests/e2e_edges.gd` (a CONCENTRIC mate
between two circular edges is accepted).

**Creating a Mate does not move anything by itself** — `solve_for_occurrence`
is a separate, explicit call. The flat app calls it immediately after
`create_mate` for the newly-driven Occurrence ("a freshly-authored Mate
visibly snaps its target into place immediately" — that endpoint's own
docstring); this client does the same by default. While mates are relaxed (the
sandbox, `mates_tool.gd`'s `set_relaxed`) a new or edited Mate is only
stored, and no part move is sent at all; when the sandbox ends the parts
go back to their remembered poses and only then are those Mates' driven
parts solved, so the solver never starts from a scattered layout. `solve_for_occurrence`'s response's `transform` is **local to the
Occurrence's own parent Part**, in the same raw-mm units the glb's own
per-instance translation uses (not pre-scaled) — for a top-level Occurrence
this equals the instance's whole world-relative-to-root transform (no
intermediate parenting in `assembly-mesh.glb` — see above), which is exactly
why this client restricts itself to top-level Occurrences for now; applying
it correctly to a nested Occurrence would need walking back up the chain,
not just writing the raw transform onto that instance's own flattened node.

No bulk-solve endpoint exists — "solve every Mate on this assembly" means
looping `solve_for_occurrence` over every distinct Occurrence any Mate
references (`mates_tool.gd`'s `enforce_all`).

**`/solve` now solves the whole mate-graph component (CAD constrained-drag S3).**
It is no longer "this occurrence against frozen peers": the occurrence AND every
occurrence mated to it (only as far as the mates *require* — a follower moves
just enough to keep its mates satisfied) are moved to the nearest satisfying
configuration and **all are stored**. The response is still only the driven
`OccurrenceResponse`; the followers' new poses are visible on the next
`GET .../occurrences`. This client therefore re-reads the occurrence list after
every `/solve` and moves every loaded node whose stored pose differs
(`mates_tool.gd`'s `_adopt_backend_poses`, one undo entry for all of them). A
non-converging component is still a 422 `mate_solve_did_not_converge`
(nothing stored) and a `fixed` occurrence a 422 `occurrence_is_fixed`.

### `mate-motion` — the live-drag contract (CAD constrained-drag S3, plan §3)

`occurrence_id` in the path is the **grabbed** occurrence. Request:
```json
{ "transform": { "translation": [..], "rotation_axis": [..], "rotation_angle_degrees": 0.0 },
  "lever_arm": 41.2,
  "commit": false }
```
`transform` = the wanted pose of the grabbed occurrence (`null` = its stored
pose; this client sends `null` for the grab-time anchor and the hand's wish for
every later one). `lever_arm` (mm, optional, > 0): this client sends half the
diagonal of the grabbed part's mesh AABB in the part's own frame; afterwards
it always uses the response's `chart.lever_arm`. `commit: true` also stores the
solved group atomically — this client sets it **only on release**, with the
release-time wish, exactly once. Response:
```json
{ "converged": true, "dof": 5, "grounded": true,
  "members": [ {"occurrence_id": "occ-B", "transform": {..}, "mobility": 3}, ... ],
  "basis": [ [ /* 6*k floats */ ], ... ],
  "chart": {"kind": "se3_owner_frame", "lever_arm": 41.2},
  "quality": {"residual_inf": 3e-10, "sigma_min": 0.31, "sigma_gap": 40.0, "max_step": 12.0, "jump": 0.7},
  "diagnostics": {"solve_ms": 3.4}, "committed": false }
```
* `dof` is the **group** dof (rank-based), `members[0]` is the grabbed occurrence,
  and the order of `members` is the column order of every `basis` row.
* `basis` rows are twists `[vx vy vz wx wy wz]` per member (`v` = displacement of
  the occurrence origin, `w` = rotation vector, rad) and are orthonormal in the
  *equal-weight* metric — the client re-orthonormalises them in the
  follower-weighted metric once per accepted answer (`FOLLOWER_WEIGHT` 1e-4 is a
  contract constant, not on the wire).
* **`quality.max_step`** (weighted mm) is how far the client's own screw
  prediction may travel before it leaves the mate manifold by more than a fixed
  tolerance; **`null` means "time cap only"** (flat mates and every screw orbit),
  never "unlimited". `sigma_min`/`sigma_gap` are `null` at rank 0. `quality.jump`
  is telemetry only — acceptance uses the client-measured jump.
* **`converged: false` carries no basis / dof / members / chart** — only
  `quality.residual_inf` and diagnostics. It is a normal 200, not an error. The
  client must **hold** the last pose and never read the missing basis as "all
  free". A `commit: true` with `converged: false` stores nothing (`committed`
  stays `false`); a `fixed` grabbed occurrence is a 422.
* The v0 aliases `transform` and `free_twists` are **gone** from the response
  (DIDSA-CAD S9, merged 2026-10-02, PR #276); this client never read them.
  (`/solve`'s own `transform` is the occurrence's stored pose and is unaffected.)
* **`quality.jump` and `max_step` are measured in the screw chart** (CAD S9 / F2):
  the prediction is the same screw integration this client does, so on a screw
  orbit `jump` is ~0 (swing scene, 15 mm slide + 90 deg: 1.83 -> 0.27). Still
  telemetry / a conservative guard; acceptance uses the client-measured jump.
* **The anchor is the weighted-nearest mate-satisfying pose** (CAD F1b: the backend
  refines the Gauss-Newton answer with the nearest-point retraction), so on a
  curved mate it no longer overshoots the linearised projection.
* **Optional additions this client does not use** (additive, safe to ignore):
  response `constraint_model` (the resolved mate geometry for a client-side local
  retraction; request flag `include_constraint_model`, default true) and request
  `reference` (the poses the client last accepted, a warm start; this client may
  send it, the flat client does by default). VR does NOT run the local retraction:
  the GDScript port cost p95 3.1 ms (k=1-2) / 7.8 ms (k=3) per frame on a Quest 3
  against 0.56 ms for the projector (`docs/local-retraction-benchmark.md`).

What the client does with it (DIDSA-CAD `docs/motion/projector-spec.md` is
normative; `scripts/motion/*.gd` implement it and `tests/motion_vectors.gd` pins
them to its golden vectors): project the hand's wish onto the basis every frame
with no network, integrate as a screw, blend across re-anchors, apply the result
to **every member** (followers move on screen), re-anchor with one request in
flight every 150 ms (75 ms near a rank change, or when travel reaches
`max_step`), accept an answer only if it converged, `residual_inf <= 1e-6` and its
client-measured jump is at most one lever arm, and hold on a miss. Measured on a
60-frame drag against a real backend: 1 grab anchor + 4 re-anchors + 1 commit =
**6 requests** in ~0.7 s.

## A mate's type from the picks, Peg in hole, pick points (DIDSA-CAD `docs/mates-storage-sessions-plan-2026-11-12.md`, M4)

```
POST .../occurrences/{id}/preview-mate-solve  {"type": "auto", "references": [A, B], ...}  -> suggested_type + the preview of that type
POST .../occurrences/{id}/preview-mate-solve  {"type": "peg_in_hole", ...}                  -> Concentric + Coincident solved together
POST /document/parts/{part_id}/mates?solve=   {"type": "peg_in_hole", ...}                  -> stores BOTH mates, atomically with the solve
any of the above + "pick_points": [[x, y, z] | null, [x, y, z] | null]  (local to each occurrence, mm)  [+ "view_direction": [x, y, z], flat app]
```
- **`type: "auto"`** (preview only; a create answers 422 `auto_type_not_creatable`): the backend reads the two picks
  (`app/document/mate_suggest.py`, the rule lives there so the two clients cannot drift): two round faces / circular edges (any mix)
  `concentric`; a circular edge on each side, each lying on a flat face, `peg_in_hole`; two flat faces (or planes) `coincident`; a
  flat face and a round one, or anything with a corner, a straight edge or a mid-plane, `null`. The answer carries
  `suggested_type` (the key is present, possibly `null`, ONLY in the answer to an `auto` request) and, with a suggestion, is exactly
  the preview of that type; with none it is `converged: false` and the client previews the type it shows. An older backend refuses
  `auto` with a 422 (the literal check): `mates_tool.gd` then previews the type shown, as before.
- **`peg_in_hole`**: Concentric on the two circular edges plus Coincident on the flat faces they lie on (touching: anti-aligned), as
  one action. The Concentric's alignment is the one that agrees with the touching faces unless the request names one, so a pin dropped
  upside down still seats. Create stores the two mates (the answer is the Concentric; the Coincident is in the next mates listing) or
  neither; not two circular edges on flat faces is 422 `not_a_peg_in_hole` (the preview: `converged: false`).
- **`pick_points`** (and `view_direction`) are accepted and checked (two entries, each null or three finite numbers) but **no solve
  reads them**: no pick-point tie-break passed the M4 benchmark, so the answer is byte-for-byte the same with or without them.
  `mates_tool.gd` sends the laser's hit point, local mm (`local_pick_point`), never a view direction.
- **An older client is unaffected**: a request without `auto` / `peg_in_hole` gets the same bytes as before M4 (pinned in DIDSA-CAD
  by `tests/test_mate_first_guess_m4.py`).

## A Distance where the parts are (M4.1)

`preview-mate-solve` with `type: "distance"`, **no `value`** and `measure_value: true`: the backend measures the two picks at the stored
poses (`app/document/mate_measure.py`: two planes, a plane and a point, two axes or two points; mm, never negative, rounded to a
micrometre) and answers the ordinary preview at that distance, plus `measured_value` (the key only in the answer to such a request; null when
the picks cannot be measured, and then `converged: false`). The side is Closest (where the part is now). `mates_tool.gd` asks once per pair of
picks while nothing is typed and then sends the measured value like a typed one. Without `measure_value` (an older client) a distance with no
value is still `converged: false`; with a `value` the flag is ignored.

## Measure — read-only, stateless, no create/persist step

```
POST /document/parts/{part_id}/measure
```
(`backend/app/document/router.py`'s `measure_entities`; domain logic in
`app.document.measure.measure`; schemas: `MeasureRequest`/
`MeasureEntityRefSchema`/`MeasurementResultSchema`. The same endpoint the
flat app's own `client/lib/viewport3d/measurement_panel.dart` uses.)

Body (`MeasureRequest`):
```json
{"refs": [{"occurrence_id": "...", "subshape_ref": {"body_id": "...", "shape_type": "face", "index": 0}}]}
```
1 or 2 refs (422 otherwise). Unlike Mates, `occurrence_id: ""` (root
content — the currently-open Part's own unplaced body) is a perfectly
valid ref, and **both refs can name the same Occurrence, or both be root
content** — `measure_tool.gd`'s own validation is deliberately looser than
`mates_tool.gd`'s for exactly this reason (measuring across two features of
one part is the common case, not a "two different parts" rule). Every
`occurrence_id` is resolved as a top-level Occurrence of the URL's own
`part_id` (`resolve_occurrence_target` — same restriction Mates has), so
both refs still need to belong to whichever Part is currently loaded.

Response (`MeasurementResultSchema`) is one flat, mostly-`null` object —
which fields are populated depends on what was sent, never a tagged union:
1 ref populates whichever of `point`/`length`/`area`/`radius`/`diameter`/
`center`/`axis`/`normal`/`point_on_face` applies to that entity's own
geometry type; 2 refs always populate `distance`/`point_a`/`point_b`/
`delta`, plus `axis_distance`/`axes_parallel` or `normal_distance`/
`faces_parallel` when that specific relationship is detected (e.g. two
circular edges' axes, two planar faces' normals). `body_volumes`/
`body_masses` (keyed by `body_id`) are **always** included for every
distinct Body among the refs, regardless of what was actually picked on
it — mass only for a Body with a material assigned. This client's own
wrist-tablet result rows (`wrist_tablet.gd`'s Measure tab) list these in
the exact same order the flat app's `MeasurementPanel._resultRows` does,
so the two apps read identically.

**No create/persist step at all** (`measure.py`'s own docstring: never a
`Feature`, never mutates `Part`, no undo/redo entry) — `measure_tool.gd`
re-queries on every pick rather than requiring an explicit "Measure"
action, and a real overlapping-request race is worth knowing about if
extending this further: a quick second pick fires its own request before
the first one's response has necessarily come back, so anything caching
or applying a response needs to guard against a stale one landing after a
newer pick has already superseded it (`measure_tool.gd`'s own
`_measure_token`, found necessary by a real e2e run against a live
backend, not anticipated up front).

## Appearance overrides (the Appearance tool)

```
GET /document/parts/{part_id}/appearance-overrides
PUT /document/parts/{part_id}/appearance-overrides
PATCH /document/parts/{part_id}          (appearance, body_appearances, face_appearances: the Part's own)
```
(DIDSA-CAD `backend/app/document/appearance_routes.py`, branch `claude/appearance-and-scenes`.) An override is
`{path, scope?, pattern_id?, part_id?, body_id?, face?, appearance}`: `path` is an occurrence path from the Part (`""` = the
Whole assembly, or with `body_id` one of its own bodies), `scope` is null, `"pattern"` (every copy of `pattern_id`, whose source
is the last segment) or `"same_part"` (every placement of `part_id`, empty path). PUT sets or replaces the override with that
target and returns the whole list; `appearance: null` clears it. GET lists them with `legacy: true` for an Occurrence's old
`color`, `unresolved` (why a target can't be found now; kept, ignored) and `face_current_index` (a face is re-found by its
signature after an edit). `GET /parts/{id}` now also returns the Part's own `appearance`, `body_appearances` and
`face_appearances` (each face with `current_index` / `unresolved`). Which look wins is the reference rule in DIDSA-CAD
`backend/app/document/appearance.py`; this client's copy is `scripts/appearance/appearance_rule.gd`, checked against the same
golden vectors (`tests/appearance_vectors.gd`). `appearance_tool.gd` paints in the scope's own Part (the world's root, or a
room's Part) and never edits a placed part's file.

## Scenes

```
GET    /document/parts/{part_id}/scenes
POST   /document/parts/{part_id}/scenes                 {name, overrides, section_planes?, viewpoint?}   (201)
GET    /document/parts/{part_id}/scenes/{scene_id}
PATCH  /document/parts/{part_id}/scenes/{scene_id}      each given field replaces that part whole
DELETE /document/parts/{part_id}/scenes/{scene_id}      (204)
```
(DIDSA-CAD `backend/app/document/scenes_routes.py`, branch `claude/appearance-and-scenes`.) A scene override is
`{path, body_id?, face?, transform?, hidden?, appearance?}`; a transform is the occurrence's local one at its own level (the
`{translation (mm), rotation_axis, rotation_angle_degrees}` shape), and a body / face or path `""` takes an appearance only
(422 otherwise). A viewpoint is `{eye, target, up}` in the Part's frame (mm). Every response carries `unresolved` (overrides
kept but not matching the assembly now). Composition (what a shown scene looks like) is the client's job; the reference is
DIDSA-CAD `backend/app/document/scene_compose.py` and this client's copy is `scripts/appearance/scene_compose.gd`
(`tests/scene_vectors.gd`). `scenes_tool.gd` never sends `section_planes` on Update, so a flat-app section plane survives.

## Occurrence colour (legacy alias)

Since the Appearance tool, `Occurrence.color` is an alias: the backend reads it as the override `{path: <occurrence>,
appearance: {colour}}` in the Part that places it, and mirrors a top-level occurrence's own override colour into it (so an
older client still shows it). This client no longer writes it directly (`colour_tool.gd` is gone); the notes below describe
the field as it was.

```
PATCH /document/parts/{part_id}/occurrences/{occurrence_id}
```
(`update_occurrence_transform` in `router.py`; `OccurrenceTransformUpdate`
in `schemas.py` — same endpoint the gizmo's own drag-persist and
hide/fixed/rename actions use, `color` is just one more optional field on
it.) Body `{"color": "#RRGGBB"}` sets it; **`{"color": ""}` (empty string,
not omitted) explicitly clears it back to no override** — omitting the
`color` key entirely leaves the current value untouched, the same
"omitted-means-unchanged, empty-string-means-clear" convention `hidden`/
`fixed`/`name_override` on this same schema use. The colour string itself is
opaque and unvalidated server-side (any string is accepted and echoed back
verbatim).

## Listing an Occurrence's direct children

```
GET /document/parts/{part_id}/occurrences
```
(`list_occurrences` in `router.py`; response is `list[OccurrenceResponse]`
— `id`, `external_ref`, `resolved_part_id`, `ref_part_id`, `name_override`,
`transform`, `suppressed`, `hidden`, `fixed`, `color`.) `ref_part_id` (DIDSA-CAD
`docs/moved-files-scope.md`, F1) is the root Part id of the file the
occurrence places, kept even while it is unresolved, and saved in native
files too (a file saved before it existed seeds it from its stored
`resolved_part_id`); `native_compose.gd` looks a moved file up by it. One row per *direct* child
Occurrence of the given Part — not recursive. `colour_tool.gd`'s
`set_group_color()` (see "Occurrence colour" above) was this client's
first use of it, for "every sibling sharing an owner". Milestone 3's
Assembly Tree window (`scripts/assembly_tree_window.gd`) is the second and
more direct one: it recurses this call from the loaded assembly's
`root_part_id` down through each row's own `resolved_part_id`, lazily as a
row is expanded, to build a real (if shallow-fetched) tree view — there is
still no single nested-tree endpoint, so a client wanting the whole
hierarchy either recurses this call itself or, for the eager alternative,
reads `GET .../assembly-mesh` (the JSON, non-glb endpoint)'s own
`instances[].occurrence_path`, which already carries the full chain per
placed leaf instance in one round trip — not used here, since it costs a
second full-assembly fetch (~460 KB on DIDSA-CAD's own measured test
assembly, per the vision brief) on every model load whether or not the
tree is ever opened, versus this endpoint's pay-only-if-you-look-at-it
shape.

## Multi-format import (STEP/OBJ/STL) — backend exists, client doesn't use it yet

```
POST /document/parts/{part_id}/import-features
```
(`backend/app/document/router.py` ~line 8397)

Brings an external file's geometry in as a fixed, non-parametric
`ImportFeature` Body **on an existing Part** — this is not a "create a new
document from any file" endpoint. Body:
```json
{"data_base64": "...", "source_format": "STEP"}
```
`source_format` is an `ImportSourceFormat` enum; only `STEP` has been directly
confirmed while reading this (the vision brief's recon notes said the import
already accepts STEP/STL/OBJ/glTF too, but **re-check the actual enum in
`backend/app/document/models.py` before building against it** — this wasn't
independently re-verified for every format).

For a client wanting to load an arbitrary STEP/OBJ/STL file that *isn't*
already a DIDSA part, the likely flow (not yet built or tested here) is:
1. `POST /document/new` to create a bare Part (~line 3132, `NativeImportResponse`).
2. `POST /document/parts/{part_id}/import-features` with the file's bytes.
3. `GET /document/parts/{part_id}/assembly-mesh.glb` as usual.

A bare `.glb`/`.gltf` file needs none of this — Godot's `GLTFDocument` can
load it directly, client-side, with no backend round trip at all.

## Export endpoints (not used by this client, but available)

```
GET /document/parts/{part_id}/export/{step,stl,obj}
GET /document/parts/{part_id}/export/assembly-{step,stl,obj}
```
Single-part and whole-assembly export in classic CAD formats. No current
use case in the VR client, but useful if a future tool needs to hand
geometry back out.

## Gear features (the design table's Gear, Rack and Bevel tools)

```
POST  /document/parts/{part_id}/gear-features              GearFeatureCreate  -> {id, ...}
PATCH /document/parts/{part_id}/gear-features/{feature_id}  (every field optional)
POST  /document/parts/{part_id}/gear-features/coarse-preview?quality=  -> [{body_id, source, mesh}]  (nothing stored)
POST  /document/parts/{part_id}/rack-features              (no coarse preview)
POST  /document/parts/{part_id}/bevel-gear-features        (+ /coarse-preview)
POST  /document/gear/preview                               gear_kind external | internal | ... -> pitch_radius, addendum_radius, dedendum_radius, ...
```
No sketch: the numbers are the feature (`module`, `tooth_count`, `face_width`, `pressure_angle_degrees`, `helix_angle_degrees`, `herringbone`, ...), `gear_type` / `rack_type` / `bevel_type` `"boss"` with `target_body_ids: []` makes a new body, `plane_ref` (omitted = the XY plane) says where it stands. Millimetres and degrees. **`bore_diameter`** (gear and bevel gear, mm, default 0 = none, written to a `.didsa` file only when above 0) cuts a through bore on the gear's axis: negative -> 422 `invalid_bore`, on an internal gear -> `bore_on_internal_gear`, 0.9 x the root diameter or more -> `bore_too_large`. Those 422 bodies are `{"type": ..., "detail": ...}`. A PATCH cannot turn an explicit `profile_shift` back into auto. The route of an update is `<type with - for _>-features`, which is how `PartFeatures.update_feature` builds it.

## Loft guides and helix curves (DIDSA-CAD `docs/loft-gordon-and-helix-plan.md`)

```
POST/PATCH /document/parts/{part_id}/loft-features   + guide_curves: [[ref, ...], ...]      (and loft-surface-features; coarse-preview takes it too)
POST/PATCH /document/parts/{part_id}/curve-features  curve_type "helix": radius, end_radius | taper_angle_degrees, segments [{pitch, turns}], right_handed, axis_ref
```
**Loft:** `guide_curves` is a list of guides, each an ordered chain of sketch entity refs (`{sketch_id, entity_type, entity_id}`; a chain is built from the curves picked in order). The guides *shape* the surface: each should touch every section. `guide_curve_refs` and the rule that every section needs an `alignment_point` are gone. Guides cannot be combined with `ruled: true` (422), so the client sends none while Ruled is on. A guide that misses a section by a little is bent to meet it and the response carries `warnings: ["Guide 2 misses section 1 by 0.30 mm; ..."]` (shown after "Loft done."); one that misses by more than 10% of the loft's size, doubles back, crosses a section twice or stays on different edges of different sections is `422 {"type": "invalid_guide_curve_ref", "index": <guide>, "section": <0-based, may be absent>, "detail": "guide 1 passes 180.00 mm from section 1; ..."}` (`CadApi.error_text` shows the `detail` for this type). The response and the Build row carry `guide_curves`; the update route reads an omitted `guide_curves` as "leave it" and `[]` as "none". A loft's guide sketches are consumed by it (hidden with the sections).

**Helix:** a *curve* feature (Build type `curve`, route `curve-features`; the Helix tool's id is `helix`, mapped by `PartFeatures.ROUTE_TYPES`). `segments` replaces `pitch` / `turns`: a list of `{pitch, turns}` (every pitch the same sign: the sign is the direction along the axis; `right_handed` is the winding), the radius starts at `radius` and runs linearly with height to `end_radius` (none = constant). A taper is given as `end_radius` **or** `taper_angle_degrees` (both is 422; the angle is converted with the total height, `end_radius = radius + height x tan(angle)`); the response and the Build row carry both, plus `total_height` and `length`. The update route keeps what it is not sent; an explicit `end_radius: null` clears the taper. `axis_ref` is a plane ref (`fixed_plane`, `face_ref` or `plane_feature_id`; its normal is the axis, its origin the start, its x axis where the start lies). A curve is a Sweep path (`curve_feature_id`), a Fill boundary, and a plane can be made normal to it.

## Coupler mates (gear, rack and pinion, screw)

```
POST   /document/parts/{part_id}/mates          {"type": "gear" | "rack_pinion" | "screw", "references": [A, B], "value"?, "secondary_flip"?}
PATCH  /document/parts/{part_id}/mates/{id}     {"value"?, "secondary_flip"?, "suppressed"?}     (never moves anything)
POST   .../occurrences/{id}/preview-mate-solve  -> converged, the CURRENT pose, resolved.secondary_flip, controls ["secondary_flip"], coupler_value
```
They keep a relation between the *moves* of two parts, never a placement (creating one, Solve and Enforce all move nothing). References, in this order: A = an axis
(a cylindrical face, a circular or a straight edge), B = an axis, except rack and pinion's B, which must be a straight **edge** (the rack). The two must be on different top-level
occurrences (or one the root part's own geometry); no Width reference. `value` is the ratio (turns of B per turn of A, `z_A / z_B`), the travel per pinion turn (mm,
`pi x pitch diameter`) or the lead (mm per turn); always above zero. `secondary_flip` is the sense, **True = k +1, False = k -1** (the UI says Reverse; Left-hand for a screw). Left out on
create the backend fills both in: the value from the tooth counts of the one gear / rack feature in each part (none, or several, and no value: 422 `gear_ratio_required`; a screw
always needs its lead: `screw_lead_required`), the sense from the axis directions at the stored poses (`branch_source` "auto"; a sent one is "user"). Rows (about / along each side's axis
at the pose the solve started from; for a screw all along A's axis): gear `dtheta_B - k r dtheta_A`, rack `ds_B - k (p / 2 pi) dtheta_A`, screw `(ds_B - ds_A) - k (L / 2 pi)(dtheta_B - dtheta_A)`.
Other 422s: `invalid_coupler_value`, `rack_reference_not_straight_edge`, the usual unsupported-geometry one. A group holding a coupler has a **version 5** `constraint_model` in `mate-motion`: the coupler mates carry `k` and a member side an `anchor {r, t}`; the rows are relative to the anchor, so a client
must replace the anchors by the accepted poses at every anchor (`LocalRetractor.setAnchors` in Dart, `set_anchors` in `local_retraction.gd`). A concave face (the inside of a ring gear) may report its axis the other way round; the default sense already accounts for it.
`alignment` stays null and `allow_rotation` / `flipped` mean nothing for a coupler. One turn per request is the limit: a wish more than about 170 degrees from the anchor in a single `mate-motion` is not
supported (clients re-anchor every ~150 ms and send `reference` poses).

## Pattern copies, mate status and dissolve (DIDSA-CAD `docs/pattern-followers-and-dissolve-plan.md`, branch `ccr-c5027d07-sd8k7a`)

A component pattern's copies are never stored: the copy of occurrence `A` has the path segment `A#pattern:<pattern id>:<index>` (it is the `occurrence_path` the
assembly mesh reports, the glb node's `instance_path`, and what a mate on a copy names in `occurrence_id` / `midplane.b_occurrence_id`). Never put that segment in a URL:
the `#` starts a fragment (`mates_tool.gd` folds it with `mate_ref_top` and refuses it in `solve_occurrence`).

- **A part mated to a copy FOLLOWS the copy's source.** In a solve the copy is a *follower*: its pose is the pattern step applied to its source's pose being evaluated, and a
  mate on it joins the **source** to the mate graph. Move or solve `A` and the part mated to its copy moves with it (`/solve`, `/mate-motion` and an edit of the pattern all
  do it); a fixed source stays put and the part mates onto the copy. A *group* solve of the mated part may move the source as well (as for a direct A-B mate); *minimal*
  movement still moves only the part. A mate between a copy and an occurrence of the same source, or two copies of one source, is refused; `explicit occurrence_id=<copy>`
  on create/edit stays a 422 (drive the source or the other part). Gear / rack-pinion / screw / limit mates on a copy are refused (422, "pattern copy").
- **`constraint_model` version 7: follower sides** (DIDSA-CAD `pattern-followers-smoothness-plan.md` S1). A group that holds a follower now HAS a `constraint_model` (`mate-motion`, the
  preview), version **7**, a superset of 3 to 6 (limits, couplers and pairs may sit in it) emitted only when some side has a follower; every other group still gets 3 to 6. A side (and a
  `pair`) may carry `follow: {r: 3x3 row-major, t: [3], keep_rotation: bool}`: the constant step `(Rs, ts)` that places the copy after the member it follows, so the side's world pose is
  `(Rs R, Rs t + ts)`, or `(R, Rs t + ts)` with `keep_rotation` (a Circular pattern that does not orient). `local_retraction.gd` reads it (it `try_parse`s version 7; before it, a version-7 model
  made `try_parse` return null and VR's limit stops would have gone off for any group that holds a copy mate; `follow` in an older version, or without `r` / `t`, is malformed -> null). VR still
  does not run the local retraction per frame (`_adopt_limit_model` reads limit values only); the follower step is used there only to evaluate the model. An older backend sends none for a follower (null).
- **`GET /parts/{id}/component-patterns`** is also read by `mates_tool.gd` (once per scope, cached until the scope is reloaded) so a live drag can place the copies: `pattern_type`, `direction`, `count`, `spacing`,
  `reverse`, `direction_2`, `count_2`, `spacing_2`, `reverse_2`, `axis {origin, direction}`, `count_angular`, `angle_total`, `reverse_angular`, `skip_indices`, `orient_with_rotation`, `suppressed`,
  `source_occurrence_ids`. `scripts/motion/pattern_copy_pose.gd` is the GDScript mirror of the backend's `assembly.pattern_copy_pose`, checked against the backend-generated
  `tests/fixtures/pattern_copy_pose_vectors.json`. The poses it computes during a drag are a display; the commit's `assembly-mesh?geometry=false` read is the authority.
- **`PATCH /parts/{id}/component-patterns/{pid}`** always stores the edit, then solves every part mated to one of the pattern's copies with the pattern's sources frozen and commits
  each group that converges. The response is the pattern plus **`broken_mate_ids`**: the mates on this pattern's copies still unsatisfied (a fixed part, a group that does not
  converge). Mates naming copies that no longer exist are dropped, in every Part (a parent assembly's mate through `sub/src#pattern:...` too).
- **`MateResponse.status`: `"ok"` | `"broken"`**, computed on every listing and response (never stored): the mate's residual at the stored poses is above the solver tolerance (1e-6), a
  limit mate's value is outside its range, or a reference does not resolve. Suppressed mates and gear / rack-pinion / screw mates are `ok`. It also reports mates broken for other
  reasons (a part file edited under them, an over-constrained import). VR shows it on the tablet's mate list ("<type> - Broken", error colour). Cost on DIDSA-CAD's frame fixture
  (16 mates, 18 occurrences; a warm in-process `GET .../mates`): about 12 ms with `status` against about 4.4 ms without (the status pass itself about 6 ms; the very first call
  tessellates the parts, about 220 ms).
- **`GET /parts/{id}/assembly-mesh?geometry=false`** (default `true`, unchanged): the same `instances` (`occurrence_path`, `world_transform`, `hidden`, `color`, node-level
  `appearance`; pattern copies and nested parts included) and an empty `geometry`: poses without meshes. VR calls it (`MatesTool._copy_pose_changes`) after solves, Enforce all
  and a sandbox return to put every copy node (no occurrence of its own, so `GET .../occurrences` never moves it) at the world pose the backend gives it; `<root>` is the node's
  `group_root`. Positions are the backend's millimetres, the same as the glb's nodes (no `spawn_scale`). An older backend ignores the parameter and sends the meshes too.
  The per-face appearance is not computed with `geometry=false`.
- **`POST /parts/{id}/component-patterns/{pid}/dissolve`** -> `{occurrences: [OccurrenceResponse...], renamed: {"<src>#pattern:<pid>:<i>": "<new id>"}}`: every live copy becomes a
  real, **floating** occurrence at the copy's pose (named `<source override> (n)` when the source has an override), everything that named a copy in any Part is re-pointed, the
  pattern's `scope: "pattern"` paint is split onto the source and each new occurrence, the pattern goes (422 for a suppressed pattern, 404 unknown). VR never calls it and does not
  notice another client's dissolve until it reloads.

## Mate reference state: followed, held, lost (DIDSA-CAD `docs/mates-storage-sessions-plan-2026-11-12.md`, N1b; this client: N1c)

A mate names its faces by index. Since N1b the backend signs each one when the mate is made, re-finds it after an edit renumbers the part, and says what it did. Every `MateResponse`
(list, create, PATCH) has, all additive: `lost_references`, `moved_references`, `followed_references` (paths such as `references[0].subshape_ref`, `references[1].midplane.b.face_ref`),
`reference_reasons` (path to reason) and `held: bool`. `status` keeps `ok` / `near` / `broken`. `SubShapeRefSchema` is unchanged: **never send or expect a signature**; `subshape_ref`
dictionaries still compare equal for equal faces (the pick equality in `mates_tool.gd` needs no change). An older backend sends none of these.

- **`followed_references` is told once.** The listing that follows the edit has it; the next one is clean (the new index is persisted). VR reads it from the listing it takes right after a
  design-table edit (`table_editor.gd refresh_geometry`) and **keeps the note** in `MatesTool.reference_notes` (merged back into `mates` by `mate_reference_state.gd merge_followed`) until
  "Got it" (`dismiss_followed`) or the mate goes: a listing taken for another reason between the edit and the tablet must not swallow the news. Do not poll for it.
- **`held: true`** (a reference bound weakly, or an old file's reference nobody confirmed): the mate is out of every solve until `PATCH .../mates/{id} {"confirm_references": true}`.
  VR's Confirm sends it through `MatesTool.update_mate` (so the driven part is solved with it, like any edit; refused: the mate stays held). The listed `index` of a `moved` reference is the face
  it is bound to, which is the one the mate highlight lights. `status` is whatever the bound faces give (`broken` when the part still sits on the old face).
- **`lost_references` non-empty**: `status` is `broken`, `held` is false, nothing to confirm (make the mate again or delete it); the reason is `no_match`, `ambiguous` or `body_missing`.
- **Solves name what they left out** (N-6): `held_mate_ids` in the mate-motion and preview answers (**absent when none**) and `X-Held-Mates: id,id` on the solve, create and PATCH answers.
  `MatesTool._api_request` returns the header as `held_mates`; `RefState.held_mate_ids(response)` joins both. A drag says it once (`_note_drag_left_out`); Enforce collects them and says so at the
  end (`enforce_finished` has `held_mate_ids` only when a mate was left out).
- **`mate_health.gd` defers to the server** for a reference the server reports (followed, held, lost): `capture` records nothing for it, `prune_baseline` forgets what an earlier edit recorded, and
  Width mates' parallel check skips a held or lost mate. A reference the server says nothing about, and every reference from an older backend, keeps the local drift check.
- **A mates listing does not mark the document dirty (N-7).** The re-found index is persisted in the backend's document, so the assembly file is rewritten at the next save (the
  export is the backend's); VR's `refresh_mates` does not call `mark_dirty`, and N1c did not change that.

## Point Merge and restoring a sketch (DIDSA-CAD `docs/point-merge-and-vr-sketcher-plan.md`, M1)

```
POST /sketch/sketches/{id}/points/merge   {"point_ids": [first picked, second, ...]}      2 or more distinct ids, in pick order
  -> 200 {kept_id, absorbed_ids, dropped_constraint_ids, dropped_reference_dimension_ids, converged, before}
  -> 400 {"detail": {"type": "merge_refused", "reason": <code>, "message": <words>, "ids": [...]}}
PUT  /sketch/sketches/{id}/state   <the `before` text, sent unchanged>   -> 200 SketchResponse (the live sketch updated in place) | 422 "Invalid sketch file: ..."
```
**The float trap for `before`:** it is a JSON **string** (`json.dumps(sketch_to_dict(...))`, the whole sketch before the merge), not an embedded object, and the client must send it back **byte
for byte**. Godot reads every JSON number as a float, so parsing and re-serialising it writes `rotation_quarter_turns: 0.0`, which the backend refuses (the same trap as native files above).
`SketchSession.merge_selected` keeps the string as it came (`str(json["before"])`) and the undo step is `[METHOD_PUT, path, before]`; `cad_api.gd` `_send` sends a `String` body as it is.
**Which point is kept:** an anchored one (a Fix, an external reference, or one a Part feature such as a Loft's `reference_point` uses), else the one with the most constraints on it (not counting a
provisional dimension or a Coincident between the picked points), else the first in `point_ids`. Two or more anchored: refused. The kept point does not move; the others' references move onto it and
the sketch is solved. The client runs the same rule locally (`merge_keep_order`) to ring the point before the call; the backend's answer (`kept_id`) wins when a feature reference decides.
**Refusals are 400, not 409 or 422** (every sketch refusal is), with the reason in `detail`: `too_few`, `origin`, `two_anchored`, `same_entity` (one entity uses two of the points), `quadrant` (a circle's or
ellipse's quadrant point; v1), `dimension_between` (a dimension holds the two apart: `ids` is that constraint), `degenerate_constraint`, `stacked_entities` (two lines would end up on the same two points),
`conflict` (it converged before and does not after: rolled back). **`cad_api.gd`'s `error_text` prefers `detail.type` over `detail.message`**, so the generic error shows "merge_refused": the session reads
`detail.message` itself (`_refusal_text`). The route is generic: `PUT .../state` could also undo a Trim (not done here).

## The sketch origin (DIDSA-CAD `docs/view-override-edit-alone-sketch-origin-plan.md`, 3a; this client: 3d)

A Sketch's local `(0, 0)` is its anchor plane's origin **unless the Sketch has an `origin`** (a Body vertex, a Sketch Point of an earlier Sketch, or the centre of a circular Body edge, set in the flat app). The axes and the normal never change; only the origin moves, projected onto the plane. This client builds a Sketch's frame itself from the plane (`SketchMath.fixed_basis` / `basis_from_plane_response`), so it must apply the origin on top (`SketchMath.with_origin(basis, row)`).

```
GET  /document/parts/{id}/features                 each sketch row: {"origin": <stored ref> | null, "resolved_origin": [x, y, z] | null, ...}
POST /document/parts/{id}/features/sketch         {"plane": "XY"} | {"plane_feature_id": id}   + optional "origin": <ref> | "auto"      -> the same row (201)
PATCH /document/parts/{id}/features/{feature_id}/sketch-origin    {"origin": <ref> | "auto" | null}    -> the row (200)   (the flat app's Pick origin; not used here)
```
- `origin` ref: `{"point_ref": {"vertex_ref": {body_id, shape_type: "vertex", index} | null, "sketch_point_ref": {sketch_id, entity_type: "point", entity_id} | null}, "circle_centre_ref": {body_id, shape_type: "edge", index} | null}`, exactly one of `point_ref` / `circle_centre_ref`, and exactly one inside `point_ref`.
- `resolved_origin` is in the Part's frame, **millimetres**, already projected onto the plane. It is `null` for a Sketch with no origin and for one whose reference was lost (the backend then drew from the plane's own origin, and the row says so in `lost_references`: `origin.point_ref.vertex_ref`, `origin.point_ref.sketch_point_ref` or `origin.circle_centre_ref`, with `has_lost_reference` true). **An older backend sends neither key**: that is a plane-origin Sketch, so leave the frame alone.
- **`"auto"` is opt-in.** A create with no `origin` stores none, even on a face, so this client's (and the AI plan's) sketches are unchanged unless they ask. `"auto"` stores a concrete origin and never changes by itself afterwards: on a Body face (or a Plane offset from / parallel to one) the face's bottom-left corner as the Sketch is oriented (smallest local y, then x), or the centre of the rim when the face's outer boundary is one circular edge; the plane's own origin (stored as `null`) for a fixed plane, a Plane offset from one, or any plane kind with no single face.
- 422 `{"detail": {"type": "origin_reference_not_upstream"}}`: a Sketch Point of the Sketch itself or of a later Sketch. 422 `not_a_circular_edge`, `missing_reference`: a reference that does not resolve now.
- **This client:** `SketchSession.open_sketch` on a **face** sends `"origin": "auto"` (there is no orientation step here, so it is worked out once, at creation) and starts `plane["origin"]` at the response's `resolved_origin`; on a reference or made plane it sends nothing. `table_editor.gd`'s `reopen_sketch` and `_plane_for_row` (the plane a Loft / Sweep / Pattern curve pick places a finished sketch on) apply the row's `resolved_origin`. Picking an origin by hand in VR is not built (see `status.md`). The `.didsa` file: a sketch feature's `origin` is written only when set, and `scripts/native_compose.gd` carries it through untouched (the refs are Part-local, so nothing is renamed).

## View tokens and the document revision (DIDSA-CAD `docs/live-sessions-scope.md` section 5; backend P1; this client: P2)

For live sessions the backend mints a **read-only view token** that lets an observer fetch the presenter's glb without the CAD key. Built in DIDSA-CAD `backend/app/view_tokens.py`, `document/view_routes.py`, `auth.verify_access`, `session_hooks.py`.

| Call | Who | Does |
|---|---|---|
| `POST /document/view-tokens` `{root_part_id, ttl_s?}` | the presenter (CAD key + `X-Document-Session`) | `201 {token, root_part_id, expires_at (epoch s), rev}`; bound to the caller's document session; at most 4 live per session (the oldest is revoked); 12 h at most. `session_manager.gd` `_mint_token` |
| `DELETE /document/view-tokens/{token}` | the presenter | `204`, or `404` for one it does not know. End and a failed start revoke every token this app minted |
| `GET /document/view-state` | a token (no key) | `200 {rev, root_part_id, expires_at}`, or `401 {"detail": "view_token_invalid"}`. With the key and no token: `404`, but the answer still carries `X-Document-Revision` (the presenter uses that as a cheap revision probe, `session_publisher.gd` `current_revision`) |
| `GET /document/parts/{id}/assembly-mesh.glb` | the key OR a token | the observer's model. With a token: `ETag: "<rev>-<hash of the query>"`, and `If-None-Match` with it gives `304`. Every other route, and any non-GET, with a token and no key is `401` |

**An observer sends `X-View-Token` only**: never `X-API-Key`, and no `X-Document-Session` (the token is bound to the presenter's session; a request carrying both a key and a token is treated as the key's). The observer's query is the presenter's: `quality` and `include_hidden=false` (and `tier` when not `full`), so it gets nothing the file has hidden (VR's own fetch asks for it, marked). A hide on the design table is saved on the backend, and the observers' refetch after `doc_changed` follows it.

**`X-Document-Revision`** is on every `/document` and `/sketch` response (404s included): an integer per document session, bumped by every non-GET that answers 2xx (preview, measure, import probe, validate, cancel and view-token routes excepted). VR keeps the highest it has seen (`scripts/session/document_revision.gd`), read off the responses it already gets (`cad_api.gd` `_send`, `mates_tool.gd` `_api_request`, `main.gd`'s mesh and import fetches), so a hosting presenter's `doc_changed.rev` needs no extra call; when a change was announced that no response carried, one probe is made. Not noted yet: the room editor's, the assembly tree's, the measure tool's and the scenes tool's own requests (the probe covers them).

**Display names**: each glb node's `extras.name` (the occurrence's display name) is stored as the part's `display_name` meta (`mesh_identity.gd`) and used for the status line ("Alex is at the design table: Shaft").

## Files worth reading directly, if extending any of this

- `backend/app/document/router.py` — every endpoint above, with docstrings.
- `backend/app/document/models.py` — `Part`, `Mate`, `MateType`, `SubShapeType`,
  `Occurrence` (incl. `color`), `ImportFeature`, and the `ImportSourceFormat`
  enum.
- `backend/app/document/schemas.py` — `MateCreate`/`MateResponse`/`MateUpdate`,
  `OccurrenceTransformUpdate`, `MeasureEntityRefSchema` (measurements, not yet
  built client-side — the same picking foundation `mates_tool.gd` uses should
  carry straight over to `POST /parts/{id}/measure`).
- `backend/app/document/native_format.py` — native JSON shape.
- `backend/app/document/mesh_export.py` / `mesh_data.py` — glTF encoding, unit
  handling (or lack of it), the milestone-4 identity `extras`.
- `backend/app/document/assembly_solver.py` — what `solve_for_occurrence`
  actually does (`docs/assembly-scope.md` §3 Phase 6 in that repo).
- `backend/app/document/section.py` — the sectioning tool's own stateless
  `section-preview` endpoint. **Re-read directly this session (not just this
  summary) before building the VR client's own Sections tool, per the
  standing instruction here to check rather than trust it: confirmed still
  accurate.** `compute_section_mesh` does a real OCCT `BRepAlgoAPI_Common`
  boolean per Body per plane, then a full re-tessellation of the result,
  recomputed from scratch on every single request — no caching, no
  persisted Feature. This client's own Sections work went client-side-only
  (a world-space clip plane via a shared shader uniform — see
  `scripts/section_tool.gd`), makes no call to this endpoint at all, and is
  built (`docs/status.md`'s Milestone 4 section).
- `backend/app/session_context.py` — session id resolution.

## Added 2026-11-11 (DIDSA-CAD `docs/flutter-testing-feedback-2026-11-11-plan.md`)

- **Thin Revolve (V3).** `POST /document/parts/{id}/revolve-features` and its PATCH take `thickness` (> 0, else 400) and `thickness_direction`
  (`outward` | `inward` | `symmetric`, default `outward`); the response carries both (`thickness: null` = a solid revolve). On PATCH an omitted
  `thickness` keeps the stored one and an explicit `null` goes back to a solid revolve. A closed profile's wall is read against its material
  (outward = away from it); an **open chain's** against the axis (outward = away from the axis, inward = toward it). 422
  `{"type": "thin_revolve_failed", "reason": ...}` with `inward_collapsed`, `offset_failed`, `invalid_ring`, `crosses_axis`, `near_axis`,
  `revolve_failed`. Holes in a closed profile are not thinned. Native file: `thickness` / `thickness_direction` are written only when set.
- **`profile.open_chain`** (in `GET /sketch/sketches/{id}/profile` and the sketch response's `profile`): true when the sketch has no closed
  profile but exactly one open chain of lines / arcs (construction entities do not count). Only a thin Revolve can use such a sketch (a solid
  one still needs a closed profile, 400 otherwise).
- **File lookup `likely`** (V1): see `scripts/file_lookup.gd` and the vectors; nothing on the wire.
- **Sketch alignment and the resolved frame (V2).** `PATCH /document/parts/{id}/features/{feature_id}/sketch-alignment` with `{"x_axis_ref": <flat SketchOrEdgeRef> | null}` (a straight Body
  edge `{"edge_ref": {...}}` or a Sketch Line `{sketch_id, entity_type: "line", entity_id}` of an EARLIER sketch) makes its direction (projected into the plane) the sketch's +X; flip /
  turns then act relative to it. 422 types: `alignment_edge_not_straight`, `alignment_reference_not_upstream`, `alignment_edge_parallel_to_normal`. Every sketch-feature row now
  carries `x_axis_ref` and the whole resolved frame: `resolved_frame_origin`, `resolved_x_axis`, `resolved_y_axis`, `resolved_normal` (world / part frame, mm; a flipped sketch's frame is
  left-handed: x cross y = -normal) and `aligned_x_axis` / `aligned_y_axis` (the anchor axes after the alignment, before flip / turns). A point at (u, v) is at
  `resolved_frame_origin + u * resolved_x_axis + v * resolved_y_axis`. `resolved_origin` keeps its old meaning (set only for a stored origin that resolves). A lost alignment reports
  `x_axis_ref.edge_ref` / `x_axis_ref.sketch_entity_ref` in `lost_references` and the frame is the unaligned one.

## Added 2026-11-20 (parity follow-ups F8: shape drags; DIDSA-CAD `docs/motion/sketch-projector-spec.md` section 13)

- **`structural_constraint_ids` is on the per-family list routes only.** `GET /sketch/sketches/{id}/circles | arcs | ellipses | ellipse-arcs | rectangles | polygons | slots`
  carry it (the shape's own constraints: its provisional size, cardinal ties, a rectangle's H / V and midpoint, ...), but the entities in the sketch state (`solve-and-refresh`,
  the export) do not. The hybrid shape drag needs it to tell the user's constraints from the shape's, so a press on a shape point does one GET of that family's list
  (`SketchSession.load_shape_structure`, kept in `_structure` across refreshes). A failed GET leaves it out and the drag is plain (the spec's fallback).
- **A VR rectangle is always `axis_aligned: true` with a centre point and a diagonal**, whichever of the three rectangle methods drew it (read from the routes the tools use), so
  every rectangle corner is a shape point for the proposals.
- **A sketch with a slot and a rectangle reports `converged: false` with nothing failed** (seen while writing `tests/e2e_sketch_shape_drag.gd`: a slot alone, a rectangle alone, a
  slot with a circle or a hexagon all solve; a rectangle added to a sketch with a slot, or the reverse, does not). A backend question, not looked into: the e2e test draws the slot in a
  sketch of its own. **Later (9 Dec):** gone with the sketch DOF plan's part 4 (P4-II): the slot's own set is independent, so a slot and a rectangle solve at code 0 together
  (DIDSA-CAD `test_converged_is_code_0.py`).

## Sketch freedom: `free_point_ids` (DIDSA-CAD `docs/bug-report-2026-12-03-sketch-dof-plan.md`, parts 1 to 3; this client: part 3, 9 Dec 2026)

The colours and the drag gates are the backend's word, not a count of constraints (a redundant constraint cancels a real freedom in a count, so the count showed green with freedom left).
`SketchSession` keeps what the last solve said; `sketch_rigidity.gd` reads it; `point_drag.gd` gates on it.

- **`solve` of `POST /sketch/sketches/{id}/solve-and-refresh`** (and `/solve`) carries `dof` (exact, counted with the structural pins only: the origin, external references and Fixed points,
  never the request's `anchor_point_ids`), `dof_is_lower_bound` (true: not exact, `dof` is then at least this and every point that might move is listed free), `free_point_ids` (every point that can
  still move; a pinned point is never in it) and `converged`. A floating rigid shape reports its translation and rotation (3), so a DOF of 0 already means "tied down": the client no longer
  asks whether something is grounded.
- **Rules (the flat app's, the same here).** A point the last solve did not list is free (just drawn, a response in flight, an older backend): nothing is green on doubt. An entity (line, circle,
  arc, ellipse, elliptical arc, spline, text) is green when the last solve converged and none of its defining points is free. The padlock is `has_geometry and converged and dof == 0 and not
  dof_is_lower_bound`, and a solve has carried the set (`SketchSession.is_fully_constrained`). With a 0 that is not proven the status line says "Can't tell whether it is fully constrained." Red is unchanged: `solver_reported_failed_constraint_ids` and the contradictory pairs (a line both horizontal and vertical, two lines both
  parallel and perpendicular). A converged, redundant but consistent set is no longer "over".
- **A response without `free_point_ids`, or with `null`, leaves the last answer unchanged** (`null` is what `"freedom": false` returns). A new set replaces the old one.
- **`"freedom": false` is never sent by VR.** The flat app sends it on its throttled mid-drag solve; VR has none (the projector runs locally in `point_drag.gd` and only the drop sends one
  `solve-and-refresh`, with the anchors), so a drop always asks for the analysis and the colours refresh. A drag in progress asks the backend nothing and keeps the colours.
- **Drag gates** (`PointDrag.refusal_for`): a point is immobile when the set pins it (`SketchSession.is_point_pinned`: listed and not free); the mobility oracle (projector spec 13.6) is only an
  extra refusal and never lets a point move that the set pins. A circle, arc or polygon centre, and an arc end, gate the same way.
- **The rectangle's centre is a point.** A rectangle drawn from the origin has four corners and a centre point; the corner on the origin is a point of its own held by a Coincident, so the free
  set of one drawn from the origin with its height dimensioned is the two right-hand corners and the centre (`tests/e2e_sketch_rigidity.gd`).
- **Needs a backend with part 1 (DIDSA-CAD PR #454).** An older one sends none of this, so every point reads free and nothing is green; its `dof` is the old count (a floating shape can read 0 there), so the padlock (`is_fully_constrained`) stays off while the solve that gave `dof` carried no set.
  The Pi 5 server needs the patched py-slvs too (`backend/third_party/py-slvs/README.md`) for exact answers on redundant sketches.

## Redundant constraints are refused: `422 redundant_constraint` (DIDSA-CAD `docs/bug-report-2026-12-03-sketch-dof-plan.md`, part 4a-4c; 9 Dec 2026)

- **`POST /sketch/sketches/{id}/constraints`** solves the sketch before and after the new constraint (on copies). When both converge, both freedom counts are exact and
  the count did not drop, the constraint is not added: `422 {"detail": {"type": "redundant_constraint", "kind": "dimension" | "relation", "message": ...}}`. `kind` is
  `dimension` for a measured one (distance, angle, line distance, point-line distance, arc length, horizontal angle, the circle distances, point angle) and `relation` for
  the rest. Owner decision: dimensions are refused too, never turned into a reference dimension.
- **Not checked** (created as before): a provisional distance; a create that carries `number` (an undo re-making what the user deleted); a sketch that does not solve before;
  a constraint after which the sketch does not solve (a conflict: today's take-back); either count a lower bound (doubt). Editing a dimension's value is not a create.
- **Doubt is real for some restatements.** A second Horizontal on the bottom edge of a rectangle that already has a line-to-line distance: py-slvs answers that system with code 1
  from any nudge, so its count is a lower bound and the Horizontal is created as before. A second Vertical, or a length that restates the others, reads exact and is refused.
  A sketch holding a constraint the backend's residual check does not cover (a rectangle tool's centre `at_midpoint`, `point_on_circle`, ...) can read a consistent
  restatement as not converging: that is still the old conflict path (take-back), not a 422.
- **The client (`sketch_session.gd`).** `Session.redundant_kind(r)` reads the 422; `redundant_message(kind)` gives "Already defined by other dimensions or relations" for a
  dimension and "Already implied" for a relation. A refused relation or dimension is never taken back as a conflict (nothing was added). A refused dimension cancels that
  candidate and keeps the selection with its other candidates (the Dimension tool's drop steps back to them; with none left, back to picking). A refused inferred relation (line tool) is dropped silently. A line-to-line distance now makes its
  companion Parallel too (as the flat app does), only when not refused, in the same undo step, and deletes it again when the take-back rule says the
  solve could not take it; a Parallel that fails for another reason is said on the status line, the distance kept.
  A menu choice that makes several constraints (Fix on several picks, Equal on three lines) skips one refused as implied (often implied by one made
  earlier in the same choice) and keeps the others; it says "Already implied" only when every one is refused. Any other failure still takes back the
  ones made. Unfix's undo makes each Fix again with the old number, so the backend does not check them.

## Converged means `result_code` 0; the slot's chords (DIDSA-CAD sketch DOF plan part 4, P4-II, 9 Dec 2026)

- **`converged` is `result_code == 0`** (every point finite, every measured dimension holding). The backend no longer calls a redundant answer (code 4 / 5) converged: every shape tool
  now makes an independent set, and a constraint whose every point is pinned (origin, external references, Fixed points) is left out of the solve and checked against the pins (a
  violated one is named in `solver_reported_failed_constraint_ids`). A new constraint the solver answers redundant for, with nothing moved, is refused (422 `redundant_constraint`).
- **A slot has two construction chords**, a-b across centre 1 and c-d across centre 2. `SlotResponse` (create and the `slots` list) carries `chord1_id` / `chord2_id`; they are lines
  in the sketch state like any other construction line. The slot's own constraints changed: no Tangent, no cross Equal Radius; instead each arc's end-radius tie, a Point on Line on
  each chord with chord 1 Perpendicular to the centreline, and line1 Parallel and Equal Length to the centreline. They are all in `structural_constraint_ids`.
  `shape_proposals.gd` counts the chords as the slot's own lines when they are present (an older backend sends none).
- **Files:** a slot saved before this does not load (the format needs `chord1_id`; no migration, the owner's decision). The repos' `.didsa` files were regenerated, this repo's
  `demo/assemblies/table/Frame_A.didsa` included (its mitred member had an Angle restating the others; that Angle was dropped).

## Origin references, O1 (DIDSA-CAD `docs/origin-scope.md` section 4; 10 Dec 2026)

- **Native files are `schema_version` 2.** The backend refuses version 1 (no migration, owner decision 3 Dec 2026). Every file shipped here
  (`assembly.didsa`, `demo/`, `tests/data/`, `tests/fixtures/`) was rewritten by DIDSA-CAD's `tools/origin_regen/regen.py --vr`; `main.gd`'s
  snapshot writes and accepts version 2 (`_SNAPSHOT_SCHEMA_VERSION`). A file saved by an older backend does not open until it is rewritten the same way.
- **One axis reference everywhere:** `{fixed_axis: "x"|"y"|"z"}`, `{edge_ref}` (a straight edge), `{face_ref}` (a cylindrical face's axis) or
  `{sketch_line_ref}`, exactly one. Pattern directions and axis, Surface / Move Face `direction_ref`, Move Body `rotation_axis`, Revolve's `axis` and
  a mate reference's new `axis_ref` take it. A Circular Pattern can now turn about a fixed axis.
- **Revolve:** create and PATCH take `axis` (an axis reference) or the old `axis_ref` (a Sketch Line, still accepted until DIDSA-CAD's O5a); both or
  neither on create is 422, neither on PATCH keeps the axis. The response carries `axis` and, when the axis is a Sketch Line, `axis_ref`. A fixed,
  edge or face axis must lie in the sketch plane, else 422 `invalid_axis_ref` with `reason: "axis_not_in_sketch_plane"`. This client sends `axis` since O5a (below); it sent `axis_ref` until then.
- **Origin point:** a point reference may be `{fixed_point: "origin"}` (three-point planes, a sketch origin, a mate).
- **Visibility:** `PATCH /document/parts/{id}/visibility` takes `origin_item_ids` (`origin`, `x`, `y`, `z`, `XY`, `XZ`, `YZ`) as well as the old plane
  fields, which keep working; the response and the Part row add `hidden_origin_items`. The native file stores `hidden_origin_items` only.
- `GET /health` lists `origin.references` in `api_features`.

## The sketch's part origin and axis lines, O2 (DIDSA-CAD `docs/origin-scope.md` section 5; 11 Dec 2026)

- **The origin Point sits at the part origin projected onto the sketch plane.** The frame does not change (`resolved_origin`, alignment, flip,
  turns, Pick origin still say where the sheet's `(0, 0)` and axes are); only the origin Point's local coordinates follow. On a fixed plane with
  no placement origin that is `(0, 0)` as before; on a face sketch whose frame sits at a corner it is wherever the part origin projects (the
  shipped `table/Frame_A.didsa` and `Frame_B.didsa` each have one at `(30, 0)`). This client reads the Point's coordinates for snapping and
  `is_origin` (`sketch_session.gd` `origin_id`), but `sketch_view.gd` `rebuild` drew the origin cross at sheet `(0, 0)` until O5a, which is now
  the frame, not the origin (O5a: the cross is a grey frame mark, the origin is the Point and the axis Lines).
- **Axis lines:** for every world axis parallel to the plane, a construction Line from the origin Point to a pinned tip Point 10 mm along the
  axis, listed in the sketch response's `world_axis_lines` (`{"x": line_id, ...}`; native key `world_axis_lines`, no version bump). They are
  ordinary entries of `lines` / `points` on the wire; this client held them as such until O5a, which keeps them apart (below). The tip and the Line
  cannot be moved, deleted, trimmed, split, offset, toggled or re-lengthened (422 `origin_geometry_locked`); nor can a constraint name a tip, or give an axis Line an
  Equal length or a Midpoint, or be a pattern or mirror source (an instance an older file holds with one can still be edited). An axis Line is
  usable in Coincident / Point on Line, Collinear, Parallel, Perpendicular, Angle, distances and as a mirror axis, and the backend's trim /
  extend / split treat it as infinite. New geometry landing on a tip (an offset, a trim or an extend ending at it) gets its own Point; the
  backend never reuses a tip. Drawing them infinite, never showing or snapping to the tips, and
  refusing the edits here is O5a's, done (`sketch_session.gd`, `sketch_view.gd`, `snap_resolver.gd`, `point_drag.gd`, `tests/helpers/fake_cad.gd`;
  the full handover is DIDSA-CAD `docs/origin-scope.md` 5.4, "Handed over by O2 to O5a").
- The refresh that places them runs on every sketch from the features listing, the sketch create, the sketch-origin and sketch-alignment
  PATCHes and `PATCH /sketch/sketches/{id}/orientation`. A plane redefined so an axis is no longer parallel removes an unused axis Line; a used
  one (a constraint on its tip, a mirror or pattern, a reference dimension, a feature or a mate) stays, pinned, with its direction and length,
  and the sketch feature reports a lost reference `world_axis_lines.<axis>` (reason `axis_not_parallel`).
- `GET /health` lists `origin.sketch_axes` in `api_features`.

## O5a in this client: tree contract v7, the axis lines kept apart, Revolve's `axis` (DIDSA-CAD `docs/origin-scope.md` section 10; 16 Dec 2026)

- **Assembly tree contract version 7** (`tests/fixtures/assembly_tree_vectors.json`, a copy of DIDSA-CAD's `docs/assembly-tree/vectors.json`; `occurrence_tree_model.gd`). A part's Origin folder holds
  **seven** items: `origin_point` (key `#point:origin`), `origin_axis` x / y / z (`#axis:x` ...), then `default_plane` xy / xz / yz (`#plane:xy` ...). The live input
  `live.origin_items_hidden` (`{origin, x, y, z, xy, xz, yz}`, booleans) replaces `default_planes_hidden`; the model ignores the old name. The picker rule of the scope's D5 is client-side
  and has no vectors. `build_tree.gd` fills `origin_items_hidden` from the session switches: **"Origin, axes"** (`Visibility.ORIGIN_AXES`) hides the point and the three axes, **"Ref. planes"**
  (`Visibility.REFERENCE_PLANES`) the three planes; the PARTS tab's eyes toggle the same two switches (a row eye toggles its switch, the Origin folder's sets both). These are session
  display switches: nothing is sent to the backend's visibility route (this client never sent `reference_planes` / `hidden_origin_items`).
- **The sketch's axis geometry stays apart** (`sketch_session.gd`): `world_axis_lines` is read from the sketch's export (the whole geometry is ingested from it, so with no export there are no lines either), the axis Lines go to `axis_lines` (id -> `{a, b, construction, axis}`) and
  the tips to `axis_tips`; neither is in `lines` / `points` / `point_xy` / `free_point_ids`, so tests and tools that count or index a sketch's lines read only the user's. The origin Point stays in
  `points` at its own coordinates (the projected part origin); `is_origin` is true for the Point and the tips, `is_axis_line(id)` / `is_origin_geometry(id)` tell the rest.
  `all_lines()` hands the drag projector every line including the axis Lines (their tips pinned).
- **Picking and snapping:** an axis Line is weighed after every other curve (`nearest_entity`) and wins only if closer by `AXIS_PICK_TIE_MARGIN` (1e-9, Flutter's `_axisPickTieMargin`), so a Line the
  user drew on an axis wins the tie; a tip is never picked or snapped to. `snap_resolver.gd` snaps onto an axis Line along its **whole infinite length** (target `{kind: "line", id}`, so a tap
  is held by a point-on-line), never onto a tip, losing ties to other curves; a Line started at the origin does not snap to its own axis Line.
- **Drawing** (`sketch_view.gd`): the axis Lines are drawn across the sheet window (clipped to it, dashed) in the axis colours (X red, Y green, Z blue; picked = accent, hovered = lightened), re-clipped
  when the window moves by a quarter of its smaller side; the old origin cross at the frame's `(0, 0)` is a **grey frame mark**, not the origin.
- **Refused here before anything is sent:** dragging, moving, deleting, toggling construction on, Fix on, Equal length / Midpoint / Horizontal / Vertical on an axis Line (the menu does not offer them); an
  axis Line's drag starts a pinned hold ("held in place"). The backend's own refusal is 422 `origin_geometry_locked` (`tests/helpers/fake_cad.gd` returns it for a PATCH / PUT / DELETE at an axis Line or tip, and
  records the attempt in `locked_attempts`; the real backend is in `tests/e2e_sketch_axes.gd`).
- **Revolve sends `axis`**, not `axis_ref`: `part_features.gd` `revolve_request` posts `"axis": {"sketch_line_ref": {sketch_id, entity_type: "line", entity_id}}`. **Helix is untouched**: its `axis_ref`
  is a plane reference (`PlaneRef`), a different field. VR sends none of the transition fields of the scope's 4.2 (`hidden_reference_planes`, `reference_planes_hidden`, `reference_planes`, `reference_plane_ids`).
- **Not built in O5a:** a dimension to an axis Line (the Dimension tool offers no ghost for a picked axis Line; the backend would take such a distance, nothing here sends it), the picks of the origin
  point and axes in the 3D scene, mates and measure to them (O5b), (the Z axis in a sketch is not a gap: the backend lists no line when Z is the sheet's normal, as on an XY-parallel sketch).

## O5b in this client: the Origin picked in 3D, in mates and in Measure, Mate to origin (DIDSA-CAD `docs/origin-scope.md` sections 7, 8 and 10; 16 Dec 2026)

- **What a pick is on the wire.** `origin_pick.gd` `wire_ref(item)`: the point `origin` is `{"point_ref": {"fixed_point": "origin"}}`, an axis `x` / `y` / `z` is `{"axis_ref": {"fixed_axis": "x"}}`, a plane `XY` / `XZ` / `YZ` is
  `{"plane_ref": {"fixed_plane": "XY"}}` (upper case; the tree's keys spell them `plane:xy`, `item_of_key` upper-cases). Measure sends `{"occurrence_id", "origin_item": "origin|x|y|z|XY|XZ|YZ"}` in place of `subshape_ref`
  (exactly one of the two: `measure_tool.gd` `entity_ref`). A feature's axis (Revolve, Pattern, Move Face, Move Body) is an `AxisRef`: `{"fixed_axis": "z"}`.
- **Mates** (`mates_tool.gd`): `build_create_payload` sends `point_ref` / `axis_ref` / `plane_ref` with the picked occurrence's id, and for the assembly's own Origin `occurrence_id: ""` (the root's own content). A mate of one
  occurrence's origin to the root's is two picks. The occurrence is the part a solve moves: `_choose_driven` never names the root. A Width mate's mid-plane takes `{"fixed_plane"}` for an Origin plane side
  (`mid_side`); a Symmetric mate's mirror plane is a `plane_ref`; a gear, rack-and-pinion, screw or limit mate refuses an Origin pick here (the backend has no use for one), a Width or Symmetric one takes only an Origin plane. The `occurrence_id: ""` of
  a pick is allowed only for an Origin item (`_validate_pick`): picking the root's own faces is still refused. A stored mate's `axis_ref` / `point_ref` / `plane_ref` is read by `highlight_for`: a `fixed_*` Origin
  point or axis is lit in 3D (`world_origin.gd`), a `fixed_plane` is listed as skipped "an Origin plane" (planes are not drawn in 3D), a `sketch_line_ref` axis "a sketch line", an edge or face axis is lit as that edge or face.
- **Mate to origin** (`mates_tool.gd` `mate_to_origin(owner, occurrence_id, label)`): writes the component's own pose first (`PATCH /parts/{owner}/occurrences/{occ}` `transform`), then `POST /parts/{owner}/occurrences/{occ}/mate-to-origin`
  (201, the list of mates it made, three COINCIDENT plane mates), `document_changed`, adopts the backend's poses, re-reads `GET /parts/{owner}/mates`. Refused here before anything is sent (`OriginPick.mate_to_origin_refusal`, the
  same words in the tree's bar): the assembly itself, a grounded component (D1: "Float it first"), a nested one (the route takes a top-level occurrence only), a pattern copy, Relax all mates on. The backend's 422s are
  `occurrence_is_fixed`, `mate_solve_did_not_converge`, `already_mated_to_origin` (all said in words by `_friendly_error`). It is in the World tree's bar (`occurrence_tree_model.gd` `actions_for` id `mate_origin`, after Frame; the view drops it for the table's PARTS tab and a room's tree, whose bars have no room for another label), nowhere else (not in the tool wheel).
  **O7:** the World tree's bar asks the root `GET /health` once (`occurrence_tree_view.gd` `_ask_origin_mates`, remembered per server, forgotten by its `configure_backend`; `_request_json(..., at_root)` skips the `/document` prefix) and leaves Mate to origin out when the backend answered without `origin.mates` in `api_features`; until it has answered, and when it cannot be reached (asked again after 30 seconds at the earliest: a bar is rebuilt on every selection; an answer still on its way from the server that was set aside is dropped and the new one is asked), the button stays (an older backend's 404 is still said in words). Asked only when the selected row would show the button.
  **A manual mate of a grounded component to the assembly's own Origin** (a pick with `occurrence_id ""` and a grounded component) is refused in `create_mate` before anything is sent (`MatesTool.grounded_to_own_origin`, the words of `mate_to_origin_refusal`: "Can't mate X to the origin: grounded: Float it first."); the backend stores such a mate and never solves it. Two picks only (Width and Symmetric mates are not looked at); also under Relax all mates, since the sandbox solves the mate when the parts return and it could not converge.
- **The World tree's Origin rows (D5).** Pressing the row of any part's Origin item (the tree draws the seven as row kind `plane`) is a pick only while the Mates tool or Measure (not a local-only one) is on
  (`occurrence_tree_view.gd` `origin_pick_tool`), with the row's own occurrence id (`item_of_key`, `owner_of_key`); otherwise it stays read-only and the status line says what would make it pickable. The design table's feature pickers keep the
  other parts' rows locked, as DIDSA-CAD's `AssemblyPicker.takesOtherPartsOrigin` does only for mates and Measure.
- **Picking in 3D.** The Origin has no collider: `origin_pick.gd` `hit` tests a ray against the point (a ball, twice the reach) and the three axis segments by hand, as `plane_markers.gd` does its planes (the point wins inside its
  reach, else the axis passed nearest; reach `0.02` m). The part's own Origin on the design table is `origin_axes.gd` (`pick`, `set_hover`, `set_chosen`); in the world `world_origin.gd` draws and tests the assembly's Origin (always, while
  the Mates tool or Measure is on), the component under the laser, the selected one and any whose item is picked or named by the selected mate (a face clearly nearer wins, `FACE_BIAS_M`). Origin planes are picked from the tree rows only.
- **Features** (`table_editor.gd`): Revolve's axis may be `origin:x|y|z` (`revolve_axis`; sent as `axis {fixed_axis}` by `part_features.gd` `axis_of`; refused before sending when the axis does not lie in the sketch's plane,
  `SketchMath.axis_in_plane`, 1e-6, the backend's `axis_not_in_sketch_plane`); Pattern's line picker also takes an Origin axis (`fixed_axis` for `direction_1` and the circular `axis`; `axis_refs()`); Move Face's "Pick axis" and Move Body's rotation
  (`rotation_axis` + `rotation_angle_degrees`, an angle of zero refused, the fields left out when "No turn") use the `pick_origin` state (`start_origin_pick`).
- **Read back, kept as made.** Edit on a Circular Pattern about a `fixed_axis` opens with it set; about an `edge_ref` or `face_ref` axis, a rectangular direction (or second direction) along an edge or face, Move Face's
  `direction_ref` of those kinds or a sketch line, and Move Body's `rotation_axis` of any kind but `fixed_axis` are shown as "made elsewhere (kept)" and sent back unchanged on Apply. Build rows say "along an edge", "a round face's axis", "about the X axis".
- **A dimension to an axis Line** (`sketch_session.gd` `_axis_ghosts`): a Point and an axis Line offer the perpendicular distance (`point_line_distance`), a Line not parallel to it the Angle (`angle`), against the infinite line, never the tip
  (`perp_spec` and `angle_spec` use the Line's extension; `_line_points` / `_pt` answer for an axis Line and its tip). Nothing for a parallel Line (the backend lists no distance between two lines for an axis Line), the origin Point, another axis Line or a circle.
  Checked against a live backend in `tests/e2e_sketch_axes.gd`: both constraints are taken.
- **Not built:** Origin planes drawn in 3D; other parts' Origins drawn while no picking tool is on; Mate to origin in the tool wheel; the Z axis in a sketch (by design, no line); pattern copies' own Origin as a pick in 3D (their rows are pickable in the tree).
- **Taking a Move Body's turn away on an edit:** `PATCH /move-body-features/{id}` ignores a field it is not sent and reads `rotation_axis: null` / `rotation_angle_degrees: null` as "keep what it has" (checked against the real backend: nulls left a 90 degree turn in place). The way to say "no turn" is `rotation_angle_degrees: 0.0` (the stored axis stays, inert); `move_body_tool.gd` `patch_body` sends that.

## Linked offsets: `offset_groups` (DIDSA-CAD `docs/bug-report-2026-12-16-plan.md` W1; backend W1a #476, Flutter W1b #477; this client: W1c, 17 Dec 2026)

The Offset tool's geometry stays tied to its source by one group per Offset command. What the design table reads and sends:

- **Read.** `offset_groups` on `POST .../solve-and-refresh` (and `GET .../offset-groups`): `[{id, number, source_entity_ids, offset_entity_ids, distance (signed), side (one sign per member), tangent_point_ids}]`. Written to the sketch's native file and to `GET .../export` only when there are some; absent from an older backend's answers (the session then has none). `sketch_session.gd` keeps them in `offset_groups` (id -> the backend's row), **never in `constraints`**: a group has no constraint id, so every route that takes a constraint id (`PATCH`, `DELETE`, `PUT .../label`) must not be sent a group's.
- **One label per group** (`dimension_items()`, `_offset_group_item`): a Line member is drawn as the offset's first end to its source (`perp`), an Arc or Circle member across the rim (`linear`, source rim Point to the offset's); the first member that can be drawn carries it. It shows the SIZE (`dimension_text` drops the sign) and is named `D<number> Offset <size>`. The backend keeps no label placement for a group (W1a's known limit), so the layout is automatic and the label is not draggable (`label_candidate` is `{}`).
- **Edit** (`edit_dimension` -> `_edit_offset_group`): `PATCH .../offset-groups/{id}` `{distance}`, signed, never 0 (the client refuses 0 first; the backend answers 400). A plain number keeps the members' side, a leading minus sends the other one (the flat app's rule). The answer is a solve result; the session then runs one `solve-and-refresh`. Undo PATCHes the old signed distance back. A solve that does not converge is kept and said, as for any edited dimension.
- **Delete on the label** dissolves the link: `DELETE .../offset-groups/{id}` (204; the geometry stays). No route re-makes a group, so Undo is the whole sketch put back: `GET .../export` taken first, its text sent as `PUT .../state` (the Point merge's undo; the export is the same `sketch_to_dict` and carries `offset_groups`). **The text, not the parsed JSON:** Godot reads every number as a float, and `sketch_from_dict` keeps a `numbers` entry only when it is an int, so a re-serialised snapshot would renumber every dimension. `cad_api.gd` now returns the answer's `text` beside `json` for this. With the export unreadable the Delete is refused (nothing dissolved: there would be no way back). A Delete that also selects geometry (or other constraints) has no Undo for the dissolve, as geometry deletes have none.
- **The Offset tool** sends `linked: true` on `POST .../lines/{id}/offset` and `.../arcs/{id}/offset` (the backend's default, said so a change of default does not unlink it). Its own Undo deletes the made Line or Arc, which dissolves the group.
- **What nothing in this client rewrites.** This client never builds a sketch's JSON: a native file is read and written as text or as a tree walked without picking keys (`native_compose.gd`, `cloud_remint.gd`, `project_save.gd`), the only whole-sketch write is a `PUT .../state` of text the backend itself made, and every other sketch edit is a route. So `offset_groups` passes through untouched; `tests/sketch_offset_groups.gd` pins it (compose, remint, stamp, the undo snapshot).
- **Not built here** (no new VR offset UI was asked for): a Linked switch on the Offset tool, a Dissolve entry, a saved label placement, and Undo of a trim / split / extend / Delete of a member that dissolved a group (it re-makes the geometry, not the link). A point drag's live preview uses the local projector, which does not know the groups: the offset follows once the drop is solved by the backend. Ellipses and Splines stay unlinked (backend scope).


## Extrude's ends, direction and open walls; thin Sweep (DIDSA-CAD `docs/extrude-worker-briefs.md`, "Agreed"; this client: brief E, 24 Dec 2026)

- `extrude-features` (create and PATCH) take `direction_ref` (an AxisRef), `end_type` (`distance` | `through_all` | `up_to_face`), `end_side` (`positive` | `negative` | `both`) and `end_ref`
  (`{face_ref}` | `{fixed_plane}` | `{plane_feature_id}`). On PATCH an explicit `null` clears `thickness`, `draft_angle`, `direction_ref`, `end_ref`. `sweep-features` take `thickness` and `thickness_direction`.
- An **open chain** needs `thickness` > 0; `thickness_direction` `outward` = Side 1 (left of the line as drawn), `inward` = Side 2, `symmetric` = both sides. A closed shape's `thickness` may be negative.
- The profile answer's `loops` (or its one `profile`) are what `profile_refs` chooses among; a ref names any entity of a profile's OUTER loop. `open_chain_ignored`: a closed shape won over an open line.
- `ExtrudeFeatureResponse.warnings` (`"<code>: <sentence>"`): the only place a left-out Extrude is said. `api_features`: `extrude.open_wall`, `extrude.direction`, `extrude.end_conditions`, `sweep.thin`.
- Errors are 422 with `detail.type` and, for some, `reason` or `with`; `CadApi.error_text` appends those in brackets and `PartFeatures._plain` words them.
- **Face numbers in an Edit:** `end_ref.face_ref` is numbered on the part as it was before the feature, so the end pick in an Edit shows the part rolled back first (as Fix does) and takes no pull until it has arrived.

Brief F, part 1 (24 Dec 2026):

- **`restore: true`** on an Extrude or Sweep PATCH saves without building, for putting old values back (`api_features`: `extrude.restore`). Only Undo sends it, and only when listed; an older backend gets the plain PATCH.
- **422 `reference_not_upstream`** (`field`: `end_ref` | `direction_ref`): a new or changed end or direction that comes after the feature in the tree. In an Edit such planes and sketches are not offered, and a direction's `edge_ref` is picked on the part rolled back to before the feature (the server numbers it that way).
- `SweepFeatureResponse.warnings`: as Extrude's. An older backend sends none, and then the Build row says nothing.

Brief H1 of the fabrications plan (31 Dec 2026):

- **`PUT .../fabrication-features/{id}/state`** takes the whole state each time. `"numbered": false` leaves the piece numbers out, which the table sends while a panel is open.
- **`POST .../mesh`** answers body by body; a body whose key is in `known` comes without its mesh. **`.../joint-options`** gives the ways to make one corner, each with its meshes.
- **`plane_type: "square_to_line"`** (`api_features`: `plane.square_to_line`): `along` as a sweep's path, and one of `through`, `at_fraction` (0 to 1, by length), `at_distance` (mm; 422 past the end). A PATCH that names one of the three lets go of the other two.
  `line_length`, `fraction_in_use` and `distance_in_use` come back; an edge's points in the glb run the way the server counts (checked by `e2e_square_plane`).
