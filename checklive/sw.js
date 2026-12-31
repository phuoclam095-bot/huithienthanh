/* CheckLive static PWA service worker — network-first cho file cùng origin (để cập nhật
 * js/config.js / giao diện mới ngay khi online), cache dự phòng khi offline.
 * OneSignal có service worker riêng ở push/onesignal/OneSignalSDKWorker.js (không đụng nhau). */
const CACHE = 'checklive-static-v30';
const SHELL = [
  './',
  './index.html',
  './pr.html',
  './policy.html',
  './css/style.css',
  './css/pr.css',
  './og-pr.png',
  './js/config.js',
  './js/app.js',
  './manifest.webmanifest',
  './favicon.svg',
  './icons/icon-192.png',
  './icons/icon-512.png',
  './icons/icon-maskable-192.png',
  './icons/icon-maskable-512.png',
  './icons/apple-touch-icon.png',
  './icons/favicon-32.png',
  './icons/notification-icon-256.png',
];

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches.open(CACHE).then((cache) => cache.addAll(SHELL)).then(() => self.skipWaiting())
  );
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k))))
      .then(() => self.clients.claim())
  );
});

self.addEventListener('fetch', (event) => {
  const req = event.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);

  // CDN thư viện (OneSignal): stale-while-revalidate để vẫn mở được offline
  if (url.hostname === 'cdn.onesignal.com') {
    event.respondWith(
      caches.open(CACHE).then(async (cache) => {
        const cached = await cache.match(req);
        const network = fetch(req)
          .then((res) => {
            if (res && (res.ok || res.type === 'opaque')) cache.put(req, res.clone());
            return res;
          })
          .catch(() => cached);
        return cached || network;
      })
    );
    return;
  }

  if (url.origin !== self.location.origin) return; // dữ liệu / websocket khác origin: không cache

  // Không can thiệp service worker của OneSignal / chính sw.js
  if (url.pathname.endsWith('/sw.js') || url.pathname.indexOf('/push/onesignal/') !== -1) return;

  event.respondWith(
    fetch(req)
      .then((res) => {
        if (res && res.ok) {
          const copy = res.clone();
          caches.open(CACHE).then((cache) => cache.put(req, copy));
        }
        return res;
      })
      .catch(() =>
        caches.match(req).then((cached) => {
          if (cached) return cached;
          if (req.mode === 'navigate') return caches.match('./index.html');
          return Response.error();
        })
      )
  );
});
