// make_icons draws the HarfSaz app mark - an accent H on the dark ground -
// into the PNG sizes a web app manifest and iOS need. Run from the repo root:
//   v run tools/make_icons.v
module main

import os
import harfsaz.core

const bg = [u8(0x14), u8(0x16), u8(0x1a)]
const fg = [u8(0xd8), u8(0xa6), u8(0x57)]

fn fill(mut px []u8, size int, x0 int, y0 int, x1 int, y1 int) {
	for y in y0 .. y1 {
		for x in x0 .. x1 {
			if x < 0 || y < 0 || x >= size || y >= size {
				continue
			}
			i := (y * size + x) * 4
			px[i] = fg[0]
			px[i + 1] = fg[1]
			px[i + 2] = fg[2]
			px[i + 3] = 255
		}
	}
}

fn icon(size int) []u8 {
	mut px := []u8{len: size * size * 4}
	for i in 0 .. size * size {
		px[i * 4] = bg[0]
		px[i * 4 + 1] = bg[1]
		px[i * 4 + 2] = bg[2]
		px[i * 4 + 3] = 255
	}
	s := f64(size) / 512.0
	// The H mark, drawn in 512-unit coordinates and scaled.
	fill(mut px, size, int(140 * s), int(120 * s), int(190 * s), int(392 * s))
	fill(mut px, size, int(322 * s), int(120 * s), int(372 * s), int(392 * s))
	fill(mut px, size, int(140 * s), int(231 * s), int(372 * s), int(281 * s))
	return px
}

fn main() {
	for size in [180, 192, 512] {
		px := icon(size)
		png := core.encode_png_rgba(size, size, px) or { panic(err) }
		name := if size == 180 { 'apple-touch-icon.png' } else { 'icon-${size}.png' }
		path := os.join_path('web', 'static', name)
		os.write_file(path, png.bytestr()) or { panic(err) }
		println('wrote ${path}')
	}
}
