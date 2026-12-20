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
- Never edit `.github/workflows/` or the release scripts (`scripts/build-app.sh`, `scripts/build-dmg.sh`, `scripts/check-dmg-version.sh`) as part of an unrelated change. Bumping `VERSION` in a release PR is the only routine edit.
- Never put personal information in commits, PRs, issues, release notes or docs: names, email addresses, local paths, machine names, hostnames from anyone's SSH config, internal addresses or cluster names.

## Project layout

| Path | What it is |
| --- | --- |
| `Package.swift` | SwiftPM manifest. Swift tools 6.0, macOS 14+. No external dependencies. |
| `Sources/GTopCore/` | Library with all logic: SSH config parsing (`SSHConfigParser`), filter rules (`FilterRuleEngine`), the `ssh` subprocess wrapper (`SSHClient`), `nvidia-smi` and Slurm parsers, models, settings, demo data and the polling store (`ClusterMonitorStore`). |
| `Sources/GTopApp/` | SwiftUI app target (product `GTop`): window views, components, menu bar (`StatusBarController`), theme. |
| `Tests/GTopCoreTests/` | Swift Testing (`import Testing`) tests for `GTopCore` only. The app target has no tests. |
| `VERSION` | The current version (`X.Y.Z`), the single source for local builds. |
| `scripts/build-app.sh` | Builds the release binary and assembles `dist/GTop.app`. It writes `Info.plist` inline with the version from its first argument (or `VERSION`), generates the icon and ad-hoc signs the bundle. |
| `scripts/build-dmg.sh` | Runs `build-app.sh` with the same version, then packs `dist/GTop-<version>.dmg` with an `/Applications` alias. The version is its first argument (`1.2.0` or `v1.2.0`), else `VERSION`. |
| `scripts/check-dmg-version.sh` | Mounts a DMG read-only and fails unless the app's `CFBundleShortVersionString` equals the expected version and `CFBundleVersion` equals the build number derived from it. |
| `scripts/generate-icon.swift` | Draws `AppIcon.icns`. Called by `build-app.sh`. |
| `scripts/test.sh` | Runs the tests and works around a Command Line Tools-only setup (see below). |
| `.github/workflows/ci.yml` | `swift build` and `swift test` on `macos-latest`, on pushes to `main` and on every pull request. |
| `.github/workflows/release.yml` | Builds and version-checks the DMG on pushes to `main`, on `v*` tags, and on PRs that touch `VERSION`, the release scripts or this workflow; on tags it also publishes a GitHub release. |
| `dist/`, `.build/` | Build output, gitignored. |

## Build, test and lint

Run these from the repository root. All of them were run on macOS 27 with Xcode (Swift 6.4) and passed.

```sh
swift build                          # debug build of GTopCore + GTop, about 15 s clean
./scripts/test.sh                    # 14 tests in 5 suites; same as `swift test` when Xcode is set up
swift test                           # what CI runs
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
- The tests cover the parsers, the filter rules and `SSHClient` subprocess handling (one test runs a real subprocess with a timeout, about 1.3 s). They don't touch the network or any real SSH config.
- **Lint:** there is no linter or formatter configured (no SwiftLint, no swift-format config) and CI doesn't lint. Keep the existing style of the file you edit and make sure `swift build` adds no new warnings.

Every PR needs `swift build` and `./scripts/test.sh` (or `swift test`) to pass locally, and CI must be green. Changes to `scripts/build-app.sh`, `scripts/build-dmg.sh` or `Package.swift` also need `./scripts/build-dmg.sh 9.9.9 && ./scripts/check-dmg-version.sh dist/GTop-9.9.9.dmg 9.9.9` to pass. Add or update tests in `Tests/GTopCoreTests/` for any change to `GTopCore` parsing or rules.

## Releases

### Version numbers

The version is written in these places, and all of them must agree:

1. **The git tag** `vX.Y.Z`. On a tag, the release workflow passes `X.Y.Z` to `build-dmg.sh`, which names the DMG `GTop-X.Y.Z.dmg` and has `build-app.sh` write `X.Y.Z` into `CFBundleShortVersionString` (the version the app reports in Finder and About) and the derived build number into `CFBundleVersion`.
2. **[VERSION](VERSION)** at the repository root. Local builds and `main` builds use it when no version is passed. The release workflow fails a tag whose version differs from this file, so bump it before tagging.
3. **[CHANGELOG.md](CHANGELOG.md)**: the version heading.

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

Releases are driven by tags. `.github/workflows/release.yml` runs on every push to `main`, on every `v*` tag, and on PRs that touch `VERSION`, the release scripts or the workflow. Each run works out the version (the tag without `v` on tags, and fails if that differs from `VERSION`; otherwise `VERSION`), runs `./scripts/build-dmg.sh <version>`, runs `./scripts/check-dmg-version.sh` on the result and fails if the app's version differs, and uploads the DMG as the `GTop-dmg` workflow artifact. On a tag it also runs `softprops/action-gh-release`, which creates the GitHub release for that tag, attaches `GTop-X.Y.Z.dmg`, and fills the body with GitHub's generated notes. With no PRs between tags, the generated notes are only a "Full Changelog" link, so you must replace them.

1. **Release PR.** Branch from the latest `origin/main` (for example `release/vX.Y.Z`). In it:
   - set `VERSION` to `X.Y.Z` (this also triggers the release workflow on the PR, which builds and checks `GTop-X.Y.Z.dmg`);
   - in `CHANGELOG.md`, rename both `Unreleased` / `未发布` sections to `X.Y.Z - YYYY-MM-DD` and add new empty ones above them;
   - run `swift build`, `./scripts/test.sh`, `./scripts/build-dmg.sh` and `./scripts/check-dmg-version.sh dist/GTop-X.Y.Z.dmg X.Y.Z`.
   Merge it once CI is green.
2. **Tag** the merge commit on `main` and push only that tag:
   ```sh
   git fetch origin && git tag vX.Y.Z origin/main && git push origin vX.Y.Z
   ```
3. **Watch the run:** `gh run list --workflow Release --branch vX.Y.Z --limit 1`, then `gh run watch <run-id> --exit-status`.
4. **Write the notes** (see below) into a file and replace the generated body:
   ```sh
   gh release edit vX.Y.Z --title "vX.Y.Z" --notes-file notes.md
   ```
5. **Check the result:**
   - `gh release view vX.Y.Z --json name,isDraft,isPrerelease,assets --jq '{name,isDraft,isPrerelease,assets:[.assets[].name]}'` shows exactly one asset `GTop-X.Y.Z.dmg`, not a draft or prerelease.
   - `gh release list --limit 3` shows `vX.Y.Z` as `Latest`.
   - The workflow already checked the app version in the DMG it built. To double-check the published file, download it into a new empty temp directory and run the same check (it mounts read-only and never opens or copies the app):
     ```sh
     D=$(mktemp -d)
     gh release download vX.Y.Z -p 'GTop-X.Y.Z.dmg' -D "$D"
     ./scripts/check-dmg-version.sh "$D/GTop-X.Y.Z.dmg" X.Y.Z
     rm -rf "$D"
     ```
   - The release page shows the notes you wrote.

If a tag run fails (for example because `VERSION` wasn't bumped), no release is published. Fix the cause in a PR. Ask the owner before deleting and re-pushing a tag that is already public.

### Release notes

The existing GitHub releases only have generated "Full Changelog" links, so there is no language convention yet. Write every release note in **Simplified Chinese first, then English** (the README and UI are Chinese), with the same content in both:

```markdown
## 更新内容
- 每条一个用户能感觉到的改动：对用户来说变了什么，而不是代码怎么改的。

## 升级注意事项
- GTop 只做了 ad-hoc 签名，没有公证。首次打开新版本时，可能需要在「系统设置 → 隐私与安全性」里点「仍要打开」。
- 默认值、设置项、过滤规则或最低 macOS 版本的变化。没有就写「无」。

---

## What's changed
- One bullet per change a user can notice, saying what changed for them.

## Upgrade notes
- GTop is ad-hoc signed and not notarized. On first launch of a new version macOS may require **Open Anyway** under System Settings → Privacy & Security.
- Changed defaults, settings, filter rules or minimum macOS version. Write "None" if there are none.

**Full Changelog**: https://github.com/cliecy/gtop-gui/compare/vPREV...vX.Y.Z
```

Build the "What's changed" bullets from the `Unreleased` section of CHANGELOG.md, not from commit messages. If a release changes nothing in the app itself (CI or packaging only), say so plainly. For `vPREV` use the previous release tag.

### CHANGELOG

[CHANGELOG.md](CHANGELOG.md) has an English part and a Simplified Chinese part. Each starts with an `Unreleased` section (`未发布` in the Chinese part).

- Every merged PR that users would notice adds one line to both sections, in the PR itself. If an external PR lacks it, add it when you merge, or in a follow-up PR.
- CI-, test- or docs-only PRs may add a line under an `Internal` / `内部` sub-heading, or skip it.
- When releasing, the release notes come from the `Unreleased` section, which is then renamed to the version (step 1 above).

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
- It doesn't touch `LICENSE`, `VERSION`, `.github/workflows/`, `scripts/build-app.sh`, `scripts/build-dmg.sh`, `scripts/check-dmg-version.sh` or anything else in the release process.
- It doesn't bundle unrelated changes, build output (`dist/`, `.build/`, `.dmg`), Xcode project files or local settings.
- It contains no personal information (see above), including in test fixtures.
- It doesn't run new remote commands on users' servers without a clear reason. New commands GTop sends over SSH need the owner's agreement.

If a PR meets everything except a small fix, ask the author to make it. Don't push to their branch without asking.

## Known problems

Tell the owner about these rather than fixing them silently. Fixes that touch the release process need the owner's agreement.

- **The v1.1.1 DMG reports 1.1.0.** The published `v1.1.1` DMG contains an app whose `Info.plist` says `1.1.0` (build `2`), because the version used to be hardcoded in `build-app.sh`. Builds now take the version from the tag, so this can't recur, but the existing asset is unchanged.
- **`v1.1.0` has a tag but no GitHub release**, and the initial version has no tag.
- **Release notes are generated** (`generate_release_notes: true`), so every release must be edited by hand (step 4).
- The release workflow also builds a DMG on every push to `main`, named after `VERSION` (for example `GTop-1.1.1.dmg`). It is only a workflow artifact and is not published.
