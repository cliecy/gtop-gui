import Foundation

// MARK: - Free GPU Watch

/// "Tell me when at least `count` GPUs on one host are idle." Finished after it fires once.
public struct FreeGPUWatch: Hashable, Codable, Sendable {
    public var count: Int
    /// SSH aliases the watch is limited to. Empty means every monitored host.
    public var hosts: [String]
    /// GPU model as shown in the app (`GPUMetric.shortName` or a Slurm GPU type). Nil means any.
    public var model: String?

    public init(count: Int = 1, hosts: [String] = [], model: String? = nil) {
        self.count = count
        self.hosts = hosts
        self.model = model
    }

    public func covers(host alias: String) -> Bool {
        hosts.isEmpty || hosts.contains(alias)
    }

    public func matches(model name: String) -> Bool {
        guard let model else { return true }
        let wanted = GPUModelName.words(model)
        let actual = GPUModelName.words(name)
        if wanted.joined() == actual.joined() { return true }
        // Slurm often says just "A100": without a memory size it means every A100.
        let base = actual.filter { !GPUModelName.isVariant($0) }
        return wanted.joined() == base.joined()
    }

    func matchingIdleGPUs(in gpus: [GPUMetric], threshold: IdleThreshold) -> [GPUMetric] {
        gpus.filter { matches(model: $0.shortName) && $0.isIdle(threshold: threshold) }
    }

    /// Schedulable free GPUs of the wanted model on a Slurm node.
    func freeGPUs(on node: SlurmNodeMetric) -> Int {
        guard model != nil else { return node.freeGPUs }
        guard node.gpuBreakdown.count > 1 else {
            return matches(model: node.gpuBreakdown.first?.type ?? node.gpuType) ? node.freeGPUs : 0
        }
        // GPUs in use whose model is unknown could be the wanted ones, so don't count on them.
        let unattributed = max(0, node.allocatedGPUs - node.gpuBreakdown.reduce(0) { $0 + $1.allocated })
        let free = node.gpuBreakdown.filter { matches(model: $0.type) }.reduce(0) { $0 + $1.free }
        return min(node.freeGPUs, max(0, free - unattributed))
    }

    func totalGPUs(on node: SlurmNodeMetric) -> Int {
        guard model != nil else { return node.totalGPUs }
        guard node.gpuBreakdown.count > 1 else {
            return matches(model: node.gpuBreakdown.first?.type ?? node.gpuType) ? node.totalGPUs : 0
        }
        return node.gpuBreakdown.filter { matches(model: $0.type) }.reduce(0) { $0 + $1.total }
    }
}

enum GPUModelName {
    static func words(_ name: String) -> [String] {
        name.uppercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { !["NVIDIA", "TESLA", "GEFORCE"].contains($0) }
    }

    /// Memory size and form factor, e.g. `80GB`, `HBM3`, `SXM4`, `PCIE`.
    static func isVariant(_ word: String) -> Bool {
        if word == "PCIE" || word == "PCI" || word.hasPrefix("SXM") || word.hasPrefix("HBM") { return true }
        return word.hasSuffix("GB") && Int(word.dropLast(2)) != nil
    }
}

/// The host (or Slurm node) that satisfied a watch.
public struct FreeGPUHit: Hashable, Sendable {
    public let hostAlias: String
    /// Set for Slurm compute nodes; `hostAlias` is then the login node.
    public let nodeName: String?
    /// As many GPU numbers as the watch asked for. Empty for Slurm nodes, where Slurm assigns the GPUs.
    public let gpuIndices: [Int]
    public let freeCount: Int
    public let model: String
    /// `CUDA_VISIBLE_DEVICES=…`, or an `srun` command for a Slurm node.
    public let command: String
    public let date: Date

    public var placeName: String { nodeName ?? hostAlias }

    public var headline: String {
        nodeName == nil ? "\(hostAlias) 有 \(freeCount) 张空闲 GPU" : "\(placeName) 有 \(freeCount) 张可调度 GPU"
    }

    public var detail: String {
        if nodeName != nil { return "\(model) · Slurm 集群 \(hostAlias)" }
        let label = freeCount > gpuIndices.count ? "建议使用 GPU" : "GPU"
        return "\(label) \(gpuIndices.map(String.init).joined(separator: ", ")) · \(model)"
    }

    /// Titles of the notification's copy button: for hosts, and for Slurm nodes.
    public static let copyLabels = ["复制 CUDA_VISIBLE_DEVICES", "复制 srun 命令"]

    public var copyLabel: String {
        Self.copyLabels[nodeName == nil ? 0 : 1]
    }
}

// MARK: - Slurm Job Notices

public struct SlurmJobNotice: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case started
        case ended
    }

    public let kind: Kind
    public let hostAlias: String
    /// Never empty. For `.ended` jobs that left the queue this is the last known state.
    public let jobs: [SlurmJobMetric]

    public var title: String {
        let verb = kind == .started ? "已开始运行" : "已结束"
        return jobs.count == 1 ? "作业\(verb)：\(jobs[0].name)" : "\(jobs.count) 个作业\(verb)"
    }

    public var body: String {
        guard jobs.count == 1, let job = jobs.first else {
            let names = jobs.prefix(3).map(\.name).joined(separator: "、")
            return "\(hostAlias) · \(names)\(jobs.count > 3 ? " 等" : "")"
        }
        var parts = [hostAlias, "#\(job.jobID)"]
        switch kind {
        case .started:
            if !job.nodeListRaw.isEmpty { parts.append(job.nodeListRaw) }
            if job.gpuCount > 0 { parts.append("\(job.gpuCount) 张 \(job.gpuType ?? "GPU")") }
        case .ended:
            if job.state.isFinished {
                parts.append(job.rawState)
            } else if job.state.isPending {
                parts.append("离开队列前仍在排队")
            } else if !job.elapsedTime.isEmpty {
                parts.append("已运行 \(job.elapsedTime)")
            }
        }
        return parts.joined(separator: " · ")
    }
}

public enum MonitorAlert: Hashable, Sendable {
    case freeGPU(FreeGPUHit)
    case slurmJobs(SlurmJobNotice)
}

// MARK: - Trackers

/// Decides when a watch fires: the condition must hold in two consecutive good samples of one host.
/// On a Slurm cluster every compute node is its own host. Same rules as gtop-tui's `watch.py`.
struct FreeGPUWatchTracker {
    private static let requiredSamples = 2
    /// Alias -> place ("" for the host itself, else the Slurm node name) -> consecutive samples.
    private var streaks: [String: [String: Int]] = [:]
    private var lastIdle: [String: Set<Int>] = [:]
    private var slurmHosts: Set<String> = []

    mutating func reset() {
        streaks = [:]
        lastIdle = [:]
    }

    /// Also the way to report a failed or stale sample.
    mutating func reset(host alias: String) {
        streaks[alias] = nil
        lastIdle[alias] = nil
    }

    mutating func observe(
        _ sample: HostPollSnapshot,
        host alias: String,
        watch: FreeGPUWatch,
        threshold: IdleThreshold
    ) -> FreeGPUHit? {
        guard watch.covers(host: alias) else { return nil }
        if let slurm = sample.slurm {
            slurmHosts.insert(alias)
            // Some allocations are only visible through squeue.
            guard slurm.jobsComplete else {
                reset(host: alias)
                return nil
            }
        } else if slurmHosts.contains(alias) {
            // Slurm didn't answer: its GPUs may be allocated but still quiet.
            reset(host: alias)
            return nil
        }
        let wanted = max(1, watch.count)
        let previous = streaks[alias] ?? [:]
        var current: [String: Int] = [:]

        let nodes = sample.slurm?.gpuNodes ?? []
        let idle = nodes.isEmpty ? watch.matchingIdleGPUs(in: sample.gpus, threshold: threshold) : []
        if idle.count >= wanted {
            current[""] = (previous[""] ?? 0) + 1
        }
        let freeNodes = nodes
            .map { (node: $0, free: watch.freeGPUs(on: $0)) }
            .filter { $0.free >= wanted }
        for item in freeNodes {
            current[item.node.name] = (previous[item.node.name] ?? 0) + 1
        }
        streaks[alias] = current
        let idleBefore = lastIdle[alias] ?? []
        lastIdle[alias] = Set(idle.map(\.index))

        if (current[""] ?? 0) >= Self.requiredSamples {
            // GPUs that were idle in both samples are the safer pick.
            let ordered = idle.map(\.index).sorted()
            let safe = ordered.filter(idleBefore.contains) + ordered.filter { !idleBefore.contains($0) }
            let indices = safe.prefix(wanted).sorted()
            return FreeGPUHit(
                hostAlias: alias,
                nodeName: nil,
                gpuIndices: indices,
                freeCount: idle.count,
                model: Set(idle.map(\.shortName)).sorted().joined(separator: " + "),
                command: "CUDA_VISIBLE_DEVICES=\(indices.map(String.init).joined(separator: ","))",
                date: sample.timestamp
            )
        }
        let best = freeNodes
            .filter { (current[$0.node.name] ?? 0) >= Self.requiredSamples }
            .max { $0.free < $1.free }
        return best.map { item in
            FreeGPUHit(
                hostAlias: alias,
                nodeName: item.node.name,
                gpuIndices: [],
                freeCount: item.free,
                model: watch.model ?? item.node.gpuType,
                command: item.node.suggestedSrunCommand(gpuCount: wanted),
                date: sample.timestamp
            )
        }
    }
}

/// Compares my jobs between good `squeue` samples. The first sample of a host is only the baseline.
struct SlurmJobTracker {
    private struct Baseline {
        let user: String
        let jobs: [String: SlurmJobMetric]
    }

    private var baselines: [String: Baseline] = [:]

    mutating func reset() { baselines = [:] }
    mutating func reset(host alias: String) { baselines[alias] = nil }

    mutating func observe(_ slurm: SlurmClusterSnapshot, host alias: String) -> [SlurmJobNotice] {
        // Without a complete queue or a user name nothing can be said about my jobs.
        guard slurm.jobsComplete, let user = slurm.currentUser, !user.isEmpty else { return [] }

        let current = Dictionary(
            slurm.myJobs.map { (Self.key($0.jobID), $0) },
            uniquingKeysWith: { $1.state.isRunning ? $1 : $0 }
        )
        let baseline = baselines[alias]
        baselines[alias] = Baseline(user: user, jobs: current)
        guard let baseline, baseline.user == user else { return [] }
        let previous = baseline.jobs

        var started: [SlurmJobMetric] = []
        var ended: [SlurmJobMetric] = []
        for (key, job) in current {
            let before = previous[key]
            if job.state.isFinished {
                if let before, !before.state.isFinished { ended.append(job) }
            } else if job.state.isRunning {
                // A job first seen already running gives no notice.
                if before?.state.isPending == true { started.append(job) }
            }
        }
        let liveArrays = Set(current.keys.compactMap(Self.arrayID))
        for (key, job) in previous
        where current[key] == nil && !job.state.isFinished && !liveArrays.contains(key) {
            ended.append(job)
        }

        func notice(_ kind: SlurmJobNotice.Kind, _ jobs: [SlurmJobMetric]) -> SlurmJobNotice? {
            guard !jobs.isEmpty else { return nil }
            let sorted = jobs.sorted { $0.jobID.localizedStandardCompare($1.jobID) == .orderedAscending }
            return SlurmJobNotice(kind: kind, hostAlias: alias, jobs: sorted)
        }
        return [notice(.started, started), notice(.ended, ended)].compactMap { $0 }
    }

    /// The pending rest of a job array is listed as `123_[4-9]`, and the range shrinks over time.
    private static func key(_ jobID: String) -> String {
        jobID.range(of: "_[").map { String(jobID[..<$0.lowerBound]) } ?? jobID
    }

    private static func arrayID(_ key: String) -> String? {
        key.firstIndex(of: "_").map { String(key[..<$0]) }
    }
}

// MARK: - Delivery

/// Holds notices back until the user has answered the macOS permission prompt. macOS drops anything
/// sent earlier, and a first watch often finishes while the prompt is still open.
public struct AlertOutbox: Sendable {
    public enum Permission: Sendable {
        case undecided
        case allowed
        case denied
    }

    /// Enough for a prompt nobody answered for a while, without a flood once it is allowed.
    static let capacity = 10

    private var permission = Permission.undecided
    private var held: [MonitorAlert] = []

    public init() {}

    /// Returns the notices to send now. Empty when this one has to wait.
    public mutating func submit(_ alert: MonitorAlert) -> [MonitorAlert] {
        // After a refusal macOS drops notices itself, unless the user has allowed them in the meantime.
        guard permission == .undecided else { return [alert] }
        held = (held + [alert]).suffix(Self.capacity)
        return []
    }

    /// Returns the held notices if they may be sent now. A refusal discards them.
    public mutating func update(_ permission: Permission) -> [MonitorAlert] {
        self.permission = permission
        guard permission != .undecided else { return [] }
        defer { held = [] }
        return permission == .allowed ? held : []
    }
}
