# Changelog

All notable changes to GTop. The English part comes first, the Simplified Chinese part (简体中文) follows. Versions follow [Semantic Versioning](https://semver.org/). See [AGENTS.md](AGENTS.md) for how entries are added and released.

## Unreleased

## 2.0.0 - 2026-12-23

This is a major version because of the size of the update. Nothing breaks: hosts, rules and settings are kept, and upgrading needs no action.

- Wait for a free GPU: on the Idle GPUs page, choose how many GPUs you need on one host, optionally limit it to certain hosts or a GPU model, and click 通知我 (Notify me). GTop sends one macOS notification with the host and GPU numbers, and a button that copies `CUDA_VISIBLE_DEVICES=...`. For Slurm it counts schedulable free GPUs per node and copies an `srun` command. Only hosts you already monitor are watched.
- Slurm job notices: GTop can notify you when one of your jobs starts or ends. Turn it on in the settings under 系统集成 (System integration). It is off by default.
- GTop keeps monitoring in the menu bar after you close the main window. Before, closing the window quit the app.
- After the Mac wakes from sleep, GTop reconnects to your hosts right away instead of waiting on dead SSH connections.
- Slurm clusters that track GPUs only through `Gres=` no longer show GPUs in use as free.
- When a connection breaks halfway through a refresh, the host now shows an error instead of partial data that looks normal.
- Slurm nodes that don't respond (`idle*` in `sinfo`) no longer count as free.
- When a cluster refuses a live `nvidia-smi` on a compute node, the message now gives the real reason (such as `pam_slurm_adopt`) instead of "Connection closed".
- Deselecting a host now closes its SSH connection at once. Before, it could stay open for up to 90 seconds. Quitting GTop closes all connections as well.
- The idle threshold sliders keep their labels in a narrow window.

### Upgrade notes

- Closing the main window no longer quits GTop while its menu bar icon is shown, or while a watch or job notices are on. To stop it, choose 退出 (Quit) in the menu bar or press ⌘Q.
- macOS asks for permission to send notifications the first time you start a watch or turn on job notices. Notices that come up before you answer are shown as soon as you allow them.

## 1.1.2 - 2026-12-22

Monitoring features and settings are the same as in 1.1.1.

- Finder and About now show the correct GTop version. The app in the 1.1.1 DMG showed 1.1.0.
- From this version on, every release is signed with the same self-signed certificate, which helps macOS recognize updates as the same app.

### Upgrade notes

- The signature differs from earlier versions, so macOS may ask again for permissions you had already granted.

### Internal

- Merging a "Release X.Y.Z" pull request now publishes the release: GitHub Actions builds, signs and tags it and writes the notes from this changelog.
- Every pull request is checked against the merge rules in AGENTS.md ("Merge checks").
- Added maintenance guide (AGENTS.md) and this changelog.
- The app version in builds and DMGs now comes from the release tag (or the new `VERSION` file), and the release workflow fails if the app inside the DMG reports a different version.

## 1.1.1 - 2026-11-27

No changes to the app itself.

- Each release now ships a downloadable `GTop-<version>.dmg` on the GitHub release page. Open it and drag GTop into Applications.
- The project is now released under the MIT License.

### Upgrade notes

- The app inside the 1.1.1 DMG still reports version 1.1.0 in Finder and About. It is the same app as 1.1.0.
- GTop is ad-hoc signed and not notarized. On first launch macOS may require **Open Anyway** under System Settings → Privacy & Security.

### Internal

- GitHub Actions now builds and tests every push to `main` and every pull request, and publishes the DMG for `v*` tags.
- Fixed `scripts/build-app.sh` failing under `set -u` when no extra build flags are set.

## 1.1.0 - 2026-11-23

Tag only; there is no GitHub release for this version.

- Slurm cluster support: GTop recognises Slurm login nodes in `~/.ssh/config`, even without local GPUs, and collects partitions, compute-node GPUs and the job queue in one SSH round trip.
- Partition and node dashboard: total, allocated and schedulable idle GPUs per partition and GPU model, CPU and memory load, and DRAIN reasons. Slurm GPUs also appear in Cluster Overview and Idle GPUs.
- Job queue view for all clusters or one cluster, with per-user GPU ranking, pending reasons, and your own jobs highlighted.
- Live `nvidia-smi` drill-down on any Slurm compute node or running job, in its own window (via `srun --jobid=<id> --overlap`, falling back to SSH to the node). Probing stops when the window closes.
- One-click copy of `srun` interactive allocation commands for idle nodes, and of `scontrol`, `srun --overlap` and `scancel` commands.

## 1.0.0 - 2026-11-23

Initial version (untagged): live `nvidia-smi` monitoring of hosts from `~/.ssh/config` over `ssh` `ControlMaster`, filter rules and groups, cluster overview, host detail charts, idle GPU finder, cluster-wide process list, menu bar status item, and demo mode.

---

# 更新日志（简体中文）

## 未发布

## 2.0.0 - 2026-12-23

主版本号升级是因为这次更新较大，没有不兼容的改动：主机、规则和设置都会保留，升级后无需任何操作。

- 等空闲 GPU：在「空闲 GPU」页选择单台主机上需要几张卡，可再限定主机或 GPU 型号，然后点「通知我」。满足条件时 GTop 会发一次系统通知，写明主机和 GPU 编号，并可一键复制 `CUDA_VISIBLE_DEVICES=...`。Slurm 按单个节点的可调度空闲卡计算，复制的是 `srun` 命令。只看你已选中监控的主机。
- Slurm 作业通知：「我的作业」开始运行或结束时可以通知你。在设置的「系统集成」中打开，默认关闭。
- 关闭主窗口后，GTop 会继续在菜单栏监控。以前关闭窗口就会退出 App。
- Mac 从睡眠中唤醒后，GTop 会马上重新连接主机，不再卡在失效的 SSH 连接上。
- 只通过 `Gres=` 记录 GPU 的 Slurm 集群，不再把使用中的 GPU 显示为空闲。
- 采集中途断开时，主机会显示异常，不再把不完整的数据当作正常结果。
- 没有响应的 Slurm 节点（`sinfo` 中的 `idle*`）不再算作空闲。
- 集群拒绝在计算节点上实时运行 `nvidia-smi` 时，提示会给出真正的原因（例如 `pam_slurm_adopt`），而不是「Connection closed」。
- 取消勾选主机后会立即断开它的 SSH 连接，以前最多可能保留 90 秒。退出 GTop 时也会断开所有连接。
- 窗口较窄时，空闲阈值滑块的文字标签不再消失。

### 升级注意事项

- 显示菜单栏图标时，或者正在等空闲 GPU、开启了作业通知时，关闭主窗口不再退出 GTop。要退出，请点菜单栏里的「退出」或按 ⌘Q。
- 第一次点「通知我」或打开作业通知时，macOS 会请求发送通知的权限。在你回答之前产生的通知，会在允许后马上显示。

## 1.1.2 - 2026-12-22

监控功能和设置与 1.1.1 相同。

- Finder 和「关于」现在会显示正确的 GTop 版本号。1.1.1 DMG 里的 App 显示的是 1.1.0。
- 从这个版本起，每次发版都使用同一个自签证书签名，有助于 macOS 把后续更新识别为同一个 App。

### 升级注意事项

- 签名与旧版本不同，macOS 可能会再次请求你之前已经授予的权限。

### 内部

- 合并「Release X.Y.Z」PR 后会自动发版：GitHub Actions 负责构建、签名、打标签，并用本文件生成发布说明。
- 每个 PR 都会按 AGENTS.md 的合并规则自动检查（「Merge checks」）。
- 构建和 DMG 中的 App 版本号改为取自发版 tag（或新增的 `VERSION` 文件），若 DMG 内 App 的版本与 tag 不一致，发版 workflow 会失败。

## 1.1.1 - 2026-11-27

App 本身没有改动。

- 每个版本的 GitHub Release 页面都会附带可下载的 `GTop-<版本号>.dmg`，打开后把 GTop 拖进「应用程序」即可。
- 项目改用 MIT 许可证发布。

### 升级注意事项

- 1.1.1 DMG 里的 App 在 Finder 和「关于」中显示的版本仍是 1.1.0，它和 1.1.0 是同一个 App。
- GTop 只做了 ad-hoc 签名，没有公证。首次打开时，可能需要在「系统设置 → 隐私与安全性」里点「仍要打开」。

### 内部

- GitHub Actions 会对 `main` 的每次推送和每个 PR 进行构建与测试，并在推送 `v*` 标签时发布 DMG。
- 修复 `scripts/build-app.sh` 在没有额外编译参数时因 `set -u` 报错的问题。

## 1.1.0 - 2026-11-23

只有标签，没有对应的 GitHub Release。

- Slurm 集群支持：自动识别 `~/.ssh/config` 中的 Slurm 登录节点（即使登录节点没有本地 GPU），一次 SSH 往返采集分区、计算节点 GPU 和作业队列。
- 分区与节点看板：按分区和 GPU 型号显示总卡数、已分配卡数和可调度空闲卡数，以及 CPU/内存负载和 DRAIN 原因；Slurm GPU 也会汇入「集群总览」和「空闲 GPU」。
- 作业队列视图：支持全部集群或单个集群，按用户占卡排行、显示排队原因，并高亮「我的作业」。
- 在任意 Slurm 计算节点或运行中的作业上打开独立的实时 `nvidia-smi` 窗口（优先 `srun --jobid=<id> --overlap`，回退为 SSH 到计算节点），关闭窗口即停止探测。
- 一键复制空闲节点的 `srun` 交互申请命令，以及 `scontrol`、`srun --overlap`、`scancel` 命令。

## 1.0.0 - 2026-11-23

首个版本（无标签）：通过 `ssh` `ControlMaster` 实时监控 `~/.ssh/config` 中主机的 `nvidia-smi`，支持过滤规则与分组、集群总览、主机详情图表、空闲 GPU 发现、集群进程汇总、菜单栏状态和演示模式。
