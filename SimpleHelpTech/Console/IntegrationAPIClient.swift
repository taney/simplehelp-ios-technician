import Foundation

enum IntegrationAPIError: LocalizedError {
    case missingToken
    case http(Int)
    case rejected(String)

    var errorDescription: String? {
        switch self {
        case .missingToken:
            return "Add an Integration API token in Settings to load server machine properties."
        case .http(let status):
            return "Machine properties request failed with HTTP \(status)."
        case .rejected(let reason):
            return reason
        }
    }
}

@MainActor
final class IntegrationAPIClient {
    private let settings: SettingsStore
    private let urlSession: URLSession

    init(settings: SettingsStore, urlSession: URLSession) {
        self.settings = settings
        self.urlSession = urlSession
    }

    func fetchMachineProperties(machineID: String, token: String) async throws -> [MachineProperty] {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw IntegrationAPIError.missingToken }
        guard let url = URL(string: settings.normalizedServerURL.absoluteString + "/api/v1/machines/properties/get") else {
            throw IntegrationAPIError.rejected("Invalid server URL.")
        }
        var request = AuthClient.makeRequest(
            url: url,
            method: "POST",
            body: try JSONDict.encode([
                "machineID": machineID,
                "includeInherited": true
            ])
        )
        request.setValue("Bearer \(trimmed)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await urlSession.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        DiagnosticsLog.shared.log("vault", "POST /api/v1/machines/properties/get machine=\(machineID) -> \(status)")
        guard (200..<300).contains(status) else {
            throw IntegrationAPIError.http(status)
        }
        if data.isEmpty { return [] }
        let json = try JSONValue.parse(data)
        if json["success"].bool == false {
            throw IntegrationAPIError.rejected(json["reason"].string ?? "The server rejected the machine properties request.")
        }
        return MachinePropertiesDecoder.parse(json, fallbackMachineID: machineID)
    }

    func fetchMachineDetails(machineID: String, token: String) async throws -> JSONValue {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw IntegrationAPIError.missingToken }
        guard let url = URL(string: settings.normalizedServerURL.absoluteString + "/api/v1/machines/get") else {
            throw IntegrationAPIError.rejected("Invalid server URL.")
        }
        var request = AuthClient.makeRequest(
            url: url,
            method: "POST",
            body: try JSONDict.encode(["machineID": machineID])
        )
        request.setValue("Bearer \(trimmed)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await urlSession.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        DiagnosticsLog.shared.log("console", "POST /api/v1/machines/get machine=\(machineID) -> \(status)")
        guard (200..<300).contains(status) else {
            throw IntegrationAPIError.http(status)
        }
        if data.isEmpty { return .object([:]) }
        let json = try JSONValue.parse(data)
        if json["success"].bool == false {
            throw IntegrationAPIError.rejected(json["reason"].string ?? "The server rejected the machine details request.")
        }
        if let array = json.array {
            return array.first { ($0["machineID"].string ?? "") == machineID } ?? array.first ?? json
        }
        if json["machine"].object != nil {
            return json["machine"]
        }
        return json
    }

    func fetchMachineMonitoring(machineID: String, token: String) async throws -> JSONValue {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw IntegrationAPIError.missingToken }
        guard let url = URL(string: settings.normalizedServerURL.absoluteString + "/api/v1/machines/monitoring/get") else {
            throw IntegrationAPIError.rejected("Invalid server URL.")
        }
        var request = AuthClient.makeRequest(
            url: url,
            method: "POST",
            body: try JSONDict.encode(["machineID": machineID])
        )
        request.setValue("Bearer \(trimmed)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await urlSession.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        DiagnosticsLog.shared.log("console", "POST /api/v1/machines/monitoring/get machine=\(machineID) -> \(status)")
        guard (200..<300).contains(status) else {
            throw IntegrationAPIError.http(status)
        }
        if data.isEmpty { return .object([:]) }
        let json = try JSONValue.parse(data)
        if json["success"].bool == false {
            throw IntegrationAPIError.rejected(json["reason"].string ?? "The server rejected the monitoring request.")
        }
        if let array = json.array {
            return array.first { ($0["machineID"].string ?? "") == machineID } ?? array.first ?? json
        }
        return json
    }
}
