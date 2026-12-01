#!/usr/bin/env python3
"""Build the hash-versioned Easy website and publish required runtime aliases."""

import argparse
import gzip
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
from tempfile import TemporaryDirectory

WORKLET = "assets/packages/record_web/assets/js/record.worklet.js"
WORKLET_HASHED = re.compile(
    r"assets/packages/record_web/assets/js/record\.worklet\.[a-f0-9]{8}\.js"
)
BACKUP_WORKER = "easy_backup_kdf_worker.js"
BUILD_CONFIG = re.compile(r"_flutter\.buildConfig\s*=\s*(\{[^\n]+\});")
OTHER_RENDERER = re.compile(r"canvaskit/(?:skwasm(?:_\w+)?|wimp)\.(?:js|mjs|wasm)$")
COMPRESSIBLE = {".js", ".mjs", ".wasm", ".json", ".html", ".css", ".ttf", ".otf"}


def prepare_worklet(output):
    """The recorder requests its worklet by a literal, stable URL."""
    manifest_file = output / "precache_manifest.json"
    manifest = json.loads(manifest_file.read_text())
    entries = manifest["entries"]
    candidates = [
        entry for entry in entries if WORKLET_HASHED.fullmatch(entry["url"])
    ]
    if len(candidates) != 1:
        raise ValueError("Expected one hash-versioned recorder worklet.")
    candidate = candidates[0]
    payload = (output / candidate["url"]).read_bytes()
    if (
        len(payload) != candidate["size"]
        or hashlib.sha256(payload).hexdigest()[:8] != candidate["hash"]
    ):
        raise ValueError("The recorder worklet failed its manifest check.")
    (output / WORKLET).write_bytes(payload)
    manifest["entries"] = sorted(
        [entry for entry in entries if entry["url"] != WORKLET]
        + [dict(candidate, url=WORKLET, urlHashed=False)],
        key=lambda entry: entry["url"],
    )
    manifest_file.write_text(json.dumps(manifest, indent=2) + "\n")


def compile_backup_worker(output, repository, dart):
    """Keep backup key generation away from the browser's UI thread."""
    with TemporaryDirectory(prefix="easy-web-worker-") as directory:
        worker = Path(directory) / BACKUP_WORKER
        subprocess.run(
            [
                dart, "compile", "js", "-O2", "--no-source-maps",
                "tool/web_backup_kdf_worker.dart", "-o", str(worker),
            ],
            cwd=repository,
            check=True,
        )
        payload = worker.read_bytes()
    (output / BACKUP_WORKER).write_bytes(payload)
    manifest_file = output / "precache_manifest.json"
    manifest = json.loads(manifest_file.read_text())
    entry = {
        "url": BACKUP_WORKER,
        "hash": hashlib.sha256(payload).hexdigest()[:8],
        "size": len(payload),
        "urlHashed": False,
    }
    manifest["entries"] = sorted(
        [item for item in manifest["entries"] if item["url"] != BACKUP_WORKER]
        + [entry],
        key=lambda item: item["url"],
    )
    manifest_file.write_text(json.dumps(manifest, indent=2) + "\n")


def prepare_web_delivery(output):
    """Keep unused renderer variants out of offline installs and precompress assets."""
    manifest_file = output / "precache_manifest.json"
    manifest = json.loads(manifest_file.read_text())
    bootstrap = (output / "flutter_bootstrap.js").read_text()
    config = BUILD_CONFIG.search(bootstrap)
    if config:
        builds = [entry for entry in json.loads(config[1])["builds"] if entry]
        if builds and all(entry.get("renderer") == "canvaskit" for entry in builds):
            manifest["entries"] = [
                entry for entry in manifest["entries"]
                if not OTHER_RENDERER.fullmatch(entry["url"])
            ]
            manifest_file.write_text(json.dumps(manifest, indent=2) + "\n")

    for entry in manifest["entries"]:
        path = output / entry["url"]
        if entry["size"] < 4096 or path.suffix not in COMPRESSIBLE:
            continue
        content = path.read_bytes()
        compressed = gzip.compress(content, compresslevel=6, mtime=0)
        if len(compressed) < len(content):
            path.with_name(path.name + ".gz").write_bytes(compressed)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--flutter", default="flutter")
    parser.add_argument("--dart")
    parser.add_argument("--output", type=Path, default=Path("build/web"))
    parser.add_argument("--wasm", action="store_true",
                        help="Include WebAssembly with the JavaScript fallback.")
    args = parser.parse_args()
    output = args.output.resolve()
    repository = Path(__file__).resolve().parents[1]
    flutter_path = shutil.which(args.flutter)
    sibling_dart = Path(flutter_path).with_name("dart") if flutter_path else None
    dart = args.dart or (str(sibling_dart) if sibling_dart and sibling_dart.is_file() else "dart")
    subprocess.run(
        [
            args.flutter,
            "build",
            "web",
            "--release",
            "--no-pub",
            "--no-web-resources-cdn",
            "--web-content-hash",
            *(["--wasm"] if args.wasm else ["--no-wasm-dry-run"]),
            "--output",
            str(output),
        ],
        cwd=repository,
        check=True,
    )
    prepare_worklet(output)
    compile_backup_worker(output, repository, dart)
    prepare_web_delivery(output)


if __name__ == "__main__":
    main()
