import Foundation

struct ScreenTile: Equatable {
    var type: Int
    var x: Int
    var y: Int
    var pngData: Data
}

struct SHWBFrame: Equatable {
    var outerPlane: Int
    var innerPlane: Int
    var tiles: [ScreenTile]
}

enum SHWBDecoderError: Error, Equatable {
    case tooShort
    case badMagic
    case unsupportedVersion
    case unsupportedKind
    case truncated
    case trailingBytes
    case invalidLength
}

enum SHWBDecoder {
    static let magic: Int32 = 0x53485742
    static let version: Int32 = 1
    static let kindSingle: Int32 = 1
    static let kindBatch: Int32 = 2

    static func decode(_ data: Data) throws -> SHWBFrame {
        guard data.count >= 12 else { throw SHWBDecoderError.tooShort }
        let magic = try int32(data, 0)
        let version = try int32(data, 4)
        let kind = try int32(data, 8)
        guard magic == Self.magic else { throw SHWBDecoderError.badMagic }
        guard version == Self.version else { throw SHWBDecoderError.unsupportedVersion }

        if kind == kindSingle {
            return try decodeSingle(data)
        }
        if kind == kindBatch {
            return try decodeBatch(data)
        }
        throw SHWBDecoderError.unsupportedKind
    }

    private static func decodeSingle(_ data: Data) throws -> SHWBFrame {
        guard data.count >= 36 else { throw SHWBDecoderError.tooShort }
        let outer = Int(try int32(data, 12))
        let inner = Int(try int32(data, 16))
        let type = Int(try int32(data, 20))
        let x = Int(try int32(data, 24))
        let y = Int(try int32(data, 28))
        let length = Int(try int32(data, 32))
        guard length >= 0 else { throw SHWBDecoderError.invalidLength }
        guard data.count >= 36 + length else { throw SHWBDecoderError.truncated }
        let png = data.subdata(in: 36..<(36 + length))
        return SHWBFrame(
            outerPlane: outer,
            innerPlane: inner,
            tiles: [ScreenTile(type: type, x: x, y: y, pngData: png)]
        )
    }

    private static func decodeBatch(_ data: Data) throws -> SHWBFrame {
        guard data.count >= 24 else { throw SHWBDecoderError.tooShort }
        let outer = Int(try int32(data, 12))
        let inner = Int(try int32(data, 16))
        let count = Int(try int32(data, 20))
        guard count >= 0 else { throw SHWBDecoderError.invalidLength }

        var offset = 24
        var tiles: [ScreenTile] = []
        tiles.reserveCapacity(count)
        for _ in 0..<count {
            guard offset + 16 <= data.count else { throw SHWBDecoderError.truncated }
            let type = Int(try int32(data, offset))
            let x = Int(try int32(data, offset + 4))
            let y = Int(try int32(data, offset + 8))
            let length = Int(try int32(data, offset + 12))
            offset += 16
            guard length >= 0 else { throw SHWBDecoderError.invalidLength }
            guard offset + length <= data.count else { throw SHWBDecoderError.truncated }
            let png = data.subdata(in: offset..<(offset + length))
            tiles.append(ScreenTile(type: type, x: x, y: y, pngData: png))
            offset += length
        }
        guard offset == data.count else { throw SHWBDecoderError.trailingBytes }
        return SHWBFrame(outerPlane: outer, innerPlane: inner, tiles: tiles)
    }

    static func int32(_ data: Data, _ offset: Int) throws -> Int32 {
        guard offset + 4 <= data.count else { throw SHWBDecoderError.truncated }
        return data.subdata(in: offset..<(offset + 4)).withUnsafeBytes { raw in
            Int32(bigEndian: raw.load(as: Int32.self))
        }
    }

    static func encodeSingle(outerPlane: Int32 = 2, innerPlane: Int32 = 1, type: Int32 = 196631, x: Int32, y: Int32, png: Data) -> Data {
        var data = Data()
        appendInt32(&data, magic)
        appendInt32(&data, version)
        appendInt32(&data, kindSingle)
        appendInt32(&data, outerPlane)
        appendInt32(&data, innerPlane)
        appendInt32(&data, type)
        appendInt32(&data, x)
        appendInt32(&data, y)
        appendInt32(&data, Int32(png.count))
        data.append(png)
        return data
    }

    static func encodeBatch(outerPlane: Int32 = 2, innerPlane: Int32 = 1, tiles: [(type: Int32, x: Int32, y: Int32, png: Data)]) -> Data {
        var data = Data()
        appendInt32(&data, magic)
        appendInt32(&data, version)
        appendInt32(&data, kindBatch)
        appendInt32(&data, outerPlane)
        appendInt32(&data, innerPlane)
        appendInt32(&data, Int32(tiles.count))
        for tile in tiles {
            appendInt32(&data, tile.type)
            appendInt32(&data, tile.x)
            appendInt32(&data, tile.y)
            appendInt32(&data, Int32(tile.png.count))
            data.append(tile.png)
        }
        return data
    }

    private static func appendInt32(_ data: inout Data, _ value: Int32) {
        var be = value.bigEndian
        withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
    }
}
