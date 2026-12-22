"""The PR gate, the release preparation and the release decision follow AGENTS.md."""
from pathlib import Path
import contextlib
import io
import shutil
import sys
import tempfile
import unittest
from unittest import mock

project = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(project / "scripts"))
import pr_gate  # noqa: E402
import pr_report  # noqa: E402
import prepare_release  # noqa: E402
import release_check  # noqa: E402


def f(name, patch="", **extra):
    return {"filename": name, "status": "modified", "patch": patch, **extra}


CHANGELOG_BOTH = f("CHANGELOG.md", "@@ -7 +7,2 @@\n ## Unreleased\n+- Fix the list.\n@@ -78 +79,2 @@\n+- 修复列表。\n")
SOURCE = f("Sources/GTopCore/Models.swift")


class Gate(unittest.TestCase):
    def verdict(self, files, external=True, **kw):
        return pr_gate.check(files, external, **kw)["verdict"]

    def test_docs_only_is_ready(self):
        self.assertEqual(self.verdict([f("README.md")]), "ready")

    def test_user_visible_change_needs_both_changelog_lines(self):
        self.assertEqual(self.verdict([SOURCE]), "changes")
        self.assertEqual(self.verdict([SOURCE, f("CHANGELOG.md", "+- Fix the list.\n")]), "changes")
        self.assertEqual(self.verdict([SOURCE, CHANGELOG_BOTH]), "ready")

    def test_no_changelog_label_skips_only_the_changelog_rule(self):
        self.assertEqual(self.verdict([SOURCE], no_changelog=True), "ready")
        self.assertEqual(self.verdict([SOURCE, f("LICENSE")], no_changelog=True), "blocked")
        self.assertEqual(self.verdict([SOURCE, f("VERSION")], no_changelog=True), "owner")

    def test_protected_files(self):
        self.assertEqual(self.verdict([f("LICENSE")], external=True), "blocked")
        self.assertEqual(self.verdict([f("LICENSE")], external=False), "owner")
        for name in [".github/workflows/ci.yml", ".github/import-macos-key.sh", "scripts/build-dmg.sh",
                     "scripts/pr_gate.py", "scripts/release_check.py", "VERSION"]:
            self.assertEqual(self.verdict([f(name)], external=True), "owner", name)
            self.assertEqual(self.verdict([f(name)], external=False), "owner", name)

    def test_every_protected_script_exists(self):
        for name in pr_gate.PROTECTED:
            self.assertTrue(name.endswith("*") or (project / name).is_file(), name)

    def test_renaming_a_protected_file_away_is_seen(self):
        self.assertEqual(self.verdict([f("x.sh", previous_filename="scripts/build-app.sh")]), "owner")

    def test_junk(self):
        self.assertEqual(self.verdict([f("dist/GTop-1.0.0.dmg")]), "changes")
        self.assertEqual(self.verdict([f("dist/GTop-1.0.0.dmg", status="removed")]), "ready")

    def test_release_pr(self):
        ok = [f("VERSION"), f("CHANGELOG.md")]
        self.assertEqual(self.verdict(ok, external=False, release_pr=True), "ready")
        self.assertEqual(self.verdict(ok[:1], external=False, release_pr=True), "changes")
        self.assertEqual(self.verdict(ok + [SOURCE], external=False, release_pr=True), "owner")


class Report(unittest.TestCase):
    def test_owner_approval_only_overrides_owner(self):
        final = pr_report.final_verdict
        self.assertEqual(final({"verdict": "owner"}, owner_approved=True), "ready")
        self.assertEqual(final({"verdict": "owner"}), "owner")
        self.assertEqual(final({"verdict": "changes"}, owner_approved=True), "changes")
        self.assertEqual(final({"verdict": "blocked"}, owner_approved=True), "blocked")
        both = pr_gate.check([SOURCE, f("VERSION")], external=True)
        self.assertEqual(final(both), "owner")
        self.assertEqual(final(both, owner_approved=True), "changes")

    def test_body_has_marker_and_reasons(self):
        text = pr_report.body("changes", ["Add a CHANGELOG line."])
        self.assertTrue(text.startswith(pr_report.MARKER))
        self.assertIn("- Add a CHANGELOG line.", text)
        workflow = (project / ".github/workflows/pr-review.yml").read_text(encoding="utf-8")
        self.assertIn(pr_report.MARKER, workflow)


CHANGELOG = """# Changelog

## Unreleased
{en}
## 1.1.9 - 2026-01-02

- Old.

## 1.0.0 - 2026-01-01

First.

---

# 更新日志（简体中文）

## 未发布
{zh}
## 1.1.9 - 2026-01-02

- 旧。

## 1.0.0 - 2026-01-01

首个版本。
"""
TEMPLATE = "\n### Internal\n\n### Upgrade notes\n\n"
TEMPLATE_ZH = "\n### 内部\n\n### 升级注意事项\n\n"


class Prepare(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.root)
        self.fill("\n- Fix a thing.\n" + TEMPLATE, "\n- 修复一个问题。\n" + TEMPLATE_ZH)

    def fill(self, en, zh, version="1.1.9"):
        (self.root / "VERSION").write_text(version + "\n", encoding="utf-8")
        (self.root / "CHANGELOG.md").write_text(CHANGELOG.format(en=en, zh=zh), encoding="utf-8")

    def text(self, name="CHANGELOG.md"):
        return (self.root / name).read_text(encoding="utf-8")

    def test_next_version(self):
        self.assertEqual(prepare_release.next_version("1.3.9", "patch"), "1.3.10")
        self.assertEqual(prepare_release.next_version("1.3.2", "minor"), "1.4.0")
        self.assertEqual(prepare_release.next_version("1.3.2", "major"), "2.0.0")
        for version, bump in [("1.3.2", "huge"), ("1.3.99", "patch"), ("1.99.0", "minor")]:
            with self.assertRaises(SystemExit):
                prepare_release.next_version(version, bump)

    def test_prepare_moves_entries_and_bumps(self):
        self.assertEqual(prepare_release.pending(self.root), 2)
        self.assertEqual(prepare_release.prepare(self.root, "patch", "2026-02-03"), "1.1.10")
        self.assertEqual(self.text("VERSION"), "1.1.10\n")
        self.assertEqual(prepare_release.pending(self.root), 0)
        self.assertEqual(self.text(), CHANGELOG.format(
            en="\n## 1.1.10 - 2026-02-03\n\n- Fix a thing.\n", zh="\n## 1.1.10 - 2026-02-03\n\n- 修复一个问题。\n"))

    def test_prepare_refuses_empty_and_changes_nothing(self):
        for en, zh in [("\n", "\n"), (TEMPLATE, TEMPLATE_ZH), ("\n- Fix.\n", TEMPLATE_ZH), ("\n<!-- - x -->\n",) * 2]:
            self.fill(en, zh)
            before = self.text()
            with self.assertRaises(SystemExit):
                prepare_release.prepare(self.root, "patch")
            self.assertEqual((self.text(), self.text("VERSION")), (before, "1.1.9\n"))

    def test_pending_ignores_internal_entries(self):
        self.fill("\n### Internal\n\n- CI.\n\n", "\n### 内部\n\n- CI 改动。\n\n")
        self.assertEqual(prepare_release.pending(self.root), 0)
        with contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(prepare_release.main(["--root", str(self.root), "pending"]), 1)
        self.assertEqual(out.getvalue(), "0\n")

    def test_notes(self):
        self.fill("\n- Fix a thing.\n\n### Upgrade notes\n\n- New default.\n\n### Internal\n\n- CI.\n\n",
                  "\n- 修复一个问题。\n\n### 升级注意事项\n\n- 默认值有变。\n\n### 内部\n\n- CI 改动。\n\n")
        prepare_release.prepare(self.root, "minor")
        notes = prepare_release.notes(self.root, "1.2.0")
        parts = ["## 更新内容\n\n- 修复一个问题。\n\n## 升级注意事项\n\n- GTop 使用固定自签证书", "\n- 默认值有变。\n\n---\n\n",
                 "## What's changed\n\n- Fix a thing.\n\n## Upgrade notes\n\n- GTop is self-signed", "\n- New default.\n\n",
                 "**Full Changelog**: https://github.com/cliecy/gtop-gui/compare/v1.1.9...v1.2.0\n"]
        at = [notes.index(p) for p in parts]
        self.assertEqual(at, sorted(at))
        self.assertNotIn("CI", notes)

    def test_notes_say_so_when_only_internal_changed(self):
        self.fill("\n### Internal\n\n- CI.\n\n", "\n### 内部\n\n- CI 改动。\n\n")
        prepare_release.prepare(self.root, "patch")
        notes = prepare_release.notes(self.root, "1.1.10")
        self.assertIn("No changes to the app itself", notes)
        self.assertIn("App 本身没有改动", notes)

    def test_notes_need_both_languages(self):
        with self.assertRaises(SystemExit):
            prepare_release.notes(self.root, "9.9.9")

    def test_real_changelog(self):
        prepare_release.pending(project)
        prepare_release.notes(project, prepare_release.current_version(project))


class Decide(unittest.TestCase):
    OK, SHA = ("completed", "success"), "a" * 40

    def decide(self, published=False, tag_sha=None, ci=OK, **kw):
        return release_check.decide("v1.2.0", self.SHA, published, tag_sha, ci, **kw)[0]

    def test_already_published(self):
        self.assertEqual(self.decide(published=True, tag_sha=self.SHA), "skip")
        # v1.1.1 was tagged on an older commit than the one that added VERSION.
        self.assertEqual(self.decide(published=True, tag_sha="b" * 40), "skip")

    def test_not_yet_released(self):
        self.assertEqual(self.decide(), "release")
        self.assertEqual(self.decide(manual=True), "release")

    def test_tag_without_a_published_release(self):
        self.assertEqual(self.decide(tag_sha=self.SHA), "release")
        self.assertEqual(self.decide(tag_sha="b" * 40), "error")

    def test_ci_still_running(self):
        for ci in [None, ("queued", None), ("in_progress", None)]:
            self.assertEqual(self.decide(ci=ci), "skip")
        self.assertEqual(self.decide(ci=None, manual=True), "error")
        self.assertEqual(self.decide(ci=("in_progress", None), manual=True), "skip")

    def test_ci_failed(self):
        for conclusion in ["failure", "cancelled", "timed_out"]:
            self.assertEqual(self.decide(ci=("completed", conclusion)), "error")
            self.assertEqual(self.decide(ci=("completed", conclusion), dry_run=True, manual=True), "error")

    def test_dry_run_builds_even_a_published_version(self):
        self.assertEqual(self.decide(published=True, tag_sha="b" * 40, dry_run=True, manual=True), "release")
        self.assertEqual(self.decide(ci=("queued", None), dry_run=True, manual=True), "error")

    def test_release_commit_is_the_one_that_introduced_the_version(self):
        # Newest first: c4 only touched whitespace in VERSION.
        files = {"c4": "1.2.0", "c3": "1.2.0", "c2": "1.1.0", "c1": "1.2.0"}

        def run(*cmd):
            return "\n".join(files) if cmd[1] == "log" else files[cmd[2].split(":")[0]]
        with mock.patch.object(release_check, "run", run):
            self.assertEqual(release_check.release_commit("1.2.0"), "c3")


if __name__ == "__main__":
    unittest.main()
