# fixtures/golden — golden renders

Pictures of every sample board in [`../boards`](../boards), drawn by the web
renderer. The iPad app renders the same boards with the same cameras and
compares its pictures with these, within the tolerance below
(docs/PLAN.md §2 item 4; [spec/parity.md](../../spec/parity.md)).

```sh
pnpm fixtures:golden          # render every board again; rewrites *.png and index.json
pnpm fixtures:golden:check    # render again and compare with the stored pictures (exit 1 on a difference)
pnpm fixtures:golden:diff <a.png> <b.png> [--threshold 0] [--max-ratio 0] [--out diff.png]
pnpm fixtures:golden:neon     # a translucent neon stroke's core in WebKit against Chromium (see below)
```

Everything here except this README is generated. Regenerate after a
deliberate change to the renderer, the sample boards, the fonts or the
browser build, and look at the pictures before committing them.

## Files

`<board>@<view>.png` — 12 boards × 3 views = 36 pictures, 1600 × 1200 px,
8-bit RGB(A), sRGB.

`index.json` — the browser that rendered them, the viewport, and for every
picture its board, view, **camera** and whether the grid is on. The iPad
app reads the camera from here rather than recomputing it.

## What is in a picture

The board surface only, as the app stacks it (spec §1, layers 1–6): black
background, grid, pictures behind the ink, fills, ink, pictures in front of
the ink, text boxes with LaTeX rendered. No toolbar, selection frame, brush
preview or notices; nothing selected, no text box being edited.

| Parameter | Value |
|---|---|
| Viewport | 800 × 600 CSS px |
| Device pixel ratio | 2 (pictures are 1600 × 1200) |
| Theme | the app's one colour scheme (light UI, black board) |
| Fonts | Hanken Grotesk (the app's UI font) for text boxes; KaTeX's fonts for formulas. The script fails if either is not loaded when a board needs it. |
| LaTeX | on |
| Pictures on the board | fully decoded before the shot |
| Locale, time zone | en-US, UTC |

### Views

| View | Camera | Grid |
|---|---|---|
| `fit` | Everything on the board, centred, with an 8% margin and at most 400% zoom: `fitRect(contentBounds(board), 800, 600, 0.08, 4)` (`camera.fitRect` and `content.contentBounds` in the logic vectors). The engine then clamps the zoom to 0.1%–102,400% (`extremes@fit` hits the lower limit). An empty board gets the home camera. | on |
| `home` | `{x: 0, y: 0, zoom: 1}` — the board as it opens. The sample boards are laid out for this view. | on |
| `zoom` | 250%, centred on the centre of the board's first item (first stroke's geometry bounds, else first text box, else first picture; an empty board: the origin). Shows line widths, neon glow and text at a zoom other than 100%. | off |

The code is `web/src/app/dev/golden/views.ts`.

## How they are made

`tools/src/fixtures/golden/render.ts` opens the page `/dev/golden` of the
web app in a headless browser, hands it each board's JSON and a view, waits
until fonts are loaded, pictures are decoded and the canvases are painted,
and takes a screenshot of the viewport.

- `/dev/golden` (`web/src/app/dev/golden/`) is the board surface on its
  own: the same canvases, `mountBoard`, renderer and `TextLayer` as the real
  canvas page, with no toolbar. It exists in development only; a production
  build answers 404.
- The script uses a dev server on `CANVAS_BASE` (default
  `http://localhost:3010`) if one is running, and otherwise starts one and
  stops it afterwards.
- Browser: Playwright's WebKit when the build matching the installed
  `playwright-core` is present (it draws with Core Graphics, like Safari on
  the iPad and like the native app); otherwise Chromium — Playwright's
  build if there is one, else Google Chrome. `GOLDEN_BROWSER=webkit`,
  `chromium` or `chrome` picks one. `index.json` records which was used.

**These pictures were rendered with WebKit (Playwright) 27.2** (see
`index.json`). WebKit and the native app share a rasteriser; Chromium uses
Skia. To install the build: `pnpm --filter @altu-canvas/tools exec
playwright-core install webkit`.

### The neon core in WebKit

WebKit 27.2 paints a draw at full alpha when, within one `save()` level, the
shadow (blur, colour or offset) changed since the previous draw and
`globalAlpha` did not. In the neon brush that is the white core, drawn after
the tube at the same alpha with another shadow: a stroke at 35% opacity got
a solid white core, where spec §9.1, Chromium and the iPad app paint it at
the stroke opacity. Until 2026-12-02 the pictures here contained that.

`drawNeon` (`web/src/app/_lib/board/render/strokes.ts`) now works around it:
it sets another alpha, opens a `save()` level, sets the stroke opacity
inside it and draws the core there. Setting the same alpha again, or
another value and back, without the `save()` between, does not help. These
are state changes only, so the draw lists in `../logic/render` are the same
as before, op for op.

`pnpm fixtures:golden:neon` (`tools/src/fixtures/golden/neon-webkit.ts`)
keeps it that way. It draws one neon line at opacity 0.35 on `/dev/golden`,
on the black board and on a white fill, in WebKit and in Chromium, and
reads the middle of the line (the mean of 5 × 5 device pixels). It fails
when WebKit's core is white (no channel 16 levels below 255) or more than
12 levels from Chromium's in any channel; an opaque line is the control and
must have a white core in both. Measured with the workaround: `rgb(225,
193, 187)` in WebKit against `rgb(224, 192, 185)` in Chromium on black,
`rgb(252, 220, 213)` against `rgb(250, 218, 210)` on white. Without it
WebKit gives `rgb(255, 255, 255)` on both. It needs both browsers
installed and exits 1 if one is missing.

Eight pictures changed when the workaround went in — the boards with a
neon stroke below full opacity: `neon@fit`, `neon@home` (not `neon@zoom`,
which shows opaque strokes only), `mixed-notes@*` and `stickers-placed@*`.
The other 28 are byte for byte the same, opaque neon included.

## Comparing

`tools/src/fixtures/golden/diff.ts` (`pnpm fixtures:golden:diff`) compares
two PNGs of the same size:

- a pixel **differs** when any of its R, G, B, A values differs by more
  than `threshold` (0–255);
- the images **match** when the share of differing pixels is at most
  `max-ratio` (0–1);
- `--out` writes a picture of the differences: differing pixels red, the
  rest a dimmed grey copy of the first image.

It prints the count and share of differing pixels and the largest and mean
difference, and exits 0 on a match, 1 otherwise. `diffImages` in the same
file is the function, for use from other scripts.

### Tolerance

| Comparison | `threshold` | `max-ratio` | Status |
|---|---:|---:|---|
| Same renderer, same build (web regression: `fixtures:golden:check`) | 0 | 0 | Measured: identical |
| Another renderer (the iPad app, or another browser build) | 48 | 0.01 (1% of pixels) | **Proposed** |

Same build: rendering is deterministic. All 36 pictures were rendered three
times in separate browser processes and compared pixel for pixel: 0
differing pixels, largest channel difference 0. So the web check is exact,
and any difference is a real change.

Another renderer: anti-aliasing at stroke edges, glyph rasterisation and
the neon brush's shadow blur differ between rasterisers, so many pixels
differ a little and few differ a lot. The one measurement there is so far,
Google Chrome 158 against these Chromium 141 pictures (the same Skia, 17
versions apart):

| Picture | Differ by > 0 | > 8 | > 32 | > 48 | Largest |
|---|---:|---:|---:|---:|---:|
| `neon@home` | 84.5% | 9.0% | 0.08% | 0.009% | 103 |
| `handwriting-page@fit` | 7.2% | 4.2% | 1.2% | 0.41% | 126 |
| `images-layers@fit` | 35.2% | 2.8% | 0.12% | 0.05% | 98 |
| `pen-basics@fit` | 4.8% | 1.3% | 0.25% | 0.08% | 116 |
| `text-latex@home` | 1.4% | 0.02% | 0.007% | 0.002% | 71 |
| `shapes@zoom` | 0.17% | 0.07% | 0.015% | 0.001% | 74 |

At threshold 48 the worst of the 36 is 0.41%, so 1% leaves room without
letting a missing stroke through: one 1.5-unit handwriting stroke across
the view is about 0.1–0.3% of the pixels and differs by far more than 48,
a missing text box or picture is several percent. The proposal is a starting
point; set the real numbers when the Core Graphics renderer exists (phase
4), per board if needed, and prefer tightening to loosening. `--check` uses
this tolerance on its own when it runs in a different browser build from the
one in `index.json`.

What the tolerance will not catch, and the logic vectors do: an item a
pixel or two out of place, a slightly wrong width or opacity. Those are
pinned by the draw lists in [`../logic/render`](../logic/README.md#draw-lists-render).

## For the iPad app

Render each board at 1600 × 1200 pixels (800 × 600 points at scale 2) with
the camera and grid flag from `index.json`, with the same layers, to an
sRGB bitmap; write a PNG; compare with `diffImages` semantics (largest
channel difference per pixel against `threshold`, share of such pixels
against `max-ratio`). The board JSON's `src` data URLs are the pictures to
draw. Text boxes use Hanken Grotesk at weight 600, line height and padding
from `text.constants` in the logic vectors, and LaTeX through KaTeX
(spec/platforms.md §9.6).
