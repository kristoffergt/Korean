// App-shell caching for offline resilience / fast repeat loads: the shell
// (this HTML file, its icons, and the pinned-version CDN scripts/fonts it
// loads) survives a flaky connection or a fully offline relaunch. Data is
// never cached here (see isSupabase below). The one part of the app that works
// offline, the to-do list, keeps its own copy and its queue of changes in the
// page (index.html, TO-DOS WITHOUT A CONNECTION); this worker only makes sure
// the page itself can open.
const CACHE = 'productivity-tracker-shell-v6';
const SHELL_URLS = [
  './',
  'index.html',
  'manifest.json',
  'icon-192.png',
  'icon-512.png',
  'icon-maskable-512.png',
  'apple-touch-icon.png',
];

self.addEventListener('install', (e) => {
  e.waitUntil(caches.open(CACHE).then((c) => c.addAll(SHELL_URLS)));
  self.skipWaiting();
});

// The strings a push is rendered with (see the push handler below). Its own
// cache so a new shell version does not throw it away with the old shell.
const NOTIF_I18N_CACHE = 'pt-notif-i18n';
const NOTIF_I18N_URL = './__notif-i18n.json';

self.addEventListener('activate', (e) => {
  e.waitUntil(
    caches.keys().then((keys) =>
      Promise.all(keys.filter((k) => k !== CACHE && k !== NOTIF_I18N_CACHE && k !== SERVED_CACHE).map((k) => caches.delete(k)))
    )
  );
  self.clients.claim();
});

// Never intercept Supabase -- every account-scoped read/write lives there,
// and a service-worker cache is exactly how a shared or later-signed-out
// device could hand someone else a previous session's response. Letting
// the request pass through untouched is the safe default; this line exists
// so nobody "fixes" the fetch handler below into covering it by accident.
function isSupabase(url) {
  return url.hostname.endsWith('.supabase.co');
}
// Google Maps hosts (Google Fonts is not one of them: it stays cached).
function isGoogleMaps(url) {
  const h = url.hostname;
  if (h === 'fonts.googleapis.com' || h === 'fonts.gstatic.com') return false;
  return h.endsWith('.googleapis.com') || h.endsWith('.gstatic.com') || h === 'google.com' || h.endsWith('.google.com') || h.endsWith('.ggpht.com');
}

// The app is the document at the worker's scope ('/' or '/index.html').
function isAppDocument(url) {
  const root = new URL(self.registration.scope).pathname;
  return url.pathname === root || url.pathname === root + 'index.html';
}

// A stored document carries two marks: x-doc-id, a hash of its content, and
// x-doc-ver, the number in its <meta name="app-version">. The host's own etag
// cannot tell one version from the next: GitHub Pages makes it from the time
// of the push, so a push that only carried the desktop app offered every
// visitor a reload onto the page they already had (26 Dec).
async function docMarks(r) {
  const id = r.headers.get('x-doc-id');
  if (id) return { id, ver: r.headers.get('x-doc-ver') || '' };
  return (await readDoc(r.clone())).marks;
}
async function readDoc(r) {
  const buf = await r.arrayBuffer();
  const hash = new Uint8Array(await crypto.subtle.digest('SHA-256', buf));
  const id = Array.from(hash.slice(0, 12), (b) => b.toString(16).padStart(2, '0')).join('');
  const head = new TextDecoder().decode(buf.slice(0, 4096));
  const m = head.match(/<meta name="app-version" content="(\d+)"/);
  return { buf, marks: { id, ver: m ? m[1] : '' } };
}
// Stores a document fetched just now, with its marks, and answers them.
async function storeDoc(cache, key, res) {
  const { buf, marks } = await readDoc(res);
  const headers = new Headers(res.headers);
  headers.delete('content-encoding');
  headers.delete('content-length');
  headers.set('x-doc-id', marks.id);
  headers.set('x-doc-ver', marks.ver);
  await cache.put(new Request(key), new Response(buf, { status: 200, headers }));
  return marks;
}
// What to tell a page showing `was` when `now` is live: nothing for the same
// content, 'wk-shell-updated' (which offers a reload) when the version number
// went up, else 'wk-shell-minor', which offers nothing.
function changeType(was, now) {
  if (was.id === now.id) return '';
  return was.ver && now.ver !== was.ver ? 'wk-shell-updated' : 'wk-shell-minor';
}

async function tellClients(msg) {
  const all = await self.clients.matchAll({ type: 'window' });
  all.forEach((c) => c.postMessage(msg));
}

self.addEventListener('fetch', (e) => {
  const req = e.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  if (isSupabase(url)) return; // let the browser handle it, untouched
  // Google's sign-in script and the calls it makes: never cached. The script
  // is not versioned per URL, and a stored copy of one of its status answers
  // would be replayed to the next sign-in.
  if (url.hostname === 'accounts.google.com') return;
  // Sign in with Apple's script and Apple's sign-in pages: the same, never kept.
  if (url.hostname === 'appleid.cdn-apple.com' || url.hostname === 'appleid.apple.com') return;
  // Google Maps (the map script, its tiles, place search and details) is
  // never kept: Google's terms forbid storing its content, and it changes
  // under the same addresses. Google Fonts stays cached as before.
  if (isGoogleMaps(url)) return;
  // A video (the showcase's Desk film) asks for byte ranges, and Safari plays
  // only from a 206 answer. A cached whole file would break that, and the
  // Cache API refuses to keep a partial answer, so media goes past untouched.
  if (req.headers.has('range') || req.destination === 'video' || req.destination === 'audio') return;

  // Navigations (the HTML document itself). This file is 2.3 MB, 640 KB of it
  // over the wire, so network-first meant every single open -- including an
  // app-switcher relaunch from the home screen -- waited for the whole
  // document before it could draw anything. That is most of what "loads for a
  // while when opening the app" is.
  //
  // So: the cached copy is served AT ONCE and the network copy is fetched
  // alongside it and cached for next time. The old comment here warned that a
  // cache-first document is how a service worker bricks an app after a real
  // deploy, and that is still true of cache-ONLY -- the revalidate half is
  // what answers it. When the copy that lands differs from the one that was
  // served, the page is told, and it offers a reload rather than taking one:
  // never pull the document out from under somebody mid-sentence.
  // Only the app's own document. Every other page on the site (/resume,
  // /privacy.html, the /f/ short links...) is left to the browser: GitHub
  // Pages answers /resume with a redirect to /resume/, and Chrome fails a
  // navigation outright (ERR_FAILED) when a worker hands it a redirected
  // response, so routing those through here broke them.
  if (req.mode === 'navigate' && !isAppDocument(url)) return;
  // Desk's windows (?desk=...) take the network's copy first, the cached one
  // only offline: Desk loads its page once and keeps it for hours, so a copy
  // a version behind stayed on the desktop (19 Dec).
  if (req.mode === 'navigate' && url.searchParams.has('desk')) {
    e.respondWith(
      fetch(req, { cache: 'no-cache' }).catch(() => caches.open(CACHE).then((c) => c.match(req, { ignoreSearch: true })))
    );
    return;
  }
  if (req.mode === 'navigate') {
    e.respondWith(
      caches.open(CACHE).then((c) =>
        // ignoreSearch, because a ?go=... deep link out of an email is the same
        // document as a plain open. The copy is stored under the bare path for
        // the same reason: otherwise every distinct query string would write
        // its own entry and the plain open would go on being served an old one.
        // A plain Request is the right key even though this is a navigation --
        // mode 'navigate' cannot be constructed from script, and Cache.match
        // compares the URL rather than the mode.
        c.match(req, { ignoreSearch: true }).then((cached) => {
          const key = url.origin + url.pathname;
          // Copied before `cached` is handed to the browser: its body can be
          // read only once, and a copy taken after that fails.
          const kept = cached && cached.clone();
          const shown = cached && cached.clone();
          // no-cache: revalidate with the host rather than taking the
          // browser's own copy, which GitHub Pages lets it keep for 10 min.
          const fresh = fetch(key + url.search, { cache: 'no-cache', credentials: 'same-origin' })
            .then((res) => {
              // The same Chrome rule as above, should the host ever redirect
              // the app itself: hand on the content, not the redirect.
              if (res && res.redirected) res = new Response(res.body, { status: res.status, statusText: res.statusText, headers: res.headers });
              if (res && res.ok) {
                // Stored BEFORE the page hears of it, or a reload pressed at
                // once is served the old copy again.
                const copy = res.clone();
                const etag = (x) => x.headers.get('etag') || '';
                e.waitUntil((async () => {
                  if (cached && cached.headers.get('x-doc-id') && etag(copy) && etag(copy) === etag(cached)) return;
                  const was = cached && await docMarks(kept);
                  const now = await storeDoc(c, key, copy);
                  if (!cached) { noteServed(e.resultingClientId, now); return; }
                  const type = changeType(was, now);
                  if (type) await tellClients({ type });
                })().catch(() => {}));
              }
              return res;
            })
            .catch(() => null);
          // Nothing cached yet (a first visit) means there is nothing to be
          // instant with, so that one load waits for the network as before,
          // with the precached shell as the offline fallback it always had.
          if (!cached) {
            return fresh.then((res) => {
              if (res) return res;
              return c.match('index.html').then((r) => {
                if (r) e.waitUntil(docMarks(r.clone()).then((m) => noteServed(e.resultingClientId, m)));
                return r;
              });
            });
          }
          e.waitUntil(fresh);
          e.waitUntil(docMarks(shown).then((m) => noteServed(e.resultingClientId, m)));
          return cached;
        })
      )
    );
    return;
  }

  // Everything else this app actually loads (this file's own static
  // assets, plus the pinned-version CDN scripts/fonts) is effectively
  // immutable per URL -- cache-first, network as the fallback/backfill.
  e.respondWith(
    caches.match(req).then((cached) => {
      if (cached) return cached;
      return fetch(req).then((res) => {
        if (res && res.ok) {
          const copy = res.clone();
          caches.open(CACHE).then((c) => c.put(req, copy));
        }
        return res;
      }).catch(() => cached);
    })
  );
});

// ---------------------------------------------------------------------------
// Push notifications. The server sends a notification's type and params, not
// finished text (supabase/functions/send-push), and the text is built here in
// the phone's own language, from strings the app hands over on every load
// and language change -- the same strings, and the same rules, the bell uses
// in renderNotifText(). Anything unrecognised falls back to the stored
// English title and body, exactly as the bell does.
// ---------------------------------------------------------------------------
// WHICH copy of the document each open window was given. An installed app
// on a phone is resumed, not reopened, so it can go on showing a document
// the worker replaced days ago, and comparing the network against the CACHE
// then says "nothing new" while the screen is stale (real-user report: the
// new chat had shipped and never reached the app). So the page asks, when it
// comes back to the front, whether the live document differs from the one IT
// is showing. Kept in a cache rather than a variable: the worker is stopped
// whenever it is idle and a variable would not survive that.
const SERVED_CACHE = 'pt-served-doc';
function noteServed(clientId, marks) {
  if (!clientId || !marks) return;
  return caches.open(SERVED_CACHE).then((c) => c.put('./__served/' + clientId, new Response(marks.id + '|' + marks.ver)));
}
async function checkShell(client, path) {
  const c = await caches.open(SERVED_CACHE);
  const hit = await c.match('./__served/' + client.id);
  const served = hit ? (await hit.text()).split('|') : [];
  let res;
  try { res = await fetch(path, { cache: 'no-cache', credentials: 'same-origin' }); } catch (_) { return; }
  if (!res || !res.ok) return;
  const now = await storeDoc(await caches.open(CACHE), new URL(path, self.location).href, res);
  // A record without the bar is from before the marks: nothing to compare.
  const type = served.length === 2 ? changeType({ id: served[0], ver: served[1] }, now) : '';
  if (type) client.postMessage({ type, resume: true });
  // Forget windows that are gone.
  const live = new Set((await self.clients.matchAll({ type: 'window' })).map((w) => w.id));
  (await c.keys()).forEach((k) => { const id = k.url.split('/__served/')[1]; if (id && !live.has(id)) c.delete(k); });
}

self.addEventListener('message', (e) => {
  const d = e.data;
  if (d && d.type === 'pt-check-shell' && e.source) { e.waitUntil(checkShell(e.source, d.path || './')); return; }
  // Reload pressed: fetch the live document, store it, THEN answer, so the
  // reload that follows is served the new copy.
  if (d && d.type === 'pt-refresh-shell') {
    const port = e.ports && e.ports[0];
    const path = d.path || './';
    e.waitUntil((async () => {
      try {
        const res = await fetch(path, { cache: 'reload', credentials: 'same-origin' });
        if (res && res.ok) {
          await storeDoc(await caches.open(CACHE), new URL(path, self.location).href, res);
        }
      } catch (_) { /* offline: the reload still happens */ }
      if (port) port.postMessage({ done: true });
    })());
    return;
  }
  if (!d || d.type !== 'pt-notif-i18n') return;
  const body = JSON.stringify({ lang: d.lang || 'en', strings: d.strings || {} });
  e.waitUntil(caches.open(NOTIF_I18N_CACHE).then((c) =>
    c.put(NOTIF_I18N_URL, new Response(body, { headers: { 'Content-Type': 'application/json' } }))));
});

async function readNotifI18n() {
  try {
    const c = await caches.open(NOTIF_I18N_CACHE);
    const r = await c.match(NOTIF_I18N_URL);
    if (r) return await r.json();
  } catch (_) { /* fall through to English */ }
  return { lang: 'en', strings: {} };
}

// localDateStr() in index.html, which reads the day from a YYYY-MM-DD string.
function pushDate(iso, lang) {
  const parts = String(iso).split('-');
  if (parts.length !== 3) return String(iso);
  // Year first in Korean, Japanese and Chinese, as the page writes it.
  if (['ko', 'ja', 'zh-Hans', 'zh-Hant'].includes(lang)) return parts[0] + '/' + parts[1] + '/' + parts[2];
  // German writes the day first with dots.
  return lang === 'de' ? parts[2] + '.' + parts[1] + '.' + parts[0] : parts[2] + '/' + parts[1] + '/' + parts[0];
}

function pushText(n, i18n) {
  const s = i18n.strings || {};
  const p = n.params || {};
  const lang = i18n.lang;
  if (n.type === 'push_test') return { title: s.testTitle || 'Push notifications are on', body: s.testBody || '' };
  // An announcement from the admin: its own title and message, as written.
  if (n.type === 'announcement') return { title: n.title || 'kristoffergt', body: n.body || '' };
  if (n.type === 'system' && p.key === 'site_pin_required' && s.pinTitle) return { title: s.pinTitle, body: s.pinBody || '' };
  if (n.type === 'reminder' && p.event_title && s.reminderTitleTpl) {
    return { title: s.reminderTitleTpl.replace('{title}', p.event_title), body: p.date ? pushDate(p.date, lang) : (n.body || '') };
  }
  if (n.type === 'yonsei_board' && typeof p.count === 'number' && s.yonseiOne) {
    return { title: p.count > 1 ? s.yonseiMany : s.yonseiOne, body: n.body || '' };
  }
  // The other Boards parts: Yonsei Board and Events.
  if ((n.type === 'yonsei_unotice' || n.type === 'yonsei_event') && typeof p.count === 'number') {
    const one = n.type === 'yonsei_unotice' ? s.yonseiUOne : s.yonseiEOne;
    const many = n.type === 'yonsei_unotice' ? s.yonseiUMany : s.yonseiEMany;
    if (one) return { title: p.count > 1 ? (many || one) : one, body: n.body || '' };
  }
  // A reminder written to the app: what it said, then the time it was for.
  // localeTag mirrors LOCALE_TAGS in index.html.
  if (n.type === 'pt_reminder') {
    const localeTag = ({ ko: 'ko-KR', ja: 'ja-JP', vi: 'vi-VN', 'zh-Hans': 'zh-CN', 'zh-Hant': 'zh-TW', fr: 'fr-FR', de: 'de-DE', es: 'es-ES', id: 'id-ID', ms: 'ms-MY' })[lang] || 'en-US';
    let time = '';
    try { if (p.at) time = new Date(p.at).toLocaleTimeString(localeTag, { hour: '2-digit', minute: '2-digit' }); } catch (_) {}
    const word = s.ptReminderTitle || 'Reminder';
    return p.text ? { title: p.text, body: [word, time].filter(Boolean).join(' | ') } : { title: word, body: time };
  }
  if (n.type === 'link_accepted' && p.name && s.linkAcceptedTpl) {
    return { title: s.linkAcceptedTpl.replace('{name}', p.name), body: n.body || '' };
  }
  if ((n.type === 'daily_recap' || n.type === 'weekly_recap') && typeof p.count === 'number') {
    const daily = n.type === 'daily_recap';
    const tpl = p.count === 1 ? (daily ? s.dailyOne : s.weeklyOne) : (daily ? s.dailyMany : s.weeklyMany);
    if (tpl) return { title: tpl.replace('{n}', String(p.count)), body: n.body || (p.date ? pushDate(p.date, lang) : '') };
  }
  return { title: n.title || 'kristoffergt', body: n.body || '' };
}

self.addEventListener('push', (e) => {
  let n = {};
  try { n = e.data ? e.data.json() : {}; } catch (_) { n = { title: e.data ? e.data.text() : '' }; }
  // Every push has to show something: iOS withdraws push from a web app that
  // receives one and draws nothing.
  e.waitUntil(readNotifI18n().then((i18n) => {
    const text = pushText(n, i18n);
    return self.registration.showNotification(text.title, {
      body: text.body,
      icon: 'icon-192.png',
      badge: 'icon-192.png',
      lang: i18n.lang,
      tag: n.id ? 'pt-notif-' + n.id : 'pt-notif',
      data: { id: n.id || null },
    });
  }));
});

// A tap opens the thing the notification is about. An app already open is
// brought forward and told which one; otherwise the app opens cold with
// ?notif=<id>, which handleDeepLinkParam() in index.html follows once signed in.
self.addEventListener('notificationclick', (e) => {
  e.notification.close();
  const id = e.notification.data && e.notification.data.id;
  const url = new URL(id ? './?notif=' + encodeURIComponent(id) : './', self.registration.scope).href;
  e.waitUntil((async () => {
    const all = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    const open = all.find((c) => c.url.startsWith(self.registration.scope));
    if (open) {
      await open.focus();
      if (id) open.postMessage({ type: 'pt-open-notif', id });
      return;
    }
    await self.clients.openWindow(url);
  })());
});
