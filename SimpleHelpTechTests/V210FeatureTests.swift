import XCTest
@testable import SimpleHelpTech

final class DiskUsageParsingTests: XCTestCase {
    func testMonitoringDisksParsePercentageAndMultipleVolumes() throws {
        let json = try JSONValue.parse("""
        {
          "machineID":"SG_HQ",
          "disks":[
            {"name":"C:","usedPercentage":64.2},
            {"name":"D:","usedPercentage":18}
          ]
        }
        """)
        let volumes = MachineDiskInfo.volumes(from: json)
        XCTAssertEqual(volumes.map(\.name), ["C:", "D:"])
        XCTAssertEqual(volumes[0].resolvedUsedPercent ?? -1, 64.2, accuracy: 0.01)
        XCTAssertEqual(volumes[0].summary, "64% used")
    }

    func testBytesGigabytesAndFreeTotalSummary() throws {
        let json = try JSONValue.parse("""
        {"volumes":[{"name":"System","total":549755813888,"freeBytes":197568495616}]}
        """)
        let volume = try XCTUnwrap(MachineDiskInfo.volumes(from: json).first)
        XCTAssertEqual(volume.totalBytes, 549_755_813_888)
        XCTAssertEqual(volume.freeBytes, 197_568_495_616)
        XCTAssertEqual(volume.summary, "184 GB / 512 GB free")
        XCTAssertEqual(MachineDiskInfo.parseBytes("512 GB"), 549_755_813_888)
        XCTAssertEqual(MachineDiskInfo.parseBytes("1.5 TB"), 1_649_267_441_664)
        XCTAssertEqual(MachineDiskInfo.parsePercent("73%"), 73)
    }

    func testMachinePropertiesDiskFields() {
        let properties = [
            MachineProperty(key: "Disk Size", value: "256 GB"),
            MachineProperty(key: "Disk Free", value: "64 GB"),
            MachineProperty(key: "Site", value: "Demo Lab")
        ]
        let volumes = MachineDiskInfo.volumes(fromProperties: properties)
        XCTAssertEqual(volumes.count, 1)
        XCTAssertEqual(volumes[0].summary, "64 GB / 256 GB free")
    }
}

final class RestartCommandFramingTests: XCTestCase {
    func testRebootCommandUsesDesktopConstant() throws {
        XCTAssertEqual(SHMsg.commandReboot, -1061158879)
        XCTAssertEqual(RemoteRestart.command()["type"] as? Int, -1061158879)
        let frame = PlaneMultiplexer.wrapSession(
            subplane: 4,
            payload: SessionMessages.asyncCommand(conv: "3", command: RemoteRestart.command())
        )
        let json = JSONValue(frame)
        XCTAssertEqual(json["plane"].int, 2)
        XCTAssertEqual(json["payload"]["plane"].int, 4)
        XCTAssertEqual(json["payload"]["payload"]["command"]["type"].int, -1061158879)
        XCTAssertTrue(RemoteRestart.confirmationMessage(machineName: "HQ-DC01").contains("HQ-DC01"))
    }

    func testTerminalRestartFallbackMatchesRemoteOS() {
        XCTAssertEqual(RemoteRestart.terminalCommand(os: .windows), "shutdown /r /t 0\r")
        XCTAssertEqual(RemoteRestart.terminalCommand(os: .mac), "sudo shutdown -r now\n")
        XCTAssertEqual(RemoteRestart.terminalCommand(os: .other), "sudo reboot\n")
    }
}

final class FileTransferModelTests: XCTestCase {
    func testDirectoryListingParsesFilesAndFolders() throws {
        let payload = try JSONValue.parse("""
        {"type":458755,"files":[
          {"name":"Notes","directory":true},
          {"name":"readme.txt","size":2048},
          {"name":"..","directory":true}
        ]}
        """)
        let entries = FileTransferProtocol.parseEntries(payload, currentPath: "C:\\Users\\Public\\Desktop")
        XCTAssertEqual(entries.map(\.name), ["Notes", "readme.txt"])
        XCTAssertEqual(entries[0].path, "C:\\Users\\Public\\Desktop\\Notes")
        XCTAssertTrue(entries[0].isDirectory)
        XCTAssertEqual(entries[1].size, 2048)
    }

    func testUploadDownloadMessageFramingAndProgressState() throws {
        let into = FileTransferProtocol.intoDir("C:\\Windows\\Temp")
        XCTAssertEqual(into["type"] as? Int, SHMsg.ftpIntoDir)
        XCTAssertEqual(into["dir"] as? String, "C:\\Windows\\Temp")

        let request = FileTransferProtocol.requestFile("C:\\Windows\\Temp\\demo.txt")
        XCTAssertEqual(request["type"] as? Int, SHMsg.ftpRequestFile)

        let chunk = FileTransferProtocol.fileData(Data("demo".utf8))
        XCTAssertEqual(chunk["type"] as? Int, SHMsg.ftpFileData)
        XCTAssertEqual(FileTransferProtocol.decodeFileChunk(JSONValue(chunk)), Data("demo".utf8))

        var state = FileTransferState()
        state.phase = .downloading
        state.bytesTransferred = 512
        state.bytesExpected = 1024
        XCTAssertTrue(state.progressLabel.contains("50%"))
        XCTAssertEqual(FileTransferProtocol.parent(of: "C:\\Windows\\Temp"), "C:\\Windows")
        XCTAssertTrue(FileTransferProtocol.limitation.contains("WebTech"))
    }
}

final class MultiSessionManagerTests: XCTestCase {
    func testSwitchingReusesExistingSessionWithoutGrowingCount() throws {
        var manager = MultiSessionManager()
        let first = try manager.open(targetID: "SG_HQ", title: "HQ-DC01")
        _ = try manager.open(targetID: "SG_FS", title: "File-Server")
        XCTAssertEqual(manager.count, 2)

        let again = try manager.open(targetID: "SG_HQ", title: "HQ-DC01")
        XCTAssertEqual(again.targetID, first.targetID)
        XCTAssertEqual(manager.count, 2)
        XCTAssertEqual(manager.sessions.first?.targetID, "SG_HQ")
    }

    func testMaxConcurrentSessionsAndCleanDisconnect() throws {
        var manager = MultiSessionManager()
        for index in 1...4 {
            _ = try manager.open(targetID: "SG_\(index)", title: "Machine \(index)")
        }
        XCTAssertEqual(manager.count, 4)
        XCTAssertFalse(manager.canOpen("SG_5"))
        XCTAssertThrowsError(try manager.open(targetID: "SG_5", title: "Overflow")) { error in
            XCTAssertEqual(error as? MultiSessionError, .limitReached(4))
        }

        manager.close(targetID: "SG_2")
        XCTAssertEqual(manager.count, 3)
        XCTAssertFalse(manager.contains("SG_2"))
        XCTAssertTrue(manager.canOpen("SG_5"))
        _ = try manager.open(targetID: "SG_5", title: "Machine 5")
        XCTAssertEqual(manager.count, 4)

        manager.closeAll()
        XCTAssertEqual(manager.count, 0)
    }
}
