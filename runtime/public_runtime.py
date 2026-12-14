"""Prepare an ARM64 guest using only public, digest-pinned downloads."""
from pathlib import Path
import json
import shutil
import subprocess
import tempfile
import zipfile

from prepare_runtime import (ABI, ATOMIC_DEB, ATOMIC_DEB_SHA, DEFAULT_STAGE,
                             LIBS, PUBLIC_LAYERS, digest, prepare, require)

UPSTREAM = "https://github.com/ccch1mneyyy/dsh-Go/releases/download/v1.8.2/dsh-go-1.8.2-arm64.apk"
UPSTREAM_SHA = "62042f12feafbc76cb59826fa0fa6926236a08861f68e6e463211c61bb3e28f9"
NODE = "https://nodejs.org/dist/v24.24.0/node-v24.24.0-linux-arm64.tar.xz"
UBUNTU = "https://ports.ubuntu.com/ubuntu-ports/pool/main/g/gcc-14/" + ATOMIC_DEB


def fetch(url, target, expected):
    target.parent.mkdir(exist_ok=True, parents=True)
    print("Downloading", target.name, flush=True)
    subprocess.run(["curl", "-q", "-fsSL", "--proto", "=https", "--retry", "4",
                    "--retry-all-errors", "--max-time", "480", "-o", target, url], check=True)
    require(digest(target) == expected, "Digest mismatch for " + target.name)


def main():
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        src = root / "inputs" / "arm64"
        runtime = src / "assets/runtime"
        upstream = root / "upstream.apk"
        fetch(UPSTREAM, upstream, UPSTREAM_SHA)
        with zipfile.ZipFile(upstream) as apk:
            def copy(name, path):
                path.parent.mkdir(parents=True, exist_ok=True)
                with apk.open(name) as data, path.open("wb") as out:
                    shutil.copyfileobj(data, out)
            info = json.loads(apk.read("assets/runtime/manifest.json"))
            require(info["abi"] == ABI and info["rootfsSha256"] == PUBLIC_LAYERS["base"], "Unexpected image")
            require({"opt/node", "opt/dsh", "opt/dsh-go"} <= set(info["upgrade"]["paths"]), "Unexpected engine")
            copy("assets/runtime/rootfs-" + ABI + ".tar.xz", runtime / f"base-{ABI}.tar.xz")
            for name in LIBS:
                copy("lib/" + ABI + "/" + name, src / "jniLibs" / ABI / name)
            for name in ("libandroid-shmem-copyright.txt", "libtalloc-notice.txt", "proot-COPYING.txt"):
                copy("assets/runtime/licenses/" + name, runtime / "licenses" / name)
            info["nodeVersion"] = "24.24.0"
            (runtime / "manifest.json").write_text(json.dumps(info))
        fetch(NODE, runtime / f"engine-{ABI}.tar.xz", PUBLIC_LAYERS["engine"])
        fetch(UBUNTU, root / ".cache/ubuntu/debs" / ATOMIC_DEB, ATOMIC_DEB_SHA)
        prepare(src, DEFAULT_STAGE, public=True)


if __name__ == "__main__":
    main()
