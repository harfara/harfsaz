module core

import os
import harfara.font

// CmapSub is one cmap encoding record's subtable while a new cmap is
// assembled.
struct CmapSub {
	platform int
	encoding int
	data     []u8
}

// Cmap12Group is one run of consecutive codepoints mapping to consecutive
// glyph ids in a format 12 subtable.
struct Cmap12Group {
mut:
	start u32
	end   u32
	gid   u32
}

// patch_i16 writes one signed big-endian value at off.
fn patch_i16(mut data []u8, off int, v int) {
	data[off] = u8((v >> 8) & 0xff)
	data[off + 1] = u8(v & 0xff)
}

// patch_u16 writes one unsigned big-endian value at off.
fn patch_u16(mut data []u8, off int, v int) {
	data[off] = u8((v >> 8) & 0xff)
	data[off + 1] = u8(v & 0xff)
}

// build assembles the edited font: original tables carried over, edited ones
// replaced, and the sfnt directory checksums recomputed.
pub fn (d &Document) build() ![]u8 {
	mut tables := d.tables.clone()
	if d.edited.len > 0 {
		glyf, loca, long_loca := d.build_glyf_loca()!
		tables['glyf'] = glyf
		tables['loca'] = loca
		mut head := tables['head'].clone()
		if head.len < 54 {
			return error('harfsaz: head is too short to patch')
		}
		patch_i16(mut head, 50, if long_loca { 1 } else { 0 })
		mut x0 := i16_at(head, 36)
		mut y0 := i16_at(head, 38)
		mut x1 := i16_at(head, 40)
		mut y1 := i16_at(head, 42)
		for _, o in d.edited {
			gx0, gy0, gx1, gy1 := o.bbox()
			if gx0 < x0 {
				x0 = gx0
			}
			if gy0 < y0 {
				y0 = gy0
			}
			if gx1 > x1 {
				x1 = gx1
			}
			if gy1 > y1 {
				y1 = gy1
			}
		}
		patch_i16(mut head, 36, x0)
		patch_i16(mut head, 38, y0)
		patch_i16(mut head, 40, x1)
		patch_i16(mut head, 42, y1)
		tables['head'] = head
		if mp := tables['maxp'] {
			mut maxp := mp.clone()
			if maxp.len >= 10 && be32(maxp, 0) == u32(0x00010000) {
				mut max_points := be16(maxp, 6)
				mut max_contours := be16(maxp, 8)
				for _, o in d.edited {
					if o.points.len > max_points {
						max_points = o.points.len
					}
					if o.end_pts.len > max_contours {
						max_contours = o.end_pts.len
					}
				}
				patch_u16(mut maxp, 6, max_points)
				patch_u16(mut maxp, 8, max_contours)
				tables['maxp'] = maxp
			}
		}
	}
	if d.advance_edits.len > 0 || d.edited.len > 0 {
		mut advances := []u16{cap: d.num_glyphs}
		mut lsbs := []i16{cap: d.num_glyphs}
		mut max_advance := 0
		for gid in 0 .. d.num_glyphs {
			adv := d.advance(u16(gid))
			if adv > max_advance {
				max_advance = adv
			}
			advances << u16(adv)
			mut lsb := d.glyphs[gid].lsb
			if o := d.edited[u16(gid)] {
				bx0, _, _, _ := o.bbox()
				if bx0 < -32768 || bx0 > 32767 {
					return error('harfsaz: glyph ${gid} xMin ${bx0} does not fit hmtx')
				}
				lsb = i16(bx0)
			}
			lsbs << lsb
		}
		hmtx := font.build_hmtx(advances, lsbs, d.num_glyphs) or {
			return error('harfsaz: cannot rebuild hmtx: ${err}')
		}
		tables['hmtx'] = hmtx
		mut hhea := tables['hhea'].clone()
		if hhea.len >= 36 {
			patch_u16(mut hhea, 10, max_advance)
			patch_u16(mut hhea, 34, d.num_glyphs)
		}
		tables['hhea'] = hhea
	}
	if d.metrics_edited {
		mut hhea := tables['hhea'].clone()
		if hhea.len >= 10 {
			patch_i16(mut hhea, 4, d.metrics.ascender)
			patch_i16(mut hhea, 6, d.metrics.descender)
			patch_i16(mut hhea, 8, d.metrics.line_gap)
		}
		tables['hhea'] = hhea
	}
	if d.name_edits.len > 0 {
		mut ids := d.name_edits.keys()
		ids.sort_with_compare(fn (a &u16, b &u16) int {
			return int(*a) - int(*b)
		})
		mut records := []NameRecord{}
		if orig := tables['name'] {
			if name_table_format(orig)! != 0 {
				return error('harfsaz: editing a format 1 name table is not supported')
			}
			records = parse_name_table(orig)!
		}
		for id in ids {
			set_name_record(mut records, id, d.name_edits[id])
		}
		tables['name'] = rebuild_name_table(records)
	}
	if d.cmap_edited {
		mut all := []font.CmapMapping{cap: d.cmap.len}
		mut bmp := []font.CmapMapping{cap: d.cmap.len}
		for cp, gid in d.cmap {
			m := font.CmapMapping{
				cp:  cp
				gid: gid
			}
			all << m
			if cp <= 0xffff {
				bmp << m
			}
		}
		all.sort_with_compare(fn (a &font.CmapMapping, b &font.CmapMapping) int {
			if a.cp != b.cp {
				return if a.cp < b.cp { -1 } else { 1 }
			}
			return 0
		})
		bmp.sort_with_compare(fn (a &font.CmapMapping, b &font.CmapMapping) int {
			if a.cp != b.cp {
				return if a.cp < b.cp { -1 } else { 1 }
			}
			return 0
		})
		f4 := font.build_cmap4(bmp) or {
			return error('harfsaz: cannot rebuild cmap: ${err}')
		}
		f12 := build_cmap12(all)
		original := tables['cmap'] or { []u8{} }
		tables['cmap'] = build_cmap_table(f4, f12, original)
	}
	mut b := font.new_builder(d.sfnt_version)
	for tag in tables.keys() {
		b.set(tag, tables[tag]) or { return error('harfsaz: cannot set table ${tag}: ${err}') }
	}
	return b.build()
}

// build_glyf_loca rebuilds glyf and loca with edited records replaced. Every
// other glyph record is carried over byte for byte, composites included.
fn (d &Document) build_glyf_loca() !([]u8, []u8, bool) {
	sf := font.parse_sfnt(d.raw) or { return error('harfsaz: cannot parse font: ${err}') }
	glyf := sf.table_data(font.tag_glyf)
	loca := sf.table_data(font.tag_loca)
	head := sf.table_data(font.tag_head)
	if head.len < 52 {
		return error('harfsaz: head is too short to read indexToLocFormat')
	}
	long := i16_at(head, 50) != 0
	offsets := glyph_offsets(loca, long)!
	if offsets.len != d.num_glyphs + 1 {
		return error('harfsaz: loca has ${offsets.len - 1} glyphs, maxp says ${d.num_glyphs}')
	}
	mut records := [][]u8{cap: d.num_glyphs}
	mut new_offsets := []int{cap: d.num_glyphs + 1}
	new_offsets << 0
	mut pos := 0
	for gid in 0 .. d.num_glyphs {
		start := offsets[gid]
		stop := offsets[gid + 1]
		if start < 0 || stop < start || stop > glyf.len {
			return error('harfsaz: glyph ${gid} has an invalid loca range')
		}
		record := if o := d.edited[u16(gid)] { encode_glyph(o)! } else { glyf[start..stop] }
		records << record
		pos += record.len
		new_offsets << pos
	}
	mut out_long := long
	if !out_long {
		for off in new_offsets {
			if off % 2 != 0 || off / 2 > 0xffff {
				out_long = true
				break
			}
		}
	}
	mut new_glyf := []u8{cap: pos}
	for r in records {
		new_glyf << r
	}
	mut new_loca := []u8{cap: new_offsets.len * if out_long { 4 } else { 2 }}
	for off in new_offsets {
		if out_long {
			put_be32(mut new_loca, u32(off))
		} else {
			put_be16(mut new_loca, off / 2)
		}
	}
	return new_glyf, new_loca, out_long
}

// build_cmap12 writes a format 12 subtable from sorted mappings: groups of
// consecutive codepoints that map to consecutive glyph ids.
fn build_cmap12(mappings []font.CmapMapping) []u8 {
	mut groups := []Cmap12Group{}
	for m in mappings {
		if groups.len > 0 {
			last := groups[groups.len - 1]
			if m.cp == last.end + 1 && u32(m.gid) == last.gid + (m.cp - last.start) {
				groups[groups.len - 1].end = m.cp
				continue
			}
		}
		groups << Cmap12Group{
			start: m.cp
			end:   m.cp
			gid:   u32(m.gid)
		}
	}
	mut out := []u8{}
	put_be16(mut out, 12)
	put_be16(mut out, 0)
	put_be32(mut out, u32(16 + groups.len * 12))
	put_be32(mut out, 0)
	put_be32(mut out, u32(groups.len))
	for g in groups {
		put_be32(mut out, g.start)
		put_be32(mut out, g.end)
		put_be32(mut out, g.gid)
	}
	return out
}

// build_cmap_table assembles a cmap from a complete format 4 cmap table (as
// font.build_cmap4 returns it), a format 12 subtable, and every original
// format 14 (variation selector) subtable kept intact.
fn build_cmap_table(cmap4_table []u8, format12 []u8, original []u8) []u8 {
	// build_cmap4 emits a whole cmap; take just its format 4 subtable.
	mut format4 := []u8{}
	if cmap4_table.len >= 8 {
		sub_off := int(be32(cmap4_table, 4 + 4))
		if sub_off + 4 <= cmap4_table.len {
			sub_len := be16(cmap4_table, sub_off + 2)
			if sub_off + sub_len <= cmap4_table.len {
				format4 = cmap4_table[sub_off..sub_off + sub_len]
			}
		}
	}
	mut subs := []CmapSub{}
	if original.len >= 4 {
		n := be16(original, 2)
		for i in 0 .. n {
			rec := 4 + i * 8
			if rec + 8 > original.len {
				break
			}
			plat := be16(original, rec)
			enc := be16(original, rec + 2)
			off := int(be32(original, rec + 4))
			if off + 4 <= original.len && be16(original, off) == 14 {
				length := int(be32(original, off + 2))
				if length > 0 && off + length <= original.len {
					subs << CmapSub{
						platform: plat
						encoding: enc
						data:     original[off..off + length]
					}
				}
			}
		}
	}
	subs << CmapSub{
		platform: 3
		encoding: 1
		data:     format4
	}
	subs << CmapSub{
		platform: 3
		encoding: 10
		data:     format12
	}
	subs.sort_with_compare(fn (a &CmapSub, b &CmapSub) int {
		if a.platform != b.platform {
			return a.platform - b.platform
		}
		return a.encoding - b.encoding
	})
	mut out := []u8{}
	put_be16(mut out, 0) // version
	put_be16(mut out, subs.len)
	mut off := 4 + subs.len * 8
	for s in subs {
		put_be16(mut out, s.platform)
		put_be16(mut out, s.encoding)
		put_be32(mut out, u32(off))
		off += s.data.len
	}
	for s in subs {
		out << s.data
	}
	return out
}

// export_file writes the built font to path.
pub fn (d &Document) export_file(path string) ! {
	data := d.build()!
	os.write_file(path, data.bytestr()) or { return error('harfsaz: cannot write ${path}: ${err}') }
}
