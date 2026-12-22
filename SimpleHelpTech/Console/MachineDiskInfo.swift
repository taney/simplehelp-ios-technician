import Foundation

struct DiskVolume: Equatable, Identifiable, Hashable {
    var name: String
    var totalBytes: Int64?
    var usedBytes: Int64?
    var freeBytes: Int64?
    var usedPercent: Double?

    var id: String { name }

    var resolvedUsedPercent: Double? {
        if let usedPercent { return min(max(usedPercent, 0), 100) }
        guard let totalBytes, totalBytes > 0 else { return nil }
        if let usedBytes {
            return min(max(Double(usedBytes) / Double(totalBytes) * 100, 0), 100)
        }
        if let freeBytes {
            return min(max(Double(totalBytes - freeBytes) / Double(totalBytes) * 100, 0), 100)
        }
        return nil
    }

    var summary: String {
        let total = totalBytes.map(MachineDiskInfo.formatBytes)
        let free = freeBytes.map(MachineDiskInfo.formatBytes)
        let used = usedBytes.map(MachineDiskInfo.formatBytes)
        if let free, let total {
            return "\(free) / \(total) free"
        }
        if let used, let total, let percent = resolvedUsedPercent {
            return "\(used) / \(total) · \(Int(percent.rounded()))%"
        }
        if let percent = resolvedUsedPercent {
            return "\(Int(percent.rounded()))% used"
        }
        if let total { return total }
        return "—"
    }
}

enum MachineDiskInfo {
    static func volumes(from json: JSONValue) -> [DiskVolume] {
        var collected: [DiskVolume] = []
        collected.append(contentsOf: parseList(json["disks"]))
        collected.append(contentsOf: parseList(json["volumes"]))
        collected.append(contentsOf: parseList(json["drives"]))
        collected.append(contentsOf: parseList(json["storage"]))
        if collected.isEmpty, let single = parseVolume(json, fallbackName: "Disk") {
            if single.totalBytes != nil || single.usedPercent != nil || single.freeBytes != nil {
                collected.append(single)
            }
        }
        if let properties = json["properties"].array {
            collected.append(contentsOf: Self.volumes(fromProperties: properties.compactMap { item in
                let key = item["key"].string ?? item["name"].string ?? ""
                guard !key.isEmpty else { return nil }
                return MachineProperty(key: key, value: item["value"].string ?? "")
            }))
        } else if let properties = json["properties"].object {
            collected.append(contentsOf: Self.volumes(fromProperties: properties.keys.compactMap { key in
                guard let value = properties[key]?.string else { return nil }
                return MachineProperty(key: key, value: value)
            }))
        }
        return unique(collected)
    }

    static func volumes(fromProperties properties: [MachineProperty]) -> [DiskVolume] {
        var total: Int64?
        var used: Int64?
        var free: Int64?
        var percent: Double?
        var named: [DiskVolume] = []
        for property in properties {
            let key = property.key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let volume = namedVolume(from: property) {
                named.append(volume)
                continue
            }
            if ["disk size", "disksize", "total disk", "totaldisk", "storage", "capacity"].contains(key) {
                total = parseBytes(property.value) ?? total
            } else if ["disk used", "diskused", "used space", "usedspace"].contains(key) {
                used = parseBytes(property.value) ?? used
            } else if ["disk free", "diskfree", "free space", "freespace", "free"].contains(key) {
                free = parseBytes(property.value) ?? free
            } else if ["disk usage", "diskusage", "used percentage", "usedpercentage", "disk percent"].contains(key) {
                percent = parsePercent(property.value) ?? percent
            }
        }
        if total != nil || used != nil || free != nil || percent != nil {
            named.insert(
                DiskVolume(name: "Disk", totalBytes: total, usedBytes: used, freeBytes: free, usedPercent: percent),
                at: 0
            )
        }
        return unique(named)
    }

    static func merging(_ primary: [DiskVolume], _ extra: [DiskVolume]) -> [DiskVolume] {
        unique(primary + extra)
    }

    static func formatBytes(_ bytes: Int64) -> String {
        let value = Double(bytes)
        let tb = 1_099_511_627_776.0
        let gb = 1_073_741_824.0
        let mb = 1_048_576.0
        if value >= tb { return String(format: "%.1f TB", value / tb) }
        if value >= gb { return String(format: "%.0f GB", value / gb) }
        if value >= mb { return String(format: "%.0f MB", value / mb) }
        return "\(bytes) B"
    }

    static func parseBytes(_ raw: String) -> Int64? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lowered = trimmed.lowercased().replacingOccurrences(of: ",", with: "")
        let scanner = Scanner(string: lowered)
        guard let number = scanner.scanDouble() else {
            if let intValue = Int64(trimmed) { return intValue }
            return nil
        }
        let unit = String(lowered[scanner.currentIndex...]).trimmingCharacters(in: .whitespaces)
        if unit.isEmpty {
            if number >= 10_000_000 { return Int64(number.rounded()) }
            return Int64((number * 1_073_741_824).rounded())
        }
        let multiplier: Double
        switch unit {
        case "b", "byte", "bytes": multiplier = 1
        case "k", "kb", "kib": multiplier = 1024
        case "m", "mb", "mib": multiplier = 1_048_576
        case "g", "gb", "gib": multiplier = 1_073_741_824
        case "t", "tb", "tib": multiplier = 1_099_511_627_776
        default: multiplier = 1
        }
        return Int64((number * multiplier).rounded())
    }

    static func parsePercent(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "%", with: "")
        return Double(trimmed)
    }

    private static func parseList(_ value: JSONValue) -> [DiskVolume] {
        (value.array ?? []).enumerated().compactMap { index, item in
            parseVolume(item, fallbackName: "Volume \(index + 1)")
        }
    }

    private static func parseVolume(_ json: JSONValue, fallbackName: String) -> DiskVolume? {
        guard json.object != nil else { return nil }
        let name = json["name"].string
            ?? json["volume"].string
            ?? json["drive"].string
            ?? json["mount"].string
            ?? fallbackName
        let total = bytes(json, keys: ["total", "totalBytes", "size", "capacity", "diskSize", "totalSpace"])
        let used = bytes(json, keys: ["used", "usedBytes", "usedSpace"])
        let free = bytes(json, keys: ["free", "freeBytes", "freeSpace", "available"])
        let percent = percent(json, keys: ["usedPercentage", "usedPercent", "percentUsed", "usage"])
        if total == nil && used == nil && free == nil && percent == nil { return nil }
        var resolvedFree = free
        var resolvedUsed = used
        if resolvedFree == nil, let total, let used { resolvedFree = max(total - used, 0) }
        if resolvedUsed == nil, let total, let free { resolvedUsed = max(total - free, 0) }
        return DiskVolume(name: name, totalBytes: total, usedBytes: resolvedUsed, freeBytes: resolvedFree, usedPercent: percent)
    }

    private static func namedVolume(from property: MachineProperty) -> DiskVolume? {
        let key = property.key.lowercased()
        guard key.contains("disk") || key.contains("volume") || key.contains("drive") else { return nil }
        if ["disk size", "disk used", "disk free", "disk usage"].contains(where: { key == $0 }) { return nil }
        let parts = property.value.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.count == 2, let used = parseBytes(parts[0]), let total = parseBytes(parts[1]) {
            return DiskVolume(name: property.key, totalBytes: total, usedBytes: used, freeBytes: max(total - used, 0), usedPercent: nil)
        }
        if let percent = parsePercent(property.value), property.value.contains("%") {
            return DiskVolume(name: property.key, totalBytes: nil, usedBytes: nil, freeBytes: nil, usedPercent: percent)
        }
        return nil
    }

    private static func bytes(_ json: JSONValue, keys: [String]) -> Int64? {
        for key in keys {
            if let number = json[key].int { return Int64(number) }
            if let text = json[key].string, let parsed = parseBytes(text) { return parsed }
        }
        return nil
    }

    private static func percent(_ json: JSONValue, keys: [String]) -> Double? {
        for key in keys {
            if case .number(let value) = json[key] { return value }
            if let text = json[key].string, let parsed = parsePercent(text) { return parsed }
        }
        return nil
    }

    private static func unique(_ volumes: [DiskVolume]) -> [DiskVolume] {
        var seen = Set<String>()
        return volumes.filter { seen.insert($0.name.lowercased()).inserted }
    }
}
