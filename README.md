# tern-ax — Axiom `.ax` preview for Tern

A Tern plugin that opens Axiom's `.ax` design files as a live, native preview: no web view, no screenshots — the design is drawn as Tern view nodes and styled by CSS, so it follows the window's zoom, takes clicks, and restyles with the theme.

[中文说明](README.zh-CN.md)

![A preview beside the terminal](docs/media/light.png)

Pressing `p` lists every node of the design and jumps the preview to it:

![The node picker](docs/media/picker.png)

## What it renders

- **The whole `.ax` node set**: `frame`, `text`, `icon` (Lucide geometry from `icons.json`), `rect`, `ellipse` (with `innerRadius` rings), `path`, `image` (fit/stretch/tile/cover), `overlay` (nine-grid anchors, signed offsets, scrim), `part` (status tag, bubble, banner, action button, mention badge, divider) and `component` (registered components draw as dashed placeholders).
- **Symbols**: `component` nodes that name a document-local `symbols` entry expand in place; `{$param}` text resolves through the instance props, `{$mock}` shows its value, `{$bind}` draws as `{source}`.
- **Tokens**: `$value` strings become CSS custom properties (`--t-<name>`); a `{light, dark}` value swaps under the dark class; a node's `theme` re-declares the other mode's values on its own subtree.
- **Paints**: literal colors, token references, `linear`/`radial`/`angular` gradients, image fills (filled as an absolutely placed image layer), per-side `strokeWidth`, `cornerRadius` (number, token, or four-corner array), outer shadows.
- **Text**: size, weight, family, `lineHeight` (`{unit, value}`), letter spacing, alignment and the three `wrap` modes (`nowrap` / `width` / `width-height`).
- **Diagnostics**: structural problems (unsupported format version, unknown node kinds/keys, undeclared tokens, unknown part variants) are collected without blocking; `g` lists them.

## Using it

```sh
tern plugin link /path/to/tern-ax      # keep the folder live while developing
# or: tern plugin install /path/to/tern-ax
```

Open a preview:

- Palette → **Axiom: Open design…** (asks for a path), or
- Palette → **New AX Preview block** (empty state, then open a file), or
- The Files pane's **Open with › AX Preview** for any `*.ax` file.

| Key | Does |
| --- | --- |
| `d` | light / dark |
| `[` `]` | previous / next page |
| `+` `-` | zoom in / out (1.25× steps) |
| `0` | fit the page to the pane's width |
| `1` | 100% |
| `p` | node picker (type to filter, ↑↓, ↵) |
| `g` | diagnostics |
| `?` | key help |
| `r` | reload the file now (a watcher also reloads it) |
| `esc` | close a dialog |

Palette commands (group **Axiom**):

| Command | Does |
| --- | --- |
| Open design… | Asks for a `.ax` path and opens a preview beside the focused pane |
| Export the focused preview page as HTML | Writes `<design>.<page>.html` (self-contained, assets inlined as `data:` URIs) and opens it in a browser block |
| Rebuild preview stylesheets | Drops the sheet cache and reinstalls |
| Run module tests | Runs the pure-logic suite in this window and toasts the result |
| Copy the preview stylesheet to tern.kv (debugging) | Stores the installed CSS under `ax.debug.sheet` |

The block saves its path, page, zoom and theme, so a reload or a session restart reopens the same view. A block watches its file and re-renders when the bytes change.

## How it works

```
plugin.toml        manifest: one block `ax.preview`, one stylesheet
host.luau          block: state, view, keys, events, file watcher, kv hand-off
window.luau        window half: installs the CSS sheet, commands, .ax route
lib/load.luau      read → JSON → validate → expand
lib/validate.luau  lenient structural checks (diagnostics, not failures)
lib/expand.luau    symbol expansion and $param/$mock/$bind resolution
lib/session.luau   preview state: page, zoom ladder, theme, picker
lib/render.luau    .ax nodes → a render-independent VNode tree with CSS declarations
lib/css.luau       value helpers and the design's stylesheet (tokens, zoom, classes)
lib/tern_out.luau  VNode → Tern view nodes (+ image size probing)
lib/html_out.luau  VNode → standalone HTML (export)
lib/icons.luau     Lucide geometry lookup (icons.json, generated)
tools/gen-icons.mjs  regenerates icons.json from lucide-react
tests/spec.luau    the test suite (run from the palette command)
```

Two details worth knowing:

- **The CSS lives in the window half.** Tern's plugin stylesheets are window-global (`tern.css(name, source)` in a window entry, plus the manifest `styles`), so the block cannot install one. Both halves rebuild the *same* sheet from the same file — the window as a pure function of `(design, page)` — and every class name carries a hash of the file (`ax-<hash>-cN`), so two open designs never collide and no selector needs a nesting prefix.
- **Zoom is a ladder, not a free number.** To keep the sheet independent of the pane's width, the page root gets one class per step (`ax-z1` … `ax-z24`, 5 %–400 %). "Fit" picks the largest step that fits `cols × 8 px`; after resizing a pane, press `0` to refit.

## Limits

- Text metrics come from Tern's engine and installed fonts; a face the design names (Inter, Geist…) falls back to `system-ui, sans-serif` unless it is installed.
- `tile` image fills are drawn 1:1 (`object-fit: none`) because Tern's image node has no repeat fit.
- Registered components (`components` declared without a `symbols` body) are dashed placeholders with their name and prop keys — the plugin cannot know an app's React components.
- Tern gives plugins no page rasterizer, so **Export** is HTML, not PNG; host it or open it in a browser block.
- `tern.css` sheets do not reach Tern's web tab; there the block shows unstyled frames (the manifest `styles` sheet still applies). The desktop app is the target.
- Fit is an approximation of the pane's CSS width from its column count; a few pixels of margin can remain or be clipped.

## Development

```sh
# type check (tern globals are unknown to plain luau-analyze; that is expected)
luau-analyze ./host.luau ./window.luau lib/*.luau tests/*.luau

# run the suite inside Tern (it reads tests/fixtures through tern.fs)
#   palette → Axiom: Run module tests

# regenerate the icon table after a lucide-react update
node tools/gen-icons.mjs [path/to/lucide-react/dist/esm/icons]

# refresh the Tern plugin types for your editor
tern plugin types .
```

The test fixtures are `tests/fixtures/{empty-state,kitchen-sink,bad-version,broken}.ax`; `empty-state.ax` is a copy of Axiom's own `EmptyState` fixture.

## License

MIT
