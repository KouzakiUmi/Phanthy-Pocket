"""Offline comparison of the signed mobile package with pinned component inputs."""
from pathlib import Path
import sys,tarfile,zipfile,hashlib,json
root=Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root))
from ci.release import CURRENT
apk = Path(sys.argv[1]) if len(sys.argv) > 1 else root / "build" / CURRENT.apk
def sha(data):
    return hashlib.sha256(data).hexdigest()
with zipfile.ZipFile(apk) as z:
    assert len(set(z.namelist()))==len(z.namelist())
    assert z.testzip() is None
    assert not any(k.endswith(('.p12','.pass','.jks','credentials.json','.keystore')) for k in z.namelist())
    names = set(z.namelist())
    for name in ['libapp.so','libflutter.so','libtawcroot.so']:
        assert 'lib/arm64-v8a/'+name in names, name
    for legacy in ['libproot.so','libproot-loader.so','libandroid-shmem.so','libtalloc.so']:
        assert 'lib/arm64-v8a/'+legacy not in names, legacy
    assert 'assets/licenses/tawcroot-LICENSE.txt' in names
    assert z.read('assets/supervisor.cjs')==(root/'shared/pcl-variants.cjs').read_bytes()+b'\n'+(root/'supervisor.cjs').read_bytes()
    for src in ('app/web-choice.js','check.cjs','cli/pty.cjs','cli/install.cjs','cli/conversation.cjs'):
        assert (root/src).read_bytes()==z.read('assets/'+Path(src).name)
    for d in ('fonts','font-licenses'):
        for p in (root/'mobile'/d).iterdir():
            if p.is_file(): assert z.read('assets/flutter_assets/'+d+'/'+p.name)==p.read_bytes()
    # Both native and Flutter surfaces use the same five font files. Check
    # the packaged paths too, so a renamed Flutter asset cannot silently
    # leave the native launcher using Android's fallback face.
    dex=b''.join(z.read(n) for n in z.namelist() if n.startswith('classes') and n.endswith('.dex'))
    assert b'Lio/github/kouzakiumi/pcldesk/PocketAppearance;' in dex
    assert b'flutter_assets/fonts/' in dex and b'presentation' in dex
    fonts=json.loads(z.read('assets/flutter_assets/FontManifest.json'))
    bundled={item['family']:item['fonts'][0]['asset'] for item in fonts}
    for family in ['Noto','Wen','Hei','IPA','Maple']:
        asset=bundled[family]
        assert Path(asset).name.encode() in dex, (family, asset)
        assert 'assets/flutter_assets/'+asset in z.namelist()
    assert z.read('assets/flutter_assets/brand.png')==(root/'res/drawable-nodpi/pocket.png').read_bytes()
    for name in ['runtime','codeo','agents']:
        with z.open('assets/'+name+'.tar.gz') as f,(root/'stage/assets'/(name+'.tar.gz')).open('rb') as ref:
            assert hashlib.file_digest(f,'sha256').digest()==hashlib.file_digest(ref,'sha256').digest()
    with z.open('assets/agents.tar.gz') as f,tarfile.open(fileobj=f,mode='r:gz') as t:
        assert not any('opencode-linux-arm64' in s or s.endswith('/.bin/opencode') for s in t.getnames())
        command=t.extractfile('opt/pcl/node_modules/phanthy-code-launcher/dist/cli.js').read()
        assert sha(command)=='678143f7f32fb09089382a93835f311bb50e92353e02e32a28aa4ad4a2a4b501'
    with z.open('assets/codeo.tar.gz') as f,tarfile.open(fileobj=f,mode='r|gz') as t:
        codeo='opt/pcl/codeo/node_modules/@phanthy/phanthy-codeo/dist/'
        ui={};count=0
        for item in t:
            if not item.isfile():continue
            if item.name.startswith(codeo+'assets/'):
                ui['./'+item.name[len(codeo):]]=sha(t.extractfile(item).read())
            if item.name==codeo+'cli.js':
                assert hashlib.sha512(t.extractfile(item).read()).hexdigest()==json.loads((root/'codeo/build-result.json').read_text())['executables_sha512']['node_modules/@phanthy/phanthy-codeo/dist/cli.js']
                count+=1
        assert count==1
    mapping=json.loads((root/'web-map.json').read_text())
    assert len(mapping)==952
    for name,path in mapping.items():
        assert sha(z.read('assets/web/'+name))==ui[path]
    print('PASS',len(z.namelist()),'entries, PCL and Codeo, 952 original UI files, three guest layers, five fonts and licences, launch scripts, ARM64 libraries')

