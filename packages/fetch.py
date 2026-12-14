"""Fetch locked public npm tarballs. No npm install scripts or npm credentials."""
import base64
import hashlib
import hmac
from pathlib import Path
import re
import subprocess
import tempfile
from urllib.parse import urlsplit

HERE = Path(__file__).resolve().parent
CACHE = HERE / "cache"
PCL = "phanthy-code-launcher-0.4.4.tgz"
PIN = {
    PCL: "sha512-zNLYX3amFwQTTE53HDRQe1Twa3q05pCrtRCwKej4TFcD3xZ7QJUmfvtbX6M3KY9l33Wl4GOnDB/sVob53Dak0w==",
}


def check(path, sri):
    with path.open("rb") as fd:
        digest = hashlib.file_digest(fd, "sha512").digest()
    actual = "sha512-" + base64.b64encode(digest).decode("ascii")
    if not hmac.compare_digest(actual, sri):
        raise ValueError("SHA-512 mismatch for " + path.name)


def curl(url, dest, *args, timeout=120):
    subprocess.run(["curl", "-q", "--fail", "--silent", "--show-error",
                    "--proto", "=https", "--retry", "3", "--retry-delay", "1",
                    "--retry-all-errors", "--connect-timeout", "15", "--max-time", str(timeout),
                    "--output", str(dest), *args, url], check=True, stdin=subprocess.DEVNULL)


def get_tarball(url, sri, offline=False):
    parsed = urlsplit(url)
    if (parsed.scheme, parsed.netloc, parsed.query, parsed.fragment) != (
        "https", "registry.npmjs.org", "", ""
    ) or not re.fullmatch(r"/(?:@[\w.-]+/)?[\w.-]+/-/[\w.+-]+\.tgz", parsed.path):
        raise ValueError("Only explicit npm registry tarballs are allowed")
    name = parsed.path.rsplit("/", 1)[-1]
    if name in PIN and PIN[name] != sri:
        raise ValueError("Unexpected locked digest for " + name)
    CACHE.mkdir(exist_ok=True)
    target = CACHE / name
    if not target.exists():
        if offline:
            raise FileNotFoundError(target)
        with tempfile.TemporaryDirectory(dir=CACHE, prefix="get-") as folder:
            temp = Path(folder) / name
            curl(url, temp)
            check(temp, sri)
            temp.replace(target)
    check(target, sri)
    return target


if __name__ == "__main__":
    print(get_tarball("https://registry.npmjs.org/phanthy-code-launcher/-/" + PCL, PIN[PCL]))
