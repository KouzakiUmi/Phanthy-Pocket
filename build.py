"""Build helpers for Phanthy Pocket on Windows. No device commands."""
from pathlib import Path
import zipfile, os, subprocess, json, hashlib, secrets, tarfile, re
R = Path(__file__).resolve().parent
os.chdir(R)
SDK = Path(os.getenv('ANDROID_HOME') or os.getenv('ANDROID_SDK_ROOT') or
           Path.home() / 'AppData/Local/Android/Sdk').resolve()
BT = SDK/'build-tools/36.0.0'
ANDROID = SDK/'platforms/android-36/android.jar'
STAGE = R/'stage'
OUT = R/'build'
OUT.mkdir(exist_ok=True)
def run(*args, **kw):
    subprocess.run(list(map(str,args)), check=True, **kw)
def sha(path):
    with path.open('rb') as f: return hashlib.file_digest(f,'sha256').hexdigest()

def add_official_ui(z):
    tgz = R/'codeo/cache/phanthy-codeo-0.2.21.tgz'
    if tgz.is_file():
        if sha(tgz)!='89b198f0e9d3388cf86497a2d2e1b89fcf20e78d6844b9950c86af4ac5eb2fac':
            raise ValueError("Wrong Codeo release")
        prefix='package/dist/'
    else:
        tgz=STAGE/'assets/codeo.tar.gz'
        if sha(tgz)!='cec34c326cc3076518e0d109e6c06703c0b88c80ddf36ce560324f3edac3b372':
            raise ValueError("Wrong Codeo image")
        prefix='opt/pcl/codeo/node_modules/@phanthy/phanthy-codeo/dist/'
    mapping=json.loads((R/'web-map.json').read_text('utf8'))
    # Keys come directly from the release's default export in dist/opencode-web-ui.gen.js.
    assert len(mapping)==952 and 'index.html' in mapping
    with tarfile.open(tgz,'r:gz') as tar:
        files={m.name:tar.extractfile(m).read() for m in tar if m.isfile() and m.name.startswith(prefix+'assets/')}
    for key,path in mapping.items():
        assert re.fullmatch('[a-zA-Z0-9_./-]+',key) and '..' not in key.split('/') and not key.startswith('/')
        assert path.startswith('./assets/')
        data=files[prefix+path[2:]]
        z.writestr('assets/web/'+key,data,compress_type=zipfile.ZIP_DEFLATED,compresslevel=6)
    z.writestr('assets/web-index.txt','\n'.join(mapping)+'\n')
    print("Packaged original Codeo Web UI",len(mapping))

def key():
    keys=Path(os.getenv('POCKET_SIGNING_DIR') or R.parent/'local-signing').expanduser().resolve()
    if keys.is_relative_to(R):
        raise ValueError('POCKET_SIGNING_DIR must be outside the source tree')
    keys.mkdir(mode=0o700,parents=True,exist_ok=True)
    store=keys/'pocket-01.p12'
    pwd=keys/'pocket-01.pass'
    if not store.exists():
        if not pwd.exists():pwd.write_text(secrets.token_hex(32),'ascii')
        run('keytool','-genkeypair','-keystore',store,'-storetype','PKCS12','-storepass:file',pwd,
            '-alias','pocket','-dname','CN=Pocket CLI Personal Test','-keyalg','RSA','-keysize','3072','-validity','10000','-noprompt')
    return store,pwd

