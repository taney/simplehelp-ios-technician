import Foundation

struct PlaneEnvelope: Equatable {
    var plane: Int
    var payload: JSONValue
}

struct Plane0Transaction: Equatable {
    var conv: Int
    var payload: JSONValue
}

enum PlaneMultiplexer {
    static func wrapPlane(_ plane: Int, payload: [String: Any]) -> [String: Any] {
        ["plane": plane, "payload": payload]
    }

    static func wrapTransaction(conv: Int, request: [String: Any]) -> [String: Any] {
        wrapPlane(SHPlane.techServer, payload: [
            "type": SHMsg.mtWrap,
            "conv": conv,
            "payload": request
        ])
    }

    static func wrapSession(subplane: Int, payload: [String: Any]) -> [String: Any] {
        wrapPlane(SHPlane.userConnect, payload: [
            "plane": subplane,
            "payload": payload
        ])
    }

    static func parseEnvelope(_ value: JSONValue) -> PlaneEnvelope? {
        guard let plane = value["plane"].int else { return nil }
        return PlaneEnvelope(plane: plane, payload: value["payload"])
    }

    static func parsePlane0Response(_ payload: JSONValue) -> Plane0Transaction? {
        guard let conv = payload["conv"].int else { return nil }
        return Plane0Transaction(conv: conv, payload: payload["payload"])
    }

    static func parseNestedSession(_ payload: JSONValue) -> PlaneEnvelope? {
        parseEnvelope(payload)
    }

    static func handshakePayload(sessionToken: String?) -> [String: Any] {
        [
            "credentials": [
                "username": NSNull(),
                "password": NSNull(),
                "sessionToken64": sessionToken as Any? ?? NSNull()
            ]
        ]
    }

    static func rememberedDeviceReply(key: String?) -> [String: Any] {
        [
            "key": key as Any? ?? NSNull(),
            "os": "iOS (WebTech)"
        ]
    }
}
