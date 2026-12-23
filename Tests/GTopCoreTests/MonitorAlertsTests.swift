import Foundation
import Testing
@testable import GTopCore

private func gpu(_ index: Int, idle: Bool = true, name: String = "NVIDIA A100-SXM4-80GB") -> GPUMetric {
    GPUMetric(
        index: index, uuid: "GPU-\(index)", name: name, driverVersion: "1",
        gpuUtilization: idle ? 0 : 95, memoryUtilization: 0,
        memoryUsedMiB: idle ? 4 : 60_000, memoryTotalMiB: 81_920,
        temperatureC: 30, powerDrawW: 50, powerLimitW: 400, fanSpeedPercent: nil, pstate: "P0"
    )
}

private func job(_ id: String, _ rawState: String, user: String = "me") -> SlurmJobMetric {
    let state: SlurmJobState = switch rawState {
    case "RUNNING": .running
    case "PENDING": .pending
    case "COMPLETING": .completing
    default: .other(rawState)
    }
    return SlurmJobMetric(
        jobID: id, user: user, name: "job-\(id)", partition: "gpu", rawState: rawState, state: state,
        elapsedTime: "01:00", timeLimit: "1:00:00", nodeListRaw: "node01", expandedNodes: ["node01"],
        reason: "", gpuCount: 1
    )
}

private func node(
    _ name: String, total: Int = 8, allocated: Int,
    state: SlurmNodeStateCategory = .mixed, types: [SlurmGPUTypeCount] = []
) -> SlurmNodeMetric {
    SlurmNodeMetric(
        name: name, partitions: ["gpu"], rawState: "MIXED", stateCategory: state, gpuType: "A100",
        totalGPUs: total, allocatedGPUs: allocated, gpuBreakdown: types
    )
}

private func queue(
    _ jobs: [SlurmJobMetric], user: String? = "me", complete: Bool = true,
    nodes: [SlurmNodeMetric] = []
) -> SlurmClusterSnapshot {
    SlurmClusterSnapshot(
        currentUser: user, nodes: nodes, partitions: [], jobs: jobs,
        jobsComplete: complete
    )
}

private func sample(
    _ gpus: [GPUMetric] = [], slurm: SlurmClusterSnapshot? = nil
) -> HostPollSnapshot {
    HostPollSnapshot(remoteHostname: nil, gpus: gpus, slurm: slurm, latencyMs: 1)
}

struct FreeGPUWatchTests {
    private let threshold = IdleThreshold()

    @Test("Fires on the second consecutive good sample and names the idle GPUs")
    func firesAfterTwoSamples() throws {
        var tracker = FreeGPUWatchTracker()
        let watch = FreeGPUWatch(count: 2)
        let free = sample([gpu(0, idle: false), gpu(1), gpu(3)])
        #expect(tracker.observe(free, host: "a", watch: watch, threshold: threshold) == nil)
        // Another host's sample doesn't count for this one.
        #expect(tracker.observe(free, host: "b", watch: watch, threshold: threshold) == nil)
        let second = tracker.observe(free, host: "a", watch: watch, threshold: threshold)
        let hit = try #require(second)
        #expect(hit.hostAlias == "a")
        #expect(hit.gpuIndices == [1, 3])
        #expect(hit.command == "CUDA_VISIBLE_DEVICES=1,3")
    }

    @Test("Busy and failed samples start the count again")
    func interruptedStreaks() {
        let watch = FreeGPUWatch(count: 1)
        let free = sample([gpu(0)])
        for interruption in [sample([gpu(0, idle: false)]), sample([]), nil] {
            var tracker = FreeGPUWatchTracker()
            #expect(tracker.observe(free, host: "a", watch: watch, threshold: threshold) == nil)
            if let interruption {
                #expect(tracker.observe(interruption, host: "a", watch: watch, threshold: threshold) == nil)
            } else {
                tracker.reset(host: "a")
            }
            #expect(tracker.observe(free, host: "a", watch: watch, threshold: threshold) == nil)
            #expect(tracker.observe(free, host: "a", watch: watch, threshold: threshold) != nil)
        }
    }

    @Test("Uses the app's own idle rule")
    func usesIdleThreshold() {
        let desktop = GPUMetric(
            index: 0, uuid: "u", name: "NVIDIA GeForce RTX 4090", driverVersion: "1", gpuUtilization: 2,
            memoryUtilization: 0, memoryUsedMiB: 300, memoryTotalMiB: 24_564, temperatureC: nil, powerDrawW: nil,
            powerLimitW: nil, fanSpeedPercent: nil, pstate: nil,
            processes: [GPUProcess(gpuUUID: "u", gpuIndex: 0, pid: 1, type: .graphics, user: "x",
                                   processName: "Xorg", commandLine: "Xorg", usedMemoryMiB: 280)]
        )
        for (rule, fires) in [(IdleThreshold(), true), (IdleThreshold(requireNoProcesses: true), false)] {
            var tracker = FreeGPUWatchTracker()
            _ = tracker.observe(sample([desktop]), host: "a", watch: FreeGPUWatch(), threshold: rule)
            let hit = tracker.observe(sample([desktop]), host: "a", watch: FreeGPUWatch(), threshold: rule)
            #expect((hit != nil) == fires)
        }
    }

    @Test("Host and model limits")
    func limits() {
        var tracker = FreeGPUWatchTracker()
        let watch = FreeGPUWatch(count: 1, hosts: ["b"], model: "RTX 4090")
        let a100 = sample([gpu(0)])
        let rtx = sample([gpu(0), gpu(1, name: "NVIDIA GeForce RTX 4090")])
        for _ in 0..<3 {
            #expect(tracker.observe(rtx, host: "a", watch: watch, threshold: threshold) == nil)
            #expect(tracker.observe(a100, host: "b", watch: watch, threshold: threshold) == nil)
        }
        _ = tracker.observe(rtx, host: "b", watch: watch, threshold: threshold)
        #expect(tracker.observe(rtx, host: "b", watch: watch, threshold: threshold)?.gpuIndices == [1])
    }

    @Test("Model names: a bare model covers every memory size, similar names stay apart", arguments: [
        ("A100", "A100 80GB", true), ("A100", "A100", true), ("A100 80GB", "A100 80GB", true),
        ("H100", "H100 80GB HBM3", true), ("RTX 4090", "RTX4090", true),
        ("A100 80GB", "A100 40GB", false), ("A100 80GB", "A100", false), ("A10", "A100 80GB", false),
        ("RTX 3080", "RTX 3080 Ti", false), ("L4", "L40S", false)
    ])
    func modelNames(wanted: String, actual: String, matches: Bool) {
        #expect(FreeGPUWatch(model: wanted).matches(model: actual) == matches)
    }

    @Test("Slurm: counts schedulable GPUs per node, never a draining node or the cluster total")
    func slurmNodes() throws {
        var tracker = FreeGPUWatchTracker()
        let watch = FreeGPUWatch(count: 4)
        let spread = sample(slurm: queue([], nodes: [
            node("n1", allocated: 5), node("n2", allocated: 5), node("n3", allocated: 0, state: .draining)
        ]))
        for _ in 0..<3 {
            #expect(tracker.observe(spread, host: "login", watch: watch, threshold: threshold) == nil)
        }
        let free = sample(slurm: queue([], nodes: [node("n1", allocated: 5), node("n2", allocated: 2)]))
        #expect(tracker.observe(free, host: "login", watch: watch, threshold: threshold) == nil)
        let second = tracker.observe(free, host: "login", watch: watch, threshold: threshold)
        let hit = try #require(second)
        #expect(hit.nodeName == "n2")
        #expect(hit.freeCount == 6)
        #expect(hit.gpuIndices.isEmpty)
        #expect(hit.command == "srun -p gpu -w n2 --gres=gpu:4 --pty bash")
    }

    @Test("Slurm: two samples of different nodes are not two samples of one host")
    func slurmNodesDontShareStreaks() {
        var tracker = FreeGPUWatchTracker()
        let watch = FreeGPUWatch(count: 4)
        for name in ["n1", "n2", "n1"] {
            let slurm = queue([], nodes: [node("n1", allocated: name == "n1" ? 0 : 8), node("n2", allocated: name == "n2" ? 0 : 8)])
            #expect(tracker.observe(sample(slurm: slurm), host: "login", watch: watch, threshold: threshold) == nil)
        }
    }

    @Test("Slurm: a sample whose squeue failed, or without any Slurm answer, breaks the streak")
    func slurmFailures() {
        let good = sample(slurm: queue([], nodes: [node("n1", allocated: 0)]))
        let failures = [
            sample(slurm: queue([], complete: false, nodes: [node("n1", allocated: 0)])),
            sample([gpu(0)])
        ]
        for failure in failures {
            var tracker = FreeGPUWatchTracker()
            for step in [good, failure, failure, good] {
                #expect(tracker.observe(step, host: "login", watch: FreeGPUWatch(), threshold: threshold) == nil)
            }
            #expect(tracker.observe(good, host: "login", watch: FreeGPUWatch(), threshold: threshold) != nil)
        }
    }

    @Test("Names as many GPUs as asked for, those idle in both samples first")
    func picksSteadyGPUs() throws {
        var tracker = FreeGPUWatchTracker()
        let watch = FreeGPUWatch(count: 2)
        _ = tracker.observe(sample([gpu(0, idle: false), gpu(1), gpu(2), gpu(3)]), host: "a", watch: watch, threshold: threshold)
        let second = tracker.observe(sample([gpu(0), gpu(1, idle: false), gpu(2), gpu(3)]), host: "a", watch: watch, threshold: threshold)
        let hit = try #require(second)
        #expect(hit.freeCount == 3)
        #expect(hit.command == "CUDA_VISIBLE_DEVICES=2,3")
        #expect(hit.detail.hasPrefix("建议使用 GPU 2, 3"))
    }

    @Test("Slurm: on a node with several models only the wanted one counts")
    func mixedModels() {
        let types = [SlurmGPUTypeCount(type: "A100", total: 4, allocated: 4), SlurmGPUTypeCount(type: "V100", total: 4, allocated: 0)]
        let known = node("n", allocated: 4, types: types)
        #expect(FreeGPUWatch(model: "A100").freeGPUs(on: known) == 0)
        #expect(FreeGPUWatch(model: "V100").freeGPUs(on: known) == 4)
        // Two more are in use, but Slurm doesn't say which model.
        #expect(FreeGPUWatch(model: "V100").freeGPUs(on: node("n", allocated: 6, types: types)) == 2)
    }
}

struct AlertOutboxTests {
    private func alert(_ id: Int) -> MonitorAlert {
        .slurmJobs(SlurmJobNotice(kind: .ended, hostAlias: "hpc", jobs: [job("\(id)", "RUNNING")]))
    }

    @Test("A notice raised while the permission prompt is open is sent once, after the user allows it")
    func allowedLater() {
        var outbox = AlertOutbox()
        #expect(outbox.submit(alert(1)).isEmpty)
        #expect(outbox.update(.undecided).isEmpty)
        #expect(outbox.submit(alert(2)).isEmpty)
        #expect(outbox.update(.allowed) == [alert(1), alert(2)])
        #expect(outbox.update(.allowed).isEmpty)
        #expect(outbox.submit(alert(3)) == [alert(3)])
    }

    @Test("A refusal discards held notices, so allowing them much later doesn't bring them back")
    func refused() {
        var outbox = AlertOutbox()
        #expect(outbox.submit(alert(1)).isEmpty)
        #expect(outbox.update(.denied).isEmpty)
        #expect(outbox.update(.allowed).isEmpty)
    }

    @Test("Only the newest notices are held while nobody answers the prompt")
    func capacity() {
        var outbox = AlertOutbox()
        for id in 1...(AlertOutbox.capacity + 2) { #expect(outbox.submit(alert(id)).isEmpty) }
        #expect(outbox.update(.allowed) == (3...(AlertOutbox.capacity + 2)).map(alert))
    }
}

struct SlurmJobNoticeTests {
    private func kinds(_ notices: [SlurmJobNotice]) -> [String] {
        notices.flatMap { n in n.jobs.map { "\(n.kind == .started ? "+" : "-")\($0.jobID)" } }
    }

    @Test("Start and end are reported once, the first sample never")
    func startAndEnd() {
        var tracker = SlurmJobTracker()
        #expect(tracker.observe(queue([job("1", "PENDING"), job("2", "RUNNING")]), host: "a").isEmpty)
        #expect(kinds(tracker.observe(queue([job("1", "RUNNING"), job("2", "RUNNING")]), host: "a")) == ["+1"])
        #expect(kinds(tracker.observe(queue([job("1", "RUNNING"), job("2", "COMPLETING")]), host: "a")).isEmpty)
        #expect(kinds(tracker.observe(queue([job("1", "FAILED")]), host: "a")) == ["-1", "-2"])
        #expect(tracker.observe(queue([]), host: "a").isEmpty)
    }

    @Test("Other people's jobs are ignored")
    func onlyMine() {
        var tracker = SlurmJobTracker()
        _ = tracker.observe(queue([job("1", "PENDING", user: "other")]), host: "a")
        #expect(tracker.observe(queue([job("1", "RUNNING", user: "other")]), host: "a").isEmpty)
        #expect(tracker.observe(queue([]), host: "a").isEmpty)
    }

    @Test("A failed squeue or missing user name is skipped, and the next good sample is compared again")
    func failedQueue() {
        var tracker = SlurmJobTracker()
        _ = tracker.observe(queue([job("1", "RUNNING"), job("2", "RUNNING")]), host: "a")
        #expect(tracker.observe(queue([], complete: false), host: "a").isEmpty)
        #expect(tracker.observe(queue([], user: nil), host: "a").isEmpty)
        #expect(kinds(tracker.observe(queue([job("1", "RUNNING")]), host: "a")) == ["-2"])
    }

    @Test("After a reconnect the first sample is a new baseline")
    func reconnect() {
        var tracker = SlurmJobTracker()
        _ = tracker.observe(queue([job("1", "RUNNING")]), host: "a")
        tracker.reset(host: "a")
        #expect(tracker.observe(queue([]), host: "a").isEmpty)
    }

    @Test("Job arrays: a shrinking pending range is not an ended job")
    func jobArrays() {
        var tracker = SlurmJobTracker()
        _ = tracker.observe(queue([job("7_[0-2]", "PENDING")]), host: "a")
        #expect(kinds(tracker.observe(queue([job("7_0", "RUNNING"), job("7_[1-2]", "PENDING")]), host: "a")).isEmpty) // first seen running
        #expect(kinds(tracker.observe(queue([job("7_1", "RUNNING"), job("7_2", "RUNNING")]), host: "a")) == ["-7_0"])
        #expect(kinds(tracker.observe(queue([]), host: "a")) == ["-7_1", "-7_2"])
    }

    @Test("Several jobs in one sample become one notice")
    func grouped() {
        let notice = SlurmJobNotice(kind: .ended, hostAlias: "hpc", jobs: (1...4).map { job("\($0)", "RUNNING") })
        #expect(notice.title == "4 个作业已结束")
        #expect(notice.body == "hpc · job-1、job-2、job-3 等")
    }
}
