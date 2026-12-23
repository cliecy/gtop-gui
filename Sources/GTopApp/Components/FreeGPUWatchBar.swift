import GTopCore
import SwiftUI

/// One line on the Idle GPUs page: set up a watch, see that it is waiting, or read its result.
struct FreeGPUWatchBar: View {
    @Bindable var store: ClusterMonitorStore
    let notifications: NotificationService

    @State private var draft = FreeGPUWatch()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let hit = store.freeGPUHit {
                FreeGPUHitRow(store: store, hit: hit)
            } else if let watch = store.freeGPUWatch {
                FreeGPUWatchRow(store: store, watch: watch)
            } else {
                setupRow
            }
            if notifications.isBlocked, store.freeGPUWatch != nil {
                NotificationsBlockedRow(
                    text: "GTop 的系统通知未开启，结果只会显示在这里和菜单栏里。",
                    notifications: notifications
                )
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.08)))
    }

    private var maxCount: Int {
        store.largestGPUCount(for: draft) ?? 8
    }

    /// The draft limited to what still exists: hosts can be deselected and GPUs differ per host.
    private var effectiveDraft: FreeGPUWatch {
        var watch = draft
        watch.count = min(watch.count, maxCount)
        return watch
    }

    private var setupRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "bell")
                .foregroundStyle(.secondary)

            Stepper(
                value: Binding(get: { effectiveDraft.count }, set: { draft.count = $0 }),
                in: 1...max(1, maxCount)
            ) {
                Text("等到单台主机有 \(effectiveDraft.count) 张空闲 GPU")
                    .monospacedDigit()
            }
            .fixedSize()

            Menu {
                Button("任意主机") { draft.hosts = [] }
                Divider()
                ForEach(store.monitoredHostStates) { host in
                    let alias = host.config.alias
                    Toggle(alias, isOn: Binding(
                        get: { draft.hosts.contains(alias) },
                        set: { on in
                            draft.hosts.removeAll { $0 == alias }
                            if on { draft.hosts.append(alias) }
                        }
                    ))
                }
            } label: {
                Text(draft.hostsLabel)
            }
            .frame(maxWidth: 170)

            Menu {
                Button("任意型号") { draft.model = nil }
                Divider()
                ForEach(store.knownGPUModels, id: \.self) { model in
                    Button(model) { draft.model = model }
                }
            } label: {
                Text(draft.model ?? "任意型号")
            }
            .frame(maxWidth: 150)

            Spacer(minLength: 0)

            Button("通知我") {
                store.startFreeGPUWatch(effectiveDraft)
                notifications.requestPermission()
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.monitoredHostStates.isEmpty)
        }
        .font(.caption)
        .controlSize(.small)
        .onChange(of: store.monitoredHostStates.map(\.config.alias)) { _, aliases in
            draft.hosts.removeAll { !aliases.contains($0) }
        }
    }
}

extension FreeGPUWatch {
    var hostsLabel: String {
        switch hosts.count {
        case 0: return "任意主机"
        case 1: return hosts[0]
        default: return "\(hosts.count) 台主机"
        }
    }

    var summary: String {
        (["\(count) 张空闲 GPU", hostsLabel] + [model].compactMap { $0 }).joined(separator: " · ")
    }
}

/// Shared by the Idle GPUs page and the menu bar popover.
struct FreeGPUWatchRow: View {
    let store: ClusterMonitorStore
    let watch: FreeGPUWatch

    private var problem: String? {
        if store.isPaused { return "监控已暂停，恢复后继续等待" }
        if store.freeGPUWatchHasNoHost { return "所选主机都未在监控，不会自动连接" }
        return nil
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "bell.badge")
                .foregroundStyle(problem == nil ? Color.accentColor : .orange)
            VStack(alignment: .leading, spacing: 1) {
                Text("正在等 \(watch.summary)")
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let problem {
                    Text(problem)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 4)
            Button("取消") { store.cancelFreeGPUWatch() }
                .controlSize(.small)
        }
        .font(.caption)
    }
}

struct FreeGPUHitRow: View {
    let store: ClusterMonitorStore
    let hit: FreeGPUHit

    @State private var copied = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 1) {
                Text(hit.headline)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                Text("\(hit.detail) · \(hit.date.formatted(date: .omitted, time: .shortened))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button(copied ? "已复制" : "复制命令") {
                SystemActions.copyToClipboard(hit.command)
                copied = true
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .help(hit.command)
            Button {
                store.dismissFreeGPUHit()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("关闭")
        }
        .font(.caption)
    }
}

struct NotificationsBlockedRow: View {
    let text: String
    let notifications: NotificationService

    var body: some View {
        HStack(spacing: 8) {
            Label(text, systemImage: "bell.slash")
                .foregroundStyle(.orange)
            Button("打开通知设置") { notifications.openSystemSettings() }
                .buttonStyle(.link)
        }
        .font(.caption)
    }
}
