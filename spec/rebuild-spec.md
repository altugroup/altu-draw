# Altu Draw rebuild: behaviour specification

Status: **draft for review**. Written 2026-11-26.

> **Both apps.** This is the behaviour contract for the web app and the native iPad app. It was written for the web rebuild, so some sections name browser mechanisms; [platforms.md](platforms.md) marks each section as shared, web-only or iPad-only and says what the native app uses instead. [conformance.md](conformance.md) tracks both apps.

This document describes what the canvas does: what you see, what each input does, and how it feels. It is the only description of the current canvas the builders get. It contains no source code and no internal names from the current implementation, and builders must not look at that implementation (see §0).

Units: **screen px** are CSS pixels on screen. **Board units** are world coordinates; 1 board unit = 1 screen px at 100% zoom.

Where the current canvas has a bug, this spec describes the *intended* behaviour, and §18 lists every such change so it can be reviewed.

---

## 0. Ground rules for the rebuild

- **Clean room.** Build only from this document, public documentation (MDN, WebKit/Safari docs, React/Next.js docs, library docs) and your own knowledge.
- **Do not open, search or copy from** any of these:
  - the current canvas workspace component
  - the board maths and render libraries
  - the gesture hook and pen-input module
  - the toolbar dropdown and popover components
  - the shape icons and LaTeX text components
  - the snapshot thumbnail component and the library's row menu
  - the document import library
  - the page and global stylesheets
  - the board type definitions
  - anything under an `impress` path
- **You are given, and may read and change, the code written for this app after the fork:**
  - the canvas library (folders and canvases list)
  - device-to-device sync and the archive server API
  - stickers storage
  - hold-to-snap shape recognition
  - the id helper
  - the sync button and sticker drawer components (their markup; restyle as needed)
  - the deploy files

  Device-to-device sync, the archive server API, the sync button and the deploy files were removed in phase 2 (docs/PLAN.md §6). §14.6 and §17 describe what replaced them: an account, and saving to it.
- **Data model: start fresh.** Existing saved boards do not need to open. Design a new board format (§16) and adapt the library and sticker code to it.
- **Stack:** Next.js (App Router) + React + TypeScript, HTML canvas 2D. Libraries allowed:
  - lucide-react (icons)
  - KaTeX (formulas)
  - pdf.js (PDF import)
  - Hanken Grotesk via next/font
  - Anything else needs a reason.
- **The iPad with Apple Pencil is the primary device.** Mouse, trackpad and finger-only touch must also work well.

---

## 1. Page and surface

- **Full-screen board.** The canvas page is a full-screen board: black (#000000), with no page padding or frame. The page never scrolls or zooms as a page.
- **Viewport.** The viewport uses `viewport-fit=cover`.
  - The board runs under the safe areas.
  - The toolbar, menus and notices stay out of them.
  - The page always declares a light colour scheme, so native form controls stay light even in OS dark mode.
- **Fonts.** Hanken Grotesk is used for all UI and for text boxes, with system-ui then sans-serif as fallbacks, and antialiased.
- **Brand colours:**
  - navy #333b61
  - yellow #ffde59
  - pink #f7b5a6
  - teal #94dede
- **Board surface:**
  - Has no native touch gestures, text selection or iOS long-press callout.
  - Text boxes and inputs re-enable text selection.
- **Document title.**
  - Defaults to "Altu Draw", with the description "An infinite whiteboard." Search engines are told not to index or follow.
  - While a canvas is open, the title is "{canvas name} · Altu Draw".
- **Content layers on the board, from bottom to top:**
  1. Board canvas: background, grid, images behind the ink, and the committed ink.
  2. This device's in-progress stroke, on its own overlay layer.
  3. Nothing. (A second overlay layer showed other devices' strokes in progress until phase 2, §17; it has been removed. The numbering is kept.)
  4. Images in front of the ink.
  5. Brush preview circle.
  6. Text boxes. The box being edited sits above the other boxes.
  7. Selection frame and marquee.
  8. Notice cards.
- **Above the board:**
  - The toolbar floats above the board.
  - Menus and popovers float above everything else.

---

## 2. Camera, pan and zoom

### 2.1 Camera model

- A screen point = board point × zoom + offset, measured from the board's top-left corner.
- **Initial camera:** offset (0, 0) and zoom 1, so the board origin is at the top-left of the view.
- **"Back to start"** (O key or the menu tile) restores the initial camera.
- **Zoom limits** are **0.001 to 1024**.
  - A requested zoom is clamped to these limits.
  - A non-finite zoom becomes 1.
  - When zooming around an anchor point, clamp first and then keep the anchor fixed. At a zoom limit, the board must not slide sideways.
- **The board is unbounded** in every direction.
- **Camera writes** always build on the latest camera value, never on a stale rendered value. Two writes in one event must see each other.
- **On resize,** the offset shifts by half the size change, so the view stays centred.

### 2.2 One-finger pan

A finger pans the board when it is not drawing. That covers:
- every case in Pencil-only mode, and
- the Select, Fill and Text tools, where a finger pans only if its press did not hit anything to act on (see §9 and §18).

A **mouse or pen** pans only while a modifier key is held at press time: ⌘/Ctrl, Alt/Option or Shift. A modified press never starts a tool action.

How a pan behaves:
- It is absolute: offset = offset at start + total pointer movement since start. The board follows the pointer one-to-one.
- Only the pointer that started the pan moves the camera.
- The pan ends when that pointer lifts or is cancelled, or when a mouse leaves the board.

### 2.3 Two-finger pinch

- When a second finger lands, any pan is dropped and a pinch begins.
- **At the start, record:**
  - the midpoint of the two fingers
  - the distance between them
  - the zoom
  - the board point under the midpoint
- **On every move:**
  - zoom = clamp(starting zoom × current distance ÷ starting distance)
  - the offset is set so the recorded board point sits under the *current* midpoint
  - so the pinch zooms and pans at the same time, and each frame is computed from the start values, not added up frame by frame
- **When a finger lifts or is cancelled:**
  - With one finger left, the gesture becomes a one-finger pan from the current camera and that finger's current position, with no jump.
  - With three fingers down and one lifting, the pinch restarts from the current positions of the two that remain.
- The gesture ends when the last finger leaves.

### 2.4 Wheel and trackpad

- Use a **native, non-passive** wheel listener on the board and always prevent the default action, so the browser page never scrolls or zooms.
- **⌘/Ctrl + wheel** (including a trackpad pinch, which browsers report as Ctrl + wheel):
  - zooms by a factor of e^(−0.002 × deltaY), anchored at the cursor
  - scrolling down zooms out
- **Alt/Option + wheel** (without ⌘/Ctrl) changes the brush size by one step per wheel event:
  - Step by current size: 0.5 below 4, 1 below 20, 2 below 60, 4 below 200, otherwise 8.
  - Shift doubles the step.
  - Wheel down (positive deltaY) makes the brush larger; wheel up makes it smaller.
  - The size is clamped to 1–600.
  - The brush preview circle shows at the cursor while sizing.
- **Plain wheel, two-finger scroll and Shift + wheel** pan the board: offset −= (deltaX, deltaY).
  - Normalise `deltaMode` so a line or page step pans a sensible distance.

### 2.5 Zoom slider

- The slider is on a log scale: its position is ln(zoom), ranging from ln(0.001) to ln(1024) in steps of 0.01.
- Changing it zooms around the centre of the view.
- **Label:** zoom × 100, then "%":
  - a whole number at 10% and above
  - one decimal from 1% up to 10%
  - two decimals below 1%

---

## 3. Pointer handling and platform requirements

These are hard requirements; most of them exist because of iPadOS Safari behaviour.

### 3.1 Required CSS

- `touch-action: none` on all of these:
  - the board surface and the canvas
  - images
  - every drag handle
  - the selection frame and its corner handles
- On the board surface:
  - `user-select: none`, together with the `-webkit-` prefixed form
  - `-webkit-touch-callout: none`
  - Without these, a Pencil press-and-drag starts a text selection and shows the "Copy" callout.
- **Exceptions:**
  - `textarea` and `input` elements inside the board opt back in to text selection.
  - Text in boxes that are not being edited stays unselectable.
- `html` and `body` fill the full height with `overflow: hidden`.
- Do **not** set `user-scalable=no` or `maximum-scale`.

### 3.2 WebKit gesture suppression (on the board surface)

- Call `preventDefault` on Safari's `gesturestart`, `gesturechange` and `gestureend` events. iPadOS ignores `touch-action` for pinch; without this, two fingers zoom the page and WebKit cancels the app's pointers.
- **Non-passive `touchstart` and `touchmove` listeners** call `preventDefault` **only when more than one touch is down**:
  - WebKit counts the Pencil as a touch, so a resting palm plus the Pencil is two contacts.
  - While deciding whether that is a pinch, WebKit holds back the second contact's pointer events, and it cancels them if it claims the gesture. A quick dash written over a resting palm would then be lost.
  - The block must happen at `touchstart`; `touchmove` is too late.
  - A lone finger is not blocked, so taps on buttons inside the board still click.

### 3.3 Pointer capture

- **Implicit capture.** A touch, or a pen on a touchscreen device (`navigator.maxTouchPoints > 0`, which in practice means Apple Pencil), is already captured to the element it landed on.
- **Never capture such a pointer on a different element.** On WebKit that stops or redirects its later moves, so a stroke would get only its first point.
  - Capturing it on the element it landed on is fine.
- **Mouse, or a pen without a touchscreen:** call explicit `setPointerCapture` on the element that owns the drag, so the drag keeps going when the cursor leaves that element.
- **Drag handles** capture the pointer on themselves.

### 3.4 `pointerleave` during a gesture

- WebKit fires `pointerleave` in the middle of pinches, pen pans and strokes.
- **Ignore `pointerleave` from touch pointers and touchscreen pens.** Their own `pointerup` or `pointercancel` still arrives.
- **For a mouse:**
  - `pointerleave` on the canvas ends and commits the current stroke.
  - `pointerleave` on the board ends a pan.
  - Any `pointerleave` hides the brush hover preview, unless the brush size is being adjusted.

### 3.5 Event order and pass-through

- **The canvas handles input before the board's pan/pinch layer.** The canvas marks a stroke as open first, then the gesture layer sees it.
- **Images never take the pointer,** even when selected. A stroke can start on top of a picture.
- **Handles stop propagation.** These are the image move/resize, text move/resize, and selection frame/corner handles. Pressing a handle never draws or pans.
- **Text boxes:** outside the Text tool they let the pointer through.
- **`preventDefault` on pointerdown.** The canvas calls it when it starts a stroke, starts an eraser sweep, selects, fills, or consumes a press.
  - In the Text tool it does **not** call `preventDefault`. The browser needs that tap to focus the new box's textarea.

---

## 4. Who may draw: ownership and palm rejection

### 4.1 Opening a stroke (Draw tool, pointerdown on the canvas)

Checks run in this order:

1. **Pen first.** If the pointer is a pen, run the Pencil-detection check (§5.2) first. This happens whatever the tool and whatever modifiers are held.
2. **Modifier held.** If any modifier key is held, do nothing on the canvas. The press pans instead.
3. **Pencil-only and a finger.** If Pencil-only mode is on and the pointer is a touch, do nothing on the canvas. The finger navigates.
4. **Second finger.** If the pointer is a touch and another tracked finger is already down, do nothing. This finger is the second finger of a pinch.
5. **A stroke is already open under a different pointer:**
   - If the new pointer is a pen and the open stroke belongs to a finger, discard the finger's stroke without committing it, and let the pen open a new one. The finger stroke was the palm landing just before the Pencil.
   - Otherwise ignore the new pointer completely.
6. **An image is active.** If an image is active, this press only deactivates it. It draws nothing. See §18 for the double-tap case.
7. **Otherwise,** dispatch by tool.

### 4.2 Ownership

- The pointer that opened a stroke **owns** it, identified by its id and type.
- Only the owner may extend the stroke or end it.
- Ignore moves, ups and cancels from every other pointer.
  - iPadOS cancels touches it decides are the resting hand, and the palm lifts on its own.
  - Ending the pen's stroke on those events would cut letters short.
- The same ownership rule applies to eraser sweeps, selection drags and handle drags.

### 4.3 Fingers while a pen is drawing

- **A finger that lands while a non-finger stroke is open is a palm.** It is not tracked, and it cannot pan or pinch.
- **A finger that was already down before the pen landed:**
  - If it was panning, the pan stops as soon as the pen opens a stroke.
  - It can never move the camera while the pen draws.
  - It does not resume panning after the pen lifts; a new touch is needed.

### 4.4 Second finger during a finger stroke

This applies with Pencil-only off.
- When a second finger lands while a finger is drawing, the finger's stroke is **aborted**:
  - nothing is committed
  - the live preview is cleared
- The gesture becomes a pinch from the true finger positions. The pinch layer keeps tracking a drawing finger, but that finger never pans while drawing.
- An interrupted **stroke-eraser sweep** keeps what it already removed and commits it.

### 4.5 Toolbar palm guard

- iPadOS rejects the palm only on the canvas. A hand resting on the toolbar would still press buttons.
- **Track Pencil activity on the window, in the capture phase:**
  - pen `pointerdown`
  - pen `pointermove` with any button pressed (a hovering Pencil does not count)
  - pen `pointerup`
- **Block a finger input** on the toolbar, or on any menu or popover opened from it, if the Pencil was active at any time from **1000 ms before that touch began** until the input. Blocked inputs are:
  - clicks
  - slider changes
  - any other input
- Mouse input, pen input, and finger taps with no recent Pencil activity are never blocked.

---

## 5. Pencil-only mode

### 5.1 Behaviour

- When on, **only `pointerType: "pen"` draws, erases, selects, fills or creates text boxes.**
- **Fingers only navigate,** in every tool:
  - one finger pans
  - two fingers pinch
- Palm rejection still applies. A finger landing while the pen is drawing is a palm, not a pan.

### 5.2 Auto-arming

- **Every pen pointerdown on the canvas checks** whether a pen has ever been seen on this device. This applies with any tool, with or without modifiers.
- **On the first time:**
  - record that a pen has been seen
  - if the user has **never chosen** a setting, turn Pencil-only **on**
  - show the board notice: **"Pencil detected — a finger now pans the board instead of drawing. Turn "Pencil only" off in the toolbar to go back."**
- **The notice:**
  - is dismissable
  - hides itself after **8 s**; showing it again restarts the timer
- A pen pressing the toolbar does not count; only the canvas arms the mode.

### 5.3 Manual toggle

- The "Pencil only" tile in the ⋯ menu is always shown, even before a pen has been seen.
- **Toggling it:**
  - sets the value
  - records that the user has chosen, so auto-arming never overrides that choice again
- This matters for third-party styluses that report themselves as touch.

### 5.4 Persistence

- **Per device and browser, not per account.**
- **Stored in localStorage as three flags,** all off by default:
  - enabled
  - pen seen
  - user chose
- **Open tabs stay in sync.** A `storage` event for the entry, or for a cleared store, updates every open tab immediately.
- **Fallbacks:**
  - Storage errors, for example in Safari private mode, or a malformed value: use the defaults, and keep changes in memory for the session.
  - The server render and the first render are always off.

---

## 6. Stroke capture

### 6.1 Start

- **Capture and ownership.** Capture the pointer on the canvas and record the owner.
- **Brush preview.** Hide the hover preview and leave sizing mode.
- **First point.** The first point is the down position, in board units.
- **What the stroke takes from the toolbar:**
  - colour
  - brush
  - shape
  - opacity: the opacity slider value
  - width: the size slider value, in **board units**, so a setting draws the same width on the board at any zoom
- **Draw immediately** on the live overlay.

### 6.2 Freehand points

- **Use every coalesced sample** on each move of the owning pointer, from `getCoalescedEvents()`. If that returns nothing, use the event itself.
  - The Pencil samples at 240 Hz while `pointermove` arrives once per frame, so a fast dash would otherwise be a stub.
- **Spacing.** Add a sample only if it is **at least 0.75 screen px** from the last stored point.
- **After each move:**
  - redraw the live overlay
  - update hold-to-snap (§7)

### 6.3 Shape points

- **Two points only.** For line, square, circle, triangle and right triangle, the stroke has the down point and the current point.
- **Each move** replaces the second point. Coalesced samples are not used.

### 6.4 End

This happens on the owner's `pointerup` or `pointercancel`.
- **Last point.** On a real `pointerup` only, add the up position to a freehand stroke, using the same spacing rule, unless the stroke has been frozen by a polygon snap.
  - A quick dash often lifts before the last move event reaches the page.
  - A cancel's position is unreliable, so it is not used.
- **Cancel** any pending snap timer.
- **Commit** the stroke as one undo step and hand it to the store (§17.4). A cancelled stroke is kept as far as it got.
- **Remember** the stroke as recently completed with a timestamp. Keep the last 4.
- **Clear** the overlay and ownership.
- **Then** evaluate the Pencil double-tap (§8.2).

### 6.5 Taps and tiny strokes

- **A tap with no movement** commits a one-point freehand stroke, drawn as a filled dot with the stroke width as its diameter.
- **A tap with a two-point shape tool** stores nothing.
- **A click artifact** is a stroke whose points span **at most 8 × 8 screen px** at the zoom it was drawn at.

### 6.6 Brush hover preview

- **When it shows.** In the Draw tool, with no stroke open, a hovering mouse or Pencil shows a circle at the pointer.
- **Pen and Neon:**
  - Filled with the active colour at the stroke opacity.
  - Diameter is width × zoom.
  - 1 px outline in rgba(23,32,38,0.16).
- **Stroke eraser:**
  - Circle of the eraser's reach (§6.7).
  - Fill rgba(228,87,46,0.12), outline rgba(228,87,46,0.7).
- **Hiding.** The preview hides while drawing and when the pointer leaves the canvas, unless a size or opacity slider is being dragged or Alt + wheel sizing is in progress.
- **Centred preview.** Dragging the Size or Opacity slider shows the preview at the centre of the view until release.

### 6.7 Stroke eraser

The stroke eraser deletes whole strokes.
- **Press.** Capture the pointer, mark a sweep as open with this pointer as owner, and remove every stroke touched at the press point. Palm rejection and pinch-abort rules apply as for a stroke.
- **Each move** removes every stroke that touches the **segment** from the previous position to the current one. A fast flick across a thin line still catches it.
- **Reach.**
  - Radius on screen = max(size × zoom ÷ 2, 6) screen px.
  - A stroke is touched when the segment comes within radius + half that stroke's width of the stroke's outline.
  - Outlines by stroke type:
    - freehand: the polyline
    - line: a segment
    - square, triangle and right triangle: the closed outline
    - circle: the ring only; the inside of a circle is not part of it
- **Cannot erase:** text boxes and images.
- **Undo.** Strokes vanish as they are touched. The whole sweep is **one** undo step, committed on lift and only if something was removed.

---

## 7. Hold-to-snap

The existing shape-recognition code may be reused and adapted. This section is the required behaviour.

- **Freehand strokes only.**
- **Timer:**
  - Hold time is **500 ms**, with a jitter tolerance of **6 screen px**.
  - On each move, if there is no anchor or the pointer is more than 6 px from it, set the anchor to the current position and restart the 500 ms timer.
  - When the timer fires, test the stroke only if it is still open and still freehand.
- **Recognition** (minimum size m = 24 screen px in board units; resample the path to 64 evenly spaced points):
  - **Line:**
    - the chord is at least m
    - path length ÷ chord < 1.25
    - maximum deviation from the chord ≤ max(12% of the chord, 0.3 m)
  - **Triangle or rectangle:**
    - Closure: the end gap is at most 15% of the path length.
    - Corners are found by Douglas–Peucker simplification with a tolerance of 4.5% of the perimeter.
    - A corner is dropped when it lies within 12% of the line joining its neighbours.
    - Exactly 3 or 4 corners must remain.
    - Each side must be at least 0.5 m long and straight to within 12% of its own length.
    - **Triangle:** if all sides are within 12% of their mean, make it an exact equilateral triangle with the same centroid. Turn it to point straight up if it is within 8° of that, and keep the drawing direction.
    - **Four corners:** make a rectangle at the average tilt, levelled if within 8°. If its width and height are within 12% of each other, make it a square.
  - **Circle:**
    - least-squares fit
    - diameter at least 1.5 m
    - RMS distance from the fitted circle at most 0.2 × the radius
    - swept angle at least 270°, or end gap at most 0.6 × the radius
- **After a snap:**
  - Replace the live stroke immediately.
  - **Line or circle:** keeps following the pen until lift. The end point (line) or the rim point (circle) tracks the pen. Snap does not re-arm.
  - **Triangle or rectangle:** frozen. Later moves and the lift point are ignored.

---

## 8. Double-click and double-tap

### 8.1 Mouse or finger

- **Detection:** canvas pointerdown with a click count of 2 or more from a non-pen pointer, or a `dblclick` event that does not follow a pen press.
- **In Pencil-only mode,** a finger never triggers this.
- **On a double-click or double-tap at point P:**
  1. **If a text box contains P:**
     - remove recent click specks inside it (§8.3)
     - switch to the Text tool
     - deactivate any image
     - edit that box: focus it without scrolling and put the caret at the end
     - consume the next canvas press
  2. **Else, if an image contains P** (topmost first):
     - make it active and clear the active text box
     - remove click specks inside it
     - if the most recently created text box is empty and its top-left is inside that image, delete it (the first click made it in the Text tool)
     - consume the next canvas press

### 8.2 Apple Pencil double-tap

- **Never act on a pen pointerdown,** whatever the click count. Two quick short strokes, as in "=", ":" or a decimal point, are ordinary writing.
- **Decide on lift.** On a real `pointerup` it is a double-tap when all of these hold:
  - the stroke just committed is a click artifact
  - the previous committed stroke was committed within the last **800 ms**
  - the previous stroke is also a click artifact
  - the two strokes are within 24 screen px of each other
- **Effect:** the same as §8.1, steps 1 and 2. If no box or image is under the point, the two dots stay on the board.

### 8.3 Click-speck cleanup

- **Candidates:** the open stroke, plus the strokes committed within the last 800 ms (at most 4).
- **Removed only if** the stroke is a click artifact **and** its first point is inside the target box. Larger ink is never removed.
- **Effect on history and saving:** the removal becomes part of the same undo step as opening the box or image, and it is saved with it.

### 8.4 Consumed press

The next canvas press after one of these actions only calls `preventDefault`.

---

## 9. Tools

The tool modes are **Draw** (the default), **Select**, **Fill** and **Text**. Switching to any tool other than Select clears the selection and any marquee. Switching to Draw deactivates the active text box or image.

### 9.1 Brushes

The toolbar offers three:
- **Pen** (P): solid. Round caps and joins. Width = size. Opacity = the slider value.
- **Neon** (N): a glowing tube with a white core, drawn in three passes.
  - **Aura:** width 2.2 × size, stroke colour at 0.35 × opacity. Coloured shadow blur = clamp(6 × w, 24, 240) screen px.
  - **Tube:** width 1 × size, stroke colour at the stroke opacity, drawn **3 times** so the glow builds up. Shadow blur = clamp(3.5 × w, 12, 160).
  - **Core:** width 0.45 × size, white #ffffff, at the stroke opacity. White shadow blur = clamp(1.2 × w, 4, 60).
    - Web: WebKit paints a draw at full alpha when its shadow changed since the previous draw and `globalAlpha` did not, which made the core of a translucent stroke solid white. Draw the core inside its own `save()` level, entered at a different alpha (`pnpm fixtures:golden:neon` checks it).
  - Here w = max(1, size × zoom), so the glow scales with zoom between the clamps.
  - Neon shapes and dots glow too.
- **Stroke eraser** (X): see §6.7.

Common rules:
- A freehand stroke is a single polyline through its points, with no smoothing. A translucent stroke does not darken where it crosses itself; separate strokes stack.
- **Minimum width** on screen is 1 px.

### 9.2 Shapes

Chosen from the Shape dropdown. Choosing a shape also switches to Draw.
- **Freehand** (F): the default.
- **Line** (L): a straight segment from the start point to the end point.
- **Square** (S): always a square.
  - Side = max(|dx|, |dy|).
  - The start point is one corner, and the square extends in the drag direction on each axis.
- **Circle** (C): centre at the start point, radius = distance to the pointer.
- **Triangle** (G): an isosceles triangle filling the drag's bounding box. The apex is at the top centre and the base along the bottom. It always points up.
- **Right triangle** (R): vertices at the start point, at (start x, end y), and at the end point. The right angle is at (start x, end y), and it mirrors with the drag direction.

### 9.3 Colours

- **Quick colours** (six, always on the toolbar): #ffffff, #333B61, #e4572e, #2563eb, #2e7d32, #f5c542.
- **Full palette** (fifteen, in this order, in the "More colours" popover):
  - #ffffff, #333B61, #FFDE59, #F7B5A6, #00a6a6
  - #66bfbf, #e4572e, #ff8a4c, #f5c542, #2e7d32
  - #7ac943, #7b2cbf, #d946ef, #2563eb, #64748b
- **What the active colour applies to:**
  - new strokes, fills and text boxes
  - if a text box is being edited, that box is recoloured too, as one undo step
- **Default colour:** white.

### 9.4 Size and opacity

- **Size:** 1–600, step 0.5, default 1.5, in board units.
  - While a text box is being edited, changing the size sets that box's font size to max(18, 4 × size) ÷ zoom, as one undo step.
- **Opacity:** 5%–100%, step 5%, default 100%. The stroke eraser ignores it.

### 9.5 Fill (K, "cell" cursor)

- **What a tap fills.** A tap fills the **smallest-area** closed stroke that contains the point, using the active colour. The fill belongs to that stroke.
- **Fillable strokes:**
  - squares
  - circles with a radius above 0
  - triangles and right triangles
  - freehand strokes with at least 3 points whose end gap is at most max(2 × width, 20% of the diagonal of the stroke's padded bounding box); the gap is closed with a straight line
- **Not fillable:**
  - lines
  - images and text
  - the empty board (there is no flood fill)
- **Undo.** Re-filling with the same colour does nothing. Each fill is one undo step.
- **Rendering:**
  - fully opaque
  - even-odd rule, so self-intersecting loops get holes
  - painted beneath all ink
  - larger fills painted first, so a small filled shape is never hidden by a larger one
- **Moving with its stroke.** The fill moves, scales, copies and is erased together with its stroke.
- **Removal.** Only undo removes a fill.
- **A finger** that fills does not also pan.

### 9.6 Text boxes

**Creating a box**

- **Text tool, tap on an empty part of the board:**
  - If a box is being edited, the tap only stops editing.
  - Otherwise it creates a box at that point and focuses it.
- **T key:** switches to the Text tool and creates a box at the last pointer position (the view centre if unknown), focused.
- **A new box:**
  - Empty text, in the active colour.
  - Font size max(18, 4 × size) screen px.
  - 260 × 80 screen px.
  - All converted to board units at the current zoom, so a new box always looks the same size.
  - Creating it is one undo step.

**Editing**

- **How to start editing:**
  - With the Text tool, tapping a box's text edits it.
  - With any tool, a double-click or double-tap edits it (§8).
  - The caret goes to the end of the text.
- **Look while editing:**
  - placeholder "Type here…" at 38% opacity, weight 500
  - faint tint rgba(47,128,237,0.06)
  - 1.5 px inset frame and caret in #2f80ed
- **Undo for typing:** the edits from one editing session become a single undo step. The step is committed when editing stops or after 1 s without typing.
- **Height:** the box grows to fit its content and never shrinks automatically. The width stays fixed and text wraps.
- **Display:**
  - weight 600, line height 1.25, letter spacing −0.005em
  - padding 6 × 10 board units
  - whitespace preserved, long words broken, no background
  - scales with zoom
- **Text tool active:**
  - boxes that are not being edited show a text cursor
  - on hover they get a 1 px ring in rgba(127,146,232,0.6)
- **Other tools:** text boxes ignore the pointer.

**Moving and resizing** (box being edited)

- **Move grip:**
  - A pill 36 × 22 screen px in #2f80ed (hover #1f6fdc).
  - Shadow: 0, 2 px, 8 px blur, rgba(47,128,237,0.35).
  - Sits 28 px above the box's top-left corner.
  - Moves 4 px inside the box when the box's top edge is within 26 screen px of the top of the view.
  - Drag moves the box by the pointer movement ÷ zoom.
- **Corner handles (four):**
  - 12 px white squares with a #2f80ed 1.5 px border, centred 7 px outside each corner.
  - An invisible extra hit margin of 10 px.
  - The opposite corner stays fixed.
  - Minimum box size is 130 × 44 screen px.
  - Font size does not change.
- **Handles** keep a constant size on screen at any zoom.
- **Undo:** a move or resize is one undo step on release, and only if something changed. A cancelled drag reverts.

**LaTeX**

- **Toggle.** The LaTeX tile toggles it; on by default, not persisted. It affects only boxes that are not being edited. Editing always shows the raw source.
- **Delimiters:**
  - display math: `$$…$$` and `\[…\]`
  - inline math: `\(…\)` and `$…$`
  - checked at each position in this order: `$$`, `\(`, `$`, `\[`
  - a delimiter preceded by an odd number of backslashes is escaped
  - an opening delimiter with no closing one leaves the rest as plain text
- **Rendering:** KaTeX, without throwing on errors, so bad input shows KaTeX's inline error rendering.

**Cleanup and deleting**

- **Empty-box cleanup.** Whenever the edited box changes (including to none), every other box with empty or whitespace-only text is deleted. This is part of the current step, not a separate undo step.
- **Deleting a box:**
  - the toolbar Delete button while the box is active
  - or the Select tool
  - Backspace inside the box only edits text

### 9.7 Select (V, arrow cursor)

**Pressing the board** (any pointer)
- Capture the pointer and call `preventDefault`.
- **Hit-test** in this order and take the first match:
  1. the topmost text box
  2. the topmost visible ink, within 8 screen px plus half the stroke width
  3. the topmost image (front images above ink, back images below it)
- **Hit:** select that single item and start moving it immediately.
- **Miss:** clear the selection and start a marquee.
- **A finger** that selects or drags does not also pan. A finger press that hits nothing starts a marquee, unless Pencil-only is on, in which case it pans.

**Marquee**
- Look: 1 px dashed #2f80ed, fill rgba(47,128,237,0.08).
- **On release, it selects:**
  - every stroke whose drawn outline intersects the rectangle or lies inside it (by geometry, not by stored points)
  - every text box and image whose rectangle overlaps it
- **On cancel,** nothing is selected.

**Selection frame**
- **Shape:** the combined bounding box of the selected items. Stroke boxes are padded by max(4, 2 × width).
- **Look:** 1.5 px #2f80ed, fill rgba(47,128,237,0.06), move cursor.
- **Corner handles:** four, 12 px white with a #2f80ed 1.5 px border and 3 px radius, 7 px outside each corner, with a 10 px extra hit margin. Diagonal resize cursors.
- **Move:** pressing inside the frame moves every selected item by the pointer movement in board units. Each frame is computed from the original positions.
- **Resize:** a corner scales uniformly around the opposite corner. The scale factor is the pointer's projection onto the diagonal.
  - It never flips.
  - It stops at a smaller side of 12 screen px.
  - It scales point positions, stroke widths, text box positions, sizes and font sizes, and image positions and sizes.
- **Undo:** one step on release, only if something changed. A cancel reverts.

**Other selection actions**
- **Delete:**
  - Backspace/Delete deletes the selection, as one step.
  - The toolbar Delete button also shows while there is a selection.
- **Clearing:** Escape and tool switches clear the selection. Undo and redo clear it too.
- **"Save as sticker" pill:**
  - Position: centred 8 px above the frame.
  - Size and type: 26 px tall pill, white text 0.72 rem weight 700, Sticker icon 13 px.
  - Colour: #2f80ed, hover #1f6fd8. Shadow: 0, 4 px, 14 px blur, black at 25%.
  - Tooltip "Save as a sticker you can place on any board".
  - Pressing it does not start a drag.
  - Once that exact selection is saved, it reads "Saved as sticker {n}", turns green (#1d8a5a) and is disabled.

### 9.8 Copy, cut and paste

- **Copy and cut** (⌘/Ctrl + C or X):
  - Work only with the Select tool, outside text fields, and when no page text is selected.
  - Copy the selection in normalised form: shifted so the combined box starts at (0, 0), with fresh ids on paste.
  - Store it in memory and in localStorage, so another tab or board on this device can paste it.
  - If it is too big for localStorage, only this tab can paste it.
  - Put a plain-text marker (a fixed prefix plus the copy's id) on the system clipboard.
  - Cut also deletes the selection.
- **Paste:**
  - **Files.** Pasted files that are images or PDFs are imported (§10), even while a text field has focus.
  - **Board content.** Otherwise, outside text fields: if the clipboard text is the marker and the copy is still available, place the content **centred on the last pointer position** (or the view centre).
  - **Result:** one undo step, then the tool switches to Select with the pasted items selected.
  - **Stale marker.** Copying anything else replaces the marker, so stale board content is never pasted.

---

## 10. Images and PDF import

### 10.1 Sources

- **Paste:** `image/*` files, and PDFs (by MIME type or a `.pdf` name).
- **Drag and drop** onto the board, with the same file types.
- **Unsupported files** show an error card: "{name} is not an image or a PDF. Export it to PDF to add it."
- There is no Insert button.

### 10.2 Processing (on the device)

Every picture on a board is a **file**: JPEG or PNG, at most 1600 px on its longest edge, named by the SHA-256 of its bytes. The board item holds a reference to it — hash, format and pixel size ([board-format.md](board-format.md) §6.3) — never the bytes.

- **Kept unchanged:** a JPEG, or a PNG that has at least one pixel that is not fully opaque, of at most 1.5 MiB (1,572,864 bytes) with a longest edge of at most 1600 px.
- **Otherwise re-encoded:**
  - Decoded through an image element, so WebP, GIF, SVG and HEIC work where the platform supports them.
  - Drawn with the longest edge at most 1600 px, never enlarged.
  - A picture with transparency becomes PNG. Everything else becomes JPEG at quality 0.85, drawn on white.
- **Decode failure:** "{name} is not an image this browser can open".
- **PDF** (pdf.js, with PDF scripting disabled):
  - **At most 80 pages.** With more, the warning "Only the first 80 of {n} pages were added."
  - **Rendering:** each page with its longest edge at 1600 px, enlarged at most 4×, on white, as JPEG quality 0.85.
  - **A PDF with no pages:** "{name} had no pages to add."
- **Storing** (§17.5): the file is kept on the device at once, so importing works offline, and uploaded once per account when a board that shows it is saved. The same picture used twice, on one board or several, is one file.

### 10.3 Placement

- **One image box per page.**
- **Grid:** pages go in a grid up to 4 wide, left to right and then wrapping down.
  - The gap is 6% of the page width.
  - Each row is as tall as its tallest page, and pages are top-aligned.
- **Page width:**
  - When continuing a column, the column's width.
  - Otherwise clamp(0.8 × view width, 360, 1000) screen px converted at the current zoom, assuming a 900 px view width if it hasn't been measured yet.
  - Height follows the page's aspect ratio.
- **Drop:**
  - The grid is centred on the drop point.
  - Each further dropped file moves 48 screen px down and right.
  - The camera does not move.
- **Paste** (continue the column):
  - Find the lowest edge of any content (images, text boxes, and strokes including their width).
  - Find the image with the lowest bottom edge; its left edge and width define the column. With no images, the column starts at x = 0 and the width comes from the zoom.
  - The first file goes at (column left, lowest edge + 6% of the page width). On an empty board it goes at (0, 0).
  - Each later file in the same paste goes 6% of its page width below the previous file.
  - Then the camera centres on the first new page, keeping the zoom.
- **After placing:** imported pages go **behind the ink**. The first page becomes the active image. Each file is one undo step.

### 10.4 Layers

- **Two groups:** every image is either **behind the ink** or **in front of it**, with an explicit order within its group. The board's data model must represent this directly (§16).
- **New pages** go to the back of the behind-ink group, so later pages in a file sit behind earlier ones.
- **Layer down** (`[` or the button):
  - Moves the image one step back.
  - The backmost front image moves across to become the frontmost behind-ink image.
  - Disabled when the image is already at the very back.
- **Layer up** (`]`) works in mirror.
- Each layer change is one undo step.

### 10.5 Active image

- **How an image becomes active:** a double-click or double-tap (§8), being newly imported, or Select-tool editing.
- **Deactivating:** a press anywhere on the board deactivates it (§4.1).
- **Look:**
  - 1.5 px solid #4a63d6 outline, 2 px outside the image.
  - Move grip: a pill 36 × 22 px, 28 px above the top-left corner.
    - #2b44b7 with a #4a63d6 border; hover or press #3a55d0 with a #7f92e8 border.
    - Shadow: 0, 4 px, 12 px blur, black at 50%.
    - GripHorizontal icon at 70% of the grip size.
    - Moves 4 px inside the image near the top of the view, like the text grip.
  - Resize handle: an 18 px square at the bottom-right corner.
- **Move:** by the pointer movement ÷ zoom.
- **Resize:** follows the horizontal drag only, keeps the aspect ratio, and keeps the top-left fixed. Minimum width 36 screen px.
- **Undo:** move and resize are one step on release, only if something changed. A cancel reverts.
- **Delete:** Backspace/Delete or the toolbar Delete button.
- **An active behind-ink image** shows only its outline and handles above the ink; the picture stays underneath.

### 10.6 Rendering

- Behind-ink and in-front images look the same: square corners, filling their box exactly.
- An image draws once its file has loaded. Loaded images are cached by file hash, and the board redraws when one finishes loading.
- A file the device does not have yet is downloaded from the account once and then kept on the device; until it arrives the image is skipped, and a file that could not be fetched is tried again after 5 s.

---

## 11. Stickers

- **Saving:**
  - From the selection's "Save as sticker" pill, or from the drawer's "Save selection as sticker" button.
  - Content is stored normalised with its top-left at (0, 0), together with its width and height.
- **Storage:**
  - In the account, shared by all its boards and devices. The device keeps a copy, so stickers can be saved, placed and deleted offline; changes are sent like every other change (§17.4), and another device has them after its next check (§17.3).
  - A sticker's content is stored in the board format ([board-format.md](board-format.md) §8.2), and its pictures are files like a board's (§10.2).
  - Saves are processed one at a time, so two quick saves on one device never get the same number. Two devices that save while out of touch can end up with the same number; the older sticker comes first.
- **Numbering:** the lowest free positive whole number, reusing gaps. The list is kept in number order.
- **Placing:**
  - **From the drawer:** clicking a tile places the sticker centred in the view and closes the drawer.
  - **With number keys:**
    - Digits build up a number.
    - If the digits so far could still grow into a longer existing number, wait **600 ms** for the next digit; otherwise place immediately.
    - A digit that doesn't continue any existing number starts a new number on its own.
    - The sticker is centred on the last pointer position (or the view centre).
    - An unknown number does nothing.
    - Digits are always consumed outside text fields.
  - **After placing:** fresh ids, one undo step, and the tool switches to Select with the placed items selected.
- **Deleting:** the × on a tile deletes immediately, on every device of the account. Deleting cannot be undone.

---

## 12. Undo and redo

- **History model:** a linear list of board states.
  - The **opened board is step 0**, so the first change can be undone.
  - A new change drops any redo steps.
  - Keep at most **200** steps, dropping the oldest. Store states efficiently: unchanged items may be shared between steps.
- **Controls:**
  - the toolbar buttons, disabled when there is nothing to undo or redo
  - ⌘/Ctrl + Z for undo
  - ⌘/Ctrl + Shift + Z, or ⌘/Ctrl + Y, for redo
  - The shortcuts also work while a text box has focus, where they replace the textarea's own undo.
- **After undo or redo:** deactivate the active text box or image, clear the selection, and hand the new state to the store as an ordinary change (§17.4).
- **Each of these is one step:**
  - a stroke
  - an eraser sweep
  - a fill
  - creating a text box
  - an editing session in a text box
  - a text colour or size change
  - a move, resize or delete of a text box or image
  - a layer change
  - each imported file
  - a selection move, resize or delete
  - a cut
  - a paste
  - placing a sticker
  - clearing the board
- **No empty steps:** an action that changes nothing creates no step.
- **Changes from other devices** are applied to the live board **and to every step in history**, so undo and redo only walk back this device's own work and never remove another device's (§17.3).

---

## 13. Board rendering

- **Background:** #000000.
- **Grid:**
  - On by default; the Grid tile toggles it. The setting is not persisted.
  - The grid is fixed in board space, so it pans and zooms with the content.
  - **Minor lines** every 40 board units, white at 8%, 1 px.
  - **Major lines** every 200 board units, white at 16%, 1.25 px, drawn over the minor lines.
  - Lines are snapped to half pixels so they stay crisp.
  - A level is hidden when its on-screen spacing is under 8 px.
  - At most 900 lines are drawn per level.
- **Canvas layer order:** background, grid, behind-ink images (back first), fills (largest first), then ink in creation order.
- **Culling.** Skip strokes that are entirely off-screen. Shape bounds must cover the whole drawn shape, including a circle's far side.
- **High-DPI screens.** Every canvas is sized to CSS size × devicePixelRatio (rounded) and scaled to match.
- **Live overlays:**
  - This device's live stroke is redrawn on every move and cleared on lift.

---

## 14. Toolbar

### 14.1 Container

- **Position:**
  - Floats over the board, horizontally centred.
  - Top = max(12 px, the top safe-area inset).
  - Maximum width = viewport width − 24 px.
- **Layout:** a single row that never wraps. When the row is too wide it scrolls sideways, with the scrollbar hidden.
- **Menus** are portalled out of the toolbar, so the sideways scroll never clips them.
- **Look:**
  - background #0e1020
  - 1 px #2a2f45 border, 12 px radius
  - shadow 0, 12 px, 32 px blur, black at 60%
  - text and icons #c3c8da
  - padding 5 px, 2 px gap

### 14.2 Controls, left to right

All icons are lucide icons, 18 px with stroke width 2.6 unless noted.

1. **All boards.** A link with the LayoutGrid icon, back to the library folder the canvas is in. Tooltip and name: "All boards". It is followed by a **divider**.
2. **Undo.** Undo icon, tooltip "Undo".
3. **Redo.** Redo icon, tooltip "Redo".
4. **Divider.**
5. **Tools group.** Labelled "Tools", 14 px icons, exactly one highlighted.
   - **Select:** MousePointer2, key V. Tooltip "Select — drag an area, then move or resize it".
   - **Pen:** Pen, key P.
   - **Neon:** Lightbulb, key N.
   - **Stroke eraser:** Eraser, key X.
   - **Fill:** PaintBucket, key K. Tooltip "Fill — tap inside a closed shape to colour it in".
   - **Text:** Type, key T.
   - Pen, Neon and Stroke eraser are highlighted only when Draw is active and that brush is chosen.
   - Clicking a brush selects it and switches to Draw.
6. **Shape type dropdown.**
   - The trigger shows the current shape's icon and a ChevronDown (12 px, stroke 3).
   - The chevron rotates 180° when the menu is open, over 180 ms.
   - **Options:**
     - Freehand: Pencil icon, key F.
     - Line: Minus, key L.
     - Square: Square, key S.
     - Circle: Circle, key C.
     - Triangle: Triangle, key G.
     - Right Triangle: key R. Its icon is a custom 24-unit outline right triangle with the right angle at the bottom-left, drawn in the current colour, stroke 2.6, round joins.
7. **Quick colours.** A group labelled "Quick colours" with six swatches. Each is named "Use {hex}" and marked pressed when active.
8. **More colours.** Palette icon. Opens a popover with the 15-colour palette. Picking a colour does not close it.
9. **Delete.** Trash2 icon, tooltip "Delete (⌫)". Shown while a text box or image is active, or while there is a selection.
10. **Layer down and Layer up.** Text buttons, shown only while an image is active.
    - Tooltips: "Send back ([)" and "Bring forward (])".
    - Each is disabled when the image can't move further that way.
11. **Stickers.** Sticker icon. Opens the sticker drawer (§14.5).
12. **Account.** CircleUser icon with a status dot. Opens the account panel (§14.6).
13. **More tools (⋯).** Ellipsis icon. Opens the menu in §14.4.

### 14.3 Visual tokens

- **Icon button:**
  - 34 × 34 px, 8 px radius
  - transparent background, #c3c8da
  - disabled: 38% opacity and a not-allowed cursor
- **Tool button:**
  - minimum height 34 px, 11 px horizontal padding, 8 px radius
  - weight 600
  - 7 px gap to its key cap, 2 px between buttons
  - the group itself has no background
- **Active tool, open trigger or current option:** #2b44b7 background, white text.
- **Hover:** #1a1f3a background, #eceef7 text. On devices with hover and a fine pointer, buttons also lift 1 px.
- **Dropdown and popover triggers:** minimum height 34 px, 9 px padding, 8 px radius, 4 px gap, 0.82 rem, weight 600.
- **Text buttons:** minimum height 34 px, 13 px padding, 8 px radius, weight 600. Disabled: 42% opacity.
- **Divider:** 1 × 22 px, #2a2f45, 4 px side margin.
- **Keyboard focus ring:** 2 px solid #7f92e8 with a 1 px offset.
- **Quick swatch:**
  - 20 px circle with a 2 px #0e1020 border and a 1 px #2a2f45 outer ring, spaced 4 px apart
  - active: a 2 px #2b44b7 ring plus a 4 px rgba(43,68,183,0.35) halo
- **Palette swatch:**
  - 24 px with a 3 px border, 5 px gap, wrapping within 244 px
  - the panel has 12 px padding
- **Transitions:** 180 ms ease on background, colour, transform and shadow. None with reduced motion.

### 14.4 More tools menu (⋯)

- **Panel:** 300 px wide (never wider than min(460 px, viewport − 96 px)), 8 px padding, 4 px gap.
- **Sliders** (rows):
  - **Row look:**
    - 1 px #2a2f45 border, 8 px radius, minimum height 32 px
    - 2 × 10 px padding, 0.74 rem, weight 600, #eceef7
    - a label 4.4 em wide at 70% opacity
    - a 44 px value column, centred, with tabular figures
    - the range input fills the rest; accent colour #2b44b7
  1. **Size:** "Size", value shown as "{n}". Name "Brush size". Hint "⌥ scroll" when shortcut hints are on.
  2. **Opacity:** "Opacity", value "{n}%". Name "Brush opacity".
  3. **Zoom:** "Zoom", value as in §2.5. Name "Board zoom".
- **Tiles:**
  - **Layout:** a 3-column grid with 4 px gaps. Each tile has an 18 px icon above a caption.
  - **Look:** minimum height 60 px, 8 × 4 px padding, 8 px radius, #151a30, 0.72 rem, weight 600.
  - **Hover:** #1f2546 background, #eceef7 text. **Toggle on:** #2b44b7, white.

  | Tile | Icon | Behaviour |
  |---|---|---|
  | **Back to start** | LocateFixed | Resets the camera. Hint "O". Menu stays open. |
  | **Grid** | Grid3x3 | Toggles the grid. |
  | **LaTeX** | Sigma | Toggles LaTeX. Tooltip "Show LaTeX as formulas". |
  | **Pencil only** | PencilLine | Toggles Pencil-only. Tooltip "Only an Apple Pencil draws — one finger pans the board, two fingers zoom". |
  | **Shortcuts** | Keyboard | Closes the menu and toggles shortcut hints. Hidden on coarse-pointer (touch) devices. |
  | **Clear board** | Trash2 | Danger tile; hover background rgba(224,82,82,0.16) with text #f3a6a6. Closes the menu and asks inline "Clear the whole board?" with **Clear** and **Cancel**. Clear removes all strokes, text and images as one undo step. |

### 14.5 Sticker drawer

The existing drawer markup may be reused; the look is described here.
- **Panel:** 300 px wide, 8 px padding, items stacked with 8 px gaps.
- **Save button:**
  - Full width, with a Plus icon (14 px): "Save selection as sticker".
  - 34 px tall, 8 px radius, #2b44b7 (hover #3551d0), white, 0.78 rem, weight 600.
  - Disabled without a selection: #151a30 background, #6b7190 text.
  - Tooltip "Save the selection as a sticker", or "Select part of the board first (V)" when disabled.
- **Empty state:** "No stickers yet. Select part of the board with the Select tool and save it here." in #8a90a8 at 0.74 rem.
- **With stickers:**
  - A hint, "Press a sticker's number on the board to place it at the pointer." (0.7 rem).
  - A 3-column grid with 6 px gaps, at most 320 px tall, scrolling vertically.
- **Tile:**
  - Square, black, with a 1 px #2a2f45 border, 8 px radius and 4 px padding, showing a thumbnail.
  - Hover or focus border #7f92e8.
  - **Number badge** at the top-left, 4 px in: 18 px pill, #2b44b7, white, 0.68 rem, weight 700.
  - Name "Place sticker {n} on the board". Tooltip "Place on the board — or press {n}".
- **Delete button on a tile:**
  - A 20 px round × (12 px X icon), 5 px outside the tile's top-right corner.
  - #0e1020 with a 1 px #2a2f45 border; hover #e05252 with white.
  - Shown on hover or focus, and always on devices without hover. Name "Delete sticker".

### 14.6 Account button and panel

The same button sits in the library's header.

- **Status dot on the trigger:**
  - 7 px, 2 px above and 3 px to the right of the icon's top-right corner, with a 2 px #0e1020 ring.
  - Always shown. Colours: everything saved to the account #3ecf8e; changes waiting to be sent #ffde59; changes waiting because the server cannot be reached #e05252.
  - The trigger's name is "Account".
- **Panel:** items stacked with 10 px gaps, width min(300 px, viewport − 32 px), 14 px padding. From the top:
  - the heading "Signed in as" and the account's email (white, 0.95 rem, weight 700)
  - the **status line**, one of:
    - "All changes saved to your account." (#3ecf8e)
    - "Saving {n} change(s)…" (#ffde59)
    - "Offline. {n} change is / changes are kept on this device and sent when you reconnect." (#f3a6a6)
  - when the server has refused changes for good: "{n} change(s) could not be saved to your account." (#f3a6a6)
  - a hint: "Your boards are saved to your account and open on every device you sign in on. This device keeps a copy, so you can keep working offline."
  - **Source code:** a link that opens the source code of the running app in a new tab (AGPL-3.0 §13). Whoever hosts a changed copy points it at their own source (`NEXT_PUBLIC_SOURCE_URL`).
  - **Settings…** (secondary button): closes the panel and opens Settings (§17.8).
  - **Sign out…** (secondary button). It asks first: "Signing out removes this device's copy of your boards.", preceded by "{n} change(s) have not reached your account yet and will be lost." when there are any, with the buttons **Sign out** (primary) and **Cancel**. See §17.7.
- **Panel text styles:**
  - headings #eceef7, 0.85 rem, weight 700
  - hints #8a90a8, 0.78 rem, line height 1.4
  - status lines 0.78 rem, weight 600, line height 1.4
  - the link #c3c8da (hover white), 0.82 rem, weight 600, underlined
- **Buttons:**
  - 38 px tall, 14 px padding, 8 px radius, 0.85 rem, weight 700
  - primary #2b44b7 (hover #3553d6) with white text
  - secondary #151a30 with #c3c8da text; disabled 45%

### 14.7 Shortcut hints

- **Toggling:** off by default. The `?` key or the Shortcuts tile toggles them. Not persisted.
- **Where hints appear when on:**
  - a key cap after each tool icon
  - the shape trigger shows the current shape's key in place of its chevron
  - shape options show their key, right-aligned
  - the layer buttons show `[` and `]`
  - "Back to start" shows O
  - the Size slider shows "⌥ scroll"
- **Key cap look:**
  - minimum width 20 px, 2 × 5 px padding
  - 1 px #2a2f45 border, 4 px radius, #1a1f3a, #c3c8da
  - weight 800, 0.68 rem, upper case
  - on an active blue tool: a white border at 26% and a white background at 16%

### 14.8 Dropdowns and popovers

**Both kinds**
- **Rendered** into `document.body` with fixed position, above everything.
- **Opening and closing:**
  - the trigger toggles them and is marked expanded while open
  - they close on an outside **pointerdown** (not mousedown: iOS skips mousedown when the canvas handles a touch)
  - Escape closes them and returns focus to the trigger; while a menu is open, Escape does nothing else
- **Positioning:** they reposition on scroll (capture phase, including the toolbar's sideways scroll) and on resize.
- **Look:**
  - #0e1020, 1 px #2a2f45 border, 12 px radius
  - shadow 0, 12 px, 32 px blur, black at 60%
  - 6 px padding, minimum width 160 px, items stacked with 2 px gaps

**Placement below a trigger**
- The top edge sits 6 px below the trigger.
- Alignment:
  - trigger centre in the right half of the window: the right edges line up
  - otherwise: the left edges line up
- The aligned edge is clamped to at least 8 px inside the window plus the safe-area inset.
- Maximum height is the viewport − 16 px − the top and bottom insets, and the content scrolls beyond that.

**Dropdown (shape picker)**
- Behaves as a listbox: the options are labelled by the trigger and the current option is marked selected.
- Choosing an option closes it and returns focus to the trigger.
- **Option rows:**
  - 8 × 12 px padding, 6 px radius, 0.82 rem, weight 500, #c3c8da, 8 px gap
  - hover #1a1f3a with #eceef7
  - current option #2b44b7 with white, weight 600
  - 120 ms transitions

**Popover (panels)**
- Announced as a dialog named after the trigger.

---

## 15. Keyboard

The board listens on the window. Checks run in this order:

1. **Escape:**
   - if a menu is open, it only closes the menu (§14.8)
   - otherwise it deactivates the active text box or image (even while typing in the box)
   - otherwise it clears the selection
2. **Typing guard.** Inside an input, textarea or editable element, stop here, except for undo and redo.
3. **Backspace/Delete:**
   - with a selection and the Select tool: delete the selection
   - otherwise, with an active image: delete it
4. **`[` and `]`** with an active image: move it one layer down or up.
5. **Redo:** ⌘/Ctrl + Y, or ⌘/Ctrl + Shift + Z.
6. **Undo:** ⌘/Ctrl + Z.
7. **`?`:** toggle shortcut hints.
8. **Modifiers.** Any other key with ⌘, Ctrl or Alt held is ignored.
9. **Digits 0–9:** stickers (§11).
10. **Letters** (case-insensitive):
    - D: Draw
    - V: Select
    - K: Fill
    - T: new text box (§9.6)
    - O: back to start
    - P: Pen
    - N: Neon
    - X: stroke eraser
    - F, L, S, C, G, R: the shapes in §9.2
    - Picking a brush or shape also switches to Draw.

The last pointer position over the board, in board units, is always tracked, including hover and fingers. It is used by T, paste and sticker numbers; without it, those use the view centre.

---

## 16. Data model (new)

Design a fresh board format that meets these requirements.

**Board contents**
- **Strokes**, in creation order, each with:
  - a unique id
  - a kind: freehand points, line, square, circle, triangle, right triangle, or snapped polygon
  - geometry suited to the kind:
    - freehand: ordered points in board units
    - shapes: geometry that can be hit-tested and given bounds exactly; for example, a circle as centre and radius, not a centre plus a point on the rim
  - colour
  - brush (pen or neon)
  - width in board units
  - opacity
  - an optional fill colour
- **Text boxes:** id, position, width and height (board units), text, colour, font size (board units).
- **Images:** id, position, width, height, the image source, and an explicit stacking position: behind or in front of the ink, plus an order within the group that stays stable as images are moved.

**Format rules**
- **No legacy fields:** no template/locked flag, no separate fill-region list, no special placeholder text.
- **A version field,** so the format can evolve.
- **Ids:** an item's id is 8 random bytes, written as 16 lower-case hex characters ([board-format.md](board-format.md) §3).
- **Stroke precision:** a stroke carries the grid it is stored on, chosen from the zoom it was drawn at; it stays with the stroke when it is moved, copied or placed from a sticker, and rises when the stroke is scaled down (board-format §4.2). A stroke without one (from before the format) gets one when it is written (§4.4).
- **Merging:** each item is merged on its own by id, last writer wins; a deleted item leaves a tombstone that holds only its id and the stamp of the deletion (board-format §1.2, §9).
- **Images** name their file by hash (§10.2); the bytes are not in the board.
- **Unknown data is kept:** an item of a kind this version does not know, and bytes a newer version appended to an item, are stored and written back untouched (board-format §12).

The stored and transmitted form is the binary board format, [board-format.md](board-format.md).

**Stickers and clipboard copies** use the same item formats, normalised so the content box starts at (0, 0).

---

## 17. Accounts, saving and how the canvas fits into the app

Everything is saved to an **account** on the server (docs/PLAN.md §5; the tables and functions are in `supabase/README.md`). The device keeps a full copy, so the app opens and works without a network. There is no device-to-device sync and no live view of another device's stroke in progress: one person, several devices, each catching up with the others through the server.

### 17.1 Signing in

- **The app needs an account.** Signed out, every page — the library and any canvas link — shows the sign-in page instead: the app name in the navy header, and a white card on the light page.
- **Step 1, "Sign in":** an email field and the button "Email me a code". Below: "Altu Draw is open source." with the **Source code** link (§14.6).
- **Step 2, "Enter the code":** "We sent a 6-digit code to {email}. It works for 15 minutes.", a field for the six digits (numeric keyboard, one-time-code autofill, letter spacing 0.3 em), the button "Sign in" (enabled with six digits) and "Use another email". The email contains the code and no link. The same two steps create the account the first time.
- **Errors** show in the card: a wrong or expired code, too many attempts, no connection.
- **Staying signed in:** the session survives reloads and restarts. A signed-in device opens the app from its own copy even with no network at all; the session is renewed when the network is back.
- **A session the server ended** (expired or revoked) shows the sign-in page with "You were signed out. Sign in again to carry on — what you drew on this device is still here." The device's copy and unsent changes are kept and sent after signing in again.

### 17.2 The library

- Folders and canvases are rows in the account, created with ids made on the device, so a canvas can be created and drawn on offline.
- **Catching up:** the whole library is reloaded when the app starts, when it comes back to the front or goes online, and every 30 s while the library is on screen. This device's unsent changes stay on top of what the server answers.
- **Conflicts:** rename, move and delete are separate changes; for the same field the last one to reach the server wins.
- **Delete** moves a canvas — or a folder with everything in it — to the **trash**: it disappears from every device, and its board, pictures and rows stay on the server. After **30 days** in the trash it is purged for good, together with the pictures no other canvas or sticker uses. The purge is done by the server once a day (so it also happens for an account nobody opens again), and by any signed-in device as a fallback. The server sets the time of deletion (`deleted_at`) itself.
- **Recently deleted** (the Trash): a link in the library header opens the list of what was deleted — a deleted folder is one entry, with the number of canvases in it — newest first, each with "Deleted for good in {n} days", **Restore** and **Delete now**, and **Empty Trash** above the list. The intro reads "Deleted boards and folders stay here for 30 days and are then deleted for good."; empty: "Nothing here. Deleted boards and folders stay for 30 days."
  - The delete dialog says where things go: "The board moves to Recently deleted on all your devices and is deleted for good after 30 days." (for a folder: the folder and everything in it).
  - **Restore** puts the item back, with everything deleted inside it; if its folder is gone it comes back at the top level. On the free plan a restore that would pass the canvas limit is refused and the paywall opens (§17.8); this holds for every account at or over the limit, so an account with read-only canvases restores nothing until it is within the limit or subscribes. In Swedish the Trash is called "Nyligen raderade" everywhere.
  - **Delete now** and **Empty Trash** ask first ("… deleted for good, on all your devices. This can't be undone."), then remove the canvases' unshared pictures, the canvases, and then the folders.
- **Thumbnails** are drawn from the device's copy of each board; canvases on screen that this device has not looked at lately are caught up in the background, one at a time.

### 17.3 Opening a canvas and catching up

- **Before it is ready:** the page shows nothing until the app is running and the account's copy on the device has been read.
- **Open:** the device's copy is shown at once and becomes history step 0. Then the server is asked for everything saved after what the device has seen, in one request, and it is merged in.
- **A canvas this device has never held** is fetched first. Without a network that fails with the notice "This board can't be opened right now — This board has not been opened on this device yet. Connect to the internet to open it."
- **Unknown id:** "Board not found — It is not in your account. It may belong to another account." A canvas deleted here or on another device: "This board was deleted". Both link back to "All boards".
- **A canvas saved by a newer version of the format** is not opened: "This board was saved by a newer version of Altu Draw. Update to open it." Nothing is written over it.
- **Change checks:** on open, when the app comes back to the front or goes online, and every **30 s** while the canvas is open and visible.
- **Merging a change from another device** (board-format §9): per item, the later write wins, and a delete is a write like any other. On the open board:
  - only the items that actually changed are touched — a stroke in progress, the selection, an open text box and the camera stay as they are; this device's own saves coming back change nothing;
  - an item another device removed is deactivated first if it was active or selected;
  - a new item goes into the paint order by when it was created, not when it arrived;
  - the change is folded into every undo step, so undo never takes away another device's work and never brings back what another device deleted.
- **A canvas deleted on another device while it is open here** closes with the "deleted" notice; nothing more is saved to it.

### 17.4 Saving

**The board component receives** the canvas id, the loaded board and the "All boards" link to the canvas's folder. It is fully re-created when the id changes. It gives the store a way to read the current board and a way to apply a change from another device, and tells it:

- **Commit** after every history step, including undo and redo, with the new board state.
- **Save soon** after any content change.

What the store does with it:

- **On the device** after **400 ms** of quiet.
- **To the account** as **one patch** — every item changed or deleted since the last save — **1.5 s** after the last change.
- **At once** when the page is hidden, closed or left, and when the canvas is closed: the patch is handed to the browser in a request that outlives the page (a request of at most 60,000 bytes, under the browsers' 64 KiB limit for such requests; a larger one waits in the outbox).
- **Every save has an id**, and the server stores a patch once however often it is sent.
- **The outbox:** every change — library, board patch, picture, sticker — is written to the device in the same step as the change itself and sent in the order made. While the server cannot be reached the changes wait (§14.6 shows how many) and are retried after 2, 5, 15 and then every 30 s, and whenever the app comes to the front or goes online. Saves of one board that have not been tried yet are folded into one. A change the server refuses for good is set aside and reported; the queue moves on. A save refused because the canvas is read-only (§17.8) is set aside too, but nothing of it is thrown away: the device's copy keeps the edit, and it is sent when the canvas can be edited again.
- **Compaction:** once a board has **100** patches, or **64 KiB** of them, since its last snapshot, the device reads the whole board from the server, merges it and writes it back as one snapshot. If another device got there first, nothing is lost: both end with the same board.

### 17.5 Pictures

- A picture's file (§10.2) is kept on the device when it is imported and uploaded, once, before the patch that shows it. A file that is already in the account is not sent again.
- Another device downloads a file the first time it needs it and keeps it for good; files never change.
- **Clean-up:** after a compaction, and when a canvas is purged from the trash, files that no canvas — including those in the trash — and no sticker uses any more are deleted from the account. A file is never deleted in its first hour.
- **Undo after clean-up:** bringing back an image whose file has been deleted from the account uploads it again from the device's copy.

### 17.6 Data from before accounts

The first account to sign in on a device that still holds the old local data (the canvases, folders and stickers the web app kept before accounts) gets it imported, once: every canvas with its strokes, text and pictures, every folder, every sticker. Ids are derived from the old ones, so a second device holding the same old data adds nothing twice. The old data is left on the device untouched and marked as imported. The import is never stopped half-way by the free plan: it tells the server when it starts and when it has finished (`legacy_import_begin` / `legacy_import_end`, one window per account, at most 24 hours), canvases are sent oldest first, and until it has finished the canvas limit is not applied to it and nothing becomes read-only. Then the rules of §17.8 apply to the account as it stands. Where the server still refuses old canvases at the limit (the account has had its import window: another browser used it), nothing is lost either: the refused canvases stay in this browser, the library says "2 boards weren't imported because the free plan allows 3. They are still in this browser; subscribe to Plus to import them." with a **Subscribe** button, and they are sent once the account subscribes. If the user signs out while canvases are held back, the old data is kept and the import is not marked as done, so the next sign-in in this browser imports again (nothing is doubled).

### 17.7 Signing out

Sign out (§14.6) first sends what is waiting. If the device then still holds changes the account does not have — waiting to be sent, or refused and set aside (§17.8) — it asks first: "You have changes on this device that haven't been saved to your account. If you sign out, they're lost. Export first?" with **Export** (opens Settings → Export; nobody is signed out) and **Sign out anyway**. Otherwise it asks plainly ("Signing out removes this device's copy of your boards."). It then removes the session and the account's whole copy from the device: library, boards, stickers, cached pictures, unsent changes and the board clipboard. The device ids the account stamped its changes with go too (they live in the account's copy; the next sign-in makes new ones), and so do the old pre-account data once it has been imported, every other local database, cache and stored key. What stays says nothing about the account or the device: the Pencil-only setting (§5.4), the chosen language, and the note that old local data was imported. The app then starts afresh, so nothing is left in memory. Deleting the account (§17.8) ends the same way. Other devices stay signed in.

### 17.8 Settings, plans, export and deleting the account

The database side and the server routes are specified in `docs/billing-contract.md` and `docs/BILLING.md`. Every text below exists in English and Swedish in `web/src/app/_lib/i18n.ts`, which is the reference for exact wording; the iPad app uses the same texts.

- **Settings** is a dialog opened from the account panel, with the sections **Account**, **Export**, **Subscription** (only when the service has billing switched on) and **About** (source code, and on Altu's hosted service Terms, Privacy, Cookies and Support).
- **Account:** "Signed in as" and the address; **Change email** (enter the new address → a 6-digit code is sent to it → entering the code changes the address); **Delete account**.
- **Export** → **Export everything**: the app itself builds one zip of the whole account and saves it; nothing of it passes through the web server, and it works on every plan. Contents: `README.txt`; `library.json` (format `altu-draw-export`, version 1: every folder and canvas with id, name, parent, order, dates, and for a canvas the paths of its two files); `boards/<folder path>/<name>.acb` — the canvas as one uncompressed snapshot message of the board format — and `<name>.json` beside it (format `altu-draw-board`); `recently-deleted/` for canvases in the Trash; `stickers.json` and `stickers/sticker-<n>-<id>.acb` (content messages); `files/<sha256>.<jpg|png>` for every picture.
- **Plans.** With billing off (every self-hosted copy) nothing is limited, nothing is read-only and nothing about buying is shown. With billing on, an account without a subscription is on the free plan: **3 boards** (the server's `free_max_canvases`; every text takes the number from the server) and no limit on pictures (the server's `free_max_bytes` is unset; no text speaks of a picture limit unless the server reports one). A free account keeps opening, exporting and deleting everything it has. Making (or restoring) a canvas at the limit is refused — in the app before anything is made, and by the server (HTTP 402, code `PT402`, message `plan_limit_canvases`) for a change made offline, which is then kept on the device and sent once the account has room or a subscription.
- **Read-only boards.** When Plus ends (a subscription or trial lapses, a granted plan ends, or billing is switched on) and the account has **more** canvases than the limit, the 3 canvases edited most recently at that moment stay editable and every other canvas becomes **read-only**. An account within the limit keeps editing everything.
  - **Which three:** by the time of the last change to the content (drawing, text, pictures — not renaming, moving or opening); a canvas never drawn on counts by when it was made; ties go to the canvas made later. Canvases in the Trash are not candidates.
  - **Frozen:** the set is chosen once, by the server, and does not change while the account stays over the limit: it is not the latest three, and it cannot be chosen. Deleting an editable canvas does not make a read-only one editable. Making, restoring and importing canvases stays refused while the account has 3 or more.
  - **Ends** when the account is down to 3 canvases or fewer outside the Trash (then all are editable again), or subscribes (all editable at once; if that plan ends later, the three are chosen afresh).
  - **A read-only canvas** opens, pans, zooms, is exported, moved between folders and deleted as usual. Its content and its name cannot be changed: the server refuses it (HTTP 403, code `PT403`, message `board_read_only`) whatever the app does.
  - **On the board:** the tool buttons are replaced by a "Read-only" chip; every tool, gesture, keyboard shortcut (undo and redo too), paste, cut and drop is off — a drag pans; "Clear board", size and opacity are gone from the menu. A notice stays on the board: "This board is read-only on the free plan. Subscribe to Plus to edit it again, or delete boards to get within the free limit." with **Subscribe** (opens the paywall) and **Export** (opens Settings → Export).
  - **In the library** a read-only canvas carries a "Read-only" badge, and **Rename** is disabled ("A read-only board can't be renamed."). Move and Delete work.
  - **Edits made offline, or just before the plan ended,** that the server then refuses are kept: they stay in the device's copy of the board (and so in an export made on that device), the notice adds "This board is read-only on the free plan, so changes you make here are saved on this device only. Export the board to keep them, or subscribe to Plus to sync them. They are lost if you sign out.", and they are sent when the canvas is editable again. Other saves are not held up. A refused rename is taken back.
  - The app learns which canvases are read-only from `get_billing_state` (`read_only_canvases`), read whenever the plan is read and after any refusal, and remembers it offline.
- **Paywall:** a dialog titled "Altu Draw Plus", opened at the limit and from Settings → Subscription ("See Altu Draw Plus"), always dismissible with "Not now". Yearly is preselected. It shows, with the price as its largest text: "Yearly — 349 kr per year (about 29 kr/month)" with "7 days free, then 349 kr per year." when the account may have the trial, and "Monthly — 49 kr per month". The order button reads "Start 7-day free trial – then 349 kr/year", "Subscribe – 349 kr/year" or "Subscribe – 49 kr/month". Under it: "Renews automatically until you cancel. Cancel anytime in Settings → Subscription. Price incl. VAT.", then "If you cancel, nothing is deleted. You keep editing your 3 most recently edited boards; the rest become read-only (you can still open, export and delete them). While you have more than 3 boards, you can't add new ones.", and links to the Terms of Service and the Privacy Policy. Opened at the limit, the dialog starts with "On the free plan you can edit up to 3 boards. You can always open, export and delete all your boards. With Plus you can make as many boards as you like and edit all of them." When the operator itself is the seller on the web (not Apple, not a merchant of record), an unticked box "I want my subscription to start right away. If I withdraw within 14 days, I pay for the days I've used." must be ticked before the order button works.
- **Subscription** shows Plan ("Free", "Altu Draw Plus, monthly", "Altu Draw Plus, yearly"), Seller ("Apple", "Link (Stripe)" or the operator) and "Renews"/"Ends" with the date, then by seller:
  - Apple: "You bought this through Apple. Apple handles cancellations and refunds.", **Manage subscription** (Apple's subscriptions page) and **Withdraw from contract** (Apple's report-a-problem page).
  - a merchant of record on the web: "You bought this through Link (Stripe). Link handles cancellations and refunds.", **Manage subscription** (the customer portal) and **Withdraw from contract** (the same portal).
  - the operator on the web: **Manage subscription** (the portal) and **Withdraw from contract here**, which states the account, the plan and the last day (the 14th day after the contract was made, moved to the next working day when it falls on a Saturday, Sunday or Swedish public holiday), and withdraws on **Confirm withdrawal**; a receipt is emailed.
  - a lapsed subscription: "Your subscription has ended. All your boards are still here to open, export and delete. You can keep editing the 3 you edited most recently."
- **Delete account:** a dialog titled "Delete your account?" with "This erases your account and all your notes, images and stickers from our server. It can't be undone. Export first if you want to keep anything.", an **Export first** button, and — when the account has an App Store subscription — "You have an App Store subscription: deleting your account does not stop Apple's billing — cancel it in your Apple subscriptions first." Deleting asks for a fresh 6-digit code sent to the account's address; then the server removes the payment customer, every file, every row and the account, and keeps only the account id and the time for 35 days (so a restored backup can be cleaned again). The device is wiped as at sign-out.
- **Sign-in page** (when the service has terms to link): "By continuing you accept the Terms of Service and confirm you have read the Privacy Policy. You must be 13 or older, or have a parent's or guardian's permission." with the two links.

---

## 18. Changes from the current canvas (please review)

Each item fixes a bug or gap in the current canvas.

1. **Loading a board.** The loaded board is shown on open and is undo step 0. Currently the first change can't be undone, and a refactor briefly broke loading altogether.
2. **Wheel listener.** It is native and non-passive, so ⌘/Ctrl + wheel and trackpad pinch no longer zoom the browser page as well.
3. **Fingers in Select and Fill.** A finger no longer selects or fills *and* pans at the same time.
4. **Pencil-only is complete.** Finger double-taps don't open text boxes or select images, and finger taps don't create text boxes.
5. **Three-finger pinch.** Lifting one finger of three re-bases the pinch instead of jumping.
6. **Handle drags.** They handle `pointercancel`, which reverts the drag, and record no empty undo steps.
7. **Click-speck cleanup** is saved as part of the action.
8. **After a double-tap activates an image,** one press deactivates it. Currently it takes two.
9. **Palm guard** also blocks sliders and other inputs, not just clicks.
10. **Shape dropdown** closes on pointerdown (it stays open on iPad today) and is clamped to the viewport.
11. **Escape with a menu open** only closes the menu.
12. **Delete button** also shows for a Select-tool selection; touch users had no way to delete one.
13. **Clear board** asks for confirmation inline.
14. **Text undo** is one step per editing session, not one per keystroke. History is capped at 200 steps.
15. **Marquee** selects shapes by their drawn geometry; currently a circle can be missed.
16. **Select hit-testing** respects image layers.
17. **Image look.** Front and back images look the same (square corners, fill their box).
18. **Undo/redo** clears the selection, so no stale frame is left.
19. **Paste placement** leaves a gap below existing content and accounts for stroke width.
20. **Zero-size shapes.** A tap with a shape tool stores nothing.
21. **Stroke-eraser reach** uses board units like the brush.
22. **Pencil double-tap** no longer relies on the browser's click count; the two taps must also be close together.
23. **Notices** respect the safe areas.
24. **Layer buttons** have tooltips.
25. **Dropped features:**
    - Marker, highlighter, taper and the pixel eraser: rendered today but unreachable from the UI
    - the unused template/locked strokes
    - the legacy fill-region list
    - PowerPoint import
26. **Size label** shows a plain number instead of "px", since the value is in board units.

---

## 19. Notices and import feedback

**Card stack**
- Position: bottom-left, 14 px plus the safe-area insets from the bottom and left edges.
- Width: at most min(460 px, board width − 28 px).
- Cards are spaced 8 px apart. Only the cards take clicks.

**Card look**
- Row layout with a 10 px gap, padding 10 × 12 px, 12 px radius.
- White at 96%, 1 px rgba(51,59,97,0.14) border.
- Shadow: 0, 10 px, 24 px blur, rgba(51,59,97,0.16).
- Text #333b61, 12.5 px, line height 1.45.
- Dismiss: "×" at 15 px and 60% opacity (100% on hover), named "Dismiss".

**Cards, top to bottom**
1. **Board notice** (status). Dismissable, hides after 8 s. See §5.2.
2. **Import progress** (status). Not dismissable.
   - A 14 px spinner: 2 px rgba(51,59,97,0.2) track, #333b61 arc, one turn per 0.8 s (2.4 s with reduced motion).
   - Messages in order:
     - "Reading {name}…"
     - "Rendering pages {k}/{n}…"
     - "Adding page {i} of {n}…", or "Adding {name}…" for a single page
3. **Import error** (alert). Dismissable.
   - Border rgba(228,87,46,0.4), background rgba(255,246,243,0.98), text #a13418.
   - Only the latest error is shown. A new import clears errors and warnings.
4. **Import warnings** (status). Dismissable. The title "Added, with some parts missing" (weight 650), followed by a bulleted list. Warnings collect across all files in one import.

---

## 20. Settings summary

**Persisted per device**
- Pencil-only (§5.4)

**Kept in the account** (with a copy on each signed-in device, §17)
- the library, the canvases and their pictures
- stickers

**Reset each time a canvas opens**

| Setting | Default |
|---|---|
| Tool | Draw |
| Brush | Pen |
| Shape | Freehand |
| Size | 1.5 |
| Opacity | 100% |
| Colour | white |
| Grid | on |
| LaTeX | on |
| Shortcut hints | off |
| Camera | origin, 100% |

---

## 21. Acceptance checklist (iPad first)

**On an iPad with Apple Pencil (Safari):**
- Write fast handwriting with a palm resting on the glass. No dropped dashes, no strokes towards the palm, no letters cut short.
- A quick "=" or ":" stays as two marks.
- Two quick taps on a text box open it for editing.
- The first Pencil touch turns on Pencil only and shows the notice.
- One finger then pans and two fingers pinch, with no jump when a finger lifts.
- A palm on the toolbar while writing presses nothing.
- Hold a scribbled line, circle, triangle or rectangle for 0.5 s. It snaps, and a line or circle keeps following the pen.
- Nothing on the page becomes text-selected, and the Copy callout never appears.

**On an iPad without a Pencil:**
- A finger draws.
- A second finger turns the gesture into a pinch with no committed scribble.

**On a Mac:**
- Trackpad pinch and ⌘ + wheel zoom the board only.
- A plain scroll pans.
- ⌥ + scroll resizes the brush.

**Everywhere:**
- Every shortcut in §15 works.
- Copy and paste work between two boards.
- Stickers save, show their numbers, and place with number keys.
- PDF and image paste and drop work.
- Undo and redo walk back only this device's work while a second device edits.
- Reloading shows the saved board.
