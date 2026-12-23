import AppKit
import GTopCore
import Observation
@preconcurrency import UserNotifications

/// Shows free GPU and Slurm job notices as macOS notifications.
@MainActor
@Observable
final class NotificationService: NSObject {
    /// The user refused notifications, or macOS doesn't let this copy of the app send any.
    private(set) var isBlocked = false

    @ObservationIgnored private var outbox = AlertOutbox()
    /// macOS has answered a request. Still undecided after that means it doesn't let this app ask.
    @ObservationIgnored private var hasRequested = false

    @ObservationIgnored var onOpen: (@MainActor (SidebarDestination) -> Void)?

    private nonisolated static let commandKey = "command"
    private nonisolated static let slurmJobsKey = "slurmJobs"
    private nonisolated static let copyAction = "copy"

    /// `swift run` has no app bundle, and UserNotifications crashes without one.
    private static let isAvailable = Bundle.main.bundleURL.pathExtension == "app"

    /// Must run before the app finishes launching, so a click on an old notification still arrives.
    func start() {
        guard Self.isAvailable else {
            isBlocked = true
            return
        }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories(Set(FreeGPUHit.copyLabels.map { label in
            UNNotificationCategory(
                identifier: label,
                actions: [UNNotificationAction(identifier: Self.copyAction, title: label)],
                intentIdentifiers: []
            )
        }))
        refreshPermission()
    }

    /// Asks macOS for permission the first time, i.e. when the user turns on a watch or the job notices.
    func requestPermission() {
        guard Self.isAvailable else { return }
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            hasRequested = true
            refreshPermission()
        }
    }

    /// Never prompts. The user may have changed the permission in System Settings.
    func refreshPermission() {
        guard Self.isAvailable else { return }
        Task {
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            isBlocked = status == .denied || (hasRequested && status == .notDetermined)
            let permission: AlertOutbox.Permission = switch status {
            case .notDetermined: .undecided
            case .denied: .denied
            default: .allowed
            }
            outbox.update(permission).forEach(send)
        }
    }

    func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
            NSWorkspace.shared.open(url)
        }
    }

    func show(_ alert: MonitorAlert) {
        guard Self.isAvailable else { return }
        let ready = outbox.submit(alert)
        ready.forEach(send)
        if ready.isEmpty {
            // The user may have allowed notifications in System Settings since the last check.
            refreshPermission()
        }
    }

    private func send(_ alert: MonitorAlert) {
        let content = UNMutableNotificationContent()
        content.sound = .default
        switch alert {
        case .freeGPU(let hit):
            content.title = hit.headline
            content.body = hit.detail
            content.categoryIdentifier = hit.copyLabel
            content.userInfo = [Self.commandKey: hit.command]
        case .slurmJobs(let notice):
            content.title = notice.title
            content.body = notice.body
            content.userInfo = [Self.slurmJobsKey: true]
        }
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        )
    }
}

extension NotificationService: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let info = response.notification.request.content.userInfo
        let command = info[Self.commandKey] as? String
        let destination: SidebarDestination = info[Self.slurmJobsKey] == nil ? .idleGPUs : .slurmJobs
        let isCopy = response.actionIdentifier == Self.copyAction
        await MainActor.run {
            if isCopy, let command {
                SystemActions.copyToClipboard(command)
            } else {
                onOpen?(destination)
            }
        }
    }
}
