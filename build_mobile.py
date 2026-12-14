"""Android Windows / Linux build. Requires Flutter 3.47, SDK36, JDK 17."""
from ci.release import CURRENT
from build import ANDROID, OUT, R, STAGE, BT, add_official_ui, key, run, sha
import sys,zipfile,os,shutil,subprocess,tempfile
from pathlib import Path
def tool(path):
    return path if os.name == 'nt' else path.removesuffix('.bat').removesuffix('.exe')
mobile=R/'mobile'
android=mobile/'android'
app=android/'app'
sdk=ANDROID.parents[2]
def tool_home(variable, binary):
    configured=os.getenv(variable)
    executable=shutil.which(binary)
    if configured:
        return Path(configured).expanduser().resolve()
    if executable:
        return Path(executable).resolve().parents[1]
    raise SystemExit('Set '+variable+' or put '+binary+' on PATH')

flutter=tool_home('FLUTTER_ROOT',tool('flutter.bat'))
java=tool_home('JAVA_HOME',tool('javac.exe'))
for required in (flutter/tool('bin/flutter.bat'),java/tool('bin/javac.exe'),ANDROID,BT/tool('apksigner.bat')):
    if not required.is_file():
        raise SystemExit('Missing build tool: '+str(required))
env=os.environ.copy()
env.update(FLUTTER_ROOT=str(flutter),FLUTTER_SUPPRESS_ANALYTICS='true',ANDROID_HOME=str(sdk),
           JAVA_HOME=str(java),ANDROID_SDK_ROOT=str(sdk))
env['PATH']=str(flutter/'bin')+os.pathsep+str(java/'bin')+os.pathsep+env['PATH']
(android/'local.properties').write_text('sdk.dir='+sdk.as_posix()+'\nflutter.sdk='+flutter.as_posix()+f'\nflutter.versionCode={CURRENT.code}\nflutter.versionName={CURRENT.name}\nflutter.buildMode=release\n',encoding='utf8')
OUT.mkdir(exist_ok=True)
if '--pack' not in sys.argv:
    args=[android/tool('gradlew.bat'),'--console=plain','--max-workers=4','-I',android/'local-maven.gradle',
          '-Ptarget-platform=android-arm64','-Ptarget=lib/main.dart','-Pbase-application-name=android.app.Application',
          '-Pdart-obfuscation=false','-Ptrack-widget-creation=true','-Ptree-shake-icons=true',
          '-Pflutter.androidSdkRoot='+sdk.as_posix(),'-Pflutter.installedNdkVersions=28.2.13676358',
          '-Pflutter.sdkManagerPath='+sdk.as_posix()+tool('/cmdline-tools/latest/bin/sdkmanager.bat')]
    if '--online' not in sys.argv:args+=['--offline']
    args+=[':app:assembleRelease']
    run(*args,env=env,cwd=android)
if '--gradle' in sys.argv:sys.exit(0)
with tempfile.TemporaryDirectory(dir=OUT) as folder:
    tmp=Path(folder)
    apk=tmp/'app.apk'
    upstream=mobile/'build/app/outputs/apk/release/app-release-unsigned.apk'
    shutil.copyfile(upstream,apk)
    with zipfile.ZipFile(apk,'a') as z:
        # Single inline node -e script, no project-side module resolution.
        z.writestr('assets/supervisor.cjs',(R/'shared/pcl-variants.cjs').read_bytes()+b'\n'+(R/'supervisor.cjs').read_bytes())
        z.write('check.cjs','assets/check.cjs')
        z.write('app/web-choice.js','assets/web-choice.js')
        for name in ['pty.cjs','install.cjs','conversation.cjs']:
            z.write('cli/'+name,'assets/'+name)
        for p in sorted(STAGE.rglob('*')):
            if p.is_file():
                name=p.relative_to(STAGE).as_posix()
                if name.startswith('lib/') or name.startswith('assets/licenses/') or name in {
                       'assets/agents.tar.gz','assets/runtime.tar.gz','assets/codeo.tar.gz'}:
                    z.write(p,name)
        add_official_ui(z)
        assert 'lib/arm64-v8a/libapp.so' in z.namelist()
        assert 'lib/arm64-v8a/libflutter.so' in z.namelist()
    run(BT/tool('zipalign.exe'),'-f','-P','16','4',apk,tmp/'aligned.apk')
    store,pwd=key()
    dst=OUT/CURRENT.apk
    run(BT/tool('apksigner.bat'),'sign','--ks',store,'--ks-pass','file:'+str(pwd),'--ks-key-alias','pocket',
        '--v4-signing-enabled','false','--out',dst,tmp/'aligned.apk')
    run(BT/tool('apksigner.bat'),'verify','--verbose','--print-certs',dst)
    run(BT/tool('zipalign.exe'),'-c','-P','16','4',dst)
    with zipfile.ZipFile(dst) as z:
        assert z.testzip() is None and len(z.namelist())==len(set(z.namelist()))
        for n in ['agents.tar.gz','runtime.tar.gz','codeo.tar.gz']:
            with z.open('assets/'+n) as f:
                import hashlib
                assert hashlib.file_digest(f,'sha256').hexdigest()==sha(STAGE/'assets'/n)
    print(dst,dst.stat().st_size,sha(dst))
