"""Verify the actual mobile asset map and run the original UI against offline fixtures."""
from pathlib import Path
import subprocess
import sys
import tempfile
import zipfile

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root))
from ci.release import CURRENT
apk = Path(sys.argv[1]) if len(sys.argv) > 1 else root / "build" / CURRENT.apk
with tempfile.TemporaryDirectory(prefix="pocket-web-") as folder, zipfile.ZipFile(apk) as z:
    web = Path(folder).resolve()
    assert z.read('assets/web-choice.js') == (root/'app/web-choice.js').read_bytes()
    index = z.read('assets/web-index.txt').decode('utf8').splitlines()
    assert len(set(index)) == len(index) == 952 and 'index.html' in index
    for name in index:
        dst = (web / name).resolve()
        assert not Path(name).is_absolute() and dst.is_relative_to(web) and '..' not in Path(name).parts
        dst.parent.mkdir(parents=True, exist_ok=True)
        dst.write_bytes(z.read('assets/web/' + name))
    subprocess.run(['node',str(Path(__file__).with_name('codeo_web.cjs')),folder], check=True)

