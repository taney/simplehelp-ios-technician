import Foundation

enum TypedInputEvent: Equatable {
    case enter
    case character(Int)
}

enum TypedInput {
    static let pacingNanoseconds: UInt64 = 12_000_000

    static func events(for text: String) -> [TypedInputEvent] {
        let scalars = Array(text.unicodeScalars)
        var events: [TypedInputEvent] = []
        var index = 0
        while index < scalars.count {
            let value = scalars[index].value
            if value == 0x0D {
                events.append(.enter)
                if index + 1 < scalars.count, scalars[index + 1].value == 0x0A {
                    index += 2
                } else {
                    index += 1
                }
                continue
            }
            if value == 0x0A {
                events.append(.enter)
                index += 1
                continue
            }
            events.append(.character(Int(value)))
            index += 1
        }
        return events
    }

    static func keyMessage(for event: TypedInputEvent) -> [String: Any] {
        switch event {
        case .enter:
            return JavaKeyMapper.mappedKeyMessage(
                javaKeycode: JavaKeyMapper.enter,
                pressed: true,
                modifier: 0,
                andRelease: true
            )
        case .character(let codePoint):
            return JavaKeyMapper.unicodeKeyMessage(
                codePoint: codePoint,
                pressed: true,
                andRelease: true
            )
        }
    }
}

enum MachinePropertyMasking {
    static let secretFragments = ["pass", "pwd", "secret", "pin", "key", "token"]

    static func isSecretKey(_ key: String) -> Bool {
        let lowered = key.lowercased()
        return secretFragments.contains { lowered.contains($0) }
    }

    static func displayValue(_ value: String, secret: Bool, revealed: Bool) -> String {
        if secret && !revealed {
            return String(repeating: "•", count: min(max(value.count, 4), 16))
        }
        return value
    }
}

struct MachineProperty: Identifiable, Equatable, Hashable {
    var key: String
    var value: String

    var id: String { key }
    var isSecret: Bool { MachinePropertyMasking.isSecretKey(key) }
}

enum MachinePropertiesDecoder {
    static func parse(_ json: JSONValue, fallbackMachineID: String = "") -> [MachineProperty] {
        if let array = json.array {
            if array.allSatisfy({ $0["key"].string != nil || $0["name"].string != nil }) {
                return array.compactMap(parseProperty)
            }
            let matched = array.first { object in
                let machineID = object["machineID"].string ?? object["id"].string ?? ""
                return fallbackMachineID.isEmpty || machineID == fallbackMachineID
            } ?? array.first
            if let matched {
                return parse(matched, fallbackMachineID: fallbackMachineID)
            }
            return []
        }

        if let properties = json["properties"].array {
            return properties.compactMap(parseProperty)
        }
        if let properties = json["properties"].object {
            return properties.keys.sorted().compactMap { key in
                guard let value = properties[key]?.string else { return nil }
                return MachineProperty(key: key, value: value)
            }
        }
        if let object = json.object {
            let reserved: Set<String> = ["machineID", "id", "name", "machineName", "success", "reason", "properties"]
            let pairs = object.keys.sorted().compactMap { key -> MachineProperty? in
                guard !reserved.contains(key), let value = object[key]?.string else { return nil }
                return MachineProperty(key: key, value: value)
            }
            if !pairs.isEmpty { return pairs }
        }
        return []
    }

    private static func parseProperty(_ json: JSONValue) -> MachineProperty? {
        let key = json["key"].string ?? json["name"].string ?? ""
        guard !key.isEmpty else { return nil }
        return MachineProperty(key: key, value: json["value"].string ?? "")
    }
}
