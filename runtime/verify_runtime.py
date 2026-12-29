"""Validate guest assets on a PC without a device, Android runtime, or network access.

python -B verify_runtime.py --android-jar <path/to/android.jar>

The Java check exercises Guest.java's actual streaming parser with writes disabled.
The independent Python check reconstructs a virtual filesystem, including ELF
loaders, shared library dependencies, and the final targets of symlinks.
"""
from __future__ import annotations

import argparse
import gzip
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import posixpath
import struct
import subprocess
import tarfile
import tempfile
from zipfile import ZipFile
from prepare_runtime import HERE, DEFAULT_STAGE, ABI, digest, require
from tawcroot.build import audit_artifact as audit_tawcroot


def elf(blob):
    """Return the loader, dependencies, runpath and ELF version requirements/definitions."""
    require(blob[:6] == b"\x7fELF\x02\x01" and struct.unpack_from("<H", blob, 18)[0] == 183,
            "Not a little-endian AArch64 ELF")
    off, = struct.unpack_from("<Q", blob, 32)
    stride, count = struct.unpack_from("<HH", blob, 54)
    loads, tags, interp = [], [], None
    for i in range(count):
        typ, _, start, vaddr, _, size, _, _ = struct.unpack_from("<II6Q", blob, off + i * stride)
        if typ == 1:
            loads.append((vaddr, start, size))
        elif typ == 2:
            tags = list(struct.iter_unpack("<QQ", blob[start:start+size]))
        elif typ == 3:
            interp = blob[start:start+size].rstrip(b"\0").decode()
    dynamic = dict(tags)
    strings = dynamic.get(5)
    if not strings:
        return interp, [], "", {}, set()

    def offset(vaddr):
        return next(start + vaddr - addr for addr, start, size in loads if addr <= vaddr < addr + size)

    base = offset(strings)

    def read(index):
        return blob[base + index:blob.index(0, base + index)].decode("utf-8")

    needs, provides = {}, set()
    if 0x6ffffffe in dynamic:  # DT_VERNEED
        cursor = offset(dynamic[0x6ffffffe])
        for _ in range(dynamic[0x6fffffff]):
            _, count, dep, auxiliary, advance = struct.unpack_from("<HHIII", blob, cursor)
            at = cursor + auxiliary
            for _ in range(count):
                _, flags, _, name, step = struct.unpack_from("<IHHII", blob, at)
                if not flags & 2:  # VER_FLG_WEAK may be absent at runtime.
                    needs.setdefault(read(dep), set()).add(read(name))
                at += step
            cursor += advance
    if 0x6ffffffc in dynamic:  # DT_VERDEF
        cursor = offset(dynamic[0x6ffffffc])
        for _ in range(dynamic[0x6ffffffd]):
            auxiliary, advance = struct.unpack_from("<II", blob, cursor + 12)
            name, = struct.unpack_from("<I", blob, cursor + auxiliary)
            provides.add(read(name))
            cursor += advance
    runpath = dynamic.get(29, dynamic.get(15))
    return interp, [read(v) for tag, v in tags if tag == 1], read(runpath) if runpath else "", needs, provides


def filesystem(archives):
    entries, binaries = {}, {}
    packages = {archive.name for archive in archives}
    agents = "agents.tar.gz" in packages
    codeo = "codeo.tar.gz" in packages
    codeo_prefix = "opt/pcl/codeo/"
    codeo_bin = "/" + codeo_prefix + "node_modules/.bin/"
    total = 0
    for archive in archives:
        with tarfile.open(archive, "r|gz") as tf:
            for m in tf:
                path = m.name
                require(posixpath.normpath(path) == path and not path.startswith("/") and ".." not in path.split("/"),
                        "Entry outside root: " + path)
                require(path not in entries or (m.isdir() and entries[path].isdir()), "Duplicate: " + path)
                require(m.isdir() or m.isreg() or m.issym(), "Unsupported type: " + path)
                require(not path.startswith(("opt/dsh", "root/.dsh", "etc/dsh-app", "var/lib/dsh-app", "usr/local/bin/dsh")),
                        "Unexpected host code " + path)
                if m.issym():
                    target = posixpath.normpath(posixpath.join(posixpath.dirname(path), m.linkname))
                    require(target != ".." and not target.startswith(("/", "../")), "Escaping link: " + path)
                entries[path] = m
                total += m.size
                if archive.name == "agents.tar.gz":
                    require(not path.startswith(("opt/pcl/node_modules/opencode-", "opt/pcl/licenses/opencode"))
                            and path != "opt/pcl/node_modules/.bin/opencode", "Unexpected standalone executable")
                    if path == "opt/pcl/node_modules/phanthy-code-launcher/dist/cli.js":
                        require(hashlib.file_digest(tf.extractfile(m), "sha256").hexdigest() ==
                                "678143f7f32fb09089382a93835f311bb50e92353e02e32a28aa4ad4a2a4b501",
                                "PCL 0.4.4 entrypoint differs from the original")
                if m.isreg() and (path in {"usr/bin/bash", "usr/bin/env", "opt/node/bin/node", "opt/node/lib/libatomic.so.1"} or
                                  path.startswith("usr/lib/aarch64-linux-gnu/") and ".so" in path
                                  or path.startswith(codeo_prefix)):
                    data = tf.extractfile(m).read()
                    if data.startswith(b"\x7fELF"):
                        binaries[path] = elf(data)
                    elif path.startswith(codeo_prefix) and path.endswith((".node", ".so")):
                        raise ValueError("Non-ELF native addon: " + path)

    def resolve(path):
        parts = path.lstrip("/").split("/")
        current, jumps = [], 0
        while parts:
            segment = parts.pop(0)
            if not segment or segment == ".":
                continue
            if segment == "..":
                require(bool(current), "Link escape: " + path)
                current.pop()
                continue
            item = entries.get("/".join(current + [segment]))
            if item is None:
                return None
            if item.issym():
                jumps += 1
                require(jumps < 40, "Symlink loop " + path)
                parts = item.linkname.split("/") + parts
            else:
                current.append(segment)
        return "/".join(current)

    for path in entries:
        for parent in PurePosixPath(path).parents:
            if str(parent) != ".":
                require(entries[str(parent)].isdir(), f"Unsafe parent {parent}")
    required = ["/bin/sh", "/bin/bash", "/usr/bin/env", "/lib/ld-linux-aarch64.so.1",
                "/opt/node/bin/node", "/opt/node/bin/npm", "/opt/node/bin/npx", "/usr/local/bin/node",
                "/usr/local/bin/npm", "/usr/local/bin/npx", "/usr/bin/git", "/usr/local/bin/python3"]
    if agents:
        required.append("/opt/pcl/node_modules/.bin/pcl")
        require(resolve(required[-1]) == "opt/pcl/node_modules/phanthy-code-launcher/dist/cli.js", "Wrong PCL target")
    if codeo:
        required += [codeo_bin + "bun", codeo_bin + "phanthy-codeo"]
        require(resolve(codeo_bin + "bun") in binaries, "No Linux ARM64 Bun binary")
        for native in ("@ff-labs/fff-bin-linux-arm64-gnu/libfff_c.so",
                       "@lydell/node-pty-linux-arm64/prebuilds/linux-arm64/pty.node",
                       "@opentui/core-linux-arm64/libopentui.so",
                       "@parcel/watcher-linux-arm64-glibc/watcher.node",
                       "bun-pty/rust-pty/target/release/librust_pty_arm64.so"):
            require(resolve(codeo_prefix + "node_modules/" + native) in binaries, "Missing Codeo library " + native)
        dist = codeo_prefix + "node_modules/@phanthy/phanthy-codeo/dist/"
        for item in ("cli.js", "tui-worker.js", "opencode-web-ui.gen.js"):
            require(entries[dist + item].size > 0, "Missing Codeo entry " + item)
        require(any(path.startswith(dist + "assets/index-") and path.endswith(".html") for path in entries),
                "Missing Phanthy Code Web UI")
        for path, entry in entries.items():
            if path.startswith(codeo_prefix) and entry.issym():
                require(resolve(path), "Dangling Codeo link: " + path)
    for path in required:
        end = resolve(path)
        require(end and entries[end].isreg() and entries[end].mode & 0o111, "Missing or non-executable: " + path)
        print("exec", path, "->", end)
    for path in ["tmp", "root/workspace", "var/lib/pcl/empty", "var/lib/pcl/shm"]:
        require(entries[path].isdir() and entries[path].mode & 0o700 == 0o700, "Directory not usable " + path)
    for path in ["etc/ssl/certs/ca-certificates.crt", "etc/resolv.conf"]:
        require(entries[path].isreg() and entries[path].size > 0, "Missing " + path)
    visited = set()

    def check_elf(name):
        if name in visited:
            return
        visited.add(name)
        interp, deps, rpath, needs, _ = binaries[name]
        if interp is not None:
            require(resolve(interp), "Missing loader " + interp)
        if name == "opt/node/bin/node" and "libatomic.so.1" in deps:
            require("$ORIGIN/../lib" in rpath.split(":"), "Invalid Node RUNPATH")
        paths = [p.replace("$ORIGIN", posixpath.dirname(name)) for p in rpath.split(":") if p]
        paths += ["lib/aarch64-linux-gnu", "usr/lib/aarch64-linux-gnu", "lib", "usr/lib"]
        for dep in deps:
            resolved = next((x for p in paths if (x := resolve(posixpath.join(p, dep)))), None)
            require(resolved in binaries, f"{name}: unresolved {dep}")
            missing = needs.get(dep, set()) - binaries[resolved][4]
            require(not missing, f"{name}: {dep} lacks {sorted(missing)}")
            check_elf(resolved)
        if name.startswith("opt/"):
            print("ELF", name, interp, deps, rpath)
    for path in ["usr/bin/bash", "usr/bin/env", "opt/node/bin/node", "opt/node/lib/libatomic.so.1"]:
        check_elf(path)
    if codeo:
        for path in binaries:
            if path.startswith(codeo_prefix):
                check_elf(path)
    print(f"{len(entries)} paths, {len(visited)} ELF files in the dependency graph, {total} bytes (regular files)")


CHECKER = """
package io.github.kouzakiumi.pcldesk;
import java.io.*;
public class Check {
    public static void main(String[] args) throws Exception {
        try {
            new Guest.Image(args[0]);
            throw new AssertionError("Missing Codeo was accepted");
        } catch (IOException expected) {}
        Guest.Image enhanced = new Guest.Image(args[1]);
        String commandDir = "/opt/pcl/codeo/node_modules/.bin";
        if (enhanced.count() != 3 || !enhanced.path().contains(commandDir))
            throw new AssertionError("Incorrect archive selection");
        System.out.println("Java APK selection requires Phanthy Code");
        for (String path : args) {
            if (path.endsWith(".apk")) continue;
            boolean bad = path.endsWith(".bad");
            try (InputStream src = new FileInputStream(path)) {
                String name = new File(path).getName();
                String archive = name.startsWith("codeo-") ? "codeo.tar.gz" : name;
                int n = GuestArchive.unpack(null, src, archive, "", ignored -> {});
                if (bad) throw new AssertionError("Parser accepted "+path);
                System.out.println("Java parser accepted "+n+" entries from "+new File(path).getName());
            } catch (IOException ex) {
                if (!bad) throw ex;
                System.out.println("Java parser rejected "+new File(path).getName());
            }
        }
    }
}
"""


def java_test(archives, jar):
    with tempfile.TemporaryDirectory(prefix="parser-", dir=HERE) as temp:
        base = Path(temp)
        source = base / "Check.java"
        source.write_text(CHECKER, encoding="utf-8")
        subprocess.run(["javac", "-encoding", "UTF-8", "--release", "17", "-classpath", jar, "-d", base,
                        HERE / "Guest.java", HERE / "TawcrootSupport.java",
                        HERE.parent / "tests/GuestCodeoTest.java", source], check=True)
        subprocess.run(["java", "-cp", str(base) + os.pathsep + str(jar),
                        "io.github.kouzakiumi.pcldesk.GuestCodeoTest"], check=True)
        mock = [base / "plain.apk", base / "enhanced.apk"]
        for i, apk in enumerate(mock):
            with ZipFile(apk, "w") as test:
                for name in ["runtime", "agents", "codeo"][:2+i]:
                    test.writestr(f"assets/{name}.tar.gz", b"fixture")
        bad = []
        for name, member, dest in [("path", "../escape", None), ("link", "links/test", "../../escape"),
                                   ("codeo-extra", "opt/pcl/node_modules/escape", None),
                                   ("codeo-link", "opt/pcl/codeo/link", "../node_modules"),
                                   ("absolute", "link", "/etc/passwd")]:
            path = base / (name + ".bad")
            bad.append(path)
            with tarfile.open(path, "w:gz") as tf:
                f = tarfile.TarInfo(member)
                if dest:
                    f.type, f.linkname = tarfile.SYMTYPE, dest
                tf.addfile(f)
        for name, data in [("checksum", gzip.compress(b"x" * 512)), ("truncated", gzip.compress(b"\0" * 512))]:
            path = base / (name + ".bad")
            bad.append(path)
            path.write_bytes(data)
        subprocess.run(["java", "-Xmx96m", "-cp", str(base) + os.pathsep + str(jar),
                        "io.github.kouzakiumi.pcldesk.Check", *mock, *archives, *bad], check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--stage", type=Path, default=DEFAULT_STAGE)
    parser.add_argument("--runtime-only", action="store_true")
    sdk = Path(os.getenv("ANDROID_HOME") or os.getenv("ANDROID_SDK_ROOT") or Path.home() / "AppData/Local/Android/Sdk")
    parser.add_argument("--android-jar", type=Path, default=sdk / "platforms/android-36/android.jar")
    opts = parser.parse_args()
    assets = opts.stage / "assets"
    inputs = [assets / "runtime.tar.gz"]
    if not opts.runtime_only:
        inputs.append(assets / "agents.tar.gz")
        inputs.append(assets / "codeo.tar.gz")
    tawc_lib = opts.stage / "lib" / ABI / "libtawcroot.so"
    tawc_manifest_path = assets / "licenses/tawcroot-manifest.json"
    tawc_license = assets / "licenses/tawcroot-LICENSE.txt"
    require(tawc_lib.is_file(), "Missing libtawcroot.so")
    require(tawc_license.is_file() and tawc_license.stat().st_size > 0, "Missing tawcroot-LICENSE.txt")
    tawc_audit = audit_tawcroot(tawc_lib)
    tawc_manifest = json.loads(tawc_manifest_path.read_text(encoding="utf-8"))
    require(tawc_manifest["artifact"]["sha256"] == tawc_audit["sha256"], "tawcroot checksum differs from manifest")
    require(tawc_manifest["licenseSha256"] == digest(tawc_license), "tawcroot license checksum differs")
    info = json.loads((assets / "licenses/runtime-sources.json").read_bytes())
    require(info["sha256"] == digest(inputs[0]), "Runtime checksum differs")
    java_test(inputs, opts.android_jar)
    filesystem(inputs)
    print("PASS (offline static checks only)")
