// Alumni AI Progressive Web App service worker
// ---------------------------------------------------------------------------
// Caching strategy
//   • App shell / navigations : network-first, cached shell + offline fallback
//   • Same-origin static      : stale-while-revalidate (fast, self-updating)
//   • Third-party CDN assets  : stale-while-revalidate (KaTeX, fonts)
//   • API requests            : network-only (never cache private chat data)
//
// A new worker never takes over silently: it waits until the page posts
// { type: 'SKIP_WAITING' } (the in-app "update available" toast does this),
// so users are not interrupted mid-conversation.
// ---------------------------------------------------------------------------

const CACHE_VERSION = 'v3.8.1';
const SHELL_CACHE = `alumni-ai-shell-${CACHE_VERSION}`;
const RUNTIME_CACHE = `alumni-ai-runtime-${CACHE_VERSION}`;
const OFFLINE_URL = '/offline.html';

const STATIC_ASSETS = [
    '/',
    OFFLINE_URL,
    '/manifest.webmanifest',
    '/tailwind.css',
    '/vendor/marked.min.js',
    '/vendor/purify.min.js',
    '/vendor/lucide.min.js',
    '/icons.js',
    '/logo.png',
    '/logo-256.webp',
    '/icon-72.png',
    '/icon-96.png',
    '/icon-128.png',
    '/icon-144.png',
    '/icon-152.png',
    '/icon-192.png',
    '/icon-256.png',
    '/icon-384.png',
    '/icon-512.png',
    '/icon-maskable-192.png',
    '/icon-maskable-512.png',
    '/apple-touch-icon.png',
    '/favicon.ico'
];

const CDN_HOSTS = [
    'cdn.jsdelivr.net',
    'cdnjs.cloudflare.com',
    'fonts.googleapis.com',
    'fonts.gstatic.com'
];

self.addEventListener('install', (event) => {
    event.waitUntil((async () => {
        const cache = await caches.open(SHELL_CACHE);
        // addAll() rejects the whole batch on one 404; settle each request so a
        // single missing asset can never block service-worker installation.
        await Promise.allSettled(
            STATIC_ASSETS.map((url) => cache.add(new Request(url, { cache: 'reload' })))
        );
    })());
});

self.addEventListener('activate', (event) => {
    event.waitUntil((async () => {
        const keep = new Set([SHELL_CACHE, RUNTIME_CACHE]);
        const names = await caches.keys();
        await Promise.all(names.map((name) => (keep.has(name) ? null : caches.delete(name))));

        if (self.registration.navigationPreload) {
            try { await self.registration.navigationPreload.enable(); } catch (e) { /* optional */ }
        }
        await self.clients.claim();
    })());
});

self.addEventListener('message', (event) => {
    if (event.data && event.data.type === 'SKIP_WAITING') {
        self.skipWaiting();
    }
});

async function networkFirstNavigation(request) {
    const cache = await caches.open(SHELL_CACHE);
    try {
        const response = await fetch(request);
        if (response && response.status === 200) {
            cache.put('/', response.clone());
        }
        return response;
    } catch (e) {
        return (await cache.match('/')) || (await cache.match(OFFLINE_URL)) || Response.error();
    }
}

async function staleWhileRevalidate(request, cacheName) {
    const cache = await caches.open(cacheName);
    const cached = await cache.match(request);
    const network = fetch(request).then((response) => {
        if (response && (response.status === 200 || response.type === 'opaque')) {
            cache.put(request, response.clone()).catch(() => {});
        }
        return response;
    }).catch(() => null);

    if (cached) {
        void network; // revalidate in the background
        return cached;
    }
    const fresh = await network;
    return fresh || Response.error();
}

self.addEventListener('fetch', (event) => {
    const request = event.request;
    if (request.method !== 'GET') return;

    const url = new URL(request.url);

    // 1. API: never cache. A failed request rejects so the app keeps its token
    // and shows a retry affordance instead of a misleading offline payload.
    if (url.origin === self.location.origin && url.pathname.startsWith('/api/')) {
        event.respondWith(fetch(request).catch(() => Response.error()));
        return;
    }

    // 2. Navigations: network-first with the cached shell / offline page.
    if (request.mode === 'navigate') {
        event.respondWith(networkFirstNavigation(request));
        return;
    }

    // 3. Same-origin static assets.
    if (url.origin === self.location.origin) {
        event.respondWith(staleWhileRevalidate(request, SHELL_CACHE));
        return;
    }

    // 4. Known CDNs (KaTeX, Font Awesome, Google Fonts): runtime SWR.
    if (CDN_HOSTS.includes(url.hostname)) {
        event.respondWith(staleWhileRevalidate(request, RUNTIME_CACHE));
    }
});
