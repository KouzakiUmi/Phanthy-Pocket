"""Restore immutable binary inputs from the matching APK without a network download."""
from pathlib import Path
import sys,zipfile,hashlib,shutil
root=Path(__file__).resolve().parent
def digest(f):
    with f.open('rb') as b:return hashlib.file_digest(b,"sha256").hexdigest()
apk=Path(sys.argv[1])
if digest(apk)!=(root/'tested-apk.sha256').read_text().split()[0]:
    raise SystemExit("APK does not match this source snapshot")
with zipfile.ZipFile(apk) as z:
    for file in z.namelist():
        if file in ("lib/arm64-v8a/libapp.so","lib/arm64-v8a/libflutter.so"): continue
        if not (file.startswith(('lib/arm64-v8a/','assets/licenses/')) or
                file in ['assets/'+n+'.tar.gz' for n in ('agents','runtime','codeo')]):continue
        path=root/'stage'/file
        path.parent.mkdir(parents=True,exist_ok=True)
        if path.exists() and digest(path)!=hashlib.sha256(z.read(file)).hexdigest():
            raise SystemExit('An existing input differs: '+file)
        with z.open(file) as reader,path.open('wb') as target:shutil.copyfileobj(reader,target)
print("Linux images and native libraries ready")
