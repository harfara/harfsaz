module core

import harfara.layout
import harfara.shape

// Bitmap is a rendered image in row-major RGBA.
pub struct Bitmap {
pub:
	width  int
	height int
	rgba   []u8
}

// Preview is a rendered text sample as a PNG.
pub struct Preview {
pub:
	width  int
	height int
	png    []u8
}

// render_glyph rasterizes one glyph into its advance-wide em box, light ink
// on the editor's dark panel colour.
pub fn (d &Document) render_glyph(gid u16, size_px f64) !Bitmap {
	if gid >= u16(d.num_glyphs) {
		return error('harfsaz: glyph ${gid} is outside 0..${d.num_glyphs}')
	}
	data := d.build()!
	loaded := shape.load_font_bytes(data) or {
		return error('harfsaz: cannot load the edited font: ${err}')
	}
	bm := loaded.rasterize(gid, size_px, 0, 0)
	scale := size_px / f64(d.metrics.units_per_em)
	advance_px := f64(d.advance(gid)) * scale
	pad := 8
	width := int(advance_px) + 2 * pad
	height := int(f64(d.metrics.ascender - d.metrics.descender) * scale) + 2 * pad
	if width <= 0 || height <= 0 {
		return error('harfsaz: glyph ${gid} has an empty box')
	}
	baseline := pad + int(f64(d.metrics.ascender) * scale)
	mut rgba := []u8{len: width * height * 4}
	for i in 0 .. width * height {
		rgba[i * 4] = 0x19
		rgba[i * 4 + 1] = 0x1c
		rgba[i * 4 + 2] = 0x22
		rgba[i * 4 + 3] = 255
	}
	x0 := pad + bm.left
	y0 := baseline - bm.top
	for row in 0 .. bm.height {
		for col in 0 .. bm.width {
			cov := int(bm.ink(col, row))
			if cov == 0 {
				continue
			}
			x := x0 + col
			y := y0 + row
			if x < 0 || y < 0 || x >= width || y >= height {
				continue
			}
			i := (y * width + x) * 4
			rgba[i] = u8((int(rgba[i]) * (255 - cov) + 0xe8 * cov) / 255)
			rgba[i + 1] = u8((int(rgba[i + 1]) * (255 - cov) + 0xea * cov) / 255)
			rgba[i + 2] = u8((int(rgba[i + 2]) * (255 - cov) + 0xee * cov) / 255)
		}
	}
	return Bitmap{
		width:  width
		height: height
		rgba:   rgba
	}
}

// render_glyph_ink rasterizes one glyph tightly around its ink at size_px,
// white ink on a transparent background, for grid thumbnails. A glyph with no
// ink answers a 1x1 transparent bitmap.
pub fn render_glyph_ink(data []u8, gid u16, size_px f64) !Bitmap {
	loaded := shape.load_font_bytes(data) or {
		return error('harfsaz: cannot load the edited font: ${err}')
	}
	bm := loaded.rasterize(gid, size_px, 0, 0)
	if bm.width <= 0 || bm.height <= 0 {
		return Bitmap{
			width:  1
			height: 1
			rgba:   []u8{len: 4, init: 0}
		}
	}
	mut rgba := []u8{len: bm.width * bm.height * 4, init: 0}
	for row in 0 .. bm.height {
		for col in 0 .. bm.width {
			cov := bm.ink(col, row)
			if cov == 0 {
				continue
			}
			i := (row * bm.width + col) * 4
			rgba[i] = 255
			rgba[i + 1] = 255
			rgba[i + 2] = 255
			rgba[i + 3] = cov
		}
	}
	return Bitmap{
		width:  bm.width
		height: bm.height
		rgba:   rgba
	}
}

// render_text_bitmap shapes text with the document's current font and draws it
// on a white background.
pub fn (d &Document) render_text_bitmap(text string, size_px f64, rtl bool) !Bitmap {
	if text == '' {
		return error('harfsaz: preview text is empty')
	}
	data := d.build()!
	loaded := shape.load_font_bytes(data) or {
		return error('harfsaz: cannot load the edited font: ${err}')
	}
	mut fs := shape.new_font_set()
	fs.add(loaded)
	ctx := shape.new_context()
	dir := if rtl { shape.Direction.rtl } else { shape.Direction.ltr }
	line := layout.layout_paragraph(ctx, text.runes(), dir, fs, size_px)
	face := fs.pick(text.runes()[0]) or { return error('harfsaz: no font covers the preview text') }
	pad := int(size_px / 2) + 2
	width := int(line.width + f64(pad * 2)) + 1
	baseline := pad + int(size_px)
	height := baseline + int(size_px / 3) + pad
	if width <= 0 || height <= 0 {
		return error('harfsaz: preview has an empty box')
	}
	mut rgba := []u8{len: width * height * 4, init: 255}
	for g in line.glyphs {
		bm := face.rasterize(g.gid, size_px, 0, 0)
		x0 := pad + int(g.x) + bm.left
		y0 := baseline - bm.top + int(g.y)
		for row in 0 .. bm.height {
			for col in 0 .. bm.width {
				cov := int(bm.ink(col, row))
				if cov == 0 {
					continue
				}
				x := x0 + col
				y := y0 + row
				if x < 0 || y < 0 || x >= width || y >= height {
					continue
				}
				i := (y * width + x) * 4
				rgba[i] = u8(int(rgba[i]) * (255 - cov) / 255)
				rgba[i + 1] = u8(int(rgba[i + 1]) * (255 - cov) / 255)
				rgba[i + 2] = u8(int(rgba[i + 2]) * (255 - cov) / 255)
			}
		}
	}
	return Bitmap{
		width:  width
		height: height
		rgba:   rgba
	}
}

// render_preview renders a text sample and encodes it as a PNG.
pub fn (d &Document) render_preview(text string, size_px f64, rtl bool) !Preview {
	bm := d.render_text_bitmap(text, size_px, rtl)!
	png := encode_png_rgba(bm.width, bm.height, bm.rgba)!
	return Preview{
		width:  bm.width
		height: bm.height
		png:    png
	}
}
