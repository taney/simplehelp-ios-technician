import UIKit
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

final class FakeBackgroundTasks: BackgroundTaskHolding {
    private(set) var beginCount = 0
    private(set) var endCount = 0

    func begin(name: String, expiration: @escaping () -> Void) -> Int {
        beginCount += 1
        return beginCount
    }

    func end(_ identifier: Int) {
        endCount += 1
    }
}

final class MockWebSocketTransport: WebSocketTransporting, @unchecked Sendable {
    var onOpen: ((String?) -> Void)?
    var onClose: ((Int, String) -> Void)?
    var onComplete: ((Error?) -> Void)?
    private let lock = NSLock()
    private var sentFrames: [String] = []
    private var incoming: [WebSocketIncoming] = []
    private var waiters: [CheckedContinuation<WebSocketIncoming, Error>] = []
    private var closed = false

    var sent: [String] {
        lock.lock()
        defer { lock.unlock() }
        return sentFrames
    }

    func resume() {
        onOpen?(nil)
    }

    func send(text: String) async throws {
        lock.lock()
        sentFrames.append(text)
        lock.unlock()
    }

    func receive() async throws -> WebSocketIncoming {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            if closed {
                lock.unlock()
                continuation.resume(throwing: AuthError.transport("cancelled"))
                return
            }
            if !incoming.isEmpty {
                let message = incoming.removeFirst()
                lock.unlock()
                continuation.resume(returning: message)
                return
            }
            waiters.append(continuation)
            lock.unlock()
        }
    }

    func enqueue(_ message: WebSocketIncoming) {
        lock.lock()
        if waiters.isEmpty {
            incoming.append(message)
            lock.unlock()
        } else {
            let waiter = waiters.removeFirst()
            lock.unlock()
            waiter.resume(returning: message)
        }
    }

    func ping() async -> TimeInterval? {
        0.02
    }

    func cancel() {
        fail(AuthError.transport("cancelled"))
    }

    func fail(_ error: Error) {
        lock.lock()
        closed = true
        let pending = waiters
        waiters.removeAll()
        lock.unlock()
        pending.forEach { $0.resume(throwing: error) }
    }
}

final class WebSocketHandshakeTests: XCTestCase {
    override func setUp() {
        super.setUp()
        executionTimeAllowance = 20
    }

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
    override func setUp() {
        super.setUp()
        executionTimeAllowance = 20
    }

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

    func testTerminalStartsOnlyAfterPasswordOKAndSplitLayoutToggles() async throws {
        let (session, mock) = try await connectedSession()
        session.startTerminalIfNeeded()
        XCTAssertFalse(mock.sent.contains { text in
            (try? JSONValue.parse(text))?["payload"]["payload"]["type"].int == SHMsg.terminalNew
        })

        mock.enqueue(.text(#"{"plane":2,"payload":{"machineID":"SG_GJLADC1"}}"#))
        mock.enqueue(.text(#"{"plane":2,"payload":{"plane":0,"payload":{"type":-1412623820}}}"#))

        try await waitUntil(timeout: 2) {
            mock.sent.contains { text in
                guard let json = try? JSONValue.parse(text) else { return false }
                return json["plane"].int == 2
                    && json["payload"]["plane"].int == 5
                    && json["payload"]["payload"]["type"].int == SHMsg.terminalNew
            }
        }

        mock.enqueue(.text(#"{"plane":2,"payload":{"plane":5,"payload":{"type":655363,"data":"C:\\>"}}}"#))
        try await waitUntil(timeout: 2) { session.terminalBytesReceived > 0 }
        XCTAssertGreaterThan(session.terminalBytesReceived, 0)
        XCTAssertEqual(session.terminal.grid[0][0].character, "C")

        session.openSplitTerminal()
        XCTAssertEqual(session.layoutMode, .split)
        XCTAssertTrue(session.splitTerminal)
        session.openTerminal()
        XCTAssertEqual(session.layoutMode, .terminal)
        session.showDesktop()
        XCTAssertEqual(session.layoutMode, .desktop)
        session.disconnect()
    }

    func testCADHandshakeSendsFollowUpAfterElevationReply() async throws {
        let (session, mock) = try await connectedSession()
        mock.enqueue(.text(#"{"plane":2,"payload":{"machineID":"SG_GJLADC1"}}"#))
        mock.enqueue(.text(#"{"plane":2,"payload":{"plane":0,"payload":{"type":-1412623820}}}"#))
        try await waitUntil(timeout: 2) {
            mock.sent.contains { text in
                (try? JSONValue.parse(text))?["payload"]["payload"]["type"].int == SHMsg.terminalNew
            }
        }

        session.sendCAD()
        try await waitUntil(timeout: 2) {
            mock.sent.contains { text in
                guard let json = try? JSONValue.parse(text) else { return false }
                return json["payload"]["plane"].int == 4
                    && json["payload"]["payload"]["command"]["type"].int == SHMsg.requestElevationAndRun
            }
        }
        let step1 = try XCTUnwrap(mock.sent.compactMap { try? JSONValue.parse($0) }.last {
            $0["payload"]["payload"]["command"]["type"].int == SHMsg.requestElevationAndRun
        })
        let conv = try XCTUnwrap(step1["payload"]["payload"]["conv"].string)
        mock.enqueue(.text(#"{"plane":2,"payload":{"plane":4,"payload":{"conv":"\#(conv)","command":{"type":65558,"command":{"type":-1061158876}}}}}"#))

        try await waitUntil(timeout: 5) {
            mock.sent.contains { text in
                guard let json = try? JSONValue.parse(text) else { return false }
                return json["payload"]["plane"].int == 4
                    && json["payload"]["payload"]["command"]["type"].int == SHMsg.commandDoControlAltDelete
                    && json["payload"]["payload"]["conv"].string != conv
            }
        }
        session.disconnect()
    }

    private func connectedSession() async throws -> (SessionClient, MockWebSocketTransport) {
        let model = AppModel()
        let machine = RemoteMachine(
            machineID: "SG_GJLADC1",
            name: "GJLADC1",
            online: true,
            sessionCount: 0,
            os: "Windows 11",
            consoleUser: "admin",
            groups: ["Servers"],
            hostname: "GJLADC1",
            wanIP: ""
        )
        model.connect(to: machine)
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
                (try? JSONValue.parse(text))?["payload"]["payload"]["type"].int == SHMsg.connectToMachine
            }
        }
        return (session, mock)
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
    override func setUp() {
        super.setUp()
        executionTimeAllowance = 20
    }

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
        console.setMachinesForTesting([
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
        ])

        console.connect()
        try await waitUntil(timeout: 1) { mocks.count == 1 && mocks[0].sent.count >= 1 }
        guard mocks.count == 1 else {
            XCTFail("Console mock transport was not created")
            return
        }
        mocks[0].enqueue(.text(#"{"code":1}"#))
        mocks[0].enqueue(.text(#"{"transientTechUser":{"uniqueID":1,"displayName":"Taney","username":"taney","emailAddress":"","permissions":{"canRemoteAccess":true,"canRemoteSupport":true}}}"#))
        try await waitUntil(timeout: 2) { console.isReady }
        replyToPendingListRequests(mocks[0])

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
        guard mocks.count == 2 else {
            XCTFail("Reconnect mock transport was not created")
            return
        }
        mocks[1].enqueue(.text(#"{"code":1}"#))
        mocks[1].enqueue(.text(#"{"transientTechUser":{"uniqueID":1,"displayName":"Taney","username":"taney","emailAddress":"","permissions":{"canRemoteAccess":true,"canRemoteSupport":true}}}"#))
        try await waitUntil(timeout: 2) { console.isReady }
        replyToPendingListRequests(mocks[1])
        XCTAssertNil(console.lastError)
        XCTAssertFalse(console.isPaused)
        XCTAssertEqual(console.machines.count, 1)
        console.disconnect()
    }

    private func replyToPendingListRequests(_ mock: MockWebSocketTransport) {
        for text in mock.sent {
            guard let json = try? JSONValue.parse(text),
                  json["plane"].int == 0,
                  let conv = json["payload"]["conv"].int else { continue }
            mock.enqueue(.text(#"{"plane":0,"payload":{"conv":\#(conv),"payload":{"machines":[],"customers":[],"sessions":[]}}}"#))
        }
    }

    func testAppModelBackgroundDoesNotSurfaceAbortBanner() {
        let clock = ManualSessionClock()
        let backgroundTasks = FakeBackgroundTasks()
        let model = AppModel(clock: clock, backgroundTasks: backgroundTasks)
        model.isAuthenticated = true
        model.console.setMachinesForTesting([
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
        ])
        model.backgroundHoldSeconds = 30
        model.handleScenePhase(.inactive)
        XCTAssertFalse(model.console.isPaused)
        model.handleScenePhase(.background)
        XCTAssertEqual(backgroundTasks.beginCount, 1)
        XCTAssertFalse(model.console.isPaused)
        let waiterDeadline = Date().addingTimeInterval(1)
        while Date() < waiterDeadline, clock.pendingWaiterCount == 0 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertGreaterThan(clock.pendingWaiterCount, 0)
        clock.advance(30)
        let pauseDeadline = Date().addingTimeInterval(1)
        while Date() < pauseDeadline, !model.console.isPaused {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertTrue(model.console.isPaused)
        XCTAssertEqual(backgroundTasks.endCount, 1)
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
        CookieSession.persistToken("session-token-value", for: server)
        let request = WebSocketRequestBuilder.makeRequest(
            websocketURL: websocket,
            serverURL: server,
            sessionToken: "session-token-value"
        )
        XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), "https://hpconnect.me")
        XCTAssertTrue(request.value(forHTTPHeaderField: "Cookie")?.contains("shelp-tc-sessionid=session-token-value") == true)
        CookieSession.clearSessionCookie(for: server)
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
        store.deleteCookies(host: "hpconnect.me")
        store.deleteVault(machineID: "SG_TEST")
        store.deleteIntegrationAPIToken()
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

    func testCookieAndTOTPDeviceTokenPersistence() {
        store.saveDeviceKey("device-secret", host: "HPConnect.me")
        XCTAssertEqual(store.readDeviceKey(host: "hpconnect.me"), "device-secret")
        store.saveDeviceKey("user-secret", server: "hpconnect.me", username: "Taney")
        XCTAssertEqual(store.readDeviceKey(server: "HPConnect.me", username: "taney"), "user-secret")
        XCTAssertEqual(store.readDeviceKey(host: "hpconnect.me"), "device-secret")
        let firstID = store.stableDeviceIdentifier()
        XCTAssertFalse(firstID.isEmpty)
        XCTAssertEqual(store.stableDeviceIdentifier(), firstID)

        let cookies = [
            StoredCookie(cookie: HTTPCookie(properties: [
                .name: "shelp-tc-sessionid",
                .value: "session-1",
                .domain: "hpconnect.me",
                .path: "/"
            ])!),
            StoredCookie(cookie: HTTPCookie(properties: [
                .name: "shelp-trusted-device",
                .value: "trusted-1",
                .domain: "hpconnect.me",
                .path: "/"
            ])!)
        ]
        XCTAssertTrue(store.saveCookies(cookies, host: "hpconnect.me"))
        let loaded = store.readCookies(host: "HPConnect.me")
        XCTAssertEqual(Set(loaded.map(\.name)), ["shelp-tc-sessionid", "shelp-trusted-device"])

        store.deleteCredentials()
        XCTAssertEqual(store.readDeviceKey(host: "hpconnect.me"), "device-secret")
        XCTAssertEqual(store.readCookies(host: "hpconnect.me").count, 2)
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

    func testSlashSeparatedGroupsBuildNestedTreeWithAggregateCounts() {
        let machines = [
            machine("SG_1", name: "FS01", groups: ["CWDL - CWDL CPAs / Servers"], online: true),
            machine("SG_2", name: "FS02", groups: ["CWDL - CWDL CPAs", "Servers"], online: false),
            machine("SG_3", name: "PC01", groups: ["CWDL - CWDL CPAs / Workstations"], online: true),
            machine("SG_4", name: "Direct", groups: ["CWDL - CWDL CPAs"], online: true)
        ]
        let tree = MachineGrouping.tree(from: machines)
        XCTAssertEqual(tree.map(\.name), ["CWDL - CWDL CPAs"])
        XCTAssertEqual(tree[0].badge, "3 / 4")
        XCTAssertEqual(tree[0].machines.map(\.displayName), ["Direct"])
        XCTAssertEqual(tree[0].children.map(\.name), ["Servers", "Workstations"])
        XCTAssertEqual(tree[0].children[0].path, "CWDL - CWDL CPAs / Servers")
        XCTAssertEqual(tree[0].children[0].badge, "1 / 2")
        XCTAssertEqual(tree[0].children[1].badge, "1 / 1")

        let collapsed: Set<String> = ["CWDL - CWDL CPAs"]
        let collapsedRows = MachineGrouping.visibleRows(
            nodes: tree,
            collapsed: collapsed,
            search: "",
            matchingPaths: Set(MachineGrouping.allPaths(in: tree))
        )
        XCTAssertEqual(collapsedRows.count, 1)

        let searchRows = MachineGrouping.visibleRows(
            nodes: MachineGrouping.tree(from: MachineGrouping.filteredMachines(machines, search: "FS01", onlineOnly: false)),
            collapsed: collapsed,
            search: "FS01",
            matchingPaths: Set(MachineGrouping.allPaths(in: MachineGrouping.tree(from: MachineGrouping.filteredMachines(machines, search: "FS01", onlineOnly: false))))
        )
        XCTAssertTrue(searchRows.contains { row in
            if case .folder(let node) = row { return node.name == "Servers" }
            return false
        })
        XCTAssertEqual(MachineGrouping.ancestorPaths(of: "CWDL - CWDL CPAs / Servers"), ["CWDL - CWDL CPAs"])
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

@MainActor
final class SessionInputProtocolTests: XCTestCase {
    func testMouseFramesUseNativeButtonAndIntegerPoints() throws {
        let move = try encodedSession(subplane: 0, payload: SessionMessages.mouseMove(x: 100, y: 200))
        XCTAssertEqual(move["plane"].int, 2)
        XCTAssertEqual(move["payload"]["plane"].int, 0)
        XCTAssertEqual(move["payload"]["payload"]["type"].int, 131073)
        XCTAssertEqual(move["payload"]["payload"]["point"]["x"].int, 100)
        XCTAssertEqual(move["payload"]["payload"]["point"]["y"].int, 200)

        let down = try encodedSession(subplane: 0, payload: SessionMessages.mouseButton(down: true, button: 1024, native: 0, x: 100, y: 200))
        XCTAssertEqual(down["payload"]["payload"]["type"].int, 131074)
        XCTAssertEqual(down["payload"]["payload"]["button"].int, 1024)
        XCTAssertEqual(down["payload"]["payload"]["nativebutton"].int, 0)
        XCTAssertEqual(down["payload"]["payload"]["point"]["x"].int, 100)

        let up = try encodedSession(subplane: 0, payload: SessionMessages.mouseButton(down: false, button: 4096, native: 2, x: 40, y: 50))
        XCTAssertEqual(up["payload"]["payload"]["type"].int, 131075)
        XCTAssertEqual(up["payload"]["payload"]["button"].int, 4096)
        XCTAssertEqual(up["payload"]["payload"]["nativebutton"].int, 2)

        let wheel = try encodedSession(subplane: 0, payload: SessionMessages.mouseWheel(-1))
        XCTAssertEqual(wheel["payload"]["payload"]["type"].int, 131076)
        XCTAssertEqual(wheel["payload"]["payload"]["amount"].int, -1)
    }

    func testWindowsUsesVKWindowsAndMacUsesVKMeta() {
        XCTAssertEqual(JavaKeyMapper.superKeyCode(osName: "Windows 11 Pro"), 524)
        XCTAssertEqual(JavaKeyMapper.superKeyLabel(osName: "Windows 11"), "Win")
        XCTAssertEqual(JavaKeyMapper.superKeyCode(osName: "macOS Sonoma"), 157)
        XCTAssertEqual(JavaKeyMapper.superKeyLabel(osName: "Mac OS X"), "Cmd")
        XCTAssertEqual(RemoteOSKind.detect("").superKeyCode, 524)
    }

    func testSoftKeyboardPrintableAndSpecialKeys() {
        let printable = JavaKeyMapper.unicodeKeyMessage(codePoint: 65, pressed: true, modifier: 4, andRelease: true)
        XCTAssertEqual(printable["type"] as? Int, 65536)
        XCTAssertEqual(printable["preferMappedMode"] as? Bool, true)
        XCTAssertEqual(printable["characterTyped"] as? Int, 65)
        XCTAssertEqual(printable["javaKeycode"] as? Int, 0)
        XCTAssertEqual(printable["nativeKeycode"] as? Int, -1)
        XCTAssertEqual(printable["andRelease"] as? Bool, true)
        XCTAssertEqual(printable["modifier"] as? Int, 4)

        let backspace = JavaKeyMapper.mappedKeyMessage(javaKeycode: 8, pressed: true, modifier: 0, andRelease: true)
        XCTAssertEqual(backspace["preferMappedMode"] as? Bool, false)
        XCTAssertEqual(backspace["javaKeycode"] as? Int, 8)
        XCTAssertEqual(backspace["characterTyped"] as? Int, 65535)

        let enter = JavaKeyMapper.mappedKeyMessage(javaKeycode: 10, pressed: true, modifier: 0, andRelease: true)
        XCTAssertEqual(enter["javaKeycode"] as? Int, 10)
        XCTAssertEqual(enter["andRelease"] as? Bool, true)
    }

    func testTerminalFramesAndOutputDecoding() throws {
        let start = try encodedSession(subplane: 5, payload: SessionMessages.terminalNew(shell: 1))
        XCTAssertEqual(start["payload"]["plane"].int, 5)
        XCTAssertEqual(start["payload"]["payload"]["type"].int, 655369)
        XCTAssertEqual(start["payload"]["payload"]["shell"].int, 1)
        XCTAssertEqual(start["payload"]["payload"]["terminalNumber"].int, 0)

        let size = try encodedSession(subplane: 5, payload: SessionMessages.terminalWinSize(rows: 24, cols: 80))
        XCTAssertEqual(size["payload"]["payload"]["type"].int, 655364)
        XCTAssertEqual(size["payload"]["payload"]["rows"].int, 24)
        XCTAssertEqual(size["payload"]["payload"]["cols"].int, 80)

        let command = try encodedSession(subplane: 5, payload: SessionMessages.terminalCommand("dir\r"))
        XCTAssertEqual(command["payload"]["payload"]["type"].int, 655362)
        XCTAssertEqual(command["payload"]["payload"]["dataString"].string, "dir\r")

        let output = try JSONValue.parse(#"{"type":655363,"data":"C:\\>"}"#)
        XCTAssertEqual(output["type"].int, 655363)
        XCTAssertEqual(output["data"].string, "C:\\>")
        let alt = try JSONValue.parse(#"{"type":655363,"dataString":"ok"}"#)
        XCTAssertEqual(alt["dataString"].string, "ok")
        XCTAssertEqual(RemoteOSKind.detect("Windows 11").terminalShell, 1)
        XCTAssertEqual(RemoteOSKind.detect("Ubuntu Linux").terminalShell, 3)

        let terminal = ANSITerminal()
        terminal.feed("C:\\>")
        XCTAssertEqual(terminal.grid[0][0].character, "C")
        XCTAssertEqual(terminal.grid[0][3].character, ">")
    }

    func testControlAltDeleteEnvelope() throws {
        let frame = try encodedSession(subplane: 4, payload: SessionMessages.cad(conv: "0"))
        XCTAssertEqual(frame["plane"].int, 2)
        XCTAssertEqual(frame["payload"]["plane"].int, 4)
        XCTAssertEqual(frame["payload"]["payload"]["type"].int, 524288)
        XCTAssertEqual(frame["payload"]["payload"]["conv"].string, "0")
        XCTAssertEqual(frame["payload"]["payload"]["command"]["type"].int, 65558)
        XCTAssertEqual(frame["payload"]["payload"]["command"]["command"]["type"].int, -1061158876)
    }

    func testElevationAndRunHandshakeBuildsStepTwoCommand() throws {
        let reply = try JSONValue.parse(#"{"type":65558,"command":{"type":-1061158876}}"#)
        let followUp = try XCTUnwrap(ElevationAndRun.followUpCommand(from: reply))
        XCTAssertEqual(followUp["type"] as? Int, -1061158876)
        let step2 = try encodedSession(subplane: 4, payload: SessionMessages.asyncCommand(conv: "1", command: followUp))
        XCTAssertEqual(step2["payload"]["payload"]["type"].int, 524288)
        XCTAssertEqual(step2["payload"]["payload"]["conv"].string, "1")
        XCTAssertEqual(step2["payload"]["payload"]["command"]["type"].int, -1061158876)
        XCTAssertTrue(ElevationAndRun.isElevationRequired(try JSONValue.parse(#"{"type":-421134336}"#)))
        XCTAssertTrue(ElevationAndRun.isError(try JSONValue.parse(#"{"type":-286392320}"#)))
        XCTAssertNil(ElevationAndRun.followUpCommand(from: try JSONValue.parse(#"{"type":-421134336}"#)))
    }

    func testMouseCoordinateMappingAndJSONEncoding() throws {
        let mapped = MouseMapping.canvasPoint(inImage: CGPoint(x: 100.4, y: 200.6), displaySize: CGSize(width: 1920, height: 1080))
        XCTAssertEqual(mapped, CGPoint(x: 100, y: 201))
        XCTAssertNil(MouseMapping.canvasPoint(inImage: CGPoint(x: 10, y: 10), displaySize: .zero))
        XCTAssertNil(MouseMapping.canvasPoint(inImage: CGPoint(x: CGFloat.nan, y: 10), displaySize: CGSize(width: 100, height: 100)))

        let clamped = MouseMapping.clampLocal(x: -4, y: 5000, width: 1920, height: 1080)
        XCTAssertEqual(clamped.x, 0)
        XCTAssertEqual(clamped.y, 1079)
        let absolute = MouseMapping.absolute(localX: 10, localY: 20, originX: 1920, originY: 0)
        XCTAssertEqual(absolute.x, 1930)
        XCTAssertEqual(absolute.y, 20)

        let trackpadMove = try encodedSession(subplane: 0, payload: SessionMessages.mouseMove(x: absolute.x, y: absolute.y))
        XCTAssertEqual(trackpadMove["payload"]["payload"]["point"]["x"].int, 1930)
        XCTAssertEqual(trackpadMove["payload"]["payload"]["point"]["y"].int, 20)

        let directClick = try encodedSession(
            subplane: 0,
            payload: SessionMessages.mouseButton(down: true, button: 1024, native: 0, x: 100, y: 201)
        )
        XCTAssertEqual(directClick["payload"]["payload"]["type"].int, 131074)
        XCTAssertEqual(directClick["payload"]["payload"]["nativebutton"].int, 0)
        XCTAssertEqual(directClick["payload"]["payload"]["point"]["x"].int, 100)
        XCTAssertEqual(directClick["payload"]["payload"]["point"]["y"].int, 201)
    }

    func testToolbarChromeExclusionAndPointerHotspot() {
        let size = CGSize(width: 390, height: 844)
        let expanded = SessionChrome.exclusionRect(in: size, expanded: true)
        XCTAssertEqual(expanded.origin, .zero)
        XCTAssertEqual(expanded.width, 390)
        XCTAssertEqual(expanded.height, SessionChrome.expandedToolbarHeight)
        XCTAssertTrue(expanded.contains(CGPoint(x: 200, y: 20)))
        XCTAssertFalse(expanded.contains(CGPoint(x: 200, y: 200)))

        let collapsed = SessionChrome.exclusionRects(in: size, expanded: false)
        XCTAssertEqual(collapsed.count, 2)
        XCTAssertEqual(collapsed[0].origin, CGPoint(x: 8, y: 8))
        XCTAssertEqual(collapsed[0].size, SessionChrome.collapsedMenuSize)
        XCTAssertEqual(collapsed[1].size, SessionChrome.collapsedHandleSize)
        XCTAssertTrue(SessionChrome.excludes(CGPoint(x: 24, y: 20), in: size, expanded: false))
        XCTAssertTrue(SessionChrome.excludes(CGPoint(x: 370, y: 20), in: size, expanded: false))
        XCTAssertFalse(SessionChrome.excludes(CGPoint(x: 200, y: 20), in: size, expanded: false))

        let tip = CGPoint(x: 80, y: 120)
        XCTAssertEqual(SessionChrome.pointerHotspotOrigin(for: tip), tip)
    }

    func testSplitRatioClampsAndKeepsBothPanesVisible() {
        XCTAssertEqual(SessionChrome.clampSplitRatio(0.1), 0.28)
        XCTAssertEqual(SessionChrome.clampSplitRatio(0.9), 0.78)
        XCTAssertEqual(SessionChrome.clampSplitRatio(0.58), 0.58)
        let widths = SessionChrome.splitWidths(total: 1000, ratio: 0.58)
        XCTAssertEqual(widths.desktop + widths.terminal, 990, accuracy: 0.01)
        XCTAssertGreaterThan(widths.desktop, widths.terminal)
        let tight = SessionChrome.splitWidths(total: 1000, ratio: 0.05)
        XCTAssertEqual(tight.desktop, 990 * 0.28, accuracy: 0.01)
    }

    func testToolboxItemParsingAndRunEnvelope() throws {
        let json = try JSONValue.parse("""
        [{"toolID":"tool-1","name":"Fix Printer","type":"script","notes":"Clear queue","targetOperatingSystem":"Windows"}]
        """)
        let items = ToolboxItem.parseList(json)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].toolID, "tool-1")
        XCTAssertEqual(items[0].name, "Fix Printer")
        XCTAssertEqual(SHMsg.commandRunToolboxItem, -1061158811)
        XCTAssertEqual(SHMsg.commandRunToolboxItemStatus, -1061158810)

        let payload = SessionMessages.asyncCommand(conv: "7", command: [
            "type": SHMsg.commandRunToolboxItem,
            "toolID": items[0].toolID,
            "name": items[0].name
        ])
        let encoded = try encodedSession(subplane: 4, payload: payload)
        XCTAssertEqual(encoded["payload"]["payload"]["type"].int, 524288)
        XCTAssertEqual(encoded["payload"]["payload"]["command"]["type"].int, -1061158811)
        XCTAssertEqual(encoded["payload"]["payload"]["command"]["toolID"].string, "tool-1")
        XCTAssertEqual(encoded["payload"]["payload"]["conv"].string, "7")
    }

    func testInSessionMenuCanFilterNestedMachineGroups() {
        let machines = [
            RemoteMachine(machineID: "SG_1", name: "Desk", online: true, sessionCount: 0, os: "Windows", consoleUser: "", groups: ["CWDL - CWDL CPAs / Servers"], hostname: "desk", wanIP: ""),
            RemoteMachine(machineID: "SG_2", name: "Laptop", online: false, sessionCount: 0, os: "Windows", consoleUser: "", groups: ["CWDL - CWDL CPAs"], hostname: "lap", wanIP: "")
        ]
        let filtered = MachineGrouping.filteredMachines(machines, search: "Servers", onlineOnly: false)
        XCTAssertEqual(filtered.map(\.machineID), ["SG_1"])
        let tree = MachineGrouping.tree(from: machines)
        XCTAssertEqual(tree.first?.name, "CWDL - CWDL CPAs")
        XCTAssertEqual(tree.first?.children.first?.name, "Servers")
        let rows = MachineGrouping.visibleRows(
            nodes: tree,
            collapsed: [],
            search: "",
            matchingPaths: Set(MachineGrouping.allPaths(in: tree))
        )
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(rows[0].id, "folder:CWDL - CWDL CPAs")
        XCTAssertEqual(rows[1].id, "machine:SG_2")
        XCTAssertEqual(rows[2].id, "folder:CWDL - CWDL CPAs / Servers")
        XCTAssertEqual(rows[3].id, "machine:SG_1")
    }

    private func encodedSession(subplane: Int, payload: [String: Any]) throws -> JSONValue {
        let wrapped = PlaneMultiplexer.wrapSession(subplane: subplane, payload: payload)
        return try JSONValue.parse(JSONDict.encode(wrapped))
    }
}

@MainActor
final class ANSITerminalFormattingTests: XCTestCase {
    func testCarriageReturnAndCursorMovesDoNotWrapMidWord() {
        let terminal = ANSITerminal(rows: 10, cols: 30)
        terminal.feed("Directory of C:\\Users")
        XCTAssertTrue(terminal.lineText(0).hasPrefix("Directory of C:\\Users"))

        terminal.feed("\r\nfree Game")
        XCTAssertTrue(terminal.lineText(1).hasPrefix("free Game"))

        terminal.feed("\u{1B}[2;1H4,698 bytes")
        XCTAssertTrue(terminal.lineText(1).hasPrefix("4,698 bytes"))

        terminal.feed("\u{1B}[2;8H")
        terminal.feed("XY")
        XCTAssertEqual(terminal.grid[1][7].character, "X")
        XCTAssertEqual(terminal.grid[1][8].character, "Y")
    }

    func testOSCAndPrivateModesAreStripped() {
        let terminal = ANSITerminal(rows: 10, cols: 30)
        terminal.feed("\u{1B}]0;Window Title\u{07}Hello")
        XCTAssertTrue(terminal.lineText(0).hasPrefix("Hello"))
        terminal.feed("\u{1B}[?25lOK")
        XCTAssertTrue(terminal.lineText(0).contains("OK"))
        XCTAssertFalse(terminal.lineText(0).contains("?"))
        XCTAssertFalse(terminal.lineText(0).contains("25"))
    }

    func testEraseLineAndDisplayModes() {
        let terminal = ANSITerminal(rows: 10, cols: 30)
        terminal.feed("ABCDEF")
        terminal.feed("\u{1B}[1;3H\u{1B}[0K")
        XCTAssertEqual(terminal.grid[0][0].character, "A")
        XCTAssertEqual(terminal.grid[0][1].character, "B")
        XCTAssertEqual(terminal.grid[0][2].character, " ")

        terminal.feed("\u{1B}[2J")
        XCTAssertEqual(terminal.grid[0][0].character, " ")
    }

    func testMeasuredGridUsesMinimums() {
        let grid = TerminalMetrics.grid(for: CGSize(width: 120, height: 80), fontSize: 13)
        XCTAssertGreaterThanOrEqual(grid.cols, 30)
        XCTAssertGreaterThanOrEqual(grid.rows, 10)
        let glyph = TerminalMetrics.glyphSize(fontSize: 13)
        XCTAssertGreaterThan(glyph.width, 4)
        XCTAssertGreaterThan(glyph.height, 8)
    }
}

final class TypedInputAndVaultTests: XCTestCase {
    func testTypeTextFramesUnicodeAndLineBreaksAsEnter() {
        let events = TypedInput.events(for: "A😀\r\nB\nC\rD")
        XCTAssertEqual(events, [
            .character(65),
            .character(0x1F600),
            .enter,
            .character(66),
            .enter,
            .character(67),
            .enter,
            .character(68)
        ])

        let enter = TypedInput.keyMessage(for: .enter)
        XCTAssertEqual(enter["type"] as? Int, SHMsg.key)
        XCTAssertEqual(enter["preferMappedMode"] as? Bool, false)
        XCTAssertEqual(enter["javaKeycode"] as? Int, 10)
        XCTAssertEqual(enter["andRelease"] as? Bool, true)
        XCTAssertEqual(enter["characterTyped"] as? Int, 65535)

        let typed = TypedInput.keyMessage(for: .character(0x1F600))
        XCTAssertEqual(typed["preferMappedMode"] as? Bool, true)
        XCTAssertEqual(typed["andRelease"] as? Bool, true)
        XCTAssertEqual(typed["characterTyped"] as? Int, 0x1F600)
        XCTAssertEqual(typed["javaKeycode"] as? Int, 0)
        XCTAssertGreaterThanOrEqual(TypedInput.pacingNanoseconds, 8_000_000)
        XCTAssertLessThanOrEqual(TypedInput.pacingNanoseconds, 15_000_000)
    }

    func testMachinePropertyDecodingAndPasswordMasking() throws {
        let objectJSON = try JSONValue.parse("""
        {"machineID":"SG_1","name":"Desk","properties":[{"key":"AdminPassword","value":"s3cret"},{"key":"Site","value":"HQ"}]}
        """)
        let objectProps = MachinePropertiesDecoder.parse(objectJSON, fallbackMachineID: "SG_1")
        XCTAssertEqual(objectProps.map(\.key), ["AdminPassword", "Site"])
        XCTAssertEqual(objectProps[0].value, "s3cret")
        XCTAssertTrue(objectProps[0].isSecret)
        XCTAssertFalse(objectProps[1].isSecret)
        XCTAssertEqual(MachinePropertyMasking.displayValue("s3cret", secret: true, revealed: false), "••••••")
        XCTAssertEqual(MachinePropertyMasking.displayValue("s3cret", secret: true, revealed: true), "s3cret")
        XCTAssertTrue(MachinePropertyMasking.isSecretKey("wifi_pwd"))
        XCTAssertTrue(MachinePropertyMasking.isSecretKey("API_TOKEN"))
        XCTAssertTrue(MachinePropertyMasking.isSecretKey("pin"))
        XCTAssertFalse(MachinePropertyMasking.isSecretKey("Site"))

        let arrayJSON = try JSONValue.parse("""
        [{"machineID":"SG_2","properties":{"LicenseKey":"abc","Owner":"Taney"}}]
        """)
        let arrayProps = MachinePropertiesDecoder.parse(arrayJSON, fallbackMachineID: "SG_2")
        XCTAssertEqual(Set(arrayProps.map(\.key)), ["LicenseKey", "Owner"])
        XCTAssertTrue(arrayProps.first { $0.key == "LicenseKey" }?.isSecret == true)
    }

    func testLocalVaultPersistsPerMachineInKeychain() {
        let store = KeychainStore(service: "me.hpconnect.SimpleHelpTech.tests.\(UUID().uuidString)")
        defer {
            store.deleteVault(machineID: "SG_A")
            store.deleteVault(machineID: "SG_B")
            store.deleteIntegrationAPIToken()
        }
        let entries = [
            VaultEntry(id: "1", label: "Windows login", value: "pw-one", maskAsPassword: true),
            VaultEntry(id: "2", label: "Notes", value: "front desk", maskAsPassword: false)
        ]
        XCTAssertTrue(store.saveVault(entries, machineID: "SG_A"))
        XCTAssertEqual(store.readVault(machineID: "SG_A"), entries)
        XCTAssertTrue(store.readVault(machineID: "SG_B").isEmpty)

        XCTAssertTrue(store.saveIntegrationAPIToken("server-token"))
        XCTAssertEqual(store.readIntegrationAPIToken(), "server-token")
        store.deleteIntegrationAPIToken()
        XCTAssertNil(store.readIntegrationAPIToken())
    }
}

final class ToolboxAPIAndGroupFilterTests: XCTestCase {
    func testToolboxListRequestUsesAPIv1AndBearerToken() throws {
        let server = URL(string: "https://hpconnect.me")!
        let request = try ToolboxAPI.request(
            server: server,
            path: ToolboxAPI.listPath,
            token: "server-token",
            body: ["username": "taney"]
        )
        XCTAssertEqual(request.url?.absoluteString, "https://hpconnect.me/api/v1/tools/list")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer server-token")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(ToolboxAPI.runPath, "/api/v1/tools/run")
        XCTAssertEqual(ToolboxAPI.statusPath, "/api/v1/tools/run/status")
        XCTAssertEqual(ToolboxAPI.outputPath, "/api/v1/tools/run/output")

        let wrapped = try JSONValue.parse("""
        {"tools":[{"toolID":"t1","name":"Fix Printer","folder":"Helpdesk","description":"Clear queue","targetOperatingSystems":["Windows"],"parameters":[{"name":"queue"}]}]}
        """)
        let items = ToolboxItem.parseList(wrapped)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].toolID, "t1")
        XCTAssertEqual(items[0].folder, "Helpdesk")
        XCTAssertEqual(items[0].notes, "Clear queue")
        XCTAssertEqual(items[0].targetOperatingSystem, "Windows")
        XCTAssertEqual(items[0].parameters, "queue")
    }

    func testToolboxTargetMachinesFilterByNestedGroupAndPreferOnline() {
        let machines = [
            RemoteMachine(machineID: "SG_1", name: "Desk", online: true, sessionCount: 0, os: "Windows", consoleUser: "", groups: ["CWDL - CWDL CPAs / Servers"], hostname: "desk", wanIP: ""),
            RemoteMachine(machineID: "SG_2", name: "Laptop", online: false, sessionCount: 0, os: "Windows", consoleUser: "", groups: ["CWDL - CWDL CPAs"], hostname: "lap", wanIP: ""),
            RemoteMachine(machineID: "SG_3", name: "Other", online: true, sessionCount: 0, os: "Windows", consoleUser: "", groups: ["Other"], hostname: "other", wanIP: "")
        ]
        let options = MachineGrouping.topLevelGroups(from: machines)
        XCTAssertEqual(options, ["All Groups", "CWDL - CWDL CPAs", "Other"])
        XCTAssertEqual(
            MachineGrouping.subgroupOptions(in: "CWDL - CWDL CPAs", from: machines),
            ["All Sub-groups", "(root)", "Servers"]
        )

        let servers = MachineGrouping.machines(machines, group: "CWDL - CWDL CPAs", subgroup: "Servers", search: "")
        XCTAssertEqual(servers.map(\.machineID), ["SG_1"])

        let root = MachineGrouping.machines(machines, group: "CWDL - CWDL CPAs", subgroup: "(root)", search: "")
        XCTAssertEqual(root.map(\.machineID), ["SG_2"])

        let parent = MachineGrouping.machines(machines, group: "CWDL - CWDL CPAs", subgroup: "All Sub-groups", search: "")
        XCTAssertEqual(parent.map(\.machineID), ["SG_1", "SG_2"])
        XCTAssertTrue(parent[0].online)

        let searched = MachineGrouping.machines(machines, group: "All Groups", subgroup: "All Sub-groups", search: "Other")
        XCTAssertEqual(searched.map(\.machineID), ["SG_3"])
    }

    func testBackslashSubgroupsAndStableGroupDiffing() {
        let machines = [
            RemoteMachine(machineID: "SG_A", name: "AZ-PC", online: true, sessionCount: 0, os: "Windows", consoleUser: "", groups: ["Advisent\\AZ"], hostname: "az", wanIP: ""),
            RemoteMachine(machineID: "SG_B", name: "Office-PC", online: false, sessionCount: 0, os: "Windows", consoleUser: "", groups: ["Advisent\\Office"], hostname: "office", wanIP: ""),
            RemoteMachine(machineID: "SG_C", name: "HQ", online: true, sessionCount: 0, os: "Windows", consoleUser: "", groups: ["Advisent"], hostname: "hq", wanIP: ""),
            RemoteMachine(machineID: "SG_D", name: "Encino", online: true, sessionCount: 0, os: "Windows", consoleUser: "", groups: ["HOUSE Automotive\\Encino\\Front"], hostname: "encino", wanIP: "")
        ]
        XCTAssertEqual(MachineGrouping.pathComponents(machines[0]), ["Advisent", "AZ"])
        XCTAssertEqual(MachineGrouping.pathComponents(machines[3]), ["HOUSE Automotive", "Encino", "Front"])
        XCTAssertEqual(
            MachineGrouping.subgroupOptions(in: "Advisent", from: machines),
            ["All Sub-groups", "(root)", "AZ", "Office"]
        )
        XCTAssertEqual(
            MachineGrouping.subgroupOptions(in: "HOUSE Automotive", from: machines),
            ["All Sub-groups", "(root)", "Encino / Front"]
        )
        XCTAssertEqual(MachineGrouping.defaultSubgroup(in: "Advisent", from: machines), "All Sub-groups")
        XCTAssertEqual(
            MachineGrouping.machines(machines, group: "Advisent", subgroup: "(root)", search: "").map(\.machineID),
            ["SG_C"]
        )
        XCTAssertEqual(
            MachineGrouping.machines(machines, group: "HOUSE Automotive", subgroup: "Encino", search: "").map(\.machineID),
            ["SG_D"]
        )

        let first = MachineGrouping.topLevelGroups(from: machines)
        let same = MachineGrouping.stableOptions(previous: first, next: MachineGrouping.topLevelGroups(from: machines))
        XCTAssertEqual(same, first)
        let changed = machines + [
            RemoteMachine(machineID: "SG_E", name: "Lab", online: true, sessionCount: 0, os: "Windows", consoleUser: "", groups: ["Demo Lab"], hostname: "lab", wanIP: "")
        ]
        let next = MachineGrouping.stableOptions(previous: first, next: MachineGrouping.topLevelGroups(from: changed))
        XCTAssertTrue(next.contains("Demo Lab"))
        XCTAssertNotEqual(next, first)
    }
}

final class BrandingAssetTests: XCTestCase {
    func testHeartPressedSquareLogoIsBundled() {
        let image = UIImage(named: "HeartPressedSquareLogo")
        XCTAssertNotNil(image)
        XCTAssertEqual(image?.size.width, image?.size.height)
    }
}

@MainActor
final class ToolboxMultiSelectAndBatchTests: XCTestCase {
    override func setUp() {
        super.setUp()
        executionTimeAllowance = 20
    }

    private let machines = [
        RemoteMachine(machineID: "SG_1", name: "Desk", online: true, sessionCount: 0, os: "Windows", consoleUser: "", groups: ["Acme / HQ"], hostname: "desk", wanIP: ""),
        RemoteMachine(machineID: "SG_2", name: "Laptop", online: false, sessionCount: 0, os: "Windows", consoleUser: "", groups: ["Acme / HQ"], hostname: "lap", wanIP: ""),
        RemoteMachine(machineID: "SG_3", name: "Server", online: true, sessionCount: 0, os: "Windows", consoleUser: "", groups: ["Acme / HQ"], hostname: "srv", wanIP: ""),
        RemoteMachine(machineID: "SG_4", name: "Other", online: true, sessionCount: 0, os: "Windows", consoleUser: "", groups: ["Northwind"], hostname: "other", wanIP: "")
    ]

    func testSelectAllOnlineClearAndIncludeOffline() {
        var selection = ToolboxMachineSelection()
        let visible = selection.visibleMachines(from: machines, group: "Acme", subgroup: "HQ")
        XCTAssertEqual(visible.map(\.machineID), ["SG_1", "SG_3", "SG_2"])

        selection.selectAllOnline(from: visible)
        XCTAssertEqual(selection.selectedIDs, ["SG_1", "SG_3"])
        XCTAssertEqual(selection.runButtonTitle, "Run on 2 machines")

        selection.toggle(machines[1])
        XCTAssertFalse(selection.selectedIDs.contains("SG_2"))

        selection.setIncludeOffline(true, visible: visible)
        selection.toggle(machines[1])
        XCTAssertTrue(selection.selectedIDs.contains("SG_2"))
        XCTAssertEqual(ToolboxMachineSelection.runButtonTitle(count: 1), "Run on 1 machine")

        selection.setIncludeOffline(false, visible: visible)
        XCTAssertEqual(selection.selectedIDs, ["SG_1", "SG_3"])

        selection.clear()
        XCTAssertTrue(selection.selectedIDs.isEmpty)
        XCTAssertEqual(selection.runButtonTitle, "Run on 0 machines")
    }

    func testSelectionAndSearchSurviveMachineListRefresh() {
        var selection = ToolboxMachineSelection()
        selection.search = "Desk"
        let visible = selection.visibleMachines(from: machines, group: "Acme", subgroup: "All Sub-groups")
        XCTAssertEqual(visible.map(\.machineID), ["SG_1"])
        selection.toggle(machines[0])
        selection.toggle(machines[2])

        let refreshed = [
            RemoteMachine(machineID: "SG_3", name: "Server", online: true, sessionCount: 1, os: "Windows", consoleUser: "", groups: ["Acme / HQ"], hostname: "srv", wanIP: ""),
            RemoteMachine(machineID: "SG_1", name: "Desk", online: false, sessionCount: 0, os: "Windows", consoleUser: "", groups: ["Acme / HQ"], hostname: "desk", wanIP: ""),
            RemoteMachine(machineID: "SG_2", name: "Laptop", online: true, sessionCount: 0, os: "Windows", consoleUser: "", groups: ["Acme / HQ"], hostname: "lap", wanIP: "")
        ]
        selection.preserveAcrossRefresh(refreshed)
        XCTAssertEqual(selection.selectedIDs, ["SG_1", "SG_3"])
        XCTAssertEqual(selection.search, "Desk")
        XCTAssertEqual(
            selection.visibleMachines(from: refreshed, group: "Acme", subgroup: "HQ").map(\.machineID),
            ["SG_1"]
        )
    }

    func testBoundedBatchExecutionCapsConcurrencyAtFour() async {
        let probe = ConcurrencyProbe()
        let ids = (1...10).map { "M\($0)" }
        let outcomes = await ToolboxBatchExecutor.run(
            machineIDs: ids,
            maxConcurrent: 4,
            onState: { _, _ in },
            execute: { machineID in
                await probe.enter()
                try? await Task.sleep(for: .milliseconds(40))
                await probe.leave()
                return ToolboxMachineRunOutcome(
                    machineID: machineID,
                    runID: machineID,
                    succeeded: true,
                    stdout: "ok",
                    stderr: "",
                    error: ""
                )
            }
        )
        XCTAssertEqual(outcomes.count, 10)
        XCTAssertTrue(outcomes.allSatisfy(\.succeeded))
        let maxSeen = await probe.maxSeen
        XCTAssertLessThanOrEqual(maxSeen, 4)
        XCTAssertGreaterThan(maxSeen, 1)
    }

    func testRetryFailedKeepsSucceededMachinesAndRerunsFailures() async {
        let store = makeStore()
        let attempts = AttemptCounter()
        store.machineRunner = { _, machineID, _, _, _, _ in
            let count = attempts.increment(machineID)
            let shouldFail = machineID == "SG_2" && count == 1
            return ToolboxMachineRunOutcome(
                machineID: machineID,
                runID: "run-\(machineID)-\(count)",
                succeeded: !shouldFail,
                stdout: shouldFail ? "" : "ok \(machineID)",
                stderr: shouldFail ? "boom" : "",
                error: shouldFail ? "script failed" : ""
            )
        }

        let item = ToolboxItem(toolID: "tool-1", name: "Fix Printer", type: "script", notes: "", targetOperatingSystem: "", folder: "", parameters: "")
        await store.runBatch(
            item: item,
            machines: [("SG_1", "Desk"), ("SG_2", "Laptop"), ("SG_3", "Server")],
            username: "tech",
            uniqueID: 1,
            sessions: [:],
            token: "token"
        )
        let afterFirst = store.batchRuns
        XCTAssertEqual(afterFirst.filter { $0.state == .succeeded }.map(\.machineID).sorted(), ["SG_1", "SG_3"])
        XCTAssertEqual(afterFirst.filter { $0.state == .failed }.map(\.machineID), ["SG_2"])
        XCTAssertEqual(store.batchSummary, "2 / 3 succeeded")

        await store.retryFailedBatch(
            item: item,
            names: ["SG_2": "Laptop"],
            username: "tech",
            uniqueID: 1,
            sessions: [:],
            token: "token"
        )
        let afterRetry = store.batchRuns
        XCTAssertEqual(afterRetry.map(\.machineID), ["SG_1", "SG_2", "SG_3"])
        XCTAssertTrue(afterRetry.allSatisfy { $0.state == .succeeded })
        XCTAssertEqual(attempts.value("SG_1"), 1)
        XCTAssertEqual(attempts.value("SG_2"), 2)
        XCTAssertEqual(attempts.value("SG_3"), 1)
        XCTAssertEqual(store.batchSummary, "3 / 3 succeeded")
    }

    func testToolboxOutputParserReadsStdoutStderrAndErrors() throws {
        let json = try JSONValue.parse("""
        {"machines":[{"machineID":"SG_1","stdout":"hello","stderr":"warn","preLaunchError":"","returnCode":0}]}
        """)
        let output = ToolboxMachineOutput.parse(json, machineID: "SG_1")
        XCTAssertEqual(output.stdout, "hello")
        XCTAssertEqual(output.stderr, "warn")
        XCTAssertFalse(output.indicatesFailure)

        let failed = ToolboxMachineOutput.parse(
            try JSONValue.parse("""
            {"machines":[{"machineID":"SG_2","stdout":"","stderr":"","preLaunchError":"offline","returnCode":1}]}
            """),
            machineID: "SG_2"
        )
        XCTAssertTrue(failed.indicatesFailure)
        XCTAssertEqual(failed.preLaunchError, "offline")
    }

    private func makeStore() -> ToolboxStore {
        let settings = SettingsStore()
        let auth = AuthClient(serverURL: settings.normalizedServerURL)
        return ToolboxStore(settings: settings, auth: auth, urlSession: CookieSession.makeURLSession())
    }
}

@MainActor
final class AppearancePersistenceTests: XCTestCase {
    func testAppearanceDefaultsPreserveHeartPressedDarkLook() {
        let suite = "simplehelp.appearance.defaults.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.appearanceMode, .dark)
        XCTAssertEqual(store.colorTheme, .heartPressed)
        XCTAssertNil(AppearanceMode.system.colorScheme)
        XCTAssertEqual(AppearanceMode.light.colorScheme, .light)
        XCTAssertEqual(AppearanceMode.dark.colorScheme, .dark)
    }

    func testAppearanceModeAndThemePersistAcrossStoreReload() {
        let suite = "simplehelp.appearance.persist.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let store = SettingsStore(defaults: defaults)
        store.appearanceMode = .system
        store.colorTheme = .ocean

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.appearanceMode, .system)
        XCTAssertEqual(reloaded.colorTheme, .ocean)

        reloaded.appearanceMode = .light
        reloaded.colorTheme = .amber
        let again = SettingsStore(defaults: defaults)
        XCTAssertEqual(again.appearanceMode, .light)
        XCTAssertEqual(again.colorTheme, .amber)
        defaults.removePersistentDomain(forName: suite)
    }
}

private actor ConcurrencyProbe {
    private(set) var current = 0
    private(set) var maxSeen = 0

    func enter() {
        current += 1
        maxSeen = max(maxSeen, current)
    }

    func leave() {
        current -= 1
    }
}

private final class AttemptCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]

    func increment(_ machineID: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        let next = (counts[machineID] ?? 0) + 1
        counts[machineID] = next
        return next
    }

    func value(_ machineID: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return counts[machineID] ?? 0
    }
}
