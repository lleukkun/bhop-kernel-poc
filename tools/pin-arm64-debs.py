#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.12"
# dependencies = []
# ///
"""Pins Ubuntu 24.04's arm64 packages for tools/arm64-debs.lock.

pin-arm64-debs.py PACKAGE...: prints a lock line for each package (its
name, version, pool path and SHA-256), from Ubuntu's ports archive. The
indexes are fetched, their InRelease files checked with gpgv against
Ubuntu's archive key (ubuntu-keyring's), and the Packages files against
the SHA-256s InRelease gives. Of a package's versions in noble,
noble-updates and noble-security (main and universe), the newest one at
least --age days old is chosen: the archive's Last-Modified for its file.
Then each chosen package's versioned dependencies on others named, or
already in the lock, are checked against the versions chosen for them.
"""

import argparse
import datetime
import email.utils
import hashlib
import lzma
import pathlib
import subprocess
import sys
import tempfile
import urllib.request

ARCHIVE = "https://ports.ubuntu.com/ubuntu-ports"
POCKETS = ("noble", "noble-updates", "noble-security")
COMPONENTS = ("main", "universe")
KEYRING = "/usr/share/keyrings/ubuntu-archive-keyring.gpg"
LOCK = pathlib.Path(__file__).resolve().parent / "arm64-debs.lock"


def utc_now() -> datetime.datetime:
    return datetime.datetime.now(datetime.UTC)


def fetch(url: str) -> bytes:
    with urllib.request.urlopen(url, timeout=120) as r:
        return r.read()


def last_modified(url: str) -> datetime.datetime:
    req = urllib.request.Request(url, method="HEAD")
    with urllib.request.urlopen(req, timeout=60) as r:
        return email.utils.parsedate_to_datetime(r.headers["Last-Modified"])


def checked_release(pocket: str, work: pathlib.Path) -> str:
    """The pocket's InRelease, its signature checked; its signed text."""
    path = work / f"InRelease-{pocket}"
    path.write_bytes(fetch(f"{ARCHIVE}/dists/{pocket}/InRelease"))
    out = work / f"Release-{pocket}"
    subprocess.run(["gpgv", "--keyring", KEYRING, "--output", str(out), str(path)],
                   check=True, capture_output=True)
    return out.read_text()


def packages(pocket: str, component: str, release: str) -> str:
    name = f"{component}/binary-arm64/Packages.xz"
    want = None
    in_sha256 = False
    for line in release.splitlines():
        if not line.startswith(" "):
            in_sha256 = line.startswith("SHA256:")
            continue
        if in_sha256 and line.split()[-1] == name:
            want = line.split()[0]
    if want is None:
        sys.exit(f"pin-arm64-debs: {pocket} lists no {name}")
    data = fetch(f"{ARCHIVE}/dists/{pocket}/{name}")
    if hashlib.sha256(data).hexdigest() != want:
        sys.exit(f"pin-arm64-debs: {pocket} {name}: not the SHA-256 InRelease gives")
    return lzma.decompress(data).decode()


def stanzas(text: str):
    for block in text.split("\n\n"):
        fields = {}
        key = None
        for line in block.splitlines():
            if line.startswith((" ", "\t")) and key:
                fields[key] += "\n" + line
            elif ":" in line:
                key, _, value = line.partition(":")
                fields[key] = value.strip()
        if "Package" in fields:
            yield fields


def newer(a: str, b: str) -> bool:
    return subprocess.run(["dpkg", "--compare-versions", a, "gt", b]).returncode == 0


def satisfies(version: str, op: str, want: str) -> bool:
    ops = {">=": "ge", "<=": "le", ">>": "gt", "<<": "lt", "=": "eq"}
    return subprocess.run(["dpkg", "--compare-versions", version, ops[op], want]).returncode == 0


def locked() -> dict[str, tuple[str, str, str]]:
    out = {}
    for line in LOCK.read_text().splitlines():
        if line.strip() and not line.startswith("#"):
            name, version, path, sha256 = line.split()
            out[name] = (version, path, sha256)
    return out


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("packages", nargs="+")
    ap.add_argument("--age", type=int, default=14, help="days a version must have been out")
    args = ap.parse_args()
    cutoff = utc_now() - datetime.timedelta(days=args.age)
    found: dict[str, list[dict]] = {}
    with tempfile.TemporaryDirectory() as tmp:
        work = pathlib.Path(tmp)
        for pocket in POCKETS:
            release = checked_release(pocket, work)
            for component in COMPONENTS:
                for s in stanzas(packages(pocket, component, release)):
                    found.setdefault(s["Package"], []).append(s)
    have = locked()
    chosen: dict[str, dict] = {}
    for name in args.packages:
        if name not in found:
            sys.exit(f"pin-arm64-debs: no package {name}")
        versions = []
        for s in found[name]:
            if all(v["Version"] != s["Version"] for v in versions):
                versions.append(s)
        versions.sort(key=lambda s: s["Version"])
        best = None
        for s in versions:
            if best is not None and not newer(s["Version"], best["Version"]):
                continue
            if last_modified(f"{ARCHIVE}/{s['Filename']}") <= cutoff:
                best = s
        if best is None:
            sys.exit(f"pin-arm64-debs: {name}: no version {args.age} days old")
        chosen[name] = best
    known = {n: s["Version"] for n, s in chosen.items()}
    for n, (version, _, _) in have.items():
        known.setdefault(n, version)
    bad = False
    for name, s in chosen.items():
        for alt in (s.get("Pre-Depends", "") + "," + s.get("Depends", "")).split(","):
            dep = alt.split("|")[0].strip()
            if "(" not in dep:
                continue
            dname, _, rest = dep.partition("(")
            dname = dname.strip().split(":")[0]
            op, want = rest.rstrip(")").split()
            if dname in known and not satisfies(known[dname], op, want):
                print(f"pin-arm64-debs: {name} {s['Version']} needs {dname} ({op} {want}), "
                      f"not {known[dname]}", file=sys.stderr)
                bad = True
    for name, s in chosen.items():
        print(f"{name} {s['Version']} {s['Filename']} {s['SHA256']}")
    if bad:
        sys.exit(1)


if __name__ == "__main__":
    main()
