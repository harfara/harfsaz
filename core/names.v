module core

// Name-table reading and rewriting. The editor keeps every record it does not
// understand byte-for-byte and replaces only the Windows English records for
// the name IDs it edits.

pub struct NameRecord {
pub mut:
	platform u16
	encoding u16
	language u16
	name_id  u16
	value    []u8 // raw bytes as stored: UTF-16BE on platform 3, else the legacy encoding
}

// decode_utf16be turns a UTF-16BE byte string into V text, joining surrogate
// pairs.
pub fn decode_utf16be(b []u8) string {
	mut runes := []rune{cap: b.len / 2}
	mut i := 0
	for i + 1 < b.len {
		mut c := u32(b[i]) << 8 | u32(b[i + 1])
		i += 2
		if c >= 0xD800 && c <= 0xDBFF && i + 1 < b.len {
			lo := u32(b[i]) << 8 | u32(b[i + 1])
			if lo >= 0xDC00 && lo <= 0xDFFF {
				c = 0x10000 + ((c - 0xD800) << 10) + (lo - 0xDC00)
				i += 2
			}
		}
		runes << rune(c)
	}
	return runes.string()
}

// encode_utf16be turns V text into the UTF-16BE byte string the Windows name
// records store.
pub fn encode_utf16be(s string) []u8 {
	mut out := []u8{cap: s.len * 2}
	for r in s.runes() {
		c := u32(r)
		if c < 0x10000 {
			out << u8(c >> 8)
			out << u8(c & 0xff)
		} else {
			v := c - 0x10000
			hi := u32(0xD800) + (v >> 10)
			lo := u32(0xDC00) + (v & 0x3FF)
			out << u8(hi >> 8)
			out << u8(hi & 0xff)
			out << u8(lo >> 8)
			out << u8(lo & 0xff)
		}
	}
	return out
}

// name_value is the text of one record, decoded by platform convention.
pub fn (r NameRecord) text() string {
	if r.platform == 3 {
		return decode_utf16be(r.value)
	}
	return r.value.bytestr()
}

// parse_name_table reads every record of a format 0 or 1 name table. Format 1
// language-tag records are not exposed; editing a format 1 table is refused
// later rather than silently dropping them.
pub fn parse_name_table(data []u8) ![]NameRecord {
	if data.len < 6 {
		return error('name: table is ${data.len} bytes, too short for a header')
	}
	format := be16(data, 0)
	if format != 0 && format != 1 {
		return error('name: unsupported format ${format}')
	}
	count := be16(data, 2)
	storage := be16(data, 4)
	mut records := []NameRecord{cap: count}
	for i in 0 .. count {
		rec := 6 + i * 12
		if rec + 12 > data.len {
			return error('name: record ${i} runs past the table')
		}
		length := be16(data, rec + 8)
		offset := be16(data, rec + 10)
		start := storage + offset
		if start + length > data.len {
			return error('name: record ${i} string runs past the table')
		}
		records << NameRecord{
			platform: u16(be16(data, rec))
			encoding: u16(be16(data, rec + 2))
			language: u16(be16(data, rec + 4))
			name_id:  u16(be16(data, rec + 6))
			value:    data[start..start + length].clone()
		}
	}
	return records
}

// name_table_format reports the format of a raw name table.
pub fn name_table_format(data []u8) !int {
	if data.len < 6 {
		return error('name: table is ${data.len} bytes, too short for a header')
	}
	return be16(data, 0)
}

// rebuild_name_table writes the records back as a format 0 table.
pub fn rebuild_name_table(records []NameRecord) []u8 {
	mut storage := []u8{}
	mut offsets := []int{cap: records.len}
	for r in records {
		offsets << storage.len
		storage << r.value
	}
	mut out := []u8{}
	put_be16(mut out, 0) // format 0
	put_be16(mut out, records.len)
	put_be16(mut out, 6 + records.len * 12)
	for i, r in records {
		put_be16(mut out, int(r.platform))
		put_be16(mut out, int(r.encoding))
		put_be16(mut out, int(r.language))
		put_be16(mut out, int(r.name_id))
		put_be16(mut out, r.value.len)
		put_be16(mut out, offsets[i])
	}
	out << storage
	return out
}

// name_records returns the records of a raw name table, or an error.
pub fn name_records(data []u8) ![]NameRecord {
	return parse_name_table(data)
}

// set_name_record replaces the Windows English record for name_id, adding one
// when the table has none. Other platform records are kept as they are.
pub fn set_name_record(mut records []NameRecord, name_id u16, value string) {
	encoded := encode_utf16be(value)
	mut found := false
	for i in 0 .. records.len {
		r := records[i]
		if r.name_id == name_id && r.platform == 3 && (r.encoding == 1 || r.encoding == 10)
			&& r.language == 0x409 {
			records[i].value = encoded
			found = true
		}
	}
	if !found {
		records << NameRecord{
			platform: u16(3)
			encoding: u16(1)
			language: u16(0x409)
			name_id:  name_id
			value:    encoded
		}
	}
}
