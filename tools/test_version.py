"""Run with python -m unittest tools.test_version from the repository root."""

import shutil
import subprocess
import tempfile
import tomllib
import unittest
from pathlib import Path
from unittest.mock import patch

from tools.version import ROOT, sync


class VersionTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        for name in (
            "Cargo.toml", "Cargo.lock", "README.md", "docs/ARCHITECTURE.md",
            "docs/website/index.html", "docs/website/guide.html", "docs/website/parameters.html",
        ):
            (self.root / name).parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / name, self.root / name)
        # Cargo only needs manifests and a target to resolve the real workspace lock.
        for manifest in ROOT.glob("crates/*/Cargo.toml"):
            dest = self.root / manifest.relative_to(ROOT)
            (dest.parent / "src").mkdir(parents=True)
            (dest.parent / "src/lib.rs").touch()
            shutil.copyfile(manifest, dest)

    def snapshot(self):
        return {p: p.read_bytes() for p in self.root.rglob("*") if p.is_file()}

    def test_release_and_prerelease_round_trip(self):
        sync(self.root, check=True)
        original = self.snapshot()
        for version in ("2.0.0", "3.14.1-rc.2+build.7"):
            sync(self.root, version)
            self.assertEqual(sync(self.root, check=True), version)
            for name in ("README.md", "docs/ARCHITECTURE.md"):
                self.assertIn(f"`{version}`", (self.root / name).read_text(encoding="utf-8").splitlines()[2])
            short = ".".join(version.split(".")[:2])
            for page in (self.root / "docs/website").glob("*.html"):
                html = page.read_text(encoding="utf-8")
                self.assertIn(f'class="version">v{short}</span>', html)
                self.assertEqual(html.count(f"v{version}"), 2 if page.stem == "index" else 1)
            lock = self.root / "Cargo.lock"
            packages = tomllib.loads(lock.read_text(encoding="utf-8"))["package"]
            self.assertEqual({p["version"] for p in packages if "source" not in p}, {version})

        manifest = self.root / "Cargo.toml"
        manifest.write_bytes(original[manifest])
        stale = self.snapshot()
        with self.assertRaisesRegex(ValueError, "Cargo.lock"):
            sync(self.root, check=True)
        self.assertEqual(self.snapshot(), stale)
        sync(self.root)
        self.assertEqual(self.snapshot(), original)

    def test_invalid_input_and_cargo_failure_preserve_files(self):
        original = self.snapshot()
        for invalid in ("v1.2.3", "1.2", "1.2.3-01", "65536.0.0"):
            with self.assertRaises(ValueError):
                sync(self.root, invalid)
        failure = subprocess.CalledProcessError(1, "cargo")
        with patch("tools.version.subprocess.run", side_effect=failure):
            with self.assertRaises(subprocess.CalledProcessError):
                sync(self.root, "9.9.9-test.1")
        self.assertEqual(self.snapshot(), original)
