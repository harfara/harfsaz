'use strict';

const SVG_NS = 'http://www.w3.org/2000/svg';
const VIEW = 1000;

const state = {
  id: null,
  summary: null,
  glyphs: [],
  gid: 0,
  outline: null,
  selected: -1,
  transform: { s: 1, tx: 0, ty: 0 },
  fit: { s: 1, tx: 0, ty: 0 },
  dragging: -1,
  panning: null,
  rev: 0,
  fonts: [],
  previewUrl: null,
  previewTimer: 0,
  toastTimer: 0,
};

const $ = (id) => document.getElementById(id);

// The API lives on the same origin when harfsaz-web serves the page, and on
// the local engine when this frontend is hosted statically (GitHub Pages).
const API_BASE = (location.hostname === 'localhost' || location.hostname === '127.0.0.1') ? '' : 'http://127.0.0.1:8060';

function toast(message, isError = false) {
  const el = $('toast');
  el.textContent = message;
  el.className = isError ? 'show err' : 'show';
  clearTimeout(state.toastTimer);
  state.toastTimer = setTimeout(() => { el.className = ''; }, 3200);
}

async function checkBackend() {
  const banner = $('banner');
  try {
    const res = await fetch(`${API_BASE}/api/ping`);
    if (!res.ok) throw new Error();
    banner.style.display = 'none';
  } catch (e) {
    banner.textContent = 'The font engine runs locally: start harfsaz-web on http://127.0.0.1:8060 to edit fonts on this page.';
    banner.style.display = 'block';
  }
}

async function api(path, opts = {}) {
  const res = await fetch(API_BASE + path, opts);
  if (!res.ok) {
    const text = await res.text();
    let msg = text;
    try { const j = JSON.parse(text); if (j.message) msg = j.message; } catch (e) { /* plain text */ }
    throw new Error(msg);
  }
  const ct = res.headers.get('content-type') || '';
  if (ct.includes('application/json')) return res.json();
  return res;
}

function jsonOpts(method, body) {
  return { method, headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) };
}

/* ---------- opening ---------- */

async function openFile(file) {
  try {
    const buf = await file.arrayBuffer();
    const data = await api('/api/open', { method: 'POST', body: buf });
    adoptDocument(data);
  } catch (e) {
    toast(e.message, true);
  }
}

function adoptDocument(data) {
  state.id = data.id;
  state.summary = data.summary;
  state.glyphs = data.glyphs;
  state.selected = -1;
  state.rev = 0;
  $('family').value = data.summary.family_name;
  $('style').value = data.summary.style_name;
  setEnabled(true);
  renderSummary();
  renderGlyphList();
  const first = state.glyphs.find((g) => g.gid > 0) || state.glyphs[0];
  if (first) selectGlyph(first.gid);
  schedulePreview();
  hideStart();
  toast(`opened ${data.summary.family_name} ${data.summary.style_name} - ${data.summary.num_glyphs} glyphs`);
}

/* ---------- start dialog ---------- */

function showStart() {
  $('start').classList.add('show');
}

function hideStart() {
  $('start').classList.remove('show');
}

async function loadFontList() {
  const list = $('font-list');
  list.innerHTML = '';
  const loading = document.createElement('div');
  loading.className = 'hint pad';
  loading.textContent = 'Loading installed fonts...';
  list.appendChild(loading);
  try {
    state.fonts = await api('/api/fonts');
    renderFontList();
  } catch (e) {
    list.innerHTML = '';
    const note = document.createElement('div');
    note.className = 'hint pad';
    note.textContent = 'Cannot reach the local font engine. Start harfsaz-web on 127.0.0.1:8060, then refresh.';
    list.appendChild(note);
  }
}

function renderFontList() {
  const q = $('font-search').value.trim().toLowerCase();
  const list = $('font-list');
  list.innerHTML = '';
  const frag = document.createDocumentFragment();
  let shown = 0;
  for (const f of state.fonts) {
    if (q && !f.name.toLowerCase().includes(q)) continue;
    if (shown >= 500) break;
    const row = document.createElement('button');
    row.className = 'font-row';
    const name = document.createElement('span');
    name.className = 'fname';
    name.textContent = f.name;
    const dir = document.createElement('span');
    dir.className = 'fpath';
    dir.textContent = f.path;
    row.append(name, dir);
    row.addEventListener('click', () => openFontPath(f.path));
    frag.appendChild(row);
    shown++;
  }
  if (shown === 0) {
    const none = document.createElement('div');
    none.className = 'hint pad';
    none.textContent = 'No installed font matches.';
    frag.appendChild(none);
  }
  list.appendChild(frag);
}

async function openFontPath(path) {
  try {
    const data = await api('/api/open-path', jsonOpts('POST', { path }));
    adoptDocument(data);
  } catch (e) {
    toast(e.message, true);
  }
}

function setEnabled(on) {
  for (const id of ['undo', 'redo', 'export', 'export-woff2', 'apply-map']) $(id).disabled = !on;
}

/* ---------- summary and inspector ---------- */

async function refreshSummary() {
  if (!state.id) return;
  state.summary = await api(`/api/doc/${state.id}`);
  renderSummary();
}

function renderSummary() {
  const s = state.summary;
  if (!s) return;
  $('font-meta').textContent = `${s.family_name} ${s.style_name} · upem ${s.units_per_em} · ${s.edited_glyphs} edited`;
  $('ascender').value = s.ascender;
  $('descender').value = s.descender;
  $('line-gap').value = s.line_gap;
  $('undo').disabled = !s.can_undo;
  $('redo').disabled = !s.can_redo;
  for (const id of ['ascender', 'descender', 'line-gap', 'apply-ascender', 'apply-descender', 'apply-line-gap']) $(id).disabled = false;
}

/* ---------- glyph grid ---------- */

function thumbUrl(gid) {
  return `${API_BASE}/api/doc/${state.id}/glyph/${gid}/thumb.png?rev=${state.rev}`;
}

function renderGlyphList() {
  const q = $('search').value.trim().toLowerCase();
  const list = $('glyph-list');
  list.innerHTML = '';
  const frag = document.createDocumentFragment();
  let shown = 0;
  for (const g of state.glyphs) {
    if (q && !(g.name.toLowerCase().includes(q) || String(g.gid) === q)) continue;
    if (shown >= 2000) break;
    frag.appendChild(glyphCell(g));
    shown++;
  }
  list.appendChild(frag);
  $('glyph-count').textContent = q ? `${shown}` : `${state.glyphs.length}`;
}

function glyphCell(g) {
  const row = document.createElement('div');
  row.className = 'glyph-row' + (g.gid === state.gid ? ' active' : '');
  row.dataset.gid = g.gid;
  row.title = `${g.name} (gid ${g.gid})`;
  const img = document.createElement('img');
  img.className = 'gthumb';
  img.loading = 'lazy';
  img.alt = '';
  img.src = thumbUrl(g.gid);
  const name = document.createElement('span');
  name.className = 'gname';
  name.textContent = g.name;
  row.append(img, name);
  row.addEventListener('click', () => selectGlyph(g.gid));
  return row;
}

function markActive(gid) {
  for (const el of document.querySelectorAll('.glyph-row')) {
    el.classList.toggle('active', Number(el.dataset.gid) === gid);
  }
  const active = document.querySelector('.glyph-row.active');
  if (active) active.scrollIntoView({ block: 'nearest' });
}

function glyphEntry(gid) {
  return state.glyphs.find((g) => g.gid === gid);
}

async function selectGlyph(gid) {
  try {
    state.outline = await api(`/api/doc/${state.id}/glyph/${gid}`);
    state.gid = gid;
    state.selected = -1;
    const entry = glyphEntry(gid);
    $('glyph-title').textContent = `glyph ${gid}${entry ? ' - ' + entry.name : ''}`;
    $('advance').value = entry ? entry.advance : 0;
    $('advance').disabled = false;
    $('apply-advance').disabled = false;
    $('map-gid').value = gid;
    $('map-gid').disabled = false;
    $('apply-map').disabled = false;
    markActive(gid);
    draw(false);
    updatePointControls();
  } catch (e) {
    toast(e.message, true);
  }
}

/* ---------- canvas ---------- */

function mid(a, b) {
  return { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 };
}

function contourPath(points, start, end) {
  const n = end - start + 1;
  const pt = (i) => points[start + ((i % n) + n) % n];
  let first = -1;
  for (let i = 0; i < n; i++) if (pt(i).on_curve) { first = i; break; }
  let d = '';
  let begin;
  if (first === -1) {
    begin = mid(pt(0), pt(1));
    first = 0;
  } else {
    begin = { x: pt(first).x, y: pt(first).y };
  }
  d += `M ${begin.x} ${begin.y} `;
  let i = first;
  let steps = 0;
  while (steps < n) {
    const p1 = pt(i + 1);
    const p2 = pt(i + 2);
    if (p1.on_curve) {
      d += `L ${p1.x} ${p1.y} `;
      i += 1; steps += 1;
    } else if (p2.on_curve) {
      d += `Q ${p1.x} ${p1.y} ${p2.x} ${p2.y} `;
      i += 2; steps += 2;
    } else {
      const m = mid(p1, p2);
      d += `Q ${p1.x} ${p1.y} ${m.x} ${m.y} `;
      i += 1; steps += 1;
    }
  }
  return d + 'Z ';
}

function outlineToPath(o) {
  let d = '';
  let start = 0;
  for (const end of o.end_pts) {
    d += contourPath(o.points, start, end);
    start = end + 1;
  }
  return d;
}

function fitTransform(o) {
  let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
  for (const p of o.points) {
    x0 = Math.min(x0, p.x); x1 = Math.max(x1, p.x);
    y0 = Math.min(y0, p.y); y1 = Math.max(y1, p.y);
  }
  const w = Math.max(x1 - x0, 50), h = Math.max(y1 - y0, 50);
  const pad = 120;
  const s = Math.min((VIEW - 2 * pad) / w, (VIEW - 2 * pad) / h);
  return { s, tx: (VIEW - w * s) / 2 - x0 * s, ty: (VIEW - h * s) / 2 + y1 * s };
}

function draw(keepTransform) {
  const svg = $('canvas');
  while (svg.firstChild) svg.removeChild(svg.firstChild);
  const o = state.outline;
  $('empty-state').classList.toggle('hidden', !!o);
  if (!o || o.points.length === 0) {
    state.transform = { s: 1, tx: 0, ty: 0 };
    updateZoomLabel();
    return;
  }
  if (!keepTransform) {
    state.transform = fitTransform(o);
    state.fit = { ...state.transform };
  }
  const t = state.transform;
  const g = document.createElementNS(SVG_NS, 'g');
  g.setAttribute('transform', `translate(${t.tx} ${t.ty}) scale(${t.s} ${-t.s})`);
  const path = document.createElementNS(SVG_NS, 'path');
  path.setAttribute('d', outlineToPath(o));
  path.setAttribute('class', 'outline');
  g.appendChild(path);
  const r = 6 / t.s;
  o.points.forEach((p, i) => {
    const c = document.createElementNS(SVG_NS, 'circle');
    c.setAttribute('cx', p.x);
    c.setAttribute('cy', p.y);
    c.setAttribute('r', r);
    c.setAttribute('class', `pt ${p.on_curve ? 'on' : 'off'}${i === state.selected ? ' sel' : ''}`);
    c.addEventListener('pointerdown', (ev) => {
      ev.preventDefault();
      ev.stopPropagation();
      state.selected = i;
      draw(true);
      updatePointControls();
      startDrag(i);
    });
    g.appendChild(c);
  });
  svg.appendChild(g);
  updateZoomLabel();
}

function updateZoomLabel() {
  const pct = state.fit.s > 0 ? Math.round((state.transform.s / state.fit.s) * 100) : 100;
  $('zoom-label').textContent = `${pct}%`;
}

function clientToSvg(ev) {
  const r = $('canvas').getBoundingClientRect();
  const size = Math.min(r.width, r.height);
  const offX = r.left + (r.width - size) / 2;
  const offY = r.top + (r.height - size) / 2;
  return { x: ((ev.clientX - offX) / size) * VIEW, y: ((ev.clientY - offY) / size) * VIEW };
}

function clientToFont(ev) {
  const p = clientToSvg(ev);
  const t = state.transform;
  return { x: (p.x - t.tx) / t.s, y: (t.ty - p.y) / t.s };
}

function zoomAt(sx, sy, factor) {
  const t = state.transform;
  const s = t.s * factor;
  if (s < 1e-4 || s > 1e4) return;
  state.transform = {
    s,
    tx: sx - (sx - t.tx) * factor,
    ty: sy - (sy - t.ty) * factor,
  };
  draw(true);
}

function zoomBy(factor) {
  zoomAt(VIEW / 2, VIEW / 2, factor);
}

/* ---------- dragging and panning ---------- */

function startDrag(index) {
  state.dragging = index;
  const move = (ev) => {
    if (state.dragging !== index) return;
    const p = state.outline.points[index];
    const q = clientToFont(ev);
    p.x = Math.round(q.x);
    p.y = Math.round(q.y);
    draw(true);
    updatePointControls();
  };
  const up = async () => {
    window.removeEventListener('pointermove', move);
    window.removeEventListener('pointerup', up);
    state.dragging = -1;
    await saveOutline();
  };
  window.addEventListener('pointermove', move);
  window.addEventListener('pointerup', up);
}

$('canvas').addEventListener('pointerdown', (ev) => {
  if (!state.outline) return;
  const start = clientToSvg(ev);
  state.panning = { start, tx: state.transform.tx, ty: state.transform.ty, moved: false };
  $('canvas').classList.add('panning');
  const move = (e) => {
    if (!state.panning) return;
    const p = clientToSvg(e);
    state.transform.tx = state.panning.tx + (p.x - state.panning.start.x);
    state.transform.ty = state.panning.ty + (p.y - state.panning.start.y);
    state.panning.moved = true;
    draw(true);
  };
  const up = () => {
    state.panning = null;
    $('canvas').classList.remove('panning');
    window.removeEventListener('pointermove', move);
    window.removeEventListener('pointerup', up);
  };
  window.addEventListener('pointermove', move);
  window.addEventListener('pointerup', up);
});

$('canvas').addEventListener('wheel', (ev) => {
  if (!state.outline) return;
  ev.preventDefault();
  const p = clientToSvg(ev);
  zoomAt(p.x, p.y, ev.deltaY < 0 ? 1.15 : 1 / 1.15);
}, { passive: false });

/* ---------- outline edits ---------- */

async function saveOutline() {
  const o = state.outline;
  try {
    state.outline = await api(
      `/api/doc/${state.id}/glyph/${o.gid}`,
      jsonOpts('PUT', { gid: o.gid, points: o.points, end_pts: o.end_pts }),
    );
    draw(true);
    await refreshSummary();
    schedulePreview();
    state.rev++;
    const rowImg = document.querySelector(`.glyph-row[data-gid="${o.gid}"] img`);
    if (rowImg) rowImg.src = thumbUrl(o.gid);
  } catch (e) {
    toast(e.message, true);
  }
}

function updatePointControls() {
  const has = state.selected >= 0;
  for (const id of ['toggle-point', 'add-point', 'delete-point']) $(id).disabled = !has;
  $('point-x').disabled = !has;
  $('point-y').disabled = !has;
  $('apply-point').disabled = !has;
  const p = has ? state.outline.points[state.selected] : null;
  if (p) {
    $('point-info').textContent = `#${state.selected} · ${p.on_curve ? 'on-curve' : 'off-curve'}`;
    $('point-x').value = p.x;
    $('point-y').value = p.y;
  } else {
    $('point-info').textContent = 'none selected';
    $('point-x').value = '';
    $('point-y').value = '';
  }
}

function applyPoint() {
  const i = state.selected;
  if (i < 0) return;
  const p = state.outline.points[i];
  const x = parseInt($('point-x').value, 10);
  const y = parseInt($('point-y').value, 10);
  if (!Number.isFinite(x) || !Number.isFinite(y)) return;
  p.x = x;
  p.y = y;
  saveOutline();
}

function togglePoint() {
  const i = state.selected;
  if (i < 0) return;
  state.outline.points[i].on_curve = !state.outline.points[i].on_curve;
  saveOutline();
}

function addPoint() {
  const i = state.selected;
  if (i < 0) return;
  const o = state.outline;
  const p = o.points[i];
  o.points.splice(i + 1, 0, { x: p.x + 20, y: p.y + 20, on_curve: true });
  for (let k = 0; k < o.end_pts.length; k++) if (o.end_pts[k] >= i + 1) o.end_pts[k]++;
  state.selected = i + 1;
  saveOutline();
}

function deletePoint() {
  const i = state.selected;
  if (i < 0) return;
  const o = state.outline;
  o.points.splice(i, 1);
  const ends = [];
  let prev = -1;
  for (const e of o.end_pts) {
    if (e > i) ends.push(e - 1);
    else if (e < i) ends.push(e);
    else if (i - prev - 1 > 0) ends.push(i - 1);
    prev = e;
  }
  o.end_pts = ends;
  state.selected = -1;
  saveOutline();
}

async function nudgePoint(dx, dy) {
  const i = state.selected;
  if (i < 0) return;
  state.outline.points[i].x += dx;
  state.outline.points[i].y += dy;
  draw(true);
  updatePointControls();
  await saveOutline();
}

/* ---------- document commands ---------- */

async function setAdvance() {
  const adv = parseInt($('advance').value, 10);
  if (!Number.isFinite(adv)) return;
  try {
    await api(`/api/doc/${state.id}/advance`, jsonOpts('PUT', { gid: state.gid, advance: adv }));
    const entry = glyphEntry(state.gid);
    if (entry) entry.advance = adv;
    await refreshSummary();
    schedulePreview();
  } catch (e) { toast(e.message, true); }
}

async function setMetric(kind, inputId) {
  const value = parseInt($(inputId).value, 10);
  if (!Number.isFinite(value)) return;
  try {
    state.summary = await api(`/api/doc/${state.id}/metric`, jsonOpts('PUT', { kind, value }));
    renderSummary();
    schedulePreview();
  } catch (e) { toast(e.message, true); }
}

async function applyNames() {
  try {
    const family = $('family').value.trim();
    const style = $('style').value.trim();
    if (family) await api(`/api/doc/${state.id}/name`, jsonOpts('PUT', { name_id: 1, value: family }));
    if (style) await api(`/api/doc/${state.id}/name`, jsonOpts('PUT', { name_id: 2, value: style }));
    await refreshSummary();
    toast('names applied');
  } catch (e) { toast(e.message, true); }
}

function parseCp(s) {
  s = s.trim();
  if (/^u\+/i.test(s)) return parseInt(s.slice(2), 16);
  if (/^0x/i.test(s)) return parseInt(s.slice(2), 16);
  return parseInt(s, 10);
}

async function applyMap() {
  const cp = parseCp($('map-cp').value);
  const gid = parseInt($('map-gid').value, 10);
  if (!Number.isFinite(cp) || !Number.isFinite(gid)) return;
  try {
    await api(`/api/doc/${state.id}/cmap`, jsonOpts('PUT', { cp, gid }));
    await refreshSummary();
    toast(`mapped U+${cp.toString(16).toUpperCase().padStart(4, '0')} to gid ${gid}`);
  } catch (e) { toast(e.message, true); }
}

async function undoRedo(kind) {
  try {
    state.summary = await api(`/api/doc/${state.id}/${kind}`, { method: 'POST' });
    renderSummary();
    state.rev++;
    renderGlyphList();
    await selectGlyph(state.gid);
    schedulePreview();
  } catch (e) { toast(e.message, true); }
}

async function exportFont(format) {
  try {
    const res = await fetch(`${API_BASE}/api/doc/${state.id}/export/${format}`);
    if (!res.ok) throw new Error(await res.text());
    const blob = await res.blob();
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob);
    const base = (state.summary && state.summary.family_name) || 'font';
    a.download = `${base.replace(/\s+/g, '')}.${format}`;
    a.click();
    toast(`exported ${format}`);
  } catch (e) { toast(e.message, true); }
}

/* ---------- preview ---------- */

function schedulePreview() {
  clearTimeout(state.previewTimer);
  state.previewTimer = setTimeout(refreshPreview, 250);
}

async function refreshPreview() {
  if (!state.id) return;
  const text = $('preview-text').value;
  if (!text) return;
  const size = parseFloat($('preview-size').value) || 32;
  const rtl = $('preview-rtl').checked;
  try {
    const res = await fetch(`${API_BASE}/api/doc/${state.id}/preview`, jsonOpts('POST', { text, size, rtl }));
    if (!res.ok) return;
    const blob = await res.blob();
    if (state.previewUrl) URL.revokeObjectURL(state.previewUrl);
    state.previewUrl = URL.createObjectURL(blob);
    $('preview').src = state.previewUrl;
  } catch (e) { /* preview failures stay silent */ }
}

/* ---------- wiring ---------- */

$('file').addEventListener('change', (ev) => {
  const f = ev.target.files && ev.target.files[0];
  if (f) openFile(f);
});
$('search').addEventListener('input', renderGlyphList);
$('toggle-point').addEventListener('click', togglePoint);
$('add-point').addEventListener('click', addPoint);
$('delete-point').addEventListener('click', deletePoint);
$('apply-point').addEventListener('click', applyPoint);
$('apply-advance').addEventListener('click', setAdvance);
$('apply-names').addEventListener('click', applyNames);
$('apply-map').addEventListener('click', applyMap);
$('apply-ascender').addEventListener('click', () => setMetric('ascender', 'ascender'));
$('apply-descender').addEventListener('click', () => setMetric('descender', 'descender'));
$('apply-line-gap').addEventListener('click', () => setMetric('line_gap', 'line-gap'));
$('undo').addEventListener('click', () => undoRedo('undo'));
$('redo').addEventListener('click', () => undoRedo('redo'));
$('export').addEventListener('click', () => exportFont('ttf'));
$('export-woff2').addEventListener('click', () => exportFont('woff2'));
$('zoom-in').addEventListener('click', () => zoomBy(1.25));
$('zoom-out').addEventListener('click', () => zoomBy(1 / 1.25));
$('zoom-fit').addEventListener('click', () => { if (state.outline) draw(false); });
$('preview-text').addEventListener('input', schedulePreview);
$('preview-size').addEventListener('input', schedulePreview);
$('preview-rtl').addEventListener('change', schedulePreview);

document.addEventListener('dragover', (ev) => {
  ev.preventDefault();
  $('drop').classList.add('show');
});
document.addEventListener('dragleave', (ev) => {
  if (!ev.relatedTarget) $('drop').classList.remove('show');
});
document.addEventListener('drop', (ev) => {
  ev.preventDefault();
  $('drop').classList.remove('show');
  const f = ev.dataTransfer && ev.dataTransfer.files && ev.dataTransfer.files[0];
  if (f) openFile(f);
});

window.addEventListener('keydown', (ev) => {
  const tag = ev.target.tagName;
  if (tag === 'INPUT' || tag === 'TEXTAREA') return;
  if ((ev.ctrlKey || ev.metaKey) && ev.key.toLowerCase() === 'z') {
    ev.preventDefault();
    undoRedo(ev.shiftKey ? 'redo' : 'undo');
    return;
  }
  if ((ev.ctrlKey || ev.metaKey) && ev.key.toLowerCase() === 'y') {
    ev.preventDefault();
    undoRedo('redo');
    return;
  }
  if (ev.key === '+' || ev.key === '=') { zoomBy(1.25); return; }
  if (ev.key === '-') { zoomBy(1 / 1.25); return; }
  if (ev.key === '0') { if (state.outline) draw(false); return; }
  if (ev.key === 'Escape') { state.selected = -1; updatePointControls(); draw(true); return; }
  if (ev.key === 'Delete' || ev.key === 'Backspace') { deletePoint(); return; }
  const step = ev.shiftKey ? 10 : 1;
  if (ev.key === 'ArrowLeft') { ev.preventDefault(); nudgePoint(-step, 0); }
  if (ev.key === 'ArrowRight') { ev.preventDefault(); nudgePoint(step, 0); }
  if (ev.key === 'ArrowUp') { ev.preventDefault(); nudgePoint(0, step); }
  if (ev.key === 'ArrowDown') { ev.preventDefault(); nudgePoint(0, -step); }
});

if ('serviceWorker' in navigator && location.protocol === 'https:') {
  window.addEventListener('load', () => {
    navigator.serviceWorker.register('sw.js').catch(() => {});
  });
}

$('font-search').addEventListener('input', renderFontList);
$('refresh-fonts').addEventListener('click', loadFontList);
$('open-dialog-file').addEventListener('click', () => $('file').click());
showStart();
loadFontList();
checkBackend();
