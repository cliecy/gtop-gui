import Foundation
import os
import Testing
@testable import GTopCore

/// Answers polls from a script of results and records every host it was asked to contact.
private final class FakePoller: HostPolling {
    struct State {
        var results: [String: [HostPollSnapshot?]] = [:]
        var polled: [String] = []
        var closed: [String] = []
        var closedAll = 0
        var gate: CheckedContinuation<Void, Never>?
        var waitsAtGate = false
    }

    let state = OSAllocatedUnfairLock(uncheckedState: State())

    /// Nil stands for a failed connection.
    func enqueue(_ alias: String, _ results: HostPollSnapshot?...) {
        state.withLockUnchecked { $0.results[alias, default: []] += results }
    }

    func pollHost(alias: String, sshConfigPath: String, timeoutSeconds: Double) async throws -> HostPollSnapshot {
        let result = state.withLockUnchecked { s -> HostPollSnapshot? in
            s.polled.append(alias)
            guard let queue = s.results[alias], let next = queue.first else { return nil }
            if queue.count > 1 { s.results[alias]?.removeFirst() }
            return next
        }
        if state.withLockUnchecked({ $0.waitsAtGate }) {
            await withCheckedContinuation { c in state.withLockUnchecked { $0.gate = c } }
        }
        guard let result else { throw SSHClientError.timeout }
        return result
    }

    func probeSlurmNodeLiveGPU(
        loginAlias: String, nodeName: String, jobID: String?, sshConfigPath: String, timeoutSeconds: Double
    ) async throws -> SlurmLiveNodeSnapshot { throw SSHClientError.timeout }

    func closeControlMaster(alias: String, sshConfigPath: String) {
        state.withLockUnchecked { $0.closed.append(alias) }
    }

    func closeAllControlMasters() { state.withLockUnchecked { $0.closedAll += 1 } }

    var polled: [String] { state.withLockUnchecked { $0.polled } }
    var closed: [String] { state.withLockUnchecked { $0.closed } }
}

@MainActor
struct ClusterMonitorStoreTests {
    private let poller = FakePoller()
    private let settingsURL: URL
    private let store: ClusterMonitorStore
    private let alerts = Alerts()

    @MainActor private final class Alerts { var all: [MonitorAlert] = [] }

    init() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gtop-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let config = dir.appendingPathComponent("config")
        try "Host picked\nHost second\nHost never\n".write(to: config, atomically: true, encoding: .utf8)
        settingsURL = dir.appendingPathComponent("settings.json")
        let settingsStore = SettingsStore(fileURL: settingsURL)
        settingsStore.save(AppSettings(sshConfigPath: config.path, manualOverrides: ["picked": .forceEnable]))
        store = ClusterMonitorStore(settingsStore: settingsStore, sshClient: poller, autoStart: false)
        store.onAlert = { [alerts] in alerts.all.append($0) }
    }

    private func free(_ indices: Int...) -> HostPollSnapshot {
        HostPollSnapshot(remoteHostname: nil, gpus: indices.map {
            GPUMetric(
                index: $0, uuid: "\($0)", name: "NVIDIA A100-SXM4-80GB", driverVersion: "1", gpuUtilization: 0,
                memoryUtilization: 0, memoryUsedMiB: 0, memoryTotalMiB: 81_920, temperatureC: nil,
                powerDrawW: nil, powerLimitW: nil, fanSpeedPercent: nil, pstate: nil
            )
        }, latencyMs: 1)
    }

    private func jobs(_ states: [String: SlurmJobState]) -> HostPollSnapshot {
        let jobs = states.map { id, state in
            SlurmJobMetric(
                jobID: id, user: "me", name: id, partition: "p", rawState: "", state: state, elapsedTime: "",
                timeLimit: "", nodeListRaw: "", expandedNodes: [], reason: "", gpuCount: 1
            )
        }
        return HostPollSnapshot(
            remoteHostname: nil, gpus: [],
            slurm: SlurmClusterSnapshot(currentUser: "me", nodes: [], partitions: [], jobs: jobs), latencyMs: 1
        )
    }

    private func refresh(_ times: Int = 1) async {
        for _ in 0..<times { await store.refreshAllNow() }
    }

    @Test("A watch fires exactly once, is saved while waiting and gone afterwards")
    func watchFiresOnce() async {
        poller.enqueue("picked", free(0, 1))
        store.startFreeGPUWatch(FreeGPUWatch(count: 2))
        #expect(SettingsStore(fileURL: settingsURL).load().freeGPUWatch == FreeGPUWatch(count: 2))
        await refresh()
        #expect(alerts.all.isEmpty)
        await refresh(4)
        #expect(alerts.all.count == 1)
        #expect(store.freeGPUHit?.gpuIndices == [0, 1])
        #expect(store.freeGPUWatch == nil)
        #expect(SettingsStore(fileURL: settingsURL).load().freeGPUWatch == nil)
    }

    @Test("Failed connections between good samples restart the count")
    func failureRestartsCount() async {
        poller.enqueue("picked", free(0), nil, free(0), nil, free(0), free(0))
        store.startFreeGPUWatch(FreeGPUWatch())
        await refresh(5)
        #expect(alerts.all.isEmpty)
        await refresh()
        #expect(alerts.all.count == 1)
    }

    @Test("A watch on an unselected host never connects to it")
    func watchNeverConnects() async {
        poller.enqueue("picked", free(0))
        store.startFreeGPUWatch(FreeGPUWatch(hosts: ["never"]))
        await refresh(3)
        #expect(Set(poller.polled) == ["picked"])
        #expect(store.freeGPUWatchHasNoHost)
        #expect(alerts.all.isEmpty)
    }

    @Test("Sleep: old samples don't count, dead connections are closed, and the watch still fires later")
    func wake() async {
        poller.enqueue("picked", free(0))
        store.startFreeGPUWatch(FreeGPUWatch())
        await refresh()
        store.handleWake()
        #expect(poller.state.withLockUnchecked { $0.closedAll } == 1)
        await refresh()
        #expect(alerts.all.isEmpty)
        await refresh()
        #expect(alerts.all.count == 1)
    }

    @Test("Resuming after a pause starts a new count")
    func pause() async {
        poller.enqueue("picked", free(0))
        store.startFreeGPUWatch(FreeGPUWatch())
        await refresh()
        store.togglePause()
        store.togglePause() // resuming also refreshes on its own
        while alerts.all.isEmpty && poller.polled.count < 10 { await refresh() }
        #expect(alerts.all.count == 1)
        #expect(poller.polled.count >= 3, "The sample from before the pause must not count")
    }

    @Test("Job notices are off by default, and a lost connection starts a new baseline")
    func jobNotices() async {
        #expect(!store.settings.notifySlurmJobs)
        poller.enqueue("picked", jobs(["1": .pending]), jobs(["1": .running]), jobs(["1": .running]), jobs([:]), nil, jobs(["2": .pending]), jobs(["2": .running]))
        await refresh(2)
        #expect(alerts.all.isEmpty)
        store.setSlurmJobNotices(true)
        await refresh()
        #expect(alerts.all.isEmpty)
        await refresh()
        #expect(alerts.all.count == 1)
        await refresh(2) // lost connection, then the new baseline
        #expect(alerts.all.count == 1)
        await refresh()
        #expect(alerts.all.count == 2)
    }

    @Test("Demo Mode has its own watch and leaves the saved one alone")
    func demoMode() async {
        let mine = FreeGPUWatch(count: 8)
        store.startFreeGPUWatch(mine)
        store.toggleDemoMode()
        #expect(store.freeGPUWatch == nil)
        store.startFreeGPUWatch(FreeGPUWatch(count: 2, hosts: ["gpu-a100-02"]))
        for _ in 0..<10 where store.freeGPUHit == nil { await refresh() }
        #expect(store.freeGPUHit?.command == "CUDA_VISIBLE_DEVICES=1,3")
        store.toggleDemoMode()
        #expect(store.freeGPUWatch == mine)
        #expect(store.freeGPUHit == nil)
    }

    @Test("Unticking a host that was ticked by hand closes its connection at once")
    func deselectDisconnects() {
        store.setHostSelected("picked", selected: false)
        #expect(store.monitoredHostStates.isEmpty)
        #expect(poller.closed == ["picked"])
    }

    @Test("A poll that finishes after its host was unticked doesn't bring the host back online")
    func deselectDuringPoll() async {
        poller.enqueue("picked", free(0))
        poller.state.withLockUnchecked { $0.waitsAtGate = true }
        let poll = Task { await store.refreshAllNow() }
        while poller.state.withLockUnchecked({ $0.gate == nil }) { await Task.yield() }
        store.setHostSelected("picked", selected: false)
        poller.state.withLockUnchecked { $0.gate }?.resume()
        await poll.value
        #expect(store.hostStates["picked"]?.status == .idle)
        #expect(poller.closed == ["picked", "picked"])
    }

    @Test("The largest GPU count and model menu follow the monitored hosts")
    func capacity() async {
        #expect(store.largestGPUCount(for: FreeGPUWatch()) == nil)
        poller.enqueue("picked", free(0, 1, 2))
        await refresh()
        #expect(store.largestGPUCount(for: FreeGPUWatch()) == 3)
        #expect(store.largestGPUCount(for: FreeGPUWatch(model: "V100")) == nil)
        #expect(store.knownGPUModels == ["A100 80GB"])
    }
}

struct SettingsUpgradeTests {
    @Test("Settings written by 1.1.2 keep every value")
    func upgradeKeepsSettings() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("gtop-\(UUID().uuidString).json")
        try """
        {"autoConnectWhenNoIncludeRules": false, "customGroups": {"box": "Lab"}, "historyLength": 240,
         "idleThreshold": {"maxGPUUtilization": 5, "maxMemoryMiB": 1024, "maxMemoryPercent": 20, "requireNoProcesses": true},
         "manualOverrides": {"box": "forceEnable"}, "refreshIntervalSeconds": 10,
         "rules": [{"action": "include", "assignGroup": "", "field": "alias", "id": "11111111-2222-3333-4444-555555555555",
                    "isEnabled": true, "mode": "glob", "name": "mine", "pattern": "gpu*"}],
         "showMenuBarExtra": false, "sshConfigPath": "/tmp/config", "sshTimeoutSeconds": 15}
        """.write(to: url, atomically: true, encoding: .utf8)
        let settings = SettingsStore(fileURL: url).load()
        #expect(settings.manualOverrides == ["box": .forceEnable])
        #expect(settings.customGroups == ["box": "Lab"])
        #expect(settings.rules.map(\.name) == ["mine"])
        #expect(settings.idleThreshold.requireNoProcesses)
        #expect(settings.refreshIntervalSeconds == 10)
        #expect(settings.sshTimeoutSeconds == 15)
        #expect(settings.historyLength == 240)
        #expect(!settings.showMenuBarExtra)
        #expect(settings.sshConfigPath == "/tmp/config")
        #expect(settings.freeGPUWatch == nil)
        #expect(!settings.notifySlurmJobs)
    }
}
