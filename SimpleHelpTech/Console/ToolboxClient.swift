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
    var onChange: (() -> Void)?

    private let settings: SettingsStore
    private let auth: AuthClient
    private let urlSession: URLSession

    init(settings: SettingsStore, auth: AuthClient, urlSession: URLSession) {
        self.settings = settings
        self.auth = auth
        self.urlSession = urlSession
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
        if let session, session.launch.targetID == machineID {
            await session.runToolboxItem(item)
        }
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            if session?.launch.targetID == machineID {
                status = "Sent toolbox run over the remote session"
            } else {
                status = "Add an Integration API token in Settings to run Toolbox items from the console."
            }
            onChange?()
            return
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
            lastRun = ToolboxRunResult(runID: runID, status: runID.isEmpty ? "Run requested" : "Run \(runID) started", output: "")
            status = lastRun?.status ?? "Run requested"
            onChange?()
            DiagnosticsLog.shared.log("toolbox", "Run \(item.name) on \(machineID) runID=\(runID)")
            if !runID.isEmpty {
                await poll(runID: runID)
            }
        } catch {
            if session?.launch.targetID == machineID {
                status = "Sent toolbox run over the remote session"
            } else {
                status = error.localizedDescription
                DiagnosticsLog.shared.error("toolbox", "Run failed: \(error.localizedDescription)")
            }
            onChange?()
        }
    }

    private func poll(runID: String) async {
        for _ in 0..<8 {
            try? await Task.sleep(for: .milliseconds(750))
            do {
                let token = currentToken
                let statusJSON = try await post(path: ToolboxAPI.statusPath, body: ["runID": runID], token: token)
                let complete = statusJSON["complete"].bool ?? false
                let outputJSON = try? await post(path: ToolboxAPI.outputPath, body: ["runID": runID], token: token)
                let output = summarizeOutput(outputJSON)
                lastRun = ToolboxRunResult(
                    runID: runID,
                    status: complete ? "Complete" : "Running",
                    output: output
                )
                status = lastRun?.status ?? status
                onChange?()
                if complete { return }
            } catch {
                DiagnosticsLog.shared.log("toolbox", "Poll \(runID) failed: \(error.localizedDescription)")
                return
            }
        }
    }

    private func summarizeOutput(_ json: JSONValue?) -> String {
        guard let json else { return "" }
        let machines = json["machines"].array ?? []
        return machines.compactMap { machine in
            let stdout = machine["stdout"].string ?? ""
            let stderr = machine["stderr"].string ?? ""
            let pre = machine["preLaunchError"].string ?? ""
            let code = machine["returnCode"].int.map(String.init) ?? ""
            return [pre, stdout, stderr, code.isEmpty ? "" : "return \(code)"]
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
        }
        .joined(separator: "\n\n")
    }

    private var currentToken = ""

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
