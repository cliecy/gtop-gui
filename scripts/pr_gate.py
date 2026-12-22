#!/usr/bin/env python3
"""Check a pull request against the merge bar in AGENTS.md.

Input: the JSON array from `gh api repos/{repo}/pulls/{n}/files` (filename, status, patch).
Output: one JSON object, {"verdict": ..., "reasons": [...], "changes": bool}. `changes` says whether
the author has something to fix even if the owner approves. verdict is
  ready    nothing in the rules stops it (CI and the review still have to pass),
  changes  the author has something small to fix,
  owner    the owner must decide (protected files, version bumps),
  blocked  an external PR touches LICENSE, which it must never do.

The rules only look at file names and added CHANGELOG lines, never run PR code.
"""
import argparse
import fnmatch
import json
import re
import sys

PROTECTED = [
    # Workflows, signing, maintainers.
    ".github/*",
    "scripts/build-app.sh",
    "scripts/build-dmg.sh",
    "scripts/check-dmg-version.sh",
    # The review and release automation: a PR must not rewrite the rules it is checked by.
    "scripts/pr_gate.py",
    "scripts/pr_report.py",
    "scripts/prepare_release.py",
    "scripts/release_check.py",
]
# Files users would notice a change in.
USER_VISIBLE = ["Sources/*", "scripts/generate-icon.swift"]
JUNK = ["dist/*", ".build/*", ".swiftpm/*", "*.dmg", "*.xcodeproj/*", "*xcuserdata/*", "*.DS_Store",
        "*.pyc", ".claude/settings.local.json"]
RELEASE_FILES = {"VERSION", "CHANGELOG.md"}
CJK = re.compile(r"[\u4e00-\u9fff]")


def matches(name, patterns):
    return any(fnmatch.fnmatchcase(name, p) for p in patterns)


def added_bullets(patch):
    return [l[1:].strip() for l in (patch or "").splitlines()
            if l.startswith("+") and l[1:].lstrip().startswith("- ")]


def check(files, external, release_pr=False, no_changelog=False):
    # A rename counts for both names, so moving a protected file away is seen too.
    names = sorted({n for f in files for n in (f["filename"], f.get("previous_filename")) if n})
    blocked, owner, changes = [], [], []

    if release_pr:
        extra = [n for n in names if n not in RELEASE_FILES]
        if extra:
            owner.append("The release PR changes files a release should not touch: " + ", ".join(extra))
        if not RELEASE_FILES <= set(names):
            changes.append("A release PR must change VERSION and CHANGELOG.md. "
                           "Use `python3 scripts/prepare_release.py prepare`.")
        return verdict(blocked, owner, changes)

    if "LICENSE" in names:
        (blocked if external else owner).append("Changes LICENSE.")

    protected = [n for n in names if matches(n, PROTECTED)]
    if protected:
        owner.append("Touches workflow, signing or release files: " + ", ".join(protected))

    if "VERSION" in names:
        owner.append("Changes VERSION. Versions are bumped only by a release PR from `release/vX.Y.Z`.")

    junk = [f["filename"] for f in files if f.get("status") != "removed" and matches(f["filename"], JUNK)]
    if junk:
        changes.append("Remove generated or local files: " + ", ".join(junk))

    # A maintainer's `no-changelog` label says users cannot notice the change. Only the CHANGELOG rule is skipped.
    if not no_changelog and any(matches(n, USER_VISIBLE) for n in names):
        bullets = [b for f in files if f["filename"] == "CHANGELOG.md" for b in added_bullets(f.get("patch"))]
        has_zh = any(CJK.search(b) for b in bullets)
        has_en = any(not CJK.search(b) for b in bullets)
        if not (has_zh and has_en):
            changes.append("Add one line to both Unreleased sections of CHANGELOG.md "
                           "(English and 简体中文), unless users cannot notice the change.")

    return verdict(blocked, owner, changes)


def verdict(blocked, owner, changes):
    for name, reasons in (("blocked", blocked), ("owner", owner), ("changes", changes)):
        if reasons:
            return {"verdict": name, "reasons": blocked + owner + changes, "changes": bool(changes)}
    return {"verdict": "ready", "reasons": [], "changes": False}


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("files", help="JSON file from the pulls/{n}/files API, or - for stdin")
    p.add_argument("--external", action="store_true", help="the author is not a maintainer")
    p.add_argument("--release-pr", action="store_true", help="the PR comes from release/vX.Y.Z in this repository")
    p.add_argument("--no-changelog", action="store_true",
                   help="a maintainer labelled the PR no-changelog: users cannot notice the change")
    args = p.parse_args(argv)
    text = sys.stdin.read() if args.files == "-" else open(args.files, encoding="utf-8").read()
    data = json.loads(text)
    # `gh api --paginate --slurp` gives a list of pages.
    if data and isinstance(data[0], list):
        data = [f for page in data for f in page]
    print(json.dumps(check(data, args.external, args.release_pr, args.no_changelog), ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
