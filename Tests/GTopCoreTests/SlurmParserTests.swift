import Foundation
import Testing
@testable import GTopCore

struct SlurmParserTests {
    private let parser = NvidiaSMIParser()

    @Test("Parses Slurm login node without local nvidia-smi, including partitions, scontrol nodes, GRES/TRES, and V2 jobs")
    func fullSlurmClusterParsing() throws {
        let output = """
        __GTOP_META__
        login01.hpc.edu
        __GTOP_USER__
        cliecy
        __GTOP_SLURM_PRESENT__
        __GTOP_SLURM_PARTITIONS__
        gpu*|up|7-00:00:00
        a100|up|3-00:00:00
        __GTOP_SLURM_NODES__
        NodeName=gpu-01 Arch=x86_64 CoresPerSocket=64 CPUAlloc=64 CPUTot=128 CPULoad=31.50 Gres=gpu:nvidia_h100:8(S:0-1) CfgTRES=cpu=128,mem=1024G,gres/gpu=8,gres/gpu:nvidia_h100=8 AllocTRES=cpu=64,mem=512G,gres/gpu=4,gres/gpu:nvidia_h100=4 RealMemory=1024000 AllocMem=512000 State=MIXED Partitions=gpu
        NodeName=gpu-02 CPUAlloc=0 CPUTot=128 CPULoad=0.05 Gres=gpu:a100:8 CfgTRES=cpu=128,mem=512G,gres/gpu=8,gres/gpu:a100=8 AllocTRES= RealMemory=512000 AllocMem=0 State=IDLE Partitions=gpu,a100
        NodeName=gpu-03 CPUAlloc=0 CPUTot=128 CPULoad=0.01 Gres=gpu:a100:8 CfgTRES=cpu=128,mem=512G,gres/gpu=8,gres/gpu:a100=8 AllocTRES= RealMemory=512000 AllocMem=0 State=IDLE+DRAIN Reason=ECC GPU error [root@2026-11-22] Partitions=a100
        __GTOP_SLURM_JOBS_V2__
        10023|cliecy|gpu|RUNNING|02:15:30|2-00:00:00|gpu-01|None|cpu=64,mem=512G,gres/gpu=4,gres/gpu:nvidia_h100=4|gres/gpu:nvidia_h100:4|N/A|1|64|train|pipe|name
        10024|alice|a100|PENDING|0:00|1-00:00:00||(Resources)|N/A|gres/gpu:a100:8|N/A|2|128|big-run
        __GTOP_END__
        """

        let result = try parser.parse(output: output)
        #expect(result.remoteHostname == "login01.hpc.edu")
        #expect(result.remoteUsername == "cliecy")
        #expect(result.gpus.isEmpty)

        let slurm = try #require(result.slurm)
        #expect(slurm.currentUser == "cliecy")
        #expect(slurm.nodes.count == 3)
        #expect(slurm.totalGPUs == 24)
        #expect(slurm.allocatedGPUs == 4)
        // gpu-01 has 4 free, gpu-02 has 8 free, gpu-03 is DRAIN so 0 schedulable free GPUs => 12 total free
        #expect(slurm.freeGPUs == 12)

        let node1 = try #require(slurm.nodes.first(where: { $0.name == "gpu-01" }))
        #expect(node1.gpuType == "H100")
        #expect(node1.allocatedGPUs == 4)
        #expect(node1.freeGPUs == 4)
        #expect(node1.stateCategory == .mixed)
        #expect(node1.suggestedSrunCommand() == "srun -p gpu -w gpu-01 --gres=gpu:1 --pty bash")

        let node3 = try #require(slurm.nodes.first(where: { $0.name == "gpu-03" }))
        #expect(node3.stateCategory == .draining)
        #expect(node3.freeGPUs == 0)
        #expect(node3.reason == "ECC GPU error [root@2026-11-22]")

        #expect(slurm.jobs.count == 2)
        let myJob = slurm.jobs[0]
        #expect(myJob.jobID == "10023")
        #expect(myJob.isOwnedBy("cliecy"))
        #expect(myJob.gpuCount == 4)
        #expect(myJob.gpuType == "H100")
        #expect(myJob.name == "train|pipe|name") // Pipe inside job name preserved!

        let pendingJob = slurm.jobs[1]
        #expect(pendingJob.state == .pending)
        #expect(pendingJob.gpuCount == 16) // 8 per node * 2 nodes
        #expect(pendingJob.reason == "(Resources)")

        let gpuPart = try #require(slurm.partitions.first(where: { $0.name == "gpu" }))
        #expect(gpuPart.isDefault)
        #expect(gpuPart.totalGPUs == 16)
        #expect(gpuPart.freeGPUs == 12)
    }

    @Test("Expands compressed Slurm node ranges accurately with zero-padding")
    func slurmNodeListExpansion() {
        #expect(
            SlurmParser.expandNodeList("gpu-[01-03,05],h100-09")
                == ["gpu-01", "gpu-02", "gpu-03", "gpu-05", "h100-09"]
        )
        #expect(
            SlurmParser.expandNodeList("node[1-2]-gpu[01-02]")
                == ["node1-gpu01", "node1-gpu02", "node2-gpu01", "node2-gpu02"]
        )
        #expect(SlurmParser.expandNodeList("(Resources)").isEmpty)
        #expect(SlurmParser.expandNodeList("").isEmpty)
    }

    @Test("Falls back cleanly to sinfo + squeue V1 when scontrol and V2 are unavailable")
    func sinfoAndV1Fallback() throws {
        let output = """
        __GTOP_META__
        old-slurm-login
        __GTOP_USER__
        researcher
        __GTOP_SLURM_PRESENT__
        __GTOP_SLURM_PARTITIONS__
        gpu*|up|infinite
        __GTOP_SLURM_NODES__
        __GTOP_SLURM_SINFO__
        node01|gpu*|mix|gpu:v100:4|16/16/0/32|256000|8.4
        node02|gpu*|idle|gpu:v100:4|0/32/0/32|256000|0.1
        __GTOP_SLURM_JOBS_V2__
        __GTOP_SLURM_JOBS_V1__
        501|researcher|gpu|RUNNING|00:45:10|1-00:00:00|node01|None|gres/gpu:v100:2|1|16|eval-job
        __GTOP_END__
        """

        let result = try parser.parse(output: output)
        let slurm = try #require(result.slurm)
        #expect(slurm.nodes.count == 2)
        #expect(slurm.totalGPUs == 8)
        #expect(slurm.allocatedGPUs == 2)
        #expect(slurm.freeGPUs == 6)
        #expect(slurm.myJobs.count == 1)
    }

    /// Same file as gtop-tui's tests/data, so both versions are checked against the same cluster.
    @Test("Gres-only cluster: allocated GPUs come from the running jobs when TRES has none")
    func gresOnlyCluster() throws {
        let slurm = try #require(try parser.parse(output: fixture("slurm_scontrol_no_gres_tres.txt")).slurm)
        let node01 = try #require(slurm.nodes.first { $0.name == "hpc-node01" })
        #expect(node01.totalGPUs == 2)
        #expect(node01.allocatedGPUs == 2)
        #expect(node01.freeGPUs == 0)
        #expect(node01.gpuBreakdown.map(\.free) == [0])
        let node05 = try #require(slurm.nodes.first { $0.name == "hpc-node05" })
        #expect(node05.allocatedGPUs == 8)
        #expect(node05.stateCategory == .draining)
        #expect(node05.freeGPUs == 0)
        #expect(slurm.totalGPUs == 10)
        #expect(slurm.allocatedGPUs == 10)
        #expect(slurm.freeGPUs == 0)
        #expect(slurm.allocationsKnown)
    }

    @Test("Gres-only cluster with a failed squeue: free GPUs are marked as unknown")
    func gresOnlyWithoutQueue() throws {
        let text = try fixture("slurm_scontrol_no_gres_tres.txt")
        let head = text.components(separatedBy: "__GTOP_SLURM_JOBS_V2__")[0]
        let failed = head + "__GTOP_SLURM_JOBS_V2__\n__GTOP_SLURM_JOBS_V1__\n__GTOP_SLURM_JOBS_FAILED__\n__GTOP_END__\n"
        let slurm = try #require(try parser.parse(output: failed).slurm)
        #expect(!slurm.jobsComplete)
        #expect(!slurm.allocationsKnown)
    }

    @Test("Output cut off before the end marker is incomplete")
    func cutOffOutput() throws {
        let text = try fixture("slurm_scontrol_no_gres_tres.txt")
        #expect(try parser.parse(output: text).isComplete)
        let cut = try parser.parse(output: text.components(separatedBy: "90002|")[0])
        #expect(!cut.isComplete)
        #expect(cut.slurm?.jobsComplete == false)
    }

    @Test("A node that doesn't respond (sinfo's trailing *) has no schedulable GPUs")
    func unresponsiveNode() throws {
        let output = """
        __GTOP_SLURM_PRESENT__
        __GTOP_SLURM_SINFO__
        node01|gpu*|idle*|gpu:v100:4|0/0/32/32|256000|N/A
        __GTOP_END__
        """
        let slurm = try #require(try parser.parse(output: output).slurm)
        #expect(slurm.totalGPUs == 4)
        #expect(slurm.freeGPUs == 0)
    }

    /// Runs the real probe script with stand-ins for the Slurm commands.
    @Test("Probe script tells an empty queue from a failed squeue", arguments: [
        ("exit 0", true, 0),
        ("exit 1", false, 0),
        ("case \"$2\" in -O) echo '9|half'; exit 1;; *) echo '5|me|p|RUNNING|1:00|1:00|node01|None|gpu:2|1|4|x';; esac", true, 1)
    ])
    func probeScript(squeue: String, complete: Bool, jobCount: Int) async throws {
        let dir = NSTemporaryDirectory() + "gtop-tests-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let tools = [
            "sinfo": "echo 'p*|up|infinite'",
            "scontrol": "echo 'NodeName=node01 Gres=gpu:4 CfgTRES=cpu=4,gres/gpu=4 AllocTRES= State=IDLE Partitions=p'",
            "squeue": squeue,
            "nvidia-smi": "exit 9"
        ]
        for (name, body) in tools {
            FileManager.default.createFile(
                atPath: "\(dir)/\(name)", contents: Data("#!/bin/sh\n\(body)\n".utf8), attributes: [.posixPermissions: 0o755]
            )
        }
        let script = "\(dir)/probe.sh"
        try NvidiaSMIParser.remoteProbeScript.write(toFile: script, atomically: true, encoding: .utf8)
        let result = try await SSHClient(workDirectory: "\(dir)/work").runSubprocess(
            executablePath: "/usr/bin/env",
            arguments: ["PATH=\(dir):/usr/bin:/bin", "/bin/sh", script],
            stdinFilePath: nil, timeoutSeconds: 10
        )
        let slurm = try #require(try parser.parse(output: String(decoding: result.stdout, as: UTF8.self)).slurm)
        #expect(slurm.jobsComplete == complete)
        #expect(slurm.jobs.count == jobCount)
    }

    private func fixture(_ name: String) throws -> String {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: tests.appendingPathComponent("data/\(name)"), encoding: .utf8)
    }
}
