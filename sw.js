// App-shell service worker: enables install + a minimal offline fallback,
// and is what makes "Play vs Bot" work with no connection once the app
// has been opened at least once. WebSocket traffic to the relay never
// touches this (fetch events don't fire for it) — online modes still
// need a live connection. Every same-origin GET is network-first: this
// site iterates often, and a stale cached response silently overriding a
// fresh deploy is worse than the offline fallback is worth trading away.
// Falls back to cache only when the network is actually unreachable.
const CACHE_VERSION = 'dots-shell-v4'
const SHELL = [
  '/',
  '/index.html',
  '/styles.css?v=4',
  '/app.js',
  '/dots-engine.js',
  '/bot.js',
  '/board.js',
  '/ws-client.js',
  '/manifest.webmanifest',
  '/icons/icon-192.png',
  '/icons/icon-512.png',
  '/icons/icon-512-maskable.png',
  '/icons/apple-touch-icon.png',
  '/icons/favicon-32.png',
]

self.addEventListener('install', (event) => {
  self.skipWaiting() // new version takes over on the next load, no prompt needed
  event.waitUntil(
    caches.open(CACHE_VERSION).then((cache) => cache.addAll(SHELL)).catch(() => {})
  )
})

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys().then((keys) =>
      Promise.all(keys.filter((k) => k !== CACHE_VERSION).map((k) => caches.delete(k)))
    ).then(() => self.clients.claim())
  )
})

self.addEventListener('fetch', (event) => {
  const req = event.request
  if (req.method !== 'GET') return
  const url = new URL(req.url)
  if (url.origin !== self.location.origin) return // leave fonts etc. to the network

  event.respondWith(
    fetch(req).then((res) => {
      const copy = res.clone()
      caches.open(CACHE_VERSION).then((c) => c.put(req, copy))
      return res
    }).catch(() => caches.match(req).then((r) => r || (req.mode === 'navigate' ? caches.match('/index.html') : undefined)))
  )
})
