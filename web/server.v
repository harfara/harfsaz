module web

import net.http
import json2
import os
import sync
import time
import harfsaz.core
import harfara.font

const index_html = $embed_file('static/index.html')
const app_js = $embed_file('static/app.js')
const style_css = $embed_file('static/style.css')
const manifest_file = $embed_file('static/manifest.webmanifest')
const service_worker = $embed_file('static/sw.js')
const icon_192 = $embed_file('static/icon-192.png')
const icon_512 = $embed_file('static/icon-512.png')
const apple_icon = $embed_file('static/apple-touch-icon.png')

// Store keeps the open documents of one server process, shared by every
// worker thread behind a mutex. built caches each document's assembled font
// bytes for thumbnails and previews until the next edit.
pub struct Store {
mut:
	mu           sync.Mutex
	docs         map[string]core.Document
	built        map[string][]u8
	fonts        []FontFile
	fonts_loaded bool
}

// Handler serves the embedded frontend and the editing API.
pub struct Handler {
mut:
	store &Store
}

// new_handler returns a handler with an empty document store.
pub fn new_handler() Handler {
	store := &Store{
		docs:  map[string]core.Document{}
		built: map[string][]u8{}
	}
	return Handler{
		store: store
	}
}

// ApiError is the JSON body of a refused request.
pub struct ApiError {
pub:
	message string
}

// OpenResult answers a font upload: the session id, its summary and glyphs.
pub struct OpenResult {
pub:
	id      string
	summary core.DocSummary
	glyphs  []core.GlyphEntry
}

// Ok is the answer of an edit that has nothing else to report.
pub struct Ok {
pub:
	ok bool = true
}

// FontFile is one installed font the start dialog can offer.
pub struct FontFile {
pub:
	name string
	path string
}

struct PathReq {
pub mut:
	path string
}

struct AdvanceReq {
pub mut:
	gid     u16
	advance u16
}

struct MetricReq {
pub mut:
	kind  string
	value int
}

struct NameReq {
pub mut:
	name_id u16
	value   string
}

struct CmapReq {
pub mut:
	cp  u32
	gid u16
}

struct PreviewReq {
pub mut:
	text string
	size f64 = 32.0
	rtl  bool
}

fn (mut s Store) create(doc core.Document) string {
	s.mu.lock()
	defer { s.mu.unlock() }
	id := 'd${time.now().unix_nano()}'
	s.docs[id] = doc
	return id
}

fn response(body string, mime string) http.Response {
	mut res := http.Response{}
	res.status_code = 200
	res.header = http.new_header(key: .content_type, value: mime)
	res.body = body
	return res
}

fn json_response(body string) http.Response {
	return response(body, 'application/json')
}

fn error_response(message string) http.Response {
	mut res := http.Response{}
	res.status_code = 400
	res.header = http.new_header(key: .content_type, value: 'application/json')
	res.body = json2.encode(ApiError{
		message: message
	})
	return res
}

fn not_found() http.Response {
	mut res := http.Response{}
	res.status_code = 404
	res.header = http.new_header(key: .content_type, value: 'text/plain')
	res.body = 'not found'
	return res
}

// handle routes one request: the three embedded frontend files, or the API.
// Every response carries CORS headers so the same frontend works when it is
// hosted statically (GitHub Pages) and talks to a local harfsaz-web.
pub fn (mut h Handler) handle(req http.Request) http.Response {
	mut res := h.route(req)
	res.header.set(.access_control_allow_origin, '*')
	res.header.set(.access_control_allow_methods, 'GET, POST, PUT, OPTIONS')
	res.header.set(.access_control_allow_headers, 'content-type')
	res.header.set(.access_control_max_age, '86400')
	// Browsers gate a public page's request to a local server behind the
	// Private Network Access preflight; the local engine is the user's own.
	res.header.add_custom('Access-Control-Allow-Private-Network', 'true') or {}
	return res
}

fn (mut h Handler) route(req http.Request) http.Response {
	if req.method == .options {
		return response('', 'text/plain')
	}
	path := req.url.split('?')[0]
	if path == '' || path == '/' {
		return response(index_html.to_string(), 'text/html; charset=utf-8')
	}
	if path == '/app.js' {
		return response(app_js.to_string(), 'application/javascript; charset=utf-8')
	}
	if path == '/style.css' {
		return response(style_css.to_string(), 'text/css; charset=utf-8')
	}
	if path == '/manifest.webmanifest' {
		return response(manifest_file.to_string(), 'application/manifest+json')
	}
	if path == '/sw.js' {
		return response(service_worker.to_string(), 'application/javascript; charset=utf-8')
	}
	if path == '/icon-192.png' {
		return response(icon_192.to_bytes().bytestr(), 'image/png')
	}
	if path == '/icon-512.png' {
		return response(icon_512.to_bytes().bytestr(), 'image/png')
	}
	if path == '/apple-touch-icon.png' {
		return response(apple_icon.to_bytes().bytestr(), 'image/png')
	}
	segs := path.trim_left('/').split('/')
	if segs.len >= 2 && segs[0] == 'api' {
		if segs[1] == 'ping' {
			return json_response('{"ok":true}')
		}
		if segs[1] == 'fonts' {
			return h.api_fonts() or { error_response(err.msg()) }
		}
		if segs[1] == 'open-path' {
			return h.api_open_path(req) or { error_response(err.msg()) }
		}
		if segs[1] == 'open' {
			return h.api_open(req) or { error_response(err.msg()) }
		}
		if segs[1] == 'doc' && segs.len >= 3 {
			return h.api_doc(req, segs[2..]) or { error_response(err.msg()) }
		}
	}
	return not_found()
}

fn (mut h Handler) api_open(req http.Request) !http.Response {
	if req.method != .post {
		return error('open wants POST')
	}
	doc := core.open_bytes(req.data.bytes())!
	id := h.store.create(doc)
	return json_response(json2.encode(OpenResult{
		id:      id
		summary: doc.summary()
		glyphs:  doc.glyphs
	}))
}

const font_exts = ['.ttf', '.otf', '.woff', '.woff2', '.ttc']

// font_dirs are the platform font directories the start dialog lists.
fn font_dirs() []string {
	mut dirs := []string{}
	$if windows {
		dirs << 'C:\\Windows\\Fonts'
		if local := os.getenv_opt('LOCALAPPDATA') {
			dirs << os.join_path(local, 'Microsoft', 'Windows', 'Fonts')
		}
	}
	$if macos {
		dirs << '/System/Library/Fonts'
		dirs << '/Library/Fonts'
		dirs << os.join_path(os.home_dir(), 'Library', 'Fonts')
	}
	$if linux {
		dirs << '/usr/share/fonts'
		dirs << '/usr/local/share/fonts'
		dirs << os.join_path(os.home_dir(), '.fonts')
		dirs << os.join_path(os.home_dir(), '.local', 'share', 'fonts')
	}
	return dirs
}

// scan_fonts lists every font file under the platform font directories.
fn scan_fonts() []FontFile {
	mut out := []FontFile{}
	mut seen := map[string]bool{}
	for dir in font_dirs() {
		if !os.is_dir(dir) {
			continue
		}
		for ext in font_exts {
			for path in os.walk_ext(dir, ext, os.WalkParams{}) {
				if seen[path] {
					continue
				}
				seen[path] = true
				out << FontFile{
					name: os.file_name(path)
					path: path
				}
			}
		}
	}
	out.sort_with_compare(fn (a &FontFile, b &FontFile) int {
		if a.name < b.name {
			return -1
		}
		if a.name > b.name {
			return 1
		}
		return 0
	})
	return out
}

// is_font_path accepts only font files inside a platform font directory, so
// the open-path endpoint cannot read arbitrary files.
fn is_font_path(path string) bool {
	if path.contains('..') {
		return false
	}
	if os.file_ext(path).to_lower() !in font_exts {
		return false
	}
	for dir in font_dirs() {
		if path.starts_with(dir) {
			return true
		}
	}
	return false
}

fn (mut h Handler) api_fonts() !http.Response {
	h.store.mu.lock()
	defer { h.store.mu.unlock() }
	if !h.store.fonts_loaded {
		h.store.fonts = scan_fonts()
		h.store.fonts_loaded = true
	}
	return json_response(json2.encode(h.store.fonts))
}

fn (mut h Handler) api_open_path(req http.Request) !http.Response {
	if req.method != .post {
		return error('open-path wants POST')
	}
	body := json2.decode[PathReq](req.data)!
	if !is_font_path(body.path) {
		return error('${body.path} is not an installed font path')
	}
	data := os.read_bytes(body.path)!
	doc := core.open_bytes(data)!
	id := h.store.create(doc)
	return json_response(json2.encode(OpenResult{
		id:      id
		summary: doc.summary()
		glyphs:  doc.glyphs
	}))
}

fn (mut h Handler) api_doc(req http.Request, rest []string) !http.Response {
	id := rest[0]
	h.store.mu.lock()
	defer { h.store.mu.unlock() }
	mut doc := h.store.docs[id] or { return error('unknown document ${id}') }
	if req.method != .get {
		h.store.built.delete(id)
	}
	res := h.doc_request(req, rest, mut doc) or { return err }
	h.store.docs[id] = doc
	return res
}

fn (mut h Handler) doc_request(req http.Request, rest []string, mut doc core.Document) !http.Response {
	if rest.len == 1 {
		return json_response(json2.encode(doc.summary()))
	}
	match rest[1] {
		'glyphs' {
			return json_response(json2.encode(doc.glyphs))
		}
		'glyph' {
			if rest.len < 3 {
				return error('glyph needs a glyph id')
			}
			gid := u16(rest[2].int())
			if rest.len >= 4 && rest[3] == 'thumb.png' {
				data := h.built_bytes(rest[0], doc)!
				thumb := core.render_glyph_ink(data, gid, 28.0)!
				png := core.encode_png_rgba(thumb.width, thumb.height, thumb.rgba)!
				return response(png.bytestr(), 'image/png')
			}
			if req.method == .put {
				o := json2.decode[core.Outline](req.data)!
				doc.set_outline(o)!
				return json_response(json2.encode(o))
			}
			o := doc.outline(gid)!
			return json_response(json2.encode(o))
		}
		'advance' {
			a := json2.decode[AdvanceReq](req.data)!
			doc.set_advance(a.gid, a.advance)!
			return json_response(json2.encode(Ok{}))
		}
		'metric' {
			m := json2.decode[MetricReq](req.data)!
			doc.set_metric(m.kind, m.value)!
			return json_response(json2.encode(doc.summary()))
		}
		'name' {
			n := json2.decode[NameReq](req.data)!
			doc.set_name(n.name_id, n.value)!
			return json_response(json2.encode(doc.summary()))
		}
		'cmap' {
			c := json2.decode[CmapReq](req.data)!
			doc.set_cmap(c.cp, c.gid)!
			return json_response(json2.encode(Ok{}))
		}
		'undo', 'redo' {
			if rest[1] == 'undo' {
				doc.undo()!
			} else {
				doc.redo()!
			}
			return json_response(json2.encode(doc.summary()))
		}
		'preview' {
			p := json2.decode[PreviewReq](req.data)!
			preview := doc.render_preview(p.text, p.size, p.rtl)!
			return response(preview.png.bytestr(), 'image/png')
		}
		'export' {
			if rest.len < 3 {
				return error('export needs a format')
			}
			sfnt := doc.build()!
			if rest[2] == 'woff2' {
				woff2 := font.woff2_write(sfnt)!
				return font_response(woff2, 'font/woff2')
			}
			if rest[2] != 'ttf' {
				return error('unknown export format ${rest[2]}')
			}
			return font_response(sfnt, 'font/ttf')
		}
		else {
			return error('unknown document request ${rest[1]}')
		}
	}
}

// built_bytes is the document's assembled font, cached until the next edit.
fn (mut h Handler) built_bytes(id string, doc core.Document) ![]u8 {
	if cached := h.store.built[id] {
		return cached
	}
	data := doc.build()!
	h.store.built[id] = data
	return data
}

fn font_response(data []u8, mime string) http.Response {
	mut res := http.Response{}
	res.status_code = 200
	res.header = http.new_header(key: .content_type, value: mime)
	res.body = data.bytestr()
	return res
}
