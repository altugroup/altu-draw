# Conformance: rebuild-spec.md → code → checks

Every item of [rebuild-spec.md](rebuild-spec.md) with its status in each app.
[platforms.md](platforms.md) says which sections are shared, web-only or
iPad-only.

**Web** column: status after phase 2 (accounts and saving on Supabase, 2026-12-02). Paths
are relative to `web/src/app/`. "e2e" names a script in `web/e2e` (see
docs/DEVELOPMENT.md for how to run them). "iPad" means the behaviour is
implemented but can only be confirmed on real hardware (Safari + Apple
Pencil); headless Chrome cannot reproduce it.

**iOS** column: the native iPad app, after phase 7b (2026-12-03): the whole
engine and the whole store are ported (all 146 shared logic functions, the
76 engine sessions, and the store against a server in memory), and the app
is the same product as the web app on the same account: sign-in with an
emailed code, the library with folders and Recently deleted, boards saved to
the device and to the server with the web's protocol, offline work, pictures
and stickers in the account, and sign-out that leaves nothing on the device.
Phase 7b added Settings, export, the paywall with the App Store purchase,
read-only boards in the engine and account deletion. ✅ means built and checked in the simulator
(`swift test`, XCUITest twins — [ios/PARITY-TWINS.md](../ios/PARITY-TWINS.md));
what only a real iPad can confirm is listed in
[ios/REAL-DEVICE-CHECKLIST.md](../ios/REAL-DEVICE-CHECKLIST.md). 🟡 rows are
explained in "iOS partial rows" at the end. "n/a" rows are browser mechanics
(see platforms.md); their outcome is covered by the shared rows.

**Web summary:** 144 rows — **140 done**, **4 partial**, **0 not done**.
**iOS summary:** 144 rows — **123 done**, **16 partial**, **0 not yet**, **5 n/a** (§3.1–3.4, §17.6).
The partial items (notes 1, 3, 5) and two interpretations counted as done
(notes 2, 4) are explained at the end.

Legend: ✅ done · 🟡 partial · ❌ not done · ⏳ not yet started

## §0 Ground rules

| Item | Web | iOS | Where (web) | Verified by (web) |
|---|---|---|---|---|
| Clean room; only allowed libraries (lucide-react, KaTeX, pdf.js, Hanken Grotesk via next/font) | ✅ | ✅ | `package.json` (also `server-only`, Next's own server guard) | review |
| Fresh data model; library, saving and stickers on the account store | ✅ | ✅ | `_lib/board/types.ts`, `_lib/board/validate.ts`, `_lib/store/*`, `_lib/sync/board-replica.ts`, `_lib/stickers.ts` | e2e `run`, `account`, `stage2`; unit `store.test.ts` |

## §1 Page and surface

| Item | Web | iOS | Where (web) | Verified by (web) |
|---|---|---|---|---|
| Full-screen black board, no page scroll/zoom | ✅ | ✅ | `_components/board/board.module.css` (`.root`), `globals.css` | e2e `stage3` (background), `run` (wheel) |
| `viewport-fit=cover`; UI out of safe areas | ✅ | ✅ | `layout.tsx` (viewport), `--safe-*` vars in `globals.css`, toolbar/notices/menus | e2e `stage3` (meta + rules); iPad |
| Light colour scheme always | ✅ | ✅ | `layout.tsx` `colorScheme`, `globals.css` `color-scheme: light` | e2e `stage3` |
| Hanken Grotesk, system-ui, sans-serif, antialiased | ✅ | ✅ | `layout.tsx`, `globals.css` `--font-ui` | e2e `stage3` |
| Brand colours | ✅ | ✅ | `globals.css` | review |
| Surface: no touch gestures / selection / callout; fields re-enable selection | ✅ | ✅ | `board.module.css` `.surface`, `text.module.css` | review; iPad |
| Title "Altu Draw", description, noindex/nofollow; "{name} · Altu Draw" while open | ✅ | 🟡 | `layout.tsx` metadata, `_components/library/CanvasPage.tsx` | e2e `run` (title), `stage3` |
| Content layers 1–8 in order; toolbar above; menus above all | ✅ | ✅ | `_components/board/CanvasBoard.tsx`, z-index in `toolbar.module.css` (100) and `floating.module.css` (1000) | review, screenshots |

## §2 Camera, pan and zoom

| Item | Web | iOS | Where (web) | Verified by (web) |
|---|---|---|---|---|
| 2.1 Camera model, initial camera, Back to start, limits, anchor clamp, unbounded, fresh writes, resize keeps centre | ✅ | ✅ | `_lib/board/camera.ts`, `engine/BoardEngine.ts` | e2e `run` (O, zoom), `stage3` (Back to start, O) |
| 2.2 One-finger pan (absolute, owner only, modifiers for mouse/pen, ends on lift/cancel/mouse leave) | ✅ | ✅ | `_lib/board/input/gestures.ts`, `engine/surfaceInput.ts` | e2e `run` (Shift+drag, Pencil-only finger) |
| 2.3 Two-finger pinch from start values; 1-finger hand-off; 3-finger re-base | ✅ | ✅ | `input/gestures.ts` | e2e `run` (pinch); iPad |
| 2.4 Native non-passive wheel; ⌘/Ctrl zoom e^(−0.002·dy); ⌥ size steps; plain/Shift pan; deltaMode | ✅ | ✅ | `engine/surfaceInput.ts`, `camera.ts` `wheelDeltaPx`, `tools.ts` size steps | e2e `run`, `run2` |
| 2.5 Zoom slider (log scale, centre, label format) | ✅ | ✅ | `camera.ts` (`ZOOM_SLIDER`, `formatZoom`), `toolbar/MoreMenu.tsx` | e2e `stage3` |

## §3 Pointer handling and platform

| Item | Web | iOS | Where (web) | Verified by (web) |
|---|---|---|---|---|
| 3.1 Required CSS (`touch-action`, user-select, callout, html/body) | ✅ | n/a | `board.module.css`, `overlay.module.css`, `globals.css` | review; iPad |
| 3.2 WebKit gesture events cancelled; touchstart/move blocked only with >1 touch | ✅ | n/a | `input/webkitGuards.ts` | iPad (WebKit-only events) |
| 3.3 Pointer capture rules (implicit vs explicit) | ✅ | n/a | `input/pointers.ts` `capturePointer`, `board/handleDrag.ts` | e2e `run`; iPad |
| 3.4 `pointerleave` ignored for touch/touch-pen; mouse ends stroke/pan, hides preview | ✅ | n/a | `engine/canvasInput.ts`, `engine/surfaceInput.ts` | e2e `run2` (preview) |
| 3.5 Canvas before gesture layer; images never take pointer; handles stop propagation; no preventDefault in Text tool | ✅ | ✅ | `engine/canvasInput.ts`, `overlay/BoardOverlay.tsx`, `handleDrag.ts` | e2e `stage2`, `dbl` |

## §4 Ownership and palm rejection

| Item | Web | iOS | Where (web) | Verified by (web) |
|---|---|---|---|---|
| 4.1 Press check order (pen first … dispatch) | ✅ | ✅ | `input/pressPolicy.ts` `decidePress`, `engine/canvasInput.ts` | e2e `run`, `dbl` |
| 4.2 Owner-only moves/ups/cancels | ✅ | ✅ | `engine/canvasInput.ts` | e2e `run` (palm) |
| 4.3 Fingers while pen draws are palms; panning finger stops | ✅ | ✅ | `input/gestures.ts` `retireFingers` | e2e `run` |
| 4.4 Second finger aborts finger stroke; eraser keeps what it removed | ✅ | ✅ | `engine/drawActions.ts`, `gestures.ts` | e2e `run` |
| 4.5 Toolbar palm guard (clicks, sliders, any input; 1000 ms look-back; menus included) | ✅ | ✅ | `input/palmGuard.ts`, `data-palm-guard` on toolbar, panels, dropdown | e2e `run2` (click), `stage3` (slider) |

## §5 Pencil-only mode

| Item | Web | iOS | Where (web) | Verified by (web) |
|---|---|---|---|---|
| 5.1 Only pen acts; fingers navigate | ✅ | ✅ | `pencilOnly.ts`, `pressPolicy.ts`, text/frame handlers | e2e `run`, `stage2b` |
| 5.2 Auto-arming on first canvas pen press, notice 8 s | ✅ | ✅ | `pencilOnly.ts`, `BoardEngine.showNotice` | e2e `run`, `stage3` |
| 5.3 Manual tile, records the choice | ✅ | ✅ | `toolbar/MoreMenu.tsx` | e2e `run` |
| 5.4 localStorage flags, storage event sync, fallbacks, off on first render | ✅ | ✅ | `pencilOnly.ts` | e2e `run`, `run2` (two tabs) |

## §6 Stroke capture

| Item | Web | iOS | Where (web) | Verified by (web) |
|---|---|---|---|---|
| 6.1 Start (capture, toolbar values, board-unit width, live + send) | ✅ | ✅ | `engine/drawActions.ts`, `input/strokeCapture.ts` | e2e `run`, `account` |
| 6.2 Coalesced samples, 0.75 px spacing | ✅ | ✅ | `input/strokeCapture.ts` | review, e2e `run` |
| 6.3 Two-point shapes | ✅ | ✅ | `input/strokeCapture.ts` | e2e `run` |
| 6.4 End (up point, commit, recent strokes, live-end after commit, double-tap check) | ✅ | ✅ | `engine/drawActions.ts`, `input/doubleTap.ts` | e2e `run`, `dbl`, `account` |
| 6.5 Taps/dots, shape taps store nothing, click artifact | ✅ | ✅ | `drawActions.ts`, `hitTest.ts` `isClickArtifact` | e2e `run`, `dbl` |
| 6.6 Brush hover preview (looks, hiding, centred while sliding) | ✅ | ✅ | `engine/brushPreview.ts`, `MoreMenu.tsx` | e2e `run2` |
| 6.7 Stroke eraser (segment sweep, reach, outlines, text boxes whole, images protected, one step) | ✅ | ✅ | `input/eraser.ts`, `hitTest.ts`, `drawActions.ts` | logic vectors `eraser.*`, `hitTest.segmentToBoxDistance`, `boardEngine.session`; e2e `stage2` |

## §7 Hold-to-snap

| Item | Web | iOS | Where (web) | Verified by (web) |
|---|---|---|---|---|
| Timer, recognition (line/triangle/rect/circle), after-snap behaviour | ✅ | ✅ | `_lib/shapeSnap.ts`, `input/holdToSnap.ts` | e2e `run` (circle, line); iPad |
| Start hold → straight line (every point within 6 px of the first; follows the pen; shorter than 6 px at the end stores the dot; Pen and Highlighter, any pointer) | ✅ | ✅ | `input/holdToSnap.ts` `isStartHold`, `input/strokeCapture.ts` `startLine`, `engine/drawActions.ts` `onHold` | logic vectors `holdToSnap.isStartHold`, `strokeCapture.StrokeCapture`, `boardEngine.session`; e2e `run` (run-047, run-048) |

## §8 Double-click and double-tap

| Item | Web | iOS | Where (web) | Verified by (web) |
|---|---|---|---|---|
| 8.1 Mouse/finger double-click on text or image (also through the selection frame) | ✅ | ✅ | `engine/activation.ts`, `engine/canvasInput.ts`, `overlay/BoardOverlay.tsx` | e2e `dbl`, `stage3` |
| 8.2 Pencil tip has no double-tap; barrel follows the system setting | ✅ | 🟡 | `engine/drawActions.ts` | e2e `dbl`; iPad |
| 8.3 Click-speck cleanup, one synced step | ✅ | ✅ | `activation.ts`, `doubleTap.ts` `speckIds` | e2e `dbl` |
| 8.4 Consumed press | ✅ | ✅ | `pressPolicy.ts` | e2e `dbl` |

## §9 Tools

| Item | Web | iOS | Where (web) | Verified by (web) |
|---|---|---|---|---|
| Tool switching clears selection / deactivates | ✅ | ✅ | `BoardEngine.setTool` | e2e `stage2` |
| 9.1 Pen, Highlighter (drawn like the pen, painted beneath pen ink), eraser; no smoothing; min 1 px | ✅ | ✅ | `render/strokes.ts` (`drawStroke`, `inkPaintOrder`), `render/scene.ts` | logic vectors `strokes.drawStroke`, `strokes.inkPaintOrder`, `scene.paintBoardLayer`; golden `highlighter@*`; e2e `run` (run-020, run-050) |
| 9.2 Shapes and their geometry | ✅ | ✅ | `input/strokeCapture.ts`, `geometry.ts` | e2e `run` |
| 9.3 Quick colours, palette, recolour edited box | ✅ | ✅ | `tools.ts`, `toolbar/Toolbar.tsx` | e2e `stage2`, `stage3` |
| 9.4 Size/opacity; size sets edited font size | ✅ | ✅ | `tools.ts`, `BoardEngine.setSize` | e2e `stage2b`, `stage3` |
| 9.4 Two slots: highlighter slot (Draw + Highlighter) and default slot; saved/loaded on a slot switch; highlighter starts #f5c542, 16, 50% | ✅ | ✅ | `engine/uiState.ts` `styleSlotFor`, `switchStyleSlot`; `BoardEngine.setToolAndBrush`; tokens `ink.highlighter` | logic vectors `uiState.*`, `boardEngine.session` (slots); e2e `run` (run-049) |
| 9.5 Fill | ✅ | ✅ | `fill.ts`, `engine/fillTool.ts`, `render/scene.ts` | e2e `stage2` |
| 9.6 Text boxes: creating, editing look, typing undo, grow, display, handles, LaTeX, cleanup, delete | ✅ | ✅ | `text.ts`, `engine/textEditing.ts`, `engine/textTool.ts`, `text/TextLayer.tsx`, `overlay/BoardOverlay.tsx` | e2e `stage2`, `stage2b`, `stage3` |
| 9.6 Box grows to fit — rendered LaTeX when not editing | 🟡 | 🟡 | `text/TextLayer.tsx` (measures), `BoardEngine.hitBoard` | e2e `stage3` — see note 1 |
| 9.7 Select: hit order, marquee by geometry, frame, move/resize, delete, sticker pill | ✅ | ✅ | `selection.ts`, `engine/selectTool.ts`, `overlay/BoardOverlay.tsx` | e2e `stage2`, `stage3` |
| 9.7 Autocomplete: pill on one formula box, results worked out on the device, chosen result in a box under it as one undo step | ✅ | ✅ | `math/autocomplete.ts`, `math/cas.ts`, `engine/mathAutocomplete.ts`, `overlay/BoardOverlay.tsx` | unit `math/autocomplete.test.ts`; vector `fixtures/math/autocomplete.json`; e2e `autocomplete` (not in the parity suites); iPad `AutocompleteTwinTests` |
| 9.8 Copy, cut, paste | ✅ | 🟡 | `engine/clipboardInput.ts`, `engine/contentOps.ts` | e2e `stage2` |

## §10 Images and PDF import

| Item | Web | iOS | Where (web) | Verified by (web) |
|---|---|---|---|---|
| 10.1 Sources, unsupported-file card, no Insert button | ✅ | 🟡 | `engine/importer.ts`, `imports/files.ts` | e2e `stage2` |
| 10.2 Processing (JPEG or transparent PNG kept, else re-encoded at ≤ 1600 px; file named by SHA-256; PDF at 1600 px, 80-page limit, errors) | ✅ | 🟡 | `imports/images.ts`, `imports/pdf.ts`, `_lib/board/files.ts` | e2e `stage2`, `stage2b`, `account`; logic vectors `imports/` |
| 10.3 Placement (grid, page layout horizontal/vertical asked once and kept, drop, paste column, camera) | ✅ | ✅ | `importLayout.ts`, `importLayoutSetting.ts` | e2e `stage2` |
| 10.4 Layers (two groups, ordering, buttons, `[` `]`) | ✅ | ✅ | `layers.ts`, `contentOps.ts` | e2e `stage2` |
| 10.5 Active image look, move, resize, undo, delete | ✅ | ✅ | `overlay/BoardOverlay.tsx`, `overlay.module.css` | e2e `stage2`, `stage2b` |
| 10.6 Rendering and image cache | ✅ | ✅ | `render/scene.ts`, `engine/renderer.ts` | e2e `stage2` |

## §11 Stickers

| Item | Web | iOS | Where (web) | Verified by (web) |
|---|---|---|---|---|
| Saving, storage (per account, device copy, queued saves), numbering, placing (drawer, digits, 600 ms), deleting | ✅ | 🟡 | `_lib/stickers.ts`, `_lib/store/stickers.ts`, `stickerKeys.ts`, `StickerPanel.tsx`, `contentOps.ts` | e2e `stage2`, `account`; unit `store.test.ts` |
| Dragging a sticker from the drawer onto the board (6 px, 300 ms rest in a scrolling grid, preview at board size, drawer fades, drop places centred, elsewhere cancels) | ✅ | ✅ | `stickerDrag.ts`, `StickerPanel.tsx`; iPad `StickerDrag.swift`, `StickerDragRecognizer` in `ToolbarMenus.swift` | e2e `stage2` (089–092); logic vectors `stickerDrag.StickerDrag`; XCUITest `test_stage2_089_…_dragFromTheDrawer` |

## §12 Undo and redo

| Item | Web | iOS | Where (web) | Verified by (web) |
|---|---|---|---|---|
| Linear history, step 0 = loaded board, 200 cap, shared items | ✅ | ✅ | `history.ts` | e2e `run` |
| Controls (buttons disabled, shortcuts incl. in text boxes) | ✅ | ✅ | `Toolbar.tsx`, `input/keyboard.ts` | e2e `run`, `stage2`, `stage3` |
| After undo/redo: deactivate, clear selection, sync | ✅ | ✅ | `BoardEngine.jump` | e2e `stage2` |
| One step per listed action; no empty steps | ✅ | ✅ | `BoardEngine.commit`/`changeLive`, `liveEdit.ts` | e2e `run`, `stage2`, `stage2b` |
| Peer changes folded into every step | ✅ | ✅ | `BoardEngine.applyRemote`, `history.ts` `rebase` | e2e `account`; logic vectors `merge/` |

## §13 Board rendering

| Item | Web | iOS | Where (web) | Verified by (web) |
|---|---|---|---|---|
| Background, grid (40/200, alphas, half-pixel, 8 px hide, 900 cap), layer order, culling, DPR, live overlays | ✅ | ✅ | `render/grid.ts`, `render/scene.ts`, `engine/renderer.ts` | e2e `run`, `account`; screenshots |
| Board backgrounds: colour, six papers (blank, square, dot, lined + margin, graph, isometric), spacing, line opacity, major lines, light/dark line colour, LOD, #ffffff ink shown #1a1a1a on light paper, thumbnails, new boards take `canvas.lastBackground`, not an undo step | ✅ | ✅ | `board/background.ts`, `lastBackground.ts`, `render/grid.ts`, `render/scene.ts`, `render/thumbnail.ts`, `BoardEngine.setBackground` | unit `background.test.ts`, `lastBackground.test.ts`, `store.test.ts`; logic vectors `grid.drawGrid`, `scene.paintBoardLayer`; golden `paper-lined@*`, `paper-isometric@*`; codec vectors; e2e `stage2` (110–118) |
| Ink order: highlighter strokes after the fills and before every pen stroke, each in creation order, on the board, in thumbnails and exports; a highlighter stroke being drawn shows on the live overlay and settles beneath the pen ink on lift | ✅ | ✅ | `render/strokes.ts` `inkPaintOrder`, `render/scene.ts`, `render/thumbnail.ts` | logic vectors `strokes.inkPaintOrder`, `scene.paintBoardLayer`, `scene.paintStrokeOverlay`; golden `highlighter@*`; e2e `run` (run-050) |

## §14 Toolbar

| Item | Web | iOS | Where (web) | Verified by (web) |
|---|---|---|---|---|
| 14.1 Container (position, safe top, max width, no wrap, hidden scrollbar, portalled menus, look) | ✅ | ✅ | `toolbar/toolbar.module.css` `.dock`/`.toolbar` | e2e `stage3` |
| 14.2 Controls in order with icons, sizes, names, tooltips | ✅ | 🟡 | `toolbar/Toolbar.tsx`, `toolbar/ShapePicker.tsx`, `toolbar/icons.tsx` | e2e `stage3` (order, icons, tooltips) — see note 2 |
| 14.2 Delete visibility; layer buttons with tooltips and disabled states | ✅ | ✅ | `Toolbar.tsx` `LayerButtons` | e2e `stage2` (layers), `stage3` (hidden when idle) |
| 14.2 Account button (CircleUser, dot) | ✅ | ✅ | `AccountButton.tsx` | e2e `stage3`, `account` |
| 14.3 Visual tokens (buttons, active, hover, lift, triggers, text buttons, divider, focus ring, swatches, palette, transitions, reduced motion) | 🟡 | 🟡 | `toolbar.module.css`, `floating.module.css` | e2e `stage3` (computed styles) — see note 3 |
| 14.4 ⋯ menu panel, slider rows, tiles and behaviours | ✅ | ✅ | `toolbar/MoreMenu.tsx`, `toolbar.module.css` | e2e `stage3`, `stage2b`, `run` |
| 14.4 Background tile and panel (paper with previews, colour swatches + custom + hex, spacing, lines, major/margin) | ✅ | ✅ | `toolbar/BackgroundPanel.tsx`, `background.module.css` | e2e `stage2` (110–118) |
| 14.4 Clear board: inline "Clear the whole board?" with Clear/Cancel, one step | ✅ | ✅ | `Toolbar.tsx` (`confirmClear`), `BoardEngine.clearBoard` | e2e `run`, `stage3` |
| 14.5 Sticker drawer look and behaviour | ✅ | ✅ | `StickerPanel.tsx`, `stickers.module.css` | e2e `stage2`, `stage3`; screenshots |
| 14.6 Account panel (dot colours, panel, texts, status line, Source code link, sign-out with confirmation) | ✅ | ✅ | `AccountButton.tsx`, `account.module.css` | e2e `stage3`, `account` |
| 14.7 Shortcut hints (toggle, every location, key cap look) | ✅ | ✅ | `Toolbar.tsx`, `ShapePicker.tsx`, `MoreMenu.tsx` | e2e `run2`, `stage3` |
| 14.8 Dropdowns/popovers: body portal, toggle, expanded, outside pointerdown, Escape, reposition, look | ✅ | ✅ | `ui/useFloatingPanel.ts`, `ui/Dropdown.tsx`, `ui/Popover.tsx`, `_lib/ui/openMenus.ts` | e2e `run`, `run2`, `stage3` |
| 14.8 Placement below trigger, alignment, safe-area clamp, max height | ✅ | ✅ | `_lib/ui/floating.ts` `placeBelow` | e2e `stage3` (6 px below; 420 px window) |
| 14.8 Listbox semantics, option rows; popover as dialog | ✅ | 🟡 | `ui/Dropdown.tsx`, `ui/Popover.tsx` | e2e `stage3` |

## §15 Keyboard

| Item | Web | iOS | Where (web) | Verified by (web) |
|---|---|---|---|---|
| 1 Escape (menu only → deactivate text/image even while typing → selection) | ✅ | ✅ | `engine/keyboardInput.ts`, `useFloatingPanel.ts`, `BoardEngine.escape` | e2e `stage3`, `dbl`, `stage2` |
| 2 Typing guard (except undo/redo) | ✅ | ✅ | `input/keyboard.ts` | e2e `stage3` (text box), `stage2` |
| 3 Backspace/Delete | ✅ | ✅ | `keyboardInput.ts` | e2e `stage2`, `dbl` |
| 4 `[` `]` | ✅ | ✅ | `keyboardInput.ts` | e2e `stage2` |
| 5–6 Redo/undo shortcuts | ✅ | ✅ | `input/keyboard.ts` | e2e `run` |
| 7 `?` | ✅ | ✅ | `input/keyboard.ts` | e2e `run2`, `stage3` |
| 8 Other keys with ⌘/Ctrl/Alt ignored | ✅ | ✅ | `input/keyboard.ts` | e2e `stage3` |
| 9 Digits → stickers, always consumed | ✅ | ✅ | `keyboardInput.ts`, `stickerKeys.ts` | e2e `stage2` |
| 10 Letters D V K T O P H X F L S C G R | ✅ | ✅ | `input/keyboard.ts` | e2e `stage3` (each key), `run` |
| Last pointer position tracked (hover, fingers) | ✅ | ✅ | `engine/surfaceInput.ts` | e2e `stage2` (T, paste, stickers) |

## §16 Data model

| Item | Web | iOS | Where (web) | Verified by (web) |
|---|---|---|---|---|
| Strokes / text / images with the listed fields; image layer + stable order; version; no legacy fields; 8-byte ids; stroke precision; per-item merge by id with id-only tombstones; images as file references; unknown items and extra bytes kept; normalised stickers and copies | ✅ | ✅ | `_lib/board/types.ts`, `validate.ts`, `content.ts`, `_lib/sync/board-replica.ts`, `_lib/codec/*` | e2e `run` (version), `stage2`, `account`; logic vectors `merge/`, codec vectors |

## §17 Accounts, saving and integration

| Item | Web | iOS | Where (web) | Verified by (web) |
|---|---|---|---|---|
| 17.1 Sign-in page, emailed 6-digit code (no link), errors; session survives reloads and opens offline; ended-session notice keeps the device copy | ✅ | ✅ | `SignIn.tsx`, `AuthGate.tsx`, `_lib/store/auth.ts` | e2e `account` |
| 17.1 Sign in with Apple / Google beside the emailed code, only where configured (`NEXT_PUBLIC_AUTH_PROVIDERS`, iOS `AUTH_PROVIDERS`; default none); Apple first and as prominent; drawn locally, nothing of Apple's or Google's loaded before a press; web: Auth redirect with PKCE, back to the same page, cancel silent, errors said; iPad: native Apple with hashed nonce (`id_token`), Google via the system sheet with PKCE and `se.altu.draw://auth-callback`; relay-address line; Settings lists methods and the (relay) address; deleting an Apple account confirms with Apple and the server revokes at Apple (Apple unreachable: one retry, then "Delete anyway" deletes without revoking, logged — never stuck); provider profile data not stored | ✅ | ✅ | `SignIn.tsx`, `ProviderButton.tsx`, `_lib/store/oauth.ts`, `auth.ts`, `settings/Settings.tsx`, `server/apple/siwa.ts`, `server/account/delete.ts`, migration `20261203000000_minimal_identity_data.sql` | e2e `social`; unit `oauth.test.ts`, `siwa.test.ts`, `delete.test.ts`; pgTAP `identity_data.test.sql` |
| 17.1 App Review sign-in: a code Auth refuses as wrong/expired is tried at `POST /api/auth/review-code` where configured (web `NEXT_PUBLIC_REVIEW_SIGNIN`, iOS `REVIEW_SIGNIN` + `WEB_URL`); server: `REVIEW_EMAIL`/`REVIEW_CODE` + service key or 404, constant-time compare, 401 like a wrong code, 10 tries/IP/15 min, account created on first use, nothing logged; no visible UI | ✅ | ✅ | `server/auth/review.ts`, `api/auth/review-code/route.ts`, `_lib/store/auth.ts`; iOS `CanvasStore/Auth.swift`, `AppConfig.reviewSignInURL` | e2e `review`; unit `review.test.ts`; Swift `OAuthTests` (review fallback) |
| 17.2 Library in the account: ids made on the device, catch-up (start, front, online, 30 s), last writer per field, trash and 30-day purge (server daily, device as fallback), Recently deleted with Restore / Delete now / Empty Trash | ✅ | ✅ | `_lib/store/library.ts`, `library/Library.tsx`, `server/maintenance/purge.ts` | e2e `account`, `plan`; unit `store.test.ts`, `purge.test.ts` |
| 17.2 Library look: brand-navy header with the Altu Draw mark and name, lime New board, lavender folder previews and hover edge, lavender Trash count, branded empty state | ✅ | ✅ | `library/library.module.css`, `BrandMark.tsx`; iOS `LibraryView.swift`, `LibraryParts.swift` `BrandMark` | by eye (screenshots); colours from `color.brand` via `pnpm codegen:check` |
| 17.3 Nothing until ready; open from the device copy, then catch up in one request; notices (not found, deleted, not on this device, newer version) | ✅ | ✅ | `library/CanvasPage.tsx`, `_lib/store/boards.ts` | e2e `account`; unit `store.test.ts` |
| Board shown on open = step 0; re-created per id | ✅ | ✅ | `CanvasBoard.tsx` (`key`), `history.ts` | e2e `run` |
| 17.3 Change checks (open, front, online, 30 s); merge touches only changed items, keeps the stroke in progress, folded into every undo step; deleted elsewhere closes the canvas | ✅ | ✅ | `_lib/store/account.ts`, `boards.ts`, `BoardEngine.applyRemote`, `history.ts` `rebase` | e2e `account`; logic vectors `merge/` |
| 17.4 Commit per step; device save 400 ms; one patch 1.5 s after the last change; at once on hide, close and leave (keep-alive, ≤ 60,000 bytes); patch stored once per id | ✅ | ✅ | `_lib/store/boards.ts`, `remote.ts` | e2e `account`; unit `store.test.ts`; pgTAP |
| 17.4 Outbox: written with the change, sent in order, retried (2, 5, 15, 30 s; front; online), saves of one board folded, refused changes set aside | ✅ | ✅ | `_lib/store/outbox.ts`, `local.ts` | unit `store.test.ts`; e2e `account` (offline) |
| 17.4 Compaction at 100 patches or 64 KiB; a race loses nothing | ✅ | ✅ | `_lib/store/boards.ts` `compact` | unit `store.test.ts`; e2e `account`; pgTAP |
| 17.5 Pictures: kept on the device, uploaded once before the patch, downloaded once; clean-up of unused files (not in the first hour, not while a trashed canvas uses them); undo after clean-up uploads again | ✅ | ✅ | `_lib/store/files.ts`, `_lib/board/files.ts` | unit `store.test.ts`; e2e `account`; `pnpm db:smoke` |
| 17.6 Data from before accounts imported once, no duplicates across devices, old data left in place; canvases the free limit refuses stay in the browser, are counted in a notice and imported after subscribing | ✅ | n/a | `_lib/store/legacy.ts`, `account.ts` `importLegacy` | unit `store.test.ts`; e2e `account` |
| 17.7 Sign-out sends what waits, warns (Export / Sign out anyway) when changes would be lost, then removes the session, the device copy, the account's device ids and every other stored key; keeps Pencil-only, the language, the import note | ✅ | ✅ | `_lib/store/account.ts` `signOut`, `wipeDevice`; `_lib/store/device.ts` | e2e `account`, `plan`; unit `store.test.ts` |
| 17.8 Settings (Account, Export, Subscription, About) in English and Swedish; change email; export zip built on the device; free plan and paywall; subscription by seller; delete account with a fresh code | ✅ | 🟡 | `_components/settings/*`, `_lib/i18n.ts`, `_lib/export/*`, `_lib/store/billing.ts`, `server/**` | e2e `plan`, `hosted`; unit `store.test.ts`, `src/server/**/*.test.ts`; `pnpm db:test` |
| 17.8 Read-only boards: when Plus ends over the limit the 3 most recently edited canvases stay editable and the rest are read-only, frozen by the server (`PT403`); notice with Subscribe and Export, tools, shortcuts and paste off, badge and no rename in the library; refused edits kept on the device and sent after subscribing; ends at the limit or on subscribing; legacy import never blocked | ✅ | ✅ | `supabase/migrations/20261202000500_plan_lock.sql`; `_lib/board/engine/BoardEngine.ts` `setReadOnly`, `_lib/board/input/*`; `toolbar/Toolbar.tsx`, `library/Library.tsx`, `library/CanvasPage.tsx`; `_lib/store/account.ts` `refused`, `billing.ts` `isReadOnly` | e2e `plan`; unit `store.test.ts`; `pnpm db:test` (`plan_lock.test.sql`), `pnpm db:smoke` |
| Tab title while open | ✅ | 🟡 | `CanvasPage.tsx` | e2e `run`, `stage3` |
| Leaving saves at once (stroke in progress committed first) | ✅ | ✅ | `CanvasBoard.tsx` (`finishOpenActions` layout cleanup), `_lib/store/boards.ts` `close` | e2e `stage3`, `account` |
| 17.9 Screen kept awake while the board is showing (open, in front, no Settings or paywall over it); lets go after 15 min (`KEEP_AWAKE_IDLE_MS`) without a press or key, taken back by the next; web: Screen Wake Lock, asked again when the tab is visible, failures ignored; iPad: `isIdleTimerDisabled` | ✅ | ✅ | `_lib/board/keepAwake.ts`, `_components/board/useKeepAwake.ts`, `CanvasBoard.tsx` | unit `keepAwake.test.ts`; iPad (REAL-DEVICE-CHECKLIST 10.9) |

## §18 Changes from the current canvas

| # | Item | Web | iOS | Where (web) | Verified by (web) |
|---|---|---|---|---|---|
| 1 | Loaded board shown, step 0 | ✅ | ✅ | `history.ts`, `CanvasBoard.tsx` | e2e `run` |
| 2 | Native non-passive wheel | ✅ | ✅ | `engine/surfaceInput.ts` | e2e `run`, `run2` |
| 3 | Fingers don't select/fill and pan | ✅ | ✅ | `canvasInput.ts` claims | e2e `stage2` |
| 4 | Pencil-only complete (no finger double-tap / text) | ✅ | ✅ | `canvasInput.ts`, `TextLayer.tsx`, `BoardOverlay.tsx` | e2e `stage2b` |
| 5 | Three-finger pinch re-bases | ✅ | ✅ | `input/gestures.ts` | review; iPad |
| 6 | Handle drags handle cancel, no empty steps | ✅ | ✅ | `handleDrag.ts`, `liveEdit.ts` | e2e `stage2b` |
| 7 | Speck cleanup synced, part of the action | ✅ | ✅ | `activation.ts` | e2e `dbl` |
| 8 | One press deactivates after double-tap | ✅ | ✅ | `pressPolicy.ts` | e2e `dbl` |
| 9 | Palm guard blocks sliders/inputs | ✅ | ✅ | `input/palmGuard.ts` | e2e `stage3` |
| 10 | Shape dropdown closes on pointerdown, clamped | ✅ | ✅ | `useFloatingPanel.ts`, `_lib/ui/floating.ts` | e2e `run`, `stage3` |
| 11 | Escape with a menu open only closes it | ✅ | ✅ | `useFloatingPanel.ts`, `keyboardInput.ts` | e2e `stage3` |
| 12 | Delete shows for a Select selection | ✅ | ✅ | `Toolbar.tsx` | e2e `stage2` |
| 13 | Clear board confirmation | ✅ | ✅ | `Toolbar.tsx` | e2e `stage3` |
| 14 | One undo step per editing session; 200 cap | ✅ | ✅ | `BoardEngine` groups, `history.ts` | e2e `stage2` |
| 15 | Marquee by drawn geometry | ✅ | ✅ | `selection.ts` `strokeMeetsRect` | e2e `stage2` |
| 16 | Select respects image layers | ✅ | ✅ | `selection.ts` `selectHitAt` | e2e `stage2` — see note 4 |
| 17 | Front/back images look the same | ✅ | ✅ | `render/scene.ts` | review; screenshots |
| 18 | Undo/redo clears selection | ✅ | ✅ | `BoardEngine.jump` | e2e `stage2` |
| 19 | Paste gap and stroke width | ✅ | ✅ | `importLayout.ts`, `content.ts` | e2e `stage2` |
| 20 | Shape tap stores nothing | ✅ | ✅ | `drawActions.ts` | e2e `run` |
| 21 | Eraser reach in board units | ✅ | ✅ | `input/eraser.ts` | e2e `run` |
| 22 | Pencil double-tap by distance and time — withdrawn: the tip has no double-tap (§8.2) | ✅ | ✅ | `engine/drawActions.ts` | e2e `dbl` |
| 23 | Notices respect safe areas | ✅ | ✅ | `board.module.css` `.notices` | e2e `stage3` (rule); iPad |
| 24 | Layer buttons have tooltips | ✅ | ✅ | `Toolbar.tsx` | review |
| 25 | Dropped features absent | ✅ | ✅ | — | review |
| 26 | Size label is a plain number | ✅ | ✅ | `MoreMenu.tsx` | e2e `stage3` |

## §19 Notices

| Item | Web | iOS | Where (web) | Verified by (web) |
|---|---|---|---|---|
| Stack position (14 px + insets), width, 8 px gaps, only cards take clicks | ✅ | ✅ | `board.module.css` `.notices` | e2e `stage3` |
| Card look, dismiss | ✅ | ✅ | `BoardNotices.tsx`, `board.module.css` | e2e `stage3` |
| Board notice, progress (spinner, messages), error (latest only), warnings | ✅ | ✅ | `BoardNotices.tsx`, `engine/importer.ts` | e2e `stage2`, `stage2b`, `run` |

## §20 Settings

| Item | Web | iOS | Where (web) | Verified by (web) |
|---|---|---|---|---|
| Persisted per device: Pencil-only. Per account: stickers | ✅ | ✅ | `pencilOnly.ts`, `_lib/store/stickers.ts` | e2e `run2`, `stage2`, `account` |
| Reset each open: tool, brush, shape, size, opacity, colour, LaTeX, hints, camera (the grid is now the board's background, §13) | ✅ | ✅ | `engine/uiState.ts` `initialUiState` | e2e `stage3` (defaults) |
| Reset each open: the highlighter slot (#f5c542, 16, 50%) | ✅ | ✅ | `engine/uiState.ts` `initialStyleSlots` | logic vectors `uiState.initialUiState` |

## §21 Acceptance checklist

| Item | Web | iOS | Where (web) | Verified by (web) |
|---|---|---|---|---|
| iPad with Pencil (8 items) | 🟡 | 🟡 | see §4–§8 | emulated in e2e; needs a real iPad — note 5 |
| iPad without Pencil (2 items) | 🟡 | 🟡 | §4.4 | e2e `run` (emulated touch); iPad |
| Mac (pinch, ⌘/plain/⌥ wheel) | ✅ | 🟡 | §2.4 | e2e `run`, `run2` (wheel events) |
| Everywhere (shortcuts, copy/paste between boards, stickers, PDF/image, per-device undo, reload) | ✅ | 🟡 | — | e2e `stage3`, `stage2`, `account`, `run` |

## Partial items and reasons

1. **§9.6 LaTeX grows to fit when not editing.** The display box grows to the
   rendered formula (CSS `min-height`), and the shown height is reported to
   the engine (`noteShownHeight`) so Select hits, marquees, the selection
   frame and double-click use the size on screen. The *stored* height is not
   changed: doing so outside an editing session would create (or rewrite)
   history steps and sync writes on every device that merely displays the
   box. Copy and sticker bounds use the stored height (their top-left, which
   is what normalisation needs, is unaffected).
2. **§14.2 tool buttons** are icon-only (14 px icons, key cap when hints are
   on). The spec gives text-button-like metrics (weight 600, 11 px padding)
   but no visible labels; names and tooltips carry the labels. Counted done;
   flagged as an interpretation (not a partial item).
3. **§14.3 hover look** is applied only under `@media (hover: hover)`, so a
   tapped button on the iPad doesn't keep a "stuck" hover background. On
   Mac (and an iPad with trackpad) it matches the spec exactly, including the
   1 px lift on fine pointers. Deliberate deviation; please confirm.
4. **§9.7 hit order** — counted done. The spec lists "text, ink, image
   (front images above ink, back images below it)"; the code checks front
   images before ink and behind-ink images after it, which is how §18.16
   reads.
5. **§21 iPad checks** (palm resting while writing, "=" and ":" staying two
   marks, Pencil double-tap, auto-arming, palm on toolbar, hold-to-snap,
   no text selection/callout, finger drawing and pinch) are covered by
   emulated pointer/touch input in headless Chrome, but WebKit's own palm
   rejection, gesture events and Pencil timing can only be confirmed on a
   real iPad.

## iOS partial rows (phase 7b)

What is there, and what each row still needs. Checked by `swift test` in
`ios/CanvasEngine` (logic vectors, engine sessions, golden renders, the
store's tests) and the XCUITest twins (docs/DEVELOPMENT.md § iPad app), the
account twins against the local Supabase stack. Paths are under `ios/`.

Phase 7a brought accounts, the library, the device's database, sync and
sign-out (`CanvasEngine/Sources/CanvasStore`, `Canvas/App`, `Canvas/Library`);
the `account` twins and the rest of `stage3` pass with them. Phase 7b
brought Settings, the paywall and the purchase (`Canvas/Settings`), the
export (`CanvasEngine/Sources/CanvasStore`), read-only boards in the engine
and account deletion; the `plan` twins pass with them (`node
ios/e2e-plan.mjs`). What is still partial:

- **§8.2 Apple Pencil** — the tip has no double-tap on either platform (two
  quick taps are writing; they used to activate a box or picture, which made
  writing on PDF pages select the page). The barrel double-tap and squeeze
  follow the system preference only and never activate anything under the
  hovering tip (`Canvas/Board/BoardSession.swift` `pencilBarrelAction`). To be
  tried on a device.
- **§9.6 Box grows to fit — rendered LaTeX when not editing** — as the web
  (note 1): the shown height is reported to the engine and the stored
  height is left alone. Formulas are KaTeX rendered in an offscreen
  `WKWebView` and kept as pictures (`CanvasEngine/Sources/CanvasLatex`,
  `Canvas/Board/Text/LatexCache.swift`); the system's WebKit sets lines up
  to one device pixel from the browser the goldens were made in, and falls
  back to other fonts for letters Hanken Grotesk lacks
  (docs/DEVELOPMENT.md § iPad text and LaTeX).
- **§9.8 Copy, cut, paste** — the selection goes to `UIPasteboard` as the
  web's marker text, as board content in the app's own type
  (`se.altu.draw.selection`, so it pastes in another launch or on another
  device through Universal Clipboard) and as a PNG for other apps. The
  web's copy "for other tabs" has no counterpart. Whether ⌘V of content
  from another app brings up the system's paste alert can only be seen on
  a device.
- **§10.1 Sources** — paste, drag and drop from other apps
  (`UIDropInteraction`), and two tiles in the More menu that the web does
  not have: Add photo (`PHPickerViewController`, no photo-library
  permission needed) and Add file (`UIDocumentPickerViewController`). The
  spec says "no Insert button"; the tiles are there because an iPad has no
  file manager to drag from when the app is full screen. To be confirmed.
  A drag from another app cannot be made in the simulator: the importer is
  given the dropped files by the test bridge, and the real drag is on the
  device checklist.
- **§10.2 Processing** — ImageIO and PDFKit off the main thread, one page at
  a time (`Canvas/Board/Imports`). Two differences from a browser: a JPEG
  whose EXIF orientation is not "up" is re-encoded upright instead of kept
  byte for byte, and SVG pictures, which ImageIO cannot decode, give the
  "could not be read" error.
- **§1 Title** — the app's name is "Altu Draw"; a native app has no tab
  title, and the board's name is not shown while it is open (the web shows
  it only in the tab).
- **§17.8 Settings** — built and checked against the local stack as the
  web's (spec/platforms.md "Settings, the plan and the purchase on the
  iPad" lists the differences). Partial because the purchase itself runs in
  the simulator against a stand-in for the App Store
  (`Canvas/Debug/TestStorefront.swift`; docs/BILLING.md says why): StoreKit's
  products and prices, Apple's purchase sheet, the trial, Restore, a renewal
  arriving on its own, Apple's subscription list and the share sheet of the
  export need the sandbox on a real iPad (device checklist, sections 18–22).
- **§14.8 Listbox semantics** — menus are accessibility containers with
  selected options; the web's roles have no exact UIKit counterpart. To be
  reviewed with VoiceOver on a device. A press on any other toolbar control
  closes the open menu, then acts.
- **§15 Keys** — Escape, Backspace and ⌘ shortcuts are checked through the
  test bridge or real key events, depending on what XCUITest can type
  (`CanvasUITests/BoardTestCase.swift`); all of them are on the device
  checklist with a hardware keyboard.

Needs a **real iPad** (ios/REAL-DEVICE-CHECKLIST.md):

- **§14.3 Visual tokens** — every value comes from the generated tokens.
  Hover looks and the 1 px lift apply with a pointer device and cannot be
  seen in the simulator's tests; the focus ring for full keyboard access is
  not built.
- **§21 Acceptance checklist** — palm, Pencil, hover, barrel double-tap,
  trackpad and 120 Hz pacing. In the simulator the same rules are driven
  through the test bridge (a touch read as a Pencil, scripted pointers).
