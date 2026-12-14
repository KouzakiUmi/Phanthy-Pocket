#!/usr/bin/env python3
"""Build the PRoot payload from the locked, original npm Linux arm64 artifacts.

python -B build.py builds ../stage/assets/agents.tar.gz.
python -B build.py --offline repeats from cache without any downloads.
Requires Python 3.11+, curl for downloads, and Node 24+ for the isolated CLI check.
"""
import argparse
import gzip
import hashlib
import io
import json
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import tarfile
import tempfile
from concurrent.futures import ThreadPoolExecutor

from fetch import HERE, PCL, PIN, get_tarball
from resolve import isolated_env

PREFIX = "opt/pcl/"
CLI = "node_modules/phanthy-code-launcher/dist/cli.js"
LINKS = {
    "node_modules/.bin/pcl": "../phanthy-code-launcher/dist/cli.js",
}
DEFAULT_TARGET = HERE.parent / "stage/assets/agents.tar.gz"
CLI_SHA256 = "678143f7f32fb09089382a93835f311bb50e92353e02e32a28aa4ad4a2a4b501"


def require(value, reason):
    if not value:
        raise ValueError(reason)


def serialize(data):
    return (json.dumps(data, ensure_ascii=False, indent=2) + "\n").encode()


def dependencies(offline):
    root = json.loads((HERE / "package.json").read_bytes())
    lock = json.loads((HERE / "package-lock.json").read_bytes())
    require(lock["lockfileVersion"] == 3, "Need npm lockfile version 3")
    require(lock["packages"][""]["dependencies"] == root["dependencies"], "Stale lockfile")
    packages = {k: v for k, v in lock["packages"].items() if k}
    for location, pkg in packages.items():
        require(re.fullmatch(r"(?:node_modules/(?:@[\w.-]+/)?[\w.-]+/)*node_modules/(?:@[\w.-]+/)?[\w.-]+",
                             location) and ".." not in location, "Invalid dependency path")
        require(not pkg.get("dev") and not pkg.get("hasInstallScript"), "Unexpected install hook or dev package")
        require(pkg["integrity"].startswith("sha512-"), "Missing SHA-512")
    require(root["dependencies"] == {"phanthy-code-launcher": "0.4.4"}, "Unexpected package selection")
    entry = packages["node_modules/phanthy-code-launcher"]
    require(entry["resolved"] == f"https://registry.npmjs.org/phanthy-code-launcher/-/{PCL}"
            and entry["integrity"] == PIN[PCL], "Unpinned PCL")

    def download(location):
        pkg = packages[location]
        return get_tarball(pkg["resolved"], pkg["integrity"], offline)

    with ThreadPoolExecutor(max_workers=5) as pool:
        archives = dict(zip(packages, pool.map(download, packages)))
    return root, lock, packages, archives


def members(archive_path, location, expected):
    found = False
    with tarfile.open(archive_path, "r|gz") as archive:
        for item in archive:
            if item.isdir():
                continue
            parts = PurePosixPath(item.name).parts
            require(item.isfile() and len(parts) > 1 and parts[0] == "package"
                    and ".." not in parts and "\\" not in item.name and ":" not in item.name,
                    f"Unsupported member: {item.name}")
            data = archive.extractfile(item).read()
            if item.name == "package/package.json":
                pkg = json.loads(data)
                require(pkg["name"] == location.split("node_modules/")[-1] and
                        pkg["version"] == expected["version"], "Package identity mismatch")
                found = True
            path = location + "/" + "/".join(parts[1:])
            if path == CLI:
                require(hashlib.sha256(data).hexdigest() == CLI_SHA256, "CLI digest mismatch")
            yield path, data, 0o755 if path == CLI or item.mode & 0o111 else 0o644
    require(found, "Missing package.json in " + location)


def write_tar(path, sources, tree):
    root, lock, packages, archives = sources
    files, dirs = {}, set()
    with path.open("wb") as sink, gzip.GzipFile(
        filename="", mode="wb", fileobj=sink, compresslevel=5, mtime=0
    ) as gz, tarfile.open(fileobj=gz, mode="w|", format=tarfile.USTAR_FORMAT) as out:
        def add(name, data=None, mode=0o644, link=None):
            fullname = PREFIX + name
            require(name not in files and fullname not in dirs, "Duplicate " + name)
            for parent in reversed(PurePosixPath(fullname).parents):
                if str(parent) == "." or str(parent) in dirs:
                    continue
                d = tarfile.TarInfo(str(parent))
                d.type, d.mode = tarfile.DIRTYPE, 0o755
                out.addfile(d)
                dirs.add(str(parent))
            f = tarfile.TarInfo(fullname)
            if link is not None:
                f.type, f.linkname, f.mode = tarfile.SYMTYPE, link, 0o777
                out.addfile(f)
                return
            f.size, f.mode = len(data), mode
            out.addfile(f, io.BytesIO(data))
            files[name] = hashlib.sha512(data).hexdigest()
            if name.startswith("node_modules/"):
                local = tree.joinpath(*PurePosixPath(name).parts)
                local.parent.mkdir(exist_ok=True, parents=True)
                local.write_bytes(data)

        add("package.json", serialize(root))
        add("package-lock.json", serialize(lock))
        for location in sorted(archives):
            for name, data, mode in members(archives[location], location, packages[location]):
                add(name, data, mode)
        for entry, target in LINKS.items():
            add(entry, link=target)
        require(CLI in files, "Missing entrypoint")
        add("SHA512SUMS", "".join(f"{files[k]}  {k}\n" for k in sorted(files)).encode())
    return files


def smoke_test(tree, home):
    node = shutil.which("node")
    require(node, "Node 24 or later is required for the smoke check")
    env = isolated_env(home)
    # Only Node is invoked with an isolated, empty home and PATH.
    env["PATH"] = str(home)
    env["npm_config_offline"] = "true"
    cli = tree.joinpath(*PurePosixPath(CLI).parts)
    summary = {}
    for arg, wanted in (("--version", "0.4.4"), ("--help", "Usage: pcl"), ("status", "未登录")):
        proc = subprocess.run([node, "--permission", f"--allow-fs-read={home}",
                               f"--allow-fs-write={home}", str(cli), arg],
                              stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                              timeout=25, cwd=home, env=env, encoding="utf-8")
        require(proc.returncode == 0 and wanted in proc.stdout,
                f"Offline pcl {arg} failed")
        summary[arg] = proc.stdout.strip()
        print(f"original pcl {arg}: OK", flush=True)
    return summary


def verify_tar(path, files):
    regular, syms = set(), {}
    with tarfile.open(path, "r|gz") as stream:
        for info in stream:
            if info.isdir():
                continue
            require(info.name.startswith(PREFIX), "Unexpected output prefix")
            name = info.name[len(PREFIX):]
            if info.issym():
                syms[name] = info.linkname
                continue
            require(info.isfile() and name in files and name not in regular, "Unexpected tar member")
            if name == CLI:
                require(info.mode == 0o755, "Invalid executable mode")
            digest = hashlib.sha512()
            fd = stream.extractfile(info)
            while block := fd.read(1024 * 1024):
                digest.update(block)
            require(digest.hexdigest() == files[name], "Output digest mismatch for " + name)
            regular.add(name)
    require(regular == set(files) and syms == LINKS, "Missing files or links")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--offline", action="store_true")
    parser.add_argument("--output", type=Path, default=DEFAULT_TARGET)
    args = parser.parse_args()
    sources = dependencies(args.offline)
    dest = args.output.resolve()
    dest.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=HERE, prefix="build-") as tmp:
        home = Path(tmp)
        archive = home / "agents.tar.gz"
        tree = home / "smoke"
        files = write_tar(archive, sources, tree)
        results = smoke_test(tree, home)
        verify_tar(archive, files)
        with archive.open("rb") as fd:
            checksum = hashlib.file_digest(fd, "sha512").hexdigest()
        summary = {"packages": len(sources[2]), "files": len(files), "symlinks": LINKS,
                   "cli_sha512": files[CLI], "agents_sha256": hashlib.sha256(archive.read_bytes()).hexdigest(),
                   "agents_bytes": archive.stat().st_size, "agents_sha512": checksum,
                   "isolated_cli": results}
        archive.replace(dest)
        (HERE / "build-result.json").write_bytes(serialize(summary))
        print(dest, checksum, flush=True)


if __name__ == "__main__":
    main()
