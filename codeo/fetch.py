"""Cache the exact npm artifacts for Linux arm64 from the provided lockfile."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import base64
import hashlib
import hmac
import os
import json
import re
import shutil
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
CACHE = HERE / "cache"
CODEO = "node_modules/@phanthy/phanthy-codeo"
BUN = "node_modules/@oven/bun-linux-aarch64"
PINS = {
    "node_modules/@opentui/core-linux-arm64": ("0.4.5", 3609918, "sha512-R4MZ25a4CzOAGVjW9aj1hUfzQGVfCJwrwBDbNs2SXaIvzcZqkxCVtU4FoQ5LsaD0j/BdNQVg2CIfFkFsm1fDuQ=="),
    CODEO: ("0.2.21", 21566424, "sha512-V0KNpO3k7JNyswgNlymVI6LQZrHSGBMhTBtith9vJCUzcGF7wjQufjgqBXJ4Pp2KhjV3CoEvCVC3/IEgNxAEBg=="),
    BUN: ("1.3.14", 36937949, "sha512-X5SsPZHs+iYO8R/efIcRtc7gT2Q2DgPfliCxEkx4cXBumwkw0c/EsHMNwH3EgGpCDaZ7IYVPhpCG/xBOQHEwZw=="),
}


def ensure(value, reason):
    if not value:
        raise ValueError(reason)


def verify(path, sri):
    with path.open("rb") as f:
        digest = hashlib.file_digest(f, "sha512").digest()
    actual = "sha512-" + base64.b64encode(digest).decode("ascii")
    ensure(hmac.compare_digest(actual, sri), "SHA-512 mismatch: " + path.name)


def request(url, dest, *args, timeout=90):
    subprocess.run(["curl", "-q", "--fail", "--silent", "--show-error",
                    "--proto", "=https", "--retry", "3", "--retry-all-errors",
                    "--retry-delay", "1", "--connect-timeout", "12", "--max-time",
                    str(timeout), "--output", str(dest), *args, url],
                   stdin=subprocess.DEVNULL, check=True)


def segmented(url, path, size):
    chunk = 512 * 1024

    def read(start):
        end = min(start + chunk, size) - 1
        file = path.parent / str(start)
        request(url, file, "--range", f"{start}-{end}", "--max-filesize", str(chunk))
        ensure(file.stat().st_size == end - start + 1, "Incomplete HTTP range")
        return file

    with ThreadPoolExecutor(6) as pool, path.open("wb") as dest:
        for file in pool.map(read, range(0, size, chunk)):
            with file.open("rb") as src:
                shutil.copyfileobj(src, dest)


def artifact(name, pkg, offline=False):
    url, sri = pkg["resolved"], pkg["integrity"]
    short = name.removeprefix("node_modules/")
    ensure(re.fullmatch(r"(?:@[\w.-]+/)?[\w.-]+", short) and ".." not in short, name)
    ensure(re.fullmatch(r"[\w.+-]+", pkg["version"]), "Bad version")
    filename = short.split("/")[-1] + "-" + pkg["version"] + ".tgz"
    ensure(url == f"https://registry.npmjs.org/{short}/-/{filename}", "Unexpected registry " + name)
    ensure(sri.startswith("sha512-"), "Missing SHA-512 " + name)
    if name in PINS:
        version, size, digest = PINS[name]
        ensure(pkg["version"] == version and sri == digest, "Core dependency changed: " + name)
    dest = CACHE / filename
    CACHE.mkdir(exist_ok=True)
    if not dest.exists():
        ensure(not offline, f"Missing {filename} in cache")
        with tempfile.TemporaryDirectory(dir=CACHE) as tmp:
            path = Path(tmp) / filename
            if name in PINS and not os.getenv("GITHUB_ACTIONS"):
                try:
                    segmented(url, path, size)
                    verify(path, sri)
                except (ValueError, subprocess.CalledProcessError):
                    request(url, path, timeout=600)
            else:
                request(url, path, timeout=240)
            verify(path, sri)
            path.replace(dest)
    verify(dest, sri)
    return dest


def locked_packages():
    root = json.loads((HERE / "package.json").read_bytes())
    lock = json.loads((HERE / "package-lock.json").read_bytes())
    ensure(lock["lockfileVersion"] == 3, "Need npm lockfile v3")
    ensure(root["dependencies"] == lock["packages"][""]["dependencies"], "Lockfile drift")
    # The matching native binaries are direct dependencies, including four packages
    # upstream normally selects as optional dependencies for a specific platform.
    packages = {name: pkg for name, pkg in lock["packages"].items()
                if name and not pkg.get("optional") and not pkg.get("dev")}
    for location, entry in [("", root), *packages.items()]:
        for dep, version in entry.get("dependencies", {}).items():
            child = packages["node_modules/" + dep]
            if not location or version[:1].isdigit():
                ensure(child["version"] == version, "Unresolved dependency " + dep)
        for dep in entry.get("peerDependencies", {}):
            if not entry.get("peerDependenciesMeta", {}).get(dep, {}).get("optional"):
                ensure("node_modules/" + dep in packages, "Missing peer " + dep)
        for field, token in (("os", "linux"), ("cpu", "arm64"), ("libc", "glibc")):
            ensure(field not in entry or token in entry[field], "Wrong platform " + location)
    return root, lock, packages


if __name__ == "__main__":
    packages = locked_packages()[2]
    print(artifact(BUN, packages[BUN]))
