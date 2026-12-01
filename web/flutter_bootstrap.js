{{flutter_js}}
{{flutter_build_config}}

const easyWebEntrypoint = _flutter.buildConfig.builds
  .map((build) => build.mainJsPath ?? build.mainWasmPath)
  .find((path) => typeof path === 'string' && /\.[a-f0-9]{8}\./.test(path));

if (easyWebEntrypoint && 'serviceWorker' in navigator) {
  window.addEventListener('flutter-first-frame', () => {
    const worker = new URL('easy_offline_worker.js', document.baseURI);
    worker.searchParams.set('entry', easyWebEntrypoint);
    navigator.serviceWorker.register(worker, { updateViaCache: 'none' }).catch(() => {
      // The browser may disable workers or deny offline cache storage.
    });
  }, { once: true });
}

_flutter.loader.load({
  config: {
    // Keep unresolved glyph lookups on this origin. Easy bundles its fallback
    // fonts with the application.
    fontFallbackBaseUrl: new URL('assets/fonts/fallback/', document.baseURI).href,
  },
}).catch(() => {
  window.dispatchEvent(new Event('easy-startup-error'));
});
