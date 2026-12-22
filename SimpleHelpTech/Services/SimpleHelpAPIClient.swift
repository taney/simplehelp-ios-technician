import Foundation

struct SimpleHelpAPIClient: Sendable {
    let serverURL: URL
    let apiToken: String

    private let session: URLSession
    private let decoder = JSONDecoder()

    init(serverURL: URL, apiToken: String, session: URLSession = .shared) {
        self.serverURL = serverURL
        self.apiToken = apiToken
        self.session = session
    }

    func listMachines(filter: String? = nil) async throws -> [Machine] {
        var body: [String: Any] = ["sortBy": "name"]
        if let filter, !filter.isEmpty {
            body["filter"] = filter
        }
        return try await postList(paths: ["/machines/list"], body: body)
    }

    func getMachine(id: String) async throws -> Machine {
        let data = try await post(paths: ["/machines/get"], body: ["machineID": id])
        if let machine = try? decoder.decode(Machine.self, from: data) {
            return machine
        }
        let machines = try decodeList(Machine.self, from: data)
        guard let machine = machines.first else {
            throw APIClientError.decoding("Machine \(id) was not returned.")
        }
        return machine
    }

    func hardware(machineID: String) async throws -> HardwareInfo? {
        let items: [HardwareInfo] = try await postList(
            paths: ["/machines/hardware/get", "/machines/hardware"],
            body: ["machineID": machineID]
        )
        return items.first
    }

    func monitoring(machineID: String) async throws -> MonitoringInfo? {
        let items: [MonitoringInfo] = try await postList(
            paths: ["/machines/monitoring/get", "/machines/monitoring"],
            body: ["machineID": machineID]
        )
        return items.first
    }

    func thumbnails(machineIDs: [String]) async throws -> [String] {
        guard !machineIDs.isEmpty else { return [] }
        let data = try await post(
            paths: ["/machines/thumb/get", "/machines/thumbnails"],
            body: ["machineIDs": machineIDs]
        )
        return (try? decoder.decode([String].self, from: data)) ?? []
    }

    func screen(machineID: String) async throws -> String {
        let data = try await post(
            paths: ["/machines/screen/get", "/machines/screens"],
            body: ["machineID": machineID]
        )
        if let values = try? decoder.decode([String].self, from: data) {
            return values.first ?? ""
        }
        return (try? decoder.decode(String.self, from: data)) ?? ""
    }

    func notes(machineID: String) async throws -> MachineNotes {
        let data = try await post(
            paths: ["/machines/notes/get", "/machines/notes"],
            body: ["machineID": machineID]
        )
        if let notes = try? decoder.decode(MachineNotes.self, from: data) {
            return notes
        }
        let list = try decodeList(MachineNotes.self, from: data)
        return list.first ?? MachineNotes(machineID: machineID)
    }

    func setNotes(machineID: String, notes: String, warnings: String) async throws {
        _ = try await post(
            paths: ["/machines/notes/set", "/machines/notes"],
            body: [
                "machineID": machineID,
                "notes": notes,
                "warnings": warnings,
                "warning": warnings
            ]
        )
    }

    func properties(machineID: String) async throws -> [MachineProperty] {
        let data = try await post(
            paths: ["/machines/properties/get", "/machines/properties"],
            body: ["machineID": machineID, "includeInherited": true]
        )
        if let object = try? decoder.decode(MachineProperties.self, from: data) {
            return object.properties
        }
        return (try? decoder.decode([MachineProperty].self, from: data)) ?? []
    }

    func setProperty(machineID: String, key: String, value: String) async throws {
        _ = try await post(
            paths: ["/machines/properties/set", "/machines/properties"],
            body: ["machineID": machineID, "key": key, "value": value]
        )
    }

    func removeProperty(machineID: String, key: String) async throws {
        _ = try await post(
            paths: ["/machines/properties/remove", "/machines/properties"],
            body: ["machineID": machineID, "key": key]
        )
    }

    func queuedCustomers() async throws -> [Customer] {
        try await postList(paths: ["/support/queue/list", "/sessions/support/queued"], body: [:])
    }

    func activeSupportSessions() async throws -> [SupportSession] {
        try await postList(paths: ["/support/sessions/list", "/sessions/support/active"], body: [:])
    }

    func activeAccessSessions() async throws -> [AccessSession] {
        try await postList(paths: ["/access/sessions/list", "/sessions/access/active"], body: [:])
    }

    func listTechnicians() async throws -> [TechnicianAccount] {
        try await postList(paths: ["/technicians/list"], body: ["sortBy": "username"])
    }

    func listTools(username: String) async throws -> [ToolboxItem] {
        try await postList(paths: ["/tools/list"], body: ["username": username])
    }

    func runTool(username: String, toolID: String, machineIDs: [String]) async throws -> String {
        let data = try await post(
            paths: ["/tools/run"],
            body: [
                "username": username,
                "toolID": toolID,
                "machineIDs": machineIDs
            ]
        )
        if let start = try? decoder.decode(ToolRunStart.self, from: data), !start.runID.isEmpty {
            return start.runID
        }
        if let runID = try? decoder.decode(String.self, from: data) {
            return runID
        }
        throw APIClientError.decoding("Tool run did not return a runID.")
    }

    func toolStatus(runID: String) async throws -> ToolRunStatus {
        let data = try await post(paths: ["/tools/run/status"], body: ["runID": runID])
        return try decoder.decode(ToolRunStatus.self, from: data)
    }

    func toolOutput(runID: String) async throws -> ToolRunOutput {
        let data = try await post(paths: ["/tools/run/output"], body: ["runID": runID])
        return try decoder.decode(ToolRunOutput.self, from: data)
    }

    func listAlerts() async throws -> [AlertItem] {
        try await postList(paths: ["/alerts/list"], body: [:])
    }

    func listHistory(maxResults: Int = 50) async throws -> [HistoryEntry] {
        try await postList(
            paths: ["/history/list"],
            body: [
                "maxResults": maxResults,
                "sortBy": "-start",
                "includeChat": false,
                "includeEvents": false
            ]
        )
    }

    private func postList<T: Decodable>(paths: [String], body: [String: Any]) async throws -> [T] {
        let data = try await post(paths: paths, body: body)
        return try decodeList(T.self, from: data)
    }

    private func decodeList<T: Decodable>(_ type: T.Type, from data: Data) throws -> [T] {
        if data.isEmpty { return [] }
        if let list = try? decoder.decode([T].self, from: data) {
            return list
        }
        if let single = try? decoder.decode(T.self, from: data) {
            return [single]
        }
        if let status = try? decoder.decode(APIStatus.self, from: data), status.success == false {
            throw APIClientError.server(status.reason ?? "The SimpleHelp request failed.")
        }
        let preview = String(data: data, encoding: .utf8) ?? "<binary>"
        throw APIClientError.decoding(String(preview.prefix(240)))
    }

    private func post(paths: [String], body: [String: Any]) async throws -> Data {
        let token = apiToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw APIClientError.missingToken }

        var lastError: Error = APIClientError.invalidURL
        for (index, path) in paths.enumerated() {
            do {
                return try await performPost(path: path, body: body, token: token)
            } catch let error as APIClientError {
                lastError = error
                if case .httpStatus(let code, _) = error, code == 404, index < paths.count - 1 {
                    continue
                }
                throw error
            } catch {
                throw error
            }
        }
        throw lastError
    }

    private func performPost(path: String, body: [String: Any], token: String) async throws -> Data {
        let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
        guard let url = URL(string: serverURL.absoluteString + "/api/v1/" + trimmed) else {
            throw APIClientError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 30
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw APIClientError.transport(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw APIClientError.transport("The server returned a non-HTTP response.")
        }

        if let status = try? decoder.decode(APIStatus.self, from: data), status.success == false {
            throw APIClientError.server(status.reason ?? "The SimpleHelp request failed.")
        }

        guard (200..<300).contains(http.statusCode) else {
            let bodyText = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw APIClientError.httpStatus(http.statusCode, bodyText)
        }

        return data
    }
}
