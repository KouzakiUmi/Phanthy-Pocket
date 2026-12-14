"""Restore immutable binary inputs from the matching APK without a network download."""
from pathlib import Path
import argparse,zipfile,hashlib,shutil,re
from ci.release import CURRENT
root=Path(__file__).resolve().parent
def digest(f):
    with f.open('rb') as b:return hashlib.file_digest(b,"sha256").hexdigest()
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument("apk",type=Path)
parser.add_argument("--checksums",type=Path,help="Trusted SHA256SUMS.txt from this version's GitHub Release")
args=parser.parse_args()
apk=args.apk
if args.checksums:
    lines=args.checksums.read_text(encoding="ascii").splitlines()
    pins=[row.split()[0] for row in lines
          if re.fullmatch(r"[0-9a-f]{64}  "+re.escape(CURRENT.apk),row)]
    if len(pins)!=1:
        raise SystemExit("Expected exactly one checksum for "+CURRENT.apk)
    expected=pins[0]
else:
    # Preserve the original offline bootstrap for the first public snapshot.
    expected=(root/'tested-apk.sha256').read_text(encoding="ascii").split()[0]
if digest(apk)!=expected:
    raise SystemExit("APK checksum mismatch. For new releases pass --checksums SHA256SUMS.txt")
with zipfile.ZipFile(apk) as z:
    for file in z.namelist():
        if file in ("lib/arm64-v8a/libapp.so","lib/arm64-v8a/libflutter.so"): continue
        if not (file.startswith(('lib/arm64-v8a/','assets/licenses/')) or
                file in ['assets/'+n+'.tar.gz' for n in ('agents','runtime','codeo')]):continue
        if not re.fullmatch(r"(assets/(licenses/)?|lib/arm64-v8a/)[a-zA-Z0-9][a-zA-Z0-9._-]*",file):
            raise SystemExit("Unexpected runtime path")
        path=root/'stage'/file
        path.parent.mkdir(parents=True,exist_ok=True)
        if path.exists() and digest(path)!=hashlib.sha256(z.read(file)).hexdigest():
            raise SystemExit('An existing input differs: '+file)
        with z.open(file) as reader,path.open('wb') as target:shutil.copyfileobj(reader,target)
print("Linux images and native libraries ready")
