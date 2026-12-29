#!/usr/bin/env python3
"""Build libtawcroot.so (arm64-v8a) from the pinned wmww/tawc commit.

Self-contained (Python 3 stdlib only). Stages:
  <stage>/lib/arm64-v8a/libtawcroot.so
  <stage>/assets/licenses/tawcroot-LICENSE.txt
  <stage>/assets/licenses/tawcroot-manifest.json
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import urllib.request
import zipfile

HERE = Path(__file__).resolve().parent
RUNTIME = HERE.parent
REPO = RUNTIME.parent
DEFAULT_STAGE = REPO / "stage"

IMAGE_BASE = 0x2000000000
AARCH64_MACHINE = 183
ET_EXEC = 2
PT_LOAD = 1
PT_DYNAMIC = 2
PT_INTERP = 3
DT_NULL = 0
DT_NEEDED = 1
DT_STRTAB = 5
PAGE_ALIGN = 16384

COMPILE_FLAGS = [
    "-O2",
    "-fno-strict-aliasing",
    "-fno-stack-protector",
    "-fvisibility=hidden",
    "-fno-exceptions",
    "-fno-asynchronous-unwind-tables",
    "-ffreestanding",
    "-Wall",
    "-Wextra",
    "-Werror",
    "-Wframe-larger-than=1024",
    "-Iinclude",
    "-mno-outline-atomics",
]
LINK_FLAGS = [
    "-fuse-ld=lld",
    "-static",
    "-nostdlib",
    "-nostartfiles",
    "-Wl,--build-id=none",
    "-Wl,-z,noexecstack",
    "-Wl,-z,relro",
    f"-Wl,-z,max-page-size={PAGE_ALIGN}",
    f"-Wl,--image-base={hex(IMAGE_BASE)}",
    "-Wl,-soname,libtawcroot.so",
]


def sha256_file(path: Path) -> str:
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def parse_unified_diff(text: str):
    """Parse minimal unified diffs with single- or multi-line hunks."""
    files = []
    lines = text.splitlines(keepends=True)
    i = 0
    current_path = None
    hunks = []
    while i < len(lines):
        line = lines[i]
        if line.startswith("--- "):
            if current_path is not None:
                files.append((current_path, hunks))
                hunks = []
            current_path = None
            i += 1
            if i >= len(lines) or not lines[i].startswith("+++ "):
                raise ValueError("Malformed diff: missing +++ header")
            plus = lines[i][4:].strip().split("\t", 1)[0]
            if plus.startswith("b/"):
                plus = plus[2:]
            current_path = plus
            i += 1
            continue
        if line.startswith("@@ "):
            m = re.match(r"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@", line)
            if not m:
                raise ValueError(f"Malformed hunk header: {line!r}")
            old_start = int(m.group(1))
            old_count = int(m.group(2)) if m.group(2) is not None else 1
            new_start = int(m.group(3))
            new_count = int(m.group(4)) if m.group(4) is not None else 1
            i += 1
            hunk_lines = []
            while i < len(lines):
                hl = lines[i]
                if hl.startswith(("@@ ", "--- ", "+++ ")):
                    break
                if hl.startswith((" ", "+", "-")):
                    hunk_lines.append((hl[0], hl[1:]))
                    i += 1
                elif hl.startswith("\\"):
                    i += 1
                else:
                    break
            hunks.append((old_start, old_count, new_start, new_count, hunk_lines))
            continue
        i += 1
    if current_path is not None:
        files.append((current_path, hunks))
    return files


def apply_hunks(original: str, hunks, patch_name: str) -> str:
    """Apply hunks strictly verifying every removed/context line matches."""
    src_lines = original.splitlines(keepends=True)
    out = []
    pos = 0
    for old_start, old_count, _new_start, new_count, hunk_lines in hunks:
        start_idx = max(0, old_start - 1)
        if start_idx < pos or start_idx > len(src_lines):
            raise ValueError(f"{patch_name}: invalid hunk offset {old_start}")
        out.extend(src_lines[pos:start_idx])
        idx = start_idx
        old_seen = 0
        new_seen = 0
        for op, content in hunk_lines:
            if op in (" ", "-"):
                if idx >= len(src_lines):
                    raise ValueError(f"{patch_name}: EOF while matching hunk at {old_start}")
                actual = src_lines[idx]
                if actual.rstrip("\r\n") != content.rstrip("\r\n"):
                    raise ValueError(
                        f"{patch_name}: mismatch at line {idx + 1}: "
                        f"got {actual!r}, expected {content!r}"
                    )
                if op == " ":
                    out.append(actual)
                    new_seen += 1
                idx += 1
                old_seen += 1
            elif op == "+":
                out.append(content)
                new_seen += 1
        if old_seen != old_count or new_seen != new_count:
            raise ValueError(
                f"{patch_name}: hunk count mismatch at {old_start}: "
                f"old {old_seen}/{old_count}, new {new_seen}/{new_count}"
            )
        pos = idx
    out.extend(src_lines[pos:])
    return "".join(out)


def audit_artifact(path: Path) -> dict:
    """Verify static AArch64 ET_EXEC with 16 KiB PT_LOAD alignment and no deps."""
    data = path.read_bytes()
    if len(data) < 64 or data[:6] != b"\x7fELF\x02\x01":
        raise ValueError(f"{path}: not a 64-bit little-endian ELF")
    e_type, e_machine = struct.unpack_from("<HH", data, 16)
    if e_type != ET_EXEC or e_machine != AARCH64_MACHINE:
        raise ValueError(f"{path}: expected AArch64 ET_EXEC (got type={e_type}, machine={e_machine})")
    e_entry = struct.unpack_from("<Q", data, 24)[0]
    e_phoff = struct.unpack_from("<Q", data, 32)[0]
    e_phentsize, e_phnum = struct.unpack_from("<HH", data, 54)
    if not (IMAGE_BASE <= e_entry <= IMAGE_BASE + 0x100000):
        raise ValueError(f"{path}: entry {hex(e_entry)} outside expected base range")
    loads = []
    dyn_range = None
    for idx in range(e_phnum):
        p_type, _p_flags, p_offset, p_vaddr, _p_paddr, p_filesz, _p_memsz, p_align = (
            struct.unpack_from("<II6Q", data, e_phoff + idx * e_phentsize)
        )
        if p_type == PT_INTERP:
            raise ValueError(f"{path}: unexpected PT_INTERP segment")
        if p_type == PT_LOAD:
            if p_align < PAGE_ALIGN or p_align % PAGE_ALIGN != 0 or (p_vaddr - p_offset) % PAGE_ALIGN != 0:
                raise ValueError(f"{path}: PT_LOAD segment {idx} is not 16 KiB aligned")
            loads.append((p_vaddr, p_offset, p_filesz))
        elif p_type == PT_DYNAMIC:
            dyn_range = (p_offset, p_filesz)
    if not loads:
        raise ValueError(f"{path}: no PT_LOAD segments")
    if dyn_range is not None:
        off, size = dyn_range
        for tag, _val in struct.iter_unpack("<QQ", data[off : off + size]):
            if tag == DT_NULL:
                break
            if tag == DT_NEEDED:
                raise ValueError(f"{path}: unexpected DT_NEEDED dependency")
    return {
        "abi": "arm64-v8a",
        "path": "lib/arm64-v8a/libtawcroot.so",
        "sha256": hashlib.sha256(data).hexdigest(),
        "bytes": len(data),
        "entry": hex(e_entry),
        "minLoadAlign": PAGE_ALIGN,
    }


def cached_archive(source: dict, cache: Path, supplied: Path | None = None, offline: bool = False) -> Path:
    cache.mkdir(parents=True, exist_ok=True)
    target = cache / (source["commit"] + ".zip")
    if supplied is None and target.exists():
        if sha256_file(target) != source["archiveSha256"]:
            raise ValueError("cached tawc archive has wrong SHA-256; remove it or pass --archive")
        return target
    if supplied is None and offline:
        raise ValueError("no cached tawc archive in offline mode; pass --archive")
    pending = cache / (source["commit"] + ".zip.part")
    try:
        if supplied is not None:
            stream = supplied.open("rb")
        else:
            print(f"Downloading {source['archiveUrl']}", flush=True)
            req = urllib.request.Request(source["archiveUrl"], headers={"User-Agent": "Phanthy-Pocket"})
            stream = urllib.request.urlopen(req, timeout=120)
        with stream, pending.open("wb") as out:
            shutil.copyfileobj(stream, out)
        if sha256_file(pending) != source["archiveSha256"]:
            raise ValueError("tawc archive SHA-256 mismatch; cache not updated")
        os.replace(pending, target)
    finally:
        pending.unlink(missing_ok=True)
    return target


def extract_source(archive: Path, source: dict, destination: Path) -> tuple[Path, Path]:
    prefix = source["archiveRoot"] + "/"
    with zipfile.ZipFile(archive) as zipped:
        for member in zipped.infolist():
            if not member.filename.startswith(prefix) or member.is_dir():
                continue
            relative = member.filename[len(prefix) :]
            if relative != "LICENSE.MIT" and not relative.startswith(
                ("tawcroot/src/", "tawcroot/include/")
            ):
                continue
            if ".." in Path(relative).parts or relative.startswith("/"):
                raise ValueError(f"Unsafe archive entry: {relative}")
            out_path = destination / relative
            out_path.parent.mkdir(parents=True, exist_ok=True)
            with zipped.open(member) as incoming, out_path.open("wb") as outgoing:
                shutil.copyfileobj(incoming, outgoing)
    return destination / "tawcroot", destination / "LICENSE.MIT"


def apply_source_patches(extracted: Path, patches: list[str]) -> list[dict]:
    applied = []
    for patch_name in patches:
        patch_path = HERE / patch_name
        raw = patch_path.read_bytes()
        for rel_name, hunks in parse_unified_diff(raw.decode("utf-8")):
            target = extracted / rel_name
            original = target.read_bytes().decode("utf-8")
            patched = apply_hunks(original, hunks, patch_name)
            target.write_bytes(patched.encode("utf-8"))
        applied.append({
            "path": f"runtime/tawcroot/{patch_name}",
            "sha256": hashlib.sha256(raw).hexdigest(),
        })
    return applied


def _decode_java_prop_value(raw: str) -> str:
    return re.sub(
        r"(?:\\u[0-9a-fA-F]{4})+|\\([\\: =#!])",
        lambda m: m[1]
        if m[1] is not None
        else bytes.fromhex(m[0].replace(r"\u", "")).decode("utf-16-be", "surrogatepass"),
        raw,
    )


def default_ndk(source: dict | None = None) -> str | None:
    if source is None:
        source = json.loads((HERE / "source.json").read_text(encoding="utf-8"))
    version = source["ndkVersion"]
    if os.environ.get("ANDROID_NDK_HOME"):
        return os.environ["ANDROID_NDK_HOME"]
    sdk = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT")
    props = REPO / "mobile/android/local.properties"
    if not sdk and props.is_file():
        for line in props.read_text(encoding="utf-8").splitlines():
            if line.startswith("sdk.dir="):
                sdk = _decode_java_prop_value(line[len("sdk.dir=") :])
                break
    if sdk:
        candidate = Path(sdk) / "ndk" / version
        if candidate.is_dir():
            return str(candidate)
    fallback = Path("/root/dev/android-sdk/ndk") / version
    if fallback.is_dir():
        return str(fallback)
    return str(Path(sdk) / "ndk" / version) if sdk else None


def locate_toolchain(ndk_path: str | Path, source: dict) -> dict[str, Path]:
    machine = platform.machine().lower()
    if machine not in ("x86_64", "amd64", "arm64", "aarch64"):
        raise ValueError(f"Unsupported host architecture: {machine}")
    candidates_by_os = {
        "linux": ("linux-aarch64", "linux-x86_64")
        if machine in ("arm64", "aarch64")
        else ("linux-x86_64",),
        "darwin": ("darwin-arm64", "darwin-x86_64")
        if machine in ("arm64", "aarch64")
        else ("darwin-x86_64",),
        "win32": ("windows-x86_64",),
    }
    host_candidates = candidates_by_os.get(sys.platform)
    if not host_candidates:
        raise ValueError(f"Unsupported build OS: {sys.platform}")
    ndk = Path(ndk_path).resolve()
    props_file = ndk / "source.properties"
    if not props_file.is_file():
        raise ValueError(f"Missing NDK source.properties: {props_file}")
    props = {}
    for line in props_file.read_text(encoding="utf-8").splitlines():
        if "=" in line:
            k, v = line.split("=", 1)
            props[k.strip()] = v.strip()
    if props.get("Pkg.Revision") != source["ndkVersion"]:
        raise ValueError(
            f"Expected NDK {source['ndkVersion']}, found {props.get('Pkg.Revision')}"
        )
    prebuilt = ndk / "toolchains/llvm/prebuilt"
    suffix = ".exe" if sys.platform == "win32" else ""
    for host_dir in host_candidates:
        bin_dir = prebuilt / host_dir / "bin"
        tools = {name: bin_dir / (name + suffix) for name in ("clang", "llvm-strip")}
        if all(p.is_file() for p in tools.values()):
            return tools
    raise ValueError(f"Could not find clang/llvm-strip under {prebuilt} (tried {host_candidates})")


def build(
    ndk: str | Path | None = None,
    stage: Path | None = None,
    supplied: Path | None = None,
    offline: bool = False,
) -> dict:
    source = json.loads((HERE / "source.json").read_text(encoding="utf-8"))
    ndk = ndk or default_ndk(source)
    if not ndk:
        raise ValueError("No NDK found: pass --ndk or set ANDROID_NDK_HOME / ANDROID_HOME")
    tools = locate_toolchain(ndk, source)
    stage = (stage or DEFAULT_STAGE).resolve()
    cache = RUNTIME / ".cache" / "tawcroot"
    archive = cached_archive(source, cache, supplied, offline)
    work = RUNTIME / ".work"
    work.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="tawcroot-", dir=work) as scratch_str:
        scratch = Path(scratch_str)
        src, license_file = extract_source(archive, source, scratch / "source")
        if not license_file.is_file():
            raise ValueError("Missing LICENSE.MIT in tawc archive")
        applied_patches = apply_source_patches(src, source["patches"])
        target_triple = f"--target=aarch64-linux-android{source['androidApi']}"
        compile_flags = [target_triple, *COMPILE_FLAGS]
        link_flags = [target_triple, *LINK_FLAGS]
        all_sources = [
            *source["cSources"],
            "src/arch/aarch64_stub.S",
            "src/arch/aarch64_loader_jump.S",
        ]
        objects_dir = scratch / "objects"
        objects_dir.mkdir(parents=True)
        object_paths = []
        for rel in all_sources:
            obj = objects_dir / (Path(rel).name + ".o")
            subprocess.run(
                [str(tools["clang"]), *compile_flags, "-c", rel, "-o", str(obj)],
                cwd=src,
                check=True,
            )
            object_paths.append(str(obj))
        artifact = scratch / "libtawcroot.so"
        subprocess.run(
            [str(tools["clang"]), *link_flags, *object_paths, "-o", str(artifact)],
            cwd=src,
            check=True,
        )
        subprocess.run([str(tools["llvm-strip"]), str(artifact)], check=True)
        audit = audit_artifact(artifact)

        lib_dest = stage / "lib" / "arm64-v8a" / "libtawcroot.so"
        licenses_dir = stage / "assets" / "licenses"
        lib_dest.parent.mkdir(parents=True, exist_ok=True)
        licenses_dir.mkdir(parents=True, exist_ok=True)
        tmp_lib = lib_dest.with_suffix(".so.part")
        shutil.copyfile(artifact, tmp_lib)
        os.replace(tmp_lib, lib_dest)
        license_dest = licenses_dir / "tawcroot-LICENSE.txt"
        shutil.copyfile(license_file, license_dest)
        manifest = {
            "schema": 1,
            "source": {k: source[k] for k in ("repo", "commit", "archiveSha256")},
            "sourcePatches": applied_patches,
            "ndkVersion": source["ndkVersion"],
            "androidApi": source["androidApi"],
            "licenseSha256": sha256_file(license_dest),
            "artifact": audit,
        }
        manifest_dest = licenses_dir / "tawcroot-manifest.json"
        manifest_dest.write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8")
        print(
            f"PASS tawcroot arm64-v8a: {lib_dest} ({audit['bytes']} bytes, "
            f"entry={audit['entry']}, sha256={audit['sha256']})",
            flush=True,
        )
        return manifest


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ndk", help="Path to Android NDK 28.2.13676358")
    parser.add_argument("--stage", type=Path, default=DEFAULT_STAGE, help="Stage directory")
    parser.add_argument("--archive", type=Path, help="Local copy of the pinned tawc ZIP")
    parser.add_argument("--offline", action="store_true", help="Fail instead of downloading")
    args = parser.parse_args()
    try:
        build(ndk=args.ndk, stage=args.stage, supplied=args.archive, offline=args.offline)
    except (OSError, ValueError, struct.error, zipfile.BadZipFile, subprocess.CalledProcessError) as exc:
        print(f"tawcroot build failed: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
