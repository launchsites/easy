const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { test } = require('node:test');
const vm = require('node:vm');

const pageScript = readFileSync('web/index.html', 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
const bootstrap = readFileSync('web/flutter_bootstrap.js', 'utf8')
  .replace('{{flutter_js}}', '')
  .replace('{{flutter_build_config}}', '');

function fixture() {
  const baseURI = 'https://easy.test/workspace/';
  const startup = { hidden: true, remove() { this.removed = true; } };
  const status = { textContent: 'Opening your workspace…' };
  const retry = Object.assign(new EventTarget(), { hidden: true });
  const brand = { textContent: '' };
  const elements = {
    'easy-startup': startup,
    'easy-startup-status': status,
    'easy-startup-retry': retry,
    'easy-startup-brand': brand,
  };
  class Script {
    constructor(src) { this.src = src; }
  }
  const window = new EventTarget();
  const timers = new Set();
  let reloads = 0;
  window.setTimeout = (callback) => {
    timers.add(callback);
    return callback;
  };
  window.clearTimeout = (callback) => timers.delete(callback);
  window.location = { reload: () => { reloads += 1; } };
  const context = vm.createContext({
    URL, Event, HTMLScriptElement: Script, window, navigator: {},
    document: { baseURI, title: 'Easy', getElementById: (id) => elements[id] },
  });
  vm.runInContext(pageScript, context);

  return {
    startup, status, retry, context,
    get reloads() { return reloads; },
    error(source, { script = false } = {}) {
      const event = new Event('error');
      Object.defineProperty(event, script ? 'target' : 'filename', {
        value: script ? new Script(source) : source,
      });
      window.dispatchEvent(event);
    },
    watchdog() { for (const callback of timers) callback(); },
    firstFrame() { window.dispatchEvent(new Event('flutter-first-frame')); },
  };
}

test('a same-origin entrypoint parse error offers immediate Retry', () => {
  const app = fixture();
  app.error('https://easy.test/workspace/main.dart.87654321.js');
  assert.equal(app.retry.hidden, false);
  app.watchdog();
  assert.equal(app.status.textContent, 'Your workspace could not start.');
  app.retry.dispatchEvent(new Event('click'));
  assert.equal(app.reloads, 1);
});

test('failed bootstrap and dynamic script requests report startup failure', () => {
  for (const file of ['flutter_bootstrap.js', 'main.dart.87654321.mjs']) {
    const app = fixture();
    app.error(`https://easy.test/workspace/${file}`, { script: true });
    assert.equal(app.status.textContent, 'Your workspace could not start.');
    assert.equal(app.retry.hidden, false);
  }
});

test('unrelated errors leave the slow-start retry in place', () => {
  const app = fixture();
  for (const source of [
    'https://external.test/workspace/main.dart.87654321.js',
    'https://easy.test/another/main.dart.87654321.js',
    'https://easy.test/workspace/secondary.js',
  ]) {
    app.error(source);
  }
  assert.equal(app.retry.hidden, true);
  app.watchdog();
  assert.equal(app.status.textContent, 'Your workspace is taking longer to open.');
  assert.equal(app.retry.hidden, false);
});

test('the Flutter loader reports a rejected startup promise', async () => {
  const app = fixture();
  app.context._flutter = {
    buildConfig: { builds: [{ mainJsPath: 'main.dart.87654321.js' }] },
    loader: { load: async () => { throw new Error('synthetic loader failure'); } },
  };
  await vm.runInContext(bootstrap, app.context);
  assert.equal(app.status.textContent, 'Your workspace could not start.');
  assert.equal(app.retry.hidden, false);
});

test('first frame removes startup UI and listeners', () => {
  const app = fixture();
  app.firstFrame();
  app.error('https://easy.test/workspace/main.dart.js');
  app.watchdog();
  assert.equal(app.startup.removed, true);
  assert.equal(app.retry.hidden, true);
});
