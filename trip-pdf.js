/*
 * TRIP PDF: a trip's itinerary as a printable PDF, made in the browser.
 *
 * window.TripPdf.make(doc) -> Promise<Uint8Array> (the PDF's bytes).
 *
 * Layout engine: pdfmake (loaded inside make(), pinned with SRI through the
 * page's loadScriptOnce). Fonts and the Korea map layers are static files
 * fetched at make() time (Literata + Noto Sans KR/JP/SC/TC, SIL OFL; map cells
 * from OpenStreetMap data, ODbL). The QR codes come from the page's
 * loadQrCode() (qrcode-generator 1.4.4).
 *
 * @typedef {Object} TripPdfDoc
 * @property {'A4'|'Letter'} paper
 * @property {'en'|'ko'|'ja'|'vi'|'zh-Hans'|'zh-Hant'} lang
 * @property {string} brand            the site's name, beside the logo
 * @property {string|null} logo        data URL of the site's own logo PNG (drawn as is)
 * @property {string} title            the trip's name
 * @property {string|null} range       "Aug 25 – Sep 9, 2026"
 * @property {string|null} span        "16 days"
 * @property {string|null} url         the live trip link (cover and last page QR); null = no QR anywhere
 * @property {string|null} made        the whole "made on" sentence for the last page
 * @property {boolean} korea           true: maps drawn on the OpenStreetMap cells; false: sketch maps
 * @property {{number:string, what:string}[]|null} help   Korea help numbers (last page) or null
 * @property {string} fontBase         folder of the font files (…/pdf-fonts/v1/)
 * @property {string} mapBase          folder of the map files (…/pdf-map/v1/)
 * @property {Object<string,string>} words  itinerary, theDays, travelDay, tonight, driver, bookings,
 *           flights, stays, others, checkIn, checkOut, departure, arrival, scan, todayLive, osm,
 *           madeWith, inKorea (all already in the reader's language)
 * @property {{name:string, days:string, lat:number, lng:number}[]} cities   cover map marks
 * @property {{code:string, lat:number, lng:number}|null} airport
 * @property {TripPdfDay[]} days
 * @property {{head, date, from:{code, place}, to:{code, place}, dep, arr, plus, code}[]} flights
 * @property {{name, sub, inDate, inDay, outDate, outDay, nights, ko:{name, address}|null, address, code}[]} stays
 * @property {{title, kind, when, from, to, code}[]} others
 *
 * @typedef {Object} TripPdfDay
 * @property {number} n
 * @property {string} label            "Day 4"
 * @property {string} color            the day's colour (#rrggbb)
 * @property {string|null} long        "Saturday, August 29"
 * @property {string|null} short       "Sat, Aug 29"
 * @property {string|null} [city]      optional: the day's city (header and cover line)
 * @property {string|null} gist        the cover's second line
 * @property {string|null} count       "13 stops"
 * @property {boolean} page            the day gets its own page
 * @property {string|null} url         this day's live link ("Today, live" QR); null = no QR
 * @property {{name, ko:{name, address}|null, address}|null} tonight
 * @property {{id, mark:'num'|'bed'|'plane'|'other', num, time, end, title, meta, note,
 *             ko:{name, address}|null, address, lat, lng, stayKey}[]} stops
 *
 * Any string may be null or empty: nothing is drawn for it.
 */
(function () {
  'use strict';

  var PDFMAKE_SRC = 'https://cdn.jsdelivr.net/npm/pdfmake@0.3.16/build/pdfmake.min.js';
  var PDFMAKE_SRI = 'sha384-anj6SamiSsw6vdc+YIetN+6p4izvnuhC9LxwXb7C41yeIR2Rn3i3jJCeZ7yWNwCB';

  var C = {
    ink: '#1E1F22', muted: '#6B6D72', hair: '#D6D6D2', land: '#F4F2EC', sea: '#DCE6EA',
    stay: '#50598D', plane: '#697A88', white: '#FFFFFF', addr: '#36373B',
    gu: '#9D9586', osm: '#8A8577', minor: '#E2D9C6', casing: '#D3C6AA', tile: '#E4E5EE'
  };
  var CW = 523;
  var SEP = ' | ';

  var STOP_D = 'M8 1.1a4.9 4.9 0 0 0-4.9 4.9c0 3.6 4.2 8.4 4.4 8.6a.7.7 0 0 0 1 0c.2-.2 4.4-5 4.4-8.6A4.9 4.9 0 0 0 8 1.1zm0 6.8a1.9 1.9 0 1 1 0-3.8 1.9 1.9 0 0 1 0 3.8z';
  var PLANE_D = 'M2.2 8.9 1.3 6.3l1.6-.5 1.7 1.5 2.6-.7-2.5-4.3 1.9-.5 3.9 3.9 2.4-.6a1.4 1.4 0 0 1 .7 2.7L3.9 11.1a1 1 0 0 1-1.2-.7z';
  var BED_D = 'M0.6 4h2.1v8.6h-2.1zM14.1 8.4h1.5v4.2h-1.5zM3.1 7.5h3.2v2.6h-3.2zM2.7 10.1h12v2.5h-12zM3.4 12.4h1.5v2.2h-1.5zM12.6 12.4h1.5v2.2h-1.5zM6.3 10.3q1.5-2.4 3.6-2.4q2.1 0 3.6 2.4z';

  // ── Small helpers ──────────────────────────────────────────────────────────
  function has(s) { return s !== null && s !== undefined && String(s).trim() !== ''; }
  function str(s) { return has(s) ? String(s).trim() : ''; }
  function join(parts, sep) { return parts.filter(has).map(str).join(sep || SEP); }
  function compact(a) { return a.filter(function (x) { return x !== null && x !== undefined && x !== false; }); }
  function slash(u) { u = String(u || ''); return /\/$/.test(u) ? u : u + '/'; }
  function esc(s) { return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;'); }
  function f1(n) { return (Math.round(n * 10) / 10).toString(); }
  function mix(hex, a) { // hex over white at opacity a
    var h = String(hex).replace('#', '');
    if (h.length === 3) h = h.replace(/./g, '$&$&');
    var n = parseInt(h, 16), r = (n >> 16) & 255, g = (n >> 8) & 255, b = n & 255;
    function m(v) { return Math.round(v * a + 255 * (1 - a)); }
    return '#' + [m(r), m(g), m(b)].map(function (v) { return ('0' + v.toString(16)).slice(-2); }).join('');
  }
  function colorOf(c) { return /^#[0-9a-f]{3}([0-9a-f]{3})?$/i.test(String(c || '')) ? c : C.ink; }

  // At most four files in flight at once, for fonts and map cells alike.
  var active = 0, waiting = [];
  function limited(fn) {
    return new Promise(function (resolve, reject) {
      function run() {
        active++;
        Promise.resolve().then(fn).then(function (v) { active--; pump(); resolve(v); },
          function (e) { active--; pump(); reject(e); });
      }
      if (active < 4) run(); else waiting.push(run);
    });
  }
  function pump() { while (waiting.length && active < 4) waiting.shift()(); }

  // ── Fonts ──────────────────────────────────────────────────────────────────
  var fontFiles = {};   // url -> Promise<ArrayBuffer>, kept for the page's life
  var registered = {};  // pdfmake family name -> true
  function getFont(url) {
    if (!fontFiles[url]) {
      fontFiles[url] = limited(function () {
        return fetch(url).then(function (r) {
          if (!r.ok) throw new Error('HTTP ' + r.status);
          return r.arrayBuffer();
        });
      }).catch(function (e) {
        delete fontFiles[url];
        throw new Error('Trip PDF: could not load the font ' + url + ' (' + (e && e.message || e) + ')');
      });
    }
    return fontFiles[url];
  }
  function within(cp, ranges) {
    var lo = 0, hi = ranges.length - 1;
    while (lo <= hi) {
      var mid = (lo + hi) >> 1, r = ranges[mid];
      if (cp < r[0]) hi = mid - 1; else if (cp > r[1]) lo = mid + 1; else return true;
    }
    return false;
  }
  var CJK_ORDER = {
    ja: ['jp', 'kr', 'tc', 'sc'], 'zh-Hans': ['sc', 'kr', 'tc', 'jp'], 'zh-Hant': ['tc', 'kr', 'sc', 'jp']
  };
  function nameOf(file) { return 'tp-' + file.replace(/\.ttf$/, ''); }

  /** The font choice for every character the document holds, and the files that needs. */
  function planFonts(index, doc) {
    var fam = index.families;
    var order = CJK_ORDER[doc.lang] || ['kr', 'jp', 'sc', 'tc'];
    var files = {};
    var latin = fam.latin;
    Object.keys(latin.styles).forEach(function (k) { files[latin.styles[k]] = true; });
    files[fam.kr.base['400']] = true;
    files[fam.kr.base['700']] = true;
    var pick = {}; // cp -> files object {400:…, 700:…}
    var text = JSON.stringify(doc, function (k, v) { return k === 'logo' ? undefined : v; });
    for (var ch of text) {
      var cp = ch.codePointAt(0);
      if (pick[cp] !== undefined || within(cp, latin.cover)) continue;
      pick[cp] = null;
      for (var i = 0; i < order.length && !pick[cp]; i++) {
        var f = fam[order[i]];
        if (!f) continue;
        if (within(cp, f.cover)) { pick[cp] = f.base; break; }
        for (var j = 0; j < f.slices.length; j++) {
          if (within(cp, f.slices[j].cover)) { pick[cp] = f.slices[j].files; break; }
        }
      }
      if (pick[cp]) Object.keys(pick[cp]).forEach(function (w) { files[pick[cp][w]] = true; });
    }
    return { index: index, pick: pick, files: Object.keys(files) };
  }

  /** The run builder: every text is split into pieces of one font each. */
  function makeFonter(plan) {
    var fam = plan.index.families, latin = fam.latin, kr = fam.kr;
    function weightFile(files, w) {
      var bold = w === '600' || w === '700';
      return (bold && files['700']) || files['400'] || files[Object.keys(files)[0]];
    }
    function fontFor(cp, w, ko) {
      if (ko && within(cp, kr.cover)) return nameOf(weightFile(kr.base, w));
      if (within(cp, latin.cover)) return nameOf(latin.styles[w] || latin.styles['400']);
      var p = plan.pick[cp];
      if (p) return nameOf(weightFile(p, w));
      if (within(cp, kr.cover)) return nameOf(weightFile(kr.base, w));
      return null;
    }
    var spaced = {};
    Object.keys(latin.styles).forEach(function (k) { spaced[nameOf(latin.styles[k])] = true; });
    Object.keys(kr.base).forEach(function (k) { spaced[nameOf(kr.base[k])] = true; });
    /** [{text, font}] for a string at a weight ('400', '400i', '600', '700'); ko = Korean first. */
    function runs(text, w, ko) {
      var out = [], cur = null, buf = '';
      for (var ch of String(text)) {
        var cp = ch.codePointAt(0);
        if (cp < 32 && ch !== '\n') continue;
        // A space stays in the current run when that font has one (Latin, KR); jp/sc/tc bases have none.
        var f = (ch === ' ' || ch === '\n') && cur && spaced[cur] ? cur : ch === '\n' ? nameOf(latin.styles[w] || latin.styles['400']) : fontFor(cp, w || '400', ko);
        if (!f) continue; // in no font: nothing drawn
        if (f !== cur) { if (buf) out.push({ text: buf, font: cur }); buf = ''; cur = f; }
        buf += ch;
      }
      if (buf) out.push({ text: buf, font: cur });
      return out;
    }
    return runs;
  }

  // Measuring, through the same font files in a canvas (FontFace).
  function makeMeasure(faces) {
    var cv = document.createElement('canvas');
    var ctx = cv.getContext('2d');
    var cache = {};
    function w(runList, size) {
      var t = 0;
      runList.forEach(function (r) {
        var key = r.font + '|' + size + '|' + r.text;
        if (cache[key] === undefined) {
          ctx.font = size + 'px "' + faces[r.font] + '"';
          cache[key] = ctx.measureText(r.text).width;
        }
        t += cache[key];
      });
      return t;
    }
    return w;
  }

  // ── QR codes ───────────────────────────────────────────────────────────────
  function qrSvg(qrcode, text) {
    var q = qrcode(0, 'M');
    q.addData(text);
    q.make();
    var n = q.getModuleCount(), d = '';
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        if (!q.isDark(y, x)) continue;
        var e = x;
        while (e < n && q.isDark(y, e)) e++;
        d += 'M' + x + ' ' + y + 'h' + (e - x) + 'v1h' + (x - e) + 'z';
        x = e;
      }
    }
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="-2 -2 ' + (n + 4) + ' ' + (n + 4) + '">' +
      '<rect x="-2" y="-2" width="' + (n + 4) + '" height="' + (n + 4) + '" fill="#ffffff"/>' +
      '<path d="' + d + '" fill="' + C.ink + '"/></svg>';
  }
  function markSvg(d, size, color) {
    return { svg: '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><path d="' + d + '" fill="' + color + '"/></svg>', width: size, height: size };
  }
  function dotSvg(size, color) {
    return { svg: '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ' + size + ' ' + size + '"><circle cx="' + size / 2 + '" cy="' + size / 2 + '" r="' + size / 2 + '" fill="' + color + '"/></svg>', width: size, height: size };
  }

  // ── Map geometry (ported from Welcome Korea's lib/tripPdf/mapData.ts) ──────
  function projection(lat0, lng0, w, h, mpp) {
    var mLat = 111320, mLng = 111320 * Math.cos(lat0 * Math.PI / 180);
    return {
      w: w, h: h, mpp: mpp, lat0: lat0, lng0: lng0,
      x: function (lng) { return w / 2 + (lng - lng0) * mLng / mpp; },
      y: function (lat) { return h / 2 - (lat - lat0) * mLat / mpp; },
      lat: function (y) { return lat0 + (h / 2 - y) * mpp / mLat; },
      lng: function (x) { return lng0 + (x - w / 2) * mpp / mLng; }
    };
  }
  function fit(points, w, h, pad, minSpan) {
    pad = pad == null ? 0.12 : pad; minSpan = minSpan == null ? 1600 : minSpan;
    var lats = points.map(function (p) { return p[0]; }), lngs = points.map(function (p) { return p[1]; });
    var la0 = Math.min.apply(null, lats), la1 = Math.max.apply(null, lats);
    var lo0 = Math.min.apply(null, lngs), lo1 = Math.max.apply(null, lngs);
    var lat0 = (la0 + la1) / 2, lng0 = (lo0 + lo1) / 2;
    var mLng = 111320 * Math.cos(lat0 * Math.PI / 180);
    var spanX = (lo1 - lo0) * mLng, spanY = (la1 - la0) * 111320;
    var mpp = Math.max(spanX / (w * (1 - 2 * pad)), spanY / (h * (1 - 2 * pad)), minSpan / w);
    return projection(lat0, lng0, w, h, mpp);
  }
  function distM(a, b) {
    var mLng = 111320 * Math.cos(a[0] * Math.PI / 180);
    return Math.hypot((a[0] - b[0]) * 111320, (a[1] - b[1]) * mLng);
  }
  function clipSegment(x0, y0, x1, y1, xmin, ymin, xmax, ymax) {
    var t0 = 0, t1 = 1, dx = x1 - x0, dy = y1 - y0;
    var p = [-dx, dx, -dy, dy], q = [x0 - xmin, xmax - x0, y0 - ymin, ymax - y0];
    for (var i = 0; i < 4; i++) {
      if (p[i] === 0) { if (q[i] < 0) return null; }
      else {
        var r = q[i] / p[i];
        if (p[i] < 0) { if (r > t1) return null; if (r > t0) t0 = r; }
        else { if (r < t0) return null; if (r < t1) t1 = r; }
      }
    }
    return { ax: x0 + t0 * dx, ay: y0 + t0 * dy, bx: x0 + t1 * dx, by: y0 + t1 * dy, cutStart: t0 > 0, cutEnd: t1 < 1 };
  }
  function clipPolyline(pts, w, h, m) {
    m = m == null ? 1 : m;
    var runs = [], cur = null;
    for (var i = 0; i + 1 < pts.length; i++) {
      var c = clipSegment(pts[i][0], pts[i][1], pts[i + 1][0], pts[i + 1][1], -m, -m, w + m, h + m);
      if (!c) { if (cur) runs.push(cur); cur = null; continue; }
      if (!cur || c.cutStart) { if (cur) runs.push(cur); cur = [[c.ax, c.ay]]; }
      cur.push([c.bx, c.by]);
      if (c.cutEnd) { runs.push(cur); cur = null; }
    }
    if (cur) runs.push(cur);
    return runs;
  }
  function thin(pts, eps) {
    if (pts.length < 3) return pts;
    var keep = new Uint8Array(pts.length);
    keep[0] = keep[pts.length - 1] = 1;
    var stack = [[0, pts.length - 1]];
    while (stack.length) {
      var ab = stack.pop(), a = ab[0], b = ab[1];
      var ax = pts[a][0], ay = pts[a][1], bx = pts[b][0], by = pts[b][1];
      var dx = bx - ax, dy = by - ay, len = Math.hypot(dx, dy) || 1e-9, best = -1, idx = -1;
      for (var i = a + 1; i < b; i++) {
        var d = Math.abs(dy * pts[i][0] - dx * pts[i][1] + bx * ay - by * ax) / len;
        if (d > best) { best = d; idx = i; }
      }
      if (best > eps) { keep[idx] = 1; stack.push([a, idx], [idx, b]); }
    }
    return pts.filter(function (_, i) { return keep[i]; });
  }
  function thinRing(pts, eps) {
    if (pts.length < 4) return pts;
    var far = 1, best = -1;
    for (var i = 1; i < pts.length; i++) {
      var d = Math.hypot(pts[i][0] - pts[0][0], pts[i][1] - pts[0][1]);
      if (d > best) { best = d; far = i; }
    }
    return thin(pts.slice(0, far + 1), eps).slice(0, -1).concat(thin(pts.slice(far), eps));
  }
  function clipPolygon(pts, w, h, m) {
    m = m == null ? 2 : m;
    var inside = [function (p) { return p[0] >= -m; }, function (p) { return p[0] <= w + m; },
      function (p) { return p[1] >= -m; }, function (p) { return p[1] <= h + m; }];
    var cut = [
      function (a, b) { return [-m, a[1] + (-m - a[0]) / (b[0] - a[0]) * (b[1] - a[1])]; },
      function (a, b) { return [w + m, a[1] + (w + m - a[0]) / (b[0] - a[0]) * (b[1] - a[1])]; },
      function (a, b) { return [a[0] + (-m - a[1]) / (b[1] - a[1]) * (b[0] - a[0]), -m]; },
      function (a, b) { return [a[0] + (h + m - a[1]) / (b[1] - a[1]) * (b[0] - a[0]), h + m]; }
    ];
    var out = pts;
    for (var e = 0; e < 4 && out.length; e++) {
      var inp = out; out = [];
      for (var i = 0; i < inp.length; i++) {
        var c = inp[i], p = inp[(i + inp.length - 1) % inp.length];
        var ci = inside[e](c), pi = inside[e](p);
        if (ci) { if (!pi) out.push(cut[e](p, c)); out.push(c); }
        else if (pi) out.push(cut[e](p, c));
      }
    }
    return out;
  }
  function linePath(runs) {
    return runs.map(function (r) { return r.map(function (p, i) { return (i ? 'L' : 'M') + f1(p[0]) + ' ' + f1(p[1]); }).join(''); }).join('');
  }
  function clockwise(r) {
    var a = 0;
    for (var i = 0, j = r.length - 1; i < r.length; j = i++) a += (r[j][0] - r[i][0]) * (r[j][1] + r[i][1]);
    return a > 0 ? r : r.slice().reverse();
  }
  function ringPath(rings) {
    return rings.map(function (r) { return clockwise(r).map(function (p, i) { return (i ? 'L' : 'M') + f1(p[0]) + ' ' + f1(p[1]); }).join('') + 'Z'; }).join('');
  }
  function decode(flat) {
    var out = [], la = flat[0], lo = flat[1];
    out.push([la / 1e5, lo / 1e5]);
    for (var i = 2; i + 1 < flat.length; i += 2) { la += flat[i]; lo += flat[i + 1]; out.push([la / 1e5, lo / 1e5]); }
    return out;
  }
  function median(a) { var s = a.slice().sort(function (x, y) { return x - y; }); return s[Math.floor(s.length / 2)]; }
  function isNum(v) { return typeof v === 'number' && isFinite(v); }

  function cellsOf(index, lat0, lat1, lng0, lng1) {
    var out = [], m = 0.01;
    for (var r = Math.floor((lat0 - m - index.lat0) / index.cell); r <= Math.floor((lat1 + m - index.lat0) / index.cell); r++) {
      for (var c = Math.floor((lng0 - m - index.lng0) / index.cell); c <= Math.floor((lng1 + m - index.lng0) / index.cell); c++) out.push(r + '_' + c);
    }
    return out;
  }
  function sets(index) {
    if (!index._sets) index._sets = { r: new Set(index.roads), s: new Set(index.streets), l: new Set(index.land), all: new Set(index.landAll) };
    return index._sets;
  }
  function wants(index, P, minor) {
    var has_ = sets(index), out = [];
    cellsOf(index, P.lat(P.h + 8), P.lat(-8), P.lng(-8), P.lng(P.w + 8)).forEach(function (k) {
      if (has_.r.has(k)) out.push(['r', k]);
      if (minor && has_.s.has(k)) out.push(['s', k]);
      if (has_.l.has(k)) out.push(['l', k]);
    });
    return out;
  }
  function fetchCells(base, layers, list) {
    var todo = list.filter(function (dk) { return !layers.cells.has(dk[0] + '/' + dk[1]); });
    return Promise.all(todo.map(function (dk) {
      var key = dk[0] + '/' + dk[1];
      layers.cells.set(key, null);
      return limited(function () {
        return fetch(base + key + '.json').then(function (r) { return r.ok ? r.json() : null; });
      }).then(function (v) { layers.cells.set(key, v); }, function () { layers.cells.set(key, null); });
    }));
  }
  function frame(day, w, h) {
    var geo = day.stops.filter(function (s) { return isNum(s.lat) && isNum(s.lng); });
    if (!geo.length) return null;
    var mid = [median(geo.map(function (s) { return s.lat; })), median(geo.map(function (s) { return s.lng; }))];
    var core = geo.filter(function (s) { return distM([s.lat, s.lng], mid) <= 15000; });
    if (core.length < 2) core = geo;
    return { geo: geo, core: core, P: fit(core.map(function (s) { return [s.lat, s.lng]; }), w, h) };
  }
  function roadsIn(layers, P, dir, eps, minLen) {
    var hs = dir === 'r' ? sets(layers.index).r : sets(layers.index).s;
    var keys = cellsOf(layers.index, P.lat(P.h + 8), P.lat(-8), P.lng(-8), P.lng(P.w + 8)).filter(function (k) { return hs.has(k); });
    var runs = [];
    keys.forEach(function (k) {
      (layers.cells.get(dir + '/' + k) || []).forEach(function (flat) {
        var pts = decode(flat).map(function (p) { return [P.x(p[1]), P.y(p[0])]; });
        clipPolyline(pts, P.w, P.h).forEach(function (run) {
          var t = thin(run, eps), len = 0;
          for (var i = 1; i < t.length; i++) len += Math.hypot(t[i][0] - t[i - 1][0], t[i][1] - t[i - 1][1]);
          if (len >= minLen) runs.push(t);
        });
      });
    });
    return { path: linePath(runs), count: runs.length };
  }
  function landIn(layers, P) {
    var hs = sets(layers.index), ix = layers.index;
    var keys = cellsOf(ix, P.lat(P.h), P.lat(0), P.lng(0), P.lng(P.w));
    var rings = [], partial = false, anyLand = false;
    keys.forEach(function (k) {
      var rc = k.split('_').map(Number);
      if (hs.all.has(k)) {
        anyLand = true;
        var y0 = ix.lat0 + rc[0] * ix.cell, x0 = ix.lng0 + rc[1] * ix.cell;
        var sq = [[P.x(x0 - 0.0005), P.y(y0 - 0.0005)], [P.x(x0 + ix.cell + 0.0005), P.y(y0 - 0.0005)],
          [P.x(x0 + ix.cell + 0.0005), P.y(y0 + ix.cell + 0.0005)], [P.x(x0 - 0.0005), P.y(y0 + ix.cell + 0.0005)]];
        var cl = clipPolygon(sq, P.w, P.h);
        if (cl.length >= 3) rings.push(cl);
        return;
      }
      partial = true;
      if (!hs.l.has(k)) return;
      anyLand = true;
      (layers.cells.get('l/' + k) || []).forEach(function (flat) {
        var pts = thinRing(decode(flat).map(function (p) { return [P.x(p[1]), P.y(p[0])]; }), 0.4);
        var cl2 = clipPolygon(pts, P.w, P.h);
        if (cl2.length >= 3) rings.push(cl2);
      });
    });
    if (!partial) return { path: null, sea: false };
    return { path: anyLand ? ringPath(rings) : '', sea: true };
  }

  /** Everything a day's map draws, in points. layers null = no base map (sketch, or data missing). */
  function dayMap(day, w, h, layers, korean) {
    var r = 7.5;
    var fr = frame(day, w, h);
    if (!fr) return null;
    var geo = fr.geo, core = fr.core, P = fr.P;
    var major = { path: '', count: 0 }, minor = { path: '', count: 0 }, land = { path: null, sea: false };
    if (layers) {
      major = roadsIn(layers, P, 'r', 0.5, 1.5);
      if (P.mpp < 9) minor = roadsIn(layers, P, 's', 0.7, 4);
      if (P.mpp >= 9 && major.count < 40) minor = roadsIn(layers, P, 's', 0.9, 6);
      land = landIn(layers, P);
    }
    var pins = [], seen = {};
    core.forEach(function (s) {
      var key = s.mark === 'bed' ? 'stay:' + (s.stayKey || s.title || s.id) : s.mark === 'plane' ? 'ap:' + Math.round(s.lat * 200) + ',' + Math.round(s.lng * 200) : 'id:' + s.id;
      if (seen[key]) return;
      seen[key] = true;
      var x = P.x(s.lng), y = P.y(s.lat);
      pins.push({ x: x, y: y, tx: x, ty: y, mark: s.mark, num: s.num, color: s.mark === 'bed' ? C.stay : s.mark === 'num' ? colorOf(day.color) : C.plane });
    });
    var min = 2 * r + 1;
    for (var it = 0; it < 80; it++) {
      var moved = false;
      for (var i = 0; i < pins.length; i++) {
        for (var j = i + 1; j < pins.length; j++) {
          var a = pins[i], b = pins[j], dx = b.x - a.x, dy = b.y - a.y, d = Math.hypot(dx, dy);
          if (d >= min) continue;
          if (d < 0.01) { dx = Math.cos(i + j); dy = Math.sin(i + j); d = 1; }
          var push = (min - d) / 2 + 0.1;
          a.x -= dx / d * push; a.y -= dy / d * push; b.x += dx / d * push; b.y += dy / d * push;
          moved = true;
        }
      }
      pins.forEach(function (p) {
        p.x = Math.min(w - r - 2, Math.max(r + 2, p.x));
        p.y = Math.min(h - r - 12, Math.max(r + 2, p.y));
      });
      if (!moved) break;
    }
    var far = geo.filter(function (s) { return core.indexOf(s) < 0; });
    function angleOf(s) { return Math.atan2(P.y(s.lat) - h / 2, P.x(s.lng) - w / 2); }
    var groups = [];
    far.forEach(function (s) {
      var an = angleOf(s);
      var g = groups.find(function (x) { return Math.abs(Math.atan2(Math.sin(an - x.ang), Math.cos(an - x.ang))) < 0.22; });
      if (g) {
        g.stops.push(s);
        if (distM([P.lat0, P.lng0], [s.lat, s.lng]) < distM([P.lat0, P.lng0], [g.lat, g.lng])) { g.lat = s.lat; g.lng = s.lng; }
      } else groups.push({ lat: s.lat, lng: s.lng, ang: an, stops: [s] });
    });
    var arrows = groups.map(function (g) {
      var tx = P.x(g.lng), ty = P.y(g.lat), cx = w / 2, cy = h / 2, ddx = tx - cx, ddy = ty - cy, inset = 16;
      var t = Math.min(ddx ? ((ddx > 0 ? w - inset : inset) - cx) / ddx : Infinity, ddy ? ((ddy > 0 ? h - inset - 10 : inset) - cy) / ddy : Infinity);
      var x = cx + ddx * t, y = cy + ddy * t;
      var names = [];
      g.stops.forEach(function (q) { if (has(q.title) && names.indexOf(str(q.title)) < 0) names.push(str(q.title)); });
      return {
        x: x, y: y, ang: Math.atan2(ddy, ddx), km: Math.round(distM([P.lat0, P.lng0], [g.lat, g.lng]) / 1000),
        label: names.slice(0, 2).join(', '), right: x > w / 2, bottom: y > h / 2,
        ids: g.stops.map(function (q) { return q.id; })
      };
    });
    var seq = [];
    geo.forEach(function (s) {
      var ar = arrows.find(function (q) { return q.ids.indexOf(s.id) >= 0; });
      var pt = ar ? [ar.x, ar.y] : [P.x(s.lng), P.y(s.lat)];
      var last = seq[seq.length - 1];
      if (!last || Math.hypot(last[0] - pt[0], last[1] - pt[1]) > 1) seq.push(pt);
    });
    var route = seq.length > 1 ? seq.map(function (p, i) { return (i ? 'L' : 'M') + f1(p[0]) + ' ' + f1(p[1]); }).join('') : '';
    var leaders = pins.filter(function (p) { return Math.hypot(p.x - p.tx, p.y - p.ty) > r * 0.7; })
      .map(function (p) { return { x1: p.tx, y1: p.ty, x2: p.x, y2: p.y }; });
    var gu = [];
    if (layers && P.mpp < 45) {
      (layers.gu || []).forEach(function (g) {
        var x = P.x(g[3] / 1e5), y = P.y(g[2] / 1e5);
        if (x < 30 || x > w - 30 || y < 10 || y > h - 14) return;
        if (g[4] * 1e6 / (P.mpp * P.mpp) < 1500) return;
        gu.push({ x: x, y: y, name: korean ? g[0] : g[1] });
      });
    }
    return { w: w, h: h, r: r, P: P, land: land.path, sea: land.sea, major: major.path, minor: minor.path, pins: pins, arrows: arrows, route: route, leaders: leaders, gu: gu };
  }

  function tripMap(doc, w, h, layers) {
    var pts = (doc.cities || []).filter(function (c) { return isNum(c.lat) && isNum(c.lng); }).map(function (c) { return [c.lat, c.lng]; });
    var ap = doc.airport && isNum(doc.airport.lat) && isNum(doc.airport.lng) ? doc.airport : null;
    if (ap) pts.push([ap.lat, ap.lng]);
    (doc.days || []).forEach(function (d) {
      (d.stops || []).forEach(function (s) { if (isNum(s.lat) && isNum(s.lng) && s.mark !== 'plane') pts.push([s.lat, s.lng]); });
    });
    if (!pts.length) return null;
    var P = fit(pts, w, h, 0.12, 30000);
    var rings = [];
    ((layers && layers.coarse) || []).forEach(function (flat) {
      var pr = decode(flat).map(function (p) { return [P.x(p[1]), P.y(p[0])]; });
      var xmin = Infinity, xmax = -Infinity, ymin = Infinity, ymax = -Infinity;
      pr.forEach(function (p) {
        if (p[0] < xmin) xmin = p[0]; if (p[0] > xmax) xmax = p[0];
        if (p[1] < ymin) ymin = p[1]; if (p[1] > ymax) ymax = p[1];
      });
      if (xmax < 0 || xmin > w || ymax < 0 || ymin > h || (xmax - xmin < 1.2 && ymax - ymin < 1.2)) return;
      var cl = clipPolygon(thinRing(pr, 0.5), w, h);
      if (cl.length >= 3) rings.push(cl);
    });
    var marks = (doc.cities || []).filter(function (c) { return isNum(c.lat) && isNum(c.lng); })
      .map(function (c) { return { name: c.name, days: c.days, x: P.x(c.lng), y: P.y(c.lat) }; });
    var airport = ap ? { code: ap.code, x: P.x(ap.lng), y: P.y(ap.lat) } : null;
    var seq = [];
    if (airport) seq.push([airport.x, airport.y]);
    marks.forEach(function (m) { seq.push([m.x, m.y]); });
    if (airport && marks.length) seq.push([airport.x, airport.y]);
    var route = seq.length > 1 ? seq.map(function (p, i) { return (i ? 'L' : 'M') + f1(p[0]) + ' ' + f1(p[1]); }).join('') : '';
    return { w: w, h: h, P: P, land: ringPath(rings), sea: !!(layers && layers.coarse), route: route, marks: marks, airport: airport };
  }

  function loadMapLayers(doc, base, boxes, cover) {
    function json(name) {
      return limited(function () { return fetch(base + name).then(function (r) { if (!r.ok) throw new Error('HTTP ' + r.status); return r.json(); }); });
    }
    return Promise.all([
      json('index.json'),
      json('gu.json').catch(function () { return []; }),
      cover ? json('land.json').catch(function () { return null; }) : Promise.resolve(null)
    ]).then(function (got) {
      var layers = { index: got[0], gu: got[1], coarse: got[2], cells: new Map() };
      var frames = boxes.map(function (b) { var f = frame(b.day, b.w, b.h); return f && f.P; }).filter(Boolean);
      function uniq(l) { var m = {}; l.forEach(function (x) { m[x.join('/')] = x; }); return Object.keys(m).map(function (k) { return m[k]; }); }
      var first = [];
      frames.forEach(function (P) { first = first.concat(wants(layers.index, P, false)); });
      return fetchCells(base, layers, uniq(first)).then(function () {
        var more = [];
        frames.filter(function (P) { return P.mpp < 9 || roadsIn(layers, P, 'r', 0.5, 1.5).count < 40; })
          .forEach(function (P) { more = more.concat(wants(layers.index, P, true).filter(function (x) { return x[0] === 's'; })); });
        return fetchCells(base, layers, uniq(more));
      }).then(function () { return layers; });
    }).catch(function () { return null; });
  }

  // ── The builder: pages from the doc ───────────────────────────────────────
  function Builder(doc, runs, measure, qrcode) {
    var A4 = { width: 595.28, height: 841.89 }, LETTER = { width: 612, height: 792 };
    var page = doc.paper === 'Letter' ? LETTER : A4;
    var side = (page.width - CW) / 2;
    var W = doc.words || {};
    var korean = doc.lang === 'ko';
    var lastClip = 0;

    /** A text node. parts: a string, or [{text, w, color, ko, size}] spans; o: size, w, color, lh, ko, … */
    function T(parts, o) {
      o = o || {};
      if (!Array.isArray(parts)) parts = [{ text: parts }];
      var inl = [];
      parts.forEach(function (p) {
        if (!p || p.text === null || p.text === undefined || p.text === '' || (!has(p.text) && !/^[ \n]+$/.test(p.text))) return;
        runs(String(p.text), p.w || o.w || '400', p.ko !== undefined ? p.ko : o.ko).forEach(function (r) {
          var it = { text: r.text, font: r.font };
          if (p.color) it.color = p.color;
          if (p.size) it.fontSize = p.size;
          if (p.link) it.linkToDestination = p.link;
          if (p.url) it.link = p.url;
          inl.push(it);
        });
      });
      if (!inl.length || !inl.some(function (x) { return x.text.trim(); })) return null;
      var n = { text: inl, font: inl[0].font, fontSize: o.size || 9, color: o.color || C.ink, lineHeight: o.lh || 1.25 };
      ['alignment', 'margin', 'characterSpacing', 'id', 'width', 'linkToDestination', 'noWrap'].forEach(function (k) { if (o[k] !== undefined) n[k] = o[k]; });
      if (o.tnum) n.fontFeatures = ['tnum'];
      return n;
    }
    function textW(text, size, w, ko) { return measure(runs(String(text), w || '400', ko), size); }
    /** The size (from `size` down to `min`) at which a text stays on one line in `maxW`. */
    function oneLine(text, size, min, maxW, spacing) {
      var n = Array.from(str(text)).length;
      while (size > min && textW(text, size, '400') + n * (spacing || 0) > maxW - 1) size -= 0.25;
      return size;
    }
    /** How many lines a text takes in a width (a close guess of pdfmake's own breaking). */
    function lines(text, size, w, maxW, ko) {
      if (!has(text)) return 0;
      var total = 0;
      String(text).split('\n').forEach(function (para) {
        var toks = para.match(/[ᄀ-ᇿ⺀-鿿가-힯豈-﫿＀-￯]|[^\sᄀ-ᇿ⺀-鿿가-힯豈-﫿＀-￯]+|\s+/g) || [''];
        var n = 1, cur = 0;
        toks.forEach(function (t) {
          var tw = textW(t, size, w, ko);
          if (/^\s+$/.test(t)) { cur += tw; return; }
          if (cur > 0 && cur + tw > maxW + 0.01) { n++; cur = 0; }
          if (tw > maxW) { n += Math.ceil(tw / maxW) - 1; cur = tw % maxW; } else cur += tw;
        });
        total += n;
      });
      return total;
    }
    function fitText(text, size, w, maxW, ko) { // cut with an ellipsis to one line
      text = str(text);
      if (textW(text, size, w, ko) <= maxW) return text;
      var chars = Array.from(text);
      while (chars.length > 1 && textW(chars.join('') + '…', size, w, ko) > maxW) chars.pop();
      return chars.join('').trim() + '…';
    }
    function qrNode(url, size, extra) {
      var n = { svg: qrSvg(qrcode, url), width: size, height: size, font: runs('a', '400')[0].font };
      for (var k in (extra || {})) n[k] = extra[k];
      return n;
    }
    var baseFont = runs('a', '400')[0].font;
    function svgNode(svg, w, h, extra) {
      var n = { svg: svg, width: w, height: h, font: baseFont };
      for (var k in (extra || {})) n[k] = extra[k];
      return n;
    }
    /** SVG <text> pieces for a string: one per font run, placed one after another. */
    function svgText(text, x, y, o) {
      var rl = runs(String(text), o.w || '400', o.ko);
      var total = measure(rl, o.size), sx = o.anchor === 'end' ? x - total : o.anchor === 'middle' ? x - total / 2 : x;
      var out = '';
      rl.forEach(function (r) {
        out += '<text xml:space="preserve" x="' + f1(sx) + '" y="' + f1(y) + '" font-family="' + r.font + '" font-size="' + o.size + '" fill="' + (o.color || C.ink) + '">' + esc(r.text) + '</text>';
        sx += measure([r], o.size);
      });
      return { svg: out, width: total, x: o.anchor === 'end' ? x - total : o.anchor === 'middle' ? x - total / 2 : x };
    }
    // A mark centred by its own drawn box (measured on renders: the bed sits low in its 16 box, the plane high).
    var MARK_MID = {}; MARK_MID[BED_D] = [8.1, 9.3]; MARK_MID[PLANE_D] = [8, 6.5];
    function markPath(d, cx, cy, size, color) {
      var s = size / 16, mid = MARK_MID[d] || [8, 8];
      return '<path d="' + d + '" fill="' + color + '" transform="translate(' + (cx - size / 2 - (mid[0] - 8) * s).toFixed(2) + ' ' + (cy - size / 2 - (mid[1] - 8) * s).toFixed(2) + ') scale(' + s.toFixed(4) + ')"/>';
    }
    function arrowHead(x, y, ang) {
      var c = Math.cos(ang), s = Math.sin(ang);
      function p(px, py) { return f1(x + px * c - py * s) + ' ' + f1(y + px * s + py * c); }
      return 'M' + p(8, 0) + 'L' + p(-4, -6.5) + 'L' + p(-1.5, 0) + 'L' + p(-4, 6.5) + 'Z';
    }
    /** A distance scale for a sketch map: a round number of metres or kilometres. */
    function scaleBar(P, h) {
      var steps = [20, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000, 50000, 100000, 200000, 500000, 1000000];
      var target = 90 * P.mpp, m = steps[0];
      steps.forEach(function (s) { if (s <= target) m = s; });
      var len = m / P.mpp, x = 10, y = h - 10;
      var label = m >= 1000 ? (m / 1000) + ' km' : m + ' m';
      var t = svgText(label, x + len + 4, y + 2.2, { size: 6, color: C.muted });
      return '<path d="M' + x + ' ' + (y - 3) + 'V' + y + 'H' + f1(x + len) + 'V' + (y - 3) + '" fill="none" stroke="' + C.muted + '" stroke-width="0.8"/>' + t.svg;
    }

    var OSM_URL = 'https://www.openstreetmap.org/copyright';
    function osmMark(w, h) { // the map credit, a link to OpenStreetMap's licence page
      return '<a href="' + OSM_URL + '">' + svgText('\u00a9 OpenStreetMap', w - 5, h - 4, { size: 5.5, color: C.osm, anchor: 'end' }).svg + '</a>';
    }
    function mapSvg(m, color, osm) {
      var w = m.w, h = m.h, id = 'clip' + (++lastClip), r = m.r, s = '';
      s += '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ' + w + ' ' + h + '">';
      s += '<defs><clipPath id="' + id + '"><rect x="0" y="0" width="' + w + '" height="' + h + '" rx="8" ry="8"/></clipPath></defs>';
      s += '<g clip-path="url(#' + id + ')">';
      s += '<rect x="0" y="0" width="' + w + '" height="' + h + '" fill="' + (m.sea ? C.sea : C.land) + '"/>';
      if (m.sea && m.land) s += '<path d="' + m.land + '" fill="' + C.land + '" stroke="' + C.land + '" stroke-width="1.2" stroke-linejoin="round"/>';
      if (m.minor) s += '<path d="' + m.minor + '" stroke="' + C.minor + '" stroke-width="0.6" fill="none" stroke-linecap="round" stroke-linejoin="round"/>';
      if (m.major) {
        s += '<path d="' + m.major + '" stroke="' + C.casing + '" stroke-width="2.1" fill="none" stroke-linecap="round" stroke-linejoin="round"/>';
        s += '<path d="' + m.major + '" stroke="#ffffff" stroke-width="1.1" fill="none" stroke-linecap="round" stroke-linejoin="round"/>';
      }
      m.gu.forEach(function (g) { s += svgText(g.name, g.x, g.y + 2.3, { size: 6.5, color: C.gu, anchor: 'middle', ko: korean }).svg; });
      if (m.route) s += '<path d="' + m.route + '" stroke="' + color + '" stroke-width="2" fill="none" stroke-dasharray="0.01 4" stroke-linecap="round" stroke-linejoin="round"/>';
      m.leaders.forEach(function (l) {
        s += '<path d="M' + f1(l.x1) + ' ' + f1(l.y1) + 'L' + f1(l.x2) + ' ' + f1(l.y2) + '" stroke="' + C.ink + '" stroke-width="0.6" fill="none"/>';
        s += '<circle cx="' + f1(l.x1) + '" cy="' + f1(l.y1) + '" r="1.4" fill="' + C.ink + '"/>';
      });
      m.arrows.forEach(function (a) { s += '<path d="' + arrowHead(a.x, a.y, a.ang) + '" fill="' + color + '" stroke="#ffffff" stroke-width="0.8"/>'; });
      m.pins.forEach(function (p) {
        s += '<circle cx="' + f1(p.x) + '" cy="' + f1(p.y) + '" r="' + r + '" fill="' + p.color + '" stroke="#ffffff" stroke-width="1"/>';
        if (p.mark === 'num') { if (p.num != null) s += svgText(String(p.num), p.x, p.y + r * 0.36, { size: r * 1.02, w: '700', color: '#ffffff', anchor: 'middle' }).svg; }
        else if (p.mark === 'other') s += '<circle cx="' + f1(p.x) + '" cy="' + f1(p.y) + '" r="' + (r * 0.32).toFixed(2) + '" fill="#ffffff"/>';
        else s += markPath(p.mark === 'bed' ? BED_D : PLANE_D, p.x, p.y, r * 1.25, '#ffffff');
      });
      m.arrows.forEach(function (a) {
        var label = (a.label ? fitText(a.label, 7, '400', w * 0.4) + SEP : '') + a.km + ' km';
        var tw = textW(label, 7, '400') + 4, top = Math.min(h - 26, Math.max(4, a.y + (a.bottom ? -16 : 7)));
        var left = a.right ? Math.min(w - 4, a.x + 4) - tw : Math.max(4, a.x - 4);
        s += '<rect x="' + f1(left) + '" y="' + f1(top) + '" width="' + f1(tw) + '" height="9" fill="#ffffff" fill-opacity="0.86"/>';
        s += svgText(label, left + 2, top + 6.7, { size: 7, color: C.ink }).svg;
      });
      if (osm) s += osmMark(w, h);
      else s += scaleBar(m.P, h);
      s += '</g><rect x="0.25" y="0.25" width="' + (w - 0.5) + '" height="' + (h - 0.5) + '" rx="8" ry="8" stroke="' + C.hair + '" stroke-width="0.5" fill="none"/></svg>';
      return s;
    }

    function coverMapSvg(m, osm) {
      var w = m.w, h = m.h, id = 'clip' + (++lastClip), s = '';
      s += '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ' + w + ' ' + h + '">';
      s += '<defs><clipPath id="' + id + '"><rect x="0" y="0" width="' + w + '" height="' + h + '" rx="8" ry="8"/></clipPath></defs>';
      s += '<g clip-path="url(#' + id + ')">';
      s += '<rect x="0" y="0" width="' + w + '" height="' + h + '" fill="' + (m.sea ? C.sea : C.land) + '"/>';
      if (m.sea && m.land) s += '<path d="' + m.land + '" fill="' + C.land + '" stroke="' + C.land + '" stroke-width="0.8" stroke-linejoin="round"/>';
      if (m.route) s += '<path d="' + m.route + '" stroke="' + C.muted + '" stroke-width="1.6" fill="none" stroke-dasharray="0.01 4" stroke-linecap="round" stroke-linejoin="round"/>';
      if (m.airport) {
        var a = m.airport;
        s += '<circle cx="' + f1(a.x) + '" cy="' + f1(a.y) + '" r="7" fill="' + C.plane + '" stroke="#ffffff" stroke-width="1"/>';
        s += markPath(PLANE_D, a.x, a.y, 9, '#ffffff');
        if (has(a.code)) s += svgText(a.code, a.x + (a.x > w * 0.85 ? -10 : 10), a.y + 2.6, { size: 7.5, w: '600', color: C.muted, anchor: a.x > w * 0.85 ? 'end' : 'start' }).svg;
      }
      m.marks.forEach(function (c) {
        s += '<circle cx="' + f1(c.x) + '" cy="' + f1(c.y) + '" r="5" fill="' + C.ink + '" stroke="#ffffff" stroke-width="1.5"/>';
      });
      m.marks.forEach(function (c) {
        var left = c.x > w * 0.7, x = left ? c.x - 14 : c.x + 14, anchor = left ? 'end' : 'start';
        var name = fitText(c.name, 10.5, '700', 150), days = fitText(c.days, 7.5, '400', 150);
        if (!has(name) && !has(days)) return;
        var y = Math.min(h - 16, Math.max(10, c.y + 3.5)), y2 = has(name) ? y + 9.5 : c.y + 2.6;
        var t1 = has(name) ? svgText(name, x, y, { size: 10.5, w: '700', color: C.ink, anchor: anchor }) : { svg: '', width: 0, x: x - (left ? 0 : 0) };
        var t2 = has(days) ? svgText(days, x, y2, { size: 7.5, color: C.muted, anchor: anchor }) : { svg: '', width: 0, x: t1.x };
        if (!has(name)) t1.x = t2.x;
        var bw = Math.max(t1.width, t2.width) + 4, bx = Math.min(t1.x, t2.x) - 2;
        var by = has(name) ? y - 9.5 : y2 - 7, bh = has(name) ? (has(days) ? 21 : 12.5) : 9.5;
        s += '<rect x="' + f1(bx) + '" y="' + f1(by) + '" width="' + f1(bw) + '" height="' + bh + '" rx="2" fill="' + (m.sea ? C.land : '#ffffff') + '" fill-opacity="0.75"/>';
        s += t1.svg + t2.svg;
      });
      if (osm) s += osmMark(w, h);
      else s += scaleBar(m.P, h);
      s += '</g><rect x="0.25" y="0.25" width="' + (w - 0.5) + '" height="' + (h - 0.5) + '" rx="8" ry="8" stroke="' + C.hair + '" stroke-width="0.5" fill="none"/></svg>';
      return s;
    }

    // ── Cover ──
    function brandRow(extra) {
      var cols = [];
      if (doc.logo) cols.push({ width: 'auto', stack: [{ image: doc.logo, height: 18 }] });
      var t = T(join([doc.brand, W.itinerary]), { size: 8.5, color: C.muted, margin: [doc.logo ? 6 : 0, 4.5, 0, 0] });
      if (t) cols.push({ width: '*', stack: [t] });
      return cols.length ? { columns: cols, margin: extra || [0, 0, 0, 0] } : null;
    }
    function cover(layers) {
      var out = [];
      out.push(brandRow());
      out.push(T(doc.title, { size: 32, w: '700', lh: 1.15, margin: [0, 18, 0, 0] }));
      out.push(T(join([doc.range, doc.span]), { size: 12, color: C.muted, margin: [0, 2, 0, 0] }));
      var tm = tripMap(doc, CW, 230, doc.korea ? layers : null);
      if (tm) out.push(svgNode(coverMapSvg(tm, !!(doc.korea && layers)), CW, 230, { margin: [0, 16, 0, 0] }));
      var days = (doc.days || []);
      if (days.length) {
        out.push(T(W.theDays, { size: 13, w: '700', margin: [0, 18, 0, 6] }));
        var half = Math.ceil(days.length / 2), colW = (CW - 18) / 2;
        var col = function (list) {
          if (!list.length) return { text: '' };
          return {
            table: {
              widths: [8, '*'], body: list.map(function (d) {
                var link = d.page ? 'day-' + d.n : undefined;
                var where = has(d.city) ? d.city : (!d.page ? W.travelDay : null);
                var l1 = T([{ text: d.label, w: '700', color: C.ink, link: link }, { text: has(d.label) ? '  ' : '', link: link },
                  { text: join([d.short, where]), link: link }], { size: 9, color: C.muted, lh: 1.3 });
                var l2 = T([{ text: d.gist, link: link }], { size: 7.5, color: C.muted, lh: 1.3 });
                return [{ stack: [dotSvg(8, colorOf(d.color))], margin: [0, 3, 0, 0] }, { stack: compact([l1, l2]), margin: [6, 0, 0, 0] }];
              })
            },
            layout: {
              hLineWidth: function (i) { return i === 0 ? 0 : 0.5; }, vLineWidth: function () { return 0; },
              hLineColor: function () { return C.hair; }, paddingLeft: function () { return 0; }, paddingRight: function () { return 0; },
              paddingTop: function () { return 3.5; }, paddingBottom: function () { return 3.5; }
            }
          };
        };
        out.push({ columns: [{ width: colW, stack: [col(days.slice(0, half))] }, { width: colW, stack: [col(days.slice(half))] }], columnGap: 18 });
      }
      if (hasBookings() && has(W.bookings)) { // the bookings page, linked like the day rows
        out.push({ columns: [{ width: 8, stack: [markSvg(BED_D, 8, C.stay)], margin: [0, 2.5, 0, 0] },
          T([{ text: W.bookings, w: '700', link: 'bookings' }], { size: 9, lh: 1.3, margin: [6, 0, 0, 0] })], margin: [0, 8, 0, 0] });
      }
      if (has(doc.url)) {
        out.push({
          absolutePosition: { x: side, y: page.height - 40 - 58 },
          columns: [qrNode(doc.url, 58, { width: 58 }), {
            width: '*',
            stack: [{ margin: [10, 18, 0, 0], stack: compact([T(W.scan, { size: 9.5, w: '700' }), T(String(doc.url).replace(/^https?:\/\//, ''), { size: 8, color: C.muted })]) }]
          }]
        });
      }
      // The bottom margin stays below the QR block (absolute at 40 from the foot), or pdfmake moves it to a new page.
      return { section: compact(out), pageSize: page, pageMargins: [side, 34, side, 30], footer: null };
    }

    // ── Day pages ──
    function stopHeight(s, hasKo, mainW) {
      if (s.mark === 'bed') return 9.5 * 1.3 + 2 + 7;
      var left = lines(s.title, 10.5, '600', mainW) * 10.5 * 1.25 + 1 + 8 * 1.3 + (has(s.note) ? 1.5 + lines(s.note, 8.5, '400i', mainW) * 8.5 * 1.3 : 0);
      var right = 0;
      if (hasKo) {
        if (s.ko && has(s.ko.name)) right += lines(s.ko.name, 10.5, '700', 196, true) * 10.5 * 1.3;
        if (s.ko && has(s.ko.address)) right += lines(s.ko.address, 8.5, '400', 196, true) * 8.5 * 1.35;
        else if (has(s.address)) right += lines(s.address, 8, '400', 196) * 8 * 1.3;
      }
      return Math.max(left, right, 16) + 7;
    }
    function hasKoOf(s) { return s.ko && (has(s.ko.name) || has(s.ko.address)); }
    function railCell(s, color, last) {
      var fill = s.mark === 'num' ? color : s.mark === 'bed' ? C.stay : C.plane;
      var svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16">';
      if (last) svg += '<rect x="7.3" y="0" width="1.4" height="8" fill="' + mix(color, 0.3) + '"/>';
      svg += '<circle cx="8" cy="8" r="7.5" fill="' + fill + '"/>';
      if (s.mark === 'num') { if (s.num != null) svg += svgText(String(s.num), 8, 10.7, { size: 7.5, w: '700', color: '#ffffff', anchor: 'middle' }).svg; }
      else if (s.mark === 'other') svg += '<circle cx="8" cy="8" r="2.4" fill="#ffffff"/>';
      else svg += markPath(s.mark === 'bed' ? BED_D : PLANE_D, 8, 8, 9.3, '#ffffff');
      svg += '</svg>';
      return svgNode(svg, 16, 16, { margin: [0, 0.5, 0, 0] });
    }
    function dayPage(day, layers) {
      var color = colorOf(day.color);
      var stops = day.stops || [];
      var hasKo = stops.some(hasKoOf);
      var timeW = Math.ceil(Math.max.apply(null, [34].concat(stops.map(function (s) { return has(s.time) ? textW(str(s.time).replace(/\d/g, '0'), 9.5, '600') + 8 : 0; }))));
      var mainW = CW - timeW - 16 - 8 - 10 - (hasKo ? 196 : 0);
      var out = [];
      // Header
      var head = [{ columns: [{ width: 12, stack: [dotSvg(12, color)], margin: [0, 8.5, 0, 0] },
        { width: '*', stack: compact([T(day.label, { size: 24, w: '700', lh: 1.2, id: 'day-' + day.n, margin: [8, 0, 0, 0] })]) }] }];
      var sub = T(join([day.long, day.city, day.count]), { size: 10, color: C.muted, margin: [20, 2, 0, 0] });
      if (sub) head.push(sub);
      var headH = 24 * 1.2 + (sub ? 2 + lines(join([day.long, day.city, day.count]), 10, '400', CW - 20 - (day.tonight ? 196 : 0)) * 12.5 : 0);
      var cols = [{ width: '*', stack: head }];
      var tn = day.tonight;
      if (tn && (has(tn.name) || (tn.ko && (has(tn.ko.name) || has(tn.ko.address))) || has(tn.address))) {
        var tstack = [{ columns: [{ width: 9, stack: [markSvg(BED_D, 9, C.stay)], margin: [0, 0.5, 0, 0] }, T(W.tonight, { size: 7.5, color: C.muted, margin: [4, 0, 0, 0] }) || { text: '' }] }];
        var th = 7.5 * 1.25;
        if (has(tn.name)) { tstack.push(T(tn.name, { size: 9.5, w: '600', lh: 1.25 })); th += lines(tn.name, 9.5, '600', 188) * 9.5 * 1.25; }
        if (tn.ko && has(tn.ko.name)) { tstack.push(T(tn.ko.name, { size: 10, w: '700', ko: true, lh: 1.3 })); th += lines(tn.ko.name, 10, '700', 188, true) * 13; }
        var tAddr = tn.ko && has(tn.ko.address) ? tn.ko.address : null;
        if (tAddr) { tstack.push(T(tAddr, { size: 8.5, ko: true, color: C.addr, lh: 1.3 })); th += lines(tAddr, 8.5, '400', 188, true) * 8.5 * 1.3; }
        else if (has(tn.address)) { tstack.push(T(tn.address, { size: 8, color: C.muted, lh: 1.3 })); th += lines(tn.address, 8, '400', 188) * 8 * 1.3; }
        headH = Math.max(headH, th);
        cols.push({
          width: 196, table: { widths: [188], body: [[{ stack: compact(tstack) }]] },
          layout: {
            vLineWidth: function (i) { return i === 0 ? 2 : 0; }, hLineWidth: function () { return 0; },
            vLineColor: function () { return C.stay; }, paddingLeft: function () { return 8; }, paddingRight: function () { return 0; },
            paddingTop: function () { return 0; }, paddingBottom: function () { return 0; }
          }
        });
      }
      out.push({ columns: cols, margin: [0, 0, 0, 12] });
      // Map
      var geo = stops.some(function (s) { return isNum(s.lat) && isNum(s.lng); });
      if (geo) {
        var rowsH = stops.reduce(function (a, s) { return a + stopHeight(s, hasKo, mainW); }, 0);
        var avail = page.height - 34 - 64 - (headH + 12) - 12 - (hasKo ? 7 * 1.25 + 6 : 0) - 6;
        var H = Math.round(Math.max(150, Math.min(320, avail - rowsH)));
        var m = dayMap(day, CW, H, doc.korea ? layers : null, korean);
        if (m) out.push(svgNode(mapSvg(m, color, !!(doc.korea && layers)), CW, H, { margin: [0, 0, 0, 12] }));
      }
      if (hasKo) {
        out.push({ columns: [{ width: '*', text: '' }, T(W.driver, { size: oneLine(W.driver, 7, 4.5, 196, 0.3), color: C.muted, characterSpacing: 0.3, width: 196, noWrap: true }) || { width: 196, text: '' }], margin: [0, 0, 0, 6] });
      }
      // Stops
      if (stops.length) {
        var tint = mix(color, 0.3);
        var body = stops.map(function (s, i) {
          var last = i === stops.length - 1;
          var time = T(s.time, { size: 9.5, w: '600', alignment: 'right', tnum: true, noWrap: true, margin: [0, 2, 6, 0] }) || { text: '' };
          var main;
          var kind = s.mark === 'bed' ? C.stay : s.mark === 'num' ? color : C.plane;
          if (s.mark === 'bed') {
            main = T([{ text: s.title, w: '600', color: C.ink }, { text: has(s.title) && has(s.meta) ? '  ' : '' }, { text: s.meta }],
              { size: 9.5, color: C.muted, lh: 1.3, margin: [8, 2, 10, 7] }) || { text: '', margin: [8, 2, 10, 7] };
          } else {
            var metaText = join([s.meta, has(s.time) && has(s.end) ? str(s.time) + '–' + str(s.end) : null]);
            var metaRow = has(metaText) ? {
              columns: [{ width: 7.5, stack: [markSvg(s.mark === 'plane' ? PLANE_D : STOP_D, 7.5, kind)], margin: [0, 1.5, 0, 0] },
                T(metaText, { size: 8, color: C.muted, lh: 1.3, margin: [3, 0, 0, 0] })], margin: [0, 1, 0, 0]
            } : null;
            main = {
              stack: compact([T(s.title, { size: 10.5, w: '600', lh: 1.25 }), metaRow,
                T(s.note, { size: 8.5, w: '400i', lh: 1.3, margin: [0, 1.5, 0, 0] })]), margin: [8, 0, 10, 7]
            };
          }
          var row = [time, railCell(s, color, last && i > 0), last ? { text: '' } : { text: '', fillColor: tint }, { text: '' }, main];
          if (hasKo) {
            var ko = [];
            if (s.mark !== 'bed') {
              if (s.ko && has(s.ko.name)) ko.push(T(s.ko.name, { size: 10.5, w: '700', ko: true, lh: 1.3 }));
              if (s.ko && has(s.ko.address)) ko.push(T(s.ko.address, { size: 8.5, ko: true, color: C.addr, lh: 1.35 }));
              else if (has(s.address)) ko.push(T(s.address, { size: 8, color: C.muted, lh: 1.3 }));
            }
            row.push({ stack: compact(ko), margin: [0, 0, 0, 7] });
          }
          if (stops.length === 1) row[2] = { text: '' };
          return row;
        });
        var widths = [timeW, 7.3, 1.4, 7.3, '*'];
        if (hasKo) widths.push(196);
        out.push({
          table: { widths: widths, body: body, dontBreakRows: true },
          layout: {
            hLineWidth: function () { return 0; }, vLineWidth: function () { return 0; },
            paddingLeft: function () { return 0; }, paddingRight: function () { return 0; },
            paddingTop: function () { return 0; }, paddingBottom: function () { return 0; }
          }
        });
      }
      var foot = join([doc.title, day.label]);
      var dayUrl = has(day.url) ? String(day.url) : null;
      return {
        section: out,
        pageSize: page, pageMargins: [side, 34, side, 64],
        footer: function (cur, total) { return footerNode(foot, cur, total, dayUrl); }
      };
    }
    function footerNode(text, cur, total, url) {
      var cols = [{
        width: '*', margin: [0, 64 - 16 - 2 * 7 * 1.3, 0, 0],
        stack: compact([T(text, { size: 7, color: C.muted, lh: 1.3 }), T(cur + ' / ' + total, { size: 7, color: C.muted, lh: 1.3, tnum: true })])
      }];
      if (url) {
        cols.push({ width: 75, margin: [0, 64 - 16 - 6.5 * 1.3, 5, 0], stack: compact([T(W.todayLive, { size: 6.5, color: C.muted, lh: 1.3, alignment: 'right' })]) });
        cols.push(qrNode(url, 38, { width: 38, margin: [0, 64 - 16 - 38, 0, 0] }));
      }
      return { columns: cols, margin: [side, 0, side, 0] };
    }

    var NO_LINES = {
      hLineWidth: function () { return 0; }, vLineWidth: function () { return 0; },
      paddingLeft: function () { return 0; }, paddingRight: function () { return 0; }, paddingTop: function () { return 0; }, paddingBottom: function () { return 0; }
    };
    // ── Bookings ──
    var TW = (CW - 12) / 2, IN = TW - 22;
    function ticketBox(content, h) {
      return {
        width: TW, stack: [
          { canvas: [{ type: 'rect', x: 0.3, y: 0.3, w: TW - 0.6, h: h - 0.6, r: 10, lineColor: C.hair, lineWidth: 0.6 }] },
          { stack: content, margin: [11, -h + 11, 11, 11] }
        ]
      };
    }
    function flightTicket(f) {
      var sideW = (IN - 54) / 2;
      var fromPlace = f.from && f.from.place, toPlace = f.to && f.to.place;
      var placeL = Math.max(lines(fromPlace, 8, '400', sideW), lines(toPlace, 8, '400', sideW));
      var headLine = T([{ text: f.head, w: '600', color: C.ink }, { text: has(f.head) && has(f.date) ? SEP : '' }, { text: f.date }], { size: 8.5, color: C.muted, lh: 1.3 });
      var top = has(f.code) ? { columns: [headLine || { text: '' }, T(f.code, { size: 8.5, w: '600', width: 'auto', lh: 1.3, tnum: true, noWrap: true, margin: [6, 0, 0, 0] })] } : headLine;
      function cell(node, al) { return node ? node : { text: ' ', fontSize: 8, lineHeight: 1, font: baseFont }; }
      var mid = svgNode('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 54 12"><rect x="2" y="5.7" width="18" height="0.6" fill="' + C.hair + '"/>' +
        markPath(PLANE_D, 27, 6, 11, C.ink) + '<rect x="34" y="5.7" width="18" height="0.6" fill="' + C.hair + '"/></svg>', 54, 12, { margin: [0, 7, 0, 0] });
      var codeRow = { columns: [
        { width: '*', stack: [cell(T(f.from && f.from.code, { size: 21, w: '700', lh: 1.2 }))] },
        { width: 54, stack: [mid] },
        { width: '*', stack: [cell(T(f.to && f.to.code, { size: 21, w: '700', lh: 1.2, alignment: 'right' }))] }], margin: [0, 6, 0, 0] };
      var placeRow = placeL ? { columns: [
        { width: '*', stack: [cell(T(fromPlace, { size: 8, color: C.muted, lh: 1.25 }))] },
        { width: '*', stack: [cell(T(toPlace, { size: 8, color: C.muted, lh: 1.25, alignment: 'right' }))] }], columnGap: 54, margin: [0, 1, 0, 0] } : null;
      var timeRow = has(f.dep) || has(f.arr) ? { columns: [
        { width: '*', stack: [cell(T(f.dep, { size: 14, w: '700', lh: 1.2, tnum: true, noWrap: true }))] },
        { width: '*', stack: [cell(T([{ text: f.arr }, { text: f.plus ? ' +' + f.plus : '', size: 7, color: C.muted, w: '400' }], { size: 14, w: '700', lh: 1.2, alignment: 'right', tnum: true, noWrap: true }))] }], columnGap: 54, margin: [0, 3, 0, 0] } : null;
      var content = compact([top, codeRow, placeRow, timeRow]);
      var h = 11 + 8.5 * 1.3 + 6 + 21 * 1.2 + (placeL ? 1 + placeL * 10 : 0) + (timeRow ? 3 + 16.8 : 0) + 11 + 1;
      return { content: content, h: h };
    }
    function stayTicket(y) {
      var nameW = IN - 33 - (has(y.code) ? textW(y.code, 8.5, '600') + 6 : 0);
      var nameL = lines(y.name, 11, '700', nameW), subL = lines(y.sub, 8, '400', nameW);
      var topText = { width: '*', stack: [{ margin: [7, 0, 0, 0], stack: compact([T(y.name, { size: 11, w: '700', lh: 1.25 }), T(y.sub, { size: 8, color: C.muted, lh: 1.25 })]) }] };
      var tile = svgNode('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 26 26"><rect x="0" y="0" width="26" height="26" rx="6" fill="' + C.tile + '"/>' + markPath(BED_D, 13, 13, 15, C.stay) + '</svg>', 26, 26);
      var topCells = [{ stack: [tile] }, topText.stack[0]], topW = [26, '*'];
      if (has(y.code)) { topCells.push(T(y.code, { size: 8.5, w: '600', tnum: true, lh: 1.25, noWrap: true, margin: [6, 0, 0, 0] })); topW.push('auto'); }
      var topH = Math.max(26, nameL * 13.75 + subL * 10);
      function side_(label, date, day, right) {
        var al = right ? 'right' : 'left';
        return { width: '*', stack: compact([T(label, { size: 8, color: C.muted, lh: 1.25, alignment: al }), T(date, { size: 15, w: '700', lh: 1.25, alignment: al }), T(day, { size: 8, color: C.muted, lh: 1.25, alignment: al })]) };
      }
      var showDates = has(y.inDate) || has(y.outDate);
      var mid = {
        width: 60, stack: compact([svgNode('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 60 12"><rect x="2" y="5.7" width="20" height="0.6" fill="' + C.hair + '"/>' +
          markPath(BED_D, 30, 6, 11, C.ink) + '<rect x="38" y="5.7" width="20" height="0.6" fill="' + C.hair + '"/></svg>', 60, 12, { margin: [0, 14, 0, 0] }),
          T(y.nights, { size: 7.5, color: C.muted, lh: 1.25, alignment: 'center', margin: [0, 2, 0, 0] })])
      };
      var datesH = showDates ? 7 + 10 + 18.75 + 10 : 0;
      // A table, not columns: nested columns inside the ticket pair gave the name a wrong offset.
      var content = [{ table: { widths: topW, body: [topCells] }, layout: NO_LINES }];
      if (showDates) content.push({ columns: [side_(W.checkIn, y.inDate, y.inDay, false), mid, side_(W.checkOut, y.outDate, y.outDay, true)], margin: [0, 7, 0, 0] });
      var koName = y.ko && has(y.ko.name) ? y.ko.name : null, koAddr = y.ko && has(y.ko.address) ? y.ko.address : null;
      var driverH = 0;
      if (koName || koAddr || has(y.address)) {
        var strip = [T(W.driver, { size: oneLine(W.driver, 7, 4.5, IN), color: C.muted, lh: 1.25, noWrap: true })];
        driverH = 8 + 7 + 7 * 1.25;
        if (koName) { strip.push(T(koName, { size: 12.5, w: '700', ko: true, lh: 1.3 })); driverH += lines(koName, 12.5, '700', IN, true) * 12.5 * 1.3; }
        if (koAddr) { strip.push(T(koAddr, { size: 11, w: koName ? '400' : '700', ko: true, lh: 1.3 })); driverH += lines(koAddr, 11, '400', IN, true) * 11 * 1.3; }
        else if (has(y.address)) { strip.push(T(y.address, { size: 9, color: C.muted, lh: 1.3 })); driverH += lines(y.address, 9, '400', IN) * 9 * 1.3; }
        content.push({ canvas: [{ type: 'line', x1: 0, y1: 0, x2: IN, y2: 0, lineWidth: 0.6, lineColor: C.hair }], margin: [0, 8, 0, 7] });
        content.push({ stack: compact(strip) });
      }
      return { content: content, h: 11 + topH + datesH + driverH + 11 + 2 };
    }
    function pairs(items) {
      var out = [];
      for (var i = 0; i < items.length; i += 2) {
        var a = items[i], b = items[i + 1], h = Math.max(a.h, b ? b.h : 0);
        out.push({ columns: [ticketBox(a.content, h), b ? ticketBox(b.content, h) : { width: TW, text: '' }], columnGap: 12, margin: [0, 0, 0, 10], unbreakable: true });
      }
      return out;
    }
    function hasBookings() { return !!((doc.flights || []).length || (doc.stays || []).length || (doc.others || []).length); }
    function bookings() {
      var flights = doc.flights || [], stays = doc.stays || [], others = doc.others || [];
      if (!hasBookings()) return null;
      var out = [T(W.bookings, { size: 24, w: '700', lh: 1.2, margin: [0, 0, 0, 14], id: 'bookings' })];
      var first = true;
      function h2(t) { var n = T(t, { size: 13, w: '700', margin: [0, first ? 0 : 6, 0, 8] }); first = false; return n; }
      if (flights.length) { out.push(h2(W.flights)); out = out.concat(pairs(flights.map(flightTicket))); }
      if (stays.length) { out.push(h2(W.stays)); out = out.concat(pairs(stays.map(stayTicket))); }
      if (others.length) {
        var oh = h2(W.others);
        out.push({ unbreakable: others.length <= 6, stack: compact([oh, {
          table: {
            dontBreakRows: true, widths: ['*', 'auto'], body: others.map(function (o) {
              var route = has(o.from) || has(o.to) ? join([o.from, o.to], ' → ') : null;
              return [{ stack: compact([T(o.title, { size: 10, w: '600', lh: 1.3 }), T(join([o.when, route]), { size: 8, color: C.muted, lh: 1.3 })]) },
                { stack: compact([T(o.kind, { size: 8, color: C.muted, lh: 1.3, alignment: 'right', noWrap: true }), T(o.code, { size: 8.5, w: '600', lh: 1.3, alignment: 'right', tnum: true, noWrap: true })]), margin: [12, 0, 0, 0] }];
            })
          },
          layout: {
            hLineWidth: function (i) { return i === 0 ? 0 : 0.5; }, vLineWidth: function () { return 0; }, hLineColor: function () { return C.hair; },
            paddingLeft: function () { return 0; }, paddingRight: function () { return 0; }, paddingTop: function () { return 5; }, paddingBottom: function () { return 5; }
          }
        }]) });
      }
      var foot = join([doc.title, W.bookings]);
      return {
        section: compact(out), pageSize: page, pageMargins: [side, 34, side, 64],
        footer: function (cur, total) { return footerNode(foot, cur, total, null); }
      };
    }

    // ── Last page ──
    function lastPage(layers) {
      var out = [], h = 0;
      var url = has(doc.url) ? String(doc.url) : null;
      if (url) {
        out.push(qrNode(url, 170, { alignment: 'center' })); h += 170;
        var sc = T(W.scan, { size: 16, w: '700', alignment: 'center', margin: [0, 14, 0, 0] });
        if (sc) { out.push(sc); h += 14 + lines(W.scan, 16, '700', CW) * 20; }
        out.push(T(url.replace(/^https?:\/\//, ''), { size: 10, color: C.muted, alignment: 'center', margin: [0, 2, 0, 0] })); h += 14.5;
        if (has(doc.made)) {
          out.push({ columns: [{ width: '*', text: '' }, T(doc.made, { size: 9, color: C.muted, alignment: 'center', lh: 1.35, width: 320, margin: [0, 10, 0, 0] }), { width: '*', text: '' }] });
          h += 10 + lines(doc.made, 9, '400', 320) * 9 * 1.35;
        }
      }
      if (Array.isArray(doc.help) && doc.help.length) {
        var parts = [];
        doc.help.forEach(function (x, i) {
          if (i) parts.push({ text: SEP });
          parts.push({ text: x.number, w: '700' }, { text: ' ' }, { text: x.what });
        });
        var plain = doc.help.map(function (x) { return str(x.number) + ' ' + str(x.what); }).join(SEP);
        // One line: the size steps down from 9 to 7.5 until it fits the content width.
        var helpSize = 9;
        while (helpSize > 7.5 && textW(plain, helpSize, '700') > CW - 4) helpSize -= 0.25;
        var block = compact([T(W.inKorea, { size: 10, w: '700', alignment: 'center', margin: [0, 0, 0, 4] }), T(parts, { size: helpSize, alignment: 'center', lh: 1.4, noWrap: true })]);
        out.push({
          columns: [{ width: '*', text: '' }, {
            width: CW, table: { widths: ['*'], body: [[{ stack: block }]] },
            layout: {
              hLineWidth: function (i) { return i === 0 ? 0.6 : 0; }, vLineWidth: function () { return 0; }, hLineColor: function () { return C.hair; },
              paddingLeft: function () { return 0; }, paddingRight: function () { return 0; }, paddingTop: function () { return 12; }, paddingBottom: function () { return 0; }
            }
          }, { width: '*', text: '' }], margin: [0, url ? 40 : 0, 0, 0]
        });
        h += (url ? 40 : 0) + 12 + 12.5 + 4 + helpSize * 1.4;
      }
      var room = page.height - 34 - 44;
      if (out.length) out[0].margin = [0, Math.max(0, (room - h) / 2 - 10), 0, 0].map(function (v, i) { return i === 1 ? v + ((out[0].margin || [0, 0])[1] || 0) : v; });
      var withOsm = doc.korea && layers && has(W.osm);
      var ft = T([{ text: W.madeWith }, { text: has(W.madeWith) && withOsm ? SEP : '' }, { text: withOsm ? W.osm : '', url: OSM_URL }], { size: 7, color: C.muted, alignment: 'center' });
      if (ft) out.push({ absolutePosition: { x: side, y: page.height - 40 - 9 }, columns: [{ width: CW, stack: [ft] }] });
      if (!out.length) out.push({ text: '' });
      return { section: out, pageSize: page, pageMargins: [side, 34, side, 30], footer: null };
    }

    return {
      page: page, side: side,
      cover: cover, dayPage: dayPage, bookings: bookings, lastPage: lastPage
    };
  }

  // ── make ───────────────────────────────────────────────────────────────────
  function loadLib() {
    if (window.pdfMake && window.pdfMake.createPdf) return Promise.resolve(window.pdfMake);
    if (typeof window.loadScriptOnce !== 'function') return Promise.reject(new Error('Trip PDF: loadScriptOnce is missing'));
    return window.loadScriptOnce(PDFMAKE_SRC, PDFMAKE_SRI).then(function () {
      if (!window.pdfMake) throw new Error('Trip PDF: pdfmake did not load');
      return window.pdfMake;
    });
  }

  async function make(doc) {
    if (!doc || typeof doc !== 'object') throw new Error('Trip PDF: no document');
    doc.days = (doc.days || []).map(function (d) { d.stops = d.stops || []; return d; });
    var fontBase = slash(doc.fontBase), mapBase = slash(doc.mapBase);
    var libP = loadLib();
    var qrP = has(doc.url) || doc.days.some(function (d) { return has(d.url); })
      ? window.loadQrCode() : Promise.resolve(null);
    var idx = await limited(function () {
      return fetch(fontBase + 'index.json').then(function (r) { if (!r.ok) throw new Error('HTTP ' + r.status); return r.json(); });
    }).catch(function (e) { throw new Error('Trip PDF: could not load the font list (' + (e && e.message || e) + ')'); });
    var plan = planFonts(idx, doc);
    var korea = !!doc.korea;
    var mapIndexP = null;
    var bufs = await Promise.all(plan.files.map(function (f) { return getFont(fontBase + f); }));
    var pdfMake = await libP;
    var qrcode = await qrP;

    // pdfmake fonts + canvas faces for measuring
    var vfs = {}, fonts = {}, faces = {}, added = [];
    for (var i = 0; i < plan.files.length; i++) {
      var file = plan.files[i], name = nameOf(file);
      if (!registered[name]) {
        vfs['tripPdf/' + file] = { data: new Uint8Array(bufs[i]) };
        var p = 'tripPdf/' + file;
        fonts[name] = { normal: p, bold: p, italics: p, bolditalics: p };
        registered[name] = true;
      }
      var face = new FontFace('tripPdf-' + name, bufs[i].slice(0));
      await face.load();
      document.fonts.add(face);
      added.push(face);
      faces[name] = 'tripPdf-' + name;
    }
    if (Object.keys(vfs).length) pdfMake.addVirtualFileSystem(vfs);
    if (Object.keys(fonts).length) pdfMake.addFonts(fonts);

    try {
      var runs = makeFonter(plan);
      var measure = makeMeasure(faces);
      var B = Builder(doc, runs, measure, qrcode);
      var pageDays = doc.days.filter(function (d) { return d.page && d.stops.length; });

      // Day map sizes first: the cells a map needs follow from its size.
      var layers = null;
      if (korea) {
        // Build the day pages once without layers to learn each map's height (same code path).
        var boxes = [];
        pageDays.forEach(function (d) {
          var sec = B.dayPage(d, null);
          sec.section.forEach(function (n) { if (n.svg && n.width === CW) boxes.push({ day: d, w: CW, h: n.height }); });
        });
        layers = await loadMapLayers(doc, mapBase, boxes, true);
      }

      var content = [B.cover(layers)];
      pageDays.forEach(function (d) { content.push(B.dayPage(d, layers)); });
      var bk = B.bookings();
      if (bk) content.push(bk);
      content.push(B.lastPage(layers));

      var def = {
        pageSize: B.page,
        pageMargins: [B.side, 34, B.side, 64],
        info: { title: join([doc.title, (doc.words || {}).itinerary]), author: str(doc.brand), creator: str(doc.brand), producer: str(doc.brand) },
        language: doc.lang || 'en',
        defaultStyle: { font: runs('a', '400')[0].font, fontSize: 9, color: C.ink, lineHeight: 1.25, lineHeightMode: 'css' },
        content: content
      };
      var buf = await pdfMake.createPdf(def).getBuffer();
      return new Uint8Array(buf.buffer ? buf.buffer.slice(buf.byteOffset, buf.byteOffset + buf.byteLength) : buf);
    } finally {
      added.forEach(function (f) { try { document.fonts.delete(f); } catch (e) { /* gone */ } });
    }
  }


  // ── The GSIS course list ───────────────────────────────────────────────────
  /*
   * window.TripPdf.courses(doc) -> Promise<Uint8Array>: the same fonts and
   * engine as the trip, laid out landscape as one table per field.
   *
   * @typedef {Object} CourseListDoc
   * @property {'A4'|'Letter'} paper
   * @property {string} lang, brand, fontBase
   * @property {string|null} logo
   * @property {string} title             "GSIS course list"
   * @property {string} sem               "Fall 2026"
   * @property {string} sub               "Fall 2026 | 48 courses"
   * @property {string} made              "Made on December 10, 2026"
   * @property {string|null} note         a line saying the list is filtered, or null
   * @property {Object<string,string>} words  code, course, prof, when, fields, starred, cross
   * @property {{code:string, name:string, rows:CourseListRow[]}[]} groups
   *
   * @typedef {Object} CourseListRow
   * @property {boolean} star
   * @property {string} code, title
   * @property {string|null} tag          "In my courses" / "Taken"
   * @property {string|null} prof, profAlt
   * @property {{avg:number, text:string}|null} rate, profRate   the course's and the professor's stars
   * @property {string[]} when
   * @property {{code:string, cross:boolean}[]} fields
   */
  var GOLD = '#A8790A';
  var STAR_D = 'M5 .4l1.4 2.9 3.2.5-2.3 2.2.5 3.2L5 7.7 2.2 9.2l.5-3.2L.4 3.8l3.2-.5z';
  function registerFonts(pdfMake, plan, bufs) {
    var vfs = {}, fonts = {};
    plan.files.forEach(function (file, i) {
      var name = nameOf(file);
      if (registered[name]) return;
      var p = 'tripPdf/' + file;
      vfs[p] = { data: new Uint8Array(bufs[i]) };
      fonts[name] = { normal: p, bold: p, italics: p, bolditalics: p };
      registered[name] = true;
    });
    if (Object.keys(vfs).length) pdfMake.addVirtualFileSystem(vfs);
    if (Object.keys(fonts).length) pdfMake.addFonts(fonts);
  }

  async function courses(doc) {
    if (!doc || typeof doc !== 'object') throw new Error('Course PDF: no document');
    doc.groups = doc.groups || [];
    var fontBase = slash(doc.fontBase);
    var libP = loadLib();
    var idx = await limited(function () {
      return fetch(fontBase + 'index.json').then(function (r) { if (!r.ok) throw new Error('HTTP ' + r.status); return r.json(); });
    }).catch(function (e) { throw new Error('Course PDF: could not load the font list (' + (e && e.message || e) + ')'); });
    var plan = planFonts(idx, doc);
    var bufs = await Promise.all(plan.files.map(function (f) { return getFont(fontBase + f); }));
    var pdfMake = await libP;
    registerFonts(pdfMake, plan, bufs);
    var runs = makeFonter(plan);
    var W = doc.words || {};
    var base = runs('a', '400')[0].font;

    function T(parts, o) {
      o = o || {};
      if (!Array.isArray(parts)) parts = [{ text: parts }];
      var inl = [];
      parts.forEach(function (p) {
        if (!p || (!has(p.text) && !/^ +$/.test(String(p.text || '')))) return;
        runs(String(p.text), p.w || o.w || '400').forEach(function (r) {
          var it = { text: r.text, font: r.font };
          if (p.color) it.color = p.color;
          if (p.size) it.fontSize = p.size;
          inl.push(it);
        });
      });
      if (!inl.length || !inl.some(function (x) { return x.text.trim(); })) return null;
      var n = { text: inl, font: inl[0].font, fontSize: o.size || 9, color: o.color || C.ink, lineHeight: o.lh || 1.25 };
      ['alignment', 'margin', 'characterSpacing', 'noWrap'].forEach(function (k) { if (o[k] !== undefined) n[k] = o[k]; });
      if (o.tnum) n.fontFeatures = ['tnum'];
      return n;
    }
    function star(size, extra) {
      var n = { svg: '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><path d="' + STAR_D + '" fill="' + GOLD + '"/></svg>', width: size, height: size, font: base };
      for (var k in (extra || {})) n[k] = extra[k];
      return n;
    }
    // Five stars filled as far as the average goes, then "4.3 (12)".
    function rating(x) {
      if (!x) return null;
      var five = function (fill) { return [0, 1, 2, 3, 4].map(function (i) { return '<path transform="translate(' + i * 11 + ' 0)" d="' + STAR_D + '" fill="' + fill + '"/>'; }).join(''); };
      var w = Math.max(0, Math.min(5, x.avg)) * 11;
      return { columns: [
        { svg: '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 54 10"><defs><clipPath id="r"><rect x="0" y="0" width="' + w + '" height="10"/></clipPath></defs>' + five('#D5D5D9') + '<g clip-path="url(#r)">' + five(C.ink) + '</g></svg>', width: 35, height: 6.5, font: base, margin: [0, 1.8, 0, 0] },
        { width: 'auto', stack: compact([T(x.text, { size: 7.5, color: C.muted, tnum: true, margin: [4, 0, 0, 0] })]) }
      ], margin: [0, 2, 0, 0] };
    }
    function cell(stack, extra) {
      var n = { stack: compact(stack) };
      if (!n.stack.length) n = { text: '' };
      for (var k in (extra || {})) n[k] = extra[k];
      return n;
    }

    var A4 = { width: 841.89, height: 595.28 }, LETTER = { width: 792, height: 612 };
    var page = doc.paper === 'Letter' ? LETTER : A4;
    var side = 40, cw = page.width - side * 2;
    var anyStar = doc.groups.some(function (g) { return g.rows.some(function (r) { return r.star; }); });

    var head = [];
    var brand = [];
    if (doc.logo) brand.push({ width: 'auto', stack: [{ image: doc.logo, height: 16 }] });
    var bt = T(doc.brand, { size: 8, color: C.muted, margin: [doc.logo ? 6 : 0, 3.5, 0, 0] });
    if (bt) brand.push({ width: '*', stack: [bt] });
    if (brand.length) head.push({ columns: brand });
    head.push(T(doc.title, { size: 24, w: '700', lh: 1.15, margin: [0, 14, 0, 0] }));
    head.push(T(doc.sub, { size: 12, color: C.muted, margin: [0, 3, 0, 0] }));
    var legend = anyStar ? { width: 'auto', columns: [star(8, { width: 8, margin: [0, 2, 0, 0] }), { width: 'auto', stack: compact([T(W.starred, { size: 8.5, color: C.muted, margin: [4, 0, 0, 0] })]) }] } : null;
    head.push({ columns: compact([{ width: '*', stack: compact([T(join([doc.made, doc.note]), { size: 8.5, color: C.muted })]) }, legend]), margin: [0, 8, 0, 0] });
    head.push({ canvas: [{ type: 'line', x1: 0, y1: 0, x2: cw, y2: 0, lineWidth: 0.8, lineColor: C.ink }], margin: [0, 10, 0, 0] });

    var widths = [10, 62, '*', 150, 112, 96];
    var labels = [W.code, W.course, W.prof, W.when, W.fields];
    var content = head.slice();
    doc.groups.forEach(function (g, gi) {
      var body = [];
      var named = has(g.name) && g.name !== g.code;
      body.push([cell([T([{ text: g.code, w: '700' }, { text: named ? '   ' : '' }, { text: named ? g.name : '', color: C.muted, size: 9.5 }], { size: 12.5, lh: 1.2 })], { colSpan: 6, margin: [0, gi ? 16 : 12, 0, 3] }), {}, {}, {}, {}, {}]);
      body.push([{ text: '' }].concat(labels.map(function (l) { return cell([T(l, { size: 7, color: C.muted, characterSpacing: 0.3 })]); })));
      g.rows.forEach(function (r) {
        var fieldRuns = [];
        (r.fields || []).forEach(function (f, i) {
          if (i) fieldRuns.push({ text: '  ' });
          fieldRuns.push({ text: f.code, w: f.cross ? '400' : '700', color: f.cross ? C.muted : C.ink });
        });
        var hasCross = (r.fields || []).some(function (f) { return f.cross; });
        var when = (r.when || []).map(function (w) { return T(w, { size: 8.5, tnum: true }); });
        var row = [
          r.star ? star(8, { margin: [0, 2.5, 0, 0] }) : { text: '' },
          cell([T(r.code, { size: 8.5, tnum: true, noWrap: true })]),
          cell([T(r.title, { size: 9.5, w: '700', lh: 1.25 }), T(r.tag, { size: 7.5, color: C.muted, margin: [0, 1, 0, 0] }), rating(r.rate)]),
          cell([T(r.prof, { size: 8.5 }), T(r.profAlt, { size: 8, color: C.muted }), rating(r.profRate)]),
          cell(when.length ? when : [T('–', { size: 8.5, color: C.muted })]),
          cell([T(fieldRuns, { size: 8, lh: 1.35 }), hasCross ? T(W.cross, { size: 7, color: C.muted }) : null])
        ];
        if (r.star) row.forEach(function (c) { c.fillColor = mix(GOLD, 0.08); });
        body.push(row);
      });
      content.push({
        table: { widths: widths, headerRows: 2, keepWithHeaderRows: 1, dontBreakRows: true, body: body },
        layout: {
          hLineWidth: function (i, node) { return i === 2 ? 0.8 : i > 2 && i < node.table.body.length ? 0.4 : 0; },
          hLineColor: function (i) { return i === 2 ? C.muted : C.hair; },
          vLineWidth: function () { return 0; },
          paddingLeft: function (i) { return i === 0 ? 2 : 6; },
          paddingRight: function (i) { return i === 5 ? 2 : 6; },
          paddingTop: function (i) { return i < 2 ? 0 : 6; },
          paddingBottom: function (i) { return i < 2 ? 3 : 6; }
        }
      });
    });

    var foot = join([doc.title, doc.sem]);
    var def = {
      pageSize: { width: page.width, height: page.height },
      pageMargins: [side, 34, side, 42],
      info: { title: foot, author: str(doc.brand), creator: str(doc.brand), producer: str(doc.brand) },
      language: doc.lang || 'en',
      defaultStyle: { font: base, fontSize: 9, color: C.ink, lineHeight: 1.25, lineHeightMode: 'css' },
      footer: function (cur, total) {
        return { columns: [
          { width: '*', stack: compact([T(foot, { size: 7, color: C.muted })]) },
          { width: 'auto', stack: compact([T(cur + ' / ' + total, { size: 7, color: C.muted, tnum: true })]) }
        ], margin: [side, 16, side, 0] };
      },
      content: compact(content)
    };
    var buf = await pdfMake.createPdf(def).getBuffer();
    return new Uint8Array(buf.buffer ? buf.buffer.slice(buf.byteOffset, buf.byteOffset + buf.byteLength) : buf);
  }

  window.TripPdf = { make: make, courses: courses };
})();
