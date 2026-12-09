module core

// A minimal 32-bit BMP writer (BI_RGB, bottom-up rows, BGRA). ui2's native
// Windows image control loads BMP but not PNG, so the desktop app writes this
// format there and PNG where the custom renderer draws.

fn put_u32_le(mut out []u8, v u32) {
	out << u8(v & 0xff)
	out << u8((v >> 8) & 0xff)
	out << u8((v >> 16) & 0xff)
	out << u8((v >> 24) & 0xff)
}

// encode_bmp_rgba encodes a row-major RGBA pixel buffer as a 32-bit BMP.
pub fn encode_bmp_rgba(width int, height int, rgba []u8) ![]u8 {
	if width <= 0 || height <= 0 {
		return error('bmp: image is ${width}x${height}')
	}
	if rgba.len != width * height * 4 {
		return error('bmp: pixel buffer is ${rgba.len} bytes, want ${width * height * 4}')
	}
	row := width * 4
	pixel_bytes := row * height
	mut out := []u8{}
	out << [u8(66), u8(77)] // BM
	put_u32_le(mut out, u32(14 + 40 + pixel_bytes))
	out << [u8(0), 0, 0, 0]
	put_u32_le(mut out, u32(14 + 40))
	// BITMAPINFOHEADER
	put_u32_le(mut out, 40)
	put_u32_le(mut out, u32(width))
	put_u32_le(mut out, u32(height)) // positive height: bottom-up
	out << [u8(1), 0] // planes
	out << [u8(32), 0] // bits per pixel
	put_u32_le(mut out, 0) // BI_RGB
	put_u32_le(mut out, u32(pixel_bytes))
	put_u32_le(mut out, 2835) // 72 dpi
	put_u32_le(mut out, 2835)
	put_u32_le(mut out, 0)
	put_u32_le(mut out, 0)
	for y := height - 1; y >= 0; y-- {
		for x in 0 .. width {
			i := (y * width + x) * 4
			out << [rgba[i + 2], rgba[i + 1], rgba[i], rgba[i + 3]]
		}
	}
	return out
}
