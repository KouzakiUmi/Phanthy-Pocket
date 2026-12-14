"""Stage a release on GitHub, check every server digest, then make it public."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess

from ci.release import CURRENT, ROOT, SEMVER

BUILD = ROOT / "build"
FILES = (CURRENT.apk, "pcl-share.sh", "pcl-variants.cjs", "runtime-sources.json", "SHA256SUMS.txt")
OWNER_MARK = "<!-- phanthy-pocket:android-release -->"


def gh(*args, body=None):
    result = subprocess.run(["gh", *args], check=True, stdout=subprocess.PIPE,
                            input=json.dumps(body).encode() if body is not None else None)
    return result.stdout.decode()


def api(endpoint, data=None, method="GET"):
    args = ["api", "--method", method, endpoint]
    if data is not None:
        args.extend(["--input", "-"])
    return json.loads(gh(*args, body=data))


def inventory(folder=BUILD):
    items = {}
    for name in FILES:
        path = folder / name
        if not path.is_file() or path.is_symlink() or path.stat().st_size == 0:
            raise ValueError("Missing or invalid asset: " + name)
        with path.open("rb") as data:
            digest = hashlib.file_digest(data, "sha256").hexdigest()
        items[name] = (path.stat().st_size, "sha256:" + digest)
    expected = "".join(f"{items[name][1][7:]}  {name}\n" for name in FILES[:-1])
    if (folder / FILES[-1]).read_text(encoding="ascii") != expected:
        raise ValueError("SHA256SUMS.txt does not match the release files")
    return items


def check_assets(release, expected):
    assets = release["assets"]
    actual = {a["name"]: (a["size"], a.get("digest")) for a in assets if a["state"] == "uploaded"}
    if len(assets) != len(expected) or actual != expected:
        raise ValueError("GitHub asset set or SHA-256 mismatch. No public release was requested.")


def release_notes(repo, commit, run, cert, previous):
    url = f"https://github.com/{repo}"
    change = ROOT / "docs" / "releases" / (CURRENT.name + ".md")
    details = change.read_text(encoding="utf8").strip() if change.is_file() else ""
    if previous and re.fullmatch("v" + SEMVER, previous):
        details += f"\n\n[查看代码变更]({url}/compare/{previous}...{commit})"
    return f"""Android 8.0+ · ARM64 · 版本代码 {CURRENT.code}

安装请下载 **{CURRENT.apk}**。使用 DSH Go 或 Termux 共享环境时，请同时下载本页的 `pcl-share.sh` 和 `pcl-variants.cjs`。

{details.strip()}

同签名公开版可覆盖升级。个人测试版使用另一份签名，升级前请先备份工作区。不要为了切换版本直接清除数据。

证书 SHA-256 为 `{cert}`。附件校验值见 `SHA256SUMS.txt`。

[使用说明]({url}/blob/{commit}/docs/USAGE.md) · [构建记录]({url}/actions/runs/{run})
{OWNER_MARK}"""


def publish():
    repo, commit = os.environ["GITHUB_REPOSITORY"], os.environ["GITHUB_SHA"]
    if os.environ.get("GITHUB_REF") != "refs/heads/main" or not re.fullmatch(r"[0-9a-f]{40}", commit):
        raise ValueError("Release builds are restricted to main")
    expected = inventory()
    endpoint = f"repos/{repo}/releases"
    tag = CURRENT.tag
    notes = release_notes(repo, commit, os.environ["GITHUB_RUN_ID"], os.environ["CERT"],
                          os.environ.get("PREVIOUS_TAG", ""))
    releases = json.loads(gh("api", "--paginate", "--slurp", endpoint + "?per_page=100"))
    existing = [r for page in releases for r in page if r["tag_name"] == tag]
    if len(existing) > 1:
        raise ValueError("Ambiguous release state for " + tag)
    if existing:
        draft = existing[0]
        if not draft["draft"]:
            print(tag, "has already been published. Leaving it unchanged.")
            return
        if (draft["target_commitish"] != commit or OWNER_MARK not in (draft.get("body") or "")
                or draft["author"]["login"] != "github-actions[bot]"):
            raise ValueError("A different draft already owns " + tag)
    else:
        draft = api(endpoint, dict(tag_name=tag, target_commitish=commit, draft=True,
                    name="Phanthy Pocket " + tag, body=notes), "POST")
    resource = f"{endpoint}/{draft['id']}"
    gh("release", "upload", tag, "--repo", repo, "--clobber", *(str(BUILD / f) for f in FILES))
    checked = api(resource)
    if not checked["draft"] or checked["target_commitish"] != commit or checked["tag_name"] != tag:
        raise ValueError("Release changed during verification")
    check_assets(checked, expected)
    published = api(resource, dict(body=notes, draft=False, prerelease=False, make_latest="true"), "PATCH")
    if published["draft"] or published["tag_name"] != tag:
        raise ValueError("Unexpected release state after publishing")
    print("Published", published["html_url"])
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf8") as summary:
        print(f"### [{tag}]({published['html_url']})\n\nVerified all {len(FILES)} assets.\n", file=summary)
        print(f"`{CURRENT.apk}` · `{expected[CURRENT.apk][1]}`", file=summary)


if __name__ == "__main__":
    publish()
