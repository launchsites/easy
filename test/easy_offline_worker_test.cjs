const { createHash, webcrypto } = require('node:crypto');
const { readFileSync } = require('node:fs');
const { test } = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');

const scope = 'https://easy.test/workspace/';
const workerCode = readFileSync('web/easy_offline_worker.js', 'utf8');

class TestCaches {
  #caches = new Map();

  async open(name) {
    if (!this.#caches.has(name)) {
      const records = new Map();
      this.#caches.set(name, {
        match: async (url) => records.get(url.toString())?.clone(),
        put: async (url, response) => records.set(url.toString(), response.clone()),
      });
    }
    return this.#caches.get(name);
  }

  async keys() {
    return Array.from(this.#caches.keys());
  }

  async delete(name) {
    return this.#caches.delete(name);
  }
}

function build(revision) {
  const script = `main.dart.${revision}.js`;
  const files = new Map([
    ['index.html', `<title>Easy ${revision}</title>`],
    ['flutter_bootstrap.js', `load('${script}');`],
    [script, `const version = '${revision}';`],
    ['canvaskit/canvaskit.wasm', 'common engine'],
  ]);
  const entries = Array.from(files, ([url, body]) => ({
    url,
    size: Buffer.byteLength(body),
    hash: createHash('sha256').update(body).digest('hex').slice(0, 8),
  }));
  files.set('precache_manifest.json', JSON.stringify({ version: 1, entries }));
  return { script, files };
}

function worker({ caches, files, script }) {
  const handlers = {};
  const requested = [];
  let connected = true;
  vm.runInNewContext(workerCode, {
    URL,
    Response,
    TextEncoder,
    Uint8Array,
    crypto: webcrypto,
    caches,
    fetch: async (input) => {
      const path = new URL(typeof input === 'object' && 'url' in input
        ? input.url : input).pathname.slice('/workspace/'.length);
      requested.push(path);
      if (!connected) throw new TypeError('Network unavailable');
      const body = files.get(path || 'index.html');
      return body === undefined
        ? new Response('', { status: 404 })
        : new Response(body);
    },
    self: {
      registration: { scope },
      location: { href: `${scope}easy_offline_worker.js?entry=${script}` },
      skipWaiting: async () => {},
      clients: { claim: async () => {} },
      addEventListener: (name, handler) => { handlers[name] = handler; },
    },
  });
  const event = (type, request) => {
    let result;
    handlers[type]({
      request,
      waitUntil: (future) => { result = future; },
      respondWith: (future) => { result = future; },
    });
    return result;
  };
  return {
    requested,
    install: () => event('install'),
    activate: () => event('activate'),
    setOffline: () => { connected = false; },
    request: (path, mode = 'cors') => event('fetch', {
      method: 'GET', url: new URL(path, scope).href, mode,
    }),
  };
}

test('a verified release can restart offline and caches only app assets', async () => {
  const current = build('12345678');
  const active = worker({ caches: new TestCaches(), ...current });
  await active.install();
  await active.activate();
  active.setOffline();
  assert.equal(await (await active.request('?resume', 'navigate')).text(),
    current.files.get('index.html'));
  assert.equal(await (await active.request(current.script)).text(),
    current.files.get(current.script));
  assert.equal(active.request('private-records.json'), undefined);
  assert.equal(active.request('https://provider.test/profile'), undefined);
});

test('upgrade reuses verified assets and can serve an older open tab', async () => {
  const caches = new TestCaches();
  const first = build('12345678');
  await worker({ caches, ...first }).install();
  const second = build('87654321');
  const next = worker({ caches, ...second });
  await next.install();
  await next.activate();
  assert.ok(!next.requested.includes('canvaskit/canvaskit.wasm'));
  next.setOffline();
  assert.equal(await (await next.request('', 'navigate')).text(),
    second.files.get('index.html'));
  assert.equal(await (await next.request(first.script)).text(),
    first.files.get(first.script));
});

test('a mismatched response never replaces the last complete release', async () => {
  const caches = new TestCaches();
  const first = build('12345678');
  const active = worker({ caches, ...first });
  await active.install();
  const second = build('87654321');
  second.files.set(second.script, 'Different bytes');
  const broken = worker({ caches, ...second });
  await assert.rejects(broken.install(), /integrity check failed/);
  active.setOffline();
  assert.equal(await (await active.request('', 'navigate')).text(),
    first.files.get('index.html'));
  assert.equal((await caches.keys()).length, 2);
});
