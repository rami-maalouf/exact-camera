import Foundation

private func bytes(_ value: UInt64, width: Int) -> [UInt8] {
    (0..<width).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
}

private func snapshot(_ descriptors: [[UInt8]]) -> Data {
    Data(bytes(UInt64(descriptors.count), width: 8) + descriptors.flatMap { $0 })
}

private func refused<T>(_ operation: () throws -> T, line: UInt = #line) {
    do {
        _ = try operation()
        preconditionFailure("expected rejection", line: line)
    } catch {}
}

@main
enum PropertiesTests {
    static func main() throws {
        // f/5.6, four supported values, two active, a repeated stop and an unsupported one.
        let aperture: [UInt8] = [
            7, 0x50, 4, 0, 1, 1, 0x5e, 1, 0x30, 2, 2,
            4, 0, 0x5e, 1, 0x30, 2, 0x76, 2, 0x20, 3,
            4, 0, 0x76, 2, 0x30, 2, 0x76, 2, 0, 1
        ]
        let compensation: [UInt8] = [
            0x10, 0x50, 3, 0, 1, 1, 0, 0, 0xd4, 0xfe, 1, 0xd4, 0xfe, 0x2c, 1, 0x2c, 1
        ]
        let text: [UInt8] = [1, 0xd0, 255, 255, 0, 1, 0, 2, 65, 0, 0, 0, 0]
        let array: [UInt8] = [
            2, 0xd0, 4, 0x40, 0, 1, 0, 0, 0, 0, 2, 0, 0, 0, 1, 2, 3, 4,
            2, 1, 0, 0, 0, 0, 0, 1, 0, 1, 0, 0, 0, 5, 6
        ]
        let wide: [UInt8] = [3, 0xd0, 10, 0, 0, 1] + Array(repeating: 0, count: 33)
        let mixed = snapshot([text, aperture, array, wide, compensation])
        let props = try SonyProperty.decode(mixed)
        precondition(props.count == 2)
        let lens = props[0x5007]!
        precondition(lens.width == 2 && lens.current == 560 && lens.choices == [630, 560])
        precondition((try? lens.payload(630)) == Data([0x76, 2]))
        refused { try lens.payload(800) }
        refused { try lens.payload(256) }
        let ev = props[0x5010]!
        precondition(ev.current == 0xfed4 && ev.choices == [0xfed4, 0, 300])
        precondition((try? ev.payload(0xfed4)) == Data([0xd4, 0xfe]))
        refused { try ev.payload(150) }
        refused { try ev.payload(UInt64.max - 299) }

        let supported = Array(aperture.dropLast(10))
        let refreshed = try SonyProperty.decode(snapshot([supported + [1, 0, 0x20, 3]]))[0x5007]!
        precondition(refreshed.choices == [800])
        refused { try refreshed.payload(630) }
        let empty = try SonyProperty.decode(snapshot([supported + [0, 0]]))[0x5007]!
        refused { try empty.payload(560) }
        for (index, flag) in [(4, 0), (4, 0x81), (5, 2)] {
            var locked = aperture
            locked[index] = UInt8(flag)
            let p = try SonyProperty.decode(snapshot([locked]))[0x5007]!
            precondition(!p.writable)
            refused { try p.payload(630) }
        }
        for flag: UInt8 in [0, 255] {
            var disabled = aperture
            disabled[5] = flag
            let hidden = try SonyProperty.decode(snapshot([disabled]))
            precondition(hidden[0x5007] == nil)
        }

        for width in [1, 2, 4, 8] {
            let raw = bytes(0xfefdfcfbfaf9f8f7, width: width)
            let row: [UInt8] = [4, 0xd0, UInt8(width.trailingZeroBitCount * 2 + 2), 0, 1, 1]
            let list: [UInt8] = [1, 0] + raw
            let p = try SonyProperty.decode(snapshot([row + raw + raw + [2] + list + list]))[0xd004]!
            precondition(p.width == width && (try? p.payload(p.current)) == Data(raw))
        }
        for width in [0, 1, 3, 16] {
            let invalid = SonyProperty(code: 1, current: 0, writable: true, choices: [256], width: width)
            refused { try invalid.payload(256) }
        }
        let range: [UInt8] = [5, 0xd0, 8, 0, 1, 1] + Array(repeating: 0, count: 16) + [1]
        for step: UInt64 in [0, 1] {
            let bounds = bytes(0, width: 8) + bytes(UInt64.max, width: 8) + bytes(step, width: 8)
            let p = try SonyProperty.decode(snapshot([range + bounds]))[0xd005]!
            precondition(p.choices.isEmpty)
        }
        for end in 0..<mixed.count {
            refused { try SonyProperty.decode(mixed.prefix(end)) }
        }
        refused { try SonyProperty.decode(mixed + Data([0])) }
        refused { try SonyProperty.decode(snapshot([text, text])) }
        refused { try SonyProperty.decode(snapshot([])) }
        refused { try SonyProperty.decode(snapshot([[1, 0xd0, 0, 0, 0, 1, 0, 0, 0]])) }
        refused { try SonyProperty.decode(snapshot([[1, 0xd0, 2, 0, 0, 1, 0, 0, 3]])) }
        refused { try SonyProperty.decode(snapshot([[1, 0xd0, 10, 0x40, 0, 1, 255, 255, 255, 255]])) }
        let rows = (1...4097).map { bytes(UInt64($0), width: 2) + [2, 0, 1, 1, 0, 0, 0] }
        let full = try SonyProperty.decode(snapshot(Array(rows.dropLast())))
        precondition(full.count == 4096 && full[1]!.choices.isEmpty)
        refused { try full[1]!.payload(0) }
        refused { try SonyProperty.decode(snapshot(rows)) }
        let huge = [UInt8](repeating: 0, count: 4 * 1024 * 1024)
        let blob: [UInt8] = [1, 0xd0, 2, 0x40, 0, 1, 0, 0, 0, 0, 0, 0, 64, 0]
        refused { try SonyProperty.decode(snapshot([blob + huge + [0]])) }
        let values = Array(repeating: UInt8(0), count: 4097 * 2)
        refused { try SonyProperty.decode(snapshot([supported + [1, 16] + values])) }
        let ranges = (1...17).map { [UInt8($0), 0xd0, 4, 0, 1, 1, 0, 0, 0, 0, 1, 0, 0, 255, 15, 1, 0] }
        let bounded = try SonyProperty.decode(snapshot(Array(ranges.dropLast())))
        precondition(bounded.count == 16 && bounded[0xd010]?.choices.count == 4096)
        refused { try SonyProperty.decode(snapshot(ranges)) }
        print("Sony property tests passed")
    }
}
