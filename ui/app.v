module ui

import os
import ui2
import harfara.font
import harfsaz.core

// App is the desktop editor's model. Every field the VML reads is public;
// the document itself stays private so ui2's reflection does not walk it.
pub struct App {
pub mut:
	status         string = 'Open a font to begin'
	image_path     string
	preview_path   string
	glyph_label    string = '-'
	gid_text       string = '0'
	advance_text   string
	family_text    string
	style_text     string
	ascender_text  string
	descender_text string
	line_gap_text  string
	preview_text   string = 'HarfSaz حرف‌ساز'
mut:
	doc     core.Document
	has_doc bool
	gid     u16
	seq     int
}

fn image_ext() string {
	$if ui2_custom_rendering ? {
		return 'png'
	} $else {
		return 'bmp'
	}
}

fn encode_bitmap(bm core.Bitmap, format string) ![]u8 {
	if format == 'png' {
		return core.encode_png_rgba(bm.width, bm.height, bm.rgba)
	}
	return core.encode_bmp_rgba(bm.width, bm.height, bm.rgba)
}

// open_font asks for a font file and loads it as the edited document.
pub fn (mut app App) open_font() {
	paths := ui2.open_file_dialog(
		title:   'Open a font'
		filters: [ui2.FileDialogFilter{ name: 'Fonts', extensions: ['ttf', 'otf', 'woff', 'woff2'] }]
	)
	if paths.len == 0 {
		return
	}
	doc := core.open_file(paths[0]) or {
		app.status = 'Cannot open: ${err.msg()}'
		return
	}
	app.doc = doc
	app.has_doc = true
	app.gid = 0
	app.status = 'Opened ${paths[0]}'
	app.refresh()
}

// refresh reloads every field from the document and redraws the images.
pub fn (mut app App) refresh() {
	if !app.has_doc {
		return
	}
	app.gid_text = app.gid.str()
	entry := app.doc.glyphs[int(app.gid)]
	app.glyph_label = 'glyph ${app.gid} - ${entry.name}'
	app.advance_text = app.doc.advance(app.gid).str()
	app.family_text = app.doc.family_name
	app.style_text = app.doc.style_name
	app.ascender_text = app.doc.metrics.ascender.str()
	app.descender_text = app.doc.metrics.descender.str()
	app.line_gap_text = app.doc.metrics.line_gap.str()
	app.render_images()
}

// goto_gid jumps to the gid in the text field.
pub fn (mut app App) goto_gid() {
	if !app.has_doc {
		return
	}
	n := app.gid_text.int()
	if n < 0 || n >= app.doc.num_glyphs {
		app.status = 'gid ${n} is outside 0..${app.doc.num_glyphs}'
		return
	}
	app.gid = u16(n)
	app.refresh()
}

// prev_glyph goes one glyph back.
pub fn (mut app App) prev_glyph() {
	if app.has_doc && app.gid > 0 {
		app.gid--
		app.refresh()
	}
}

// next_glyph goes one glyph forward.
pub fn (mut app App) next_glyph() {
	if app.has_doc && int(app.gid) + 1 < app.doc.num_glyphs {
		app.gid++
		app.refresh()
	}
}

// apply_advance stores the advance width in the text field.
pub fn (mut app App) apply_advance() {
	if !app.has_doc {
		return
	}
	adv := app.advance_text.int()
	if adv <= 0 || adv > 0xffff {
		app.status = 'advance ${adv} is outside 1..65535'
		return
	}
	app.doc.set_advance(app.gid, u16(adv)) or {
		app.status = err.msg()
		return
	}
	app.doc.glyphs[int(app.gid)].advance = adv
	app.status = 'advance of glyph ${app.gid} is ${adv}'
	app.render_images()
}

// apply_names stores the family and style names.
pub fn (mut app App) apply_names() {
	if !app.has_doc {
		return
	}
	app.doc.set_name(1, app.family_text) or {
		app.status = err.msg()
		return
	}
	app.doc.set_name(2, app.style_text) or {
		app.status = err.msg()
		return
	}
	app.status = 'family "${app.family_text}" ${app.style_text}'
	app.render_images()
}

// apply_metrics stores ascender, descender and line gap.
pub fn (mut app App) apply_metrics() {
	if !app.has_doc {
		return
	}
	for pair in [['ascender', app.ascender_text], ['descender', app.descender_text],
		['line_gap', app.line_gap_text]] {
		app.doc.set_metric(pair[0], pair[1].int()) or {
			app.status = err.msg()
			return
		}
	}
	app.status = 'metrics updated'
	app.render_images()
}

// export_font writes the edited font as TTF.
pub fn (mut app App) export_font() {
	app.export_as('ttf')
}

// export_woff2 writes the edited font as WOFF2.
pub fn (mut app App) export_woff2() {
	app.export_as('woff2')
}

fn (mut app App) export_as(format string) {
	if !app.has_doc {
		return
	}
	paths := ui2.save_file_dialog(
		title:    'Export font'
		filename: 'font.${format}'
		filters:  [ui2.FileDialogFilter{ name: format.to_upper(), extensions: [format] }]
	)
	if paths.len == 0 {
		return
	}
	sfnt := app.doc.build() or {
		app.status = err.msg()
		return
	}
	data := if format == 'woff2' {
		font.woff2_write(sfnt) or {
			app.status = err.msg()
			return
		}
	} else {
		sfnt
	}
	os.write_file(paths[0], data.bytestr()) or {
		app.status = err.msg()
		return
	}
	app.status = 'wrote ${paths[0]}'
}

// render_images redraws the glyph and the text preview into temp files.
pub fn (mut app App) render_images() {
	if !app.has_doc {
		return
	}
	ext := image_ext()
	dir := os.join_path(os.temp_dir(), 'harfsaz-ui')
	os.mkdir_all(dir) or {
		app.status = err.msg()
		return
	}
	app.seq++
	glyph := app.doc.render_glyph(app.gid, 160.0) or {
		app.status = err.msg()
		return
	}
	glyph_path := os.join_path(dir, 'glyph_${app.seq}.${ext}')
	glyph_data := encode_bitmap(glyph, ext) or {
		app.status = err.msg()
		return
	}
	os.write_file(glyph_path, glyph_data.bytestr()) or {
		app.status = err.msg()
		return
	}
	app.image_path = glyph_path
	preview := app.doc.render_text_bitmap(app.preview_text, 28.0, false) or {
		return
	}
	preview_path := os.join_path(dir, 'preview_${app.seq}.${ext}')
	preview_data := encode_bitmap(preview, ext) or { return }
	os.write_file(preview_path, preview_data.bytestr()) or { return }
	app.preview_path = preview_path
}
