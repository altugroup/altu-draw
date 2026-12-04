# spec/

What Altu Draw does, written once for both apps. Spec and tests change first,
then both apps, in the same pull request (docs/PLAN.md §2).

| File | Holds |
|---|---|
| [rebuild-spec.md](rebuild-spec.md) | The behaviour specification: what you see, what each input does, how it feels. Written for the web rebuild; the wording is web-flavoured but the behaviour is the contract for both apps. |
| [platforms.md](platforms.md) | Which parts of the behaviour spec are shared, web-only or iPad-only, and what each platform builds them with. Read it next to the spec. |
| [conformance.md](conformance.md) | Every spec item with a **Web** and an **iOS** status column, where the web code is, and how it is checked. |
| [parity.md](parity.md) | How the port is checked against the web app: logic vectors, golden renders, and the 364 browser checks with an id each and where they apply. |
| [board-format.md](board-format.md) | The binary board format, version 1: byte layouts, rounding, ordering, merging, errors. Normative for both codecs; the vectors are in `fixtures/codec/`. |
| [collaboration.md](collaboration.md) | Shared boards and folders (Plus, issue #11): roles, people, invites and links, the Shared with me page, the database contract, Plus gating and the sharing pause, the Realtime transport and its throttling, item-scoped undo, presence, ghost strokes, follow mode. Phase 0: not built yet. |
| [tokens.json](tokens.json) | Design tokens: colours, ink palette, brush ranges, radii, sizes, shadows, durations, type. The only place these values are typed. |
| [icons/](icons/) | The lucide SVGs the apps use, pinned to one lucide version in [icons/icons.json](icons/icons.json). |

§16 of the behaviour spec describes the board model; [board-format.md](board-format.md)
is how it is stored. The format's palette table is a frozen copy of
`ink.palette` in `tokens.json`: adding a colour there is fine (it is stored
as RGBA), but reordering or removing one fails the codec's tests, on purpose.

## Tokens and icons are generated into both apps

```sh
pnpm codegen         # regenerate everything below
pnpm codegen:check   # fail if anything generated is stale (use in CI)
```

| From | To |
|---|---|
| `tokens.json` | `web/src/app/tokens.generated.css` (CSS custom properties `--t-*`, used by `globals.css` and every CSS module) |
| `tokens.json` | `web/src/app/_lib/tokens.generated.ts` (ink palette, brush ranges) |
| `tokens.json` | `ios/CanvasEngine/Sources/CanvasEngine/Tokens.generated.swift` (`Tokens.Color.*`, `Tokens.Ink.*`, …) |
| `icons/icons.json` + lucide-static | `spec/icons/*.svg` (unchanged copies of the pinned version) |
| `icons/*.svg` | `ios/Canvas/Resources/Icons.xcassets` (template-rendered SVGs with the app's stroke width) and `ios/Canvas/Generated/Icons.generated.swift` |

To change a colour: edit `tokens.json`, run `pnpm codegen`, commit the result.
`codegen:check` also fails when a web stylesheet types a token colour by hand
instead of using its `var(--t-…)`.

To add an icon: add its lucide name to `icons/icons.json` (kept sorted), run
`pnpm codegen`, and import the same icon from `lucide-react` on the web.

To move to another lucide version: change `version` in `icons/icons.json`,
`lucide-static` in `tools/package.json` and `lucide-react` in
`web/package.json` together, then `pnpm install && pnpm codegen`.

## Token notes

- Colour tokens are `"#rrggbb"`, or `{ "hex": "#rrggbb", "alpha": 0.35 }`.
- `ink.palette` and `ink.quickColours` keep the exact spelling stored in
  boards (some are upper case); do not normalise them.
- `accent.hover`, `accent.hoverLibrary` and `accent.hoverSticker` are three
  nearly identical blues the web app uses today. They are recorded as found;
  unifying them is a design decision, not a codegen one.
- Font sizes are in px at the web's 16 px root (0.82rem = 13.12 px).
