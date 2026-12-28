import Foundation
import CoreGraphics

struct Shortcut: Codable, Equatable {
    var key: UInt16
    var flags: UInt64 = 0
    static let modifierMask: UInt64 = 0x9e0000
    static func postingFlags(for key: UInt16) -> CGEventFlags? {
        switch key {
        case 54, 55: .maskCommand
        case 56, 60: .maskShift
        case 58, 61: .maskAlternate
        case 59, 62: .maskControl
        case 63: .maskSecondaryFn
        default: nil
        }
    }
    static func modifierFlag(for key: UInt16) -> UInt64? {
        postingFlags(for: key)?.rawValue
    }
    var postingFlags: CGEventFlags {
        let side: UInt64
        switch key {
        case 55: side = 0x08
        case 54: side = 0x10
        case 56: side = 0x02
        case 60: side = 0x04
        case 58: side = 0x20
        case 61: side = 0x40
        case 59: side = 0x01
        case 62: side = 0x2000
        default: side = 0
        }
        return CGEventFlags(rawValue: (Self.modifierFlag(for: key) ?? (flags & Self.modifierMask)) | side)
    }
    var valid: Bool {
        key <= 127 && flags & ~Self.modifierMask == 0 && (Self.modifierFlag(for: key) == nil || flags == Self.modifierFlag(for: key))
    }
    var title: String {
        if let modifier = Self.modifierFlag(for: key) {
            return [54:"右 Command",55:"左 Command",56:"左 Shift",60:"右 Shift",58:"左 Option",61:"右 Option",59:"左 Control",62:"右 Control",63:"Fn"][key] ?? "修饰键 \(modifier)"
        }
        let names = Self.keyNames
        let prefix = [(UInt64(0x40000),"⌃"),(0x80000,"⌥"),(0x20000,"⇧"),(0x100000,"⌘"),(0x800000,"Fn+")].filter { flags & $0.0 != 0 }.map(\.1).joined()
        return prefix + (names[key] ?? "键码 \(key)")
    }
    static let keyNames: [UInt16:String] = [0:"A",1:"S",2:"D",3:"F",4:"H",5:"G",6:"Z",7:"X",8:"C",9:"V",11:"B",12:"Q",13:"W",14:"E",15:"R",16:"Y",17:"T",18:"1",19:"2",20:"3",21:"4",22:"6",23:"5",24:"=",25:"9",26:"7",27:"-",28:"8",29:"0",30:"]",31:"O",32:"U",33:"[",34:"I",35:"P",36:"Return",37:"L",38:"J",39:"'",40:"K",41:";",42:"\\",43:",",44:"/",45:"N",46:"M",47:".",48:"Tab",49:"Space",51:"Delete",53:"Esc",105:"F13",107:"F14",113:"F15",106:"F16",64:"F17",79:"F18",80:"F19",122:"F1",120:"F2",99:"F3",118:"F4",96:"F5",97:"F6",98:"F7",100:"F8",101:"F9",109:"F10",103:"F11",111:"F12",123:"←",124:"→",125:"↓",126:"↑"]
}

struct HIDKey: Codable, Hashable {
    var page: UInt32 = 7
    var usage: UInt32

    var isInput: Bool {
        page != 0 && usage != 0 && usage != UInt32.max &&
            !(page == 7 && (1...3).contains(usage))
    }
}

struct KeyMapping: Codable, Identifiable, Equatable {
    let id: String
    var usage: UInt32
    var name: String
    var shortcut: Shortcut?
    var page: UInt32? = nil
    var hid: HIDKey { HIDKey(page: page ?? 7, usage: usage) }
}

struct DeviceIdentity: Codable, Hashable {
    let name: String
    let transport: String
    let vendorID: UInt32?
    let productID: UInt32?
    let serial: String?

    static func usableSerial(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        let meaningful = value.filter { $0 != ":" && $0 != "-" && $0 != " " }
        guard !meaningful.isEmpty, meaningful.contains(where: { $0 != "0" }) else { return nil }
        return value
    }

    func matches(_ other: DeviceIdentity) -> Bool {
        let leftSerial = Self.usableSerial(serial)
        let rightSerial = Self.usableSerial(other.serial)
        if let leftSerial, let rightSerial, leftSerial.caseInsensitiveCompare(rightSerial) != .orderedSame { return false }
        return name.caseInsensitiveCompare(other.name) == .orderedSame &&
            transport.caseInsensitiveCompare(other.transport) == .orderedSame &&
            vendorID == other.vendorID && productID == other.productID
    }
}

struct DeviceCandidate: Equatable {
    let registryID: UInt64
    let identity: DeviceIdentity
    let supported: Bool
    let external: Bool
}

enum DeviceSelection {
    static func initial(from candidates: [DeviceCandidate]) -> UInt64? {
        candidates.first { $0.external && $0.supported }?.registryID
    }

    static func reconnect(from candidates: [DeviceCandidate], last: DeviceIdentity?) -> UInt64? {
        guard let last else { return nil }
        return candidates.first { $0.external && $0.supported && last.matches($0.identity) }?.registryID
    }
}

struct DoubaoShortcuts: Equatable {
    static let method = "豆包输入法"
    static let domains = [
        "com.bytedance.inputmethod.doubaoime",
        "com.bytedance.inputmethod.doubaoime.settings",
        "96L78H6LMH.com.bytedance.inputmethod.doubaoime.shared",
        "com.bytedance.inputmethod.doubaoime.pinyin"
    ]
    static let settingKeys = [
        "isStartASRShortcutEnable", "isGloableASRShortcutEnable",
        "asrLongPressShortcutKeyCode", "asrLongPressShortcutModifierFlags", "asrLongPressShortcutKeyDisplay",
        "asrShortcutKeyCode", "asrShortcutModifierFlags", "asrShortcutKeyDisplay"
    ]
    static let fn = Shortcut(key: 63, flags: 0x800000)
    static let rightOption = Shortcut(key: 61, flags: 0x080000)
    static let legacyAutomatic = ["A": fn, "B": rightOption]
    static var activityURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/DoubaoIme/.com.apple.xpc.activityd/com.apple.xpc.activity")
    }
    var a: Shortcut?
    var b: Shortcut?
    var disabled: Bool

    var mappings: [String: Shortcut] {
        var result: [String: Shortcut] = [:]
        result["A"] = a
        result["B"] = b
        return result
    }

    static func read(defaults: UserDefaults = .standard, activityURL: URL = DoubaoShortcuts.activityURL) -> Self {
        var settings: [String: Any] = [:]
        for domain in domains {
            let values = defaults.persistentDomain(forName: domain) ?? [:]
            let suite = UserDefaults(suiteName: domain)
            for key in settingKeys where settings[key] == nil {
                settings[key] = values[key] ?? suite?.object(forKey: key)
            }
        }
        if let data = try? Data(contentsOf: activityURL),
           let archived = Self.settings(fromActivityData: data) {
            for prefix in ["asrLongPressShortcut", "asrShortcut"] {
                if archived[prefix + "KeyCode"] != nil || archived[prefix + "KeyDisplay"] != nil {
                    for key in settingKeys where key.hasPrefix(prefix) { settings[key] = nil }
                }
            }
            for key in settingKeys where archived[key] != nil { settings[key] = archived[key] }
        }
        guard settings.keys.contains(where: { $0.hasSuffix("KeyCode") || $0.hasSuffix("KeyDisplay") }) else {
            return Self(a: nil, b: nil, disabled: false)
        }
        return resolve(settings)
    }

    static func settings(fromActivityData data: Data) -> [String: Any]? {
        let marker = Data("bplist00".utf8)
        var starts: [Int] = []
        var search = data.startIndex
        while let range = data.range(of: marker, options: [], in: search..<data.endIndex) {
            starts.append(range.lowerBound)
            search = range.upperBound
        }
        var latest: [String: Any]?
        for (index, start) in starts.enumerated() {
            let end = index + 1 < starts.count ? starts[index + 1] : data.endIndex
            guard let dictionary = archivedDictionary(from: data, start: start, end: end),
                  settingKeys.contains(where: { dictionary[$0] != nil }) else { continue }
            latest = dictionary
        }
        return latest
    }

    private static func archivedDictionary(from data: Data, start: Int, end: Int) -> [String: Any]? {
        var trimmedEnd = end
        while trimmedEnd > start, data[trimmedEnd - 1] == 0 {
            trimmedEnd -= 1
        }
        let limit = min(64, max(0, trimmedEnd - start - 40))
        for back in 0...limit {
            let candidate = Data(data[start..<(trimmedEnd - back)])
            var format = PropertyListSerialization.PropertyListFormat.binary
            guard let plist = try? PropertyListSerialization.propertyList(from: candidate, options: [], format: &format) as? [String: Any] else { continue }
            if plist["$archiver"] == nil { return plist }
            guard plist["$archiver"] as? String == "NSKeyedArchiver" else { continue }
            let classes: [AnyClass] = [NSDictionary.self, NSArray.self, NSString.self, NSNumber.self, NSNull.self, NSData.self, NSDate.self]
            guard let object = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: classes, from: candidate),
                  let dictionary = object as? [String: Any] else { continue }
            return dictionary
        }
        return nil
    }

    static func displayShortcut(_ display: String) -> Shortcut? {
        let normalized = display.lowercased().replacingOccurrences(of: " ", with: "")
        let modifiers: [(UInt16, [String])] = [
            (63, ["fn", "🌐", "地球键"]),
            (61, ["右option", "右⌥", "rightoption", "右alt"]),
            (58, ["左option", "左⌥", "leftoption", "左alt", "option", "⌥"]),
            (54, ["右command", "右⌘", "rightcommand", "右cmd"]),
            (55, ["左command", "左⌘", "leftcommand", "左cmd", "command", "⌘"]),
            (62, ["右control", "右⌃", "rightcontrol", "右ctrl"]),
            (59, ["左control", "左⌃", "leftcontrol", "左ctrl", "control", "⌃"]),
            (60, ["右shift", "右⇧", "rightshift"]),
            (56, ["左shift", "左⇧", "leftshift", "shift", "⇧"])
        ]
        if let entry = modifiers.first(where: { $0.1.contains(normalized) }) {
            return Shortcut(key: entry.0, flags: Shortcut.modifierFlag(for: entry.0)!)
        }
        var keyText = normalized
        var flags: UInt64 = 0
        for (tokens, flag): ([String], UInt64) in [
            (["control+", "ctrl+", "⌃"], 0x40000),
            (["option+", "alt+", "⌥"], 0x80000),
            (["shift+", "⇧"], 0x20000),
            (["command+", "cmd+", "⌘"], 0x100000),
            (["fn+"], 0x800000)
        ] {
            for token in tokens where keyText.contains(token) {
                keyText = keyText.replacingOccurrences(of: token, with: "")
                flags |= flag
            }
        }
        guard let key = Shortcut.keyNames.first(where: { $0.value.lowercased() == keyText })?.key else { return nil }
        return Shortcut(key: key, flags: flags)
    }

    static func resolve(_ settings: [String: Any]) -> Self {
        func resolveKey(_ prefix: String, fallback: Shortcut) -> Shortcut? {
            if let display = settings[prefix + "KeyDisplay"] as? String {
                let text = display.trimmingCharacters(in: .whitespacesAndNewlines)
                if ["未设置", "无", "none", "not set", "未配置"].contains(text.lowercased()) { return nil }
                if let shortcut = displayShortcut(text) { return shortcut }
            }
            if let number = settings[prefix + "KeyCode"] as? NSNumber {
                guard number.intValue >= 0, number.intValue <= 127 else { return nil }
                let key = number.uint16Value
                let flags = (settings[prefix + "ModifierFlags"] as? NSNumber)?.uint64Value ?? 0
                let masked = flags & Shortcut.modifierMask
                let shortcut = Shortcut(key: key, flags: masked == 0 ? Shortcut.modifierFlag(for: key) ?? 0 : masked)
                return shortcut.valid ? shortcut : nil
            }
            return settings[prefix + "KeyDisplay"] == nil ? fallback : nil
        }
        let longEnabled = settings["isStartASRShortcutEnable"] as? Bool
        let toggleEnabled = settings["isGloableASRShortcutEnable"] as? Bool
        let longKey = resolveKey("asrLongPressShortcut", fallback: fn)
        let toggleKey = resolveKey("asrShortcut", fallback: rightOption)
        let disabled = longEnabled == false && toggleEnabled == false && (longKey != nil || toggleKey != nil)
        if longKey == nil && toggleKey == nil { return Self(a: nil, b: nil, disabled: false) }
        return Self(a: longEnabled == false ? nil : longKey,
                    b: toggleEnabled == false ? nil : toggleKey, disabled: disabled)
    }
}

struct Profile: Codable, Equatable {
    static let storageKey = "gamebrick-profile-v6"
    var bindings = [KeyMapping(id: "A", usage: 4, name: "语音键 A"), KeyMapping(id: "B", usage: 5, name: "语音键 B"),
                    KeyMapping(id: "↑", usage: 82, name: "AI 入口 1"), KeyMapping(id: "↓", usage: 81, name: "AI 入口 2"),
                    KeyMapping(id: "←", usage: 80, name: "AI 入口 3"), KeyMapping(id: "→", usage: 79, name: "AI 入口 4")]
    var inputMethod: String? = nil
    var voiceMethods: [String: [String: Shortcut]]? = nil
    var doubaoAutomatic: [String: Shortcut]? = nil

    private var abShortcuts: [String: Shortcut] {
        var result: [String: Shortcut] = [:]
        for binding in bindings where ["A", "B"].contains(binding.id) {
            if let shortcut = binding.shortcut { result[binding.id] = shortcut }
        }
        return result
    }

    mutating func selectInputMethod(_ name: String, doubao: DoubaoShortcuts? = nil) {
        let current = inputMethod ?? "待选择"
        guard current != name else { return }
        var profiles = voiceMethods ?? [:]
        profiles[current] = abShortcuts
        inputMethod = name
        voiceMethods = profiles
        if name == DoubaoShortcuts.method {
            let settings = doubao ?? .read()
            if voiceMethods?[name] == nil && (settings.disabled || !settings.mappings.isEmpty) {
                voiceMethods?[name] = settings.mappings
                doubaoAutomatic = settings.mappings
            } else if voiceMethods?[name] != nil {
                for index in bindings.indices where ["A", "B"].contains(bindings[index].id) {
                    bindings[index].shortcut = voiceMethods?[name]?[bindings[index].id]
                }
                syncDoubaoIfAutomatic(settings)
            }
        }
        for index in bindings.indices where ["A", "B"].contains(bindings[index].id) {
            bindings[index].shortcut = voiceMethods?[name]?[bindings[index].id]
        }
    }

    mutating func syncDoubaoIfAutomatic(_ settings: DoubaoShortcuts) {
        guard inputMethod == DoubaoShortcuts.method, settings.disabled || !settings.mappings.isEmpty else { return }
        let previous = doubaoAutomatic
        var automatic = previous
        let targets = settings.mappings
        for index in bindings.indices where ["A", "B"].contains(bindings[index].id) {
            let id = bindings[index].id
            let current = bindings[index].shortcut
            let eligible = current == DoubaoShortcuts.legacyAutomatic[id] ||
                (previous != nil && current == previous?[id]) || (previous == nil && voiceMethods?[DoubaoShortcuts.method] == nil && current == nil)
            guard eligible else { continue }
            let target = targets[id]
            bindings[index].shortcut = target
            if automatic == nil { automatic = [:] }
            if let target {
                automatic?[id] = target
            } else {
                automatic?.removeValue(forKey: id)
            }
        }
        guard automatic != nil else { return }
        doubaoAutomatic = automatic
        let current = abShortcuts
        voiceMethods = voiceMethods ?? [:]
        voiceMethods?[DoubaoShortcuts.method] = current
    }

    static func load(from defaults: UserDefaults = .standard) -> Profile {
        if let data = defaults.data(forKey: storageKey),
           let profile = try? JSONDecoder().decode(Profile.self, from: data), profile.valid { return profile }
        for version in stride(from: 5, through: 1, by: -1) {
            if let data = defaults.data(forKey: "gamebrick-profile-v\(version)"),
               let profile = migrate(data, version: version) { return profile }
        }
        return Profile()
    }

    static func migrate(_ data: Data, version: Int) -> Profile? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let old = root["bindings"] as? [[String: Any]] else { return nil }
        func shortcut(_ raw: Any?) -> Shortcut? {
            guard let raw, JSONSerialization.isValidJSONObject(raw),
                  let data = try? JSONSerialization.data(withJSONObject: raw),
                  let decoded = try? JSONDecoder().decode(Shortcut.self, from: data), decoded.valid else { return nil }
            return decoded
        }
        func slot(_ row: [String: Any], _ kind: String) -> Shortcut? {
            shortcut(row[kind + "Shortcut"]) ?? shortcut(row[kind]) ?? shortcut((row[kind] as? [String: Any])?["shortcut"])
        }
        func voice(_ row: [String: Any]) -> [String: Shortcut] {
            let aRow = row["A"] as? [String: Any] ?? [:]
            let bRow = row["B"] as? [String: Any] ?? [:]
            let hold = shortcut(row["A.hold"]) ?? slot(aRow, "hold")
            let tap = shortcut(row["A.tap"]) ?? slot(aRow, "tap")
            let a = aRow["trigger"] as? String == "disabled" ? nil : hold ?? shortcut(row["A"]) ?? shortcut(aRow["shortcut"]) ?? tap
            let explicitB = bRow["trigger"] as? String == "disabled" ? nil : shortcut(row["B"]) ?? shortcut(bRow["shortcut"]) ?? shortcut(row["B.tap"]) ?? slot(bRow, "tap") ?? shortcut(row["B.hold"]) ?? slot(bRow, "hold")
            let b = bRow["trigger"] as? String == "disabled" ? nil : (explicitB == a || explicitB == nil ? tap : explicitB)
            var result: [String: Shortcut] = [:]
            result["A"] = a
            if b != a { result["B"] = b }
            return result
        }
        func normalizeDoubao(_ mapping: [String: Shortcut]) -> [String: Shortcut] {
            if mapping["A"] == DoubaoShortcuts.fn && (mapping["B"] == nil || mapping["B"] == DoubaoShortcuts.fn) {
                return ["A": DoubaoShortcuts.fn, "B": DoubaoShortcuts.rightOption]
            }
            return mapping
        }
        var result = Profile()
        result.inputMethod = root["inputMethod"] as? String
        for index in result.bindings.indices {
            let id = result.bindings[index].id
            guard let row = old.first(where: { $0["id"] as? String == id }) else { continue }
            let name = row["name"] as? String
            if let name, !(id == "A" && name == "按住说话"), !(id == "B" && name == "开始 / 结束说话") { result.bindings[index].name = name }
            if let usage = row["usage"] as? UInt32 { result.bindings[index].usage = usage }
            if let page = row["page"] as? UInt32 { result.bindings[index].page = page }
            if let key = row["hid"] as? [String: Any] {
                if let usage = key["usage"] as? UInt32 { result.bindings[index].usage = usage }
                if let page = key["page"] as? UInt32 { result.bindings[index].page = page }
            }
            if row["trigger"] as? String == "disabled" { continue }
            let hold = slot(row, "hold"), tap = slot(row, "tap")
            result.bindings[index].shortcut = (id == "A" ? hold ?? tap : tap ?? hold) ?? shortcut(row["shortcut"])
        }
        if version == 5, result.bindings[1].shortcut == result.bindings[0].shortcut || result.bindings[1].shortcut == nil {
            if let aRow = old.first(where: { $0["id"] as? String == "A" }),
               let tap = slot(aRow, "tap"), tap != result.bindings[0].shortcut {
                result.bindings[1].shortcut = tap
            } else { result.bindings[1].shortcut = nil }
        }
        if let methods = root["voiceMethods"] as? [String: [String: Any]] {
            result.voiceMethods = methods.mapValues(voice)
            if let mapping = result.voiceMethods?[DoubaoShortcuts.method] {
                result.voiceMethods?[DoubaoShortcuts.method] = normalizeDoubao(mapping)
            }
        }
        if result.inputMethod == DoubaoShortcuts.method {
            let current = Dictionary(uniqueKeysWithValues: result.bindings.prefix(2).compactMap { key in key.shortcut.map { (key.id, $0) } })
            let normalized = normalizeDoubao(current)
            for index in 0..<2 { result.bindings[index].shortcut = normalized[result.bindings[index].id] }
        }
        if result.inputMethod != nil, result.bindings[0].shortcut == result.bindings[1].shortcut {
            result.bindings[1].shortcut = nil
        }
        return result.valid ? result : nil
    }

    @discardableResult mutating func learnUsage(_ usage: UInt32, page: UInt32 = 7, for id: String) -> String? {
        let key = HIDKey(page: page, usage: usage)
        guard key.isInput, let index = bindings.firstIndex(where: { $0.id == id }) else { return nil }
        let previous = bindings[index].hid
        let other = bindings.firstIndex(where: { $0.id != id && $0.hid == key })
        if let other {
            bindings[other].usage = previous.usage
            bindings[other].page = previous.page
        }
        bindings[index].usage = usage
        bindings[index].page = page
        return other.map { bindings[$0].id }
    }

    func gameBrickAlternate(for binding: KeyMapping) -> HIDKey? {
        let alternate: HIDKey
        switch (binding.id, binding.hid.page, binding.hid.usage) {
        case ("A", 7, 4): alternate = HIDKey(usage: 40)
        case ("B", 7, 5): alternate = HIDKey(usage: 44)
        default: return nil
        }
        return bindings.contains(where: { $0.hid == alternate }) ? nil : alternate
    }

    func resolveGameBrickInput(_ key: HIDKey) -> HIDKey {
        bindings.first(where: { gameBrickAlternate(for: $0) == key })?.hid ?? key
    }

    var valid: Bool {
        Set(bindings.map(\.id)) == Set(["A","B","↑","↓","←","→"]) && bindings.count == 6 &&
        Set(bindings.map(\.hid)).count == bindings.count && bindings.allSatisfy {
            $0.hid.page != 0 && $0.usage != 0 && !$0.name.trimmingCharacters(in: .whitespaces).isEmpty && ($0.shortcut?.valid ?? true)
        }
    }
    var ready: Bool { valid && bindings.contains { $0.shortcut != nil } }
}

enum Output: Equatable {
    case shortcut(KeyMapping, Bool)
}

struct ControllerState {
    var pressed = Set<HIDKey>()
    var lastEntry: String?
    private var active: [HIDKey: KeyMapping] = [:]

    mutating func input(usage: UInt32, page: UInt32 = 7, down: Bool, profile: Profile) -> [Output] {
        let key = HIDKey(page: page, usage: usage)
        guard let binding = profile.bindings.first(where: { $0.hid == key }) else { return [] }
        if down {
            guard pressed.insert(key).inserted else { return [] }
            lastEntry = binding.name
            guard binding.shortcut != nil else { return [] }
            active[key] = binding
            return [.shortcut(binding, true)]
        }
        pressed.remove(key)
        guard let previous = active.removeValue(forKey: key) else { return [] }
        return [.shortcut(previous, false)]
    }
    mutating func reset() -> [Output] {
        let result = active.values.sorted { $0.id < $1.id }.map { Output.shortcut($0, false) }
        active.removeAll()
        pressed.removeAll()
        return result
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
