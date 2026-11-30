'use strict';

const scope = new URL(self.registration.scope);
const manifestUrl = new URL('precache_manifest.json', scope);
const indexUrl = new URL('index.html', scope);
const stateUrl = new URL('__easy_offline_state__', scope);
const cachePrefix = `easy-offline-v1:${scope.href}:`;
const stateCacheName = `${cachePrefix}state`;
const expectedEntry = new URL(self.location.href).searchParams.get('entry');
const byteLimit = 64 * 1024 * 1024;
const deliveryPaths = /^(?:(?:assets|canvaskit|icons)\/|(?:index\.html|manifest\.json|version\.json|favicon\.png|easy_backup_kdf_worker\.js|flutter(?:_bootstrap)?\.js|main\.dart[.\w-]*\.(?:js|mjs|wasm))$)/;
const immutablePath = /\.[a-f0-9]{8}\./;
let activeState;

self.addEventListener('install', (event) => {
  event.waitUntil(prepareOfflineBuild().then(() => self.skipWaiting()));
});

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    const state = await offlineState();
    await self.clients.claim();
    const preserve = new Set([stateCacheName, state?.current, state?.previous]);
    for (const name of await caches.keys()) {
      if (name.startsWith(cachePrefix) && !preserve.has(name)) {
        await caches.delete(name);
      }
    }
  })());
});

self.addEventListener('fetch', (event) => {
  const request = event.request;
  const url = new URL(request.url);
  if (request.method !== 'GET' ||
      url.origin !== scope.origin ||
      !url.pathname.startsWith(scope.pathname)) return;

  if (request.mode === 'navigate') {
    event.respondWith(serve(request, indexUrl, false));
    return;
  }
  const path = url.pathname.slice(scope.pathname.length);
  if (deliveryPaths.test(path)) {
    const canonical = new URL(path, scope);
    event.respondWith(serve(request, canonical, immutablePath.test(path)));
  }
});

function offlineState() {
  activeState ??= caches.open(stateCacheName).then(async (cache) => {
    const saved = await cache.match(stateUrl);
    if (!saved) return null;
    return saved.json();
  });
  return activeState;
}

async function cachedAsset(url) {
  const state = await offlineState();
  for (const name of [state?.current, state?.previous]) {
    if (!name) continue;
    const asset = await (await caches.open(name)).match(url);
    if (asset) return asset;
  }
}

async function serve(request, fallbackUrl, immutable) {
  const cached = await cachedAsset(fallbackUrl).catch(() => null);
  if (cached && immutable) return cached;
  try {
    const response = await fetch(request);
    if (response.ok || !cached) return response;
  } catch (error) {
    if (!cached) throw error;
  }
  return cached;
}

async function loadManifest() {
  const response = await fetch(manifestUrl, { cache: 'no-store', redirect: 'error' });
  if (!response.ok) throw new Error('Offline manifest is unavailable.');
  const raw = await response.text();
  const manifest = JSON.parse(raw);
  if (manifest.version !== 1 || !Array.isArray(manifest.entries) ||
      manifest.entries.length > 1000) {
    throw new Error('Invalid offline manifest.');
  }
  const seen = new Set();
  let total = 0;
  const entries = manifest.entries.filter(({ url }) => deliveryPaths.test(url));
  for (const entry of entries) {
    if (typeof entry.url !== 'string' ||
        !/^[\w./-]+$/.test(entry.url) ||
        entry.url.split('/').includes('..') ||
        typeof entry.hash !== 'string' || !/^[a-f0-9]{8}$/.test(entry.hash) ||
        !Number.isSafeInteger(entry.size) || entry.size < 0 ||
        seen.has(entry.url)) {
      throw new Error('Invalid offline asset.');
    }
    seen.add(entry.url);
    total += entry.size;
  }
  if (total > byteLimit ||
      !seen.has(expectedEntry) ||
      !seen.has('index.html') ||
      !seen.has('flutter_bootstrap.js')) {
    throw new Error('Offline assets do not match the current Easy build.');
  }
  return { raw, entries };
}

async function sha256Hex(bytes) {
  const digest = await crypto.subtle.digest('SHA-256', bytes);
  return Array.from(new Uint8Array(digest), (byte) =>
    byte.toString(16).padStart(2, '0')).join('');
}

async function prepareOfflineBuild() {
  const manifest = await loadManifest();
  const id = await sha256Hex(new TextEncoder().encode(manifest.raw));
  const candidate = `${cachePrefix}${id}`;
  const state = await offlineState();
  if (state?.current === candidate) return;
  const source = state?.current ? await caches.open(state.current) : null;
  const sourceManifest = await source?.match(manifestUrl);
  const sourceEntries = new Map(
    ((await sourceManifest?.json())?.entries ?? []).map((entry) => [entry.url, entry]),
  );
  const cache = await caches.open(candidate);
  try {
    // Reuse unchanged engine and font resources. Bound new downloads so the
    // offline install can run while the workspace remains interactive.
    for (let i = 0; i < manifest.entries.length; i += 3) {
      const batch = manifest.entries.slice(i, i + 3);
      const results = await Promise.allSettled(batch.map(async (entry) => {
        const url = new URL(entry.url, scope);
        const prior = sourceEntries.get(entry.url);
        let response = prior?.hash === entry.hash && prior.size === entry.size
          ? await source.match(url)
          : null;
        if (!response) {
          response = await fetch(url, { cache: 'no-store', redirect: 'error' });
          if (!response.ok) throw new Error(`Unable to cache ${entry.url}.`);
          const bytes = await response.clone().arrayBuffer();
          if (bytes.byteLength !== entry.size ||
              !(await sha256Hex(bytes)).startsWith(entry.hash)) {
            throw new Error(`Offline integrity check failed for ${entry.url}.`);
          }
        }
        await cache.put(url, response);
      }));
      const failure = results.find((result) => result.status === 'rejected');
      if (failure) throw failure.reason;
    }
    if ((await loadManifest()).raw !== manifest.raw) {
      throw new Error('The Easy build changed during offline installation.');
    }
    await cache.put(manifestUrl, new Response(JSON.stringify({ entries: manifest.entries })));
    const stateCache = await caches.open(stateCacheName);
    const next = { current: candidate, previous: state?.current ?? null };
    await stateCache.put(stateUrl, new Response(JSON.stringify(next)));
    activeState = Promise.resolve(next);
  } catch (error) {
    if (state?.previous !== candidate) await caches.delete(candidate);
    throw error;
  }
}
