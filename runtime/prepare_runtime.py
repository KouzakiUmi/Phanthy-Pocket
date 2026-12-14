"""Build the app's private ARM64 Linux guest from two pinned, local layers.

No Android device, network, package scripts, or external Python modules are used.
"""
from __future__ import annotations

import argparse
import gzip
import hashlib
import io
import json
import lzma
import os
from pathlib import Path
import posixpath
import shutil
import subprocess
import tarfile

HERE = Path(__file__).resolve().parent
DEFAULT_STAGE = HERE.parent / "stage"
ABI = "arm64-v8a"
LAYERS = {
    "base": "0410ca311702849d3f03a5dba0a2cc85b00cb2fe25ee8145dcc14eac753e7a16",
    "engine": "24bef940eef60c8b187deef58899bf677b923dafc2c0757d7076e5e6ab5fd16a",
}
PUBLIC_LAYERS = {
    "base": "6dcb41fd43d397a762e71824b1f745134a02a04a49b9d086c37a60941960433b",
    "engine": "1d72b6c0f94bed300f455af7a57c373b1b899cf6768c51176b336a200db5de31",
}
ATOMIC_DEB = "libatomic1_14-20240412-0ubuntu1_arm64.deb"
ATOMIC_DEB_SHA = "017fa4bd88e8ff1cbaf75a26765b8c1255a5cd91d6ce838273bcb64190f15e37"
ATOMIC_SHA = "eb3de41aebdb23b298c986c9970e0d13fb5746c25541037152546b1627af75a1"
LIBS = {
    "libandroid-shmem.so": "84475798e07c8174dbbfaec70a827fdb02f19ffa69a589380c13e7507fd0e731",
    "libproot-loader.so": "1da54355333cca3fb6ee10e3b82a24df24fb230c99241ce83809bf9e240609b5",
    "libproot.so": "68e93c171e7c4e00ce1083ec7b6bf6b8c3a28c6c59cd17a06b625062913be527",
    "libtalloc.so": "160d39bc0d7ed946f22310d1d6f20addda21b02b0972dffe929fe49951543941",
}
OMIT = {
    "etc/apt/apt.conf.d/99-dsh-app-not-root", "etc/apt/apt.conf.d/99dsh-app-proot",
    "etc/pip.conf", "etc/resolv.conf", "usr/local/bin/dpkg",
}
BIN_LINKS = {"usr/local/bin/" + k for k in ("node", "npm", "npx", "corepack")}
EPOCH = 1767225600


def digest(path):
    with path.open("rb") as src:
        return hashlib.file_digest(src, "sha256").hexdigest()


def require(condition, message):
    if not condition:
        raise ValueError(message)


def keep(name, layer):
    if layer == "engine":
        return name in BIN_LINKS or (name.startswith("opt/node/") and name != "opt/node/etc/npmrc") or name == "opt/node"
    return name not in OMIT and all(
        name != p and not name.startswith(p + "/") for p in ("root/.dsh", "var/lib/dsh-app", "etc/dsh-app")
    )


def prepare(src, stage, *, public=False):
    source = src / "assets" / "runtime"
    manifest = json.loads((source / "manifest.json").read_bytes())
    require(manifest["abi"] == ABI and manifest["nodeVersion"].lstrip("v") == "24.24.0", "Wrong guest ABI/Node")
    layers = {k: source / f"{k}-{ABI}.tar.xz" for k in LAYERS}
    checksums = PUBLIC_LAYERS if public else LAYERS
    for k, path in layers.items():
        require(digest(path) == checksums[k], f"Unexpected {k} layer checksum")
    assets, lib = stage / "assets", stage / "lib" / ABI
    notices = assets / "licenses"
    notices.mkdir(parents=True, exist_ok=True)
    lib.mkdir(parents=True, exist_ok=True)
    for name, sha in LIBS.items():
        path = src / "jniLibs" / ABI / name
        require(digest(path) == sha, f"Unexpected native input {name}")
        shutil.copyfile(path, lib / name)
    for name in ("libandroid-shmem-copyright.txt", "libtalloc-notice.txt", "proot-COPYING.txt"):
        shutil.copyfile(source / "licenses" / name, notices / name)

    names = set()
    size = 0
    temp = assets / "runtime.tar.gz.part"
    with temp.open("wb") as packed, gzip.GzipFile(filename="", fileobj=packed, mode="wb", mtime=0, compresslevel=6) as gz, \
            tarfile.open(fileobj=gz, mode="w|", format=tarfile.GNU_FORMAT) as tar:
        def add(item, data=None):
            nonlocal size
            name = item.name
            require(name and not name.startswith("/") and not name.startswith("..")
                    and posixpath.normpath(name) == name and name not in names, "Invalid path " + name)
            require(item.isdir() or item.isfile() or item.issym(), "Unexpected type " + name)
            if item.issym():
                link = posixpath.normpath(posixpath.join(posixpath.dirname(name), item.linkname))
                require(not link.startswith(("/", "../")) and link != "..", "Invalid link " + name)
            item.uid = item.gid = 0
            item.uname = item.gname = ""
            item.mtime = EPOCH
            item.mode &= 0o1777
            item.pax_headers = {}
            tar.addfile(item, data)
            size += item.size
            names.add(name)

        def plain(name, text):
            item = tarfile.TarInfo(name)
            data = text.encode() if isinstance(text, str) else text
            item.size = len(data)
            add(item, io.BytesIO(data))

        for layer, path in layers.items():
            if public and layer == "engine":
                for folder in ("opt", "opt/node", "opt/node/etc", "usr/local/bin"):
                    if folder not in names:
                        item = tarfile.TarInfo(folder)
                        item.type, item.mode = tarfile.DIRTYPE, 0o755
                        add(item)
                for path_name in sorted(BIN_LINKS):
                    item = tarfile.TarInfo(path_name)
                    item.type, item.mode = tarfile.SYMTYPE, 0o777
                    item.linkname = "../../../opt/node/bin/" + posixpath.basename(path_name)
                    add(item)
            with lzma.open(path, "rb") as decoded, tarfile.open(fileobj=decoded, mode="r|", bufsize=65536) as upstream:
                for entry in upstream:
                    name = entry.name
                    if public and layer == "base":
                        # The upstream image is monolithic. Remove its entire app layer.
                        if any(name == p or name.startswith(p + "/") for p in manifest["upgrade"]["paths"]):
                            continue
                    if public and layer == "engine":
                        prefix = "node-v24.24.0-linux-arm64"
                        if name == prefix:
                            continue
                        require(name.startswith(prefix + "/"), "Wrong Node archive layout")
                        rel = name[len(prefix)+1:]
                        if rel.split("/")[0] not in {"bin", "lib", "LICENSE"}:
                            continue
                        entry.name = name = "opt/node/" + rel
                    if not keep(name, layer):
                        continue
                    payload = upstream.extractfile(entry) if entry.isfile() else None
                    if name in ("opt/node/LICENSE", "usr/share/doc/gcc-14-base/copyright"):
                        content = payload.read()
                        target = "node-LICENSE.txt" if name == "opt/node/LICENSE" else "gcc-runtime-copyright.txt"
                        (notices / target).write_bytes(content)
                        payload = io.BytesIO(content)
                    elif name == "etc/ca-certificates.conf":
                        plain(name, payload.read().partition(b"\n")[2])
                        continue
                    add(entry, payload)
            print(layer, len(names), size, flush=True)

        # Keep the same libatomic file expected by the app's existing completeness check.
        # Node 24 itself does not need a libatomic RUNPATH. Windows bsdtar reads .deb and zstd.
        if "opt/node/lib/libatomic.so.1" not in names:
            deb = src.parents[1] / ".cache" / "ubuntu" / "debs" / ATOMIC_DEB
            require(digest(deb) == ATOMIC_DEB_SHA, "Unexpected Ubuntu libatomic archive")
            if os.name != "nt":
                archive = subprocess.check_output(["dpkg-deb", "--fsys-tarfile", deb])
                with tarfile.open(fileobj=io.BytesIO(archive)) as t:
                    data = t.extractfile("./usr/lib/aarch64-linux-gnu/libatomic.so.1.2.0").read()
            else:
                archive = subprocess.run(["tar", "-xOf", deb, "data.tar.zst"], check=True, stdout=subprocess.PIPE)
                data = subprocess.run(["tar", "-xOf", "-", "./usr/lib/aarch64-linux-gnu/libatomic.so.1.2.0"],
                                      input=archive.stdout, stdout=subprocess.PIPE, check=True).stdout
            require(hashlib.sha256(data).hexdigest() == ATOMIC_SHA, "Unexpected libatomic library")
            plain("opt/node/lib/libatomic.so.1", data)

        # PRoot directories belong to this app. The private user home is bound separately.
        for name, mode in (("var/lib/pcl", 0o755), ("var/lib/pcl/shm", 0o1777), ("var/lib/pcl/empty", 0o755)):
            entry = tarfile.TarInfo(name)
            entry.type = tarfile.DIRTYPE
            entry.mode = mode
            add(entry)
        plain("etc/resolv.conf", "# Replaced at launch from the Android network.\noptions timeout:2 attempts:2 single-request\n")
        plain("etc/profile.d/pcl.sh", 'export PATH="/opt/pcl/node_modules/.bin:/opt/node/bin:$PATH"\n')
        plain("opt/node/etc/npmrc", "prefix=/usr/local\nupdate-notifier=false\n")

    required = BIN_LINKS | {"opt/node/bin/node", "opt/node/lib/libatomic.so.1", "opt/node/LICENSE",
                            "usr/bin/bash", "usr/bin/env", "etc/ssl/certs/ca-certificates.crt",
                            "root/workspace", "tmp", "usr/lib/ld-linux-aarch64.so.1"}
    require(required <= names, "Missing runtime files " + repr(required - names))
    os.replace(temp, assets / "runtime.tar.gz")
    provenance = {
        "abi": ABI, "node": manifest["nodeVersion"], "ubuntu": manifest["ubuntuVersion"],
        "nodeBinary": "Official Node.js 24.24.0 Linux arm64" if public else "Linux arm64 24.24.0 from local private-24 engine layer with debug sections blanked",
        "libatomicDebSha256": ATOMIC_DEB_SHA, "libatomicSha256": ATOMIC_SHA,
        "proot": manifest["prootVersion"], "native": manifest["jniLibs"],
        "inputLayerDigests": checksums, "filesAndDirectories": len(names),
        "regularFileBytes": size, "sha256": digest(assets / "runtime.tar.gz"),
    }
    (notices / "runtime-sources.json").write_text(json.dumps(provenance, indent=2) + "\n", encoding="utf-8")
    print("runtime.tar.gz", (assets / "runtime.tar.gz").stat().st_size, provenance["sha256"])


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--source", type=Path, required=True)
    cli.add_argument("--stage", type=Path, default=DEFAULT_STAGE)
    args = cli.parse_args()
    prepare(args.source, args.stage)
