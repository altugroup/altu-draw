# Parity: how the two apps are kept the same

The web app (TypeScript) is the reference. The iPad app (Swift) is a port.
Three mechanisms check that the port behaves the same, from the smallest
piece to the whole app (docs/PLAN.md §2 items 3–5):

| # | Mechanism | Checks | Lives in |
|---|---|---|---|
| 1 | **Logic vectors** | Every pure function and state machine of the engine: the same JSON input must give the same output. | [`fixtures/logic/`](../fixtures/logic/README.md) (engine), [`fixtures/codec/`](../fixtures/README.md) (board format) |
| 2 | **Golden renders** | The renderer: the same board and camera must give the same picture, within a tolerance. | [`fixtures/golden/`](../fixtures/golden/README.md) |
| 3 | **Behaviour scenarios** | The app as a user meets it: each browser check has a twin on the iPad. | `web/e2e/*.mjs`, listed [below](#3-behaviour-scenarios) |

[conformance.md](conformance.md) tracks the spec item by item with a Web and
an iOS status column; this file is about the machinery.
[platforms.md](platforms.md) says which behaviour is shared at all.

Rule (PLAN §2): spec and tests change first, then both apps, in the same
pull request. A change to engine behaviour on the web shows up as a changed
vector file or picture in the diff, and the Swift tests fail until the port
follows.

## 1. Logic vectors

Language-neutral JSON: `{name, fn, input, expected, tolerance?}` per case,
one file per function, an `index.json` naming the TypeScript file and symbol
of each. 151 function ids, 1,380 cases. The format, the number tolerance
(1e-9 by default) and the list of what is not vectored are in
[fixtures/logic/README.md](../fixtures/logic/README.md).

| | Web | iPad |
|---|---|---|
| Source of truth | The TypeScript engine in `web/src/app/_lib`. `pnpm fixtures:logic` runs it over the cases in `tools/src/fixtures/logic/cases/` and writes the expected values. | Never writes vectors. |
| Runner | Vitest: `web/src/test/logic/logic-vectors.test.ts` loads every file under `fixtures/logic` and asserts the engine reproduces each case; `web/src/test/logic/fns/*.ts` maps a function id to the call. | XCTest in `ios/CanvasEngine/Tests/CanvasEngineTests`: one data-driven test that walks `fixtures/logic`, looks each `fn` up in a Swift table (id → closure from decoded input to encodable output) and compares with the same tolerance rule. Runs on macOS with `swift test` — no simulator. |
| Command | `pnpm test` | `pnpm ios:test-engine` |
| Stale check | `pnpm fixtures:logic:check` fails if regenerating changes any file (run in CI). | The test fails for a function id in `index.json` (scope `shared`) that the Swift table lacks, so a new web function cannot be forgotten. Until the port is complete, an explicit "not yet ported" list in the test keeps the gap visible; it must be empty by the end of phase 5. |
| Finding the files | `web/src/test/fixtures.ts` resolves `<repo>/fixtures`. | From `#filePath` up to the repository root (the package is always built inside the monorepo); no copies, no bundle resources. |

How a function is ported: keep the name (`geometry.distanceToSegment` →
`distanceToSegment` in `Geometry.swift`), register it under the same id,
run the tests. Classes with state (`history.History`,
`strokeCapture.StrokeCapture`, `gestures.GestureTracker`, …) are vectored as
op sequences; the Swift table entry replays the ops. The clock and the id
source are injected (`fixtures/logic/README.md` § Time, § New ids).
`boardEngine.session` — whole sessions of pointer and key events against the
real engine — is the last to pass and the closest thing to the browser
checks that runs without a UI.

Every id is shared. The old device-to-device merge ids (`libraryReplica.*`, `lww.isNewerThanVersion`, four `boardReplica.*` helpers) went with the sync they served; `boardReplica.BoardReplica` is the board merge both apps use (board-format §9), and `library.resolveParent` is the library's cycle rule.

## 2. Golden renders

36 pictures: the 12 sample boards × 3 views (`fit`, `home`, `zoom`), 800 ×
600 at device pixel ratio 2, with the camera of each in
`fixtures/golden/index.json`. Parameters, views and the diff tool:
[fixtures/golden/README.md](../fixtures/golden/README.md).

| | Web | iPad |
|---|---|---|
| Source of truth | The web renderer. `pnpm fixtures:golden` renders each board on the dev-only page `/dev/golden` in a headless browser and stores the screenshots. | Never writes goldens. |
| Runner | `pnpm fixtures:golden:check` renders again and compares pixel for pixel (threshold 0, ratio 0: the web renderer is deterministic). | XCTest: decode `fixtures/boards/<board>.json`, render with the Core Graphics renderer into a 1600 × 1200 sRGB bitmap with the camera and grid flag from `index.json`, compare with the stored PNG using the same rule as `tools/src/fixtures/golden/diff.ts`; on failure attach the rendered picture and the diff picture to the test result. The ink layers render in `CanvasEngine` on macOS; boards with text or LaTeX need the app's text layer and run in the simulator. |
| Tolerance | Exact against the same browser build; threshold 48, at most 1% of pixels against another build. | Proposed: threshold 48, at most 1% of pixels. Calibrate when the renderer exists (phase 4). |
| Finer check | — | The draw lists in `fixtures/logic/render/` pin every drawing call (path, width, colour, alpha, shadow, transform) exactly, so the picture comparison only has to absorb rasteriser differences. |

The stored pictures come from Chromium today; rendering them with WebKit
(which draws with Core Graphics, like the iPad) is one command away and
should happen before phase 4 (`fixtures/golden/README.md` § How they are
made).

## 3. Behaviour scenarios

The web app has 364 browser checks in seven Playwright scripts
(`web/e2e/*.mjs`; how to run them: docs/DEVELOPMENT.md). Each check that
applies to both apps gets an XCUITest twin with the same id in its name
(`test_run_003_…`), so the two columns of conformance.md can be filled from
test results.

| | Web | iPad |
|---|---|---|
| Runner | Node scripts driving headless Chrome against `next dev`; each prints `PASS`/`FAIL` per check. Baseline 364/364. They need the local Supabase stack; each script signs in with a fresh account made through the admin API (`web/e2e/lib.mjs`, tests only). | XCUITest in the `Canvas` scheme on an iPad simulator; touches and Pencil input are synthesised (`XCUICoordinate`, and the engine's own input entry points where XCUITest cannot produce an event, e.g. coalesced Pencil samples or Pencil double-tap). |
| Checks that apply | All 364. | **Shared**: must have a twin. **Shared (pointer device)**: the behaviour is shared but is driven by a mouse wheel, hover, double-click or cursor; the twin needs a pointer device and may be covered by a `boardEngine.session` vector instead of XCUITest. **Web only**: no twin. |

Before writing a twin, check whether the scenario is already a
`boardEngine.session` case (drawing, shapes, hold-to-snap, eraser, palm
rejection, Pencil-only, pinch, fill, select, text, undo, images, keys). If
it is, the engine half is proven by the vector and the XCUITest only has to
show that the UI reaches the engine: the toolbar button, the gesture
recogniser, the menu.

### The checks

Generated by `pnpm parity` from the scripts' `check("name", …)` calls;
`pnpm parity:check` fails when this table is out of date. Ids are
`<suite>-<number in source order>`: append new checks at the end of a suite
to keep earlier ids stable. Where a check applies is decided in
`tools/src/fixtures/parity.ts` from [platforms.md](platforms.md):

- **`account.mjs`** is the two-device suite (two browser contexts signed in
  to one account): sign-in, the library, saving, catching up, offline,
  conflicts, pictures, stickers, compaction, trash, a second account,
  sign-out (rebuild-spec §14.6, §17). Its checks are shared scenarios: the
  iPad twin runs two app instances, or one app against a second client
  that talks to the server directly.
- **Web only — data from before accounts**: the import of the web app's old
  local data (rebuild-spec §17.6). The iPad app never had any.
- **Web only — browser**: page metadata, DOM focus and ARIA, CSS mechanics,
  tabs and browser storage, the console (platforms §0, §1 mechanics, §3).
  The outcome behind some of them is still shared (for example "no errors").
- **Shared (pointer device)**: wheel, hover, cursor and double-click
  (platforms §2.4, §6.6, §8.1: shared, with a mouse or trackpad attached).

One call site is not in the list: `stage2b.mjs` "a cancelled image drag
reverts" sits in an `if` that is false in the baseline run, so it has never
counted towards the total.

<!-- parity:checks:start (generated by `pnpm parity`; do not edit) -->

| Suite | Checks | Shared | Shared (pointer device) | Web only |
|---|---:|---:|---:|---:|
| `run.mjs` | 51 | 48 | 1 | 2 |
| `run2.mjs` | 11 | 4 | 4 | 3 |
| `dbl.mjs` | 12 | 8 | 3 | 1 |
| `stage2.mjs` | 119 | 115 | 1 | 3 |
| `stage2b.mjs` | 17 | 16 | 0 | 1 |
| `stage3.mjs` | 130 | 118 | 3 | 9 |
| `account.mjs` | 62 | 53 | 0 | 9 |
| `plan.mjs` | 124 | 110 | 0 | 14 |
| `hosted.mjs` | 9 | 0 | 0 | 9 |
| `social.mjs` | 44 | 27 | 0 | 17 |
| `library.mjs` | 34 | 30 | 0 | 4 |
| `signin.mjs` | 21 | 19 | 0 | 2 |
| `math.mjs` | 7 | 5 | 0 | 2 |
| `autocomplete.mjs` | 16 | 14 | 0 | 2 |
| `teaching.mjs` | 23 | 22 | 0 | 1 |
| `safety.mjs` | 21 | 20 | 0 | 1 |
| **Total** | **701** | **609** | **12** | **80** |

| Id | Check | Applies to | Why not shared |
|---|---|---|---|
| `run-001` | canvas page opens | Shared |  |
| `run-002` | title | Web only | page metadata |
| `run-003` | mouse draws a stroke and it is saved | Shared |  |
| `run-004` | board has version 1 and freehand geometry | Shared |  |
| `run-005` | stroke width = size 1.5 board units, white, pen | Shared |  |
| `run-006` | Cmd+Z undoes the first stroke (step 0 = loaded board) | Shared |  |
| `run-007` | Cmd+Shift+Z redoes | Shared |  |
| `run-008` | Cmd+Y redoes | Shared |  |
| `run-009` | Undo button enabled | Shared |  |
| `run-010` | a tap commits a one-point dot | Shared |  |
| `run-011` | Shift+drag pans and does not draw | Shared |  |
| `run-012` | L then drag makes a line | Shared |  |
| `run-013` | C makes a circle stored as centre+radius | Shared |  |
| `run-014` | a tap with a shape tool stores nothing | Shared |  |
| `run-015` | S makes a square extending in drag direction | Shared |  |
| `run-016` | R makes a right triangle | Shared |  |
| `run-017` | G makes a triangle | Shared |  |
| `run-018` | hold-to-snap turns a held circle into a circle | Shared |  |
| `run-019` | held line snaps and keeps following the pointer | Shared |  |
| `run-020` | H draws with the highlighter in its own colour, size and opacity | Shared |  |
| `run-021` | quick colour applies to new strokes | Shared |  |
| `run-022` | stroke eraser removes touched strokes | Shared |  |
| `run-023` | one undo restores the whole sweep | Shared |  |
| `run-024` | eraser inside a circle does not erase its ring | Shared |  |
| `run-025` | Ctrl+wheel up zooms in | Shared (pointer device) | wheel |
| `run-026` | O returns to start (100%) | Shared |  |
| `run-027` | Pencil-only flags empty before a pen | Shared |  |
| `run-028` | pen draws | Shared |  |
| `run-029` | first pen arms Pencil-only | Shared |  |
| `run-030` | Pencil notice shown | Shared |  |
| `run-031` | Pencil-only: one finger does not draw | Shared |  |
| `run-032` | two-finger pinch zooms | Shared |  |
| `run-033` | pinch drew nothing | Shared |  |
| `run-034` | pen draws with a palm resting | Shared |  |
| `run-035` | Pencil only tile turns it off and records the choice | Shared |  |
| `run-036` | finger draws with Pencil-only off | Shared |  |
| `run-037` | second finger aborts the finger stroke (nothing committed) | Shared |  |
| `run-038` | a palm's finger stroke is discarded when the pen lands | Shared |  |
| `run-039` | Clear board empties it | Shared |  |
| `run-040` | Clear board is one undo step | Shared |  |
| `run-041` | choosing a shape closes the dropdown | Shared |  |
| `run-042` | outside pointerdown closes the dropdown | Shared |  |
| `run-043` | reload keeps the board | Shared |  |
| `run-044` | after reload nothing to undo yet | Shared |  |
| `run-045` | draw after reload | Shared |  |
| `run-046` | first change after reload can be undone back to the loaded board | Shared |  |
| `run-047` | holding at the stroke start draws a straight line from the press point to the lift | Shared |  |
| `run-048` | a start hold that never moves away stays a dot | Shared |  |
| `run-049` | pen and highlighter keep their own colour | Shared |  |
| `run-050` | a highlighter stroke drawn after a pen stroke is painted beneath it | Shared |  |
| `run-051` | no console errors | Web only | browser console |
| `run2-001` | hover shows the brush preview | Shared (pointer device) | hover and cursor |
| `run2-002` | leaving the canvas hides the preview | Shared (pointer device) | hover and cursor |
| `run2-003` | Alt + wheel down grows the brush by size steps | Shared (pointer device) | wheel |
| `run2-004` | plain wheel pans without zooming | Shared (pointer device) | wheel |
| `run2-005` | ? shows key caps | Shared |  |
| `run2-006` | Escape closes the dropdown | Shared |  |
| `run2-007` | Escape returns focus to the trigger | Web only | DOM focus |
| `run2-008` | finger tap on Undo right after Pencil activity is blocked | Shared |  |
| `run2-009` | finger tap with no recent Pencil activity works | Shared |  |
| `run2-010` | toggling Pencil only in one tab updates the other | Web only | browser tabs and storage |
| `run2-011` | no console errors | Web only | browser console |
| `dbl-001` | double-click on an image activates it (Delete shows) | Shared (pointer device) | mouse buttons |
| `dbl-002` | the double-click's click specks are removed | Shared (pointer device) | mouse buttons |
| `dbl-003` | one press deactivates the image | Shared |  |
| `dbl-004` | …and draws nothing | Shared |  |
| `dbl-005` | Pencil double-tap on an image does not activate it | Shared |  |
| `dbl-006` | …and its two dots stay | Shared |  |
| `dbl-007` | Escape deactivates it | Shared |  |
| `dbl-008` | two quick pen taps on empty board stay as two dots | Shared |  |
| `dbl-009` | double-click on a text box switches to the Text tool | Shared (pointer device) | mouse buttons |
| `dbl-010` | Backspace deletes the active image | Shared |  |
| `dbl-011` | undo brings it back | Shared |  |
| `dbl-012` | no page errors | Web only | browser console |
| `stage2-001` | fill colours the smallest shape containing the tap | Shared |  |
| `stage2-002` | tap outside the small one fills the big one | Shared |  |
| `stage2-003` | fill is painted on the canvas | Shared |  |
| `stage2-004` | each fill is one undo step | Shared |  |
| `stage2-005` | tapping the empty board fills nothing | Shared |  |
| `stage2-006` | a closed freehand loop can be filled | Shared |  |
| `stage2-007` | circle drawn | Shared |  |
| `stage2-008` | marquee over part of a circle's ring selects it | Shared |  |
| `stage2-009` | Escape clears the selection | Shared |  |
| `stage2-010` | marquee inside a circle (not touching the ring) selects nothing | Shared |  |
| `stage2-011` | selection frame shows around the selection | Shared |  |
| `stage2-012` | Backspace deletes the selection | Shared |  |
| `stage2-013` | …as one undo step | Shared |  |
| `stage2-014` | undo clears the selection | Shared |  |
| `stage2-015` | a press on a stroke selects and moves it | Shared |  |
| `stage2-016` | the move is one undo step | Shared |  |
| `stage2-017` | corner drag scales the selection uniformly | Shared |  |
| `stage2-018` | toolbar Delete deletes the selection | Shared |  |
| `stage2-019` | a finger drags a stroke in Select | Shared |  |
| `stage2-020` | …and does not pan the board | Shared |  |
| `stage2-021` | copy puts the marker on the system clipboard | Shared |  |
| `stage2-022` | copy is stored for other tabs | Web only | browser tabs and storage |
| `stage2-023` | paste on another board adds the copied strokes | Shared |  |
| `stage2-024` | pasted items get fresh ids | Shared |  |
| `stage2-025` | paste is centred on the pointer | Shared |  |
| `stage2-026` | after paste the Select tool is on with the items selected | Shared |  |
| `stage2-027` | paste is one undo step | Shared |  |
| `stage2-028` | a different clipboard text pastes no board content | Shared |  |
| `stage2-029` | cut removes the selection | Shared |  |
| `stage2-030` | …and it pastes back | Shared |  |
| `stage2-031` | T makes a text box and focuses it | Shared |  |
| `stage2-032` | text is saved | Shared |  |
| `stage2-033` | new box is 260 × 80 at zoom 1, font 18 | Shared |  |
| `stage2-034` | one undo reverts the whole editing session | Shared |  |
| `stage2-035` | the next undo removes the box | Shared |  |
| `stage2-036` | redo brings the text back | Shared |  |
| `stage2-037` | an empty box is deleted when editing stops | Shared |  |
| `stage2-038` | …and leaves no empty undo step (undo reverts the typing before it) | Shared |  |
| `stage2-039` | Text tool: tapping a box edits it | Shared |  |
| `stage2-040` | the box grows to fit its content | Shared |  |
| `stage2-041` | colour while editing recolours the box | Shared |  |
| `stage2-042` | tapping the board stops editing | Shared |  |
| `stage2-043` | Text tool tap on empty board creates a box | Shared |  |
| `stage2-044` | the grip moves the box | Shared |  |
| `stage2-045` | LaTeX renders with KaTeX | Shared |  |
| `stage2-046` | LaTeX tile toggles back to raw text | Shared |  |
| `stage2-047` | double-click a text box edits it | Shared (pointer device) | mouse buttons |
| `stage2-048` | the pill saves the selection as sticker 1 | Shared |  |
| `stage2-049` | stickers are numbered 1..12 in the drawer | Shared |  |
| `stage2-050` | a new sticker reuses the lowest free number | Shared |  |
| `stage2-051` | placing from the drawer closes it | Shared |  |
| `stage2-052` | placing from the drawer adds the content | Shared |  |
| `stage2-053` | …centred in the view | Shared |  |
| `stage2-054` | a digit with no longer number places at once | Shared |  |
| `stage2-055` | after placing, Select is on with the sticker selected | Shared |  |
| `stage2-056` | “1” waits for a possible second digit, then places sticker 1 | Shared |  |
| `stage2-057` | two digits place sticker 12 once | Shared |  |
| `stage2-058` | an unknown number… “99” places 9 then 9 (9 exists), never 99 | Shared |  |
| `stage2-059` | sticker 1 is not placed before 600 ms | Shared |  |
| `stage2-060` | a pasted 2-page PDF adds two images | Shared |  |
| `stage2-061` | PDF pages go behind the ink | Shared |  |
| `stage2-062` | pasted PDF on an empty board starts at (0, 0) | Shared |  |
| `stage2-063` | pages sit side by side with a 6% gap | Shared |  |
| `stage2-064` | later pages are behind earlier ones | Shared |  |
| `stage2-065` | page aspect ratio kept | Shared |  |
| `stage2-066` | rendered as JPEG | Shared |  |
| `stage2-067` | the first page becomes active (layer buttons show) | Shared |  |
| `stage2-068` | no progress card left | Shared |  |
| `stage2-069` | Layer down is disabled at the very back? (first page is not at the back) | Shared |  |
| `stage2-070` | ] moves the active image across the ink to the front | Shared |  |
| `stage2-071` | [ moves it back behind the ink, frontmost there | Shared |  |
| `stage2-072` | Layer down button moves it behind the other page | Shared |  |
| `stage2-073` | Layer down is disabled at the very back | Shared |  |
| `stage2-074` | a layer change is one undo step | Shared |  |
| `stage2-075` | a pasted image continues the column below the content | Shared |  |
| `stage2-076` | …with a 6% gap below the lowest edge | Shared |  |
| `stage2-077` | small PNG kept unchanged | Shared |  |
| `stage2-078` | a dropped image is centred on the drop point | Shared |  |
| `stage2-079` | the next dropped file moves 48 px down and right | Shared |  |
| `stage2-080` | drop width is clamp(0.8 × view, 360, 1000) | Shared |  |
| `stage2-081` | an unsupported file shows the error card | Shared |  |
| `stage2-082` | the error card dismisses | Shared |  |
| `stage2-083` | the image grip moves the active image | Shared |  |
| `stage2-084` | toolbar Delete removes the active image | Shared |  |
| `stage2-085` | the first PDF of several pages asks “How should pages be laid out?” | Shared |  |
| `stage2-086` | …choosing Horizontal keeps it in localStorage | Web only | browser tabs and storage |
| `stage2-087` | a later PDF does not ask and uses the kept layout (side by side) | Shared |  |
| `stage2-088` | with Vertical chosen in Settings, a PDF's pages go in one column with a 6% gap | Shared |  |
| `stage2-089` | while a sticker is dragged out it follows the pointer and the drawer fades | Shared |  |
| `stage2-090` | dropping it on the board places it centred on the drop point | Shared |  |
| `stage2-091` | …the drawer closes, and Select is on with the dropped sticker selected | Shared |  |
| `stage2-092` | dropping it back on the drawer places nothing and the drawer stays open | Shared |  |
| `stage2-093` | an eraser sweep removes the strokes and text boxes it touches (a LaTeX box too), never an image | Shared |  |
| `stage2-094` | one undo brings back the sweep's strokes and text boxes together | Shared |  |
| `stage2-095` | a box just typed in is erased with no editor left, and one undo brings it back with its typing | Shared |  |
| `stage2-096` | while a palette colour is dragged over the toolbar, the quick colours make room where it would land | Shared |  |
| `stage2-097` | dropping it between two quick colours adds it there | Shared |  |
| `stage2-098` | the quick colours are saved to the account | Shared |  |
| `stage2-099` | the palette stays open and the active colour is unchanged | Shared |  |
| `stage2-100` | a quick colour dragged along the toolbar moves there | Shared |  |
| `stage2-101` | a quick colour dropped on the trash under the toolbar is removed | Shared |  |
| `stage2-102` | the trash target goes when the drag ends | Shared |  |
| `stage2-103` | a quick colour dropped back on the palette is removed | Shared |  |
| `stage2-104` | with eight quick colours, a palette colour dropped on one replaces it | Shared |  |
| `stage2-105` | “+” under My colours adds a typed colour, and it becomes the active colour | Shared |  |
| `stage2-106` | a custom colour drags onto the toolbar like a built-in one | Shared |  |
| `stage2-107` | holding a custom colour opens its editor, and Delete removes it from My colours | Shared |  |
| `stage2-108` | the last quick colour cannot be removed | Shared |  |
| `stage2-109` | Settings → Reset colours to defaults brings back the six quick colours and empties My colours, on the account too | Shared |  |
| `stage2-110` | ⋯ → Background opens the panel with the six papers, Square grid chosen | Shared |  |
| `stage2-111` | choosing Lined, Cream, Large, Strong and the margin line stores them with the board | Shared |  |
| `stage2-112` | the board is painted in the chosen colour | Shared |  |
| `stage2-113` | default white ink is stored as #ffffff but shown near-black on light paper, swatch too | Shared |  |
| `stage2-114` | undo takes back the stroke but not the background | Shared |  |
| `stage2-115` | the background is kept after a reload | Shared |  |
| `stage2-116` | the Grid tile switches the paper to Blank and back, saved with the board | Shared |  |
| `stage2-117` | a typed hex colour becomes the background | Shared |  |
| `stage2-118` | a new board gets the last background chosen on this device | Shared |  |
| `stage2-119` | no console errors | Web only | browser console |
| `stage2b-001` | dragging a text corner resizes the box, top-left fixed | Shared |  |
| `stage2b-002` | …font size unchanged | Shared |  |
| `stage2b-003` | a box never gets smaller than 130 × 44, opposite corner fixed | Shared |  |
| `stage2b-004` | a resize is one undo step | Shared |  |
| `stage2b-005` | Size while editing sets font size max(18, 4 × size) | Shared |  |
| `stage2b-006` | …as one undo step | Shared |  |
| `stage2b-007` | image resize keeps the aspect ratio and the top-left | Shared |  |
| `stage2b-008` | image resize stops at 36 screen px wide | Shared |  |
| `stage2b-009` | an image resize is one undo step | Shared |  |
| `stage2b-010` | Pencil-only: a finger in Select does not move ink | Shared |  |
| `stage2b-011` | …and selects nothing (it pans) | Shared |  |
| `stage2b-012` | import progress shows “Rendering pages k/80…” | Shared |  |
| `stage2b-013` | over 80 pages: the warning card | Shared |  |
| `stage2b-014` | …and exactly 80 pages were added | Shared |  |
| `stage2b-015` | pages are laid out up to 4 wide | Shared |  |
| `stage2b-016` | the whole file is one undo step | Shared |  |
| `stage2b-017` | no console errors | Web only | browser console |
| `stage3-001` | description “An infinite whiteboard.” | Web only | page metadata |
| `stage3-002` | robots noindex, nofollow | Web only | page metadata |
| `stage3-003` | viewport-fit=cover without user-scalable/maximum-scale | Web only | page metadata |
| `stage3-004` | light colour scheme declared | Shared |  |
| `stage3-005` | Hanken Grotesk, then system-ui, sans-serif; antialiased | Shared |  |
| `stage3-006` | tab title is “{name} · Canvas” | Web only | page metadata |
| `stage3-007` | board background black | Shared |  |
| `stage3-008` | default tool Draw with Pen | Shared |  |
| `stage3-009` | default shape Freehand | Shared |  |
| `stage3-010` | default colour white | Shared |  |
| `stage3-011` | hints off by default | Shared |  |
| `stage3-012` | default size 1.5 | Shared |  |
| `stage3-013` | default opacity 100% | Shared |  |
| `stage3-014` | default zoom 100% | Shared |  |
| `stage3-015` | grid and LaTeX on by default | Shared |  |
| `stage3-016` | Pencil only off by default | Shared |  |
| `stage3-017` | toolbar controls in spec order | Shared |  |
| `stage3-018` | All boards is a link | Shared |  |
| `stage3-019` | toolbar icons, sizes and stroke widths | Shared |  |
| `stage3-020` | tooltips: All boards, Undo, Redo | Shared |  |
| `stage3-021` | Select tooltip | Shared |  |
| `stage3-022` | Fill tooltip | Shared |  |
| `stage3-023` | Undo and Redo disabled with nothing to undo | Shared |  |
| `stage3-024` | Delete hidden with nothing active | Shared |  |
| `stage3-025` | the shape trigger shows a chevron (12 px, stroke 3) | Shared |  |
| `stage3-026` | toolbar look (#0e1020, 1 px #2a2f45, 12 px radius, 5 px padding, 2 px gap) | Shared |  |
| `stage3-027` | toolbar shadow 0 12 32 black 60% | Shared |  |
| `stage3-028` | toolbar never wraps and scrolls sideways | Shared |  |
| `stage3-029` | toolbar centred, 12 px from the top | Shared |  |
| `stage3-030` | icon button 34 × 34, 8 px radius; disabled 38% + not-allowed | Shared |  |
| `stage3-031` | active tool #2b44b7 with white, 11 px padding, weight 600, 34 px | Shared |  |
| `stage3-032` | divider 1 × 22, #2a2f45, 4 px margins | Shared |  |
| `stage3-033` | quick swatch 20 px, 2 px #0e1020 border, active ring + halo | Shared |  |
| `stage3-034` | inactive swatch has a 1 px #2a2f45 ring | Shared |  |
| `stage3-035` | dropdown trigger: 34 px, 9 px padding, 4 px gap, 0.82 rem, weight 600 | Shared |  |
| `stage3-036` | 180 ms transitions on background, colour, transform, shadow | Shared |  |
| `stage3-037` | hover #1a1f3a / #eceef7 and 1 px lift | Shared (pointer device) | hover and cursor |
| `stage3-038` | keyboard focus ring 2 px #7f92e8, 1 px offset | Web only | DOM and CSS |
| `stage3-039` | no transitions with reduced motion | Shared |  |
| `stage3-040` | ? shows a key cap after each tool | Shared |  |
| `stage3-041` | shape trigger shows its key instead of the chevron | Shared |  |
| `stage3-042` | key cap look | Shared |  |
| `stage3-043` | key cap on the active tool: white border 26%, white 16% | Shared |  |
| `stage3-044` | shape options in order with their keys | Shared |  |
| `stage3-045` | dropdown is a listbox labelled by its trigger, marked expanded | Web only | DOM and CSS |
| `stage3-046` | dropdown sits 6 px below the trigger, portalled to body, fixed | Shared |  |
| `stage3-047` | current option selected, #2b44b7, weight 600 | Shared |  |
| `stage3-048` | option rows 8 × 12 padding, 6 px radius, 500, 8 px gap, 120 ms | Shared |  |
| `stage3-049` | panel look (#0e1020, #2a2f45, 12 px, 6 px padding, min 160, 2 px gap) | Shared |  |
| `stage3-050` | choosing an option closes it and focuses the trigger | Shared |  |
| `stage3-051` | choosing a shape switches to Draw | Shared |  |
| `stage3-052` | ⋯ opens a dialog named after the trigger | Shared |  |
| `stage3-053` | tiles in order with their icons | Shared |  |
| `stage3-054` | Size row shows the ⌥ scroll hint | Shared |  |
| `stage3-055` | sliders Size, Opacity, Zoom named Brush size / Brush opacity / Board zoom | Shared |  |
| `stage3-056` | menu panel 300 px wide, 8 px padding, 4 px gap | Shared |  |
| `stage3-057` | slider row look | Shared |  |
| `stage3-058` | label 4.4 em at 70%, value 44 px centred tabular, accent #2b44b7 | Shared |  |
| `stage3-059` | tile look (60 px, 8 × 4, 8 px, #151a30, 0.72 rem, 600) | Shared |  |
| `stage3-060` | tiles: 3 columns, 4 px gap | Shared |  |
| `stage3-061` | LaTeX tooltip | Shared |  |
| `stage3-062` | Pencil only tooltip | Shared |  |
| `stage3-063` | toggle-on tile #2b44b7 / white | Shared |  |
| `stage3-064` | Clear board hover: rgba(224,82,82,0.16) / #f3a6a6 | Shared (pointer device) | hover and cursor |
| `stage3-065` | Back to start resets the zoom and keeps the menu open | Shared |  |
| `stage3-066` | Grid tile toggles the grid | Shared |  |
| `stage3-067` | Shortcuts closes the menu and toggles hints off | Shared |  |
| `stage3-068` | Clear board closes the menu and asks inline | Shared |  |
| `stage3-069` | …with Clear and Cancel | Shared |  |
| `stage3-070` | Cancel keeps the board | Shared |  |
| `stage3-071` | marquee selected the stroke (Delete shows) | Shared |  |
| `stage3-072` | Escape with a popover open closes it… | Shared |  |
| `stage3-073` | …and keeps the selection | Shared |  |
| `stage3-074` | …and returns focus to the trigger | Web only | DOM focus |
| `stage3-075` | Escape with the dropdown open keeps the selection | Shared |  |
| `stage3-076` | a second Escape clears the selection | Shared |  |
| `stage3-077` | Escape with a menu open does not stop text editing | Shared |  |
| `stage3-078` | the next Escape stops editing | Shared |  |
| `stage3-079` | palette: 15 colours in order | Shared |  |
| `stage3-080` | picking a colour keeps the popover open | Shared |  |
| `stage3-081` | palette look: 12 px padding, 24 px swatches, 3 px border, 5 px gap, 244 px wrap | Shared |  |
| `stage3-082` | outside pointerdown closes the popover at once | Shared |  |
| `stage3-083` | drawer 300 px, 8 px padding | Shared |  |
| `stage3-084` | save button disabled look and tooltip without a selection | Shared |  |
| `stage3-085` | empty state text in #8a90a8 at 0.74 rem | Shared |  |
| `stage3-086` | account dot: 7 px, green once everything is saved | Shared |  |
| `stage3-087` | account panel: min(300, vw − 32) wide, 14 px padding, 10 px gaps | Shared |  |
| `stage3-088` | account heading #eceef7 0.85 rem 700 | Shared |  |
| `stage3-089` | Sign out button 38 px, 14 px, 8 px, 0.85 rem 700, #151a30 | Shared |  |
| `stage3-090` | the account panel says everything is saved | Shared |  |
| `stage3-091` | a finger on a slider right after Pencil activity changes nothing | Shared |  |
| `stage3-092` | …and with no recent Pencil activity it works | Shared |  |
| `stage3-093` | board notice card bottom-left, 14 px in | Shared |  |
| `stage3-094` | card look | Shared |  |
| `stage3-095` | card shadow | Shared |  |
| `stage3-096` | stack: 8 px gaps, only cards take clicks, ≤ min(460, width − 28) | Shared |  |
| `stage3-097` | dismiss × at 15 px, 60% | Shared |  |
| `stage3-098` | notice stack offsets include the safe-area insets | Shared |  |
| `stage3-099` | the notice dismisses | Shared |  |
| `stage3-100` | More tools panel stays inside a 420 px window | Shared |  |
| `stage3-101` | Stickers panel stays inside a 420 px window | Shared |  |
| `stage3-102` | Account panel stays inside a 420 px window | Shared |  |
| `stage3-103` | More colours panel stays inside a 420 px window | Shared |  |
| `stage3-104` | toolbar ≤ viewport − 24 px | Shared |  |
| `stage3-105` | key v → Select | Shared |  |
| `stage3-106` | key k → Fill | Shared |  |
| `stage3-107` | key d → Pen | Shared |  |
| `stage3-108` | key x → Stroke eraser | Shared |  |
| `stage3-109` | key H → Highlighter | Shared |  |
| `stage3-110` | key p → Pen | Shared |  |
| `stage3-111` | key l → Line and Draw | Shared |  |
| `stage3-112` | key s → Square and Draw | Shared |  |
| `stage3-113` | key c → Circle and Draw | Shared |  |
| `stage3-114` | key g → Triangle and Draw | Shared |  |
| `stage3-115` | key r → Right Triangle and Draw | Shared |  |
| `stage3-116` | key f → Freehand and Draw | Shared |  |
| `stage3-117` | a letter with Alt is ignored | Shared |  |
| `stage3-118` | a letter with Ctrl is ignored | Shared |  |
| `stage3-119` | T switches to Text and opens a box | Shared |  |
| `stage3-120` | typing in a box does not trigger shortcuts | Shared |  |
| `stage3-121` | the account panel offers the source code in a new tab | Shared |  |
| `stage3-122` | O goes back to start | Shared |  |
| `stage3-123` | rendered LaTeX is shown taller than the stored height | Shared |  |
| `stage3-124` | a Select press below the stored height but on the shown formula selects the box | Shared |  |
| `stage3-125` | the selection frame covers the shown height | Shared |  |
| `stage3-126` | a marquee over only the lower part of the formula selects it | Shared |  |
| `stage3-127` | double-click on the shown formula edits the box | Shared (pointer device) | mouse buttons |
| `stage3-128` | leaving mid-stroke saves at once, stroke included | Shared |  |
| `stage3-129` | the title returns to “Canvas” | Web only | page metadata |
| `stage3-130` | no console errors | Web only | browser console |
| `account-001` | signed out, the app shows the sign-in page | Shared |  |
| `account-002` | a canvas link asks for sign-in too | Web only | browser navigation |
| `account-003` | the sign-in page links to the source code | Shared |  |
| `account-004` | the email carries a 6-digit code | Shared |  |
| `account-005` | …and no link to click | Shared |  |
| `account-006` | a wrong code is refused with a message | Shared |  |
| `account-007` | the right code signs in to an empty library | Shared |  |
| `account-008` | the session survives a reload | Shared |  |
| `account-009` | a canvas created on A appears in B's library | Shared |  |
| `account-010` | a rename on A reaches B | Shared |  |
| `account-011` | a new folder and a move into it reach B | Shared |  |
| `account-012` | …and B's top level now shows only the folder | Shared |  |
| `account-013` | a canvas drawn on A opens on B with its stroke | Shared |  |
| `account-014` | B gets A's next stroke when its tab comes back to the front | Shared |  |
| `account-015` | …and within 30 s on its own while it stays open | Shared |  |
| `account-016` | a change arriving mid-stroke is merged without breaking the stroke being drawn | Shared |  |
| `account-017` | both devices hold the same strokes in the same order | Shared |  |
| `account-018` | a stroke carries the precision of the zoom it was drawn at (3 at 100%) | Shared |  |
| `account-019` | item ids are 16 hex characters | Shared |  |
| `account-020` | offline: the changes wait on the device | Shared |  |
| `account-021` | …and the account menu says so | Shared |  |
| `account-022` | …and B does not have them yet | Shared |  |
| `account-023` | offline edits are still there after the page is opened again | Shared |  |
| `account-024` | after reconnecting they reach B | Shared |  |
| `account-025` | strokes drawn on both devices at once all survive, in the same order | Shared |  |
| `account-026` | delete on A against a later edit on B: the edit wins on both | Shared |  |
| `account-027` | edit on A against a later delete on B: the delete wins on both | Shared |  |
| `account-028` | …and the two boards are the same | Shared |  |
| `account-029` | a stroke drawn just before the tab closes still reaches the server | Shared |  |
| `account-030` | an opaque PNG is stored as a JPEG named by its SHA-256 | Shared |  |
| `account-031` | the same picture pasted twice is stored once | Shared |  |
| `account-032` | the stored bytes hash to the file's name | Shared |  |
| `account-033` | the board has one board_files row for it | Shared |  |
| `account-034` | the picture shows up on B | Shared |  |
| `account-035` | …downloaded and drawn there | Shared |  |
| `account-036` | …and kept in B's device cache | Shared |  |
| `account-037` | a sticker saved on A is in B's account | Shared |  |
| `account-038` | …and in B's sticker drawer as number 1 | Shared |  |
| `account-039` | deleting it on B removes it on A | Shared |  |
| `account-040` | before 100 patches the board has no snapshot | Shared |  |
| `account-041` | past 100 patches the board is written back as one snapshot | Shared |  |
| `account-042` | B catches up through the snapshot to the same board | Shared |  |
| `account-043` | saving goes on after it | Shared |  |
| `account-044` | a device that has never seen the board opens it complete | Shared |  |
| `account-045` | a canvas deleted on B closes on A with a notice | Shared |  |
| `account-046` | on the server it is in the trash, not gone | Shared |  |
| `account-047` | …and its picture is kept while it is there | Shared |  |
| `account-048` | another account's library is empty | Shared |  |
| `account-049` | opening the first account's canvas link shows 'Board not found' (sharing off) or 'You need access' (sharing on) | Shared |  |
| `account-050` | the server gives it nothing of the first account's: rows, board changes or files | Shared |  |
| `account-051` | old local canvases and folders are imported into the account on first sign-in | Web only | data from before accounts |
| `account-052` | the old board comes over whole: strokes, text and its picture as a file | Web only | data from before accounts |
| `account-053` | old stickers come too | Web only | data from before accounts |
| `account-054` | the old local data is left untouched | Web only | data from before accounts |
| `account-055` | a second device importing the same old data makes no duplicates | Web only | data from before accounts |
| `account-056` | the import runs once per device | Web only | data from before accounts |
| `account-057` | the account menu shows who is signed in | Shared |  |
| `account-058` | sign-out removes the session and this device's copy of the account | Shared |  |
| `account-059` | …and stays signed out after a reload | Shared |  |
| `account-060` | the other device stays signed in | Shared |  |
| `account-061` | a page of handwriting encodes and decodes in the browser, byte for byte, in well under a frame budget of 100 ms | Web only | browser measurement |
| `account-062` | no page errors | Web only | browser console |
| `plan-001` | without ALTU_HOSTED, “/” leads to the app at /app | Web only | browser navigation |
| `plan-002` | …and the sign-in page shows no terms line (there are no terms of this operator's to link) | Shared |  |
| `plan-003` | billing off: a fourth canvas is accepted by the server | Shared |  |
| `plan-004` | billing off: a fifth canvas is made in the app, no paywall | Shared |  |
| `plan-005` | billing off: Settings has Account, Export, Imports, Colours and About, and no Subscription | Shared |  |
| `plan-006` | Settings → Account shows the address and Change email / Delete account | Shared |  |
| `plan-007` | Settings → Export has “Export everything” | Shared |  |
| `plan-008` | the export is a zip named altu-draw-export-<date>.zip | Shared |  |
| `plan-009` | it holds a README, the library, and every canvas as .acb and .json | Shared |  |
| `plan-010` | an exported .acb decodes with the codec and encodes back byte for byte | Shared |  |
| `plan-011` | the JSON form holds the same canvas | Shared |  |
| `plan-012` | the library tree lists every canvas with its files | Shared |  |
| `plan-013` | no request of the export went to the web server | Web only | web server route |
| `plan-014` | billing on: the server refuses a fourth canvas with 402 / PT402 / plan_limit_canvases | Shared |  |
| `plan-015` | …but a folder is never refused | Shared |  |
| `plan-016` | at the limit, New board opens the paywall and makes nothing | Shared |  |
| `plan-017` | the paywall has the yearly plan selected | Shared |  |
| `plan-018` | …shows the yearly price with its monthly equivalent, and the monthly price | Shared |  |
| `plan-019` | …the trial, and the price after it, on the order button | Shared |  |
| `plan-020` | …that it renews, where to cancel, and that VAT is included | Shared |  |
| `plan-021` | …and says before the purchase what happens after cancelling: nothing deleted, 3 stay editable, the rest read-only, no new ones over the limit | Shared |  |
| `plan-022` | …opened at the limit it starts by saying what the free plan allows, and the server's refusal uses the same word | Shared |  |
| `plan-023` | …and nothing on it speaks of a limit on pictures (none is set) | Shared |  |
| `plan-024` | …and points to the Terms and the Privacy Policy | Shared |  |
| `plan-025` | the price charged is the most prominent text on the sheet | Shared |  |
| `plan-026` | selling directly: the start-at-once request is a box that is not ticked, and the order button waits for it | Web only | buying on the web |
| `plan-027` | the monthly order button states the price | Shared |  |
| `plan-028` | the paywall can be dismissed, and the library is as it was | Shared |  |
| `plan-029` | billing on: Settings has Account, Export, Imports, Colours, Subscription and About | Shared |  |
| `plan-030` | Settings → Subscription on the free plan: the plan, the count, and a way to the paywall | Shared |  |
| `plan-031` | the paywall opens from Settings too | Shared |  |
| `plan-032` | in Swedish: Inställningar with Konto, Exportera, Import, Färger, Prenumeration and Om | Shared |  |
| `plan-033` | …Byt e-postadress, Radera konto, Exportera allt | Shared |  |
| `plan-034` | the Swedish paywall carries the required wording | Shared |  |
| `plan-035` | the Swedish delete dialog carries the required wording | Shared |  |
| `plan-036` | with a subscription, a fourth canvas is made and saved, no paywall | Shared |  |
| `plan-037` | Settings → Subscription shows the plan and its date | Shared |  |
| `plan-038` | bought through Apple: seller Apple, Apple's helper text, Manage → Apple subscriptions, Withdraw → reportaproblem.apple.com | Shared |  |
| `plan-039` | Delete account warns that Apple keeps billing | Shared |  |
| `plan-040` | bought on the web from the operator: plan, seller, Manage subscription and “Withdraw from contract here” | Shared |  |
| `plan-041` | lapsed: a board among the three most recent still opens, is drawn on and saved | Shared |  |
| `plan-042` | lapsed: Settings says the subscription ended, that every board is still there, and that the 3 edited last stay editable | Shared |  |
| `plan-043` | lapsed with four boards: exactly one is marked read-only in the library | Shared |  |
| `plan-044` | lapsed: export still gives every canvas | Shared |  |
| `plan-045` | lapsed: only making another canvas is refused | Shared |  |
| `plan-046` | subscribed with five boards: none is read-only | Shared |  |
| `plan-047` | Plus ends: the server makes exactly the two least recently edited read-only, with no client asking | Shared |  |
| `plan-048` | the library marks exactly those two as read-only | Shared |  |
| `plan-049` | Rename is disabled for a read-only board | Shared |  |
| `plan-050` | …and enabled for an editable one | Shared |  |
| `plan-051` | the server refuses a rename of a read-only board: 403 / PT403 / board_read_only | Shared |  |
| `plan-052` | …but lets it be moved or reordered | Shared |  |
| `plan-053` | the server refuses a patch to a read-only board: 403 / PT403 / board_read_only | Shared |  |
| `plan-054` | a read-only board shows the notice, in the lawyer's words | Shared |  |
| `plan-055` | …with Subscribe and Export, and the tools give way to “Read-only” | Shared |  |
| `plan-056` | drawing, typing, pasting and undo change nothing on a read-only board | Shared |  |
| `plan-057` | …and nothing is queued or sent | Shared |  |
| `plan-058` | it can still be looked around (the board itself is untouched) | Shared |  |
| `plan-059` | Subscribe on the notice opens the paywall | Shared |  |
| `plan-060` | Export on the notice exports everything, read-only boards included | Shared |  |
| `plan-061` | an editable board shows no notice and has its tools | Shared |  |
| `plan-062` | …and is drawn on and saved as before | Shared |  |
| `plan-063` | editing does not change which boards are read-only (the set is frozen) | Shared |  |
| `plan-064` | subscribing again: the server makes every board editable at once | Shared |  |
| `plan-065` | …and the notice is gone | Shared |  |
| `plan-066` | …and board A is drawn on and saved | Shared |  |
| `plan-067` | the next lapse chooses afresh: A and E were edited last, then D | Shared |  |
| `plan-068` | the open board A is editable now: no notice | Shared |  |
| `plan-069` | the library marks B and C | Shared |  |
| `plan-070` | deleting an editable board does not make a read-only one editable: still two | Shared |  |
| `plan-071` | while over the limit nothing can be restored: the paywall opens | Shared |  |
| `plan-072` | a read-only board can be deleted; with three left the server makes all editable | Shared |  |
| `plan-073` | …and the library marks none | Shared |  |
| `plan-074` | board C, read-only a moment ago, is drawn on and saved | Shared |  |
| `plan-075` | offline: the stroke is on the device and waits to be sent | Shared |  |
| `plan-076` | back online after Plus ended: the server refuses the edit (PT403), and it is set aside without holding the queue up | Shared |  |
| `plan-077` | …the stroke is still on the board on this device | Shared |  |
| `plan-078` | …and the board says why: read-only, and that the change is on this device only | Shared |  |
| `plan-079` | …and no more can be drawn on it | Shared |  |
| `plan-080` | after a reload the change and the notice are still there | Web only | browser navigation |
| `plan-081` | this device's export holds the change the server refused | Shared |  |
| `plan-082` | signing out with changes that are on this device only warns first, with Export and Sign out anyway | Shared |  |
| `plan-083` | …Export opens Settings → Export, and nobody was signed out | Shared |  |
| `plan-084` | …in Swedish too, and the board's notice | Shared |  |
| `plan-085` | subscribing again sends it | Shared |  |
| `plan-086` | …and the notice goes away | Shared |  |
| `plan-087` | with everything saved, signing out asks as before, without the warning | Shared |  |
| `plan-088` | old boards beyond the free limit: the library says how many were not imported, and why | Shared |  |
| `plan-089` | …in Swedish too | Shared |  |
| `plan-090` | signing out with old boards held back keeps the old data in the browser and forgets that it was imported | Shared |  |
| `plan-091` | after subscribing, signing in again imports the rest; no notice, nothing doubled | Shared |  |
| `plan-092` | the delete dialog says where it goes and for how long, not “can't be undone” | Shared |  |
| `plan-093` | Recently deleted lists what was deleted, with the days left | Shared |  |
| `plan-094` | Restore puts a canvas back (also on a lapsed plan, while there is room) | Shared |  |
| `plan-095` | Delete now removes it from the server for good | Shared |  |
| `plan-096` | Empty Trash removes the rest | Shared |  |
| `plan-097` | the purge route refuses a call without the cron secret | Web only | web server route |
| `plan-098` | after the purge a canvas 31 days in the Trash is gone | Web only | web server route |
| `plan-099` | …a canvas deleted today and a live one are untouched | Web only | web server route |
| `plan-100` | …its picture that nothing else used is gone from Storage, the shared one stays | Web only | web server route |
| `plan-101` | the purge route also answers GET, which is how Vercel Cron calls it | Web only | web server route |
| `plan-102` | billing routes without their keys answer 404 | Web only | web server route |
| `plan-103` | account deletion without a session answers 401 | Web only | web server route |
| `plan-104` | with no payment provider set up, ordering says it isn't available and nothing breaks | Web only | buying on the web |
| `plan-105` | billing switched off again: Subscription is gone from Settings | Shared |  |
| `plan-106` | changing email sends a 6-digit code to the new address | Shared |  |
| `plan-107` | …and the code confirms it: the account has the new address, shown in Settings | Shared |  |
| `plan-108` | signed in, the device keeps the account's database with its cached pictures | Shared |  |
| `plan-109` | after sign-out no IndexedDB database is left (library, boards, cached picture bytes, outbox) | Shared |  |
| `plan-110` | …no Cache Storage and no sessionStorage | Shared |  |
| `plan-111` | …and localStorage holds only the Pencil-only setting (no session, no user, no clipboard, no device id) | Shared |  |
| `plan-112` | a second account on the same browser stamps its changes with another device id | Shared |  |
| `plan-113` | …kept in that account's own database, not in localStorage | Shared |  |
| `plan-114` | before deletion the account has rows and a file on the server | Shared |  |
| `plan-115` | the delete dialog carries the required wording | Shared |  |
| `plan-116` | the deletion route does nothing without an explicit confirmation | Web only | web server route |
| `plan-117` | deleting asks for a code sent to the account's address | Shared |  |
| `plan-118` | after deleting, the app is signed out | Shared |  |
| `plan-119` | …every row of the account is gone | Shared |  |
| `plan-120` | …its files are gone from Storage | Shared |  |
| `plan-121` | …the account itself is gone | Shared |  |
| `plan-122` | …and the deletion log has the id and the time, nothing else | Shared |  |
| `plan-123` | …and nothing of it is left on the device | Shared |  |
| `plan-124` | no page errors | Web only | browser console |
| `hosted-001` | with ALTU_HOSTED=1, “/” is the landing page, not a redirect to the app | Web only | the hosted web site |
| `hosted-002` | …and a heading of its own | Web only | the hosted web site |
| `hosted-003` | the sign-in page states the terms, the privacy policy and the age rule | Web only | the hosted web site |
| `hosted-004` | …linking to /terms and /privacy | Web only | the hosted web site |
| `hosted-005` | /terms is there | Web only | the hosted web site |
| `hosted-006` | /privacy is there | Web only | the hosted web site |
| `hosted-007` | in Swedish the same line, linking to the Swedish pages | Web only | the hosted web site |
| `hosted-008` | the old preview address is gone | Web only | the hosted web site |
| `hosted-009` | no page errors | Web only | the hosted web site |
| `social-001` | without NEXT_PUBLIC_AUTH_PROVIDERS the sign-in page has no provider buttons | Shared |  |
| `social-002` | …and the email form as before | Shared |  |
| `social-003` | …and no request leaves this machine | Web only | web redirect sign-in |
| `social-004` | with apple,google: Sign in with Apple, then Sign in with Google | Shared |  |
| `social-005` | …with the providers' own titles | Shared |  |
| `social-006` | …the same size (Apple at least as prominent as Google) | Shared |  |
| `social-007` | …Apple white on black, Google #1F1F1F on white with a #747775 border | Web only | DOM and CSS (the iPad uses the system's Apple button) |
| `social-008` | one line under the buttons says that Hide My Email makes a separate account | Shared |  |
| `social-009` | the emailed code is still there, below | Shared |  |
| `social-010` | nothing of Apple's or Google's is loaded, and no request leaves this machine, before a button is pressed | Web only | web redirect sign-in |
| `social-011` | in Swedish: Logga in med Apple / Google, and the line in Swedish | Shared |  |
| `social-012` | pressing Google sends the browser to the Auth server's /authorize for google | Shared |  |
| `social-013` | …coming back to the page it left | Web only | web redirect sign-in |
| `social-014` | …with an S256 PKCE challenge of a verifier this tab keeps (43–128 URL-safe characters) | Web only | browser navigation |
| `social-015` | …asking for no scopes of its own | Shared |  |
| `social-016` | the Auth server sends it on to Google, with its own callback as the redirect URI | Web only | Auth server behaviour |
| `social-017` | cancelling at the provider comes back to the sign-in page without an error | Shared |  |
| `social-018` | …and the verifier is gone from the tab | Web only | web redirect sign-in |
| `social-019` | a failure at the provider is said on the sign-in page | Shared |  |
| `social-020` | …and the address is cleaned | Web only | web redirect sign-in |
| `social-021` | a code in the address that this tab did not ask for is not exchanged | Web only | web redirect sign-in |
| `social-022` | back with a code, the page exchanges it with the verifier at the Auth server, which accepts it | Shared |  |
| `social-023` | …and the app opens on the account | Shared |  |
| `social-024` | …the address no longer carries the code | Web only | web redirect sign-in |
| `social-025` | Settings shows the account's address | Shared |  |
| `social-026` | the code works once | Web only | Auth server behaviour |
| `social-027` | signing out after a provider sign-in wipes the device as always | Shared |  |
| `social-028` | what the provider says beyond the id and the address is not kept (the name Apple sent is gone) | Web only | database rule (pgTAP identity_data.test.sql) |
| `social-029` | pressing Apple sends the browser to /authorize for apple, on to appleid.apple.com | Web only | web redirect sign-in (the iPad uses the system's Apple sheet) |
| `social-030` | Settings lists the sign-in method with the address Apple gave | Shared |  |
| `social-031` | …says that it is a relay address | Shared |  |
| `social-032` | …and what changing the address does | Shared |  |
| `social-033` | deleting an Apple account asks to confirm with Apple instead of an emailed code | Shared |  |
| `social-034` | …which goes to /authorize for apple, back to the same page | Web only | web redirect sign-in (the iPad uses the system's Apple sheet) |
| `social-035` | another account confirming at Apple: refused, still signed in as before, nothing deleted | Shared |  |
| `social-036` | back from Apple, the dialog is open again and ready to delete | Web only | web redirect sign-in |
| `social-037` | Apple's token is held in memory only: not in localStorage or sessionStorage | Web only | browser tabs and storage |
| `social-038` | Apple out of reach: nothing deleted, and the same press tries again | Shared |  |
| `social-039` | the deletion hands Apple's token of that sign-in to the server | Shared |  |
| `social-040` | still out of reach the second time: Delete anyway is offered, with how to remove Altu Draw at Apple | Shared |  |
| `social-041` | Delete anyway asks the server to skip the revoke | Shared |  |
| `social-042` | …which deletes the account without asking Apple | Shared |  |
| `social-043` | …and the account is gone | Shared |  |
| `social-044` | no page errors | Web only | browser console |
| `library-001` | Select shows the selection bar with a count, and a check on every card | Shared |  |
| `library-002` | tapping cards selects them, and the count follows | Shared |  |
| `library-003` | while selecting, tapping a board does not open it | Shared |  |
| `library-004` | tapping a selected card deselects it | Shared |  |
| `library-005` | Select all selects everything on the page, and the button becomes Deselect all | Shared |  |
| `library-006` | Deselect all clears the selection and stays in selection mode | Shared |  |
| `library-007` | Done ends selecting: no bar, no checks | Shared |  |
| `library-008` | ⌘/Ctrl-click selects a card without opening it | Web only | mouse selection (the iPad selects by tapping in selection mode, or a long press) |
| `library-009` | Shift-click selects the range from the last card clicked | Web only | mouse selection (the iPad selects by tapping in selection mode, or a long press) |
| `library-010` | Escape ends selecting | Shared |  |
| `library-011` | ⌘/Ctrl-A selects everything on the page | Shared |  |
| `library-012` | a rubber band dragged on empty space selects the cards it touches | Web only | mouse selection (on the iPad a drag on empty space scrolls) |
| `library-013` | Move to… names how many items move | Shared |  |
| `library-014` | the folder picker offers the top level (here already: disabled), every folder, and New folder… | Shared |  |
| `library-015` | the selected boards move into the folder together | Shared |  |
| `library-016` | …selecting ends, and the folder's count shows what is in it now | Shared |  |
| `library-017` | …and the move reaches the server | Shared |  |
| `library-018` | a folder is never offered as a place for itself or a folder inside it | Shared |  |
| `library-019` | New folder… makes a folder here, moves the items into it and names it | Shared |  |
| `library-020` | Delete asks once for the whole selection | Shared |  |
| `library-021` | …and they move to Recently deleted together | Shared |  |
| `library-022` | an Undo toast says what was deleted | Shared |  |
| `library-023` | the delete reaches the server | Shared |  |
| `library-024` | Undo brings back exactly what was deleted | Shared |  |
| `library-025` | …on the server too | Shared |  |
| `library-026` | dragging one selected card carries the whole selection into the folder | Shared |  |
| `library-027` | …and selecting ends | Shared |  |
| `library-028` | a folder dropped on itself is refused with a gentle shake, and nothing moves | Shared |  |
| `library-029` | dropping on a breadcrumb moves there | Shared |  |
| `library-030` | a dragged card held over a folder opens it, to drop into a folder inside | Shared |  |
| `library-031` | dropping on Recently deleted deletes, with Undo | Shared |  |
| `library-032` | …and Undo brings the folder back with what was in it | Shared |  |
| `library-033` | in Swedish: Välj, the count, Avmarkera alla, Flytta till…, Radera, Klar, Ny mapp, and Logga ut… / Avbryt in the account panel | Shared |  |
| `library-034` | no console errors | Web only | browser console |
| `signin-001` | the sign-in page says what the app is: a headline and three benefits | Shared |  |
| `signin-002` | below the form: free to start, and open source with the Source code link | Shared |  |
| `signin-003` | a new account is said to be free | Shared |  |
| `signin-004` | wide and landscape: the product on the left, the form on the right | Shared |  |
| `signin-005` | portrait: the product above the form | Shared |  |
| `signin-006` | in dark mode the form stands on the panels' near-black | Web only | the iPad app is light only (Info.plist UIUserInterfaceStyle = Light), so the system's setting cannot be read |
| `signin-007` | the code is six boxes, the first one ready | Shared |  |
| `signin-008` | each digit fills a box and moves on to the next | Shared |  |
| `signin-009` | Backspace takes the last digit back | Shared |  |
| `signin-010` | a letter is not taken | Shared |  |
| `signin-011` | a pasted code keeps its six digits, spaces and words dropped, and replaces a half-typed one | Shared |  |
| `signin-012` | …and Sign in can be pressed | Shared |  |
| `signin-013` | the code step says where else to look | Shared |  |
| `signin-014` | a new code can be asked for only after 60 s, counting down | Shared |  |
| `signin-015` | …the count goes down | Shared |  |
| `signin-016` | after the wait the button says Send a new code | Shared |  |
| `signin-017` | Send a new code emails another code | Shared |  |
| `signin-018` | …clears the boxes and starts the wait again | Shared |  |
| `signin-019` | the newest code, typed into the boxes, signs in | Shared |  |
| `signin-020` | in Swedish the page says the same | Shared |  |
| `signin-021` | no page errors | Web only | browser console |
| `math-001` | six strokes drawn | Shared |  |
| `math-002` | Convert to math shows for a selection of ink | Shared |  |
| `math-003` | the handwriting becomes one $$…$$ box | Shared |  |
| `math-004` | it renders with KaTeX | Shared |  |
| `math-005` | one undo brings the handwriting back | Shared |  |
| `math-006` | nothing was fetched from another origin | Web only | browser network requests (the iPad bundles the model and reads on the device) |
| `math-007` | no page errors | Web only | browser console |
| `autocomplete-001` | plain text: no Autocomplete pill | Shared |  |
| `autocomplete-002` | a formula box shows the Autocomplete pill | Shared |  |
| `autocomplete-003` | the results are offered | Shared |  |
| `autocomplete-004` | one result: Calculate = 87 | Shared |  |
| `autocomplete-005` | the result is shown with KaTeX | Shared |  |
| `autocomplete-006` | choosing it adds $$=87$$ | Shared |  |
| `autocomplete-007` | …under the formula, in its style | Shared |  |
| `autocomplete-008` | the menu closes | Shared |  |
| `autocomplete-009` | the formula is left as it was | Shared |  |
| `autocomplete-010` | one undo removes the result | Shared |  |
| `autocomplete-011` | an equation offers Solve for x | Shared |  |
| `autocomplete-012` | Escape closes the results | Shared |  |
| `autocomplete-013` | solving adds x=2, x=3 | Shared |  |
| `autocomplete-014` | nothing to calculate: a notice, no menu | Shared |  |
| `autocomplete-015` | nothing was fetched from another origin | Web only | browser network requests (the iPad works the results out on the device) |
| `autocomplete-016` | no page errors | Web only | browser console |
| `teaching-001` | both join the board's channel | Shared |  |
| `teaching-002` | both join the audience topic (§7.5), the viewer too | Shared |  |
| `teaching-003` | Vic sees “Following Ann Lind · Stop” | Shared |  |
| `teaching-004` | Ann sees “1 following you” | Shared |  |
| `teaching-005` | Vic's camera moves to Ann's view (centre within 2 units) | Shared |  |
| `teaching-006` | scrolling stops following; Ann's chip goes | Shared |  |
| `teaching-007` | Ann sees “Everyone is following you” | Shared |  |
| `teaching-008` | Vic follows Ann with the summon toast | Shared |  |
| `teaching-009` | Vic's view moves to Ann's summoned view | Shared |  |
| `teaching-010` | Ann's laser trail reaches Vic and ends with “commit” | Shared |  |
| `teaching-011` | the laser stores nothing on the board | Shared |  |
| `teaching-012` | a press held still sends a ping that reaches Vic | Shared |  |
| `teaching-013` | Ann sees 👍 on Vic's avatar | Shared |  |
| `teaching-014` | Vic sees his own reaction on the button | Shared |  |
| `teaching-015` | the bubble goes after REACTION_MS | Shared |  |
| `teaching-016` | Ann posts a pin | Shared |  |
| `teaching-017` | Vic sees the pin, named “Comment by Ann Lind” | Shared |  |
| `teaching-018` | the thread shows the text and author | Shared |  |
| `teaching-019` | a viewer cannot reply, resolve, edit or delete | Shared |  |
| `teaching-020` | the pin is no board stroke or text | Shared |  |
| `teaching-021` | resolved, the pin is hidden for Vic | Shared |  |
| `teaching-022` | Show resolved comments shows it, marked resolved; off again hides it | Shared |  |
| `teaching-023` | no page errors | Web only | browser console |
| `safety-001` | Report board… is in the More menu of a board shared with you | Shared |  |
| `safety-002` | Report board… is not on your own board | Shared |  |
| `safety-003` | the sheet lists the six reasons in order | Shared |  |
| `safety-004` | Send is disabled until a reason is chosen | Shared |  |
| `safety-005` | the details field stops at 1000 characters | Shared |  |
| `safety-006` | sent: “Thanks. We review reports within 24 hours and may remove content or accounts.” | Shared |  |
| `safety-007` | the board report is stored with its reason and details, by the reporter | Shared |  |
| `safety-008` | Report comment… is on someone else's comment, not on your own | Shared |  |
| `safety-009` | the comment report names the comment and its author | Shared |  |
| `safety-010` | in Swedish the sheet is “Rapportera tavlan” with “Skicka” | Shared |  |
| `safety-011` | the 21st report in 24 hours shows “You've sent many reports today. Try again tomorrow.” | Shared |  |
| `safety-012` | the presence menu has Report user… and Block user beside each person | Shared |  |
| `safety-013` | after Report user, “Also block Ann Lind” is offered | Shared |  |
| `safety-014` | Also block: the owner's board closes and leaves Shared with me | Shared |  |
| `safety-015` | the block is stored and the membership is gone | Shared |  |
| `safety-016` | an invite from the blocked owner does not make a member | Shared |  |
| `safety-017` | Settings lists Ann Lind under Blocked users | Shared |  |
| `safety-018` | Unblock empties the list | Shared |  |
| `safety-019` | Block asks first: “Block Vic Viewer?” | Shared |  |
| `safety-020` | an owner blocking a member removes them from the board | Shared |  |
| `safety-021` | no page errors | Web only | browser console |

<!-- parity:checks:end -->

## Planned: shared boards (issue #11)

Hand-written, outside the generated table: checks that the browser suite
`web/e2e/share.mjs` will add in phase 1, each with an XCUITest twin
([collaboration.md](collaboration.md) §1.9, §11). When the suite exists,
`pnpm parity` lists them in the table above and this section is removed.
The iPad twins run against a second account through the server, like the
`account.mjs` checks that need two clients.

| Planned check | Applies to |
|---|---|
| the library header shows Shared with me beside Recently deleted, with a pill counting shares never opened | Shared |
| Shared with me lists boards and folders shared by email, accepted invite and link, flat, with owner avatar and name, role badge and New / Paused / Not saved marks | Shared |
| Last opened / Date shared sort the page as specified, and the choice is remembered | Shared |
| the card menu offers Open, Duplicate to my boards and Leave; Leave asks first and removes the card | Shared |
| a shared folder opens with breadcrumbs starting at the shared folder; a board inside it has no card of its own | Shared |
| an editor creates, renames, moves and deletes inside a shared folder; the deleted item is in the owner's Recently deleted, not the editor's | Shared |
| a viewer of a shared folder can open and duplicate but not change anything | Shared |
| shared items are not counted toward the free plan's 3 boards | Shared |
| the empty page says "Boards and folders people share with you appear here." (and in Swedish) | Shared |
| the owner's card of a shared board or folder shows the people icon with the count | Shared |
| no multi-select on the Shared with me page | Shared |
| the share dialog invites by email and shows "Invited" whether or not the address has an account | Shared |
| Anyone with the link lets a signed-in second account in as a link member; Restricted removes them | Shared |
| Reset link stops an old link admitting new people; link members keep access | Shared |
