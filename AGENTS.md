# Maintaining GTop

Rules for agents that maintain this repository. GTop (`GTop.app`) is a native macOS SwiftUI app that reads `~/.ssh/config`, connects to the selected hosts over the system `ssh` (with `ControlMaster`), and shows their `nvidia-smi` and Slurm state. The user-facing docs are in [README.md](README.md), in Simplified Chinese.

The owner's standing instructions are:

- When people raise something in an issue or PR, look at it: merge what should be merged, ask the owner about anything uncertain, and reply where a reply is due.
- Release a small version as soon as merged changes are worth one. Don't hold changes back for a long time.
- Always write the changes up properly when you release.

## Never do these

- Never rewrite the history of `main` or force-push it. Never force-push a branch someone else owns.
- Never change [LICENSE](LICENSE).
- Never delete, rename, transfer or archive the repository, and never change whether it is public or private.
- Never launch the GTop app on the owner's machine (`open dist/GTop.app`, `swift run GTop`, or the binary itself). It reads the owner's real `~/.ssh/config` and its saved selection, and it opens SSH connections and runs `nvidia-smi`, `scontrol`, `sinfo`, `squeue` and `srun` on real servers and clusters. Leave UI checks to the owner and say so in the PR.
- Never install, replace or delete anything in `/Applications`, and never quit an app the owner is running, including GTop.
- Never read, edit or copy the owner's `~/.ssh/config`, SSH keys or GTop settings. Tests must use fixtures in `Tests/`.
- Never delete, move or re-point an existing tag or GitHub release without the owner's agreement.
- Never edit `.github/` or the release scripts (`scripts/build-app.sh`, `scripts/build-dmg.sh`, `scripts/check-dmg-version.sh`, `scripts/prepare_release.py`, `scripts/release_check.py`, `scripts/pr_gate.py`, `scripts/pr_report.py`) as part of an unrelated change. Bumping `VERSION` in a release PR is the only routine edit.
- Never push a `v*` tag or create, publish or edit a release by hand. The Release workflow does it (see "Releases", also for the one exception).
- Never put personal information in commits, PRs, issues, release notes or docs: names, email addresses, local paths, machine names, hostnames from anyone's SSH config, internal addresses or cluster names.

## Project layout

| Path | What it is |
| --- | --- |
| `Package.swift` | SwiftPM manifest. Swift tools 6.0, macOS 14+. No external dependencies. |
| `Sources/GTopCore/` | Library with all logic: SSH config parsing (`SSHConfigParser`), filter rules (`FilterRuleEngine`), the `ssh` subprocess wrapper (`SSHClient`), `nvidia-smi` and Slurm parsers, models, settings, demo data, the rules for free GPU watches and Slurm job notices (`MonitorAlerts`) and the polling store (`ClusterMonitorStore`). |
| `Sources/GTopApp/` | SwiftUI app target (product `GTop`): window views, components, menu bar (`StatusBarController`), macOS notifications (`NotificationService`), theme. |
| `Tests/GTopCoreTests/` | Swift Testing (`import Testing`) tests for `GTopCore` only. The app target has no tests. Store tests use a fake `HostPolling`, never a real `SSHClient`. |
| `Tests/data/` | Sanitized probe output, shared with gtop-tui's `tests/data`. |
| `Tests/test_release_tools.py` | Python tests for the release and review scripts. |
| `VERSION` | The current version (`X.Y.Z`), the single source for local builds. |
| `scripts/build-app.sh` | Builds the release binary and assembles `dist/GTop.app`. It writes `Info.plist` inline with the version from its first argument (or `VERSION`), generates the icon and ad-hoc signs the bundle. |
| `scripts/build-dmg.sh` | Runs `build-app.sh` with the same version, then packs `dist/GTop-<version>.dmg` with an `/Applications` alias. The version is its first argument (`1.2.0` or `v1.2.0`), else `VERSION`. |
| `scripts/check-dmg-version.sh` | Mounts a DMG read-only and fails unless the app's `CFBundleShortVersionString` equals the expected version and `CFBundleVersion` equals the build number derived from it. |
| `scripts/generate-icon.swift` | Draws `AppIcon.icns`. Called by `build-app.sh`. |
| `scripts/prepare_release.py` | Bumps `VERSION`, moves the CHANGELOG entries and prints release notes. Commands: `pending`, `version`, `prepare`, `notes`. |
| `scripts/release_check.py` | Decides whether the Release workflow should release now. |
| `scripts/pr_gate.py`, `scripts/pr_report.py` | The rules and the comment of the "Merge checks" job. |
| `scripts/test.sh` | Runs the tests and works around a Command Line Tools-only setup (see below). |
| `.github/workflows/ci.yml` | On every push to `main` and every pull request: `build-and-test` (`swift build`, `swift test`, builds and version-checks an ad-hoc signed DMG, on macOS) and `release-tools` (the Python tests, on Linux). |
| `.github/workflows/pr-review.yml` | `Merge checks` on every pull request, see "Issues and pull requests". |
| `.github/workflows/release.yml` | Publishes a release after CI passes on `main`, see "Releases". |
| `.github/import-macos-key.sh`, `.github/macos-signing.md` | The pinned signing identity. |
| `.github/MAINTAINERS` | GitHub logins whose PRs are not external. |
| `dist/`, `.build/` | Build output, gitignored. |

## Build, test and lint

Run these from the repository root. All of them were run on macOS 27 with Xcode (Swift 6.4) and passed.

```sh
swift build                          # debug build of GTopCore + GTop, about 15 s clean
./scripts/test.sh                    # 50 tests in 10 suites; same as `swift test` when Xcode is set up
swift test                           # what CI runs
python3 -B -m unittest discover -s Tests   # release and review scripts, under a second
./scripts/build-app.sh               # release build -> dist/GTop.app (ad-hoc signed), version from VERSION
./scripts/build-dmg.sh               # -> dist/GTop-<VERSION>.dmg; also rebuilds dist/GTop.app
./scripts/build-dmg.sh 9.9.9         # same with an explicit version -> dist/GTop-9.9.9.dmg
./scripts/check-dmg-version.sh dist/GTop-9.9.9.dmg 9.9.9   # mounts read-only, checks the app version
```

Notes:

- `scripts/test.sh` and `scripts/build-app.sh` pick the toolchain themselves. With a working Xcode they use it. Otherwise, if the Command Line Tools have the MacOSX26.5 SDK, they set `SDKROOT` to it and build with `--build-system native` (and, for tests, load the CLT `Testing` framework and macro plugin by hand). If `swift test` fails on a machine without Xcode, use `./scripts/test.sh`.
- Versions must be digits only, `X.Y` or `X.Y.Z` (a leading `v` is stripped). Anything else, such as `main` or `1.2.0-beta`, makes `build-app.sh` fail.
- `GTOP_SWIFT_FLAGS` adds extra flags to the `swift build` call in `build-app.sh`.
- `hdiutil` prints deprecation warnings on macOS 27. They are harmless.
- Building the DMG locally only checks that packaging works. Don't open the app (see above). Delete `dist/` afterwards if you like; it is gitignored.
- The tests cover the parsers, the filter rules, watches and job notices, the store, settings upgrades and `SSHClient` subprocess handling (one test runs a real subprocess with a timeout, about 1.3 s, and one runs the probe script with stand-ins for the Slurm commands). They don't touch the network or any real SSH config.
- **Lint:** there is no linter or formatter configured (no SwiftLint, no swift-format config) and CI doesn't lint. Keep the existing style of the file you edit and make sure `swift build` adds no new warnings.

Every PR needs `swift build` and `./scripts/test.sh` (or `swift test`) to pass locally, and CI must be green. Changes to the Python scripts or the workflows need the Python tests and [actionlint](https://github.com/rhysd/actionlint) to pass. Changes to `scripts/build-app.sh`, `scripts/build-dmg.sh` or `Package.swift` also need `./scripts/build-dmg.sh 9.9.9 && ./scripts/check-dmg-version.sh dist/GTop-9.9.9.dmg 9.9.9` to pass. Add or update tests in `Tests/GTopCoreTests/` for any change to `GTopCore` parsing or rules.

## Releases

### Version numbers

The version is written in these places, and all of them must agree:

1. **[VERSION](VERSION)** at the repository root, always `X.Y.Z`. `build-dmg.sh` names the DMG `GTop-X.Y.Z.dmg` after it and `build-app.sh` writes it into `CFBundleShortVersionString` (the version the app reports in Finder and About) and the derived build number into `CFBundleVersion`.
2. **[CHANGELOG.md](CHANGELOG.md)**: the version heading, in both parts.
3. **The git tag** `vX.Y.Z`, created by the Release workflow.

`scripts/prepare_release.py prepare` updates the first two together.

Nothing in the scripts is hardcoded anymore; don't add a version number to them.

`CFBundleVersion` is a plain integer computed from the version: `major*10000 + minor*100 + patch` (`1.1.2` → `10102`, `1.2.0` → `10200`, `2.0` → `20000`). Releases up to v1.1.1 shipped `1` and `2`, and macOS compares `CFBundleVersion` numerically per dot-separated part. A dotted value like `1.1.2` would sort below `2`, so with an old and a new copy on the same Mac (for example a mounted DMG and an installed app) the system could treat the old one as newer. Keep it an integer:

- Minor and patch must stay at most 99. `build-app.sh` refuses anything larger. Go to the next minor or major instead.
- Never change the formula in a way that produces a smaller number than an earlier release. `scripts/check-dmg-version.sh` uses the same formula, so change both together, with the owner's agreement.

`README.md` mentions feature versions in prose (for example "v1.1 新增"). Add such a note only for a new headline feature.

Find every place with `git grep -n "<old version>" -- ':!CHANGELOG.md'`.

### Semver

- Bug fixes, and CI or packaging fixes that users would notice: **patch** (`1.1.1` → `1.1.2`).
- New user-facing features: **minor** (`1.1.x` → `1.2.0`).
- A **major** release, or anything that breaks existing settings, filter rules or minimum macOS version, needs the owner's decision first.
- Changes that only touch CI, docs or tests don't need a release on their own. Ship them with the next real one.

### When to release

Release a small version as soon as merged changes are worth one: a fix users will notice, or a feature. Don't batch them for weeks. A release needs green CI on `main`.

### How to release

Merging the release PR publishes the release. Nobody tags or edits notes by hand.

1. **Open the release PR** from a branch named exactly `release/vX.Y.Z` in this repository, based on the latest `origin/main`:
   ```sh
   python3 scripts/prepare_release.py pending               # how many lines users would notice are waiting
   python3 scripts/prepare_release.py prepare --bump patch  # or minor, major; prints the new version
   python3 scripts/prepare_release.py notes X.Y.Z           # read the notes that will be published
   ```
   `prepare` bumps `VERSION` and moves both `Unreleased` / `未发布` sections under `X.Y.Z - YYYY-MM-DD`. If the notes read badly, fix the CHANGELOG lines. Commit only `VERSION` and `CHANGELOG.md`, title the PR `Release X.Y.Z`, and squash-merge it once CI and Merge checks are green. Merge the next release PR only after this version is published: only the current `VERSION` is ever released.
2. **After the merge**, CI runs on `main`. When it passes, the [Release workflow](.github/workflows/release.yml):
   - `check`: finds the commit that introduced the current `VERSION` and stops if that version already has a published GitHub release or if CI has not passed for that commit. PRs merged after the release PR wait for the next release.
   - `build`: builds the app from that commit with the packaging scripts from `main`, signs it with the pinned identity, checks the version in the DMG and writes the notes.
   - `publish`: creates a draft release, uploads the DMG, downloads it again and compares it, then publishes it as Latest, which creates the tag. If a step fails, nothing is public.
   - `homebrew`: opens a PR that updates `Casks/gtop-gui.rb` in cliecy/homebrew-tap. If `TAP_TOKEN` is missing or refused, it only warns and prints the version and SHA-256 to set by hand.
3. **Check the result:** `gh run list --workflow Release --limit 3`, then `gh release view vX.Y.Z`. It has one asset, `GTop-X.Y.Z.dmg`, and is `Latest`. Merge the tap PR.

**Retry.** Every later passing CI run on `main` retries a release that failed. To retry at once, use Actions → Release → Run workflow, or `gh workflow run Release`. A leftover draft is replaced. If CI failed on the release commit itself, re-run that CI run; if the code is at fault, fix it and release the next version. If the tag exists without a published release, it is reused only when it points at the release commit; otherwise the run fails and the owner decides.

If GitHub refuses to create the tag because workflow files changed on `main` after the release commit ("Resource not accessible by integration"), the owner tags the commit named in the `check` job (`git tag vX.Y.Z <sha> && git push origin vX.Y.Z`) and retries. Tags do not start any workflow.

**Dry run.** `gh workflow run Release -f dry_run=true` builds, signs and checks the current version, even if it is already released, and keeps the DMG, its SHA-256 and the notes in the `GTop-release` artifact. It makes no tag, release or Homebrew change. Do this after changing the workflow, signing or the packaging scripts.

The jobs that sign or publish run in the GitHub environment `release`, which only `main` can use. They need the secrets `MACOS_RELEASE_P12` and `MACOS_RELEASE_PASSWORD` ([details](.github/macos-signing.md)) and, for Homebrew, the optional `TAP_TOKEN` (contents and pull requests on cliecy/homebrew-tap).

### Release notes

`scripts/prepare_release.py notes` builds the notes from that version's CHANGELOG sections, in **Simplified Chinese first, then English** (the README and UI are Chinese), in this format:

```markdown
## 更新内容
- CHANGELOG 中该版本的条目，不含「内部」小节。

## 升级注意事项
- GTop 使用固定自签证书，没有公证。首次打开新版本时，可能需要在「系统设置 → 隐私与安全性」里点「仍要打开」。
- CHANGELOG 中「升级注意事项」小节的条目（如果有）。

---

## What's changed
- That version's CHANGELOG entries, without the Internal ones.

## Upgrade notes
- GTop is self-signed and not notarized. On first launch of a new version macOS may require **Open Anyway** under System Settings → Privacy & Security.
- The entries under "Upgrade notes" in the CHANGELOG, if any.

**Full Changelog**: https://github.com/cliecy/gtop-gui/compare/vPREV...vX.Y.Z
```

So write the CHANGELOG lines for users: one bullet per change they can notice, saying what changed for them rather than how the code changed. Put changed defaults, settings, filter rules or minimum macOS version under `### Upgrade notes` / `### 升级注意事项`. If a release has only Internal entries, the notes say that the app itself did not change.

### CHANGELOG

[CHANGELOG.md](CHANGELOG.md) has an English part and a Simplified Chinese part. Each starts with an `Unreleased` section (`未发布` in the Chinese part).

- Every merged PR that users would notice adds one line to both sections, in the PR itself. If an external PR lacks it, ask the author to add it.
- CI-, test- or docs-only PRs may add a line under an `Internal` / `内部` sub-heading, or skip it.
- Both parts must say the same. The release notes are built from them.

## Issues and pull requests

Check open items regularly:

```sh
gh issue list --state open
gh pr list --state open
gh pr checks <number>
gh pr diff <number>
```

Reply in the language the person wrote in.

Triage:

- **Merge** an external PR that meets the bar below. Squash-merge it (`gh pr merge <number> --squash`) and make sure it has its CHANGELOG line.
- **Ask the owner** (through the coordinator, or in the issue) and wait before acting on: feature requests that change scope or defaults; anything touching security, SSH handling, signing, notarization, licensing, or the release workflow; and anything you are not sure about.
- **Reply** to questions, duplicates (link the original) and reports that need more information. Ask for the macOS version, the GTop version, the steps, and whether the problem also happens in demo mode (演示模式). Ask for sanitized `nvidia-smi`, `scontrol show node -o`, `sinfo` or `squeue` output when a parser is involved, and remind people to remove hostnames, user names and IP addresses. Never ask for anyone's SSH config or keys.
- Close an issue only when the fix is released or the reporter confirms.
- Fix small, clear bugs yourself in a PR, with a test in `Tests/GTopCoreTests/` that reproduces the bug where possible.

An external PR can be merged when all of these hold:

- CI is green.
- The change is clear, focused and within the project's scope: a macOS app that monitors GPUs on SSH hosts and Slurm clusters.
- It doesn't touch `LICENSE`. It touches `VERSION`, `.github/`, or the signing, release and review scripts (`PROTECTED` in `scripts/pr_gate.py`) only if the owner approved that.
- It doesn't bundle unrelated changes, build output (`dist/`, `.build/`, `.dmg`), Xcode project files or local settings.
- It contains no personal information (see above), including in test fixtures.
- It doesn't run new remote commands on users' servers without a clear reason. New commands GTop sends over SSH need the owner's agreement.

If a PR meets everything except a small fix, ask the author to make it. Don't push to their branch without asking.

### Merge checks

The [PR checks workflow](.github/workflows/pr-review.yml) runs `scripts/pr_gate.py` from `main` on every PR: the rules above that can be read from file names and CHANGELOG lines. It uses no secrets and never runs scripts from the PR. It sets one label (`ready-to-merge`, `needs-changes`, `needs-owner` or `blocked`) and updates one comment, and its **Merge checks** job fails unless the result is `ready-to-merge`. Fork PRs get a read-only token, so they may have no label or comment, but the job result still counts. PRs by people who are not in [.github/MAINTAINERS](.github/MAINTAINERS) are external.

Two labels adjust the result, and adding or removing either re-runs the job:

- `owner-approved` accepts a `needs-owner` result. Only the owner decides that; an agent never adds it on its own. New commits remove it.
- `no-changelog` records that users cannot notice the change, for example a refactor. It skips only the CHANGELOG rule.

`ready-to-merge` covers only these rules. CI and a code review are still needed.

## Known problems

Tell the owner about these rather than fixing them silently. Fixes that touch the release process need the owner's agreement.

- **The v1.1.1 DMG reports 1.1.0.** The published `v1.1.1` DMG contains an app whose `Info.plist` says `1.1.0` (build `2`), because the version used to be hardcoded in `build-app.sh`. Builds now take the version from `VERSION` and check it, so this can't recur, but the existing asset is unchanged. The `v1.1.1` tag is also older than the commit that added `VERSION`, which only matters for dry runs of 1.1.1.
- **`v1.1.0` has a tag but no GitHub release**, and the initial version has no tag.
