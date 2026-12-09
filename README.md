# HarfSaz (حرف‌ساز)

*Harf* (حرف) is a letter; *saz* (ساز) is a maker. HarfSaz is a font maker and
editor written in V on top of [HarfAra](https://github.com/harfara/harfara):
open a font, edit its glyphs, advances, horizontal metrics, names and cmap,
then write a new font back out. One core drives three frontends:

| Frontend | Binary | What it is |
| --- | --- | --- |
| CLI | `harfsaz` | Scriptable edit and export commands |
| Web | `harfsaz-web` | Browser editor: V backend + embedded HTML/JS frontend |
| Desktop | `harfsaz-ui` | ui2 window with glyph stage, inspector and preview |

## Status

Early development, but the whole loop works: open `TTF/OTF/WOFF/WOFF2`,
edit TrueType (`glyf`) outlines point by point, change advances and
horizontal metrics, rename the family, remap codepoints, undo/redo, and
export a valid `TTF` or `WOFF2`.

Known limits, refused with a message rather than silently wrong:

- CFF outlines are read and inspected, not edited.
- Outlines of a variable font are refused: `gvar` deltas no longer match an
  edited point list. Instance the variable font first.
- Composite glyphs open flattened; an edited composite is written back as a
  simple glyph.
- Kerning and OpenType feature editing are not exposed yet. The core can
  rebuild `GSUB`/`GPOS` from FEA, but the document does not carry FEA text.

## Build

HarfAra must be reachable on the module path: a checkout named `harfara` in
`VMODULES`, or installed with `v install harfara`. The desktop frontend also
needs `ui2`.

```sh
v build -o harfsaz cmd/harfsaz
v build -o harfsaz-web cmd/harfsaz-web
v build -o harfsaz-ui cmd/harfsaz-ui
# cross-platform desktop build (ui2's own renderer instead of native controls)
v -d ui2_custom_rendering build -o harfsaz-ui cmd/harfsaz-ui
```

Or run the V build script: `v run build.vsh`.

## CLI

```sh
harfsaz info font.ttf
harfsaz glyphs font.ttf
harfsaz glyph font.ttf 34
harfsaz glyph font.ttf U+0041
harfsaz preview font.ttf "HarfSaz" -o preview.png --size 40
harfsaz validate font.ttf
harfsaz export font.ttf -o out.ttf --advance 1=700 --name 1=MyFont
```

`export` applies any number of edits on the way out:

```
--move gid:index:dx:dy     displace one outline point
--advance gid=value       set one advance width
--name id=text           set a name-table string (1 family, 2 style, ...)
--metric kind=value      set ascender, descender or line_gap
--map cp=gid             map a codepoint (decimal, 0x..., or U+...)
```

## Web

```sh
./harfsaz-web        # http://127.0.0.1:8060, HARFSAZ_PORT to change
```

Open a font, pick a glyph from the grid, drag its points on the stage, toggle
on/off-curve, add or delete points, set the advance, rename the family, map a
codepoint, watch the live preview, and download the result as TTF or WOFF2.
The server keeps documents in memory and binds to localhost only; there are no
accounts and nothing is written to disk unless you export.

### GitHub Pages

The frontend is also deployed to GitHub Pages by CI (`pages` job in
`.github/workflows/ci.yml`). Pages is static hosting: the page itself runs
there, but the font engine is V code that has to run on your machine, so start
`harfsaz-web` locally and the hosted page talks to it over CORS. If the engine
is not reachable, the page says so instead of failing silently.

Running the engine *inside* the browser is not possible yet: V's wasm backend
cannot build HarfAra today (measured: 60 errors, the first being
`os.read_bytes` in the shaping module), so the WASM path is documented rather
than claimed.

## Desktop

`harfsaz-ui` shows the same document state in a ui2 window: open/export via
the native file dialogs, glyph navigation, advance/metric/name editors, and a
live text preview. Native controls are the Windows backend;
`-d ui2_custom_rendering` builds the cross-platform renderer. `--selftest`
validates the VML headlessly and exits.

## Architecture

```
core/            document model, outline editing, undo, build/export, preview
cmd/harfsaz/     CLI frontend
cmd/harfsaz-web/ web server entry
cmd/harfsaz-ui/  desktop entry + embedded VML
web/             HTTP handler, API, embedded static frontend
ui/              ui2 application model
testdata/        corpus fonts used by the tests
```

`core` owns everything; frontends are adapters. The document keeps the
original sfnt tables untouched and layers edits on top. Export reassembles the
font through HarfAra's `font.Builder`: edited tables are rebuilt (`glyf`,
`loca`, `hmtx`, `hhea`, `head`, `maxp`, `name`, `cmap`), every other table is
carried over byte for byte, and the directory checksums plus
`head.checkSumAdjustment` are recomputed.

## Tests

```sh
v test core
```

The suite covers outline operations, open/export round-trips, glyph edits
through undo/redo, advance/name/metric/cmap edits, the variable-font refusal,
and PNG preview rendering.

## Roadmap

- Kerning and FEA feature editing in the document model.
- Build a font from UFO/designspace sources (HarfAra already reads them).
- Variable-font editing with interpolation.
- CFF outline editing.

## License

MIT.
