module core

// Shared big-endian byte helpers. The editor writes sfnt tables itself, so it
// reads and patches fixed offsets directly rather than through a table parser.

pub fn be16(data []u8, off int) int {
	return int(data[off]) * 256 + int(data[off + 1])
}

pub fn be32(data []u8, off int) u32 {
	return u32(data[off]) << 24 | u32(data[off + 1]) << 16 | u32(data[off + 2]) << 8 | u32(data[off + 3])
}

pub fn i16_at(data []u8, off int) int {
	v := be16(data, off)
	return if v >= 0x8000 { v - 0x10000 } else { v }
}

pub fn put_be16(mut out []u8, v int) {
	out << u8((v >> 8) & 0xff)
	out << u8(v & 0xff)
}

pub fn put_be32(mut out []u8, v u32) {
	out << u8((v >> 24) & 0xff)
	out << u8((v >> 16) & 0xff)
	out << u8((v >> 8) & 0xff)
	out << u8(v & 0xff)
}
