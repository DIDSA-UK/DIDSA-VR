# Bug report of 2026-12-16 (VR): the Browser freezes on YouTube; open two tabs at start; the right-stick keyboard

Source: the owner's test report of 16 Dec 2026. The CAD-side items are in DIDSA-CAD `docs/bug-report-2026-12-16-plan.md`.
Code pointers were checked against `main` at `f208c7b`. Search for the named symbol if a line has drifted.

## Fixed on this branch (`claude/epic-cannon-g6ctic`)

- **The right thumbstick click opened only the number pad.** `main.gd` `_on_right_stick_click` called `open_for` with no options, so the
  keyboard fell back to its `numeric` mode. It now opens the full keyboard:
  - With the right laser on a Browser window (`controller.gd` `hover_panel()`, any node with `type_into_page`), it types straight into the
    page, as the Browser's "Aa" button does.
  - Anywhere else it is pre-filled with the model's scale, as before. The full layout's letters layer has the digit row, ".", "<-" and OK,
    so a scale is typed the same way.

  Test: `tests/popup_keyboard.gd` (the full layout; the Browser routing). README controls table updated.

## B1. The Browser freezes on YouTube (not reproduced here; most likely causes first)

The Browser (`scripts/browser_window.gd`) is a JPEG screencast of one headless-Chromium tab, reached through DIDSA-CAD `browser-relay`
(one WebSocket = one Chrome tab, `BROWSER_RELAY_MAX_SESSIONS` 2, container `mem_limit` 768m, `--disable-gpu`). `parse_incoming` knows only
screencast frames, `frameNavigated`, load events and errors.

1. **A link that opens a new window** (`target=_blank`, `window.open`) makes a Chrome tab nobody is attached to.
   - The client's socket stays on the old page, so frames stop and the window looks frozen.
   - The orphan tab is not in the relay's `_open_tabs`: it is never closed, does not count against the cap, and keeps playing YouTube in
     software. Each further click adds another one, and the relay host can run out of memory.
   - **Fix:** in `_send_startup_sequence`, `Page.addScriptToEvaluateOnNewDocument` with a script that makes `window.open(u)` navigate the same
     tab and sets `a[target]` to `_self` on click (capture phase). Also handle `Page.windowOpen` by navigating there.
   - **Relay:** close any tab it did not create (poll `/json/list`, or `Target.setDiscoverTargets` on the browser socket). Try Chrome's
     `--block-new-web-contents` under `--headless=new` and keep it only if it works.
2. **The page's renderer crashes or runs out of memory** (768 MB, software video).
   - **Fix:** handle `Inspector.targetCrashed` with "The page crashed: Reload" in the status line, and Reload re-navigates.
3. **A JavaScript dialog** (`alert`, `beforeunload`) blocks the page.
   - **Fix:** answer `Page.javascriptDialogOpening` with `Page.handleJavaScriptDialog {accept: true}`.
4. **Main-thread load on video pages.**
   - `_poll_relay` decodes every queued frame in one `_process`. **Fix:** ack every frame, but decode only the newest one per `_process`.
   - Add `everyNthFrame: 2` to `build_start_screencast_params`.
   - Send `mouseMoved` at most every 50 ms.
5. **Smaller fixes:**
   - Filter `frameStoppedLoading` to the top frame. Remember the id from a `frameNavigated` with no `parentId`; YouTube's iframes re-send
     `startScreencast` today.
   - Treat `Page.navigatedWithinDocument` as an address update. YouTube navigates without reloading, so the address bar goes stale.

**Tests:** extend `tests/browser_window.gd` (pure `parse_incoming` and the message builders):
- `windowOpen` navigates the same window;
- `targetCrashed` shows the message;
- a dialog is answered;
- only the newest of three queued frames is decoded;
- a subframe's stop does not restart the screencast.

A live-relay check needs a relay with Chromium, run by hand: say what was and was not run.

**Owner's answer (16 Dec 2026):** the relay runs on the owner's laptop in Docker Desktop. "Crash" means the VR Browser window freezes and
stops responding; the app itself keeps going. That fits causes 1 and 4 (a frozen screencast, a main-thread stall) better than a renderer
crash, and rules out a Pi memory limit as such. Docker Desktop still applies the compose file's `mem_limit` (768m) and its own VM memory
cap, so cause 2 stays possible: the fix for 2 is cheap, keep it. When reproducing, watch `docker stats` for the relay container while
clicking through YouTube.

## B2. Two tabs at start: https://www.didsa.uk and https://www.google.com

Today one window is one page. Nothing sets a start page: `_start_url` is `about:blank`, and no caller passes one.

**Recommended:** real tabs inside one Browser window.
- A tab is the per-connection state: `_ws`, `_next_id`, `_connected`, `_screencast_request_id`, `_texture`, url, title.
- Add a tab strip to the toolbar (`_build_content`) with the tab titles, + and x.
- Poll every socket, but only the **active** tab runs the screencast (`Page.stopScreencast` on the others), so two tabs cost one video stream.
- **Start tabs:** didsa.uk (active) and google.com. Make them a setting (`servers.cfg` / secrets, e.g. `browser_start_urls`), defaulting to
  those two.

**Relay:** two tabs per window means `BROWSER_RELAY_MAX_SESSIONS` 2 refuses a second Browser window. Raise the default to 4 and say so in
DIDSA-CAD `docker-compose.example.yml`. Check the 768m `mem_limit` against two idle pages plus one playing (`docker stats`); raise it in the
example if needed and say why (the owner's relay runs on a laptop in Docker Desktop, so memory is less tight than on a Pi).

**Tests:**
- start tabs from the setting;
- switching stops and starts the screencast;
- closing the last tab leaves an empty window, not a crash;
- the relay-cap refusal (4503) on a tab says so in its status.

**Docs:** `docs/servers.md` ("Setting up the Browser"), `docs/status.md`.

Order: B1 then B2, in one session. B1 is small and the likely cause of the freeze.

## Worker session brief (B1 + B2, one session)

Size: medium (two repos: the Godot client and the relay in DIDSA-CAD; protocol work with pure tests, plus a hand check against a real
relay). After the session, its PRs get `/code-review high` and the fix commit `/code-review medium`.

```
Repos DIDSA-UK/DIDSA-VR (Godot 4.7 VR client, GDScript) and DIDSA-UK/DIDSA-CAD (the browser-relay service lives there). Read
DIDSA-VR CLAUDE.md, docs/status.md, tests/README.md, docs/servers.md ("Setting up the Browser") and
docs/bug-report-2026-12-16-browser-plan.md (B1, B2, the owner's answer). Start from main once branch claude/epic-cannon-g6ctic is
merged (until then, from that branch).

Problem (owner, 16 Dec 2026): in the VR Browser, opening a YouTube link freezes the window (it stops responding; the app keeps
running). The relay runs on the owner's laptop in Docker Desktop. Also: the Browser should open with two tabs, https://www.didsa.uk
(active) and https://www.google.com.

B1 (do first): in scripts/browser_window.gd, keep new windows in the same tab (Page.addScriptToEvaluateOnNewDocument that turns
window.open and target=_blank into same-tab navigation; handle Page.windowOpen); handle Inspector.targetCrashed ("The page crashed:
Reload"); answer Page.javascriptDialogOpening; decode only the newest queued frame per _process (ack all); everyNthFrame 2; throttle
mouseMoved to 50 ms; filter frameStoppedLoading to the top frame; treat Page.navigatedWithinDocument as an address update. In the
relay (DIDSA-CAD browser-relay), close Chrome tabs it did not create.
B2: real tabs in one Browser window (per-tab socket state, a tab strip with titles, + and x, only the active tab screencasts), start
tabs from a setting browser_start_urls defaulting to the two above; relay default BROWSER_RELAY_MAX_SESSIONS 4 and the compose example.

Tests: extend tests/browser_window.gd with every case listed under B1/B2 "Tests" in the plan; relay tests in DIDSA-CAD for closing
foreign tabs and the new cap. Run DIDSA-VR tests/ci.sh and the relay's tests. Try a real relay (DIDSA-CAD docker compose, or the relay
run directly with Chromium) and YouTube by hand if you can, with `docker stats` open; say exactly what was and was not run. Never claim
it works on the headset. Update docs/status.md and docs/servers.md in DIDSA-VR. Commit on your branches, push, open one PR per repo.
```

