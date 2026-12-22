#!/usr/bin/env python3
"""Prepare a GTop release the way AGENTS.md "Releases" describes.

  pending            print the number of Unreleased lines users would notice; exit 1 if there are none
  version            print the version in VERSION
  prepare --bump B   bump VERSION (B = patch, minor or major), move both Unreleased sections under
                     the new version and leave empty ones; print the new version
  notes VERSION      print bilingual release notes built from that version's CHANGELOG sections

It only edits text files. It never builds, signs or runs anything.
"""
import argparse
import datetime
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EN_HEAD, ZH_HEAD = "## Unreleased", "## 未发布"
INTERNAL = {"### Internal", "### 内部"}
UPGRADE = {"### Upgrade notes", "### 升级注意事项"}
REPO = "cliecy/gtop-gui"


def read(root, rel):
    return (root / rel).read_text(encoding="utf-8")


def write(root, rel, text):
    (root / rel).write_text(text, encoding="utf-8")


def current_version(root=ROOT):
    version = read(root, "VERSION").strip()
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise SystemExit(f"VERSION must be X.Y.Z, got {version!r}")
    return version


def next_version(version, bump):
    major, minor, patch = (int(x) for x in version.split("."))
    if bump == "patch":
        patch += 1
    elif bump == "minor":
        minor, patch = minor + 1, 0
    elif bump == "major":
        major, minor, patch = major + 1, 0, 0
    else:
        raise SystemExit(f"Unknown bump {bump!r}: use patch, minor or major.")
    if minor > 99 or patch > 99:
        # CFBundleVersion is major*10000 + minor*100 + patch (scripts/build-app.sh).
        raise SystemExit(f"{major}.{minor}.{patch}: minor and patch must be at most 99.")
    return f"{major}.{minor}.{patch}"


def find_sections(changelog, head_pattern):
    """(start, end) of the body of each `## ` section whose heading line matches."""
    out = []
    for m in re.finditer(r"^%s[ \t]*(?:\n|\Z)" % head_pattern, changelog, re.M):
        end = re.compile(r"^(?:#{1,2} |---[ \t]*$)", re.M).search(changelog, m.end())
        out.append((m.end(), end.start() if end else len(changelog)))
    return out


def section(changelog, head):
    found = find_sections(changelog, re.escape(head))
    if len(found) != 1:
        raise SystemExit(f"Expected one {head!r} in CHANGELOG.md, found {len(found)}")
    return found[0]


def blocks(body):
    """[(sub-heading or "", text)], without sub-headings that have no entries under them."""
    out = []
    for part in re.split(r"^(?=### )", body, flags=re.M):
        head, text = part.split("\n", 1) if part.startswith("### ") and "\n" in part else ("", part)
        if part.startswith("### ") and not head:
            continue
        text = re.sub(r"<!--.*?-->", "", text, flags=re.S).strip()
        if text:
            out.append((head.strip(), text))
    return out


def join(parts):
    return "\n\n".join(f"{head}\n\n{text}" if head else text for head, text in parts)


def unreleased(changelog):
    """English and Chinese entries, as lists of blocks."""
    out = []
    for head in (EN_HEAD, ZH_HEAD):
        a, b = section(changelog, head)
        out.append(blocks(changelog[a:b]))
    return out


def version_section(changelog, version):
    """English and Chinese bodies of `## X.Y.Z - YYYY-MM-DD`."""
    found = find_sections(changelog, r"## %s(?: - \S+)?" % re.escape(version))
    if len(found) != 2:
        raise SystemExit(f"Expected {version} in both parts of CHANGELOG.md, found {len(found)}")
    bodies = [changelog[a:b].strip() for a, b in found]
    if not all(blocks(b) for b in bodies):
        raise SystemExit(f"{version} has no entries in one part of CHANGELOG.md")
    return bodies


def previous_version(changelog, version):
    versions = re.findall(r"^## (\d+\.\d+\.\d+)\b", changelog, re.M)
    at = versions.index(version)
    # The Chinese part repeats the list, so the oldest version is followed by the newest one.
    after = versions[at + 1:at + 2]
    key = lambda v: [int(x) for x in v.split(".")]  # noqa: E731
    return after[0] if after and key(after[0]) < key(version) else None


def pending(root=ROOT):
    return sum(line.startswith("- ")
               for part in unreleased(read(root, "CHANGELOG.md"))
               for head, text in part if head not in INTERNAL
               for line in text.splitlines())


def prepare(root, bump, today=None):
    today = today or datetime.date.today().isoformat()
    new = next_version(current_version(root), bump)
    changelog = read(root, "CHANGELOG.md")
    en, zh = unreleased(changelog)
    if not en or not zh:
        raise SystemExit("Both Unreleased sections need entries before a release.")
    if find_sections(changelog, r"## %s(?: - \S+)?" % re.escape(new)):
        raise SystemExit(f"CHANGELOG.md already has a section for {new}.")
    # Chinese first so the English offsets stay valid.
    for head, parts in ((ZH_HEAD, zh), (EN_HEAD, en)):
        a, b = section(changelog, head)
        changelog = changelog[:a] + f"\n## {new} - {today}\n\n{join(parts)}\n\n" + changelog[b:]
    write(root, "CHANGELOG.md", changelog)
    write(root, "VERSION", new + "\n")
    return new


def notes(root, version):
    changelog = read(root, "CHANGELOG.md")
    en, zh = version_section(changelog, version)

    def render(body, nothing, signing, signing_words):
        parts = blocks(body)
        # Internal entries are not for users; the compare link below still leads to them.
        changes = join([p for p in parts if p[0] not in INTERNAL | UPGRADE]) or nothing
        upgrade = "\n".join(text for head, text in parts if head in UPGRADE)
        if signing_words not in upgrade:
            upgrade = "\n".join(filter(None, [signing, upgrade]))
        return changes, upgrade

    zh_changes, zh_upgrade = render(
        zh, "- App 本身没有改动，只调整了构建和发布流程。",
        "- GTop 使用固定自签证书，没有公证。首次打开新版本时，可能需要在「系统设置 → 隐私与安全性」里点「仍要打开」。",
        "仍要打开")
    en_changes, en_upgrade = render(
        en, "- No changes to the app itself, only to how it is built and released.",
        "- GTop is self-signed and not notarized. On first launch of a new version macOS may require "
        "**Open Anyway** under System Settings → Privacy & Security.",
        "Open Anyway")
    previous = previous_version(changelog, version)
    link = f"compare/v{previous}...v{version}" if previous else f"commits/v{version}"
    return f"""## 更新内容

{zh_changes}

## 升级注意事项

{zh_upgrade}

---

## What's changed

{en_changes}

## Upgrade notes

{en_upgrade}

**Full Changelog**: https://github.com/{REPO}/{link}
"""


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--root", type=Path, default=ROOT)
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("pending")
    sub.add_parser("version")
    pp = sub.add_parser("prepare")
    pp.add_argument("--bump", choices=["patch", "minor", "major"], default="patch")
    pn = sub.add_parser("notes")
    pn.add_argument("version")
    args = p.parse_args(argv)

    if args.cmd == "pending":
        n = pending(args.root)
        print(n)
        return 0 if n else 1
    if args.cmd == "version":
        print(current_version(args.root))
    elif args.cmd == "prepare":
        print(prepare(args.root, args.bump))
    elif args.cmd == "notes":
        sys.stdout.write(notes(args.root, args.version.removeprefix("v")))
    return 0


if __name__ == "__main__":
    sys.exit(main())
