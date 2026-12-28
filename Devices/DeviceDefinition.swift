import Foundation

struct DeviceDefinition: Equatable {
    enum VoiceRole { case longPress, toggle }
    enum Layout { case list, gameBrick }
    enum Reports { case valuesOnly, keyboard6KRO }

    struct Button: Equatable {
        let id: String
        let name: String
        let key: HIDKey
        var alternate: HIDKey? = nil
        var voice: VoiceRole? = nil

        var mapping: KeyMapping {
            KeyMapping(id: id, usage: key.usage, name: name, page: key.page == 7 ? nil : key.page)
        }
    }

    let id: String
    let title: String
    let vendorID: UInt32
    let productID: UInt32
    var nameFragments: [String] = []
    var reports: Reports = .valuesOnly
    var layout: Layout = .list
    var pairingSteps = ["连接 USB 设备或在蓝牙设置中配对手柄，完成后回到这里。"]
    var pairingHint: String? = nil
    let buttons: [Button]

    var storageKey: String { "\(id)-profile-v6" }
    var voiceIDs: [String] { buttons.filter { $0.voice != nil }.map(\.id) }

    func matchesName(_ name: String) -> Bool {
        let normalized = name.lowercased()
        return nameFragments.contains { normalized.contains($0.lowercased()) }
    }

    func voiceMappings(_ shortcuts: DoubaoShortcuts) -> [String: Shortcut] {
        var result: [String: Shortcut] = [:]
        for button in buttons {
            switch button.voice {
            case .longPress: result[button.id] = shortcuts.longPress
            case .toggle: result[button.id] = shortcuts.toggle
            case nil: continue
            }
        }
        return result
    }

    // Learned codes take precedence, including when another key claims the alias.
    func alternate(for binding: KeyMapping, in bindings: [KeyMapping]) -> HIDKey? {
        guard let button = buttons.first(where: { $0.id == binding.id }),
              button.key == binding.hid, let alternate = button.alternate,
              !bindings.contains(where: { $0.hid == alternate }) else { return nil }
        return alternate
    }
}

struct DeviceRegistry {
    static let production = DeviceRegistry(devices: [.gameBrick])
    let devices: [DeviceDefinition]

    // A saved identity has no interface information. Only use this for offline settings.
    func definition(for identity: DeviceIdentity) -> DeviceDefinition? {
        devices.first { $0.vendorID == identity.vendorID && $0.productID == identity.productID }
            ?? devices.first { $0.matchesName(identity.name) }
    }

    func match(_ identity: DeviceIdentity, builtIn: Bool, page: UInt32, usage: UInt32) -> DeviceDefinition? {
        guard !builtIn, page == 1, usage == 6, identity.externalTransport else { return nil }
        return definition(for: identity)
    }
}

extension DeviceIdentity {
    var externalTransport: Bool {
        let kind = transport.lowercased()
        return kind.contains("usb") || kind.contains("bluetooth") || kind.contains("ble")
    }
}
