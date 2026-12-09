module core

import compress.deflate

// A minimal PNG writer: 8-bit RGBA, no interlacing, IDAT through V's zlib
// compressor with a stored-block fallback. Filtering is "none", so the
// encoder stays dependency-free and byte-exact.

fn crc32(data []u8) u32 {
	mut crc := u32(0xffffffff)
	for b in data {
		crc ^= u32(b)
		for _ in 0 .. 8 {
			if crc & 1 != 0 {
				crc = (crc >> 1) ^ u32(0xEDB88320)
			} else {
				crc >>= 1
			}
		}
	}
	return crc ^ u32(0xffffffff)
}

fn adler32(data []u8) u32 {
	mut a := u32(1)
	mut b := u32(0)
	for x in data {
		a = (a + u32(x)) % 65521
		b = (b + a) % 65521
	}
	return (b << 16) | a
}

fn zlib_stored(data []u8) []u8 {
	mut out := []u8{}
	out << u8(0x78)
	out << u8(0x01)
	mut i := 0
	for {
		remaining := data.len - i
		n := if remaining > 65535 { 65535 } else { remaining }
		last := i + n >= data.len
		out << if last { u8(1) } else { u8(0) }
		out << u8(n & 0xff)
		out << u8((n >> 8) & 0xff)
		inv := ~n
		out << u8(inv & 0xff)
		out << u8((inv >> 8) & 0xff)
		out << data[i..i + n]
		i += n
		if last {
			break
		}
	}
	a := adler32(data)
	out << u8(a >> 24)
	out << u8(a >> 16)
	out << u8(a >> 8)
	out << u8(a)
	return out
}

fn zlib_stream(data []u8) []u8 {
	return deflate.compress_zlib(data) or { zlib_stored(data) }
}

fn png_chunk(mut out []u8, kind string, data []u8) {
	put_be32(mut out, u32(data.len))
	mut payload := []u8{}
	payload << kind.bytes()
	payload << data
	out << payload
	put_be32(mut out, crc32(payload))
}

// encode_png_rgba encodes a row-major RGBA pixel buffer as a PNG.
pub fn encode_png_rgba(width int, height int, rgba []u8) ![]u8 {
	if width <= 0 || height <= 0 {
		return error('png: image is ${width}x${height}')
	}
	if rgba.len != width * height * 4 {
		return error('png: pixel buffer is ${rgba.len} bytes, want ${width * height * 4}')
	}
	mut raw := []u8{cap: height * (width * 4 + 1)}
	for y in 0 .. height {
		raw << u8(0) // filter: none
		raw << rgba[y * width * 4..(y + 1) * width * 4]
	}
	mut out := []u8{}
	out << [u8(0x89), 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
	mut ihdr := []u8{}
	put_be32(mut ihdr, u32(width))
	put_be32(mut ihdr, u32(height))
	ihdr << u8(8) // bit depth
	ihdr << u8(6) // colour type: RGBA
	ihdr << u8(0) // compression
	ihdr << u8(0) // filter
	ihdr << u8(0) // interlace
	png_chunk(mut out, 'IHDR', ihdr)
	png_chunk(mut out, 'IDAT', zlib_stream(raw))
	png_chunk(mut out, 'IEND', []u8{})
	return out
}
