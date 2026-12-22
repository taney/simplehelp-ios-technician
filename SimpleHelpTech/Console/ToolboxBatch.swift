import Foundation

enum ToolboxBatchMachineState: String, Equatable {
    case queued
    case running
    case succeeded
    case failed
}

struct ToolboxMachineOutput: Equatable {
    var stdout: String = ""
    var stderr: String = ""
    var preLaunchError: String = ""
    var returnCode: Int?

    var combinedText: String {
        [preLaunchError, stdout, stderr, returnCode.map { "return \($0)" } ?? ""]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    var indicatesFailure: Bool {
        if !preLaunchError.isEmpty { return true }
        if let returnCode, returnCode != 0 { return true }
        return false
    }

    static func parse(_ json: JSONValue?, machineID: String) -> ToolboxMachineOutput {
        guard let json else { return ToolboxMachineOutput() }
        let machines = json["machines"].array ?? []
        let match = machines.first { machine in
            let id = machine["machineID"].string ?? machine["id"].string ?? ""
            return id.isEmpty || id == machineID
        } ?? machines.first
        guard let match else {
            return ToolboxMachineOutput(
                stdout: json["stdout"].string ?? json["output"].string ?? "",
                stderr: json["stderr"].string ?? "",
                preLaunchError: json["preLaunchError"].string ?? json["reason"].string ?? "",
                returnCode: json["returnCode"].int
            )
        }
        return ToolboxMachineOutput(
            stdout: match["stdout"].string ?? "",
            stderr: match["stderr"].string ?? "",
            preLaunchError: match["preLaunchError"].string ?? "",
            returnCode: match["returnCode"].int
        )
    }
}

struct ToolboxMachineRunOutcome: Equatable {
    var machineID: String
    var runID: String
    var succeeded: Bool
    var stdout: String
    var stderr: String
    var error: String

    var detailText: String {
        [error, stdout, stderr].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

struct ToolboxBatchMachineRun: Identifiable, Equatable {
    var machineID: String
    var displayName: String
    var state: ToolboxBatchMachineState
    var runID: String = ""
    var stdout: String = ""
    var stderr: String = ""
    var error: String = ""

    var id: String { machineID }

    var detailText: String {
        [error, stdout, stderr].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

enum ToolboxBatchExecutor {
    static let maxConcurrent = 4

    @MainActor
    static func run(
        machineIDs: [String],
        maxConcurrent: Int = maxConcurrent,
        onState: @escaping @MainActor (String, ToolboxBatchMachineState) -> Void,
        execute: @escaping (String) async -> ToolboxMachineRunOutcome
    ) async -> [ToolboxMachineRunOutcome] {
        for machineID in machineIDs {
            onState(machineID, .queued)
        }
        guard !machineIDs.isEmpty else { return [] }

        return await withTaskGroup(of: ToolboxMachineRunOutcome.self) { group in
            var iterator = machineIDs.makeIterator()
            var inFlight = 0
            var outcomes: [ToolboxMachineRunOutcome] = []

            func startNext() {
                guard inFlight < max(1, maxConcurrent), let machineID = iterator.next() else { return }
                inFlight += 1
                group.addTask {
                    await onState(machineID, .running)
                    return await execute(machineID)
                }
            }

            for _ in 0..<min(max(1, maxConcurrent), machineIDs.count) {
                startNext()
            }

            for await outcome in group {
                inFlight -= 1
                outcomes.append(outcome)
                onState(outcome.machineID, outcome.succeeded ? .succeeded : .failed)
                startNext()
            }
            return outcomes
        }
    }

    static func failedMachineIDs(in runs: [ToolboxBatchMachineRun]) -> [String] {
        runs.filter { $0.state == .failed }.map(\.machineID)
    }

    static func summary(succeeded: Int, total: Int) -> String {
        "\(succeeded) / \(total) succeeded"
    }
}
