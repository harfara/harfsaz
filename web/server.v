module web

import net.http
import json2
import time
import harfsaz.core
import harfara.font

const index_html = $embed_file('static/index.html')
const app_js = $embed_file('static/app.js')
const style_css = $embed_file('static/style.css')

// Store keeps the open documents of one server process. The server runs a
// single worker (see cmd/harfsaz-web), so no lock is needed; every request is
// handled one at a time.
pub struct Store {
mut:
	docs map[string]core.Document
}

// Handler serves the embedded frontend and the editing API.
pub struct Handler {
mut:
	store Store
}

// new_handler returns a handler with an empty document store.
pub fn new_handler() Handler {
	return Handler{
		store: Store{
			docs: map[string]core.Document{}
		}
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
	segs := path.trim_left('/').split('/')
	if segs.len >= 2 && segs[0] == 'api' {
		if segs[1] == 'ping' {
			return json_response('{"ok":true}')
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

fn (mut h Handler) api_doc(req http.Request, rest []string) !http.Response {
	id := rest[0]
	mut doc := h.store.docs[id] or { return error('unknown document ${id}') }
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
			if req.method == .put {
				o := json2.decode[core.Outline](req.data)!
				doc.set_outline(o)!
				h.store.docs[id] = doc
				return json_response(json2.encode(o))
			}
			o := doc.outline(gid)!
			return json_response(json2.encode(o))
		}
		'advance' {
			a := json2.decode[AdvanceReq](req.data)!
			doc.set_advance(a.gid, a.advance)!
			h.store.docs[id] = doc
			return json_response(json2.encode(Ok{}))
		}
		'metric' {
			m := json2.decode[MetricReq](req.data)!
			doc.set_metric(m.kind, m.value)!
			h.store.docs[id] = doc
			return json_response(json2.encode(doc.summary()))
		}
		'name' {
			n := json2.decode[NameReq](req.data)!
			doc.set_name(n.name_id, n.value)!
			h.store.docs[id] = doc
			return json_response(json2.encode(doc.summary()))
		}
		'cmap' {
			c := json2.decode[CmapReq](req.data)!
			doc.set_cmap(c.cp, c.gid)!
			h.store.docs[id] = doc
			return json_response(json2.encode(Ok{}))
		}
		'undo', 'redo' {
			if rest[1] == 'undo' {
				doc.undo()!
			} else {
				doc.redo()!
			}
			h.store.docs[id] = doc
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

fn font_response(data []u8, mime string) http.Response {
	mut res := http.Response{}
	res.status_code = 200
	res.header = http.new_header(key: .content_type, value: mime)
	res.body = data.bytestr()
	return res
}
