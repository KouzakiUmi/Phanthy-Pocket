"""Derive all release identifiers from mobile/pubspec.yaml, without PyYAML."""
from dataclasses import dataclass
from pathlib import Path
import os
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]
SPEC = "mobile/pubspec.yaml"
SEMVER = r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)"


@dataclass(frozen=True)
class Version:
    name: str
    code: int

    @property
    def number(self):
        return tuple(map(int, self.name.split(".")))

    @property
    def tag(self):
        return "v" + self.name

    @property
    def apk(self):
        return f"Phanthy-Pocket-{self.name}-arm64.apk"


def parse_version(text):
    fields = [line.split(":", 1)[1].split("#", 1)[0].strip()
              for line in text.splitlines() if line.startswith("version:")]
    match = re.fullmatch(f"({SEMVER})" + r"\+([1-9][0-9]{0,9})", fields[0]) if len(fields) == 1 else None
    if not match or int(match[2]) > 2100000000:
        raise ValueError(f"{SPEC}: expected one version: MAJOR.MINOR.PATCH+ANDROID_CODE")
    return Version(match[1], int(match[2]))


CURRENT = parse_version((ROOT / SPEC).read_text(encoding="utf8"))


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, encoding="utf8").strip()


def require_newer(candidate, previous):
    if candidate.number <= previous.number or candidate.code <= previous.code:
        raise ValueError(f"Both version and Android versionCode must increase past "
                         f"{previous.name}+{previous.code}")


def should_build(current, before, released):
    if current == before:
        print("Version unchanged. Skipping Android build.")
        return False
    if before is not None:
        require_newer(current, before)
    if released is not None:
        if current == released:
            print(f"{current.tag} already exists. Keeping published files intact.")
            return False
        require_newer(current, released)
    return True


def plan():
    before = os.environ.get("BEFORE_SHA", "")
    previous = None
    if before and before != "0" * 40:
        if not re.fullmatch(r"[a-f0-9]{40}", before):
            raise ValueError("Invalid previous revision")
        previous = parse_version(git("show", f"{before}:{SPEC}"))
    tags = [t for t in git("tag", "--list", "v*").splitlines() if re.fullmatch("v" + SEMVER, t)]
    last = max(tags, key=lambda tag: tuple(map(int, tag[1:].split("."))), default="")
    released = parse_version(git("show", f"refs/tags/{last}:{SPEC}")) if last else None
    if released and released.tag != last:
        raise ValueError(f"{last} does not match its pubspec version")
    build = should_build(CURRENT, previous, released)
    print(f"Android {CURRENT.name}+{CURRENT.code}, previous tag {last or 'none'}")
    result = dict(build=str(build).lower(), version=CURRENT.name, code=CURRENT.code,
                  apk=CURRENT.apk, tag=CURRENT.tag, previous=last)
    if os.environ.get("GITHUB_OUTPUT"):
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf8") as out:
            for key, value in result.items():
                print(f"{key}={value}", file=out)
    return result


if __name__ == "__main__":
    plan()
