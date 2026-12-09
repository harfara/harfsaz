module core

import os
import harfara.font

// Metrics is the scalar state the editor shows and can change. units_per_em
// is read-only: scaling every outline to a new em is a separate operation.
pub struct Metrics {
pub mut:
	units_per_em int
	ascender     int
	descender    int
	line_gap     int
	x_height     int
	cap_height   int
	weight       int
	width        int
}

// GlyphEntry is one row of the glyph list.
pub struct GlyphEntry {
pub mut:
	gid     u16
	name    string
	advance int
	lsb     int
}

// DocSummary is the small JSON-friendly view of a document.
pub struct DocSummary {
pub:
	path          string
	num_glyphs    int
	family_name   string
	style_name    string
	units_per_em  int
	ascender      int
	descender     int
	line_gap      int
	edited_glyphs int
	dirty         bool
	can_undo      bool
	can_redo      bool
}

// Snapshot is the editable state one undo step restores.
struct Snapshot {
	edited         map[u16]Outline
	advance_edits  map[u16]u16
	name_edits     map[u16]string
	cmap           map[u32]u16
	cmap_edited    bool
	metrics        Metrics
	metrics_edited bool
	family_name    string
	style_name     string
}

// Document is one open font with its pending edits. The original tables are
// kept untouched; an edit is layered on top and applied by build().
pub struct Document {
pub mut:
	path         string
	raw          []u8
	sfnt_version u32
	tables       map[string][]u8
	num_glyphs   int
	metrics      Metrics
	family_name  string
	style_name   string
	glyphs       []GlyphEntry
	cmap         map[u32]u16
	// edited holds outlines that differ from the font on disk.
	edited map[u16]Outline
	// advance_edits and name_edits hold changed metrics and name strings.
	advance_edits  map[u16]u16
	name_edits     map[u16]string
	cmap_edited    bool
	metrics_edited bool
	dirty          bool
	// cache keeps the outline as opened, so undo can fall back to it.
	cache      map[u16]Outline
	undo_stack []Snapshot
	redo_stack []Snapshot
}

// open_file reads and opens a font from disk.
pub fn open_file(path string) !Document {
	data := os.read_bytes(path) or { return error('harfsaz: cannot read ${path}: ${err}') }
	mut doc := open_bytes(data)!
	doc.path = path
	return doc
}

// open_bytes opens a font from memory. WOFF and WOFF2 are unwrapped first.
pub fn open_bytes(data []u8) !Document {
	raw := font.maybe_woff_to_sfnt(data) or { return error('harfsaz: not a font: ${err}') }
	sf := font.parse_sfnt(raw) or { return error('harfsaz: not an sfnt: ${err}') }
	face := font.new_face(raw) or { return error('harfsaz: cannot load face: ${err}') }
	mut tables := map[string][]u8{}
	for tag in sf.tables.keys() {
		tables[tag] = sf.table_data(tag)
	}
	mut glyphs := []GlyphEntry{cap: face.num_glyphs}
	cmap := collect_cmap(face)
	// Name glyphs from the collected map, lowest codepoint first. HarfAra's
	// reverse lookup is not used here: it can wrap around on a format 12
	// group ending at 0xFFFFFFFF, which some fonts carry as a sentinel.
	mut gid_to_cp := map[u16]u32{}
	mut cps := cmap.keys()
	cps.sort()
	for cp in cps {
		gid := cmap[cp]
		if gid !in gid_to_cp {
			gid_to_cp[gid] = cp
		}
	}
	for gid in 0 .. face.num_glyphs {
		mut name := 'gid${gid}'
		if gid == 0 {
			name = '.notdef'
		} else if cp := gid_to_cp[u16(gid)] {
			name = glyph_display_name(cp)
		}
		glyphs << GlyphEntry{
			gid:     u16(gid)
			name:    name
			advance: face.glyph_advance_units(u16(gid))
			lsb:     face.glyph_lsb(u16(gid))
		}
	}
	mut family_name := face.family_name
	mut style_name := face.style_name
	if nd := tables['name'] {
		if recs := parse_name_table(nd) {
			for id in [u16(16), 1] {
				if family_name != '' {
					break
				}
				family_name = name_of(recs, id)
			}
			for id in [u16(17), 2] {
				if style_name != '' {
					break
				}
				style_name = name_of(recs, id)
			}
		}
	}
	return Document{
		raw:           raw
		sfnt_version:  sf.sfnt_version
		tables:        tables
		num_glyphs:    face.num_glyphs
		metrics:       Metrics{
			units_per_em: face.units_per_em
			ascender:     int(face.ascender)
			descender:    int(face.descender)
			line_gap:     int(face.line_gap)
			x_height:     int(face.x_height)
			cap_height:   int(face.cap_height)
			weight:       face.weight
			width:        face.width
		}
		family_name:   family_name
		style_name:    style_name
		glyphs:        glyphs
		cmap:          cmap
		edited:        map[u16]Outline{}
		advance_edits: map[u16]u16{}
		name_edits:    map[u16]string{}
		cache:         map[u16]Outline{}
	}
}

// name_of returns the first Windows English string for id, or the empty
// string when the table has none.
fn name_of(records []NameRecord, id u16) string {
	for r in records {
		if r.name_id != id || r.platform != 3 || r.language != 0x409 {
			continue
		}
		if r.encoding != 1 && r.encoding != 10 {
			continue
		}
		return r.text()
	}
	return ''
}

// collect_cmap enumerates every mapping the face's cmap subtables cover.
// HarfAra's reverse lookup answers one codepoint per glyph, which loses
// ligatures and alternates; walking the coverage keeps them all. Groups past
// U+10FFFF (the 0xFFFFFFFF sentinel some fonts end with) are skipped: the
// engine's reverse walk can wrap around on them.
fn collect_cmap(face &font.Face) map[u32]u16 {
	mut m := map[u32]u16{}
	for c in face.cmaps {
		match c.format {
			0, 6 {
				for i, _ in c.glyph_ids {
					cp := u32(c.first_code) + u32(i)
					gid := face.glyph_index(rune(cp))
					if gid != 0 {
						m[cp] = gid
					}
				}
			}
			4 {
				for seg in 0 .. c.start_code.len {
					mut cp := u32(c.start_code[seg])
					end := u32(c.end_code[seg])
					for cp <= end && cp <= 0xffff {
						if cp != 0xffff {
							gid := face.glyph_index(rune(cp))
							if gid != 0 {
								m[cp] = gid
							}
						}
						cp++
					}
				}
			}
			12 {
				for gr in c.groups {
					if gr.start_cp > 0x10ffff || gr.end_cp > 0x10ffff || gr.start_cp > gr.end_cp {
						continue
					}
					mut cp := gr.start_cp
					for cp <= gr.end_cp {
						gid := face.glyph_index(rune(cp))
						if gid != 0 {
							m[cp] = gid
						}
						cp++
					}
				}
			}
			else {}
		}
	}
	return m
}

// glyph_display_name names a glyph after its codepoint: the character itself
// when it has a visible one, U+XXXX otherwise.
fn glyph_display_name(cp u32) string {
	if !is_visible_char(cp) {
		return 'U+${cp:04X}'
	}
	return [rune(cp)].string()
}

// is_visible_char reports whether a codepoint is worth showing as itself.
// Controls, separators, format characters, combining marks and variation
// selectors are not: a lone mark or a zero-width joiner is an empty cell.
fn is_visible_char(cp u32) bool {
	if cp > 0x10ffff || (cp >= 0xd800 && cp <= 0xdfff) {
		return false
	}
	if cp < 0x20 || (cp >= 0x7f && cp <= 0xa0) {
		return false
	}
	if (cp & 0xfffe) == 0xfffe {
		return false // noncharacters
	}
	match cp {
		0x20, 0x00ad, 0x061c, 0x180e, 0xfeff { return false }
		0x0300...0x036f, 0x0483...0x0489, 0x0591...0x05bd, 0x0610...0x061a { return false }
		0x064b...0x065f, 0x0670, 0x06d6...0x06ed, 0x0900...0x0903, 0x093a...0x094f { return false }
		0x1ab0...0x1aff, 0x1dc0...0x1dff, 0x20d0...0x20ff, 0x200b...0x200f, 0x2028...0x202e {
			return false
		}
		0x2060...0x206f, 0xfe00...0xfe0f, 0xfe20...0xfe2f, 0xe0100...0xe01ef { return false }
		else { return true }
	}
}

// summary is the small view of this document.
pub fn (d &Document) summary() DocSummary {
	return DocSummary{
		path:          d.path
		num_glyphs:    d.num_glyphs
		family_name:   d.family_name
		style_name:    d.style_name
		units_per_em:  d.metrics.units_per_em
		ascender:      d.metrics.ascender
		descender:     d.metrics.descender
		line_gap:      d.metrics.line_gap
		edited_glyphs: d.edited.len
		dirty:         d.dirty
		can_undo:      d.can_undo()
		can_redo:      d.can_redo()
	}
}

// outline returns glyph gid's current outline, edited or as opened.
pub fn (mut d Document) outline(gid u16) !Outline {
	if gid >= u16(d.num_glyphs) {
		return error('harfsaz: glyph ${gid} is outside 0..${d.num_glyphs}')
	}
	if o := d.edited[gid] {
		return o.clone()
	}
	if o := d.cache[gid] {
		return o.clone()
	}
	face := font.new_face(d.raw) or { return error('harfsaz: cannot load face: ${err}') }
	if !face.sfnt.has_glyf_outlines() {
		return error('harfsaz: glyph ${gid} has no TrueType outline to edit')
	}
	o := face.glyph_outline(gid) or { return error('harfsaz: cannot read glyph ${gid}: ${err}') }
	mut points := []EditPoint{cap: o.xs.len}
	for i in 0 .. o.xs.len {
		points << EditPoint{
			x:        o.xs[i]
			y:        o.ys[i]
			on_curve: o.on_curve[i]
		}
	}
	loaded := Outline{
		gid:     gid
		points:  points
		end_pts: o.end_pts.clone()
	}
	d.cache[gid] = loaded
	return loaded.clone()
}

// advance returns glyph gid's current advance width.
pub fn (d &Document) advance(gid u16) int {
	if a := d.advance_edits[gid] {
		return a
	}
	if gid < u16(d.glyphs.len) {
		return d.glyphs[gid].advance
	}
	return 0
}

fn (d Document) snapshot() Snapshot {
	return Snapshot{
		edited:         d.edited.clone()
		advance_edits:  d.advance_edits.clone()
		name_edits:     d.name_edits.clone()
		cmap:           d.cmap.clone()
		cmap_edited:    d.cmap_edited
		metrics:        d.metrics
		metrics_edited: d.metrics_edited
		family_name:    d.family_name
		style_name:     d.style_name
	}
}

fn (mut d Document) push_undo() {
	d.undo_stack << d.snapshot()
	if d.undo_stack.len > 100 {
		d.undo_stack.delete(0)
	}
	d.redo_stack = []Snapshot{}
}

fn (mut d Document) restore(s Snapshot) {
	d.edited = s.edited.clone()
	d.advance_edits = s.advance_edits.clone()
	d.name_edits = s.name_edits.clone()
	d.cmap = s.cmap.clone()
	d.cmap_edited = s.cmap_edited
	d.metrics = s.metrics
	d.metrics_edited = s.metrics_edited
	d.family_name = s.family_name
	d.style_name = s.style_name
	d.dirty = true
}

// can_undo reports whether there is an undo step.
pub fn (d &Document) can_undo() bool {
	return d.undo_stack.len > 0
}

// can_redo reports whether there is a redo step.
pub fn (d &Document) can_redo() bool {
	return d.redo_stack.len > 0
}

// undo restores the previous editable state.
pub fn (mut d Document) undo() ! {
	if d.undo_stack.len == 0 {
		return error('harfsaz: nothing to undo')
	}
	s := d.undo_stack.pop()
	d.redo_stack << d.snapshot()
	d.restore(s)
}

// redo re-applies the last undone state.
pub fn (mut d Document) redo() ! {
	if d.redo_stack.len == 0 {
		return error('harfsaz: nothing to redo')
	}
	s := d.redo_stack.pop()
	d.undo_stack << d.snapshot()
	d.restore(s)
}

// set_outline stores an edited outline.
pub fn (mut d Document) set_outline(o Outline) ! {
	o.validate()!
	if o.gid >= u16(d.num_glyphs) {
		return error('harfsaz: glyph ${o.gid} is outside 0..${d.num_glyphs}')
	}
	if 'gvar' in d.tables {
		return error('harfsaz: editing outlines of a variable font is not supported; instance it first')
	}
	d.push_undo()
	d.edited[o.gid] = o.clone()
	d.dirty = true
}

// move_point displaces one point and returns the new outline.
pub fn (mut d Document) move_point(gid u16, index int, dx int, dy int) !Outline {
	mut o := d.outline(gid)!
	o.move_point(index, dx, dy)!
	d.set_outline(o)!
	return o
}

// toggle_point flips one point's on-curve flag and returns the new outline.
pub fn (mut d Document) toggle_point(gid u16, index int) !Outline {
	mut o := d.outline(gid)!
	o.toggle_point(index)!
	d.set_outline(o)!
	return o
}

// set_advance changes one glyph's advance width.
pub fn (mut d Document) set_advance(gid u16, advance u16) ! {
	if gid >= u16(d.num_glyphs) {
		return error('harfsaz: glyph ${gid} is outside 0..${d.num_glyphs}')
	}
	d.push_undo()
	d.advance_edits[gid] = advance
	d.dirty = true
}

// set_metric changes one scalar metric. units_per_em, x_height and cap_height
// are read-only in this version.
pub fn (mut d Document) set_metric(kind string, value int) ! {
	if kind !in ['ascender', 'descender', 'line_gap'] {
		return error('harfsaz: metric ${kind} is read-only in this version')
	}
	d.push_undo()
	match kind {
		'ascender' { d.metrics.ascender = value }
		'descender' { d.metrics.descender = value }
		'line_gap' { d.metrics.line_gap = value }
		else {}
	}
	d.metrics_edited = true
	d.dirty = true
}

// set_name changes one name-table string. Editing the legacy family or style
// name (IDs 1 and 2) also updates the typographic names (16 and 17), which
// modern shapers read first.
pub fn (mut d Document) set_name(name_id u16, value string) ! {
	d.push_undo()
	d.name_edits[name_id] = value
	match name_id {
		1 {
			d.name_edits[16] = value
			d.family_name = value
		}
		2 {
			d.name_edits[17] = value
			d.style_name = value
		}
		else {}
	}
	d.dirty = true
}

// set_cmap maps a codepoint to a glyph.
pub fn (mut d Document) set_cmap(cp u32, gid u16) ! {
	if cp > 0x10ffff {
		return error('harfsaz: codepoint 0x${cp:x} is outside Unicode')
	}
	if gid >= u16(d.num_glyphs) {
		return error('harfsaz: glyph ${gid} is outside 0..${d.num_glyphs}')
	}
	d.push_undo()
	d.cmap[cp] = gid
	d.cmap_edited = true
	d.dirty = true
}

// delete_cmap removes a codepoint mapping.
pub fn (mut d Document) delete_cmap(cp u32) ! {
	if _ := d.cmap[cp] {
		d.push_undo()
		d.cmap.delete(cp)
		d.cmap_edited = true
		d.dirty = true
	}
}
