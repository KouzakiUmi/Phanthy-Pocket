#!/usr/bin/env python3
"""Create ../stage/assets/codeo.tar.gz from official Linux arm64 artifacts.

Python 3.11+. Run python -B build.py [--offline] [--output PATH]. Downloads
use curl. No npm lifecycle scripts, cross-compilation, login or agent execution.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
import gzip
import hashlib
import io
import json
from pathlib import Path, PurePosixPath
import posixpath
import struct
import tarfile
import tempfile

from fetch import HERE, BUN, CODEO, artifact, ensure, locked_packages

PREFIX = "opt/pcl/codeo/"
TARGET = HERE.parent / "stage/assets/codeo.tar.gz"
EXEC = {BUN + "/bin/bun", CODEO + "/bin/phanthy-codeo"}
LINKS = {
    "node_modules/.bin/bun": "../@oven/bun-linux-aarch64/bin/bun",
    "node_modules/.bin/phanthy-codeo": "../@phanthy/phanthy-codeo/bin/phanthy-codeo",
}
PTY = "node_modules/bun-pty/rust-pty/target/release/"
# bun-pty includes four unused binaries for other operating systems or CPUs.
# Preserve exactly the AArch64 library its own loader selects on Linux arm64.
EXCLUDE = {PTY + s for s in ("rust_pty.dll", "librust_pty.dylib",
                             "librust_pty_arm64.dylib", "librust_pty.so")}
NATIVE = {
    BUN + "/bin/bun",
    "node_modules/@ff-labs/fff-bin-linux-arm64-gnu/libfff_c.so",
    "node_modules/@lydell/node-pty-linux-arm64/prebuilds/linux-arm64/pty.node",
    "node_modules/@opentui/core-linux-arm64/libopentui.so",
    "node_modules/@parcel/watcher-linux-arm64-glibc/watcher.node",
    PTY + "librust_pty_arm64.so",
}
LICENSES = {
    "bun-LICENSE.md": "https://github.com/oven-sh/bun/blob/bun-v1.3.14/LICENSE.md",
    "fff-LICENSE": "https://github.com/dmtrKovalenko/fff/blob/7d7910b6ba78ea8406671eaac8cdb5eb9850d9d1/LICENSE",
}


def json_bytes(data):
    return (json.dumps(data, ensure_ascii=False, indent=2) + "\n").encode()


def inspect_elf(data):
    ensure(data[:6] == b"\x7fELF\x02\x01" and struct.unpack_from("<H", data, 18)[0] == 183,
           "Non-aarch64 ELF")
    offset = struct.unpack_from("<Q", data, 32)[0]
    size, count = struct.unpack_from("<HH", data, 54)
    segments = [struct.unpack_from("<IIQQQQQQ", data, offset + size * i)
                for i in range(count)]
    result = {}
    for typ, _, off, _, _, length, _, _ in segments:
        if typ == 3:
            loader = data[off:off + length].rstrip(b"\x00").decode()
            ensure(loader == "/lib/ld-linux-aarch64.so.1", "Wrong ELF interpreter")
            result["interpreter"] = loader
        if typ == 2:
            entries = [struct.unpack_from("<QQ", data, off + pos) for pos in range(0, length, 16)]
            strings = next(value for key, value in entries if key == 5)
            start = next(fileoff + strings - addr for k, _, fileoff, addr, _, n, _, _ in segments
                         if k == 1 and addr <= strings < addr + n)
            result["needed"] = [data[start + val:start + val + 256].split(b"\0", 1)[0].decode()
                                for k, val in entries if k == 1]
    return result


def write_archive(path, root, lock, pkgs, archives):
    files, native = {}, {}
    dirs, omitted = set(), set()
    with path.open("wb") as raw, gzip.GzipFile(
            filename="", mode="wb", fileobj=raw, compresslevel=5, mtime=0
    ) as sink, tarfile.open(mode="w|", fileobj=sink, format=tarfile.USTAR_FORMAT) as out:
        def add(name, data=b"", mode=0o644, link=None):
            full = PREFIX + name
            ensure(name not in files and full not in dirs, "Duplicate " + name)
            for parent in reversed(PurePosixPath(full).parents):
                folder = str(parent)
                if folder in dirs or not (folder + "/").startswith(PREFIX):
                    continue
                d = tarfile.TarInfo(folder)
                d.type, d.mode = tarfile.DIRTYPE, 0o755
                out.addfile(d)
                dirs.add(folder)
            entry = tarfile.TarInfo(full)
            if link is not None:
                resolved = posixpath.normpath(posixpath.join(posixpath.dirname(name), link))
                ensure(resolved in EXEC and resolved in files, "Invalid launcher link " + link)
                entry.type, entry.linkname, entry.mode = tarfile.SYMTYPE, link, 0o777
                out.addfile(entry)
                return
            if data.startswith(b"\x7fELF"):
                native[name] = inspect_elf(data)
            entry.size, entry.mode = len(data), mode
            out.addfile(entry, io.BytesIO(data))
            files[name] = hashlib.sha512(data).hexdigest()

        add("package.json", json_bytes(root))
        add("package-lock.json", json_bytes(lock))
        for name in sorted(LICENSES):
            add("licenses/" + name, (HERE / "licenses" / name).read_bytes().replace(b"\r\n", b"\n"))
        for key in sorted(pkgs):
            with tarfile.open(archives[key], "r|gz") as source:
                for item in source:
                    if item.isdir():
                        continue
                    parts = PurePosixPath(item.name).parts
                    ensure(item.isfile() and len(parts) > 1 and parts[0] == "package" and
                           ".." not in parts and "\\" not in item.name and ":" not in item.name,
                           "Unexpected npm tar entry " + item.name)
                    name = key + "/" + "/".join(parts[1:])
                    if name in EXCLUDE:
                        omitted.add(name)
                        continue
                    content = source.extractfile(item).read()
                    if item.name == "package/package.json":
                        metadata = json.loads(content)
                        ensure(metadata["name"] == key.removeprefix("node_modules/")
                               and metadata["version"] == pkgs[key]["version"], "Package identity drift")
                    if name == CODEO + "/bin/phanthy-codeo":
                        ensure(content == b'#!/usr/bin/env bun\nimport "../dist/cli.js"\n',
                               "Unexpected official Codeo entrypoint")
                    add(name, content, 0o755 if name in EXEC or item.mode & 0o111 else 0o644)
                ensure(key + "/package.json" in files, "Missing package manifest " + key)
        ensure(CODEO + "/dist/cli.js" in files and omitted == EXCLUDE, "Unexpected input layout")
        ensure(set(native) == NATIVE and native[BUN + "/bin/bun"].get("interpreter"),
               f"Unexpected native files {set(native) ^ NATIVE}")
        for name, link in LINKS.items():
            add(name, link=link)
        add("sources.json", json_bytes({"platform": "linux-arm64-glibc",
                                          "packages": sorted(pkgs), "licenseSources": LICENSES,
                                          "excludedNonTargetFiles": sorted(omitted)}))
        add("SHA512SUMS", "".join(f"{files[k]}  {k}\n" for k in sorted(files)).encode())
    return files, native


def verify_archive(path, files):
    seen, links, total = set(), {}, 0
    with tarfile.open(path, "r|gz") as stream:
        for entry in stream:
            if entry.isdir():
                continue
            name = entry.name.removeprefix(PREFIX)
            ensure(name != entry.name, "Bad root")
            if entry.issym():
                links[name] = entry.linkname
                continue
            ensure(entry.isfile() and name in files and name not in seen, "Bad member " + name)
            if name in EXEC:
                ensure(entry.mode == 0o755, "Incorrect file mode " + name)
            digest = hashlib.sha512()
            fd = stream.extractfile(entry)
            while chunk := fd.read(1024 * 1024):
                digest.update(chunk)
            ensure(files[name] == digest.hexdigest(), "File hash drift " + name)
            total += entry.size
            seen.add(name)
    ensure(seen == set(files) and links == LINKS, "Incomplete payload")
    return total


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--offline", action="store_true")
    parser.add_argument("--output", type=Path, default=TARGET)
    options = parser.parse_args()
    root, lock, pkgs = locked_packages()
    with ThreadPoolExecutor(max_workers=4) as pool:
        archives = dict(zip(pkgs, pool.map(lambda key: artifact(key, pkgs[key], options.offline), pkgs)))
    target = options.output.resolve()
    target.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=HERE, prefix="build-") as temp:
        path = Path(temp) / "codeo.tar.gz"
        files, native = write_archive(path, root, lock, pkgs, archives)
        total = verify_archive(path, files)
        with path.open("rb") as f:
            digest = hashlib.file_digest(f, "sha512").hexdigest()
        result = {"size": path.stat().st_size, "uncompressed": total, "sha512": digest,
                  "files": len(files), "packages": len(pkgs), "links": LINKS, "elf": native,
                  "executables_sha512": {k: files[k] for k in sorted(EXEC | {CODEO + "/dist/cli.js"})}}
        path.replace(target)
        (HERE / "build-result.json").write_bytes(json_bytes(result))
        print(target, result["size"], digest)


if __name__ == "__main__":
    main()
