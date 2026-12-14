"""Optional maintainer command to regenerate package-lock.json after dependency changes."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent


def isolated_env(home, *, network=False):
    # Use an empty private home, suppress npm user configuration and NODE_OPTIONS.
    names = {"PATH", "SYSTEMROOT", "COMSPEC", "WINDIR", "PATHEXT", "LANG", "LC_ALL"}
    if network:
        names.update({"HTTPS_PROXY", "HTTP_PROXY", "NO_PROXY"})
    env = {k: v for k, v in os.environ.items() if k.upper() in names}
    env.update({k: str(home) for k in ("HOME", "USERPROFILE", "TEMP", "TMP", "TMPDIR",
                                       "LOCALAPPDATA", "APPDATA", "XDG_CONFIG_HOME",
                                       "XDG_STATE_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME")})
    env.update({"npm_config_userconfig": str(home / "empty-user.npmrc"),
                "npm_config_globalconfig": str(home / "empty-global.npmrc"),
                "npm_config_cache": str(home / "npm-cache"),
                "npm_config_update_notifier": "false",
                "npm_config_registry": "https://registry.npmjs.org/"})
    return env


def resolve():
    node = Path(shutil.which("node") or "node").resolve()
    npm = node.parent / "node_modules/npm/bin/npm-cli.js"
    command = [str(node), str(npm)] if npm.exists() else [shutil.which("npm") or "npm"]
    with tempfile.TemporaryDirectory(prefix="npm-", dir=HERE) as tmp:
        home = Path(tmp)
        shutil.copyfile(HERE / "package.json", home / "package.json")
        # --force is limited to metadata resolution. npm 11 otherwise rejects the
        # Linux-only package on Windows, even with --os set. No package runs here.
        subprocess.run(command + ["install", "--package-lock-only", "--force", "--ignore-scripts",
                                  "--no-audit", "--no-fund", "--os=linux",
                                  "--cpu=arm64", "--libc=glibc", "--omit=dev",
                                  "--fetch-retries=3", "--fetch-retry-mintimeout=1500",
                                  "--fetch-timeout=30000"],
                       cwd=tmp, env=isolated_env(home, network=True), check=True)
        shutil.copyfile(home / "package-lock.json", HERE / "package-lock.json")


if __name__ == "__main__":
    resolve()
