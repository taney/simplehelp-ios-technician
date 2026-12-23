import Foundation

struct RemoteFileEntry: Equatable, Identifiable, Hashable {
    var name: String
    var path: String
    var isDirectory: Bool
    var size: Int64?

    var id: String { path }
}

enum FileTransferPhase: String, Equatable {
    case idle
    case listing
    case downloading
    case uploading
    case finished
    case failed
}

struct FileTransferState: Equatable {
    var currentPath: String = ""
    var entries: [RemoteFileEntry] = []
    var phase: FileTransferPhase = .idle
    var progress: Double = 0
    var status: String = "File transfer uses SimpleHelp FTP messages. WebTech does not open an FTP channel, so the server may ignore these requests."
    var lastError: String = ""
    var downloadedFileURL: URL?
    var bytesTransferred: Int64 = 0
    var bytesExpected: Int64 = 0

    var progressLabel: String {
        guard bytesExpected > 0 else { return status }
        let percent = Int((Double(bytesTransferred) / Double(bytesExpected) * 100).rounded())
        return "\(percent)% · \(MachineDiskInfo.formatBytes(bytesTransferred)) / \(MachineDiskInfo.formatBytes(bytesExpected))"
    }
}

enum FileTransferProtocol {
    static let subplane = 6
    static let limitation =
        "WebTech registers session planes for input, screen, clipboard, chat, async commands, and terminal only. SimpleHelp Desktop file transfer uses FTP_* messages (458752+). This client sends those messages on session sub-plane 6 and reports a clear error if the WebTech bridge does not answer."

    static let commonPaths: [(title: String, windows: String, unix: String)] = [
        ("Desktop", "C:\\Users\\Public\\Desktop", "~/Desktop"),
        ("Downloads", "C:\\Users\\Public\\Downloads", "~/Downloads"),
        ("Temp", "C:\\Windows\\Temp", "/tmp")
    ]

    static func volumesRequest() -> [String: Any] {
        ["type": SHMsg.ftpVolumes]
    }

    static func intoDir(_ path: String) -> [String: Any] {
        ["type": SHMsg.ftpIntoDir, "dir": path, "path": path, "directory": path]
    }

    static func exitDir() -> [String: Any] {
        ["type": SHMsg.ftpExitDir]
    }

    static func requestFile(_ path: String) -> [String: Any] {
        ["type": SHMsg.ftpRequestFile, "filename": path, "file": path, "path": path]
    }

    static func fileName(_ name: String, size: Int64) -> [String: Any] {
        ["type": SHMsg.ftpFilename, "filename": name, "name": name, "size": size]
    }

    static func fileData(_ data: Data) -> [String: Any] {
        ["type": SHMsg.ftpFileData, "data": data.base64EncodedString(), "filedat": data.base64EncodedString()]
    }

    static func fileEnd() -> [String: Any] {
        ["type": SHMsg.ftpFileEnd]
    }

    static func parseEntries(_ payload: JSONValue, currentPath: String) -> [RemoteFileEntry] {
        let raw = payload["files"].array
            ?? payload["entries"].array
            ?? payload["dir"].array
            ?? payload["list"].array
            ?? []
        return raw.compactMap { item in
            let name = item["name"].string ?? item["filename"].string ?? item.string ?? ""
            guard !name.isEmpty, name != ".", name != ".." else { return nil }
            let directory = item["directory"].bool
                ?? item["isDirectory"].bool
                ?? item["dir"].bool
                ?? ((item["type"].string ?? "").lowercased() == "dir")
            let size = item["size"].int.map(Int64.init) ?? item["length"].int.map(Int64.init)
            let path = join(currentPath, name)
            return RemoteFileEntry(name: name, path: path, isDirectory: directory, size: size)
        }
        .sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory && !$1.isDirectory }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    static func join(_ base: String, _ name: String) -> String {
        if base.isEmpty { return name }
        if base.hasSuffix("\\") || base.hasSuffix("/") { return base + name }
        let separator = base.contains("\\") ? "\\" : "/"
        return base + separator + name
    }

    static func parent(of path: String) -> String {
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "\\/"))
        if let range = trimmed.range(of: "\\", options: .backwards) {
            return String(trimmed[..<range.lowerBound])
        }
        if let range = trimmed.range(of: "/", options: .backwards) {
            return String(trimmed[..<range.lowerBound])
        }
        return ""
    }

    static func decodeFileChunk(_ payload: JSONValue) -> Data? {
        let encoded = payload["data"].string ?? payload["filedat"].string ?? payload["bytes"].string ?? ""
        guard !encoded.isEmpty else { return nil }
        return Data(base64Encoded: encoded)
    }
}

enum RemoteRestart {
    static let commandType = -1061158879

    static func command() -> [String: Any] {
        ["type": commandType]
    }

    static func terminalCommand(os: RemoteOSKind) -> String {
        switch os {
        case .windows: return "shutdown /r /t 0\r"
        case .mac: return "sudo shutdown -r now\n"
        case .other: return "sudo reboot\n"
        }
    }

    static func confirmationMessage(machineName: String) -> String {
        "Restart \(machineName)? This sends COMMAND_REBOOT to the remote machine and will disconnect the session."
    }
}
