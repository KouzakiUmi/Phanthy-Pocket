#!/usr/bin/env bash
# Start the original PCL in the current Linux guest. No Android privileges.
if [[ "$0" != "$BASH_SOURCE" ]]; then echo '请使用 bash pcl-share.sh 调用。' >&2;return 2;fi
set +x +v +a
set -euo pipefail

readonly usage='用法  bash pcl-share.sh install <APK> | status | login | account | models | logout | codeo | claude | codex'
if (( $# == 0 )); then printf '%s\n' "$usage" >&2; exit 2; fi
umask 077
ulimit -c 0 2>/dev/null || :
fail(){ printf '%s\n' "$*" >&2;exit 1; }
case "$1" in
  install) [[ $# == 2 ]] || fail '用法  bash pcl-share.sh install /path/to/Phanthy-Pocket-0.1.12-arm64.apk' ;;
  status|login|account|models|logout|codeo|claude|codex) [[ $# == 1 ]] || fail '这个命令不接受额外参数。' ;;
  *) fail "$usage" ;;
esac
[[ "$HOME" == /* && "$HOME" != / && "$HOME" != *:* ]] || fail '请在个人 Linux 环境中运行。'
[[ "$(uname -s)" == Linux && "$(uname -m)" == aarch64 ]] || fail '需要 ARM64 Linux 环境。'
[[ -e /lib/ld-linux-aarch64.so.1 || -e /lib/aarch64-linux-gnu/ld-linux-aarch64.so.1 ]] || fail '请进入 ARM64 glibc 环境。'
readonly base="$HOME/.local/share/dsh-pcl"
readonly version=0.1.12
readonly tools="$base/$version/opt/pcl"
readonly node24="$base/$version/opt/node/bin/node"
readonly launcher="$tools/node_modules/phanthy-code-launcher/dist/cli.js"
if [[ "$1" == install ]];then
  [[ -f "$2" ]] || fail '未找到 APK。'
  command -v python3 >/dev/null || fail '离线安装需要 Python 3。'
  command -v tar >/dev/null || fail '离线安装需要 GNU tar。'
  unset TAR_OPTIONS GZIP
  python3 -I -B - "$2" "$base" "$version" <<'PY'
import hashlib, pathlib, sys, tempfile, zipfile, subprocess, tarfile
apk=pathlib.Path(sys.argv[1])
base=pathlib.Path(sys.argv[2])
base.mkdir(exist_ok=True,parents=True)
final=base/sys.argv[3]
if final.exists() or final.is_symlink():sys.exit("这个版本已存在，可直接执行 status。")
digests={
    "runtime.tar.gz":(127847776,"e4bebf98ef760636ecf34a88690d0ede74c5d7d9fa502577ca346f719389107c"),
    "agents.tar.gz":(453673,"729d47400c091010afae4e36e9e51fc4e3f1ee12255da3e15dcd043b581fc30e"),
    "codeo.tar.gz":(73042042,"cec34c326cc3076518e0d109e6c06703c0b88c80ddf36ce560324f3edac3b372"),
}
node_files={
    "opt/node/bin/node":(0o755,"b8f5804352b9aa4f85b08680b5f0f9d98b3fa1f8962ba6666b81bc9d4e1bc04d"),
    "opt/node/LICENSE":(0o644,"0d3371e921ea91519c5fb046f169eb2fb3ac3a9cee53d06a7e87604425dc491b"),
}

def copy_checked(src, target, digest):
    h=hashlib.sha256()
    with target.open("xb") as f:
        while True:
            block=src.read(1024*1024)
            if not block: break
            h.update(block)
            f.write(block)
    if h.hexdigest()!=digest:
        sys.exit("校验失败 "+target.name+"，请检查 APK 是否包含 0.1.12 版运行组件。")

def node_only(archive,root):
    # Read regular files only. No system directory, startup file or npm shim is overlaid.
    missing=set(node_files)
    with tarfile.open(archive,"r|gz") as tar:
        for member in tar:
            if member.name not in missing:continue
            if not member.isfile():sys.exit("Node 运行文件格式不正确。")
            mode,digest=node_files[member.name]
            target=root/member.name
            target.parent.mkdir(parents=True,exist_ok=True)
            with tar.extractfile(member) as src:
                copy_checked(src,target,digest)
            target.chmod(mode)
            missing.remove(member.name)
            if not missing:break
    if missing:sys.exit("未找到 Node.js 24.24.0 或许可证。")

with tempfile.TemporaryDirectory(dir=base) as tmp, zipfile.ZipFile(apk) as z:
    root=pathlib.Path(tmp)/"payload"
    root.mkdir(mode=0o700)
    for name,(size,digest) in digests.items():
        archive=pathlib.Path(tmp)/name
        path="assets/"+name
        if z.namelist().count(path)!=1 or z.getinfo(path).file_size!=size:
            sys.exit("运行组件不匹配 "+name+"，请使用包含 0.1.12 版组件的 APK。")
        with z.open(path) as src:
            copy_checked(src,archive,digest)
        if name=="runtime.tar.gz":
            node_only(archive,root)
        else:
            subprocess.run(["tar","-xzf",str(archive),"--no-same-owner","-C",str(root)],check=True)
        archive.unlink()
    root.rename(final)
PY
fi
# Only PCL and the two tiny local helpers use this exact Node executable.
# Keep the host's Node, npm and global prefixes on their original paths.
[[ -x "$node24" && -r "$launcher" ]] || fail '未找到 Node.js 24.24.0 或 PCL，请先执行 install。'
readonly host_path="$PATH"
export PATH="$tools/node_modules/.bin:$tools/codeo/node_modules/.bin:$PATH"
for name in pcl bun phanthy-codeo; do
  [[ "$(command -v "$name" || :)" == "$tools/"* ]] || fail '运行组件缺失，请先执行 install。'
done
for name in $(compgen -e | grep -E '^(OPENCODE_|PHANTHY_CODEO_|PHANTHY_CODE_OAUTH_TOKEN$|OPENAI_|ANTHROPIC_)' || :);do
  unset "$name"
done
unset NODE_OPTIONS NODE_PATH NODE_COMPILE_CACHE NODE_DEBUG NODE_DEBUG_NATIVE NPM_TOKEN NODE_AUTH_TOKEN GEMINI_API_KEY GOOGLE_GENERATIVE_AI_API_KEY OPENROUTER_API_KEY
export UV_USE_IO_URING=0
[[ "$("$node24" --version)" == v24.24.0 ]] || fail '私人 Node.js 24.24.0 无法在当前 Linux 环境运行。'
readonly -a pcl_cmd=("$node24" --dns-result-order=ipv4first "$launcher")
export XDG_CONFIG_HOME="$base/config" XDG_DATA_HOME="$base/data"
export XDG_CACHE_HOME="$base/cache" XDG_STATE_HOME="$base/state"
export PHANTHY_CODEO_DISABLE_AUTOUPDATE=1
case "$1" in
  install|status)
    printf '%s\n' 'PCL 运行时  Node.js 24.24.0'
    "${pcl_cmd[@]}" --version
    exec "${pcl_cmd[@]}" status ;;
esac
[[ -t 0 && -t 1 && -t 2 ]] || fail '请在本机交互终端操作，不要录制或重定向。'
case "$1" in
  login|models|account|logout) exec "${pcl_cmd[@]}" "$1" ;;
  claude|codex)
    # Look up the existing executable in the same host PATH PCL will use.
    export PATH="$host_path"
    if [[ "$1" == claude ]]; then
      guide='https://code.claude.com/docs/en/setup'
    else
      guide='https://developers.openai.com/codex/cli/'
    fi
    program="$(type -P "$1" || :)"
    [[ -f "$program" && -x "$program" ]] || fail "宿主 PATH 中未找到可执行的 $1。请按官方说明自行安装，确认命令可用后再试。$guide"
    exec "${pcl_cmd[@]}" "$1" ;;
  codeo) ;; # Only Codeo may start the phone pairing service.
  *) fail "$usage" ;;
esac
port=$("$node24" -e '
  const {randomInt}=require("node:crypto")
  const net=require("node:net")
  function probe(left) {
    const s=net.createServer(), port=randomInt(49152,65536)
    s.once("error",e=>{ if(left>1 && e.code==="EADDRINUSE") return probe(left-1);process.exit(1) })
    s.listen(port,"127.0.0.1",()=>s.close(()=>process.stdout.write(String(port))))
  }
  probe(12)
') || fail '本机端口暂不可用。'
pass=$("$node24" -e 'process.stdout.write(require("node:crypto").randomBytes(12).toString("hex"))')
[[ "$port" =~ ^[1-9][0-9]{4}$ && "$pass" =~ ^[0-9a-f]{24}$ ]] || fail '本机配对准备失败。'
export PHANTHY_CODEO_SERVER_USERNAME=phanthy-codeo PHANTHY_CODEO_SERVER_PASSWORD="$pass"
printf '%s\n' '只供本机配对，请勿分享。等官方程序显示监听成功后再连接，按 Ctrl+C 停止。' >&2
builtin printf 'PCLO-%s-%s\n' "$port" "$pass"
# Optional matching helper next to this script. It only reads model metadata.
helper_dir="$(cd -- "$(dirname -- "$0")" && pwd -P)"
helper_path="$helper_dir/pcl-variants.cjs"
if [[ -f "$helper_path" && ! -L "$helper_path" ]];then
  scratch="$(mktemp -d)"
  trap 'rm -f -- "$scratch/variants.json"; rmdir -- "$scratch" 2>/dev/null || :' EXIT
  if "$node24" -e '
    const fs=require("node:fs"),crypto=require("node:crypto")
    const [helper,cache,dest]=process.argv.slice(1)
    try{
      if(crypto.createHash("sha256").update(fs.readFileSync(helper)).digest("hex")!=="f17e4bf24f9221c2c71d9a7ef637289ee66023deb1103abc6a3c0b8a01df815b")process.exit(1)
      const options=require(helper).catalogOptions(cache)
      if(!options)process.exit(1)
      fs.writeFileSync(dest,JSON.stringify(options),{flag:"wx",mode:0o600})
    }catch{process.exit(1)}
  ' "$helper_path" "${PHANTHY_LAUNCHER_HOME:-$HOME/.phanthy-code-launcher}/models.json" "$scratch/variants.json";then
    export PHANTHY_CODEO_CONFIG="$scratch/variants.json"
  fi
  "${pcl_cmd[@]}" phanthy-codeo serve --hostname 127.0.0.1 --port "$port" --no-mdns
else
  exec "${pcl_cmd[@]}" phanthy-codeo serve --hostname 127.0.0.1 --port "$port" --no-mdns
fi
