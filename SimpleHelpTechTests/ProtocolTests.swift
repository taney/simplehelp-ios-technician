import XCTest
@testable import SimpleHelpTech

final class SHWBDecoderTests: XCTestCase {
    func testSingleTileRoundTrip() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A])
        let encoded = SHWBDecoder.encodeSingle(x: 128, y: 64, png: png)
        let frame = try SHWBDecoder.decode(encoded)
        XCTAssertEqual(frame.outerPlane, 2)
        XCTAssertEqual(frame.innerPlane, 1)
        XCTAssertEqual(frame.tiles.count, 1)
        XCTAssertEqual(frame.tiles[0].x, 128)
        XCTAssertEqual(frame.tiles[0].y, 64)
        XCTAssertEqual(frame.tiles[0].pngData, png)
        XCTAssertEqual(frame.tiles[0].type, 196631)
    }

    func testBatchTilesRoundTrip() throws {
        let first = Data([1, 2, 3])
        let second = Data([4, 5])
        let encoded = SHWBDecoder.encodeBatch(tiles: [
            (196631, 0, 0, first),
            (196631, 128, 0, second)
        ])
        let frame = try SHWBDecoder.decode(encoded)
        XCTAssertEqual(frame.tiles.count, 2)
        XCTAssertEqual(frame.tiles[1].x, 128)
        XCTAssertEqual(frame.tiles[1].pngData, second)
    }

    func testBatchRejectsTrailingBytes() {
        var encoded = SHWBDecoder.encodeBatch(tiles: [(196631, 0, 0, Data([9]))])
        encoded.append(0x00)
        XCTAssertThrowsError(try SHWBDecoder.decode(encoded)) { error in
            XCTAssertEqual(error as? SHWBDecoderError, .trailingBytes)
        }
    }

    func testRejectsBadMagic() {
        var encoded = SHWBDecoder.encodeSingle(x: 0, y: 0, png: Data([1]))
        encoded[0] = 0x00
        XCTAssertThrowsError(try SHWBDecoder.decode(encoded)) { error in
            XCTAssertEqual(error as? SHWBDecoderError, .badMagic)
        }
    }
}

final class PlaneMultiplexerTests: XCTestCase {
    func testTransactionWrapAndParse() throws {
        let wrapped = PlaneMultiplexer.wrapTransaction(conv: 7, request: ["type": 13000])
        let data = try JSONDict.encode(wrapped)
        let json = try JSONValue.parse(data)
        let envelope = PlaneMultiplexer.parseEnvelope(json)
        XCTAssertEqual(envelope?.plane, 0)
        XCTAssertEqual(envelope?.payload["type"].int, SHMsg.mtWrap)
        XCTAssertEqual(envelope?.payload["conv"].int, 7)
        XCTAssertEqual(envelope?.payload["payload"]["type"].int, 13000)

        let response = try JSONValue.parse(#"{"plane":0,"payload":{"conv":7,"payload":{"machines":[]}}}"#)
        let parsed = PlaneMultiplexer.parsePlane0Response(response["payload"])
        XCTAssertEqual(parsed?.conv, 7)
        XCTAssertEqual(parsed?.payload["machines"].array?.count, 0)
    }

    func testSessionNesting() throws {
        let wrapped = PlaneMultiplexer.wrapSession(subplane: 1, payload: ["type": 196624, "continuousSend": true])
        let json = JSONValue(wrapped)
        XCTAssertEqual(json["plane"].int, 2)
        XCTAssertEqual(json["payload"]["plane"].int, 1)
        XCTAssertEqual(json["payload"]["payload"]["type"].int, 196624)
    }

    func testNotificationEnvelope() throws {
        let json = try JSONValue.parse(#"{"plane":1,"payload":{"type":10001000}}"#)
        let envelope = PlaneMultiplexer.parseEnvelope(json)
        XCTAssertEqual(envelope?.plane, 1)
        XCTAssertEqual(envelope?.payload["type"].int, SHPC.notifyListChanged)
    }
}

final class JavaKeyMapperTests: XCTestCase {
    func testSpecialKeys() {
        XCTAssertEqual(JavaKeyMapper.vk(forSpecial: "Escape"), 27)
        XCTAssertEqual(JavaKeyMapper.vk(forSpecial: "Tab"), 9)
        XCTAssertEqual(JavaKeyMapper.vk(forSpecial: "ArrowLeft"), 37)
        XCTAssertEqual(JavaKeyMapper.vk(forSpecial: "F1"), 112)
        XCTAssertEqual(JavaKeyMapper.vk(forSpecial: "F12"), 123)
        XCTAssertEqual(JavaKeyMapper.vk(forSpecial: "F13"), 61440)
        XCTAssertEqual(JavaKeyMapper.vk(forCharacter: "a"), 65)
        XCTAssertEqual(JavaKeyMapper.vk(forCharacter: "7"), 55)
    }

    func testMappedAndUnicodeMessages() {
        let mapped = JavaKeyMapper.mappedKeyMessage(javaKeycode: 27, pressed: true, modifier: 2, andRelease: true)
        XCTAssertEqual(mapped["preferMappedMode"] as? Bool, false)
        XCTAssertEqual(mapped["javaKeycode"] as? Int, 27)
        XCTAssertEqual(mapped["characterTyped"] as? Int, 65535)
        XCTAssertEqual(mapped["modifier"] as? Int, 2)

        let unicode = JavaKeyMapper.unicodeKeyMessage(codePoint: 0x1F600, pressed: true, andRelease: true)
        XCTAssertEqual(unicode["preferMappedMode"] as? Bool, true)
        XCTAssertEqual(unicode["javaKeycode"] as? Int, 0)
        XCTAssertEqual(unicode["characterTyped"] as? Int, 0x1F600)
    }
}

final class AuthHandshakePayloadTests: XCTestCase {
    func testLoginAndMFAPayloads() throws {
        let login = AuthPayloads.login(username: "tech", password: "secret")
        XCTAssertEqual(login["username"] as? String, "tech")
        XCTAssertEqual(login["password"] as? String, "secret")
        XCTAssertTrue(AuthPayloads.mfaStart().isEmpty)
        XCTAssertEqual(AuthPayloads.mfaSubmit(code: "123456")["code"] as? String, "123456")
        XCTAssertEqual(AuthPayloads.resetPassword("abcd1234")["newPassword"] as? String, "abcd1234")
    }

    func testHandshakeEncodesNullCredentials() throws {
        let payload = PlaneMultiplexer.handshakePayload(sessionToken: "abc123")
        let data = try JSONDict.encode(payload)
        let json = try JSONValue.parse(data)
        XCTAssertEqual(json["credentials"]["username"], .null)
        XCTAssertEqual(json["credentials"]["password"], .null)
        XCTAssertEqual(json["credentials"]["sessionToken64"].string, "abc123")
    }

    func testRememberedDeviceReply() throws {
        let payload = PlaneMultiplexer.rememberedDeviceReply(key: nil)
        let json = JSONValue(payload)
        XCTAssertEqual(json["key"], .null)
        XCTAssertEqual(json["os"].string, "iOS (WebTech)")
    }
}

final class MockWebSocketTransport: WebSocketTransporting {
    var onOpen: ((String?) -> Void)?
    var onClose: ((Int, String) -> Void)?
    var onComplete: ((Error?) -> Void)?
    var sent: [String] = []
    private var incoming: [WebSocketIncoming] = []
    private var waiters: [CheckedContinuation<WebSocketIncoming, Error>] = []

    func resume() {
        onOpen?(nil)
    }

    func send(text: String) async throws {
        sent.append(text)
    }

    func receive() async throws -> WebSocketIncoming {
        if !incoming.isEmpty {
            return incoming.removeFirst()
        }
        return try await withCheckedThrowingContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func enqueue(_ message: WebSocketIncoming) {
        if waiters.isEmpty {
            incoming.append(message)
        } else {
            waiters.removeFirst().resume(returning: message)
        }
    }

    func cancel() {
        fail(AuthError.transport("cancelled"))
    }

    func fail(_ error: Error) {
        waiters.forEach { $0.resume(throwing: error) }
        waiters.removeAll()
    }
}

final class WebSocketHandshakeTests: XCTestCase {
    func testOpenSendsCredentialsThenMetadataThenMachineList() async throws {
        let mock = MockWebSocketTransport()
        let socket = WebTechSocket(
            url: URL(string: "wss://hpconnect.me/")!,
            serverURL: URL(string: "https://hpconnect.me")!,
            host: "hpconnect.me",
            transportFactory: { _ in mock }
        )
        let ready = expectation(description: "metadata")
        let delegate = HandshakeTestDelegate(ready: ready)
        socket.delegate = delegate
        socket.connect(sessionToken: "session-token-value", tokenSource: "cookie")

        try await waitUntil(timeout: 1) { mock.sent.count == 1 }
        let credentials = try JSONValue.parse(mock.sent[0])
        XCTAssertEqual(credentials["credentials"]["sessionToken64"].string, "session-token-value")
        XCTAssertEqual(credentials["credentials"]["username"], .null)

        mock.enqueue(.text(#"{"code":1}"#))
        mock.enqueue(.text(#"{"transientTechUser":{"uniqueID":1,"displayName":"Taney","username":"taney","emailAddress":"","permissions":{"canRemoteAccess":true,"canRemoteSupport":true}}}"#))
        await fulfillment(of: [ready], timeout: 1)
        XCTAssertEqual(delegate.username, "taney")

        let machineList = PlaneMultiplexer.wrapTransaction(conv: 0, request: ["type": SHMsg.getMachineList])
        try await socket.sendJSON(machineList)
        XCTAssertEqual(mock.sent.count, 2)
        let listRequest = try JSONValue.parse(mock.sent[1])
        XCTAssertEqual(listRequest["plane"].int, 0)
        XCTAssertEqual(listRequest["payload"]["payload"]["type"].int, SHMsg.getMachineList)
        socket.close()
    }

    private func waitUntil(timeout: TimeInterval, condition: @escaping () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Condition not met before timeout")
    }
}

private final class HandshakeTestDelegate: WebTechSocketDelegate {
    let ready: XCTestExpectation
    var username: String?

    init(ready: XCTestExpectation) {
        self.ready = ready
    }

    func socketDidBecomeReady(_ socket: WebTechSocket, user: JSONValue) {
        username = user["username"].string
        ready.fulfill()
    }

    func socket(_ socket: WebTechSocket, didReceiveJSON value: JSONValue) {}
    func socket(_ socket: WebTechSocket, didReceiveBinary data: Data) {}
    func socket(_ socket: WebTechSocket, didChangeState state: WebTechSocketState, detail: String) {}
    func socketDidRequirePasswordReset(_ socket: WebTechSocket) {}
}

final class AuthClientRequestTests: XCTestCase {
    func testAuthRequestSetsConnectionClose() {
        let url = URL(string: "https://hpconnect.me/auth/v1/account/login")!
        let request = AuthClient.makeRequest(url: url, method: "POST", body: Data("{}".utf8))
        XCTAssertEqual(request.value(forHTTPHeaderField: "Connection"), "close")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
    }
}

@MainActor
final class SessionConnectTests: XCTestCase {
    func testTappingMachineCreatesSessionAndSendsConnectTo() async throws {
        let model = AppModel()
        let machine = RemoteMachine(
            machineID: "SG_GJLADC1",
            name: "GJLADC1 - Domain Controller (Primary)",
            online: true,
            sessionCount: 0,
            os: "Windows",
            consoleUser: "admin",
            groups: ["Servers"],
            hostname: "GJLADC1",
            wanIP: ""
        )

        model.connect(to: machine)

        XCTAssertEqual(model.sessionLaunch?.targetID, "SG_GJLADC1")
        XCTAssertEqual(model.sessionLaunch?.title, machine.displayName)
        XCTAssertEqual(model.localSessions.count, 1)
        XCTAssertEqual(model.localSessions.first?.targetID, "SG_GJLADC1")

        let mock = MockWebSocketTransport()
        let session = SessionClient(
            launch: model.sessionLaunch!,
            settings: model.settings,
            auth: model.authClient,
            urlSession: model.urlSession,
            transportFactory: { _ in mock }
        )
        session.connect()

        try await waitUntil(timeout: 1) { mock.sent.count >= 1 }
        mock.enqueue(.text(#"{"code":1}"#))
        mock.enqueue(.text(#"{"transientTechUser":{"uniqueID":1,"displayName":"Taney","username":"taney","emailAddress":"","permissions":{"canRemoteAccess":true,"canRemoteSupport":true}}}"#))

        try await waitUntil(timeout: 2) {
            mock.sent.contains { text in
                guard let json = try? JSONValue.parse(text) else { return false }
                return json["plane"].int == 0 && json["payload"]["payload"]["type"].int == SHMsg.connectToMachine
            }
        }
        let connectFrame = try XCTUnwrap(mock.sent.compactMap { try? JSONValue.parse($0) }.first {
            $0["payload"]["payload"]["type"].int == SHMsg.connectToMachine
        })
        XCTAssertEqual(connectFrame["payload"]["payload"]["machineID"].string, "SG_GJLADC1")
        session.disconnect()
    }

    private func waitUntil(timeout: TimeInterval, condition: @escaping () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Condition not met before timeout")
    }
}

@MainActor
final class ConsoleReconnectTests: XCTestCase {
    func testBackgroundAbortReconnectsWithoutStickingOnErrorBanner() async throws {
        var mocks: [MockWebSocketTransport] = []
        let settings = SettingsStore()
        let auth = AuthClient(serverURL: settings.normalizedServerURL)
        let console = ConsoleClient(
            settings: settings,
            auth: auth,
            urlSession: CookieSession.makeURLSession(),
            transportFactory: { _ in
                let mock = MockWebSocketTransport()
                mocks.append(mock)
                return mock
            }
        )
        console.machines = [
            RemoteMachine(
                machineID: "SG_HAND",
                name: "HAND-PAINTERS",
                online: true,
                sessionCount: 0,
                os: "Windows",
                consoleUser: "",
                groups: [],
                hostname: "HAND-PAINTERS",
                wanIP: ""
            )
        ]

        console.connect()
        try await waitUntil(timeout: 1) { mocks.count == 1 && mocks[0].sent.count >= 1 }
        mocks[0].enqueue(.text(#"{"code":1}"#))
        mocks[0].enqueue(.text(#"{"transientTechUser":{"uniqueID":1,"displayName":"Taney","username":"taney","emailAddress":"","permissions":{"canRemoteAccess":true,"canRemoteSupport":true}}}"#))
        try await waitUntil(timeout: 2) { console.isReady }

        let abort = NSError(
            domain: NSPOSIXErrorDomain,
            code: 53,
            userInfo: [NSLocalizedDescriptionKey: "The operation couldn't be completed. Software caused connection abort"]
        )
        console.noteLifecyclePause()
        console.suspendForBackground()
        mocks[0].fail(abort)

        XCTAssertNil(console.lastError)
        XCTAssertTrue(console.isPaused)
        XCTAssertFalse(console.connectionDetail.localizedCaseInsensitiveContains("abort"))
        XCTAssertFalse(console.connectionDetail.localizedCaseInsensitiveContains("error"))
        XCTAssertEqual(console.machines.count, 1)

        console.resumeAfterForeground()
        XCTAssertTrue(console.isReconnecting)
        XCTAssertNil(console.lastError)
        XCTAssertEqual(console.machines.first?.displayName, "HAND-PAINTERS")

        try await waitUntil(timeout: 1) { mocks.count == 2 && mocks[1].sent.count >= 1 }
        mocks[1].enqueue(.text(#"{"code":1}"#))
        mocks[1].enqueue(.text(#"{"transientTechUser":{"uniqueID":1,"displayName":"Taney","username":"taney","emailAddress":"","permissions":{"canRemoteAccess":true,"canRemoteSupport":true}}}"#))
        try await waitUntil(timeout: 2) { console.isReady }
        XCTAssertNil(console.lastError)
        XCTAssertFalse(console.isPaused)
        XCTAssertEqual(console.machines.count, 1)
        console.disconnect()
    }

    func testAppModelBackgroundDoesNotSurfaceAbortBanner() {
        let model = AppModel()
        model.isAuthenticated = true
        model.console.machines = [
            RemoteMachine(
                machineID: "SG_1",
                name: "GJLATS1 - Terminal Server",
                online: true,
                sessionCount: 0,
                os: "Windows",
                consoleUser: "",
                groups: [],
                hostname: "",
                wanIP: ""
            )
        ]
        model.handleScenePhase(.inactive)
        model.handleScenePhase(.background)
        XCTAssertTrue(model.console.isPaused)
        XCTAssertNil(model.console.lastError)
        XCTAssertFalse(model.console.connectionDetail.localizedCaseInsensitiveContains("abort"))
        XCTAssertEqual(model.console.machines.count, 1)
    }

    private func waitUntil(timeout: TimeInterval, condition: @escaping () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Condition not met before timeout")
    }
}

final class WebSocketRequestBuilderTests: XCTestCase {
    func testOriginHeaderUsesHTTPSForDefaultServer() {
        let server = URL(string: "https://hpconnect.me")!
        let websocket = URL(string: "wss://hpconnect.me/")!
        let request = WebSocketRequestBuilder.makeRequest(websocketURL: websocket, serverURL: server, sessionToken: nil)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), "https://hpconnect.me")
        XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
    }

    func testOriginHeaderKeepsNonDefaultPort() {
        let server = URL(string: "https://help.example.com:8443")!
        XCTAssertEqual(WebSocketRequestBuilder.originHeaderValue(for: server), "https://help.example.com:8443")
    }

    func testOriginHeaderUsesHTTPForWS() {
        let server = URL(string: "http://192.168.1.10:8080")!
        XCTAssertEqual(WebSocketRequestBuilder.originHeaderValue(for: server), "http://192.168.1.10:8080")
    }

    func testCookieHeaderWhenTokenPresent() {
        let server = URL(string: "https://hpconnect.me")!
        let websocket = URL(string: "wss://hpconnect.me/")!
        let request = WebSocketRequestBuilder.makeRequest(
            websocketURL: websocket,
            serverURL: server,
            sessionToken: "session-token-value"
        )
        XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), "https://hpconnect.me")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "shelp-tc-sessionid=session-token-value")
    }
}

final class KeychainStoreTests: XCTestCase {
    private var store: KeychainStore!

    override func setUp() {
        super.setUp()
        store = KeychainStore(service: "me.hpconnect.SimpleHelpTech.tests.\(UUID().uuidString)")
    }

    override func tearDown() {
        store.deleteCredentials()
        store.deleteMachinePassword(machineID: "SG_TEST")
        store.deleteSessionToken()
        super.tearDown()
    }

    func testSaveLoadUpdateAndDeleteCredentials() {
        XCTAssertNil(store.readCredentials())

        let first = StoredCredentials(serverURL: "https://hpconnect.me", username: "taney", password: "secret-1")
        XCTAssertTrue(store.saveCredentials(first))
        XCTAssertEqual(store.readCredentials(), first)

        let updated = StoredCredentials(serverURL: "https://hpconnect.me", username: "taney", password: "secret-2")
        XCTAssertTrue(store.saveCredentials(updated))
        XCTAssertEqual(store.readCredentials()?.password, "secret-2")

        store.deleteCredentials()
        XCTAssertNil(store.readCredentials())
    }

    func testMachinePasswordSaveLoadDelete() {
        XCTAssertNil(store.readMachinePassword(machineID: "SG_TEST"))
        XCTAssertTrue(store.saveMachinePassword("machine-secret", machineID: "SG_TEST"))
        XCTAssertEqual(store.readMachinePassword(machineID: "SG_TEST"), "machine-secret")
        XCTAssertTrue(store.saveMachinePassword("machine-secret-2", machineID: "SG_TEST"))
        XCTAssertEqual(store.readMachinePassword(machineID: "SG_TEST"), "machine-secret-2")
        store.deleteMachinePassword(machineID: "SG_TEST")
        XCTAssertNil(store.readMachinePassword(machineID: "SG_TEST"))
    }
}

final class MachineGroupingTests: XCTestCase {
    func testGroupsByFullPathAndPutsUngroupedLast() {
        let machines = [
            machine("SG_2", name: "Beta", groups: ["Advisent", "AZ"], online: true),
            machine("SG_1", name: "Alpha", groups: ["Regency Park", "Remote"], online: false),
            machine("SG_3", name: "Solo", groups: [], online: true),
            machine("SG_4", name: "Gamma", groups: ["Advisent", "AZ"], online: true)
        ]
        let sections = MachineGrouping.sections(from: MachineGrouping.filteredMachines(machines, search: "", onlineOnly: false))
        XCTAssertEqual(sections.map(\.title), ["Advisent / AZ", "Regency Park / Remote", "Ungrouped"])
        XCTAssertEqual(sections[0].badge, "2 / 2")
        XCTAssertEqual(sections[1].badge, "0 / 1")
        XCTAssertEqual(sections[2].machines.map(\.displayName), ["Solo"])
    }

    func testSearchFiltersAndExpandsMatchingGroups() {
        let machines = [
            machine("SG_1", name: "GJLADC1", groups: ["Regency Park", "Remote"], online: true),
            machine("SG_2", name: "HAND-PAINTERS", groups: ["Advisent", "AZ"], online: true)
        ]
        let filtered = MachineGrouping.filteredMachines(machines, search: "HAND", onlineOnly: false)
        let sections = MachineGrouping.sections(from: filtered)
        XCTAssertEqual(sections.map(\.title), ["Advisent / AZ"])

        let collapsed: Set<String> = ["Advisent / AZ", "Regency Park / Remote"]
        XCTAssertTrue(
            MachineGrouping.isExpanded(
                path: "Advisent / AZ",
                collapsed: collapsed,
                search: "HAND",
                matchingPaths: Set(sections.map(\.path))
            )
        )
        XCTAssertFalse(
            MachineGrouping.isExpanded(
                path: "Regency Park / Remote",
                collapsed: collapsed,
                search: "",
                matchingPaths: ["Regency Park / Remote"]
            )
        )
    }

    func testCollapseStatePersistsAndSmartDefaultCollapsesManyGroups() {
        let suite = "MachineGroupingTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)

        XCTAssertNil(MachineGrouping.loadCollapsedPaths(defaults: defaults))
        let many = (0..<9).map { MachineGroupSection(path: "Group \($0)", machines: []) }
        XCTAssertEqual(MachineGrouping.defaultCollapsedPaths(for: many).count, 9)
        XCTAssertTrue(MachineGrouping.defaultCollapsedPaths(for: Array(many.prefix(3))).isEmpty)

        MachineGrouping.saveCollapsedPaths(["Advisent / AZ"], defaults: defaults)
        XCTAssertEqual(MachineGrouping.loadCollapsedPaths(defaults: defaults), ["Advisent / AZ"])
        defaults.removePersistentDomain(forName: suite)
    }

    private func machine(_ id: String, name: String, groups: [String], online: Bool) -> RemoteMachine {
        RemoteMachine(
            machineID: id,
            name: name,
            online: online,
            sessionCount: 0,
            os: "Windows",
            consoleUser: "",
            groups: groups,
            hostname: name,
            wanIP: ""
        )
    }
}
