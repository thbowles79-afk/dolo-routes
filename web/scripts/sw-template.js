/* Dolo Routes service worker. Generated at build time from web/scripts/sw-template.js. */
const VERSION = '__VERSION__';
const APP_CACHE = `dolo-app-${VERSION}`;
const MAP_CACHE = 'dolo-map-v1';
const PRECACHE = __PRECACHE__;
// Map style, tiles, fonts and sprites you have looked at are kept for offline use.
// No bulk prefetching: OpenFreeMap only allows that for explicit, size-limited downloads.
const MAP_HOSTS = ['tiles.openfreemap.org'];
const MAX_MAP_ENTRIES = 4000;
// Ski data (data/*.json) changes without its file name changing, so it is fetched fresh when online.
const DATA_FILE = /\/data\/[^/]+\.json$/;
const NETWORK_WAIT_MS = 4000;

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches
      .open(APP_CACHE)
      // 'reload' skips the browser's HTTP cache, so a new version never stores the previous deploy's files.
      .then((cache) => cache.addAll(PRECACHE.map((url) => new Request(url, { cache: 'reload' }))))
      .then(() => self.skipWaiting()),
  );
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    (async () => {
      for (const key of await caches.keys()) {
        if (key.startsWith('dolo-app-') && key !== APP_CACHE) await caches.delete(key);
      }
      await self.clients.claim();
    })(),
  );
});

async function trim(cache) {
  const keys = await cache.keys();
  for (let i = 0; i < keys.length - MAX_MAP_ENTRIES; i++) await cache.delete(keys[i]);
}

// Don't cache an HTML fallback page under a data or asset URL.
const cacheable = (response) => response.ok && !(response.headers.get('content-type') || '').includes('text/html');

/**
 * Network first for ski data: the latest deploy when online (a quick 304 when nothing changed), the saved copy
 * offline or when the network takes longer than NETWORK_WAIT_MS. A slow download still refreshes the saved copy.
 */
async function networkFirst(event, cache) {
  const request = event.request;
  const network = fetch(request, { cache: 'no-cache' }).then(async (response) => {
    if (cacheable(response)) await cache.put(request, response.clone());
    return response;
  });
  event.waitUntil(network.then(() => undefined, () => undefined));
  const hit = await cache.match(request, { ignoreSearch: true });
  if (!hit) return network;
  const slow = new Promise((resolve) => setTimeout(resolve, NETWORK_WAIT_MS, null));
  const response = await Promise.race([network.catch(() => null), slow]);
  return response && response.ok ? response : hit;
}

self.addEventListener('fetch', (event) => {
  const request = event.request;
  if (request.method !== 'GET') return;
  const url = new URL(request.url);

  if (url.origin === self.location.origin) {
    event.respondWith(
      (async () => {
        const cache = await caches.open(APP_CACHE);
        if (request.mode === 'navigate') {
          // Fresh page when online (picks up new deploys), cached page when offline.
          try {
            return await fetch(request);
          } catch {
            return (await cache.match('./')) || (await cache.match('./index.html')) || Response.error();
          }
        }
        if (DATA_FILE.test(url.pathname)) return networkFirst(event, cache);
        const hit = await cache.match(request, { ignoreSearch: true });
        if (hit) return hit;
        const response = await fetch(request);
        if (cacheable(response)) cache.put(request, response.clone());
        return response;
      })(),
    );
    return;
  }

  if (MAP_HOSTS.includes(url.hostname)) {
    // Stale-while-revalidate: instant from cache on the mountain, refreshed in the background.
    event.respondWith(
      (async () => {
        const cache = await caches.open(MAP_CACHE);
        const hit = await cache.match(request);
        const refresh = fetch(request)
          .then(async (response) => {
            if (response.ok) {
              await cache.put(request, response.clone());
              void trim(cache);
            }
            return response;
          })
          .catch(() => hit || Response.error());
        if (hit) {
          event.waitUntil(refresh.then(() => undefined));
          return hit;
        }
        return refresh;
      })(),
    );
  }
});
