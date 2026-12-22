import Foundation

struct ToolboxItem: Identifiable, Equatable, Hashable {
    var toolID: String
    var name: String
    var type: String
    var notes: String
    var targetOperatingSystem: String
    var folder: String
    var parameters: String

    var id: String { toolID.isEmpty ? name : toolID }

    static func parse(_ json: JSONValue) -> ToolboxItem? {
        let name = json["name"].string ?? json["toolName"].string ?? ""
        let toolID = json["toolID"].string ?? json["id"].string ?? name
        guard !name.isEmpty || !toolID.isEmpty else { return nil }
        let osTargets: String
        if let array = json["targetOperatingSystems"].array ?? json["osTargets"].array {
            osTargets = array.compactMap(\.string).joined(separator: ", ")
        } else {
            osTargets = json["targetOperatingSystem"].string ?? json["os"].string ?? ""
        }
        let parameters: String
        if let array = json["parameters"].array {
            parameters = array.compactMap { $0.string ?? $0["name"].string }.joined(separator: ", ")
        } else {
            parameters = json["parameters"].string ?? ""
        }
        return ToolboxItem(
            toolID: toolID,
            name: name.isEmpty ? toolID : name,
            type: json["type"].string ?? "",
            notes: json["notes"].string ?? json["description"].string ?? "",
            targetOperatingSystem: osTargets,
            folder: json["folder"].string ?? json["group"].string ?? json["toolboxGroup"].string ?? "",
            parameters: parameters
        )
    }

    static func parseList(_ json: JSONValue) -> [ToolboxItem] {
        if let array = json.array {
            return array.compactMap(parse)
        }
        if let array = json["tools"].array ?? json["items"].array ?? json["toolbox"].array ?? json["toolboxItems"].array {
            return array.compactMap(parse)
        }
        return []
    }
}

enum ToolboxAPI {
    static let listPath = "/api/v1/tools/list"
    static let runPath = "/api/v1/tools/run"
    static let statusPath = "/api/v1/tools/run/status"
    static let outputPath = "/api/v1/tools/run/output"

    static func url(server: URL, path: String) -> URL? {
        URL(string: server.absoluteString + path)
    }

    static func request(server: URL, path: String, token: String, body: [String: Any]) throws -> URLRequest {
        guard let url = url(server: server, path: path) else {
            throw AuthError.transport("Invalid toolbox URL.")
        }
        var request = AuthClient.makeRequest(url: url, method: "POST", body: try JSONDict.encode(body))
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }
}

struct ToolboxRunResult: Equatable {
    var runID: String
    var status: String
    var output: String
}

@MainActor
final class ToolboxStore: ObservableObject {
    @Published var items: [ToolboxItem] = []
    @Published var status = "Toolbox not loaded"
    @Published var lastRun: ToolboxRunResult?
    @Published var isLoading = false
    @Published var batchRuns: [ToolboxBatchMachineRun] = []
    @Published var batchToolName = ""
    @Published var isBatchRunning = false
    var onChange: (() -> Void)?

    private let settings: SettingsStore
    private let auth: AuthClient
    private let urlSession: URLSession
    private var currentToken = ""
    var machineRunner: ((ToolboxItem, String, String, Int?, SessionClient?, String) async -> ToolboxMachineRunOutcome)?

    init(settings: SettingsStore, auth: AuthClient, urlSession: URLSession) {
        self.settings = settings
        self.auth = auth
        self.urlSession = urlSession
    }

    var batchSucceededCount: Int {
        batchRuns.filter { $0.state == .succeeded }.count
    }

    var batchFailedCount: Int {
        batchRuns.filter { $0.state == .failed }.count
    }

    var batchCompletedCount: Int {
        batchRuns.filter { $0.state == .succeeded || $0.state == .failed }.count
    }

    var batchSummary: String {
        ToolboxBatchExecutor.summary(succeeded: batchSucceededCount, total: batchRuns.count)
    }

    func reload(username: String, uniqueID: Int?, token: String) async {
        isLoading = true
        defer { isLoading = false }
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            items = []
            status = "Add an Integration API token in Settings to load Toolbox items."
            onChange?()
            return
        }
        var body: [String: Any] = [:]
        if let uniqueID { body["uniqueID"] = uniqueID }
        if !username.isEmpty { body["username"] = username }
        do {
            let json = try await post(path: ToolboxAPI.listPath, body: body, token: trimmed)
            items = ToolboxItem.parseList(json)
            status = items.isEmpty ? "No toolbox items returned" : "Loaded \(items.count) tools"
            DiagnosticsLog.shared.log("toolbox", status)
            onChange?()
        } catch {
            status = error.localizedDescription
            DiagnosticsLog.shared.error("toolbox", "List failed: \(error.localizedDescription)")
            onChange?()
        }
    }

    func run(item: ToolboxItem, machineID: String, username: String, uniqueID: Int?, session: SessionClient?, token: String) async {
        status = "Running \(item.name)…"
        onChange?()
        let outcome = await execute(
            item: item,
            machineID: machineID,
            username: username,
            uniqueID: uniqueID,
            session: session,
            token: token
        )
        lastRun = ToolboxRunResult(
            runID: outcome.runID,
            status: outcome.succeeded ? (outcome.runID.isEmpty ? "Run requested" : "Complete") : (outcome.error.isEmpty ? "Failed" : outcome.error),
            output: outcome.detailText
        )
        status = lastRun?.status ?? status
        onChange?()
    }

    func runBatch(
        item: ToolboxItem,
        machines: [(id: String, name: String)],
        username: String,
        uniqueID: Int?,
        sessions: [String: SessionClient],
        token: String
    ) async {
        guard !isBatchRunning else { return }
        isBatchRunning = true
        batchToolName = item.name
        batchRuns = machines.map {
            ToolboxBatchMachineRun(machineID: $0.id, displayName: $0.name, state: .queued)
        }
        status = "Running \(item.name) on \(machines.count) machines…"
        onChange?()

        await executeBatch(
            item: item,
            machineIDs: machines.map(\.id),
            username: username,
            uniqueID: uniqueID,
            sessions: sessions,
            token: token
        )
    }

    func retryFailedBatch(
        item: ToolboxItem,
        names: [String: String],
        username: String,
        uniqueID: Int?,
        sessions: [String: SessionClient],
        token: String
    ) async {
        guard !isBatchRunning else { return }
        let failed = ToolboxBatchExecutor.failedMachineIDs(in: batchRuns)
        guard !failed.isEmpty else { return }
        isBatchRunning = true
        batchToolName = item.name
        for machineID in failed {
            if let index = batchRuns.firstIndex(where: { $0.machineID == machineID }) {
                batchRuns[index].state = .queued
                batchRuns[index].stdout = ""
                batchRuns[index].stderr = ""
                batchRuns[index].error = ""
                batchRuns[index].runID = ""
                if let name = names[machineID], !name.isEmpty {
                    batchRuns[index].displayName = name
                }
            }
        }
        status = "Retrying \(item.name) on \(failed.count) machines…"
        onChange?()
        await executeBatch(
            item: item,
            machineIDs: failed,
            username: username,
            uniqueID: uniqueID,
            sessions: sessions,
            token: token
        )
    }

    private func executeBatch(
        item: ToolboxItem,
        machineIDs: [String],
        username: String,
        uniqueID: Int?,
        sessions: [String: SessionClient],
        token: String
    ) async {
        _ = await ToolboxBatchExecutor.run(
            machineIDs: machineIDs,
            onState: { [weak self] machineID, state in
                self?.updateBatchState(machineID: machineID, state: state)
            },
            execute: { [weak self] machineID in
                guard let self else {
                    return ToolboxMachineRunOutcome(
                        machineID: machineID,
                        runID: "",
                        succeeded: false,
                        stdout: "",
                        stderr: "",
                        error: "Toolbox store was released."
                    )
                }
                let outcome = await self.execute(
                    item: item,
                    machineID: machineID,
                    username: username,
                    uniqueID: uniqueID,
                    session: sessions[machineID],
                    token: token
                )
                self.applyOutcome(outcome)
                return outcome
            }
        )

        isBatchRunning = false
        status = batchSummary
        lastRun = ToolboxRunResult(runID: "", status: batchSummary, output: "")
        onChange?()
    }

    func execute(
        item: ToolboxItem,
        machineID: String,
        username: String,
        uniqueID: Int?,
        session: SessionClient?,
        token: String
    ) async -> ToolboxMachineRunOutcome {
        if let machineRunner {
            return await machineRunner(item, machineID, username, uniqueID, session, token)
        }
        if let session, session.launch.targetID == machineID {
            await session.runToolboxItem(item)
        }
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            if session?.launch.targetID == machineID {
                return ToolboxMachineRunOutcome(
                    machineID: machineID,
                    runID: "",
                    succeeded: true,
                    stdout: "",
                    stderr: "",
                    error: ""
                )
            }
            return ToolboxMachineRunOutcome(
                machineID: machineID,
                runID: "",
                succeeded: false,
                stdout: "",
                stderr: "",
                error: "Add an Integration API token in Settings to run Toolbox items from the console."
            )
        }
        var body: [String: Any] = [
            "toolID": item.toolID,
            "toolName": item.name,
            "machineID": machineID,
            "machineIDs": [machineID]
        ]
        if let uniqueID { body["uniqueID"] = uniqueID }
        if !username.isEmpty { body["username"] = username }
        do {
            let json = try await post(path: ToolboxAPI.runPath, body: body, token: trimmed)
            let runID = json["runID"].string ?? json["id"].string ?? ""
            DiagnosticsLog.shared.log("toolbox", "Run \(item.name) on \(machineID) runID=\(runID)")
            if runID.isEmpty {
                return ToolboxMachineRunOutcome(
                    machineID: machineID,
                    runID: "",
                    succeeded: true,
                    stdout: "",
                    stderr: "",
                    error: ""
                )
            }
            return await poll(runID: runID, machineID: machineID)
        } catch {
            if session?.launch.targetID == machineID {
                return ToolboxMachineRunOutcome(
                    machineID: machineID,
                    runID: "",
                    succeeded: true,
                    stdout: "",
                    stderr: "",
                    error: ""
                )
            }
            DiagnosticsLog.shared.error("toolbox", "Run failed: \(error.localizedDescription)")
            return ToolboxMachineRunOutcome(
                machineID: machineID,
                runID: "",
                succeeded: false,
                stdout: "",
                stderr: "",
                error: error.localizedDescription
            )
        }
    }

    private func updateBatchState(machineID: String, state: ToolboxBatchMachineState) {
        guard let index = batchRuns.firstIndex(where: { $0.machineID == machineID }) else { return }
        batchRuns[index].state = state
        onChange?()
    }

    private func applyOutcome(_ outcome: ToolboxMachineRunOutcome) {
        guard let index = batchRuns.firstIndex(where: { $0.machineID == outcome.machineID }) else { return }
        batchRuns[index].runID = outcome.runID
        batchRuns[index].stdout = outcome.stdout
        batchRuns[index].stderr = outcome.stderr
        batchRuns[index].error = outcome.error
        batchRuns[index].state = outcome.succeeded ? .succeeded : .failed
        onChange?()
    }

    private func poll(runID: String, machineID: String) async -> ToolboxMachineRunOutcome {
        var lastOutput = ToolboxMachineOutput()
        for _ in 0..<12 {
            try? await Task.sleep(for: .milliseconds(750))
            do {
                let token = currentToken
                let statusJSON = try await post(path: ToolboxAPI.statusPath, body: ["runID": runID], token: token)
                let complete = statusJSON["complete"].bool ?? false
                let outputJSON = try? await post(path: ToolboxAPI.outputPath, body: ["runID": runID], token: token)
                lastOutput = ToolboxMachineOutput.parse(outputJSON, machineID: machineID)
                if complete {
                    let failed = lastOutput.indicatesFailure
                    return ToolboxMachineRunOutcome(
                        machineID: machineID,
                        runID: runID,
                        succeeded: !failed,
                        stdout: lastOutput.stdout,
                        stderr: lastOutput.stderr,
                        error: failed ? (lastOutput.preLaunchError.isEmpty ? lastOutput.combinedText : lastOutput.preLaunchError) : ""
                    )
                }
            } catch {
                DiagnosticsLog.shared.log("toolbox", "Poll \(runID) failed: \(error.localizedDescription)")
                return ToolboxMachineRunOutcome(
                    machineID: machineID,
                    runID: runID,
                    succeeded: false,
                    stdout: lastOutput.stdout,
                    stderr: lastOutput.stderr,
                    error: error.localizedDescription
                )
            }
        }
        return ToolboxMachineRunOutcome(
            machineID: machineID,
            runID: runID,
            succeeded: false,
            stdout: lastOutput.stdout,
            stderr: lastOutput.stderr,
            error: "Timed out waiting for tool output."
        )
    }

    private func post(path: String, body: [String: Any], token: String) async throws -> JSONValue {
        currentToken = token
        let request = try ToolboxAPI.request(server: settings.normalizedServerURL, path: path, token: token, body: body)
        let (data, response) = try await urlSession.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        DiagnosticsLog.shared.log("toolbox", "POST \(path) -> \(status)")
        guard (200..<300).contains(status) else {
            throw AuthError.transport("Toolbox HTTP \(status) for \(path)")
        }
        if data.isEmpty { return .object([:]) }
        let json = try JSONValue.parse(data)
        if json["success"].bool == false {
            throw AuthError.transport(json["reason"].string ?? "The server rejected the toolbox request.")
        }
        return json
    }
}
