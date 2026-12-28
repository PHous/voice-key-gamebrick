import Foundation
import CoreGraphics

enum SetupStep: Int, CaseIterable {
    case input = 1, accessibility, pairing, complete

    enum PermissionAction: Equatable {
        case requestInput, requestAccessibility, settings(String)
    }

    func permissionAction(retry: Bool, inputUndecided: Bool) -> PermissionAction? {
        switch self {
        case .input:
            return !retry && inputUndecided ? .requestInput : .settings("Privacy_ListenEvent")
        case .accessibility:
            return retry ? .settings("Privacy_Accessibility") : .requestAccessibility
        case .pairing, .complete:
            return nil
        }
    }

    static func current(input: Bool, access: Bool, connected: Bool) -> Self {
        if !input { return .input }
        if !access { return .accessibility }
        return connected ? .complete : .pairing
    }
}

struct Shortcut: Codable, Hashable {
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

/// A single press can launch one local action. Keyboard chords keep their own
/// down/up lifecycle in KeyMapping, including release when a device disconnects.
struct ButtonAction: Codable, Equatable {
    enum Kind: String, Codable {
        case openURL, openApp, runShortcut
    }

    let type: Kind
    let target: String

    enum Assistant: String, CaseIterable {
        case dot = "ChatGPT Dot"
        case chatGPT = "ChatGPT"
        case claude = "Claude"
        case gemini = "Gemini"

        var action: ButtonAction {
            let url: String
            switch self {
            case .dot: url = "https://chatgpt.com/dots"
            case .chatGPT: url = "https://chatgpt.com/"
            case .claude: url = "https://claude.ai/"
            case .gemini: url = "https://gemini.google.com/"
            }
            return ButtonAction(type: .openURL, target: url)
        }
    }

    var assistant: Assistant? { Assistant.allCases.first { $0.action == self } }

    var webURL: URL? {
        guard type == .openURL, !target.contains("\\"),
              let parts = URLComponents(string: target, encodingInvalidCharacters: false),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil,
              parts.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
        return parts.url
    }

    var valid: Bool {
        guard !target.isEmpty, target == target.trimmingCharacters(in: .whitespacesAndNewlines),
              target.rangeOfCharacter(from: .controlCharacters) == nil else { return false }
        switch type {
        case .openURL: return webURL != nil
        case .openApp: return target.hasPrefix("/") && target.hasSuffix(".app")
        case .runShortcut: return !target.hasPrefix("-")
        }
    }

    var title: String {
        switch type {
        case .openURL: return assistant?.rawValue ?? webURL?.host ?? "网页"
        case .openApp: return URL(fileURLWithPath: target).deletingPathExtension().lastPathComponent
        case .runShortcut: return target
        }
    }

    // No shell, option flags, command substitutions or inherited input.
    var shortcutArguments: [String]? {
        guard type == .runShortcut, valid else { return nil }
        return ["run", target]
    }
}

struct KeyMapping: Codable, Identifiable, Equatable {
    let id: String
    var usage: UInt32
    var name: String
    var shortcut: Shortcut?
    var action: ButtonAction? = nil
    var assigned: Bool { shortcut != nil || action != nil }
    var title: String? { action?.title ?? shortcut?.title }

    mutating func clearAssignment() {
        action = nil
        shortcut = nil
    }

    var page: UInt32? = nil
    var hid: HIDKey { HIDKey(page: page ?? 7, usage: usage) }
}

// Older profiles omit action. A newer, unknown action must disable only its
// own slot, without losing the rest of the profile on the next save.
extension KeyMapping {
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(String.self, forKey: .id)
        usage = try fields.decode(UInt32.self, forKey: .usage)
        name = try fields.decode(String.self, forKey: .name)
        page = try fields.decodeIfPresent(UInt32.self, forKey: .page)
        shortcut = try fields.decodeIfPresent(Shortcut.self, forKey: .shortcut)
        action = try? fields.decode(ButtonAction.self, forKey: .action)
    }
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
        let eligible = candidates.filter { $0.external && $0.supported }
        return eligible.count == 1 ? eligible.first?.registryID : nil
    }

    static func reconnect(from candidates: [DeviceCandidate], last: DeviceIdentity?) -> UInt64? {
        guard let last else { return nil }
        let eligible = candidates.filter { $0.external && $0.supported }
        let exact = eligible.filter { last.matches($0.identity) }
        if exact.count == 1 { return exact[0].registryID }
        guard eligible.count == 1, let only = eligible.first else { return nil }
        let old = DeviceIdentity.usableSerial(last.serial)
        let new = DeviceIdentity.usableSerial(only.identity.serial)
        if let old, let new, old.caseInsensitiveCompare(new) != .orderedSame { return nil }
        if let a = last.vendorID, let b = only.identity.vendorID, a != b { return nil }
        if let a = last.productID, let b = only.identity.productID, a != b { return nil }
        guard let previous = DeviceRegistry.production.definition(for: last),
              DeviceRegistry.production.definition(for: only.identity) == previous else { return nil }
        return only.registryID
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
    static var activityURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/DoubaoIme/.com.apple.xpc.activityd/com.apple.xpc.activity")
    }
    var longPress: Shortcut?
    var toggle: Shortcut?
    var disabled: Bool
    var longDisabled = false
    var toggleDisabled = false
    var savedLong: Shortcut? = nil
    var savedToggle: Shortcut? = nil

    func isDisabled(_ role: DeviceDefinition.VoiceRole?) -> Bool {
        switch role {
        case .longPress: return longDisabled
        case .toggle: return toggleDisabled
        case nil: return false
        }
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
        func resolveKey(_ prefix: String) -> Shortcut? {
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
            return nil
        }
        let longEnabled = settings["isStartASRShortcutEnable"] as? Bool
        let toggleEnabled = settings["isGloableASRShortcutEnable"] as? Bool
        let longKey = resolveKey("asrLongPressShortcut")
        let toggleKey = resolveKey("asrShortcut")
        let disabled = longEnabled == false && toggleEnabled == false &&
            (longKey != nil || toggleKey != nil || !settings.keys.contains { $0.hasSuffix("KeyCode") || $0.hasSuffix("KeyDisplay") })
        return Self(longPress: longEnabled == false ? nil : longKey,
                    toggle: toggleEnabled == false ? nil : toggleKey, disabled: disabled,
                    longDisabled: longEnabled == false, toggleDisabled: toggleEnabled == false, savedLong: longKey, savedToggle: toggleKey)
    }
}

enum BoundIME: String, CaseIterable {
    case doubao = "豆包输入法"
    case wechat = "微信输入法"
}

struct Profile: Codable, Equatable {
    // Only persist user choices. The registry owns hardware and UI metadata.
    private enum CodingKeys: String, CodingKey {
        case bindings, inputMethod, voiceMethods, doubaoAutomatic
    }
    private(set) var device: DeviceDefinition = .gameBrick
    var bindings: [KeyMapping]

    init(device: DeviceDefinition = .gameBrick) {
        self.device = device
        bindings = device.buttons.map(\.mapping)
    }

    var inputMethod: String? = nil
    var voiceMethods: [String: [String: Shortcut]]? = nil
    var doubaoAutomatic: [String: Shortcut]? = nil

    func voiceRole(_ id: String) -> DeviceDefinition.VoiceRole? {
        device.buttons.first { $0.id == id }?.voice
    }

    func otherVoiceKeys(_ id: String) -> Set<Shortcut> {
        guard voiceRole(id) != nil else { return [] }
        return Set(bindings.filter { $0.id != id && voiceRole($0.id) != nil }.compactMap(\.shortcut))
    }

    var voiceConflict: Bool {
        guard boundIME != nil else { return false }
        let keys = bindings.filter { voiceRole($0.id) != nil }.compactMap(\.shortcut)
        return Set(keys).count != keys.count
    }

    var boundIME: BoundIME? { inputMethod.flatMap(BoundIME.init(rawValue:)) }

    mutating func applyVoiceShortcuts(_ selected: [String: Shortcut], using method: BoundIME) {
        let voiceIDs = device.voiceIDs
        let changes = selected.filter { voiceIDs.contains($0.key) && $0.value.valid }
        guard !changes.isEmpty else { return }
        for index in bindings.indices {
            if let value = changes[bindings[index].id] { bindings[index].shortcut = value }
        }
        inputMethod = method.rawValue
        doubaoAutomatic = nil
    }

    func save(to defaults: UserDefaults = .standard) {
        guard valid, let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: device.storageKey)
    }

    static func load(for device: DeviceDefinition = .gameBrick, from defaults: UserDefaults = .standard) -> Profile {
        if let data = defaults.data(forKey: device.storageKey),
           var profile = try? JSONDecoder().decode(Profile.self, from: data) {
            profile.device = device
            // A broken destination must not discard working voice keys or calibration.
            for i in profile.bindings.indices {
                let key = profile.bindings[i]
                if key.shortcut != nil || profile.voiceRole(key.id) != nil || key.action?.valid == false {
                    profile.bindings[i].action = nil
                }
            }
            if profile.valid { return profile }
        }
        if device == .gameBrick {
            for version in stride(from: 5, through: 1, by: -1) {
                if let data = defaults.data(forKey: "gamebrick-profile-v\(version)"),
                   let profile = migrate(data, version: version) { return profile }
            }
        }
        return Profile(device: device)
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

    func resolveInput(_ key: HIDKey) -> HIDKey {
        bindings.first(where: { device.alternate(for: $0, in: bindings) == key })?.hid ?? key
    }

    var valid: Bool {
        !bindings.isEmpty && bindings.count == device.buttons.count &&
        Set(bindings.map(\.id)) == Set(device.buttons.map(\.id)) &&
        Set(bindings.map(\.hid)).count == bindings.count && bindings.allSatisfy {
            $0.hid.page != 0 && $0.usage != 0 && !$0.name.trimmingCharacters(in: .whitespaces).isEmpty &&
            ($0.shortcut?.valid ?? true) &&
            ($0.action == nil || ($0.action?.valid == true && $0.shortcut == nil && voiceRole($0.id) == nil))
        }
    }
    var ready: Bool { valid && !voiceConflict && bindings.contains { $0.assigned } }
}

enum Output: Equatable {
    case shortcut(KeyMapping, Bool)
    case launch(ButtonAction)
}

struct ShortcutPostingState {
    private var held: [String: Shortcut] = [:]

    mutating func transition(_ shortcut: Shortcut, id: String, down: Bool) -> CGEventFlags? {
        if down {
            guard held[id] == nil else { return nil }
            held[id] = shortcut
        } else {
            guard held[id] == shortcut else { return nil }
            held.removeValue(forKey: id)
        }
        let modifier = Shortcut.modifierFlag(for: shortcut.key) != nil
        guard !held.contains(where: { $0.key != id && $0.value == shortcut }) else { return nil }
        var flags = modifier ? 0 : shortcut.postingFlags.rawValue
        for pressed in held.values where Shortcut.modifierFlag(for: pressed.key) != nil {
            flags |= pressed.postingFlags.rawValue
        }
        return CGEventFlags(rawValue: flags)
    }
}

struct ControllerState {
    var pressed = Set<HIDKey>()
    var lastEntry: String?
    private var active: [HIDKey: KeyMapping] = [:]

    mutating func input(usage: UInt32, page: UInt32 = 7, down: Bool, profile: Profile, allowActions: Bool = false) -> [Output] {
        let key = profile.resolveInput(HIDKey(page: page, usage: usage))
        if !down {
            pressed.remove(key)
            guard let previous = active.removeValue(forKey: key) else { return [] }
            return [.shortcut(previous, false)]
        }
        guard let binding = profile.bindings.first(where: { $0.hid == key }) else { return [] }
        guard pressed.insert(key).inserted else { return [] }
        lastEntry = binding.name
        if let action = binding.action {
            guard allowActions, profile.voiceRole(binding.id) == nil,
                  binding.shortcut == nil, action.valid else { return [] }
            return [.launch(action)]
        }
        guard binding.shortcut != nil else { return [] }
        active[key] = binding
        return [.shortcut(binding, true)]
    }
    mutating func reset() -> [Output] {
        let result = active.values.sorted { $0.id < $1.id }.map { Output.shortcut($0, false) }
        active.removeAll()
        pressed.removeAll()
        return result
    }
}

enum VoiceGesture {
    case hold, tap

    static func resolve(role: DeviceDefinition.VoiceRole?, ime: BoundIME?) -> Self {
        role == .toggle && ime != nil ? .tap : .hold
    }

    // Milliseconds. A physical release must not generate a second tap.
    static let tapDuration = 65
}

enum VoiceFocus {
    static func accepts(ownApp: Bool, editing: Bool, secure: Bool) -> Bool {
        !secure && (!ownApp || editing)
    }
}

struct ConnectionRetry {
    private var failures = 0
    private var deadline: TimeInterval = 0
    private var device: UInt64?

    mutating func allow(_ id: UInt64, now: TimeInterval) -> Bool {
        if device != id { self = Self(); device = id }
        return now >= deadline
    }

    mutating func failed(now: TimeInterval) {
        failures = min(failures + 1, 5)
        deadline = now + 0.25 * Double(1 << (failures - 1))
    }
}
