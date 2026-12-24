# tern-ax — Axiom `.ax` preview for Tern

A Tern plugin that opens Axiom's `.ax` design files as a live, native preview: no web view, no screenshots — the design is drawn as Tern view nodes and styled by CSS, so it follows the window's zoom, takes clicks, and restyles with the theme.

[中文说明](README.zh-CN.md)

![A preview beside the terminal](docs/media/light.png)

Pressing `p` lists every node of the design and jumps the preview to it:

![The node picker](docs/media/picker.png)

## What it renders

- **The whole `.ax` node set**: `frame`, `text`, `icon` (Lucide geometry from `icons.json`), `rect`, `ellipse` (with `innerRadius` rings), `path`, `image` (fit/stretch/tile/cover), `overlay` (nine-grid anchors, signed offsets, scrim), `part` (status tag, bubble, banner, action button, mention badge, divider) and `component` (registered components draw as dashed placeholders).
- **Symbols**: `component` nodes that name a document-local `symbols` entry expand in place; `{$param}` text resolves through the instance props, `{$mock}` shows its value, `{$bind}` draws as `{source}`.
- **Tokens**: `$value` strings become CSS custom properties (`--t-<name>`); a `{light, dark}` value swaps under the dark class; a node's `theme` re-declares the other mode's values on its own subtree. Length tokens — `dimension` type or `number` with a px value — scale with the page unit like every other design px (unitless `number` tokens such as weights stay raw), so fit, manual zoom and the overview keep proportions.
- **Paints**: literal colors, token references, `linear`/`radial`/`angular` gradients, image fills (filled as an absolutely placed image layer), per-side `strokeWidth`, `cornerRadius` (number, token, or four-corner array), outer shadows.
- **Text**: size, weight, family, `lineHeight` (`{unit, value}`), letter spacing, alignment and the three `wrap` modes (`nowrap` / `width` / `width-height`).
- **Diagnostics**: structural problems (unsupported format version, unknown node kinds/keys, undeclared tokens, unknown part variants) are collected without blocking; `g` lists them.

## Using it

```sh
tern plugin link /path/to/tern-ax      # keep the folder live while developing
# or: tern plugin install /path/to/tern-ax
```

Open a preview:

- `⌃⌥A`, or the **AX** segment of the status bar's Plugin segments widget → the design panel
  lists the `.ax` designs under the focused pane's folder; pick one to open it, or
- Palette → **Axiom: Open design…** (asks for a path), or
- Palette → **New AX Preview block** (empty state, then open a file), or
- The Files pane's **Open with › AX Preview** for any `*.ax` file.

The last opened design is watched automatically. **Axiom: Watch design…** watches a path
without opening it, and **Axiom: Stop watching the design** clears the watch.

| Key | Does |
| --- | --- |
| `d` | light / dark |
| `[` `]` | previous / next page |
| `o` | all pages at once (contact sheet); click a page to open it |
| `+` `-` | zoom in / out (1.25× steps) |
| `0` | fit the page to the pane's width (also after a resize the window did not report) |
| `1` | 100% |
| `p` | node picker (type to filter, ↑↓, ↵) |
| `g` | diagnostics |
| `?` | key help |
| `r` | reload the file now (a watcher also reloads it) |
| `esc` | close a dialog |

Palette commands (group **Axiom**):

| Command | Does |
| --- | --- |
| Open the design panel | Opens the panel of `.ax` designs under the focused pane's folder (`⌃⌥A`) |
| Open design… | Asks for a `.ax` path and opens a preview beside the focused pane |
| Watch design… | Polls a `.ax` path and opens a preview when it changes |
| Stop watching the design | Clears `ax.watch` |
| Rebuild preview stylesheets | Re-reads every open page's sheet and reinstalls |
| Run module tests | Runs the pure-logic suite in this window and toasts the result |
| Copy the installed stylesheet to tern.kv (debugging) | Stores the CSS the window installed under `ax.debug.sheet` |

The dock's **download** button exports the page you see as a self-contained HTML file
(`<design>.<page>.html`, assets inlined as `data:` URIs) beside the design and opens it in a
browser block.

The block saves its path, page, zoom, theme and overview mode, so a reload or a session restart
reopens the same view. A block watches its file and re-renders when the bytes change.

### Several pages at once

Press `o` (or the dock's **list** button) to switch the block to a contact sheet: every page is
drawn at about 30 Tern cells wide, with its name and design size underneath. Click a page to
open it at full size; `o` returns to the single page, and `[` `]` or the page buttons also leave
the sheet on the page they reach. The sheet keeps the normal renderer, so icons, image fills and
tokens stay in place.

Tern's `tern.canvas` (`cx.canvas`) is **not** used for the overview: canvas views reject `image`
nodes, so icons, screenshots and image fills would disappear. Every page draws from **one
design-wide scope** (`ax-<sha256>-grid`): identical declarations share a class id across pages,
the tokens and the fit ladder are written once, and each page only adds its unit rule (pages
differ in design width). The 71-page `quoin.ax` overview stylesheet is about 0.3 MiB with ~850
rules instead of a scope per page (~4 MiB, ~37k rules), which keeps switching to the overview
fast. Each `ax.open` entry also carries the sheet's revision (`rev`), so the window half only
re-reads a sheet file when its revision changes.

### The design panel

`⌃⌥A`, the **AX** status segment or **Axiom: Open the design panel** opens a panel listing the
`.ax` designs of the focused pane's folder, sorted by path. Axiom workspaces keep their designs in
`<folder>/.pen`, so that folder is listed when it exists (the panel's header names it); a folder
without `.pen` is scanned as a whole. `↑` `↓` move, `↵` or a double-click opens the chosen design
(it goes through the window's `.ax` route, so it also becomes the watched design), `r` rescans. The
design takes over the panel's pane: the panel closes for good (closing the preview does not bring
it back) and the design stays in that pane. A panel already open in the focused pane's tab is
focused instead of opened again; another tab gets its own.

The walk is bounded so the block's init stays inside its budget: at most 8 directory levels,
400 directories and 500 designs; dot-folders and `node_modules`, `target`, `dist`, `build`,
`vendor` are skipped. When a bound cuts the walk short, the panel says so. A folder without
designs shows an empty state; a design outside the folder is opened with **Axiom: Open design…**.

### Watching a design

The last design opened — or the path chosen with **Axiom: Watch design…** — is stored in
the plugin's `watch` file (`<plugin data>/watch`; the older `ax.watch` kv key is migrated on
first read). Every 1.6 s the window half hashes that file and, when it changed and no preview
for the path is open, opens one beside the focused pane without stealing focus. An already
open preview is reloaded by its own block watcher instead. Tern exposes no arbitrary-file
watch API, so this is a poll; designs up to 8 MiB are read. **Axiom: Stop watching the design**
clears the path.

## How it works

```
plugin.toml        manifest: blocks `ax.preview` and `ax.designs`, one stylesheet
host.luau          blocks: state, view, keys, events, file watcher, kv hand-off
window.luau        window half: installs the CSS sheet, watches the design, commands, .ax route
lib/load.luau      read → JSON → validate → expand
lib/validate.luau  lenient structural checks (diagnostics, not failures)
lib/expand.luau    symbol expansion and $param/$mock/$bind resolution
lib/session.luau   preview state: page, zoom ladder, theme, picker, overview
lib/scan.luau      the design panel's bounded walk for .ax files
lib/render.luau    .ax nodes → a render-independent VNode tree with CSS declarations
lib/css.luau       value helpers and the design's stylesheet (tokens, zoom, classes)
lib/tern_out.luau  VNode → Tern view nodes (+ image size probing)
lib/html_out.luau  VNode → standalone HTML (export)
lib/icons.luau     Lucide geometry lookup (icons.json, generated)
tools/gen-icons.mjs  regenerates icons.json from lucide-react
tests/spec.luau    the test suite (run from the palette command)
```

Two details worth knowing:

- **The stylesheet is built by the block and installed by the window.** Tern's plugin
  stylesheets are window-global (`tern.css(name, source)` in a window entry, plus the manifest
  `styles`), so the block cannot install one — and the window's timers have a 50 ms budget, too
  tight for a 2 MiB design. The block renders each page's sheet, writes it to
  `<plugin data>/sheets/<scope>.css`, and the window only reads files and calls `tern.css`.
  Scope names carry the file's hash (`ax-<sha256>-p<page>`), so two open designs never collide
  and no selector needs a nesting prefix.
- **Fit is measured, not estimated.** A page's width is `columns × Tern's cell width`
  (`--ax-s: calc(<cols> * var(--sf-cw))`), and every design px in the sheet is
  `calc(<n> * var(--ax-u))` with `--ax-u = --ax-s / pageWidth`. The whole page therefore scales
  from Tern's own cell metric, exactly, and follows a pane resize without a re-measure. Manual
  zoom is a step ladder (`ax-zm1` … `ax-zm24`, 5 %–400 %) whose 100 % is one design px per CSS
  px.

## Limits

- Text metrics come from Tern's engine and installed fonts; a face the design names (Inter, Geist…) falls back to `system-ui, sans-serif` unless it is installed.
- `tile` image fills are drawn 1:1 (`object-fit: none`) because Tern's image node has no repeat fit.
- Registered components (`components` declared without a `symbols` body) are dashed placeholders with their name and prop keys — the plugin cannot know an app's React components.
- Tern gives plugins no page rasterizer, so **Export** is HTML, not PNG; host it or open it in a browser block.
- `tern.css` sheets do not reach Tern's web tab; there the block shows unstyled frames (the manifest `styles` sheet still applies). The desktop app is the target.
- The design watcher polls the plugin's `watch` file every 1.6 s because Tern has no arbitrary-file watch API; files over 8 MiB are ignored. Set it with **Axiom: Watch design…**, clear it with **Axiom: Stop watching the design**.
- The overview draws every page in one block because canvas views reject `image` nodes. Pages share one scope and the fit ladder is written once, so the 71-page `quoin.ax` case is about 0.3 MiB; a design would need very many distinct class declarations to approach the window's 4 MiB stylesheet read limit.
- The page is a whole number of cells wide, as Tern's grid is: below one cell (a few px) of
  the pane can stay empty at the right. Tern reports a resize only to a focused window; after
  resizing an unfocused window, press `0` (or focus the window) to refit.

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

### Verifying live reload

An open preview reloads a changed `.ax` file without pressing `r`: the host block reads and
hashes the design every 1 s, and the window re-installs the new sheet within 0.5 s. This can be
reproduced end to end in a headless Tern, with no window or daemon:

```sh
mkdir -p /tmp/ax-live
cp tests/fixtures/empty-state.ax /tmp/ax-live/orig.ax
sed 's/暂无订单/已更新订单/g' tests/fixtures/empty-state.ax > /tmp/ax-live/updated.ax
cat > /tmp/ax-live/scenario.txt <<'EOF'
run "cp /tmp/ax-live/orig.ax /tmp/ax-live/design.ax"
palette "Axiom: Open design"
key Enter
wait 200
type "/tmp/ax-live/design.ax"
wait 200
key Enter
wait 500
focus right
plugins expect "暂无订单"
focus left
wait 1200
run "cp /tmp/ax-live/updated.ax /tmp/ax-live/design.ax"
wait 1200
focus right
plugins expect "已更新订单"
wait 600
shot updated
EOF
tern plugin test . /tmp/ax-live/scenario.txt --out /tmp/ax-live/shots
```

`tern plugin test` loads the package itself and runs the scenario in light and dark; both runs
pass when the preview refreshes after the file copy and no `r` key is sent. A shorter `wait`
works once the 1 s + 0.5 s polling window has elapsed. `shot` writes the rendered layout and
PNG to `/tmp/ax-live/shots` for inspection. To check the broken-file path too, copy
`tests/fixtures/broken.ax` over `/tmp/ax-live/design.ax` while the preview is open and expect
`invalid JSON`, then copy `updated.ax` back and expect `已更新订单` again.

Module tests run headless the same way:

```sh
printf 'plugins run plugin.ax.tests\n' > /tmp/ax-live/tests.txt
tern plugin test . /tmp/ax-live/tests.txt
```

Verified at plugin commit `1269f11883` (released in `v0.3.5`) with Tern `1.0.3 (8055aad)`:
module tests reported 149 passed, 0 failed; the live-reload scenario passed in light and dark;
replacing the open design with `broken.ax` showed `invalid JSON` and restoring a valid design
re-rendered its page automatically.

## License

MIT
