import hashlib
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from tool.build_web import WORKLET, prepare_worklet


class WebBundleTest(unittest.TestCase):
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
