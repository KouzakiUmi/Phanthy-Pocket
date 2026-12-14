"""Bind the shared-workspace installer to this build's three verified archives."""
from pathlib import Path
from release import CURRENT
import hashlib
import re
import shutil
import tarfile

root = Path(__file__).resolve().parents[1]
out = root / "build"
assets = root / "stage/assets"
text = (root / "shared/pcl-share.sh").read_text(encoding="utf8")
baseline = text


def record(name, field, stream):
    global text
    digest = hashlib.file_digest(stream, "sha256").hexdigest()
    text, count = re.subn(r'"' + re.escape(name) + r'":\([0-9o]+,"[a-f0-9]{64}"\)',
                          f'"{name}":({field},"{digest}")', text)
    if count != 1:
        raise ValueError("Missing or duplicate checksum for " + name)


for name in ("runtime.tar.gz", "agents.tar.gz", "codeo.tar.gz"):
    path = assets / name
    with path.open("rb") as data:
        record(name, path.stat().st_size, data)
# Reuse installed tools when only the app changes. A changed guest gets a
# separate directory so an existing shared installation is never overwritten.
if text != baseline:
    old = re.search(r"^readonly version=([0-9.]+)$", text, re.M)[1]
    text = text.replace(old, CURRENT.name)
text = re.sub(r"Phanthy-Pocket-[0-9.]+-arm64\.apk", CURRENT.apk, text)
files = {"opt/node/bin/node": "0o755", "opt/node/LICENSE": "0o644"}
with tarfile.open(assets / "runtime.tar.gz", "r|gz") as archive:
    for item in archive:
        if item.name in files:
            record(item.name, files.pop(item.name), archive.extractfile(item))
        if not files:
            break
if files:
    raise ValueError("Missing Node inputs")
out.mkdir(exist_ok=True)
(out / "pcl-share.sh").write_text(text, encoding="utf8", newline="\n")
shutil.copyfile(root / "shared/pcl-variants.cjs", out / "pcl-variants.cjs")
shutil.copyfile(assets / "licenses/runtime-sources.json", out / "runtime-sources.json")
