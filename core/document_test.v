module core

import os

// corpus finds a committed test font from the repository root or a module
// subdirectory, whichever the test runner uses as its working directory.
fn corpus(name string) string {
	for p in [
		os.join_path('testdata', 'fonts', name),
		os.join_path('..', 'testdata', 'fonts', name),
		os.join_path('..', '..', 'testdata', 'fonts', name),
	] {
		if os.exists(p) {
			return p
		}
	}
	panic('corpus font ${name} not found')
}

fn test_outline_ops() {
	mut o := Outline{
		gid:     u16(5)
		points:  [EditPoint{ x: 0, y: 0, on_curve: true }, EditPoint{ x: 100, y: 0, on_curve: false },
			EditPoint{ x: 100, y: 100, on_curve: true }]
		end_pts: [2]
	}
	o.validate() or { panic(err) }
	x0, y0, x1, y1 := o.bbox()
	assert x0 == 0 && y0 == 0 && x1 == 100 && y1 == 100
	o.insert_after(0, EditPoint{ x: 50, y: -10, on_curve: true }) or { panic(err) }
	assert o.points.len == 4
	assert o.end_pts == [3]
	o.delete_point(1) or { panic(err) }
	assert o.points.len == 3
	assert o.end_pts == [2]
	o.delete_point(2) or { panic(err) }
	assert o.points.len == 2
	assert o.end_pts == [1]
	o.translate(10, 20)
	x0b, y0b, x1b, y1b := o.bbox()
	assert x0b == 10 && y0b == 20 && x1b == 110 && y1b == 20
	encoded := encode_glyph(o) or { panic(err) }
	assert encoded.len % 2 == 0
}

fn test_open_and_rebuild() {
	mut doc := open_file(corpus('NotoSansNKo-Regular.ttf')) or { panic(err) }
	assert doc.num_glyphs > 1
	assert doc.metrics.units_per_em > 0
	out := doc.build() or { panic(err) }
	assert whole_file_sum(out) == u64(0xB1B0AFBA)
	mut reopened := open_bytes(out) or { panic(err) }
	assert reopened.num_glyphs == doc.num_glyphs
	assert reopened.metrics.units_per_em == doc.metrics.units_per_em
}

fn test_glyph_edit_undo_redo() {
	mut doc := open_file(corpus('NotoSansNKo-Regular.ttf')) or { panic(err) }
	mut gid := u16(0)
	for g in doc.glyphs {
		if g.gid == 0 {
			continue
		}
		o := doc.outline(g.gid) or { continue }
		if o.points.len > 2 {
			gid = g.gid
			break
		}
	}
	assert gid != 0
	before := doc.outline(gid) or { panic(err) }
	moved := doc.move_point(gid, 0, 10, -5) or { panic(err) }
	assert moved.points[0].x == before.points[0].x + 10
	assert moved.points[0].y == before.points[0].y - 5
	doc.undo() or { panic(err) }
	assert doc.outline(gid) or { panic(err) }.points[0].x == before.points[0].x
	doc.redo() or { panic(err) }
	after := doc.outline(gid) or { panic(err) }
	assert after.points[0].x == before.points[0].x + 10
	out := doc.build() or { panic(err) }
	assert whole_file_sum(out) == u64(0xB1B0AFBA)
	mut reopened := open_bytes(out) or { panic(err) }
	reopened_outline := reopened.outline(gid) or { panic(err) }
	assert reopened_outline.points[0].x == before.points[0].x + 10
	assert reopened_outline.points[0].y == before.points[0].y - 5
}

fn test_advance_edit() {
	mut doc := open_file(corpus('NotoSansNKo-Regular.ttf')) or { panic(err) }
	gid := u16(1)
	before := doc.advance(gid)
	doc.set_advance(gid, u16(before + 50)) or { panic(err) }
	out := doc.build() or { panic(err) }
	assert whole_file_sum(out) == u64(0xB1B0AFBA)
	reopened := open_bytes(out) or { panic(err) }
	assert reopened.advance(gid) == before + 50
}

fn test_name_and_metric_edit() {
	mut doc := open_file(corpus('NotoSansNKo-Regular.ttf')) or { panic(err) }
	before := doc.metrics.ascender
	doc.set_name(1, 'HarfSaz Test') or { panic(err) }
	doc.set_metric('ascender', 1234) or { panic(err) }
	doc.undo() or { panic(err) }
	assert doc.metrics.ascender == before, 'undo did not restore the ascender'
	doc.redo() or { panic(err) }
	out := doc.build() or { panic(err) }
	assert whole_file_sum(out) == u64(0xB1B0AFBA)
	reopened := open_bytes(out) or { panic(err) }
	assert reopened.family_name == 'HarfSaz Test'
	assert reopened.metrics.ascender == 1234
}

fn test_cmap_edit() {
	mut doc := open_file(corpus('NotoSansNKo-Regular.ttf')) or { panic(err) }
	doc.set_cmap(0x41, u16(1)) or { panic(err) }
	out := doc.build() or { panic(err) }
	assert whole_file_sum(out) == u64(0xB1B0AFBA)
	reopened := open_bytes(out) or { panic(err) }
	assert reopened.cmap[0x41] == u16(1)
}

fn test_glyph_display_name() {
	assert glyph_display_name(0x41) == 'A'
	assert glyph_display_name(0x30) == '0'
	assert glyph_display_name(0x1a0) == 'Ơ'
	assert glyph_display_name(0x20) == 'U+0020'
	assert glyph_display_name(0x200b) == 'U+200B'
	assert glyph_display_name(0x300) == 'U+0300'
	assert glyph_display_name(0xd800) == 'U+D800'
}

fn test_variable_outline_refused() {
	mut doc := open_file(corpus('JetBrainsMono-Variable.ttf')) or { panic(err) }
	if _ := doc.set_outline(Outline{
		gid:     u16(1)
		points:  [EditPoint{ x: 0, y: 0, on_curve: true }]
		end_pts: [0]
	}) {
		assert false, 'variable outline edit was accepted'
	}
}

fn test_glyph_ink_thumbnail() {
	doc := open_file(corpus('NotoSansNKo-Regular.ttf')) or { panic(err) }
	data := doc.build() or { panic(err) }
	mut found := false
	for g in doc.glyphs {
		bm := render_glyph_ink(data, g.gid, 28.0) or { continue }
		assert bm.rgba.len == bm.width * bm.height * 4
		if bm.width > 2 && bm.height > 2 {
			found = true
			break
		}
	}
	assert found, 'no glyph rendered ink'
}

fn test_preview_png() {
	doc := open_file(corpus('NotoSansNKo-Regular.ttf')) or { panic(err) }
	p := doc.render_preview('A', 32.0, false) or { panic(err) }
	assert p.width > 0 && p.height > 0
	assert p.png.len > 8
	assert p.png[0..8] == [u8(0x89), 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
}
