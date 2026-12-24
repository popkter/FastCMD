"""Keep FastCmd's checked-in version labels in sync with Cargo.toml (Python 3.11+)."""

import argparse
import re
import subprocess
import sys
import tomllib
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
NUMBER = r"(?:0|[1-9][0-9]*)"
PRE_ID = rf"(?:{NUMBER}|[0-9]*[a-zA-Z-][a-zA-Z0-9-]*)"
SEMVER = re.compile(
    rf"({NUMBER})\.({NUMBER})\.({NUMBER})(?:-{PRE_ID}(?:\.{PRE_ID})*)?"
    r"(?:\+[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)*)?"
)


def labels(version, short):
    # Only current-version labels. Historical releases and test fixtures stay fixed.
    yield "README.md", r"(?<=\*\*当前版本：`)[^`\r\n]+(?=`\*\*)", version
    yield "docs/ARCHITECTURE.md", r"(?<=\*\*Version\*\* `)[^`\r\n]+(?=`)", version
    for page in ("index", "guide", "parameters"):
        path = f"docs/website/{page}.html"
        yield path, r'(?<=<span class="version">v)[^<]+(?=</span>)', short
        yield path, r"(?<=<span>v)[^\s<]+(?= · MIT )", version
    yield "docs/website/index.html", r"(?<=<span>Windows x64 · v)[^<]+(?=</span>)", version


def locked_versions(data, members):
    return {
        p["name"]: p["version"]
        for p in tomllib.loads(data.decode())["package"]
        if "source" not in p and p["name"] in members
    }


def sync(root, requested=None, check=False):
    manifest = root / "Cargo.toml"
    lock = root / "Cargo.lock"
    original = {manifest: manifest.read_bytes(), lock: lock.read_bytes()}
    workspace = tomllib.loads(original[manifest].decode())["workspace"]
    version = workspace["package"]["version"] if requested is None else requested
    match = SEMVER.fullmatch(version)
    if not match or any(int(n) > 65535 for n in match.groups()):
        raise ValueError(f"Invalid Windows release version: {version!r}")
    short = f"{match[1]}.{match[2]}"

    members = set()
    for member in workspace["members"]:
        with (root / member / "Cargo.toml").open("rb") as f:
            package = tomllib.load(f)["package"]
        if package["version"] != {"workspace": True}:
            raise ValueError(f"{member} must inherit version.workspace = true")
        members.add(package["name"])

    updated = {manifest: original[manifest].decode()}

    # Preflight all locations and preserve existing UTF-8 bytes and line endings.
    def replace(path, pattern, value):
        if path not in original:
            original[path] = path.read_bytes()
            updated[path] = original[path].decode()
        updated[path], count = re.subn(pattern, value, updated[path])
        if count != 1:
            raise ValueError(f"Expected one version label in {path.name}, found {count}")

    if requested is not None:
        replace(
            manifest,
            r'(?m)(^\[workspace\.package\][^\[]*?^version\s*=\s*")[^"]+(?=")',
            r"\g<1>" + version,
        )
    for name, pattern, value in labels(version, short):
        replace(root / name, pattern, value)
    changes = {p: text.encode() for p, text in updated.items() if text != original[p].decode()}
    expected = dict.fromkeys(members, version)
    stale_lock = locked_versions(original[lock], members) != expected
    if check:
        stale = [p.relative_to(root).as_posix() for p in changes]
        if stale_lock:
            stale.append("Cargo.lock")
        if stale:
            raise ValueError(f"Out of sync: {', '.join(stale)}. Run python tools/version.py")
        return version

    touched = []
    try:
        if manifest in changes:
            touched.append(manifest)
            manifest.write_bytes(changes.pop(manifest))
        if stale_lock:
            touched.append(lock)
            subprocess.run(["cargo", "update", "--workspace"], cwd=root, check=True)
            if locked_versions(lock.read_bytes(), members) != expected:
                raise ValueError("Cargo.lock does not match the workspace")
        for path, data in changes.items():
            touched.append(path)
            path.write_bytes(data)
    except (OSError, subprocess.CalledProcessError, ValueError, KeyboardInterrupt):
        for path in touched:
            if not path.exists() or path.read_bytes() != original[path]:
                path.write_bytes(original[path])
        raise
    return version


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("version", nargs="?", help="new SemVer, defaults to [workspace.package].version")
    mode.add_argument("--check", action="store_true", help="fail on differences without writing")
    args = parser.parse_args()
    try:
        print(sync(ROOT, args.version, args.check))
    except (OSError, subprocess.CalledProcessError, ValueError) as error:
        sys.exit(str(error))
