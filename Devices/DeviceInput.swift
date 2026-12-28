import Foundation

// One stream per connection. Value callbacks and keyboard reports can describe
// the same transition. Keep physical keys intact until after calibration.
struct DeviceInput {
    private var report = KeyboardReport()
    private var deduplicator = HIDValueDeduplicator()
    private(set) var held = Set<HIDKey>()

    mutating func changes(_ bytes: [UInt8], reportID: UInt32, for device: DeviceDefinition)
        -> [(key: HIDKey, value: Int)] {
        guard device.reports == .keyboard6KRO,
              let delta = report.update(bytes, reportID: reportID) else { return [] }
        return delta.up.map { (HIDKey(usage: $0), 0) } + delta.down.map { (HIDKey(usage: $0), 1) }
    }

    mutating func accept(_ key: HIDKey, value: Int, now: TimeInterval) -> Bool {
        guard key.isInput, deduplicator.accepts(key, value: value, now: now) else { return false }
        if value == 0 { return held.remove(key) != nil }
        return held.insert(key).inserted
    }
}

struct KeyboardReport {
    private(set) var usages = Set<UInt32>()
    mutating func update(_ bytes: [UInt8], reportID: UInt32) -> (down: [UInt32], up: [UInt32])? {
        let offset = reportID != 0 && bytes.count >= 9 && UInt32(bytes[0]) == reportID ? 1 : 0
        guard bytes.count >= offset + 8 else { return nil }
        let keys = bytes[(offset + 2)..<(offset + 8)]
        guard !keys.contains(where: { (1...3).contains($0) }) else { return nil }
        var next = Set(keys.filter { $0 != 0 }.map(UInt32.init))
        for bit in 0..<8 where bytes[offset] & (1 << bit) != 0 { next.insert(UInt32(224 + bit)) }
        let changes = (next.subtracting(usages).sorted(), usages.subtracting(next).sorted())
        usages = next
        return changes
    }
}

struct HIDValueDeduplicator {
    private var recent: [HIDKey: (value: Int, time: TimeInterval)] = [:]
    mutating func accepts(_ key: HIDKey, value: Int, now: TimeInterval) -> Bool {
        if let last = recent[key], last.value == value, now - last.time < 0.030 { return false }
        recent[key] = (value, now)
        return true
    }
}
