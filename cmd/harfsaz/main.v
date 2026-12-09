module main

import os
import json2
import harfara.font
import harfara.validate
import harfsaz.core

fn usage_text() string {
	return 'HarfSaz ${core.version} - font maker and editor

Usage:
  harfsaz info <font> [--json]
  harfsaz glyphs <font> [--json]
  harfsaz glyph <font> <gid|name|U+XXXX> [--json]
  harfsaz preview <font> <text> [-o out.png] [--size 32] [--rtl]
  harfsaz validate <font>
  harfsaz export <in> -o <out> [edits...]

Edits (repeatable, applied before export):
  --move gid:index:dx:dy     displace one outline point
  --advance gid=value       set one advance width
  --name id=text           set a name-table string (1 family, 2 style, ...)
  --metric kind=value      set ascender, descender or line_gap
  --map cp=gid             map a codepoint (decimal or 0x... or U+...)
'
}

struct Opts {
mut:
	input    string
	output   string
	text     string
	json     bool
	rtl      bool
	size     f64 = 32.0
	moves    []string
	advances []string
	names    []string
	metrics  []string
	maps     []string
}

fn main() {
	run() or {
		eprintln('harfsaz: ${err.msg()}')
		exit(1)
	}
}

fn run() ! {
	args := os.args[1..]
	if args.len == 0 || args[0] in ['-h', '--help', 'help'] {
		println(usage_text())
		return
	}
	cmd := args[0]
	opts := parse_opts(args[1..])!
	if opts.input == '' {
		return error('no font given')
	}
	match cmd {
		'info' { cmd_info(opts)! }
		'glyphs' { cmd_glyphs(opts)! }
		'glyph' { cmd_glyph(opts)! }
		'preview' { cmd_preview(opts)! }
		'validate' { cmd_validate(opts)! }
		'export' { cmd_export(opts)! }
		else { return error('unknown command ${cmd}') }
	}
}

fn parse_opts(args []string) !Opts {
	mut o := Opts{}
	mut positionals := []string{}
	mut i := 0
	for i < args.len {
		a := args[i]
		match a {
			'-o', '--output' {
				o.output = arg_after(args, i, a)!
				i++
			}
			'--json' { o.json = true }
			'--rtl' { o.rtl = true }
			'--size' {
				o.size = arg_after(args, i, a)!.f64()
				i++
			}
			'--move' {
				o.moves << arg_after(args, i, a)!
				i++
			}
			'--advance' {
				o.advances << arg_after(args, i, a)!
				i++
			}
			'--name' {
				o.names << arg_after(args, i, a)!
				i++
			}
			'--metric' {
				o.metrics << arg_after(args, i, a)!
				i++
			}
			'--map' {
				o.maps << arg_after(args, i, a)!
				i++
			}
			else {
				if a.starts_with('-') && a != '-' {
					return error('unknown flag ${a}')
				}
				positionals << a
			}
		}
		i++
	}
	if positionals.len > 0 {
		o.input = positionals[0]
	}
	if positionals.len > 1 {
		o.text = positionals[1]
	}
	return o
}

fn arg_after(args []string, i int, flag string) !string {
	if i + 1 >= args.len {
		return error('${flag} needs a value')
	}
	return args[i + 1]
}

fn cmd_info(o Opts) ! {
	doc := core.open_file(o.input)!
	s := doc.summary()
	if o.json {
		println(json2.encode(s))
		return
	}
	println('path:        ${s.path}')
	println('family:      ${s.family_name}')
	println('style:       ${s.style_name}')
	println('glyphs:      ${s.num_glyphs}')
	println('units/em:    ${s.units_per_em}')
	println('ascender:    ${s.ascender}')
	println('descender:   ${s.descender}')
	println('line gap:    ${s.line_gap}')
	println('edited:      ${s.edited_glyphs}')
}

fn cmd_glyphs(o Opts) ! {
	doc := core.open_file(o.input)!
	if o.json {
		println(json2.encode(doc.glyphs))
		return
	}
	for g in doc.glyphs {
		println('${g.gid}\t${g.name}\t${g.advance}\t${g.lsb}')
	}
}

fn parse_hex_u32(s string) !u32 {
	if s == '' {
		return error('empty hex number')
	}
	mut v := u32(0)
	for ch in s.bytes() {
		d := if ch >= 48 && ch <= 57 {
			int(ch) - 48
		} else if ch >= 97 && ch <= 102 {
			int(ch) - 87
		} else if ch >= 65 && ch <= 70 {
			int(ch) - 55
		} else {
			return error('bad hex digit ${ch.ascii_str()}')
		}
		v = v * 16 + u32(d)
	}
	return v
}

fn gid_of(doc &core.Document, token string) !u16 {
	if token.starts_with('U+') || token.starts_with('u+') {
		cp := parse_hex_u32(token[2..])!
		gid := doc.cmap[cp] or { return error('no glyph for U+${cp:04X}') }
		return gid
	}
	if token.int() > 0 || token == '0' {
		gid := token.int()
		if gid < 0 || gid >= doc.num_glyphs {
			return error('glyph ${gid} is outside 0..${doc.num_glyphs}')
		}
		return u16(gid)
	}
	for g in doc.glyphs {
		if g.name == token {
			return g.gid
		}
	}
	return error('no glyph named ${token}')
}

fn cmd_glyph(o Opts) ! {
	mut doc := core.open_file(o.input)!
	if o.text == '' {
		return error('glyph needs a glyph id or name')
	}
	gid := gid_of(doc, o.text)!
	outline := doc.outline(gid)!
	if o.json {
		println(json2.encode(outline))
		return
	}
	println('glyph ${gid}: ${outline.n_contours()} contours, ${outline.n_points()} points')
	for i, p in outline.points {
		kind := if p.on_curve { 'on ' } else { 'off' }
		println('  ${i}\t${kind}\t${p.x}\t${p.y}')
	}
}

fn cmd_preview(o Opts) ! {
	doc := core.open_file(o.input)!
	if o.text == '' {
		return error('preview needs text')
	}
	p := doc.render_preview(o.text, o.size, o.rtl)!
	if o.output == '' {
		return error('preview needs -o <out.png>')
	}
	os.write_file(o.output, p.png.bytestr())!
	println('wrote ${o.output} (${p.width}x${p.height})')
}

fn cmd_validate(o Opts) ! {
	sum := validate.validate_file(o.input)!
	println(sum.text())
	if sum.has_failures() {
		exit(1)
	}
}

fn cmd_export(o Opts) ! {
	if o.output == '' {
		return error('export needs -o <out>')
	}
	mut doc := core.open_file(o.input)!
	for spec in o.moves {
		parts := spec.split(':')
		if parts.len != 4 {
			return error('--move wants gid:index:dx:dy, got ${spec}')
		}
		gid := gid_of(doc, parts[0])!
		doc.move_point(gid, parts[1].int(), parts[2].int(), parts[3].int())!
	}
	for spec in o.advances {
		kv := spec.split('=')
		if kv.len != 2 {
			return error('--advance wants gid=value, got ${spec}')
		}
		gid := gid_of(doc, kv[0])!
		doc.set_advance(gid, u16(kv[1].int()))!
	}
	for spec in o.names {
		kv := spec.split('=')
		if kv.len != 2 {
			return error('--name wants id=text, got ${spec}')
		}
		doc.set_name(u16(kv[0].int()), kv[1])!
	}
	for spec in o.metrics {
		kv := spec.split('=')
		if kv.len != 2 {
			return error('--metric wants kind=value, got ${spec}')
		}
		doc.set_metric(kv[0], kv[1].int())!
	}
	for spec in o.maps {
		kv := spec.split('=')
		if kv.len != 2 {
			return error('--map wants cp=gid, got ${spec}')
		}
		cp := parse_cp(kv[0])!
		gid := gid_of(doc, kv[1])!
		doc.set_cmap(cp, gid)!
	}
	if o.output.to_lower().ends_with('.woff2') {
		data := doc.build()!
		woff2 := font.woff2_write(data)!
		os.write_file(o.output, woff2.bytestr())!
	} else {
		doc.export_file(o.output)!
	}
	println('wrote ${o.output}')
}

fn parse_cp(s string) !u32 {
	if s.starts_with('U+') || s.starts_with('u+') {
		return parse_hex_u32(s[2..])
	}
	if s.starts_with('0x') || s.starts_with('0X') {
		return parse_hex_u32(s[2..])
	}
	return s.u32()
}
