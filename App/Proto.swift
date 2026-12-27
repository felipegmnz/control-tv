import Foundation

/// Lo mínimo de Protocol Buffers que usa el protocolo de Google TV.
struct ProtoWriter {
    private(set) var bytes: [UInt8] = []

    mutating func rawVarint(_ value: UInt64) {
        var v = value
        while v > 0x7F {
            bytes.append(UInt8(v & 0x7F) | 0x80)
            v >>= 7
        }
        bytes.append(UInt8(v))
    }

    mutating func int(_ field: Int, _ value: Int) {
        rawVarint(UInt64(field << 3))
        rawVarint(UInt64(bitPattern: Int64(value)))
    }

    mutating func data(_ field: Int, _ value: [UInt8]) {
        rawVarint(UInt64(field << 3 | 2))
        rawVarint(UInt64(value.count))
        bytes += value
    }

    mutating func string(_ field: Int, _ value: String) { data(field, Array(value.utf8)) }

    mutating func message(_ field: Int, _ build: (inout ProtoWriter) -> Void) {
        var inner = ProtoWriter()
        build(&inner)
        data(field, inner.bytes)
    }

    static func build(_ body: (inout ProtoWriter) -> Void) -> [UInt8] {
        var w = ProtoWriter()
        body(&w)
        return w.bytes
    }
}

struct ProtoMessage {
    private var ints: [Int: UInt64] = [:]
    private var blobs: [Int: [UInt8]] = [:]

    /// nil si los bytes no son un mensaje válido.
    init?(_ bytes: [UInt8]) {
        var i = 0
        while i < bytes.count {
            guard let tag = Self.varint(bytes, &i) else { return nil }
            let field = Int(truncatingIfNeeded: tag >> 3)
            switch tag & 7 {
            case 0:
                guard let v = Self.varint(bytes, &i) else { return nil }
                ints[field] = v
            case 1:
                guard bytes.count - i >= 8 else { return nil }
                i += 8
            case 2:
                guard let n = Self.varint(bytes, &i), n <= UInt64(bytes.count - i) else { return nil }
                blobs[field] = Array(bytes[i..<(i + Int(n))])
                i += Int(n)
            case 5:
                guard bytes.count - i >= 4 else { return nil }
                i += 4
            default: return nil
            }
        }
    }

    func has(_ field: Int) -> Bool { ints[field] != nil || blobs[field] != nil }
    func int(_ field: Int) -> Int { Int(truncatingIfNeeded: ints[field] ?? 0) }
    func string(_ field: Int) -> String { String(decoding: blobs[field] ?? [], as: UTF8.self) }
    func message(_ field: Int) -> ProtoMessage? { blobs[field].flatMap { ProtoMessage($0) } }

    /// Lee un varint y avanza `i`. nil si falta un byte o es demasiado largo.
    static func varint(_ bytes: [UInt8], _ i: inout Int) -> UInt64? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        var j = i
        while j < bytes.count, shift < 64 {
            result |= UInt64(bytes[j] & 0x7F) << shift
            j += 1
            if bytes[j - 1] & 0x80 == 0 {
                i = j
                return result
            }
            shift += 7
        }
        return nil
    }
}
