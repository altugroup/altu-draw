# Board format, version 1

The binary format of an Altu Draw board: what is stored in `boards.snapshot`,
`board_patches.body` and `stickers.body` (supabase/README.md), in the local
copy on each device, and in the offline outbox.

This document is normative. A codec written from it alone must produce the
same bytes as every other codec. The reference implementation is
`web/src/app/_lib/codec/` (TypeScript); the Swift port (phase 4) follows it
name for name. Both run the vectors in `fixtures/codec/` (§14).

"MUST", "MUST NOT" and "MAY" are used as in RFC 2119.

Contents: [1 Model](#1-model) · [2 Primitives](#2-primitive-encodings) ·
[3 Ids](#3-ids) · [4 Coordinates](#4-coordinates-and-precision) ·
[5 Colour, opacity, width](#5-colour-opacity-and-width) ·
[6 Items](#6-items) · [7 Messages](#7-messages) · [8 Bodies](#8-bodies) ·
[9 Merging](#9-merging-and-compaction) · [10 Errors](#10-decoding-and-errors) ·
[11 Limits](#11-limits) · [12 Versions](#12-versions-and-forward-compatibility) ·
[13 Sizes](#13-sizes) · [14 Vectors](#14-test-vectors-and-conformance) ·
[15 Porting notes](#15-notes-for-the-swift-port)

## 0. Summary

```
message   = "ACB" version kind flags bodyLength crc32 body
              3     1      1    1     varint    u32   bodyLength bytes, or a raw DEFLATE stream

body of a snapshot or a patch:
  deviceCount, deviceCount × device id (8 bytes, ascending)
  recordCount, recordCount × record        sorted by (oc, op, id)
  tombstoneCount, tombstoneCount × tombstone   sorted by (c, p, id)

record    = id(8) ocDelta op cDelta p  kind length payload
tombstone = cDelta p id(8)

body of content (a sticker):
  itemCount, itemCount × ( id(8) kind length payload )

payload of a stroke (kind 1):
  flags colour [fill] opacity width precision geometry
payload of a text box (kind 2):
  colour x y width height fontSize (5 × f64) byteLength utf8
payload of an image (kind 3):
  layer format hash(32) pixelWidth pixelHeight x y width height order (5 × f64)
payload of the background (kind 4, id 6261636b67726f75, at most one per board):
  flags pattern colour spacing lineOpacity
```

- Every integer is a varint; coordinates are zigzag varints of a stroke's
  own grid, each point as a difference from the one before.
- There is exactly one valid encoding of a given model: the **canonical
  form** (uncompressed). "Byte for byte the same on both platforms" is
  defined on it. Compression is a wrapper that does not have to match.
- Encoding rounds coordinates to the stroke's grid once. After that,
  `encode(decode(bytes)) = bytes`, always.

## 1. Model

All coordinates and sizes are in board units (1 unit = 1 screen px at 100%
zoom), as IEEE-754 binary64 numbers ("doubles").

### 1.1 Items

A board holds three kinds of item, plus an optional background and comments (below, and §6.5). They are the engine's items
(`web/src/app/_lib/board/types.ts`, behaviour spec §16) with these fields:

**Stroke**

| Field | Type | Notes |
|---|---|---|
| `id` | id | §3 |
| `brush` | `pen` \| `highlighter` | §6.1 |
| `color` | colour | §5.1 |
| `fill` | colour, optional | fill of a closed stroke |
| `opacity` | number | 0 … 1, stored in steps of 1/200 (§5.2) |
| `width` | number | > 0, board units (§5.3) |
| `precision` | integer −16 … 24 | the stroke's grid is 2^−precision board units (§4) |
| `geometry` | one of the seven below | |

| Geometry | Fields |
|---|---|
| `freehand` | `points`: 1 or more `{x, y}` |
| `line` | `from {x, y}`, `to {x, y}` |
| `square` | `x`, `y` (top-left), `side` > 0 |
| `circle` | `cx`, `cy`, `r` > 0 |
| `triangle` | `x`, `y` (top-left of its box), `w` > 0, `h` > 0 |
| `rightTriangle` | `x0`, `y0`, `x1`, `y1` (any signs) |
| `polygon` | `points`: 3 or more `{x, y}`; a closed outline repeats its first point last, and that repeat is stored like any other point |

**Text box:** `id`, `color`, `x`, `y`, `width`, `height`, `fontSize`
(numbers, any finite value) and `text` (a string; LaTeX is part of the text,
between its delimiters, behaviour spec §9.6).

**Image:** `id`, `layer` (`behind` \| `front`), `order`, `x`, `y`, `width`,
`height` (numbers, any finite value), and `file`:

| Field | Type | Notes |
|---|---|---|
| `file.hash` | 32 bytes | SHA-256 of the stored file. As lower-case hex it is `board_files.hash` and the file's name in Storage. |
| `file.format` | `jpeg` \| `png` | the file is `{hash}.jpg` or `{hash}.png` |
| `file.width`, `file.height` | integers 1 … 2^32 − 1 | pixel size of the file |

The board never holds image bytes.

**Background** (optional; behaviour spec §13): `color` (an opaque colour,
§5.1), `pattern` (`square` \| `dot` \| `lined` \| `graph` \| `isometric`),
`grid` (whether the pattern is shown; false is "Blank", and the pattern is
kept for the Grid tile), `spacing` (`small` \| `medium` \| `large`),
`lineOpacity` (0 … 1 in steps of 1/200, §5.2), `major` and `margin`
(booleans). A board without one has the default: `#000000`, `square`,
shown, `medium`, 0.08, major lines, no margin. It is a board setting, not
content: there is at most one per board, it always has the fixed id
`6261636b67726f75` (ASCII "backgrou"), and content (§8.2) never holds it.

### 1.2 Records

On a board every item is wrapped in a **record** with last-writer-wins
stamps (`web/src/app/_lib/sync/lww.ts`):

| Field | Type | Meaning |
|---|---|---|
| `id` | id | the item's id |
| `oc`, `op` | clock, device id | when and by which device the item was **created**. Fixed for the item's life. Gives its place in the paint order. |
| `c`, `p` | clock, device id | the item's **last write** (create, change, or un-delete). The stamp merging compares. |

A clock is a Lamport clock: an integer 0 … 2^53 − 1. `c ≥ oc`.

A deleted item is a **tombstone**: `id`, `c`, `p` (the stamp of the deletion)
and nothing else.

A **record set** is a list of records and a list of tombstones in which no
id appears twice. It is the content of:

- a **snapshot**: the whole board — every live item and every tombstone;
- a **patch**: what one save changed — the records that were created or
  changed and the tombstones of what was deleted.

**Content** is an ordered list of items without stamps: a sticker (and a
clipboard copy), with the items' top-left corner at (0, 0). A sticker's
number, width and height are columns of the `stickers` table, not part of
the body.

### 1.3 Order

The paint order of a board is not stored separately. Within each kind, items
are painted in ascending `(oc, op, id)`: creation clock, then the creating
device's id, then the item id, the last two compared as bytes (§3). The
engine's `strokes`, `texts` and `images` lists are the records of that kind
in that order. Images additionally follow their own `layer` and `order`
(behaviour spec §10.4).

## 2. Primitive encodings

| Name | Encoding |
|---|---|
| `u8` | one byte |
| `u32` | 4 bytes, little-endian, unsigned |
| `varint` | unsigned LEB128, §2.1 |
| `zigzag` | a signed integer as a varint, §2.2 |
| `f64` | IEEE-754 binary64, 8 bytes, little-endian, §2.3 |
| `id` | 8 bytes, §3 |
| `bytes(n)` | n bytes as they are |

### 2.1 varint

An unsigned integer `n`, 0 ≤ n ≤ 2^53 − 1 (9007199254740991), written
7 bits at a time, least significant group first; every byte but the last
has its top bit set.

```
write(n):  while n ≥ 128: emit (n mod 128) + 128; n = floor(n / 128)
           emit n
read():    n = 0; scale = 1
           repeat up to 8 times:
             b = next byte            (none left: error truncated)
             n = n + (b mod 128) × scale
             if b < 128:
               if b = 0 and this is not the first byte: error canonical
               if n > 2^53 − 1: error value
               return n
             scale = scale × 128
           error value                (a ninth byte would be needed)
```

- The shortest form MUST be used: a multi-byte varint never ends in `00`.
- A varint is at most 8 bytes long.
- Examples: 0 → `00`, 127 → `7f`, 128 → `80 01`, 300 → `ac 02`,
  2^53 − 1 → `ff ff ff ff ff ff ff 0f`.

The limit is 2^53 − 1 so that every value is exact in a double (JavaScript
has no other integer). A Swift decoder reads into `UInt64` and applies the
same limit.

### 2.2 zigzag

A signed integer `n`, −2^52 ≤ n ≤ 2^52 − 1, as
`varint(2n)` when n ≥ 0 and `varint(−2n − 1)` when n < 0.
Reading: `v` even → `v / 2`; `v` odd → `−(v + 1) / 2`.

Examples: 0 → `00`, −1 → `01`, 1 → `02`, −2 → `03`, 63 → `7e`, −64 → `7f`,
64 → `80 01`.

### 2.3 f64

The 8 bytes of the double, least significant byte first (1.5 →
`00 00 00 00 00 00 f8 3f`).

- NaN and ±infinity MUST NOT be written; a decoder rejects them (`value`).
- Negative zero MUST be written as positive zero; a decoder rejects negative
  zero (`canonical`).

### 2.4 Text

A string is `varint` byte length followed by that many bytes of UTF-8.

- The bytes MUST be well-formed UTF-8 (no overlong forms, no encoded
  surrogates, nothing above U+10FFFF). A decoder rejects anything else
  (`utf8`).
- No normalisation, in either direction: the code points written are the
  code points read. A leading U+FEFF is text, not a byte order mark, and is
  kept. U+0000 is allowed.
- A string that contains an unpaired UTF-16 surrogate (possible in
  JavaScript, not in Swift) is written with U+FFFD in its place.

### 2.5 CRC-32

The CRC-32 of zlib, gzip and PNG: polynomial 0xEDB88320 (reflected), initial
value 0xFFFFFFFF, final XOR 0xFFFFFFFF. CRC-32 of the ASCII bytes
`123456789` is 0xCBF43926; of no bytes, 0.

## 3. Ids

An **item id** and a **device id** are 8 bytes each. In models, JSON and
logs they are written as 16 lower-case hex characters, first byte first.

- Comparing two ids means comparing their bytes as unsigned numbers, first
  byte first. That is the same as comparing the hex strings.
- New ids are 8 bytes from the platform's cryptographic random source
  (`crypto.getRandomValues`, `SecRandomCopyBytes`).
- An item id has to be unique within its board (and within one content
  message). Pasting a sticker or a clipboard copy gives every item a new id.
- A device id belongs to one signed-in account on one installation: it is
  made at sign-in, kept with that account's local copy, and removed with it
  at sign-out, so two accounts on one device never stamp with the same id
  and nothing device-identifying outlives the account on the device. (Two
  tabs open at once take different ids.) It appears only in stamps.

### 3.1 Relation to the uuids in SQL

Nothing in a board body is a uuid. The uuids of the backend
(`library_nodes.id` = `boards.id`, `board_patches.patch_id`, `stickers.id`,
the account id) identify rows and never appear inside a body; item and
device ids never appear in SQL. A board body does not contain its own board
id: the same bytes are valid on any board.

### 3.2 Ids from before this format

Boards stored by the web app before this format (IndexedDB, behaviour spec
§16) use 36-character UUID strings for item ids and device ids. They are
mapped with `idFromLegacy(old)`:

1. If `old` is already 16 characters `0-9a-f`: unchanged.
2. If `old` is a UUID (`8-4-4-4-12` hex digits, any case, any version): take
   its 16 bytes `u[0…15]`; the result is `u[i] XOR u[i + 8]` for i = 0 … 7.
   Example: `00112233-4455-4677-8899-aabbccddeeff` → `888888888888a888`.
3. Otherwise: FNV-1a 64 of the UTF-8 bytes of `old` (offset basis
   0xcbf29ce484222325, prime 0x100000001b3, arithmetic modulo 2^64), written
   big-endian. Examples: the empty string → `cbf29ce484222325`, `a` →
   `af63dc4c8601ec8c`.

The mapping is a pure function, so two devices that import the same old
board independently produce the same ids and their copies merge instead of
doubling. Vectors: `primitives.json` → `idFromLegacy`.

## 4. Coordinates and precision

### 4.1 The grid

A stroke stores its coordinates as integers ("quanta") on a square grid
whose step is `2^−precision` board units. `precision` is an integer,
−16 ≤ precision ≤ 24, and is part of the stroke.

```
scale(p)      = 2^p as a double (exact)
quantize(x,p) = v = x × scale(p)                 (one IEEE multiplication)
                if v is NaN:      0
                if v ≥  2^50:     2^50
                if v ≤ −2^50:    −2^50
                otherwise:        floor(v + 0.5)  (one IEEE addition, then floor)
value(q,p)    = q / scale(p)                     (exact)
```

- Every step is plain IEEE-754 double arithmetic in round-to-nearest-even
  mode; implementations MUST compute exactly the expression given.
  `scale(p)` MUST be exact (a table, `scalbn`, or repeated doubling — not a
  general `pow`).
- Ties go **up**: 0.5 → 1, −0.5 → 0, −1.5 → −1, 2.5 → 3. This is not
  "round half away from zero" (`Math.round` in some languages, `rounded()`
  in Swift) and not banker's rounding.
- Because `v + 0.5` is itself rounded to a double, the largest double below
  0.5 (0.49999999999999994) quantizes to 1 at precision 0. That is the
  specified result.
- The result is never negative zero.
- A quantum is an integer with |q| ≤ 2^50 (1125899906842624).
- `value(quantize(x, p), p)` is on the grid, and quantizing it again gives
  the same quantum. This is what makes re-encoding stable.

### 4.2 Choosing the precision of a new stroke

When a stroke is drawn, its precision comes from the zoom it is drawn at, so
that one grid step is at most 1/8 of a screen pixel at that zoom:

```
precisionForZoom(zoom) = the smallest integer e, −16 ≤ e ≤ 24, with 2^e ≥ 8 × zoom
                         (24 if there is none; 3 if zoom is not a positive finite number)
```

| Zoom | Precision | Step (board units) |
|---|---|---|
| 0.001 (minimum) | −6 | 64 |
| 0.125 | 0 | 1 |
| 1 | 3 | 1/8 |
| 1.6 | 4 | 1/16 |
| 37.5 | 9 | 1/512 |
| 1024 (maximum) | 13 | 1/8192 |

It is computed by comparing `8 × zoom` with exact powers of two, not with a
logarithm. A stroke drawn at any zoom up to 1024× is stored to within 1/16
of the pixel it was drawn on.

The precision stays with the stroke when it is moved, copied or placed from
a sticker. When a stroke is scaled by a factor `s` < 1, the engine SHOULD
raise its precision by the smallest `k` with `2^k ≥ 1/s` (capped at 24), so
the shrunken stroke keeps its detail.

### 4.3 The precision a stroke is written with

The encoder writes a stroke with:

```
asked    = stroke.precision, if it is an integer: clamped to −16 … 24
           inferPrecision(stroke), if the stroke has none (§4.4)
           3, if it is present but not an integer
maxAbs   = the largest |n| over every number in the geometry
           (point coordinates, corners, and side, r, w, h; NaN is skipped)
written  = asked, lowered one at a time while written > −16 and
           maxAbs × 2^written > 2^50
```

So a stroke very far from the origin gets a coarser grid instead of
saturating, and only a coordinate beyond 2^66 saturates at all. The written
precision is the one the decoder returns in `stroke.precision`.

### 4.4 Strokes without a precision

Boards from before this format have no precision. `inferPrecision(stroke)`
gives one from the geometry:

```
freehand:  gap    = the smallest value > 0 of max(|x[i] − x[i−1]|, |y[i] − y[i−1]|)
                    over neighbouring points
           target = gap / 8,   or width / 8 when there is no such gap
otherwise: extent = line:          max(|to.x − from.x|, |to.y − from.y|)
                    square:        side
                    circle:        2 × r
                    triangle:      max(w, h)
                    rightTriangle: max(|x1 − x0|, |y1 − y0|)
                    polygon:       max(maxX − minX, maxY − minY) over its points
           target = extent / 2048,   or width / 2048 when extent is not > 0
result:    3 when target is not a positive finite number; otherwise the
           smallest integer e, −16 ≤ e ≤ 24, with target × 2^e ≥ 1 (24 if none)
```

(The engine keeps freehand points at least 0.75 screen px apart, so the
smallest gap recovers the zoom the stroke was drawn at.) Vectors:
`primitives.json` → `inferPrecision`, `strokePrecision`.

### 4.5 What is and is not quantized

Only stroke geometry is on a grid. Text boxes and images store their
position, size, font size and order as full doubles (§6.2, §6.3): they are
few, and an image's `order` has to survive repeated halving exactly.

## 5. Colour, opacity and width

### 5.1 Colour

In the model a colour is a hex string: `#rgb`, `#rgba`, `#rrggbb` or
`#rrggbbaa`, any letter case. (`#rgb` means `#rrggbb` with each digit
doubled; a missing alpha is `ff`.) Anything else cannot be encoded.

On the wire a colour is one byte, or five:

| First byte | Meaning |
|---|---|
| 0 … 14 | the palette colour with that index (below) |
| 255 | followed by 4 bytes: red, green, blue, alpha |
| 15 … 254 | invalid (`value`) |

| Index | Colour | Index | Colour | Index | Colour |
|---|---|---|---|---|---|
| 0 | `#ffffff` | 5 | `#66bfbf` | 10 | `#7ac943` |
| 1 | `#333B61` | 6 | `#e4572e` | 11 | `#7b2cbf` |
| 2 | `#FFDE59` | 7 | `#ff8a4c` | 12 | `#d946ef` |
| 3 | `#F7B5A6` | 8 | `#f5c542` | 13 | `#2563eb` |
| 4 | `#00a6a6` | 9 | `#2e7d32` | 14 | `#64748b` |

- The table is `ink.palette` of `spec/tokens.json` as it was when version 1
  was defined, in that order. It is **frozen** for version 1: a colour added
  to the app's palette later is written as RGBA. (The codec's tests fail if
  the token palette and this table drift apart, so the choice is made on
  purpose.)
- A colour whose red, green and blue equal a palette entry and whose alpha
  is 255 MUST be written as the palette index. A decoder rejects the 5-byte
  form of a palette colour (`canonical`).
- Decoding gives the **canonical spelling**: for a palette index, the string
  in the table exactly as spelled there (some are upper case; the engine
  compares colours as strings); otherwise `#rrggbb` in lower case when alpha
  is 255, else `#rrggbbaa` in lower case.

### 5.2 Opacity

One byte, 0 … 200: opacity in steps of 1/200.

```
byte    = v = opacity × 200;  0 if v is NaN or v ≤ 0;  200 if v ≥ 200;  otherwise floor(v + 0.5)
opacity = byte / 200
```

The engine's opacities (5% … 100% in 5% steps) are exact: 0.05 ↔ 10,
1 ↔ 200. A byte above 200 is invalid (`value`).

### 5.3 Stroke width

```
n = width × 64
if n is an integer and 1 ≤ n ≤ 2^32:   varint(n)
otherwise:                              varint(0), f64(width)
```

- The width MUST be finite and > 0.
- The compact form MUST be used whenever it applies. A decoder rejects the
  float form when the float has a compact form (`canonical`), a float that
  is not > 0 (`value`), and a compact value above 2^32 (`value`).
- Reading: `n / 64`, or the float. Either way the width is exact.

Brush sizes (1 … 600 in steps of 0.5) take 1–3 bytes; 1.5 → `60`.

## 6. Items

An item is written as

```
kind     varint     1 stroke, 2 text box, 3 image, 4 background, 5 comment; 0 is invalid; 6 … 2^32 − 1: §12
length   varint     number of payload bytes
payload  bytes(length)
```

A decoder parses the payload of kinds 1–5 as below. Bytes left in the
payload after the last field are the item's **extra** bytes (§12). Running
out of payload inside a field is an error (`truncated`).

### 6.1 Stroke (kind 1)

| Field | Encoding | Notes |
|---|---|---|
| `flags` | u8 | bits 0–2: geometry kind (0 freehand, 1 line, 2 square, 3 circle, 4 triangle, 5 rightTriangle, 6 polygon; 7 invalid). Bit 3: brush (0 pen, 1 highlighter). Bit 4: has a fill. Bits 5–7 MUST be 0. |
| `color` | colour | §5.1 |
| `fill` | colour | only when flag bit 4 is set |
| `opacity` | u8 | §5.2 |
| `width` | width | §5.3 |
| `precision` | zigzag | −16 … 24 (§4.3) |
| geometry | below | every coordinate quantized with `precision` |

Brush bit 3 meant **neon** before launch (2026-12-03). The Neon brush was
removed and the bit now means highlighter; the bytes are unchanged, so a
stroke written as neon before launch reads as a highlighter stroke. No
version change: there were no users.

With `q(x) = quantize(x, precision)` and
`size(x) = max(1, q(x))`:

| Geometry | Fields, in order |
|---|---|
| freehand, polygon | `varint` point count (freehand ≥ 1, polygon ≥ 3), then for each point `zigzag(q(x) − px)`, `zigzag(q(y) − py)`, where (px, py) is the previous point's quanta, and (0, 0) for the first point |
| line | `zigzag(q(from.x))`, `zigzag(q(from.y))`, `zigzag(q(to.x) − q(from.x))`, `zigzag(q(to.y) − q(from.y))` |
| square | `zigzag(q(x))`, `zigzag(q(y))`, `varint(size(side))` |
| circle | `zigzag(q(cx))`, `zigzag(q(cy))`, `varint(size(r))` |
| triangle | `zigzag(q(x))`, `zigzag(q(y))`, `varint(size(w))`, `varint(size(h))` |
| rightTriangle | `zigzag(q(x0))`, `zigzag(q(y0))`, `zigzag(q(x1) − q(x0))`, `zigzag(q(y1) − q(y0))` |

- Points are stored one for one: none is dropped or merged, even when two
  land on the same grid position.
- A size (side, r, w, h) is at least one grid step, so a shape never
  collapses to nothing.
- Decoding adds each difference to the running quanta. Every resulting
  quantum (and every size) MUST be within ±2^50 (sizes: 1 … 2^50), else
  `value`. Each coordinate is then `value(quantum, precision)`.
- A decoder checks `point count × 2 ≤ bytes left in the payload` before
  reading points (`truncated`).

### 6.2 Text box (kind 2)

| Field | Encoding |
|---|---|
| `color` | colour |
| `x`, `y`, `width`, `height`, `fontSize` | f64 each, in this order |
| `text` | varint byte length, UTF-8 (§2.4) |

### 6.3 Image (kind 3)

| Field | Encoding | Notes |
|---|---|---|
| `layer` | u8 | 0 behind the ink, 1 in front; others invalid |
| `file.format` | u8 | 0 JPEG, 1 PNG; others invalid |
| `file.hash` | bytes(32) | |
| `file.width`, `file.height` | varint each | 1 … 2^32 − 1 |
| `x`, `y`, `width`, `height`, `order` | f64 each, in this order | |

### 6.4 Background (kind 4)

Added on 2026-12-03 (issue #13), within version 1 as a new item kind
(§12). The item's id MUST be `6261636b67726f75`; a kind-4 item with any
other id is `value`.

| Field | Encoding | Notes |
|---|---|---|
| `flags` | u8 | bit 0: `grid` (the pattern is shown). Bit 1: `major`. Bit 2: `margin`. Bits 3–7 MUST be 0. |
| `pattern` | u8 | 0 square, 1 dot, 2 lined, 3 graph, 4 isometric; others invalid |
| `color` | colour | §5.1; alpha MUST be 255 (a translucent colour is `value`) |
| `spacing` | u8 | 0 small, 1 medium, 2 large; others invalid |
| `lineOpacity` | u8 | §5.2 |

The default background is the payload `03 00 ff000000ff 01 10`. The apps
write no background record for a board that has never left the default, so
such a board's bytes are the same as before backgrounds existed.

Merging: the background is one record, last writer wins as a whole (§9.1);
two devices changing different fields at once keep only the later change.
The apps never delete it: a board state without one (an undo step from
before it was set, a cleared board) writes the default back as a change. A
tombstone for its id is still valid and means the default.

### 6.5 Comment (kind 5)

Added on 2026-12-04 (collaboration.md §7.6, issue #11), within version 1 as
a new item kind (§12): a reader from before keeps comments as opaque items.
Every comment of a thread is its own item: the root carries the pin's
anchor, each reply names its root. The model:

| Field | Type | Notes |
|---|---|---|
| `id` | id | §3 |
| `anchor` | `{x, y}` or null | the pinned board point; set on a root, null on a reply |
| `root` | id or null | the root's id on a reply; null on a root |
| `author` | uuid (36 lower-case characters) or `""` | the writer's per-board author token (collaboration.md §7.6.2), never an account id; `""` for none |
| `at` | integer 0 … 2^53 − 1 | ms since the Unix epoch, when it was first written |
| `text` | string | plain text |
| `edited` | boolean | the text was changed after posting |
| `resolved` | boolean | the thread is resolved; always false on a reply |

| Field | Encoding | Notes |
|---|---|---|
| `flags` | u8 | bit 0: root (an anchor follows; else a root id). Bit 1: `resolved` (MUST be 0 on a reply). Bit 2: `edited`. Bits 3–7 MUST be 0. |
| `author` | bytes(16) | the token's 16 bytes in their written order; all zero for `""` |
| `at` | varint | |
| `x`, `y` | f64 each | root only; finite |
| `root` | bytes(8) | reply only: the root's id |
| `text` | varint byte length, UTF-8 (§2.4) | |

Rules: a reply naming its own id as `root` is `value`. Whether the root
exists, is live and is a root is not the codec's business (the apps hide
such orphans). Comments are not content: content (§8.2) never holds one,
like a background (decoding one is `value`, encoding one `model`).

*Example:* a root by account `0b7c4f8e-0000-4000-8000-000000000001` at
`at` = 1733312000123, anchored at (10, −2.5), text "hé", neither resolved
nor edited, is the item `05 2b` (kind 5, 43 payload bytes) and the payload
`01`, `0b7c4f8e000040008000000000000001`, `fb e0 c8 8b b9 32` (the varint
of 1733312000123), `0000000000002440` (10), `00000000000004c0` (−2.5),
`03 68 c3 a9` ("hé").

## 7. Messages

A message is a header followed by the body.

| Offset | Size | Field | Value |
|---|---|---|---|
| 0 | 3 | magic | `41 43 42` ("ACB") |
| 3 | 1 | version | `01` |
| 4 | 1 | kind | 1 snapshot, 2 patch, 3 content |
| 5 | 1 | flags | bit 0: the body is DEFLATE-compressed. Bits 1–7 MUST be 0. |
| 6 | 1–5 | bodyLength | varint: length of the body **uncompressed**, at most 2^28 |
| … | 4 | crc32 | u32: CRC-32 (§2.5) of the **uncompressed** body |
| … | | body | see below |

### 7.1 Canonical form

Flags = 0, and the body follows as it is: exactly `bodyLength` bytes, and
the message ends there.

The canonical form of a model is unique: §8 fixes the order of everything,
and no field has two encodings. **Two codecs conform to each other when
they produce the same canonical bytes for the same model.** Test vectors
store canonical bytes. The canonical form is itself a valid message and MAY
be stored or sent as it is.

### 7.2 DEFLATE form

Flags = 1, and after the header comes one raw DEFLATE stream (RFC 1951; no
zlib or gzip wrapper) that inflates to the body. `bodyLength` and `crc32`
are the same as in the canonical form — they describe the uncompressed
body — so converting between the forms never touches the body.

- The compressed bytes are **not** specified: `CompressionStream
  ("deflate-raw")` in a browser and Apple's Compression framework
  (`COMPRESSION_ZLIB`) give different streams for the same input, and both
  are valid. Never compare compressed bytes.
- A reader inflates at most `bodyLength` bytes. A stream that is damaged,
  ends early, gives fewer or more bytes than `bodyLength`, or is followed by
  further bytes is an error (`inflate`).
- A writer SHOULD use the DEFLATE form when it is smaller than the canonical
  form and the canonical form otherwise (a patch of one or two items is
  often not worth compressing). A writer that cannot wait for a compressor
  (the page is closing) MAY always write the canonical form.

## 8. Bodies

### 8.1 Snapshot and patch

Both hold a record set (§1.2) and have the same layout; only the kind byte
in the header differs.

```
deviceCount     varint
devices         deviceCount × id
recordCount     varint
records         recordCount × record
tombstoneCount  varint
tombstones      tombstoneCount × tombstone
```

**Device table.** Every device id used by a record (`op`, `p`) or a
tombstone (`p`) in this message, each once, in ascending order (§3). No
other entries. Stamps refer to devices by their index in this table.

**Record**

| Field | Encoding | Notes |
|---|---|---|
| `id` | id | |
| `ocDelta` | varint | `oc` minus the `oc` of the previous record (0 for the first: its `oc` itself) |
| `op` | varint | device table index |
| `cDelta` | varint | `c − oc` |
| `p` | varint | device table index |
| item | kind, length, payload | §6 |

Records are sorted by ascending `(oc, op, id)` (`op` and `id` as bytes,
§3). This is the paint order (§1.3).

**Tombstone**

| Field | Encoding | Notes |
|---|---|---|
| `cDelta` | varint | `c` minus the `c` of the previous tombstone (0 for the first) |
| `p` | varint | device table index |
| `id` | id | |

Tombstones are sorted by ascending `(c, p, id)`.

No id appears twice in a message, counting records and tombstones together.
An empty record set is the body `00 00 00`.

### 8.2 Content

```
itemCount  varint
items      itemCount × ( id, kind, length, payload )
```

Items are in the order given by the writer and keep it. The apps write a
sticker as its strokes, then its text boxes, then its images, each list in
the engine's order, which is their paint order. No id appears twice.
Content never holds a background: decoding one is `value`, and encoding one
is refused (`model`).

### 8.3 Worked examples

A snapshot with a white pen dot at (1.5, −2), a text box "hé" and a PNG
image, written by devices `…a1` and `…b2`, plus one tombstone (the model is
in `web/src/app/_lib/codec/codec.test.ts`, "a snapshot, byte by byte"):

```
41 43 42                    "ACB"
01                          version 1
01                          snapshot
00                          canonical form
cb 01                       body length 203
6b b5 dc 4c                 CRC-32 0x4cdcb56b
02                          2 devices
  00 00 00 00 00 00 00 a1
  00 00 00 00 00 00 00 b2
03                          3 records
  11 11 11 11 11 11 11 11   id
  01 00 00 00               oc 0+1 = 1, op = device 0, c = oc+0, p = device 0
  01 08                     stroke, 8 bytes
    00                        freehand, pen, no fill
    00                        palette 0 (#ffffff)
    c8                        opacity 200/200
    60                        width 96/64 = 1.5
    06                        precision 3
    01 18 1f                  1 point: quanta (12, −16) → zigzag 24, 31
  22 22 22 22 22 22 22 22   id
  01 00 00 00               oc 1+1 = 2, op 0, c = oc, p 0
  02 2d                     text box, 45 bytes
    01                        palette 1 (#333B61)
    00 00 00 00 00 00 e0 3f   x = 0.5
    00 00 00 00 00 00 f0 bf   y = −1
    00 00 00 00 00 40 70 40   width = 260
    00 00 00 00 00 00 54 40   height = 80
    00 00 00 00 00 00 32 40   fontSize = 18
    03 68 c3 a9               3 bytes: "hé"
  33 33 33 33 33 33 33 33   id
  01 01 06 00               oc 2+1 = 3, op = device 1, c = 3+6 = 9, p = device 0
  03 4e                     image, 78 bytes
    01 01                     in front, PNG
    ab × 32                   hash
    c8 01 ac 02               200 × 300 px
    … 5 × f64                 x 4, y 8, width 20, height 30, order 1.5
01                          1 tombstone
  ac 02 01                  c 0+300, p = device 1
  44 44 44 44 44 44 44 44   id
```

A patch with one highlighter stroke, colour `#ff0066`, fill `#FFDE59`, opacity
0.5, width 12, precision 3, points (10.03, −4.96), (10.9, −4.1),
(12.0625, −3.0625); created by `…a1` at clock 5, last written by `…b2` at
clock 7:

```
41 43 42 01 02 00 34 96 a9 ba b0
02 00 00 00 00 00 00 00 a1 00 00 00 00 00 00 00 b2
01
  11 11 11 11 11 11 11 11  05 00 02 01
  01 13
    18                      freehand | highlighter | has a fill
    ff ff 00 66 ff          RGBA
    02                      fill: palette 2
    64                      opacity 100/200
    80 06                   width 768/64
    06                      precision 3
    03                      3 points; quanta (80, −40), (87, −33), (97, −24):
    a0 01 4f                  +80, −40
    0e 0e                     +7, +7
    14 12                     +10, +9
00
```

(12.0625 × 8 = 96.5 is a tie and goes up to 97; −3.0625 × 8 = −24.5 is a
tie and goes up to −24.)

## 9. Merging and compaction

This is how the apps use the format (docs/PLAN.md §5); the codec's
`mergeRecords` / `mergeAll` implement it.

Several accounts may now write one board (a shared board,
[collaboration.md](collaboration.md)). Nothing here changes for that: every
device, whichever account it belongs to, has its own device id `p`, and
merging never looks at accounts. Who wrote a patch is recorded beside it
(`board_patches.author_id`), not in the format.

### 9.1 Last writer wins, per item

The state of a board is a map from item id to one record or tombstone. To
take in a record or tombstone `r` for id `i`:

```
if the map has nothing for i:            map[i] = r
else if newer(r, map[i]):                map[i] = r
else:                                    keep map[i]

newer(a, b) = a.c > b.c, or a.c = b.c and a.p > b.p     (p compared as bytes)
```

A record replaces a tombstone and a tombstone replaces a record by the same
rule. With equal `(c, p)` nothing changes. The result does not depend on
the order in which things are taken in, and taking the same thing in twice
changes nothing.

**Opening a board** = start from the snapshot's records and tombstones (or
nothing), then take in every patch after it. `board_patches.seq` only says
which patches have been seen; it plays no part in who wins.

### 9.2 Writing

A device keeps a Lamport clock per board: at least the largest `c` and `oc`
it has seen on that board. For each item a save changes it adds 1 to the
clock and:

| Change | Written to the patch |
|---|---|
| new item | record with `oc = c = clock`, `op = p = this device` |
| changed item | record with the item's `oc`, `op` unchanged, `c = clock`, `p = this device`, and the item's **extra** bytes unchanged (§12) |
| deleted item | tombstone with `c = clock`, `p = this device` |
| deleted item brought back (undo) | record as for a changed item |

### 9.3 Compaction

A new snapshot is the whole map: `mergeAll(old snapshot, patches up to
p_seq)`, encoded. Because the canonical form is unique, two devices that
compact the same patches write the same bytes.

**A snapshot keeps every tombstone.** A device that was offline may still
send a change to an item that was deleted in the meantime; the tombstone's
newer stamp is what makes that change lose. A tombstone costs about 10
bytes. Version 1 defines no way to drop them; see §12.

Stamps survive compaction unchanged — a record in a snapshot is the same
bytes it would be in a patch — so a patch that is applied again on top of a
snapshot that already contains it (a retry after a compaction,
supabase/README.md `append_patch`) changes nothing.

### 9.4 Stickers

A sticker body is content (§8.2): no stamps, since a sticker is replaced as
a whole (`stickers.updated_at`). `stickers.file_hashes` is the list of
`file.hash` values of its images.

## 10. Decoding and errors

A decoder either returns a model or fails with exactly one of the errors
below. It MUST NOT crash, hang, or allocate memory in proportion to a count
it has not checked against the bytes that are left. It MUST NOT return part
of a message.

| Error | When |
|---|---|
| `magic` | fewer than 3 bytes, or the first three are not `41 43 42` |
| `version` | the version byte is not 1 |
| `kind` | the message kind is not 1, 2 or 3 — or (API) not the kind the caller asked for |
| `flags` | a header flag bit other than bit 0 is set |
| `too-large` | `bodyLength` > 2^28 |
| `truncated` | the input ends inside a field; a canonical-form body shorter than `bodyLength`; a count or length that cannot fit in the bytes left |
| `trailing` | bytes after the body in canonical form; bytes after the last tombstone or item inside the body |
| `inflate` | DEFLATE form: the stream is invalid, ends early, does not give exactly `bodyLength` bytes, or is followed by more bytes |
| `checksum` | the uncompressed body does not have the CRC-32 in the header |
| `utf8` | a text is not well-formed UTF-8 |
| `value` | a field holds something the format does not allow: a varint over 2^53 − 1 or longer than 8 bytes, a reserved bit or enumeration value, an index outside the device table, a clock over 2^53 − 1, an id used twice, a non-finite float, a quantum or size out of range, a point count below the minimum, a non-positive width, an opacity over 200, a precision outside −16 … 24, a background (kind 4) with another id, a translucent background colour, a background in content, a comment (kind 5) with a reserved flag bit, a resolved reply or a reply naming itself as its root, or a comment in content |
| `canonical` | the message can be read but is not the canonical encoding: a varint not in shortest form, a list out of order, an unused or repeated device, a palette colour as RGBA, a compact width as a float, negative zero |

### 10.1 Order of checks

The first failing check decides the error.

1. Magic. Then the header fields in order: version, kind, flags,
   `bodyLength` (varint rules, then the 2^28 limit), `crc32`; the input
   ending anywhere in here is `truncated`.
2. Canonical form: fewer than `bodyLength` bytes left → `truncated`; more →
   `trailing`. DEFLATE form: inflate → `inflate`.
3. CRC-32 of the body → `checksum`.
4. The body, field by field in the order of §8, each item's payload field by
   field in the order of §6. For a count, first the count's own varint
   rules, then `count × m > bytes left` → `truncated`, with `m` = 8 for
   devices, 14 for records, 10 for tombstones, 10 for content items and 2
   for points. For an item `length`: `length > bytes left` → `truncated`.
5. Within a record: `id`, `ocDelta` (clock limit), `op` (index), `cDelta`
   (clock limit), `p` (index), then the order check against the previous
   record, then the item, then "id used twice". Within a tombstone:
   `cDelta`, `p`, `id`, order check, "id used twice".
6. After the last tombstone or item: bytes left → `trailing`.
7. Record sets only: a device table entry that nothing referred to →
   `canonical`.

Order checks: the device table is strictly ascending; records are strictly
ascending in `(oc, op, id)`; tombstones in `(c, p, id)`.

The vectors in `malformed.json` each contain exactly one defect, so a
decoder that checks in a slightly different order still passes them; the
order above is what to follow when in doubt.

### 10.2 Encoding errors

An encoder refuses a model it cannot write (the reference codec throws
`model`): an id that is not 8 bytes, a colour that is not a hex colour, a
width that is not finite and > 0, a non-finite number in a text box or
image, a clock that is not an integer 0 … 2^53 − 1 or `c < oc`, a freehand
stroke with no points or a polygon with fewer than 3, an id used twice, an
image without a 32-byte hash or with a pixel size outside 1 … 2^32 − 1, a
background with another id, a translucent colour, an unknown pattern or
spacing, or non-boolean flags, a background in content, a comment
without a finite anchor on a root, with an anchor or `resolved` on a reply,
naming itself as its root, with an author that is not a lower-case uuid or
`""`, or with `at` outside 0 … 2^53 − 1, a comment in content, and an
opaque item of kind 5 or lower.

Stroke coordinates never make encoding fail: NaN becomes 0 and anything
beyond the grid saturates (§4.1); opacity is clamped (§5.2); a precision
out of range is clamped (§4.3).

## 11. Limits

| What | Limit |
|---|---|
| Body, uncompressed | 2^28 bytes (256 MiB) |
| Any varint | 2^53 − 1, at most 8 bytes |
| Clock (`oc`, `c`) | 2^53 − 1 |
| Quantum | ±2^50 |
| Precision | −16 … 24 |
| Item kind | 1 … 2^32 − 1 |
| Image pixel size | 1 … 2^32 − 1 each way |
| Compact stroke width | `width × 64` ≤ 2^32 (wider strokes use the float form) |
| Devices, records, tombstones, points, text length | bounded only by the body |

The backend adds its own: 16 MiB per patch, 256 MiB per snapshot, as stored
(supabase/README.md).

## 12. Versions and forward compatibility

The version byte changes only for a change an old reader cannot survive. A
reader rejects any other version (`version`); the apps then tell the user to
update and leave the board alone.

Within version 1, the format can grow in two ways that an older reader
handles without losing anything:

1. **New item kinds** (kind ≥ 6; kind 4, the background, and kind 5,
   comments, were added this way, §6.4, §6.5). A reader that does not know a kind keeps
   the item as an **opaque item**: its kind number and payload bytes, with
   its id and stamps. It does not draw it, but it merges it like any other
   record (§9.1), writes it back byte for byte in snapshots, and can delete
   it (a tombstone needs only the id).
2. **New fields at the end of an item's payload.** A reader keeps the bytes
   after the last field it knows as the item's **extra** bytes and writes
   them back after the fields it knows. When it changes such an item it
   keeps the extra bytes as they were. (A new field must therefore still
   make sense after an older app has changed the fields before it.)

A reader from before backgrounds keeps a background record as an opaque
item and shows the default background; it writes the record back
unchanged, so the newer app's choice is not lost.

So the rule is **preserve, never refuse and never drop**: an older app keeps
working on a board that a newer app has added to, and nothing the newer app
wrote is destroyed.

Everything else is strict in version 1 and needs a new version byte (or a
new item kind) to change: header flags, reserved stroke flag bits, the
enumerations (geometry kind 7, layer, image format, palette indices
15–254), and bytes after the end of a body. In particular the palette table
is frozen (§5.1), and tombstones cannot be dropped: a later version may add
a rule for expiring them.

A version-1 writer writes no extra bytes and no opaque items of its own.

## 13. Sizes

Informative. Measured on `fixtures/boards/handwriting-page.json`: 1,311
strokes, 51,051 points, drawn at 100% zoom.

| Form | Bytes | Per point |
|---|---|---|
| Today's JSON | 2,530,560 | 49.6 |
| Today's JSON, gzip | 931,577 | 18.2 |
| Canonical form | 131,381 | 2.57 |
| DEFLATE form (zlib level 6) | 76,949 | 1.51 |

A freehand point is two one-byte differences while the pen moves less than
8 px between samples (64 grid steps at 1/8 px); a stroke costs about 22
bytes on top (id 8, stamps 4, kind and length 2–3, style 5, point count,
first point). `fixtures/codec/boards/index.json` has the figures for every
sample board.

## 14. Test vectors and conformance

`fixtures/codec/` (described in fixtures/README.md):

| File | Checks |
|---|---|
| `primitives.json` | varint, zigzag, quantization (ties, negatives, huge values, NaN), precision from zoom, opacity, width, colours, CRC-32, legacy ids, inferred precision |
| `items.json` | every kind of item, the background included: model → `kind, length, payload` → model |
| `messages.json` | whole snapshots, patches and content; messages in DEFLATE form |
| `merge.json` | snapshot + patches → merged snapshot (§9) |
| `malformed.json` | whole messages with one defect each → the error |
| `boards/*.acb`, `*.deflate.acb`, `*.decoded.json` | the sample boards of `fixtures/boards`, encoded |
| `stickers/*` | the sample stickers, as content |

A codec conforms when, for every vector:

1. encoding the model gives the canonical bytes in the vector;
2. decoding the canonical bytes gives the model in the vector (`decoded`),
   and encoding that gives the same bytes again;
3. inflating the DEFLATE form gives the canonical bytes (and compressing
   with the platform's own DEFLATE, then inflating, gives them back);
4. every malformed input fails with the listed error;
5. merging gives the listed snapshot bytes, whatever the order of the
   patches.

## 15. Notes for the Swift port

Informative.

- **Rounding.** Write `floor(x * scale + 0.5)` with `Double`. Not
  `rounded()`, not `lround`, not `Int(x * scale + 0.5)` (that truncates
  towards zero and is wrong for negatives).
- **Powers of two.** `scalbn(1.0, p)` or a table; not `pow(2, p)`.
- **Integers.** Quanta and clocks fit `Int64`; do the range checks (2^50,
  2^53 − 1) explicitly, since Swift traps on overflow where JavaScript just
  loses precision. Decode varints into `UInt64`, at most 8 bytes.
- **Strings.** Decode with a validating UTF-8 initialiser
  (`String(validating:as:)` / `String(decoding:)` after validation), never a
  lossy one. Do not compare or normalise: Swift's `==` treats canonically
  equivalent strings as equal, the format does not; compare `utf8` views in
  tests. Keep a leading U+FEFF.
- **Colours** are strings in the engine and are compared as strings; return
  the palette spelling exactly.
- **Ids.** As lower-case hex strings they sort like their bytes. Storing
  them as a big-endian `UInt64` and formatting on the way out is simpler
  and faster.
- **DEFLATE.** `compression_stream` with `COMPRESSION_ZLIB` is raw DEFLATE.
  Check that the whole input was consumed and that the output is exactly
  `bodyLength` bytes. Its compressed bytes will differ from the browser's;
  only the inflated bytes are compared.
- **JSON vectors.** Doubles that matter bit for bit are given as `bits`
  (big-endian hex of the binary64). Parse the other numbers as `Double`.
