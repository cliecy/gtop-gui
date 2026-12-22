#!/usr/bin/env python3
"""Decide whether the Release workflow should release now (its `check` job).

Finds the commit on main that introduced the current VERSION and prints key=value lines for
GITHUB_OUTPUT: release, sha, version, tag. Messages go to stderr as workflow annotations.

"Already released" means a published GitHub release exists for the tag. A tag alone does not count, so
a run that failed halfway is retried. Reads git and the GitHub API; never changes anything.
"""
import argparse
import json
import subprocess
import sys

from prepare_release import current_version


def decide(tag, sha, published, tag_sha, ci, dry_run=False, manual=False):
    """Return (action, message); action is release, skip or error.

    tag_sha: the commit the tag points at, or None. ci: (status, conclusion) of the newest CI push
    run for sha, or None.
    """
    if not dry_run:
        if published:
            return "skip", f"{tag} is already published. Nothing to release."
        if tag_sha and tag_sha != sha:
            return "error", (f"Tag {tag} has no published release and points at {tag_sha}, not at the release "
                             f"commit {sha}. Ask the owner; never move the tag silently.")
    if ci is None or ci[0] != "completed":
        state = "has no CI run on main yet" if ci is None else "is still being tested by CI"
        # The end of that CI run starts this workflow again, unless there is no run to wait for.
        if dry_run or (manual and ci is None):
            return "error", f"The release commit {sha} {state}."
        return "skip", f"The release commit {sha} {state}; {tag} is released when CI passes."
    if ci[1] != "success":
        return "error", (f"CI for the release commit {sha} concluded {ci[1]}. Re-run it if it was a fluke; "
                         "otherwise fix the problem and release the next version.")
    if dry_run:
        return "release", f"Dry run: building {tag} from {sha}. Nothing will be published."
    return "release", f"Releasing {tag} from {sha}" + (" (resuming: the tag exists)." if tag_sha else ".")


def run(*cmd):
    return subprocess.run(cmd, check=True, stdout=subprocess.PIPE, text=True).stdout.strip()


def release_commit(version):
    """The commit on main's first-parent history that changed VERSION to its current value."""
    found = None
    for sha in run("git", "log", "--first-parent", "--format=%H", "--", "VERSION").split():
        if run("git", "show", f"{sha}:VERSION") != version:
            break
        found = sha
    if not found:
        raise SystemExit(f"No commit introduces version {version}")
    return found


def tag_commit(tag):
    """Read the tag from GitHub, peeled if it is annotated."""
    lines = run("git", "ls-remote", "origin", f"refs/tags/{tag}", f"refs/tags/{tag}^{{}}").splitlines()
    return lines[-1].split()[0] if lines else None


def is_published(repo, tag):
    # List instead of asking for one tag: a failed request then never looks like "not released".
    tags = run("gh", "api", f"repos/{repo}/releases?per_page=100", "--paginate",
               "--jq", ".[] | select(.draft | not) | .tag_name").splitlines()
    return tag in tags


def ci_state(repo, sha, branch):
    runs = json.loads(run("gh", "api", f"repos/{repo}/actions/workflows/ci.yml/runs"
                                       f"?head_sha={sha}&event=push&branch={branch}&per_page=1"))["workflow_runs"]
    return (runs[0]["status"], runs[0]["conclusion"]) if runs else None


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--repo", required=True)
    p.add_argument("--branch", default="main")
    p.add_argument("--dry-run", action="store_true")
    p.add_argument("--manual", action="store_true", help="started by hand, not by a CI run")
    args = p.parse_args(argv)

    version = current_version()
    tag = f"v{version}"
    sha = release_commit(version)
    action, message = decide(tag, sha, is_published(args.repo, tag), tag_commit(tag),
                             ci_state(args.repo, sha, args.branch), args.dry_run, args.manual)
    print(f"::{'error' if action == 'error' else 'notice'}::{message}", file=sys.stderr)
    if action == "error":
        return 1
    print(f"release={'true' if action == 'release' else 'false'}\nsha={sha}\nversion={version}\ntag={tag}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
