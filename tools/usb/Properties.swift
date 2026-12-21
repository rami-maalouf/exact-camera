import Foundation

// keep signed values in their original width, including negative exposure compensation.
struct SonyProperty {
    let code: UInt16
    let current: UInt64
    let writable: Bool
    let choices: [UInt64]
    let width: Int

    func payload(_ value: UInt64) throws -> Data {
        guard writable, [1, 2, 4, 8].contains(width),
              width == 8 || value < (UInt64(1) << (width * 8)),
              choices.contains(value) else { throw PropertyError.unavailable }
        var bytes = value.littleEndian
        return withUnsafeBytes(of: &bytes) { Data($0.prefix(width)) }
    }

    static func decode(_ data: Data) throws -> [UInt16: SonyProperty] {
        guard data.count <= 4 * 1024 * 1024 else { throw PropertyError.limit }
        return try data.withUnsafeBytes { bytes in
            var reader = PropertyReader(bytes: bytes)
            return try reader.snapshot()
        }
    }
}

private enum PropertyError: LocalizedError {
    case malformed, limit, unavailable

    var errorDescription: String? {
        switch self {
        case .malformed: return "The camera sent incomplete or unsupported settings. Reconnect and try again."
        case .limit: return "The camera’s list of settings is too large."
        case .unavailable: return "That value is unavailable. Refresh the camera settings."
        }
    }
}

private struct PropertyReader {
    let bytes: UnsafeRawBufferPointer
    var offset = 0
    var remainingChoices = 65536

    mutating func snapshot() throws -> [UInt16: SonyProperty] {
        let count = try number(8)
        guard count > 0, count <= 4096 else { throw PropertyError.malformed }
        var result: [UInt16: SonyProperty] = [:]
        var seen = Set<UInt16>()
        for _ in 0..<count {
            let code = UInt16(try number(2))
            guard code != 0, seen.insert(code).inserted else { throw PropertyError.malformed }
            let type = UInt16(try number(2))
            let access = try number(1)
            let enabled = try number(1)
            _ = try value(type) // factory default
            let current = try value(type)
            let choices: [UInt64]
            switch try number(1) {
            case 0:
                choices = []
            case 1:
                choices = try range(type)
            case 2:
                // v3 has two lists. only offer shared stops, in the active list's order.
                var supported = Set(try enumeration(type))
                choices = try enumeration(type).filter { supported.remove($0) != nil }
            default:
                throw PropertyError.malformed
            }
            // a disabled descriptor can contain a placeholder, e.g. zero remaining card time.
            if let current, enabled == 1 || enabled == 2 {
                let writable = access == 1 && enabled == 1
                result[code] = SonyProperty(code: code, current: current, writable: writable,
                                            choices: choices, width: width(type))
            }
        }
        guard offset == bytes.count else { throw PropertyError.malformed }
        return result
    }

    private mutating func number(_ size: Int) throws -> UInt64 {
        guard size <= bytes.count - offset else { throw PropertyError.malformed }
        var bits: UInt64 = 0
        for i in 0..<size { bits |= UInt64(bytes[offset + i]) << (8 * i) }
        offset += size
        return bits
    }

    private func width(_ type: UInt16) -> Int {
        // ptp pairs signed and unsigned scalar types by increasing width.
        1 << ((Int(type) - 1) / 2)
    }

    private mutating func value(_ type: UInt16) throws -> UInt64? {
        let skip: Int
        switch type {
        case 1...8: return try number(width(type))
        case 9, 10: skip = 16
        case 0x4001...0x400a:
            let elements = Int(try number(4))
            skip = elements * width(type - 0x4000)
        case 0xffff:
            skip = Int(try number(1)) * 2
        default: throw PropertyError.malformed
        }
        guard skip <= bytes.count - offset else { throw PropertyError.malformed }
        offset += skip
        return nil
    }

    private mutating func enumeration(_ type: UInt16) throws -> [UInt64] {
        let count = Int(try number(2))
        guard count <= 4096, count <= remainingChoices else { throw PropertyError.limit }
        remainingChoices -= count
        var values: [UInt64] = []
        for _ in 0..<count {
            if let item = try value(type) { values.append(item) }
        }
        return values
    }

    private mutating func range(_ type: UInt16) throws -> [UInt64] {
        let start = try value(type)
        let end = try value(type)
        let step = try value(type)
        guard let start, let end, let step else { return [] }
        // flipping the sign bit puts signed bounds in unsigned order without overflow.
        let sign: UInt64 = type.isMultiple(of: 2) ? 0 : 1 << (width(type) * 8 - 1)
        let low = start ^ sign, high = end ^ sign
        guard low <= high, step > 0, step & sign == 0 else { return [] }
        let last = (high - low) / step
        // some unrelated continuous controls span the entire 32-bit range.
        guard last < 4096 else { return [] }
        guard last < remainingChoices else { throw PropertyError.limit }
        remainingChoices -= Int(last) + 1
        return (0...last).map { (low + $0 * step) ^ sign }
    }
}
