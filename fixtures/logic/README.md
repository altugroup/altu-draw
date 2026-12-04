# fixtures/logic — logic vectors

Input → expected output for the pure part of the engine, as plain JSON. The
web engine (TypeScript) produced the expected values; the Swift engine must
give the same answers. Both test suites read the same files
([spec/parity.md](../../spec/parity.md)).

```sh
pnpm fixtures:logic          # regenerate every file here from the web engine
pnpm fixtures:logic:check    # exit 1 if regenerating would change a file (CI)
pnpm test                    # Vitest: the web engine reproduces every case
```

Everything in this folder except this README is generated. To add a case,
edit `tools/src/fixtures/logic/cases/*.ts` and run `pnpm fixtures:logic`.
To add a function, add it to `web/src/test/logic/fns/*.ts` (the adapter from
JSON input to the TypeScript call) and give it cases; the generator refuses
to run if a registered function has none.

## Layout

```
fixtures/logic/
  index.json                 every function id: TS file and symbol, input and output in words, tolerance, files, case count
  <area>/<function id>.json  the cases of one function
```

24 areas, 224 function ids, 1,920 cases:

| Area | Ids | Cases | From (`web/src/app/_lib/…`) |
|---|---:|---:|---|
| `camera` | 14 | 100 | `board/camera.ts` |
| `geometry` | 16 | 194 | `board/geometry.ts` |
| `hitTest` | 7 | 59 | `board/hitTest.ts` |
| `eraser` | 2 | 23 | `board/input/eraser.ts` |
| `selection` | 21 | 106 | `board/selection.ts`, `board/content.ts`, `board/engine/liveEdit.ts` |
| `fill` | 6 | 65 | `board/fill.ts` |
| `layers` | 6 | 45 | `board/layers.ts` |
| `holdToSnap` | 5 | 66 | `shapeSnap.ts`, `board/input/holdToSnap.ts` |
| `strokeCapture` | 1 | 45 | `board/input/strokeCapture.ts` |
| `history` | 4 | 67 | `board/history.ts` (`history.itemScoped` with `sync/board-replica.ts`) |
| `merge` | 7 | 68 | `sync/lww.ts`, `sync/board-replica.ts`, `store/library.ts` (`resolveParent`), `sync/presence.ts` (`realtime.cursorThrottle`), `sync/live.ts` (`realtime.liveBatches`), `sync/realtime.ts` (`realtime.tokenBucket`: the one bucket every broadcast shares), `sync/teaching.ts` (`realtime.laserBatches`) |
| `input` | 14 | 167 | `board/input/{pressPolicy,doubleTap,palmGuard,keyboard,pointers,gestures}.ts`, `board/pencilOnly.ts`, `board/stickerKeys.ts`, `board/stickerDrag.ts` |
| `text` | 7 | 59 | `board/text.ts` |
| `tools` | 9 | 71 | `board/tools.ts`, `board/engine/uiState.ts` |
| `validate` | 8 | 77 | `board/validate.ts`, `board/types.ts` |
| `imports` | 13 | 57 | `board/importLayout.ts`, `board/imports/files.ts` |
| `ui` | 6 | 35 | `ui/floating.ts`, `board/engine/brushPreview.ts`, `board/engine/contentOps.ts`, `stickers.ts` |
| `render` | 10 | 71 | `board/render/{scene,strokes,grid,thumbnail}.ts` |
| `session` | 2 | 93 | `board/engine/*` — the whole engine, driven by input events |
| `library` | 5 | 46 | `store/librarySelection.ts` — selecting several library items, what a move or drop does |
| `signIn` | 1 | 12 | `signInCode.ts` — the sign-in code field: digits only, paste and autofill |
| `share` | 22 | 127 | `share/logic.ts`, `sync/realtime.ts` — sharing (spec/collaboration.md): addresses, links, roles and share roots, Shared with me order and marks, Duplicate plan, initials and colours, the board topic and the audience topic, tuning, receiving and throttling patch broadcasts, the live set, general access changes, the member guard |
| `presence` | 14 | 75 | `sync/presence.ts`, `sync/live.ts`, `sync/teaching.ts` — the people on a board (spec/collaboration.md §4.6, §6.1, §6.2, §6.3, §7.1): live editors, the text box soft lock, the avatar stack, the presence `track` throttle, when cursors and view outlines show, the overview map, the follow camera, ghost stroke playback and removal; follow state, easing and the leading device, the Laser press and ping, laser trail fading (§7) |
| `comments` | 4 | 34 | `board/comments.ts` — comment pins (spec/collaboration.md §7.6): threads merged from several devices in every order, who may do what, the text rule, what Delete thread deletes |

A function id is `<module>.<symbol>` with the TypeScript names
(`geometry.distanceToSegment` is `distanceToSegment` in `geometry.ts`), so
the Swift port can keep the same names. `index.json` gives the exact file and
symbol for each. Ids ending in `.constants` hold the module's constants as
one case with an empty input.

## Vector files

```json
{
  "schema": "altu-canvas/logic-vectors@1",
  "area": "geometry",
  "cases": [
    {"name": "point beside the middle", "fn": "geometry.distanceToSegment", "input": {"a": {"x": 0, "y": 0}, "b": {"x": 10, "y": 0}, "p": {"x": 5, "y": 3}}, "expected": 3}
  ]
}
```

- `name` — unique within the function; say it in a failure message.
- `fn` — the function id; look it up in `index.json`.
- `input` — an object with one key per argument (the keys are listed under
  `input` in `index.json`, with their types in words; the types themselves
  are under `types`).
- `expected` — the return value.
- `tolerance` — optional `{abs, rel}` for this case; otherwise the
  function's tolerance from `index.json`, otherwise the default.

One case per line, so a changed expectation is a one-line diff. Object keys
are sorted.

### Values

JSON as usual, with these rules (both directions):

| Value | In the files |
|---|---|
| `NaN`, `Infinity`, `-Infinity` | `{"$num": "NaN"}`, `{"$num": "Infinity"}`, `{"$num": "-Infinity"}` |
| negative zero | `0` |
| a missing optional field (`undefined`) | the key is absent — never `null`. A `null` in a file is a real null. |
| a set | an array sorted by code unit |

Strings are compared exactly. Where the engine orders or compares strings
(device ids in `lww.isNewer`, `contentOps.selectionKey`, set order) it is by
UTF-16 code unit, which for the ASCII ids in use is byte order.

A few results are formatted text and must match to the character:
`camera.formatZoom` ("100%", "10.0%", "0.10%": JavaScript's `toFixed`), `brushPreview.withAlpha` and the
BrushPreview colours (`rgba(228, 87, 46, 0.6)`: integers 0–255, the alpha
printed as the shortest decimal that round-trips), `files.messages`.

### Numbers and tolerance

Two numbers match when `|actual − expected| ≤ abs + rel × |expected|`.

| Applies to | abs | rel |
|---|---|---|
| default | 1e-9 | 1e-9 |
| `shapeSnap.recognizeShape`, `strokeCapture.StrokeCapture`, `boardEngine.session` | 1e-6 | 1e-6 |

Both engines use IEEE-754 doubles, and almost every function here is a few
additions, multiplications, `sqrt` and `hypot`, which are correctly rounded
or within an ulp everywhere — expect exact equality in practice. The default
tolerance allows for `hypot`, `exp`, `log`, `sin`, `cos`, `atan2`, whose last
bit may differ between JavaScriptCore/V8 and Swift's libm. Shape recognition
runs long sums and a least-squares fit over the points, so it gets the looser
1e-6 (board units; nothing visible). Booleans, integers, strings, ids and
array lengths are never fuzzy: a tolerance only applies to a number compared
with a number. Counts and indices are integers in both and compare equal.

Rounding to match: `Math.round` rounds half **up** (towards +∞:
`Math.round(-2.5)` is −2, `Math.round(2.5)` is 3). Swift's `.rounded()`
rounds half away from zero; use `(x + 0.5).rounded(.down)`. It matters in
`scene.sizeCanvas`, `grid.drawGrid`, `files.fitWithin`, `camera.formatZoom`
and the angle snapping in `shapeSnap.recognizeShape`.

Random inputs are multiples of 1/8 (exact in binary), drawn from a seeded
generator (`Rng` in `tools/src/fixtures/logic/samples.ts`: FNV-1a of a seed
string into mulberry32). Hand-drawn paths for shape recognition are rounded
to 6 decimals. The files never depend on the time or on `Math.random`.

## Kinds of function

`index.json` marks each id `function`, `constant` or `sequence`.

**function** — a pure call: same input, same output.

**constant** — the module's constants, to pin the numbers both engines share.

**sequence** — a class with state. The input holds the starting state and a
list of `ops`; the expected value holds what each op returned and the state
after it (`steps`), so a wrong step is found where it happens. The op lists
are described per id in `index.json`. The ten sequences:

| Id | What it pins |
|---|---|
| `history.History` | Undo list: push, amend, item-scoped undo and redo on a live board (foreign ids skipped), folding a remote change (its items leave every step, emptied steps go), the 200-step cap, rebasing every step (the background). |
| `history.itemScoped` | History and replica together: the eight worked examples of spec/collaboration.md §5.5 and their edge cases (stamps, won and lost records, foreign by `p`, grouping). |
| `strokeCapture.StrokeCapture` | From input samples to the stored stroke: 0.75 px sample spacing, shape drags, hold-to-snap, what follows the pen after a snap, the lift point. |
| `holdToSnap.HoldTimer` | When the hold fires (500 ms within 6 screen px of the anchor). |
| `gestures.GestureTracker` | One-finger pan, two-finger pinch about the midpoint, modifier pan, a finger stroke aborted by a second finger. |
| `doubleTap.RecentStrokes` | The 800 ms list of recent strokes. |
| `stickerKeys.StickerDigits` | Typing sticker numbers: when a digit waits for another (600 ms). |
| `stickerDrag.StickerDrag` | A press on a drawer tile: tap or drag (6 px), the 300 ms rest a finger or the Pencil needs in a grid that scrolls, and what a release does (place on the board, cancel elsewhere). |
| `brushPreview.BrushPreview` | The brush circle: size, position, colours, pinning while a slider or the wheel sizes it. |
| `boardReplica.BoardReplica` | Last-writer-wins merge of board items between devices (board-format §9): `commit` (the local board → records to send), `merge` (records from the server → the ones that won), `applyTo` (won records onto a board or an undo step), restoring from a saved record set and clock; id-only tombstones, paint order by creation stamp, `extra` bytes and records of an unknown kind carried through (both as hex). |
| `boardEngine.session` | Everything together; see Sessions. |
| `share.tokenBucket` | The message bucket (rate a second, burst saved up) over a list of take times. |
| `share.patchThrottle` | Patch broadcasts over time: one per interval, several waiting sent as the highest seq without a body, a body over the limit left out. |
| `presence.trackThrottle` | Presence `track` calls over time: only on a change, the first at once, later ones folded at the 2 s mark. |
| `realtime.cursorThrottle` | `cursor` messages over time from pointer, camera and gate steps: 2 a second, 4 px, 1 s idle, others present, visible, may broadcast, room ≤ 8. |

### Scope

Every id has `scope: "shared"`. (The `web-sync` scope and its three
`libraryReplica.*` ids went with device-to-device sync in phase 2, as did
`lww.isNewerThanVersion` and `boardReplica.isBoardRecord`, `recordKey`,
`versionsOf`, `hasNewerThan`.) The merge rules — the higher stamp wins, the
device id breaks a tie, a tombstone beats an older write, paint order
follows creation stamps — are those of
[spec/board-format.md](../../spec/board-format.md) §9. Records are keyed by
item id alone; a tombstone is `{id, c, p, x: 1}`.

### Time

Sequences that involve time run on a virtual clock that starts at 0 ms.
Times in ops are milliseconds; timers fire at their exact due time, in due
order (ties: the order they were set). Nothing reads the real clock. A port
needs the clock injected wherever the TypeScript calls `setTimeout`,
`performance.now()` or `Date.now()`.

### New ids

Wherever the engine makes an id (a new stroke, text box, pasted or placed
item, sticker), the vectors expect `new-1`, `new-2`, … in the order the
engine asks for them, counted from 1 in each case. A port needs the id
source injected. Real ids are random.

### Items by identity (`history.*`)

The undo list compares boards by item **identity**: two boards are the same
when their lists hold the same item objects in the same order
(`history.sameBoard`). The History cases name items by token — the case has
an `items` pool `{token: item}` and boards are lists of tokens — and two
different tokens never hold equal values, so an engine with value types that
compares items by value gets the same answers.

## Draw lists (`render/`)

The renderer is checked without pixels: the paint functions run against a
recording context and the expected value is the list of drawing operations
with everything resolved. A Core Graphics renderer records the same list
from its own calls (PLAN §1: "mirroring the web's canvas 2D calls one to
one"). Pixels are checked by [the golden renders](../golden/README.md).

Each entry is one operation that puts pixels on the canvas, with the state
that applied to it. State changes that draw nothing do not appear, so the
order of setting colour, width and transform is free.

| `op` | Fields |
|---|---|
| `clearRect` | `rect` `[x, y, w, h]`, `transform` |
| `fillRect` | `rect`, `color`, `alpha`, `transform` |
| `fill` | `path`, `rule` (`"nonzero"` or `"evenodd"`), `color`, `alpha`, `shadowBlur`, `shadowColor`, `transform` |
| `stroke` | `path`, `color`, `alpha`, `lineWidth`, `lineCap`, `lineJoin`, `shadowBlur`, `shadowColor`, `transform` |
| `drawImage` | `file`, `rect`, `alpha`, `transform` |

- `transform` is `[a, b, c, d, e, f]`: device x = a·x + c·y + e, device
  y = b·x + d·y + f. For board content it is the camera times the device
  pixel ratio, so `path` and `rect` are in board units; for the grid and the
  background it is the pixel ratio alone.
- `path` is a list of `["M", x, y]`, `["L", x, y]`,
  `["A", cx, cy, r, from, to]` (a circular arc, radians, clockwise in
  y-down coordinates) and `["Z"]`.
- `shadowBlur` is in device pixels and is not scaled by the transform (the
  canvas rule); `shadowColor` is null when the blur is 0. Core Graphics'
  `setShadow(offset:blur:color:)` takes the blur in device space as well.
  Pen and highlighter strokes are both one stroke (or, for a dot, one fill)
  at the stroke opacity with no shadow; on the board layer every
  highlighter stroke comes before every pen stroke (`strokes.inkPaintOrder`).
- `color` is the string the stroke stores (`#rrggbb`, sometimes `#rgb` or
  with alpha); compare as text.
- `drawImage.file` is the hash of the image's file (`image.file.hash`), the
  key the image cache uses. Images whose hash is listed in the input's
  `notLoaded` have not been fetched or decoded yet and are skipped.
- `scene.paintBoardLayer` skips strokes whose ink bounds miss the view, so
  the list also pins culling.

Text boxes are not canvas drawing (the web lays them out as DOM with the
page font and KaTeX), so they are in the goldens, not here.

## Sessions (`session/boardEngine.session.json`)

A session mounts the real engine with all its input layers — canvas input
and press policy, gestures, tools, keyboard, clipboard, content tools — on
stand-in elements, feeds it events, and records the outcome. It is the
browser checks' subject without a browser: what the board, camera, tool
state and undo list are after the user did something.

Input: `board` (opened board; undo step 0), `ops`, optional `pencilOnly`
(`{enabled, penSeen, userChose}`, default all false), `touchscreen` (default
false; true makes a pen implicitly captured, as on an iPad) and `view`
(`{width, height, dpr}`, default 1024 × 768 at 1). The surface's top-left is
the screen origin, so event coordinates are surface coordinates in CSS px.

Ops, in order:

| Op | Fields | Meaning |
|---|---|---|
| `down`, `move`, `up`, `cancel`, `leave` | `id`, `kind` (`"mouse"`, `"pen"`, `"touch"`), `x`, `y`; optional `altKey`, `ctrlKey`, `metaKey`, `shiftKey`, `button` (0), `buttons`, `detail` (click count on `down`, default 1), `coalesced` `[[x, y], …]` | A pointer event. `coalesced` are the samples the system batched into this move, oldest first, the last equal to the event's own position (`coalescedTouches(for:)`). `leave` is the pointer leaving the surface. |
| `dblclick` | `x`, `y` | The browser's double-click event (mouse only). |
| `wheel` | `x`, `y`, `deltaX`, `deltaY`, `deltaMode` (0 px, 1 lines, 2 pages), modifiers | Wheel or trackpad scroll. |
| `key` | `key`, modifiers, optional `up` | A key press (or release). Returns whether the engine handled it. |
| `copy` | optional `cut` | Cmd+C / Cmd+X with the board focused. Returns whether something was put on the clipboard. |
| `paste` | optional `text` | Paste; `text` is foreign clipboard text, otherwise what the last `copy` put there. |
| `advance` | `ms` | Let time pass (timers fire). |
| `resize` | `width`, `height`, optional `dpr` | The surface changed size. |
| `blur` | | The window lost focus. |
| `call` | `method`, `args` | A `BoardEngine` method the toolbar calls: `setTool`, `setBrush`, `setShape`, `setColor`, `setSize`, `setOpacity`, `setCamera`, `zoomAt`, `zoomAtCenter`, `centerOn`, `resetCamera`, `undo`, `redo`, `clearBoard`, `select`, `setEditingText`, `escape`, `deactivateImage`, `deleteActiveImage`, `toggleGrid`, `toggleLatex`, `toggleHints`, `showNotice`, `dismissNotice`, `finishOpenActions`, `setSliderPreview`, `noteShownHeight`, `forgetShownHeight`. |
| `content` | `fn` + its arguments | A content operation the UI calls: `deleteSelection`, `deleteActive`, `moveActiveImageLayer {direction}`, `placeContent {source, center}`, `createTextAt {at}`, `createTextAtPointer`, `setText {id, text}` (typing), `growText {id, height}` (the text layout grew), `deleteText {id}`, `activateAt {point}`. |
| `edit` | `action`: `start {ids}`, `move {dx, dy}`, `scale {origin, factor}`, `finish`, `cancel` | A handle drag on the selection frame or an item's grip (`LiveEdit`): live changes, one undo step at `finish`, back to the start at `cancel`. |
| `remote` | `remove` (ids), `strokes`, `texts`, `images` (items to add or replace), `onlyCurrent` | A change from another device, applied to the live board and folded into history (`BoardEngine.applyRemote`: its items leave every undo step, emptied steps go). `onlyCurrent` makes the change add items only when `current` is true; the engine passes true for every board, so it makes no difference. |
| `set` | `pressConsumed` and/or `lastPointer` | Engine fields the UI layer writes. |
| `ui` | `patch` | A direct change of the UI state. |
| `snapshot` | | Record the state now. |

Expected: `returned` — one entry per op (null unless the op returns
something) — and `snapshots` — one per `snapshot` op plus one at the end:

| Field | |
|---|---|
| `at` | Virtual time, ms. |
| `board` | The live board (what is on screen). |
| `camera` | |
| `history` | `{index, length}` of the undo list. |
| `live` | The stroke being drawn, or null. |
| `ui` | Tool, brush, shape, colour, size, opacity, zoom, selection, marquee, active image, text being edited, notice, undo/redo flags, grid/LaTeX/hints. |
| `pencilOnly` | The Pencil-only flags. |
| `preview` | The brush circle `{diameter, x, y}` (screen px, top-left), or null when hidden. |
| `lastPointer` | Where the pointer last was, in board units (paste and new text go there). |
| `pressConsumed` | Whether the next press is spoken for. |
| `unsaved` | The live board differs from the current undo step (a drag or typing in progress). |
| `sync` | How often the engine has called its two sync hooks (`commit`, `saveSoon`). **Web plumbing**: they feed the store (rebuild-spec §17.4). A port compares every field but this one. (`sendLive` and `endLive`, left from device-to-device sync, were removed with the hooks themselves.) |

What a port needs to run them: the engine reachable through one input
entry point per event kind above, an injected clock and id source, and the
snapshot fields readable. The ops are deliberately the platform-neutral
facts of an event (kind, position, modifiers, click count); a UIKit port
maps `UITouch`/`UIKey` to the same entry points. `dblclick` and `wheel`
correspond to a pointer device's double-click and scroll.

Things sessions pin that are easy to get wrong: the eraser removes whole
strokes (it never splits one) and a pass is one undo step; a tap leaves a
one-point stroke; the lift point is added to the stroke; hold-to-snap fires
500 ms after the pen stops and a line or circle then follows the pen; a pen
landing discards a finger's stroke in progress; the first pen press turns
Pencil-only on; a second finger turns a finger stroke into a pinch and drops
the stroke; a typing session is one undo step, recorded after 1000 ms without
a key; a text box left empty is removed without an undo step; a remote
change is folded into every undo step so undo never removes another
device's work.

## Not vectored

Functions that are not pure, with where they are covered instead:

| Code | Why not | Covered by |
|---|---|---|
| `input/pointers.ts`: `capturePointer`, `coalescedSamples`, `localPoint`, `isTouchscreenDevice`, `hasImplicitCapture`, `leaveIsMeaningful` | Read DOM events and `navigator` | Used by every session (`touchscreen`, `coalesced`, `leave`) |
| `input/keyboard.ts`: `isTypingTarget` | `instanceof HTMLElement` | Playwright `stage3` ("typing in a box does not trigger shortcuts"); `keyboard.keyCommand` has the `typing` cases |
| `input/palmGuard.ts`: `installPalmGuard`; `input/webkitGuards.ts` | Window and document listeners | The rule is `palmGuard.shouldBlockFinger`; Playwright `run2`, `stage3` |
| `engine/canvasInput.ts`, `drawActions.ts`, `selectTool.ts`, `fillTool.ts`, `textTool.ts`, `surfaceInput.ts`, `keyboardInput.ts`, `clipboardInput.ts`, `installContent.ts`, `mount.ts`, `activation.ts`, `textEditing.ts`, `contentOps.ts`, `liveEdit.ts`, `BoardEngine.ts` | Event handlers and engine state | `boardEngine.session` exercises all of them; they have no vectors of their own |
| `engine/keyboardInput.ts`: "Escape while a menu is open" (`ui/openMenus.ts`) | Needs the menu registry of the toolbar | Playwright `stage3` |
| `engine/renderer.ts` (`Renderer`), `render/scene.ts` (`ImageCache`) | `requestAnimationFrame`, `HTMLImageElement` | Golden renders |
| `render/thumbnail.ts`: `paintThumbnail` | Canvas text in the page font | Its camera is `camera.fitRect` + `render.constants`; no picture check yet |
| `engine/importer.ts`, `imports/images.ts`, `imports/pdf.ts` | Files, canvas encoding, pdf.js; asynchronous | The rules are `files.*` and `importLayout.*`; Playwright `stage2`, `stage2b` |
| `stickers.ts`: `addSticker`, `removeSticker`, `getStickers`, `subscribeStickers`, `useStickers`, `copyToBoardClipboard`, `readBoardClipboard`; `contentOps.saveSelectionAsSticker` | Browser storage | Copy/paste runs in sessions; storage is `store/stickers.ts` (see `store/*` below) |
| `pencilOnly.ts`: `pencilOnlyStore` | `localStorage`, cross-tab events | Its rules are `pencilOnly.parsePencilOnly` and `afterPenPress`; sessions |
| `engine/uiState.ts`: `UiStore`; `createId.ts`; `ui/floating.ts`: `readSafeInsets` | A plain observable store; randomness; CSS | — |
| React components: `BoardOverlay.tsx` (grip placement, image resize keeps the aspect ratio and stops at 36 screen px), `TextLayer.tsx` (text measurement), `text/latex.ts` (KaTeX HTML), toolbar | DOM layout | Playwright `stage2b`, `stage3`; goldens for LaTeX |
| `store/*` (account, outbox, boards, library, files, stickers, legacy import) | IndexedDB, the network | Vitest `store/store.test.ts` against an in-memory server; Playwright `account`. Its pure rules are `library.resolveParent`, `files.*` and the merge vectors |
| `codec/*` | — | Its own vectors in `fixtures/codec/` |
