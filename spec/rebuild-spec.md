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

- **Full-screen board.** The canvas page is a full-screen board in the board's background colour (#000000 by default, §13), with no page padding or frame. The page never scrolls or zooms as a page.
- **Viewport.** The viewport uses `viewport-fit=cover`.
  - The board runs under the safe areas.
  - The toolbar, menus and notices stay out of them.
  - The page always declares a light colour scheme, so native form controls stay light even in OS dark mode.
- **Fonts.** Hanken Grotesk is used for all UI and for text boxes, with system-ui then sans-serif as fallbacks, and antialiased.
- **Brand colours:**
  - ink navy #171c38 (raised #2a3160)
  - lime #c8f169, the signature colour (hover #b6e04f); always with navy text, never white
  - lavender #b9adff, the second accent
- **Board surface:**
  - Has no native touch gestures, text selection or iOS long-press callout.
  - Text boxes and inputs re-enable text selection.
- **Document title.**
  - Defaults to "Altu Draw", with the description "An infinite whiteboard." Search engines are told not to index or follow.
  - While a canvas is open, the title is "{canvas name} · Altu Draw".
- **Content layers on the board, from bottom to top:**
  1. Board canvas: background, grid, images behind the ink, and the committed ink (highlighter beneath pen, §13).
  2. This device's in-progress stroke, on its own overlay layer (a highlighter stroke too: it shows above the ink while drawn, §13).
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
- It is absolute: offset = offset at start + total pointer movement since start. The board follows the pointer one-to-one (a finger's pan after its first 10 px; see the soft start in §2.2.1).
- Only the pointer that started the pan moves the camera.
- The pan ends when that pointer lifts or is cancelled, or when a mouse leaves the board.

#### 2.2.1 Finger pan: soft start and momentum

Only **finger** pans have these; a mouse or pen pan (with a modifier) follows one-to-one and stops dead, as in desktop drawing apps. A trackpad already glides through the system's own scroll inertia (the wheel, §2.4), so the board adds none. The constants are `MOMENTUM` in `board/input/momentum.ts` (the iPad's `Momentum.swift`); the logic vectors `momentum.*` pin them on both platforms.

- **Soft start.** Instead of the raw movement d since the pan began, the camera moves by d scaled to the eased length g(s), s = |d|, R = 10 px, k = 0.5, u = s / R:
  - g(s) = R × ((k − 1) u³ + 2(1 − k) u² + k u) for s < R, and g(s) = s from R on.
  - So g(0) = 0, it starts at half speed, rises all the way, and joins one-to-one at R with no kink. The board trails the finger by at most 0.74 px (at s = R/3), which takes the edge off a finger's first jitter without a felt lag.
  - It applies to every finger pan, including the pan that continues when a pinch drops to one finger (§2.3).
- **Velocity at release.** While a finger pans, keep its samples (time, position). When it lifts:
  - Velocity = the movement between the oldest and the newest sample of the last **80 ms** before the lift, over the time between them.
  - Zero when the newest sample is more than **40 ms** older than the lift (the finger was held still), or when fewer than two samples at different times are in the window.
  - Times are the events' own timestamps (the DOM `timeStamp`; the iPad touch's `timestamp`).
- **When it glides.** Only when the lifting finger was panning, it is a real lift (not a cancel), it was the last finger on the board (a pinch that ends glides on nothing), and the system's Reduce Motion setting is off (`prefers-reduced-motion: reduce` on the web, `UIAccessibility.isReduceMotionEnabled` on the iPad).
  - Below **0.25 px/ms** (250 px/s) the board stays where it was left, so slow, precise pans stop exactly.
  - Above **8 px/ms** the speed is clamped, keeping the direction.
- **The glide.** Exponential decay, the curve of `UIScrollView.DecelerationRate.normal`: v(t) = v₀ × r^t with **r = 0.998 per ms**.
  - Each display frame moves the camera by the exact distance covered since the last frame, v × (r^Δt − 1) / ln r, and sets v ← v × r^Δt, so the path does not depend on the frame rate.
  - A glide from v₀ covers |v₀| / −ln r ≈ 500 ms × |v₀| in all (1000 px/s → about 500 px). It ends once slower than **0.02 px/ms** (20 px/s).
  - The board is unbounded (§2.1), so there are no edges and no rubber-banding.
- **Stopping.** A glide stops at once, keeping the camera where it is, when:
  - any pointer goes down on the board (a finger, the Pencil, a mouse), so the next touch or stroke starts on a still board;
  - a wheel or trackpad scroll arrives, or the window loses focus;
  - anything else moves the camera (a key, the zoom slider, back to start, a resize): the glide notices the camera is not the one it set and ends.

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
6. **An image is active.** If an image is active, this press only deactivates it. It draws nothing. See §18 for the double-click case.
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
  - With the Highlighter these are the highlighter slot's colour, size and opacity (§9.4).
- **Draw immediately** on the live overlay. A highlighter stroke is drawn on the overlay too, above all ink, while it is open; once committed it is painted beneath the pen ink (§13).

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
- **Last point.** On a real `pointerup` only, add the up position to a freehand stroke, using the same spacing rule, unless the stroke has been frozen by a polygon snap. A snapped line or circle (and a start-hold line, §7) takes the up position as its end or rim point.
- **A start-hold line that stayed short** (§7): if it is shorter than 6 screen px at the current zoom when the stroke ends (on `pointerup` with the up position, on `pointercancel` with the last known position), the stroke is stored as the freehand points it had when the hold fired — a slow dot stays a dot.
  - A quick dash often lifts before the last move event reaches the page.
  - A cancel's position is unreliable, so it is not used.
- **Cancel** any pending snap timer.
- **Commit** the stroke as one undo step and hand it to the store (§17.4). A cancelled stroke is kept as far as it got.
- **Remember** the stroke as recently completed with a timestamp. Keep the last 4.
- **Clear** the overlay and ownership.
- Nothing else: two quick taps of the Pencil tip are never a double-tap (§8.2).

### 6.5 Taps and tiny strokes

- **A tap with no movement** commits a one-point freehand stroke, drawn as a filled dot with the stroke width as its diameter.
- **A tap with a two-point shape tool** stores nothing.
- **A click artifact** is a stroke whose points span **at most 8 × 8 screen px** at the zoom it was drawn at.

### 6.6 Brush hover preview

- **When it shows.** In the Draw tool, with no stroke open, a hovering mouse or Pencil shows a circle at the pointer.
- **Pen and Highlighter:**
  - Filled with the active colour at the stroke opacity (the Highlighter's own colour, size and opacity, §9.4).
  - Diameter is width × zoom.
  - 1 px outline in rgba(23,32,38,0.16).
- **Stroke eraser:**
  - Circle of the eraser's reach (§6.7).
  - Fill rgba(228,87,46,0.12), outline rgba(228,87,46,0.7).
- **Hiding.** The preview hides while drawing and when the pointer leaves the canvas, unless a size or opacity slider is being dragged or Alt + wheel sizing is in progress.
- **Centred preview.** Dragging the Size or Opacity slider shows the preview at the centre of the view until release.

### 6.7 Stroke eraser

The stroke eraser deletes whole strokes and whole text boxes.
- **Press.** Capture the pointer, mark a sweep as open with this pointer as owner, and remove every stroke and text box touched at the press point. Palm rejection and pinch-abort rules apply as for a stroke.
- **Each move** removes every stroke and text box that touches the **segment** from the previous position to the current one. A fast flick across a thin line still catches it.
- **Reach.**
  - Radius on screen = max(size × zoom ÷ 2, 6) screen px.
  - A stroke is touched when the segment comes within radius + half that stroke's width of the stroke's outline.
  - Outlines by stroke type:
    - freehand: the polyline
    - line: a segment
    - square, triangle and right triangle: the closed outline
    - circle: the ring only; the inside of a circle is not part of it
  - A **text box** (LaTeX/maths boxes too) is touched when the segment comes within radius of its rectangle, the inside included. The rectangle is the box at the height it is shown (a rendered formula can be taller than the stored box, §9.6). The **whole box** is removed; its text is never split. Always on, no setting.
- **Cannot erase:** images, including sticker pictures. They stay protected so erasing notes on a PDF page cannot remove the page.
- **A box being edited.** If a removed text box is being edited, editing ends at once (no caret, no keyboard); the box is not kept as an empty box. A typing session still open when the sweep starts is recorded first as its own undo step.
- **Undo.** Strokes and text boxes vanish as they are touched. The whole sweep — strokes and text boxes together — is **one** undo step, committed on lift and only if something was removed. A palm's sweep (§4.1) puts back everything it removed; a sweep interrupted by a second finger (§4.4) keeps it.

---

## 7. Hold-to-snap

The existing shape-recognition code may be reused and adapted. This section is the required behaviour.

- **Freehand strokes only,** with the Pen or the Highlighter, from any pointer (Pencil or pen, finger, mouse).
- **Timer:**
  - Hold time is **500 ms**, with a jitter tolerance of **6 screen px**.
  - The timer starts at the press (the press position is the first anchor).
  - On each move, if there is no anchor or the pointer is more than 6 px from it, set the anchor to the current position and restart the 500 ms timer.
  - When the timer fires, test the stroke only if it is still open and still freehand: first the start hold, then, only if that fails, recognition.
- **Start hold → straight line** (`isStartHold(points, zoom)` in `holdToSnap`):
  - It applies when **every point of the stroke so far** is within **6 screen px** (≤ 6 ÷ zoom board units, at the current zoom) of the stroke's **first point**. A stroke that moved further away and came back is not a start hold.
  - The stroke becomes a **line** from the first point (the anchor) to the current pointer position, and from then on behaves exactly like a snapped line (below): the end point follows the pen until lift, and snap does not re-arm.
  - The freehand points it had when the timer fired are kept: if the line is **shorter than 6 screen px** when the stroke ends, the stroke is stored as those points instead (a press held still and lifted is a dot, not a line; §6.4).
  - No angle snapping: the line goes wherever the pen goes.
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
  - **Line or circle** (and a start-hold line): keeps following the pen until lift. The end point (line) or the rim point (circle) tracks the pen; a `pointercancel` keeps the last position. Snap does not re-arm.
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

### 8.2 Apple Pencil

- **The tip has no double-tap.** Two quick taps or short strokes of the Pencil tip, as in "=", ":", "i" or a decimal point, are ordinary writing wherever they land, also on a text box or picture: they stay on the board and activate nothing. Writing on an imported PDF page must never select the page. A Pencil user edits a text box with the Text tool (§9.3) and moves or resizes a picture with the Select tool (§10.5), as in other note apps.
- **The barrel double-tap and squeeze** (iPad only; the web cannot see them) do what the user chose in Settings › Apple Pencil — switch to the eraser and back, back to the last brush, show the palette or the ⋯ menu, or nothing — wherever the tip is hovering. They never activate a text box or picture.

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
- **Highlighter** (H): drawn exactly like the Pen — one pass along the geometry, round caps and joins, width = size, at the stroke opacity — in its own colour, size and opacity (§9.4; it starts at #f5c542, 16, 50%).
  - The only difference is **paint order**: on the board, every highlighter stroke is painted after the fills and **before every pen stroke**, whenever either was drawn, so handwriting and text stay crisp on top (§13). Highlighter strokes keep their creation order among themselves.
  - Highlighter shapes, dots and fills work as for the Pen; hold-to-snap and the start hold (§7) too.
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

- **Quick colours** (always on the toolbar): the account's own list, **1 to 8** colours. A new account, and "Reset colours to defaults", has six: #ffffff, #171C38, #e4572e, #2563eb, #2e7d32, #f5c542.
- **Full palette** (fifteen, in this order, in the "More colours" popover). Fixed: they cannot be removed or moved.
  - #ffffff, #171C38, #C8F169, #B9ADFF, #00a6a6
  - #66bfbf, #e4572e, #ff8a4c, #f5c542, #2e7d32
  - #7ac943, #7b2cbf, #d946ef, #2563eb, #64748b
- **My colours:** under the palette, up to **16** colours of the account's own, in the order they were added, then a "+". Free on every plan.
- **Changing them** (the rules are `quickColours.ts`, logic vectors `quickColours.*`). A colour is "#rrggbb"; colours are compared without regard to case, and no list holds a colour twice. Typed colours are stored in lower case.
  - **Dragging.** Any swatch of the palette, My colours or the quick colours can be dragged. A press becomes a drag exactly as a sticker leaves its drawer (§11, `StickerDrag`): a mouse drags once it moves 6 px; a finger or the Pencil first holds still for 300 ms (moving sooner scrolls the toolbar, or does nothing), then drags. While dragging, a preview — the swatch in the sticker preview's dashed box — follows the pointer. A tap still chooses the colour; a held press let go without moving does too (on a custom colour it opens the editor, below). Escape cancels. A resting hand drags nothing (§4.5). No Pencil gesture is added.
  - **Add to the toolbar:** drop a palette or custom colour on the quick-colour group (its box, 14 px around counting). While a colour is over the group, a gap — a swatch in a dashed ring — opens where it would land: before the first swatch whose centre is right of the pointer (the centres are measured when the drag starts). A colour already among the quick colours moves there instead of being added twice. With **8** quick colours, the swatch nearest the pointer is marked and the drop **replaces** it.
  - **Reorder:** drag a quick colour along the group; it moves to the gap.
  - **Remove:** while a quick colour is dragged, a round trash target (40 px) shows 12 px under the toolbar, centred under the group. Dropping the colour there, or on the open palette, removes it. The **last** quick colour cannot be removed (the trash is dimmed and the drop does nothing).
  - Dropping anywhere else changes nothing.
  - **Add a custom colour:** "+" opens the picker under My colours — a swatch, a hex field and Hue, Saturation and Lightness sliders (on the iPad, the system colour picker, which has an eyedropper and a hex field). "Add" puts the colour at the end of My colours and makes it the active colour. "+" is disabled at 16.
  - **Edit or delete one:** hold a custom colour (a right click with a mouse) to open the picker for it with "Save", "Delete" and "Cancel". Saving a colour My colours already has removes the edited one.
  - Pressing a quick colour does not close the palette (§14.8), so the palette and the toolbar can be used together.
  - None of this is an undo step (§12), and none of it changes the active colour except "Add".
- **Kept in the account** (`user_preferences`, supabase/README.md) and the same on every device. Offline first: a change shows at once, is kept on the device and sent when online (the whole row; the last row to reach the server wins). When a device catches up (§17.3) it takes the server's row unless a change of its own is still waiting to be sent. **Settings → Colours → "Reset colours to defaults"** gives back the six quick colours and empties My colours, on every device.
- On a narrow screen every quick colour stays on the toolbar; the toolbar scrolls sideways as a whole (§14.1).
- **What the active colour applies to:**
  - new strokes, fills and text boxes
  - if a text box is being edited, that box is recoloured too, as one undo step
- **Default colour:** white. The Highlighter keeps its own colour (§9.4).

### 9.4 Size and opacity

- **Size:** 1–600, step 0.5, default 1.5, in board units.
  - While a text box is being edited, changing the size sets that box's font size to max(18, 4 × size) ÷ zoom, as one undo step.
- **Opacity:** 5%–100%, step 5%, default 100%. The stroke eraser ignores it.
- **Two slots.** The toolbar's colour, size and opacity are kept in two slots:
  - the **highlighter slot**, active when the tool is Draw and the brush is the Highlighter;
  - the **default slot**, active for everything else: Pen, stroke eraser, Fill, Text, Select.
  - Whenever a tool or brush change switches the active slot, the current colour, size and opacity are saved into the slot being left and the other slot's values are loaded (`switchStyleSlot` in `uiState`). A change that stays in the same slot changes nothing. Picking a shape switches to Draw, so with the Highlighter chosen it loads the highlighter slot.
  - Starting values: the default slot has the defaults above (white, 1.5, 100%); the highlighter slot has **#f5c542** (a quick colour), size **16**, opacity **50%** (`ink.highlighter` in spec/tokens.json).
  - Changing the colour, size or opacity changes the active slot only. Recolouring and resizing the text box being edited (§9.3, above) work as before; the Text tool uses the default slot.
  - Both slots reset each time a canvas opens (§20).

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
  - **The top of the view** for a grip is the first line a press can reach: below the top safe-area inset (on iPad the status bar, where a drag opens the system's notifications), and below the toolbar's bottom edge when the grip's 36 px span overlaps the toolbar horizontally. A grip is never placed under the toolbar or the status bar.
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
- **"Convert to math" pill:**
  - Shown beside "Save as sticker" (the two pills sit side by side, 6 px apart, centred 8 px above the frame) when the selection is **only ink** (one or more strokes, no text boxes or images) and the board is editable. Same look as the sticker pill; Sigma icon 13 px; tooltip "Turn the selected handwriting into a LaTeX formula".
  - Nothing is converted automatically: only the selected ink is read, and only when the pill is pressed.
  - **Reading** happens on the device, with the same model (pix2text-mfr 1.5) and the same runtime (ONNX Runtime Web) on both apps. The web app serves the files itself and the browser caches them. The iPad runs the runtime it bundles in an offscreen web view (as for KaTeX); it downloads the model from the app's own web server (WEB_URL `/math/…`) the first time, checks each file's SHA-256 and keeps it in Application Support. No handwriting or picture leaves the device. While it runs, the pill is disabled and reads "Loading math model… {n}%" during the first download, then "Reading…".
  - **The picture read:** the strokes (shapes by their outlines) drawn black on white with the ink scaled to 96 px tall (never wider than 1536 px), a 12 px margin and a pen 2–6 px wide, then resampled to 384 × 384 without keeping the aspect ratio (`web/src/app/_lib/board/math/rasterize.ts`; the iPad's `Rasterize.swift` gives the same bytes, checked by `fixtures/math/raster.json`).
  - **Result:** the selected strokes are replaced, as **one undo step**, by a text box holding `$$…$$` with the LaTeX read. The box is centred on the ink's box, at least the size of the ink plus the text padding and never smaller than the minimum box size; its font size is 0.6 × the ink's height, between 14 and 160 screen px; its colour is the colour most of the strokes have. The new box is then selected. Undo brings the handwriting back.
  - **Nothing read:** the notice "No math found in the selection." and nothing changes. **Download or runtime failure:** "Couldn't load math recognition. Check your connection and try again." **Ink changed meanwhile** (any selected stroke deleted or edited before reading finished): "The handwriting changed while it was being read, so it was not converted." and nothing changes.
  - Free on every plan. Read-only boards do not show the pill.
- **"Autocomplete" pill** (web and iPad):
  - Shown beside "Save as sticker" (after "Convert to math" when both show; 6 px apart, centred 8 px above the frame) when the selection is **exactly one text box whose only content is one formula** (any LaTeX delimiters of §9.6, nothing else but whitespace) and the board is editable. Same look as the sticker pill; Equal icon 13 px; tooltip "Complete this formula: calculate, simplify or solve it". Read-only boards do not show it.
  - Nothing is completed automatically: the results are worked out only when the pill is pressed, and nothing is added until one is chosen. Only the answer is given, not the steps.
  - **Working out** happens on the device, with the Compute Engine (`web/src/app/_lib/board/math/cas.ts`; the iPad runs the same code in JavaScriptCore). The web app loads it the first time it is needed; nothing about the formula leaves the device. While it runs, the pill is disabled and reads "Calculating…". Each operation gets at most 3 s.
  - **What is offered**, in this order, each only when it gives something the formula does not already show and no earlier result gave the same line. A trailing `=`, or a leading `=` or `\approx` (a result completed again), is ignored.
    - An expression without variables: **Calculate** (exact: `=87`, `=\frac{1}{3}`), then **Decimal** (`\approx 0.3333333333`: at most 10 significant digits, `=` when nothing was rounded away, `m\times10^{e}` below 10⁻⁶ and from 10¹⁰).
    - An expression with variables: **Calculate** (derivatives, integrals, limits, sums), **Simplify**, **Expand**, **Factor**.
    - An equation with variables: **Solve for x** for each variable (x, y, z, t first, then the others; at most 3): `x=2,\quad x=3` with real roots from smallest to largest; at most 6 roots, and nothing when the equation is already solved for it.
    - Undefined results (division by zero, NaN) are not offered.
  - **The results** are listed in a popover centred 8 px under the frame (the look of §14.8 popovers; option rows 8 × 12 px padding, a label column 5.5 em wide at 70% opacity, then the result rendered with KaTeX). Choosing one closes it; so do the pill again, Escape, a press elsewhere and a change of selection.
  - **Result:** a new text box holding `$$…$$` with the result line, directly under the formula's box as shown (same left edge, width, font size and colour; height 2.5 × the font size + the vertical padding; it grows to fit), added as **one undo step** and then selected. The formula itself is not changed. If the formula changed after the results were worked out: the notice "The formula changed, so nothing was added." and nothing changes.
  - **Nothing to offer:** the notice "There's nothing to calculate in this formula." **Not readable as math:** "This formula couldn't be read as math." **The engine could not be loaded:** "Couldn't load the math engine. Check your connection and try again."
  - Free on every plan. There is no setting to turn it off (yet): the pill only appears when a formula is selected.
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
- **Page layout:** a file's pages are laid out by the person's chosen layout (stored per device, §20):
  - **Horizontal:** a grid up to 4 wide, left to right and then wrapping down.
  - **Vertical:** one column, top to bottom.
  - Either way the gap is 6% of the page width, and each row is as tall as its tallest page, with pages top-aligned.
  - **Choosing:** nothing is stored at first. The first import of a file with more than one page shows a notice card, "How should pages be laid out?", with **Horizontal** and **Vertical** (each with a small preview). The import waits for the answer, which is stored and used silently from then on. A file of one page never asks. Leaving the board while asked places that file horizontally and stores nothing.
  - **Settings:** "Page layout" (Horizontal / Vertical) changes the stored choice: Settings → Imports on the web, Settings → This iPad on the iPad.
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
  - Each file's pages follow the page layout from there (the file picker on the iPad places the same way as paste).
  - Each later file in the same paste goes 6% of its page width below the previous file.
  - Then the camera moves to the first new page, keeping the zoom: centred on it horizontally, and vertically too unless that would put the page's top edge less than **104 screen px** below the top of the view (the floating toolbar, then the move grip 28 px above the corner). Then the page's top edge goes exactly 104 px below the top of the view, so a page taller than the view shows from its top, with its grip reachable.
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

- **How an image becomes active:** a mouse double-click or finger double-tap (§8.1), being newly imported, or Select-tool editing. Never by the Pencil tip alone in the Draw tool (§8.2).
- **Deactivating:** a press anywhere on the board deactivates it (§4.1).
- **Look:**
  - 1.5 px solid #4a63d6 outline, 2 px outside the image.
  - Move grip: a pill 36 × 22 px, 28 px above the top-left corner.
    - #2b44b7 with a #4a63d6 border; hover or press #3a55d0 with a #7f92e8 border.
    - Shadow: 0, 4 px, 12 px blur, black at 50%.
    - GripHorizontal icon at 70% of the grip size.
    - Moves 4 px inside the image near the top of the view (below the status bar and the toolbar, §9.6), like the text grip.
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
  - **Dragging from the drawer:** press a tile and drag it onto the board, with the Pencil, a finger or a mouse (`stickerDrag.StickerDrag`).
    - A press that moves more than **6 px** (screen) is a drag; less is a tap (above).
    - With a finger or the Pencil, when the drawer's grid scrolls (more stickers than fit), a quick swipe scrolls the grid: the press must rest **300 ms** first, then it drags (a rest and a lift without moving is a tap). A mouse always drags. When the grid does not scroll, finger and Pencil drag at once.
    - While carried, a preview of the sticker follows the pointer, centred on it, at the size it will have on the board at the current zoom, with a dashed #7f92e8 outline and 85% opacity; it never takes input.
    - While dragging, the drawer fades to 25% opacity (120 ms) so the board under it shows.
    - Released over the board: the sticker is placed centred on that point (in board coordinates at the current zoom) and the drawer closes. Released on the drawer, the toolbar or anywhere off the board, or cancelled (Escape, the system): nothing is placed and the drawer stays open at full opacity.
    - A finger that the toolbar palm guard would block (§4.5) does not drag. Read-only boards (§17.8) place nothing.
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

- **History model:** a linear list of steps; each step is the set of items it changed, before and after ([collaboration.md §5](collaboration.md#5-item-scoped-undo)). Undo and redo are **item-scoped**: they change back only the items that step changed, applied to the live board.
  - The **opened board is step 0**, so the first change can be undone.
  - A new change drops any redo steps.
  - Keep at most **200** steps, dropping the oldest. Store states efficiently: unchanged items may be shared between steps.
- **Controls:**
  - the toolbar buttons, disabled when there is nothing to undo or redo
  - ⌘/Ctrl + Z for undo
  - ⌘/Ctrl + Shift + Z, or ⌘/Ctrl + Y, for redo
  - The shortcuts also work while a text box has focus, where they replace the textarea's own undo.
- **After undo or redo:** deactivate the active text box or image, clear the selection, and hand the new state to the store as an ordinary change (§17.4).
- **Not on the board, so not undone:** changing the quick colours or My colours (§9.3).
- **On the board but not undone:** changing the background or pressing the Grid tile (§13). It is saved at once and applies to every step, like a change from another device.
- **Each of these is one step:**
  - a stroke
  - an eraser sweep (the strokes and text boxes it removed)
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
- **Changes from other devices** (of this account or, on a shared board, of other accounts) are applied to the live board and folded into history: an item another device has written since a step is removed from that step and skipped by undo and redo, so undo and redo only walk back this device's own work, never remove or revert another device's, and never bring back what another device deleted (§17.3; exact rules and examples in [collaboration.md §5](collaboration.md#5-item-scoped-undo)).

---

## 13. Board rendering

- **Background:** every board has one, stored with the board (§16, [board-format.md §6.4](board-format.md)). It is free on every plan.
  - **Fields:** a colour (opaque `#rrggbb`), a paper pattern, whether the pattern is shown, a spacing, a line opacity, major lines on or off, and a margin line on or off.
  - **Default** (any board without one, including every board made before backgrounds existed): #000000, Square grid shown, Medium spacing, line opacity 0.08, major lines on, no margin. A board left at the default stores nothing, so its saved bytes are unchanged.
  - **Colour presets:** Black #000000, Navy #171c38, White #ffffff, Cream #f6f0e1, plus any custom colour (the system colour picker or a typed `#rgb`/`#rrggbb`). Tokens `board.background` in tokens.json.
  - **New boards** take the last background chosen on this device (`canvas.lastBackground`, §20): every change in the Background panel and every press of the Grid tile is remembered. No choice yet, or the default chosen: the new board stores nothing. There is no account-wide default.
  - **Not an undo step** (§12): a background change is saved and synced at once and applies to every history step, so undo and redo never change it. Clearing the board keeps it.
  - **Several devices:** last writer wins for the background as a whole (board-format §6.4).
- **Light or dark:** a background is **light** when black contrasts with it more than white does: with L its WCAG relative luminance, light when (L + 0.05)² > 0.0525. Black and Navy are dark; White and Cream are light.
  - **Pattern lines** are white on a dark background and black on a light one, at the alpha of their level.
  - **Default ink on light paper:** stored colours never change. Only the default white ink, exactly `#ffffff` (any letter case), is **shown** as #1a1a1a (`board.background.lightInk`) while the board is light. This covers stroke colours, fills, text boxes (and their LaTeX), the live stroke, the brush preview, thumbnails, and the #ffffff swatch in the toolbar. Every other colour is shown as stored. On a dark board #ffffff is shown as white again.
- **Patterns** ("paper"). The pattern is fixed in board space, so it pans and zooms with the content. With s the spacing in board units and a the line opacity:

  | Paper | Small / Medium / Large s | Levels drawn (spacing, alpha, width) |
  |---|---|---|
  | **Blank** | – | nothing (the pattern is kept, only hidden) |
  | **Square grid** | 20 / 40 / 80 | (s, a, 1 px); with major lines also (5s, min(1, 2a), 1.25 px) |
  | **Dot grid** | 20 / 40 / 80 | dots at the crossings: radius 1 px, alpha min(1, 4a); with major lines also every 5s, radius 1.5 px, alpha min(1, 8a) |
  | **Lined** | 24 / 32 / 48 | horizontal lines only, (s, a, 1 px); major lines do not apply. With the margin line: one vertical line at board x = 3s, rgba(224, 82, 82, 0.6) (`board.background.margin`), 1.25 px |
  | **Graph (mm)** | 5 / 8 / 10 | (s, a, 1 px), (5s, min(1, 2a), 1 px), (10s, min(1, 3a), 1.25 px) |
  | **Isometric** | 20 / 40 / 80 | vertical lines s·√3/2 apart and the two diagonal families y = ±x/√3 + k·s; (s, a, 1 px); with major lines also the same lines for 5s (every 5th of each family) at (min(1, 2a), 1.25 px). A level is hidden when s·√3/2 on screen is under 8 px |

  - **Line opacity** steps in the panel: Faint 0.04, Normal 0.08, Strong 0.16. The default Square grid is exactly the earlier fixed grid: minor lines every 40 units at 8%, major every 200 at 16%, 1.25 px.
  - Levels are drawn finest first, so coarser lines lie on top.
  - Horizontal and vertical lines are snapped to half pixels (round(v − 0.5) + 0.5) so they stay crisp; diagonals are not snapped.
  - **Level of detail:** a level is hidden when its on-screen spacing is under 8 px (dots: under 12 px). At most 900 lines are drawn per direction and level.
  - **Later (not in v1):** polar axes and music staff paper.
- **Canvas layer order:** background colour, pattern, behind-ink images (back first), fills (largest first), **highlighter strokes** in creation order, then **pen strokes** in creation order. Images in front of the ink are on their own layer above (§1).
  - The same order is used wherever board content is painted with the same scene code: thumbnails (library cards, sticker tiles) and exported pictures (`inkPaintOrder` in `render/strokes`).
  - **Thumbnails** of boards in the library paint the board's background colour and pattern, with the ink swap above. Sticker tiles do not (a sticker has no background).
  - A highlighter stroke being drawn is on the live overlay, above all ink. On lift it is committed to the board canvas and settles beneath the pen ink.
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
   - **Highlighter:** Highlighter, key H. (iPad identifier `tool-highlighter`.)
   - **Stroke eraser:** Eraser, key X.
   - **Fill:** PaintBucket, key K. Tooltip "Fill — tap inside a closed shape to colour it in".
   - **Text:** Type, key T.
   - Pen, Highlighter and Stroke eraser are highlighted only when Draw is active and that brush is chosen.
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
7. **Quick colours.** A group labelled "Quick colours" with the account's quick colours (1–8, §9.3). Each is named "Use {hex}" and marked pressed when active. They can be dragged (§9.3).
8. **More colours.** Palette icon. Opens a popover with the 15-colour palette, then "My colours" (0.74 rem, weight 600, #eceef7, 10 px above, 6 px below) with the custom colours and a "+" (named "Add a colour"), then the hint "Hold a colour and drag it onto the toolbar." (#8a90a8, 0.7 rem) or the picker (§9.3). Picking a colour does not close it.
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
  - My colours' "+": 24 px circle with a 1 px dashed #2a2f45 border and a 14 px Plus; hover border #7f92e8; disabled 42%
- **Colour drag (§9.3):**
  - the preview: the sticker preview's box (1 px dashed #7f92e8, 8 px radius, 85% opacity), 32 px, with a 24 px palette swatch inside, centred on the pointer
  - the gap where a colour would land: a 20 px quick swatch of that colour with a 1 px dashed #7f92e8 outline 1 px out; the swatch a drop would replace: the same outline 3 px out
  - the quick colour being dragged stays in place at 30% opacity
  - the trash target: 40 px circle, #0e1020, 1 px #2a2f45 border, Trash2 18 px in #c3c8da; under the pointer #e05252 with white; dimmed to 42% when the last quick colour is dragged
- **Colour picker (web):** under a 1 px #2a2f45 rule, 10 px gaps; a 32 px swatch beside the hex field (30 px tall, #151a30, 1 px #2a2f45 border, 8 px radius); three range rows (label 5.6 em at 70%, accent #2b44b7); buttons 30 px tall, 12 px padding, 8 px radius — the first #2b44b7 with white, Delete turning #e05252 on hover, Cancel #151a30.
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
  | **Grid** | Grid3x3 | Switches the board's paper between Blank and its pattern (§13); the pattern, colour and settings are kept. Saved with the board, not an undo step, and remembered for new boards. Hidden on a read-only board. |
  | **Background** | Wallpaper | Opens the Background panel in place of the menu's contents (below). Hidden on a read-only board. |
  | **LaTeX** | Sigma | Toggles LaTeX. Tooltip "Show LaTeX as formulas". |
  | **Pencil only** | PencilLine | Toggles Pencil-only. Tooltip "Only an Apple Pencil draws — one finger pans the board, two fingers zoom". |
  | **Shortcuts** | Keyboard | Closes the menu and toggles shortcut hints. Hidden on coarse-pointer (touch) devices. |
  | **Clear board** | Trash2 | Danger tile; hover background rgba(224,82,82,0.16) with text #f3a6a6. Closes the menu and asks inline "Clear the whole board?" with **Clear** and **Cancel**. Clear removes all strokes, text and images as one undo step; the background stays. |

- **Background panel** (§13): replaces the menu's contents; a back button (chevron, name "Back to more tools") and the title "Background" return to the tiles. Every change applies to the board at once and becomes this device's choice for new boards.
  - **Paper:** six choices in a 3-column grid (Blank, Square grid, Dot grid, Lined, Graph (mm), Isometric), each with a small preview drawn by the board's own pattern code at about 14 px per fine line, in the board's colour. The current one is pressed; Blank is pressed when the pattern is hidden.
  - **Colour:** round 26 px swatches for Black, Navy, White and Cream; a custom swatch (a "+" until a custom colour is chosen, then that colour) opening the system colour picker; and a hex field that takes `#rgb` or `#rrggbb` on Enter or when it loses focus (anything else is put back).
  - **Spacing:** Small, Medium, Large. **Lines:** Faint, Normal, Strong. Then **Major lines** (on/off), or **Margin line** for Lined paper. These three rows are shown only while a pattern is shown.
  - **Note** under the controls: "Saved with this board. New boards start with the last background you chose."
  - Names in Swedish: Bakgrund, Papper, Tomt, Rutor, Prickar, Linjerat, Millimeter, Isometriskt, Färg, Svart, Marinblå, Vit, Gräddvit, Egen färg, Hexfärg, Avstånd (Litet, Mellan, Stort), Linjer (Svaga, Normala, Starka), Tjockare linjer, Marginallinje.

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
  - Name "Place sticker {n} on the board". Tooltip "Place on the board — or drag it there, or press {n}".
  - A press on a tile can drag the sticker out onto the board (§11).
- **Delete button on a tile:**
  - A 20 px round × (12 px X icon), 5 px outside the tile's top-right corner.
  - #0e1020 with a 1 px #2a2f45 border; hover #e05252 with white.
  - Shown on hover or focus, and always on devices without hover. Name "Delete sticker".

### 14.6 Account button and panel

The same button sits in the library's header.

- **Status dot on the trigger:**
  - 7 px, 2 px above and 3 px to the right of the icon's top-right corner, with a 2 px #0e1020 ring.
  - Always shown. Colours: everything saved to the account #3ecf8e; changes waiting to be sent #f5c542; changes waiting because the server cannot be reached #e05252.
  - The trigger's name is "Account".
- **Panel:** items stacked with 10 px gaps, width min(300 px, viewport − 32 px), 14 px padding. From the top:
  - the heading "Signed in as" and the account's email (white, 0.95 rem, weight 700)
  - the **status line**, one of:
    - "All changes saved to your account." (#3ecf8e)
    - "Saving {n} change(s)…" (#f5c542)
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
  - they close on an outside **pointerdown** (not mousedown: iOS skips mousedown when the canvas handles a touch). For "More colours", a press on the quick colours is not outside (§9.3).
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
    - H: Highlighter
    - X: stroke eraser
    - F, L, S, C, G, R: the shapes in §9.2
    - Picking a brush or shape also switches to Draw.

The last pointer position over the board, in board units, is always tracked, including hover and fingers. It is used by T, paste and sticker numbers; without it, those use the view centre.

**In the library** (§17.2 "Selecting several"; not in Recently deleted, not while a dialog is open or a name is being typed):

- **⌘/Ctrl + A:** select every folder and board on the page (starts selection mode).
- **Escape:** end selection mode (an open "⋯" menu closes first).
- **Delete/Backspace** while selecting, with something selected: ask to move it to Recently deleted.
- On the iPad these work with a hardware keyboard; ⌘/Ctrl-click and Shift-click are the web's (§17.2).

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
  - brush (pen or highlighter)
  - width in board units
  - opacity
  - an optional fill colour
- **Text boxes:** id, position, width and height (board units), text, colour, font size (board units).
- **Background** (optional; absent means the default, §13): colour, pattern (square, dot, lined, graph, isometric), shown or not, spacing (small, medium, large), line opacity, major lines, margin line. It is one record per board with a fixed id, merged last-writer-wins as a whole and never deleted (board-format §6.4).
- **Images:** id, position, width, height, the image source, and an explicit stacking position: behind or in front of the ink, plus an order within the group that stays stable as images are moved.

**Format rules**
- **No legacy fields:** no template/locked flag, no separate fill-region list, no special placeholder text.
- **A version field,** so the format can evolve.
- **Ids:** an item's id is 8 random bytes, written as 16 lower-case hex characters ([board-format.md](board-format.md) §3).
- **Stroke precision:** a stroke carries the grid it is stored on, chosen from the zoom it was drawn at; it stays with the stroke when it is moved, copied or placed from a sticker, and rises when the stroke is scaled down (board-format §4.2). A stroke without one (from before the format) gets one when it is written (§4.4).
- **Merging:** each item is merged on its own by id, last writer wins; a deleted item leaves a tombstone that holds only its id and the stamp of the deletion (board-format §1.2, §9). Several accounts may write one shared board ([collaboration.md](collaboration.md)); the model and the merge are the same.
- **Images** name their file by hash (§10.2); the bytes are not in the board.
- **Unknown data is kept:** an item of a kind this version does not know, and bytes a newer version appended to an item, are stored and written back untouched (board-format §12).

The stored and transmitted form is the binary board format, [board-format.md](board-format.md).

**Stickers and clipboard copies** use the same item formats, normalised so the content box starts at (0, 0).

---

## 17. Accounts, saving and how the canvas fits into the app

Everything is saved to an **account** on the server (docs/PLAN.md §5; the tables and functions are in `supabase/README.md`). The device keeps a full copy, so the app opens and works without a network. Every device catches up with the others through the server. Boards and folders can also be shared with other accounts (Plus): people and links, the Shared with me page, pushed changes over Realtime, presence and the live view of others' strokes in progress are specified in [collaboration.md](collaboration.md); everything in this section holds for shared boards too unless it says otherwise.

### 17.1 Signing in

- **The app needs an account.** Signed out, every page — the library and any canvas link — shows the sign-in page instead.
- **Layout** (web `SignIn.tsx` / `account.module.css`, iPad `SignInView.swift`): two parts, the **product** on brand navy and the **form** beside it.
  - Wide and landscape (web: at least 960 px wide and landscape; iPad: landscape): a split, the product on the left (55%), the form on the right, centred, at most 400 px wide. Narrow or portrait: stacked, the product above the form; on a phone-sized web page (under 600 px) the picture moves below the form, so the buttons stay near the top.
  - Product, from the top: the brand mark (BrandMark, §17.2) and "Altu Draw"; the headline "Your infinite notebook for lectures and problem sets" (brand lime, Hanken Grotesk 800, letter spacing −0.025 em, up to 3.6 rem / 54 pt); three benefits, each marked with the icon's squiggle in lavender, white and lime: "Write by hand on lecture slides and PDFs", "Keeps working offline", "The same boards on your iPad and in the browser"; a picture of a board (the App Store screenshot's screen, `web/public/signin/board-*.{avif,webp}`, iPad asset `SignInBoard`) in an 8 px brand-navy-raised frame with 22 px top corners, cut off by the page's bottom edge. The squiggle, 14 px wide in brand lime, crosses the frame's top-right corner; it is drawn once (1.1 s) when the page opens, and simply there with reduced motion. The picture loads lazily and never holds up the form.
  - Light: the form on white, navy ink. Dark, on the web (`prefers-color-scheme: dark`): the form on #0e1020 with #eceef7 ink, fields #151a30, links and focus #7f92e8, the main button lime with navy text, Apple's button white and Google's in Google's dark theme; the product side is the same in both. The iPad app is light only (Info.plist `UIUserInterfaceStyle = Light`), so its sign-in page is always the light one.
- **Step 1, "Sign in":** under the title, "New here? Signing in creates your free account." Where configured, Sign in with Apple and Sign in with Google come first as the main way in (52 px / pt high here; 44 elsewhere), then the relay note and "or". Then the email field and the button "Email me a code" — outlined (secondary) when Apple or Google are there, navy (lime in dark) when it is the only way. Below: the trust list — "Free to start"; on Altu's own service only (web `ALTU_HOSTED`, iPad terms on altu.se) "Made at Chalmers in Gothenburg" and "Stored in the EU. No ads, no tracking."; "Altu Draw is open source." with the **Source code** link (§14.6) — and the terms line (checklist §H1) last. The email field takes the focus only when there are no Apple or Google buttons.
- **Step 2, "Enter the code":** "We sent a 6-digit code to {email}. It works for 15 minutes." Six boxes (64 px high, 12 px radius, 1.75 rem / 28 pt digits, weight 800) over one ordinary field (numeric keyboard, one-time-code autofill, paste; its label is "Code"); the box where the next digit goes is outlined in the focus colour with a blinking caret (still with reduced motion). What arrives is read by `codeAfterInput` (logic vectors `signIn.codeAfterInput`): only ASCII digits, at most six; a change that brings in a whole code at once (paste, autofill) replaces a half-typed one. Then "Can't find it? Check your spam folder.", the button "Sign in" (enabled with six digits), and a row with **"Send a new code"** and "Use another email". "Send a new code" waits 60 s from each code sent — Supabase Auth's minimum interval per address on the hosted service — counting down as "Send a new code in {n} s"; pressed, it sends a new code, empties the boxes, says "We sent a new code." and starts the wait again. The email contains the code and no link. The same two steps create the account the first time.
- **Errors** show in the form: a wrong or expired code, too many attempts, no connection.
- **App Review sign-in** (a demo account for Apple's reviewers, who cannot read email; set up in docs/SUPABASE-CLOUD-SETUP.md §1.9). The page shows nothing different and the apps know neither the address nor the code. When Auth refuses a code as wrong or expired, and the deployment has review sign-in (web `NEXT_PUBLIC_REVIEW_SIGNIN=1`, iPad `REVIEW_SIGNIN = 1` with `WEB_URL`), the app sends the same address and code to the web server's `POST /api/auth/review-code` `{email, code}`. That route exists only when `REVIEW_EMAIL`, `REVIEW_CODE` (six digits) and the service-role key are set (404 otherwise). For the review address (trimmed, any case) and its code, both compared in constant time, it answers a session (`access_token`, `refresh_token`, `expires_in`, `expires_at`, `user`), made with an admin magic link (no email is sent) whose hashed token it verifies; the account is created, confirmed, the first time. Anything else is 401 with the body Auth gives for a wrong code; more than 10 tries from one IP address in 15 minutes is 429. The app takes up the session as after any sign-in; if the route refuses or cannot be reached, the form shows Auth's own refusal. Asking for a code for the review address works as for anyone (Auth emails it). The same fallback applies to the code that confirms an account deletion. Nothing about a try is logged.
- **Words in Swedish** (i18n.ts / Strings.swift): headline "Din oändliga anteckningsbok för föreläsningar och övningsuppgifter"; benefits "Skriv för hand på föreläsningsbilder och PDF:er", "Fungerar även offline", "Samma tavlor på din iPad och i webbläsaren"; "Logga in", "Ny här? Ditt konto skapas gratis när du loggar in.", "E-post", "Mejla mig en kod", "Ange koden", "Vi har skickat en sexsiffrig kod till {email}. Den gäller i 15 minuter.", "Hittar du den inte? Titta i skräpposten.", "Skicka en ny kod (om {n} s)", "Vi har skickat en ny kod.", "Använd en annan e-postadress"; trust "Gratis att börja", "Gjord på Chalmers i Göteborg", "Lagras i EU. Ingen reklam, ingen spårning.", "Altu Draw har öppen källkod." / "Källkod"; signed out "Du har loggats ut. Logga in igen för att fortsätta – det du har ritat på den här enheten finns kvar."
- **Staying signed in:** the session survives reloads and restarts. A signed-in device opens the app from its own copy even with no network at all; the session is renewed when the network is back.
- **A session the server ended** (expired or revoked) shows the sign-in page with "You were signed out. Sign in again to carry on — what you drew on this device is still here." in place of the "New here?" line, on a lime note (4 px lime left edge). The device's copy and unsent changes are kept and sent after signing in again.

### 17.2 The library

- **Look** (colours from `color.brand` in `spec/tokens.json`; light page in both the system's light and dark appearance): the header is brand navy and starts with the Altu Draw mark — the app icon's lime squiggle on a navy rounded square, 30 px — and "Altu Draw" in Hanken Grotesk extra-bold (the name is hidden at 560 px wide and below), a thin line, then the folder breadcrumb. **New board** is brand lime with navy text. Folder cards have a pale lavender preview with a navy folder; board cards show the board's own background (§13). A card under the pointer gets a lavender edge and lifts by 2 px (not with reduced motion). The Trash count is a lavender pill with navy text. The empty library shows the mark at 72 px in a lavender frame, the sentence in navy at 20.8 px bold, and **New board**.
- Folders and canvases are rows in the account, created with ids made on the device, so a canvas can be created and drawn on offline.
- **Catching up:** the whole library is reloaded when the app starts, when it comes back to the front or goes online, and every 30 s while the library is on screen. This device's unsent changes stay on top of what the server answers.
- **Conflicts:** rename, move and delete are separate changes; for the same field the last one to reach the server wins.
- **Delete** moves a canvas — or a folder with everything in it — to the **trash**: it disappears from every device, and its board, pictures and rows stay on the server. After **30 days** in the trash it is purged for good, together with the pictures no other canvas or sticker uses. The purge is done by the server once a day (so it also happens for an account nobody opens again), and by any signed-in device as a fallback. The server sets the time of deletion (`deleted_at`) itself.
- **Shared with me** (Plus sharing): a link in the library header beside Recently deleted opens the boards and folders other accounts share with this one, and a shared board or folder in one's own library shows a people icon with its count; both are specified in [collaboration.md §1.9](collaboration.md#19-the-shared-with-me-page). Shared items are not part of this library's tree and do not count toward the free plan's limit.
- **Recently deleted** (the Trash): a link in the library header opens the list of what was deleted — a deleted folder is one entry, with the number of canvases in it — newest first, each with "Deleted for good in {n} days", **Restore** and **Delete now**, and **Empty Trash** above the list. The intro reads "Deleted boards and folders stay here for 30 days and are then deleted for good."; empty: "Nothing here. Deleted boards and folders stay for 30 days."
  - The delete dialog says where things go: "The board moves to Recently deleted on all your devices and is deleted for good after 30 days." (for a folder: the folder and everything in it).
  - **Restore** puts the item back, with everything deleted inside it; if its folder is gone it comes back at the top level. On the free plan a restore that would pass the canvas limit is refused and the paywall opens (§17.8); this holds for every account at or over the limit, so an account with read-only canvases restores nothing until it is within the limit or subscribes. In Swedish the Trash is called "Nyligen raderade" everywhere.
  - **Delete now** and **Empty Trash** ask first ("… deleted for good, on all your devices. This can't be undone."), then remove the canvases' unshared pictures, the canvases, and then the folders.
- **Thumbnails** are drawn from the device's copy of each board; canvases on screen that this device has not looked at lately are caught up in the background, one at a time.
- **Folder cards** show how many items are directly inside, as a small white pill at the bottom right of the preview (none for an empty folder).
- **Delete** of one item from its "⋯" menu asks as before, then shows the same Undo toast as a bulk delete (below).

#### Selecting several

Several folders and boards on one page can be selected, then moved or deleted together, or dragged together into a folder. The rules that decide what moves are shared logic (`_lib/store/librarySelection.ts`, `CanvasEngine/LibrarySelection.swift`, vectors in `fixtures/logic/library`).

- **Entering selection.** A **Select** button in the header (between Recently deleted and New folder; not on an empty page or in Recently deleted). On the iPad, also a **long press** on any card: selection starts with that card selected (lifting without moving leaves it selected; moving on drags it, below). On the web, also **⌘/Ctrl-click** (selects the card, toggles it after that), **Shift-click** (everything from the last card clicked without Shift to this one, in the page's order, joins the selection) and **⌘/Ctrl-A** (§15). With a mouse on the web, dragging on empty space draws a **rubber band** (accent-blue edge, 10 % fill) that selects every card it touches; with ⌘/Ctrl or Shift held it adds to the selection.
- **While selecting** a tap or click on a card toggles it and opens nothing; the "⋯" menus are hidden. Every card shows a round check at its top left: empty (white with a navy ring) or, selected, brand lime with a navy tick, popping in with a small spring. A selected card has a 2 px navy edge, is lifted by 3 px and its preview is tinted with 30 % brand lavender. Selection belongs to one page: opening another folder, the Trash or a board ends it.
- **The selection bar** — web: a white bar directly under the header; iPad: a navy bar floating at the bottom — shows the count ("3 selected") and **Select all** (**Deselect all** when everything is selected; deselecting keeps selection mode), **Move to…**, **Delete** (both disabled with nothing selected) and **Done** (ends selecting). On the iPad the count also replaces the Select button in the header.
- **What acts.** A selected folder carries everything inside it; an item inside a selected folder is not moved or deleted on its own. The counts ("5 items") count what acts (`selectionRoots`).
- **Move to…** opens the folder picker titled "Move 3 items" (one item: "Move “name”"): **Boards (top level)**, every folder by its path, and **New folder…**. A folder is never offered for itself or a folder inside it; where every item already is is shown but disabled (`dropVerdict` = none). **New folder…** makes a folder "New folder" on the current page, moves the items into it and starts renaming it. After a move, selecting ends.
- **Delete** asks once: "Move 5 items to Recently deleted?" — "They move to Recently deleted on all your devices, with everything in them, and are deleted for good after 30 days." Everything goes to the Trash as **one** change, selecting ends, and a toast at the bottom says "5 items moved to Recently deleted" with **Undo** for 6 s.
- **Undo** brings back exactly what that delete moved to the Trash — not what was in the Trash before — as one change; an item whose folder is gone comes back at the top level. Undo **is a restore**: the restore rule applies (§17.8). When it would bring back canvases and the plan has no room for them (`canAddCanvases`), nothing is restored, the paywall opens and the items stay in Recently deleted, where Restore works as usual. (An account over the free limit therefore cannot undo deleting a board; the server would refuse it anyway. Folders alone always come back.) Like Restore, the boards are fetched again when shown, since a delete drops this device's copy.
- **Dragging many.** Pick up a selected card and every selected item comes along as a stacked pile with a lavender count badge (the card alone if it is not selected, or outside selection mode). On the iPad the standard multi-item drag also works: while dragging, tap other cards to add them to the pile. The dragged cards fade to 40 %. Over a folder card or a breadcrumb the target gets the accent outline; held over a folder card for **0.7 s** the folder opens (spring-loading), so the pile can go into a folder inside it. Dropping moves everything as one change: the pile flies into the folder, which bounces once, its count updates, and the other cards reflow smoothly. Dropping on the **Recently deleted** link deletes everything dragged, without asking, with the Undo toast. After a drop, selecting ends.
- **Refused drops.** A folder into itself or a folder inside it (`dropVerdict` = invalid) changes nothing: the target's outline turns red while over it, and on the drop it shakes gently (with reduced motion its edge flashes red instead) and the toast says "A folder can't go into itself." Dropping where everything already is does nothing.
- **Feel.** Selecting, lifting and dropping use spring animations; with reduced motion there is no lift, pop, fly, bounce or shake and changes happen in place. The iPad gives light haptics: a selection tick for each card toggled, a light impact on a drop, a warning on a refused drop.
- **Free plan.** Read-only canvases (§17.8) are selected, moved and deleted like any other.
- **Offline and sync.** Everything works offline. A bulk move or delete is written to the device in one step, and its per-item changes (one row update each, §17.2 "Conflicts") are queued together in the outbox and sent one after another; no new server call is involved.
- **Words** (English / Swedish): Select / Välj, "3 selected" / "3 markerade", Select all / Markera alla, Deselect all / Avmarkera alla, Move to… / Flytta till…, Delete / Radera, Done / Klar, Undo / Ångra, "Move 3 items" / "Flytta 3 objekt", Boards (top level) / Tavlor (översta nivån), New folder… / Ny mapp…, "Move 5 items to Recently deleted?" / "Flytta 5 objekt till Nyligen raderade?", "5 items moved to Recently deleted" / "5 objekt flyttades till Nyligen raderade", "A folder can't go into itself." / "En mapp kan inte läggas i sig själv." (`web/src/app/_lib/i18n.ts` is the reference).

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
  - the change is folded into the undo history (item-scoped, §12, [collaboration.md §5.3](collaboration.md#53-folding-remote-changes-into-history)), so undo never takes away or reverts another device's work and never brings back what another device deleted.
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

- **Settings** is a dialog opened from the account panel, with the sections **Account**, **Export**, **Imports** (page layout, §10.3), **Colours**, **Subscription** (only when the service has billing switched on) and **About** (source code, and on Altu's hosted service Terms, Privacy, Cookies and Support).
- **Colours:** "Your toolbar colours and My colours follow your account to every device." and the button **Reset colours to defaults** (§9.3); after it, "The toolbar has its six colours again, and My colours is empty." On the iPad, whose Settings keep the device's choices under "This iPad", the note and the button are in the **Account** section.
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

### 17.9 Keeping the screen awake

While a board is **showing** — its canvas is open, the app (web: the tab) is in the front and visible, and neither Settings nor the paywall covers it — the device's screen does not dim or lock. It is always on; there is no setting.

- **Battery limit:** after **15 minutes** with no input on the board screen (a press of a mouse, finger, Pencil or pen, or a key), the screen may dim and lock again as usual. The next input takes it back. Opening the board, or its coming back to the front, counts as input. The 15 minutes are `KEEP_AWAKE_IDLE_MS` in both apps (`_lib/board/keepAwake.ts`, `KeepAwake.swift`).
- **Leaving** the board (the library, Settings, the paywall, sign-in), or the app going to the background, lets the screen lock as usual at once.
- **Web:** the Screen Wake Lock API (`navigator.wakeLock.request("screen")`). The browser lets go of the lock when the tab is hidden; it is asked for again when the tab is visible. Where the API is missing or refuses (an older browser, an insecure page, a power-saving mode), nothing is shown and the board works as before.
- **iPad:** `UIApplication.shared.isIdleTimerDisabled`, set while the board is showing and cleared otherwise.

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
8. **After a double-click activates an image,** one press deactivates it. Currently it takes two.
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
    - Marker, taper and the pixel eraser: rendered today but unreachable from the UI. (The highlighter came back as a supported brush, §9.1.)
    - the Neon brush, removed before launch: its strokes in the binary format read as highlighter strokes (board-format §6.1); boards from before the binary format (§17.6) import them as pen strokes
    - the unused template/locked strokes
    - the legacy fill-region list
    - PowerPoint import
26. **Size label** shows a plain number instead of "px", since the value is in board units.
27. **The eraser also removes text boxes** (LaTeX boxes too), whole, in the same undo step as the sweep's strokes. Images and sticker pictures still cannot be erased (§6.7).

---

## 19. Notices and import feedback

**Card stack**
- Position: bottom-left, 14 px plus the safe-area insets from the bottom and left edges.
- Width: at most min(460 px, board width − 28 px).
- Cards are spaced 8 px apart. Only the cards take clicks.

**Card look**
- Row layout with a 10 px gap, padding 10 × 12 px, 12 px radius.
- White at 96%, 1 px rgba(23,28,56,0.14) border.
- Shadow: 0, 10 px, 24 px blur, rgba(23,28,56,0.16).
- Text #171c38, 12.5 px, line height 1.45.
- Dismiss: "×" at 15 px and 60% opacity (100% on hover), named "Dismiss".

**Cards, top to bottom**
1. **Board notice** (status). Dismissable, hides after 8 s. See §5.2.
2. **Page layout question** (group, §10.3). Not dismissable; shown while an import waits for the first choice (the progress card is hidden meanwhile).
   - The title "How should pages be laid out?" (weight 650).
   - Two buttons side by side, **Horizontal** and **Vertical**, each over a preview of three small pages (14 × 10 px, 1.5 px outline) in a row or a column; 1 px rgba(23,28,56,0.2) border, at least 96 px wide.
   - Below them: "Used for every import from now on. You can change it in Settings." at 75% opacity.
3. **Import progress** (status). Not dismissable.
   - A 14 px spinner: 2 px rgba(23,28,56,0.2) track, #171c38 arc, one turn per 0.8 s (2.4 s with reduced motion).
   - Messages in order:
     - "Reading {name}…"
     - "Rendering pages {k}/{n}…"
     - "Adding page {i} of {n}…", or "Adding {name}…" for a single page
4. **Import error** (alert). Dismissable.
   - Border rgba(228,87,46,0.4), background rgba(255,246,243,0.98), text #a13418.
   - Only the latest error is shown. A new import clears errors and warnings.
5. **Import warnings** (status). Dismissable. The title "Added, with some parts missing" (weight 650), followed by a bulleted list. Warnings collect across all files in one import.

---

## 20. Settings summary

**Persisted per device**
- Pencil-only (§5.4)
- Page layout for imports (§10.3): `canvas.importLayout` = `horizontal` | `vertical`, absent until chosen. Kept on sign-out, like Pencil-only.
- The last background chosen (§13): `canvas.lastBackground`, the background as JSON (`{color, grid, lineOpacity, major, margin, pattern, spacing}`; UserDefaults on the iPad), absent until chosen. New boards start with it. Kept on sign-out.

**Kept in the account** (with a copy on each signed-in device, §17)
- the library, the canvases and their pictures
- stickers
- each board's background, Grid on or off included (§13; stored in the board)
- the quick colours and My colours (§9.3; `user_preferences`), default the six quick colours and none of its own; Settings → Colours resets them

**Reset each time a canvas opens**

| Setting | Default |
|---|---|
| Tool | Draw |
| Brush | Pen |
| Shape | Freehand |
| Size | 1.5 |
| Opacity | 100% |
| Colour | white |
| Highlighter colour, size, opacity (§9.4) | #f5c542, 16, 50% |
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
- Touch down and hold still for 0.5 s, then draw away: a straight line from the touch-down point follows the pen. Held and lifted without moving, it stays a dot.
- Highlight over handwriting: the highlighter shows on top while drawing and settles beneath the writing on lift.
- Sweep the stroke eraser across handwriting and a text box: both vanish, a PDF page or image underneath stays, and one Undo brings both back.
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
