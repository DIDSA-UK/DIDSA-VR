# DIDSA Design Tools VR: working notes

(The name is a placeholder. The repo and the docs still say DIDSA-VR / DIDSA VR in places.)

Godot 4.7 (Mobile renderer, OpenXR) VR client for DIDSA-CAD. GDScript only; no addons and no `godot-xr-tools` (deliberate). **One exception: the OpenXR Vendors plugin** (Meta passthrough and the Quest manifest) for the standalone Android build, fetched by `tools/install_vendors_plugin.sh`, never committed (`docs/android-build.md`).
The CAD backend and the flat Flutter app live in `DIDSA-UK/DIDSA-CAD`; this repo is a client of its REST API.

## Read first

1. `docs/status.md`: what is built, what is verified, what is open. Update it when that changes.
2. `docs/README.md`: index of every doc. The full old build log is `docs/status-history/status-log.md`.
3. `docs/backend-api-notes.md` before touching anything that calls the backend.
4. `tests/README.md` before adding or running tests.
5. **Planning or building a feature:** DIDSA-CAD `docs/how-we-build.md` is the standard method for both repos (planner, manager, workers, reviews).

## Layout

- `scripts/`: `main.gd` (scene root), `controller.gd` (all hand input), `two_hand_model.gd`, tools (`mates_tool`, `measure_tool`, `section_tool`, `colour_tool`), windows (`*_window.gd` on `diegetic_panel.gd`), `locomotion.gd`.
- `scripts/tree/`: the occurrence tree component (C6): `occurrence_tree_view.gd` (rows, pool, bottom bar, Find, remembered rows, room context) driven by `occurrence_tree_scope.gd` (World, Table PARTS, Room), and `occurrence_tree_model.gd` (the pure rules). `assembly_tree_window.gd` is its World window; the table's PARTS tab is `design_table/table_tree_window.gd`; a room's docked tree (Room scope, C7) is `room/room_tree_window.gd`.
- `scripts/room/`: Assembly Rooms (clipped sub-assembly workspaces): manager, registry, clip, handles, console, edit, world preview.
- `scripts/design_table/`: the part-modelling console (sketch, constraints, features); `cad_api.gd` is its backend client. `table_sight.gd` is what of the part is in view (a part larger than the table is cut off at its edges).
- `scripts/design_table/sketch3d/`: the 3D sketch without its scene (rules, run, words; the entry is `session.gd`), the flat app's `client/lib/sketch3d/` in GDScript. Places are `PackedFloat64Array` (doubles). On the table (G2): `table_sketch.gd` is the entry (hand, pad, view, choosing, at rest beside it); every guess about reach, widths and text sizes is in `feel.gd`.
- `scripts/design_table/fabrication/`: frames of steel and aluminium sections on the table (the flat app's `client/lib/fabrication/` in GDScript): `table_frame.gd` is the entry, `frame_in_world.gd` the open frame at true size in the room, `frame_run.gd` the run and its calls, `frame_state.gd` what is stored; every guessed size and colour is in `look.gd`.
- `scripts/ui/`: wrist tablet (`tablet_registry.gd`, `tablet_pages.gd`), theming (`didsa_ui_theme.gd`), shader FX.
- `scripts/hidden_bodies.gd`: the bodies a part has saved hidden, taken out of what is drawn (the whole part is kept beside it).
- `scripts/hidden_selection.gd`: a selected part that is hidden, drawn see-through in the world (the design table's BUILD rows: `design_table/table_ghost.gd`).
- `scripts/thumbnail_store.gd`: kept pictures of opened files (the landing's Continue tile; drawn by `room/room_thumbnail.gd` `render_model`, S4).
- `scripts/cloud/`: server projects (S3, hardened in S4: chunked resumable upload, local copy size limit): `cloud_project.gd` (scan, sync, conflict choices, opening) over a visible mirror folder in Documents, `cloud_manager.gd` (what main.gd and the screens use), the store client and transport, private sync state, remint twin (`docs/server-projects.md`). A store's **name** (what its files are filed under) is not its address: `store_names.gd`, `store_mover.gd`, `unsent_elsewhere.gd`, and `landing/store_settings.gd`, which every change of the store's address goes through (H4).
- `scripts/landing/`: the first screen (a state of `main.gd`'s world): logo, rocket garden, launcher, tips (`landing.gd` is the entry; scope in `docs/landing-scope.md`). `DIDSA_NO_LANDING=1` turns it off for tests.
- `scripts/session/`: live sessions (P2a, P4, `docs/live-sessions.md`): `session_client.gd` (the WebSocket to the hub), `session_manager.gd` (Host / Join / End, hub discovery, view tokens), `session_publisher.gd` (the presenter's state), `session_observer.gd` (the observer's applier), `session_protocol.gd`, `qr_encoder.gd` (the join QR code); P2b: `session_presence.gd` (what you send), `session_avatars.gd` (the others drawn), `session_navigation.gd` (Go to / Follow / Gather) and `comfort_vignette.gd`; P4: `session_cursor.gd` (the observer's drone cursor), `session_own_view.gd` (own-view edits and Reset my view; nothing is sent), `session_marks.gd` (Share, Ping, Look here, Raise hand). Hooks live in a marked block of `main.gd`; the role gating is `main.apply_session_role`.
- `scripts/motion/`: constrained-drag projector and benchmarks. `shaders/`: clip, grid, glass-wall and effect shaders.
- `demo/`: models and assemblies shipped in the APK (1:1 glb, `importer="keep"`; credits in `demo/CREDITS.md`, rules in `demo/README.md`).
- `ui/logo/`: the DIDSA logo traced from the artwork (SVG, 3D glb; how to redo it in `ui/logo/source/`). `icon.svg` is its emblem.
- `tools/`: `qr_roundtrip/` (an independent decoder checking the join QR code), `setup_test_env.sh` (Godot, Xvfb/Mesa, the backend's conda env, Flutter: everything the test suites need) and `start_backend.sh` (a throwaway local backend for e2e), `install_vendors_plugin.sh` (the pinned OpenXR Vendors plugin) and `android/` (the Quest export preset example, the optional cleartext overlay). The Quest APK: `docs/android-build.md`.
- `spikes/`: throwaway measurements for the owner's devices (`spikes/README.md`); the voice spike is its own Godot project using TwoVoip from `tools/install_voip_plugin.sh` (fetched, never committed; not used by the app). The Cardboard spike's scene is `scenes/spikes/` with `.phone` overrides in `project.godot`.
- `ui/themes/`: theme presets. `lab/ui_lab.tscn`: UI sandbox (F6, no headset). `tests/`: headless, render and live-backend tests.

## Commands

```
GODOT=/path/to/godot tests/run_all.sh        # headless suite (script and parse errors)
GODOT=/path/to/godot tests/ci.sh             # what CI runs: also fails on any `false` SMOKE assertion
GODOT=/path/to/godot tests/ci_render.sh      # render tests (needs Xvfb + Mesa)
GODOT=/path/to/godot tests/ci_e2e.sh         # needs a running DIDSA-CAD backend; list in tests/e2e_ci_list.txt
```

CI pins Godot 4.7.2 (`.github/workflows`). The renderer is `mobile`; physics runs at 90 Hz.

## Rules that have bitten before

- Any test that instantiates `scenes/main.tscn` must first set `main.secrets_file_path` to a nonexistent file, or it reads the real `secrets.cfg` and POSTs to the configured backend. `await process_frame` after `add_child`.
- Never commit `secrets.cfg`, `export_presets.cfg` or anything under `models/` (git-ignored).
- Backend native units are millimetres; Godot reads glTF as metres (`spawn_scale` 0.001).
- The server does not stop cycles or unknown Part ids when adding occurrences; the client must.
- Say what you could not verify. Headless tests cannot judge feel, fake a real grip press, or render for real. Testing on the headset is ongoing and informal, so the repo does not record which features have been checked by hand: do not write "works on the headset" unless the owner says so.
- The app starts on the landing, not the start-up import of `assembly.didsa`. Tests (and any `e2e_*` run by hand) need `DIDSA_NO_LANDING=1`; the scripts in `tests/` set it.
- Adding a test file: add it to `tests/run_all.sh` and a row in `tests/README.md`; live-backend tests also go in `tests/e2e_ci_list.txt`.

## Naming

Older docs and commits use three label schemes. **Milestones 0-4** (Sep-Oct 2026: engine, import, design table, windows, assembly tools), **Phases 5-7** (design-table depth), and **R0-R4** (Assembly Rooms). The README does not use them; `CHANGELOG.md` maps them to dates.
`docs/status.md` section names quoted by other docs mean headings in `docs/status-history/status-log.md`.
