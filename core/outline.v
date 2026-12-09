module core

// Outline is one editable glyph outline: points in contour order and the
// index of each contour's last point. HarfAra reads and writes the sfnt
// tables around it; this is the editor's own model of a glyph.
pub struct EditPoint {
pub mut:
	x        int
	y        int
	on_curve bool
}

pub struct Outline {
pub mut:
	gid     u16
	points  []EditPoint
	end_pts []int
}

// clone returns a deep copy, so a caller can keep the original for undo.
pub fn (o Outline) clone() Outline {
	return Outline{
		gid:     o.gid
		points:  o.points.clone()
		end_pts: o.end_pts.clone()
	}
}

// n_points is the number of points.
pub fn (o Outline) n_points() int {
	return o.points.len
}

// n_contours is the number of contours.
pub fn (o Outline) n_contours() int {
	return o.end_pts.len
}

// validate checks contour ends against the point list.
pub fn (o Outline) validate() ! {
	if o.points.len == 0 {
		if o.end_pts.len != 0 {
			return error('outline: contour ends without points')
		}
		return
	}
	if o.end_pts.len == 0 {
		return error('outline: points without contour ends')
	}
	mut prev := -1
	for e in o.end_pts {
		if e <= prev {
			return error('outline: contour end ${e} is not above ${prev}')
		}
		if e >= o.points.len {
			return error('outline: contour end ${e} is outside ${o.points.len} points')
		}
		prev = e
	}
	if o.end_pts[o.end_pts.len - 1] != o.points.len - 1 {
		return error('outline: last contour end does not match the point count')
	}
}

// bbox is the point bounding box as x0, y0, x1, y1; all zero for no points.
pub fn (o Outline) bbox() (int, int, int, int) {
	if o.points.len == 0 {
		return 0, 0, 0, 0
	}
	mut x0 := o.points[0].x
	mut y0 := o.points[0].y
	mut x1 := x0
	mut y1 := y0
	for p in o.points {
		if p.x < x0 {
			x0 = p.x
		}
		if p.y < y0 {
			y0 = p.y
		}
		if p.x > x1 {
			x1 = p.x
		}
		if p.y > y1 {
			y1 = p.y
		}
	}
	return x0, y0, x1, y1
}

fn (o Outline) check_point(index int) ! {
	if index < 0 || index >= o.points.len {
		return error('outline: point ${index} is outside 0..${o.points.len}')
	}
}

// move_point displaces point index by (dx, dy).
pub fn (mut o Outline) move_point(index int, dx int, dy int) ! {
	o.check_point(index)!
	o.points[index].x += dx
	o.points[index].y += dy
}

// toggle_point flips the on-curve flag of point index.
pub fn (mut o Outline) toggle_point(index int) ! {
	o.check_point(index)!
	o.points[index].on_curve = !o.points[index].on_curve
}

// translate moves every point.
pub fn (mut o Outline) translate(dx int, dy int) {
	for i in 0 .. o.points.len {
		o.points[i].x += dx
		o.points[i].y += dy
	}
}

// insert_after adds a point to the same contour as point index, directly
// after it.
pub fn (mut o Outline) insert_after(index int, p EditPoint) ! {
	o.check_point(index)!
	pos := index + 1
	o.points.insert(pos, p)
	for i in 0 .. o.end_pts.len {
		if o.end_pts[i] >= pos {
			o.end_pts[i]++
		}
	}
}

// delete_point removes point index; a contour that loses its last point is
// shortened, and removed entirely when it had no other point.
pub fn (mut o Outline) delete_point(index int) ! {
	o.check_point(index)!
	o.points.delete(index)
	mut ends := []int{cap: o.end_pts.len}
	mut prev := -1
	for e in o.end_pts {
		if e > index {
			ends << e - 1
		} else if e < index {
			ends << e
		} else if index - prev - 1 > 0 {
			// The contour's last point went away but earlier points remain.
			ends << index - 1
		}
		prev = e
	}
	o.end_pts = ends
}

// encode_glyph writes a simple TrueType glyph record: header, contour ends,
// no instructions, one flag byte per point and 16-bit deltas. No flag
// compression is used, so the encoding is deterministic and easy to inspect.
pub fn encode_glyph(o Outline) ![]u8 {
	o.validate()!
	x0, y0, x1, y1 := o.bbox()
	mut g := []u8{}
	g << u8(o.end_pts.len >> 8)
	g << u8(o.end_pts.len & 0xff)
	for v in [x0, y0, x1, y1] {
		g << u8((v >> 8) & 0xff)
		g << u8(v & 0xff)
	}
	for end in o.end_pts {
		g << u8(end >> 8)
		g << u8(end & 0xff)
	}
	g << u8(0)
	g << u8(0) // instructionLength: the editor stores no hinting
	for p in o.points {
		g << if p.on_curve { u8(1) } else { u8(0) }
	}
	mut prev := 0
	for p in o.points {
		d := p.x - prev
		g << u8((d >> 8) & 0xff)
		g << u8(d & 0xff)
		prev = p.x
	}
	prev = 0
	for p in o.points {
		d := p.y - prev
		g << u8((d >> 8) & 0xff)
		g << u8(d & 0xff)
		prev = p.y
	}
	// Glyph records begin on a two-byte boundary in the glyf table.
	if g.len % 2 != 0 {
		g << u8(0)
	}
	return g
}

// glyph_offsets decodes the loca table into absolute offsets into glyf.
pub fn glyph_offsets(loca []u8, long_loca bool) ![]int {
	stride := if long_loca { 4 } else { 2 }
	if loca.len < stride || loca.len % stride != 0 {
		return error('loca: malformed table of ${loca.len} bytes')
	}
	count := loca.len / stride
	mut offsets := []int{cap: count}
	for i in 0 .. count {
		off := if long_loca {
			int(u32(loca[i * stride]) << 24 | u32(loca[i * stride + 1]) << 16 |
				u32(loca[i * stride + 2]) << 8 | u32(loca[i * stride + 3]))
		} else {
			(int(loca[i * stride]) * 256 + int(loca[i * stride + 1])) * 2
		}
		offsets << off
	}
	for i in 1 .. count {
		if offsets[i] < offsets[i - 1] {
			return error('loca: offsets run backwards at ${i}')
		}
	}
	return offsets
}

// whole_file_sum sums a font as big-endian words; a self-consistent sfnt
// sums to 0xB1B0AFBA.
pub fn whole_file_sum(data []u8) u64 {
	mut sum := u64(0)
	mut i := 0
	for i + 4 <= data.len {
		sum += u64(u32(data[i]) << 24 | u32(data[i + 1]) << 16 | u32(data[i + 2]) << 8 | u32(data[i + 3]))
		i += 4
	}
	return sum & 0xffffffff
}
