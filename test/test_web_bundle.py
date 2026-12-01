import gzip
import hashlib
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from tool.build_web import WORKLET, prepare_web_delivery, prepare_worklet


class WebBundleTest(unittest.TestCase):
    def test_offline_delivery_keeps_canvaskit_fallbacks_and_uses_exact_bytes(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            assets = [
                "main.dart.aabbccdd.js", "canvaskit/canvaskit.wasm",
                "canvaskit/chromium/canvaskit.wasm",
                "canvaskit/webparagraph/canvaskit.wasm",
                "canvaskit/skwasm_heavy.wasm", "canvaskit/wimp.js",
            ]
            payload = b"Synthetic asset content " * 300
            for asset in assets:
                path = root / asset
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(payload)
            manifest = root / "precache_manifest.json"
            manifest.write_text(json.dumps({"version": 1, "entries": [
                {"url": asset, "size": len(payload)} for asset in assets
            ]}))
            bootstrap = root / "flutter_bootstrap.js"
            bootstrap.write_text('_flutter.buildConfig = {"builds":[{"renderer":"canvaskit"}]};')

            prepare_web_delivery(root)

            self.assertEqual([entry["url"] for entry in json.loads(manifest.read_text())["entries"]],
                             assets[:4])
            for asset in assets[:4]:
                self.assertEqual(gzip.decompress((root / (asset + ".gz")).read_bytes()), payload)
                self.assertEqual((root / asset).read_bytes(), payload)
            for asset in assets[4:]:
                self.assertTrue((root / asset).exists())
                self.assertFalse((root / (asset + ".gz")).exists())

            # A release with a second rendering path keeps both in the cache.
            manifest.write_text(json.dumps({"version": 1, "entries": [
                {"url": asset, "size": len(payload)} for asset in assets
            ]}))
            original = manifest.read_bytes()
            bootstrap.write_text('_flutter.buildConfig = {"builds":[{"renderer":"skwasm"},'
                                 '{"renderer":"canvaskit"}]};')
            prepare_web_delivery(root)
            self.assertEqual(manifest.read_bytes(), original)

    def test_worklet_alias_is_version_checked_and_idempotent(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            (root / WORKLET).parent.mkdir(parents=True)
            contents = b"registerProcessor('synthetic', processor);"
            digest = hashlib.sha256(contents).hexdigest()[:8]
            immutable = WORKLET.removesuffix(".js") + f".{digest}.js"
            (root / immutable).write_bytes(contents)
            entry = {
                "url": immutable,
                "hash": digest,
                "size": len(contents),
                "urlHashed": True,
            }
            manifest = root / "precache_manifest.json"
            manifest.write_text(json.dumps({"version": 1, "entries": [entry]}))

            prepare_worklet(root)
            first = manifest.read_bytes()
            prepare_worklet(root)
            self.assertEqual(manifest.read_bytes(), first)
            self.assertEqual((root / WORKLET).read_bytes(), contents)
            self.assertIn(dict(entry, url=WORKLET, urlHashed=False),
                          json.loads(first)["entries"])

            (root / immutable).write_bytes(b"corrupted")
            with self.assertRaisesRegex(ValueError, "manifest check"):
                prepare_worklet(root)
            self.assertEqual((root / WORKLET).read_bytes(), contents)
            self.assertEqual(manifest.read_bytes(), first)


if __name__ == "__main__":
    unittest.main()
