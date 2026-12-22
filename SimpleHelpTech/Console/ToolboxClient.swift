import Foundation

struct ToolboxItem: Identifiable, Equatable, Hashable {
    var toolID: String
    var name: String
    var type: String
    var notes: String
    var targetOperatingSystem: String

    var id: String { toolID.isEmpty ? name : toolID }

    static func parse(_ json: JSONValue) -> ToolboxItem? {
        let name = json["name"].string ?? json["toolName"].string ?? ""
        let toolID = json["toolID"].string ?? json["id"].string ?? name
        guard !name.isEmpty || !toolID.isEmpty else { return nil }
        return ToolboxItem(
            toolID: toolID,
            name: name.isEmpty ? toolID : name,
            type: json["type"].string ?? "",
            notes: json["notes"].string ?? "",
            targetOperatingSystem: json["targetOperatingSystem"].string ?? ""
        )
    }

    static func parseList(_ json: JSONValue) -> [ToolboxItem] {
        if let array = json.array {
            return array.compactMap(parse)
        }
        if let array = json["tools"].array ?? json["items"].array ?? json["toolbox"].array {
            return array.compactMap(parse)
        }
        return []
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

    func reload(username: String, uniqueID: Int?) async {
        isLoading = true
        defer { isLoading = false }
        var body: [String: Any] = [:]
        if let uniqueID { body["uniqueID"] = uniqueID }
        if !username.isEmpty { body["username"] = username }
        do {
            let json = try await post(paths: ["/api/v1/tools/list", "/tools/list"], body: body)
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

    func run(item: ToolboxItem, machineID: String, username: String, uniqueID: Int?, session: SessionClient?) async {
        status = "Running \(item.name)…"
        if let session, session.launch.targetID == machineID {
            await session.runToolboxItem(item)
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
            let json = try await post(paths: ["/api/v1/tools/run", "/tools/run"], body: body)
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
                let statusJSON = try await post(paths: ["/api/v1/tools/run/status", "/tools/run/status"], body: ["runID": runID])
                let complete = statusJSON["complete"].bool ?? false
                let outputJSON = try? await post(paths: ["/api/v1/tools/run/output", "/tools/run/output"], body: ["runID": runID])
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

    private func post(paths: [String], body: [String: Any]) async throws -> JSONValue {
        var lastError: Error = AuthError.transport("Toolbox request failed")
        for path in paths {
            guard let url = URL(string: settings.normalizedServerURL.absoluteString + path) else { continue }
            var request = AuthClient.makeRequest(url: url, method: "POST", body: try JSONDict.encode(body))
            if let cookie = CookieSession.cookieHeader(for: settings.normalizedServerURL) {
                request.setValue(cookie, forHTTPHeaderField: "Cookie")
            }
            do {
                let (data, response) = try await urlSession.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? -1
                DiagnosticsLog.shared.log("toolbox", "POST \(path) -> \(status)")
                if (200..<300).contains(status) {
                    if data.isEmpty { return .object([:]) }
                    return try JSONValue.parse(data)
                }
                lastError = AuthError.transport("Toolbox HTTP \(status) for \(path)")
            } catch {
                lastError = error
            }
        }
        throw lastError
    }
}
