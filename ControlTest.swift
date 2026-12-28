import Foundation
import CoreGraphics

@main struct ControlTest {
    static func main() throws {
        testDirectMapping()
        testLongPressKeepsHeld()
        testShortcuts()
        testLearning()
        testGameBrickPhysicalKeys()
        testDeviceReconnection()
        try testMigration()
        testReports()
        testDoubao()
        try testDoubaoActivityArchive()
        testDoubaoAutomaticSync()
        try testDoubaoAutomaticMigration()
        print("GameBrick control, reconnect, migration, reports and Doubao tests passed")
    }

    static func testDirectMapping() {
        var profile = Profile()
        assert(profile.valid && !profile.ready)
        var state = ControllerState()
        assert(state.input(usage: 4, down: true, profile: profile).isEmpty)
        assert(state.pressed == [HIDKey(usage: 4)])
        assert(state.input(usage: 4, down: false, profile: profile).isEmpty)
        assert(state.pressed.isEmpty)
        for index in profile.bindings.indices {
            profile.bindings[index].shortcut = Shortcut(key: UInt16(10 + index))
        }
        assert(profile.ready)
        for binding in profile.bindings {
            assert(state.input(usage: binding.usage, down: true, profile: profile) == [.shortcut(binding, true)])
            assert(state.input(usage: binding.usage, down: true, profile: profile).isEmpty)
        }
        assert(state.pressed.count == 6)
        for binding in profile.bindings.reversed() {
            assert(state.input(usage: binding.usage, down: false, profile: profile) == [.shortcut(binding, false)])
        }
        assert(state.pressed.isEmpty)

        let a = profile.bindings[0]
        let b = profile.bindings[1]
        assert(state.input(usage: 4, down: true, profile: profile) == [.shortcut(a, true)])
        assert(state.input(usage: 5, down: true, profile: profile) == [.shortcut(b, true)])
        assert(state.input(usage: 4, down: true, profile: profile).isEmpty)
        assert(state.reset() == [.shortcut(a, false), .shortcut(b, false)])
        assert(state.pressed.isEmpty && state.reset().isEmpty)
        assert(state.input(usage: 4, page: 12, down: true, profile: profile).isEmpty)

        var dedup = HIDValueDeduplicator()
        let key = HIDKey(usage: 4)
        assert(dedup.accepts(key, value: 1, now: 1))
        assert(!dedup.accepts(key, value: 1, now: 1.02))
        assert(dedup.accepts(key, value: 0, now: 1.021))
        assert(dedup.accepts(key, value: 1, now: 1.022))
        assert(dedup.accepts(key, value: 1, now: 1.06))
    }

    static func testLongPressKeepsHeld() {
        var profile = Profile()
        profile.bindings[0].shortcut = Shortcut(key: 0)
        let a = profile.bindings[0]
        var state = ControllerState()
        assert(state.input(usage: 4, down: true, profile: profile) == [.shortcut(a, true)])
        Thread.sleep(forTimeInterval: 0.35)
        assert(state.pressed == [HIDKey(usage: 4)])
        assert(state.input(usage: 4, down: true, profile: profile).isEmpty)
        assert(state.input(usage: 4, down: false, profile: profile) == [.shortcut(a, false)])
        assert(state.pressed.isEmpty)
    }

    static func testShortcuts() {
        let modifiers: [(UInt16, UInt64, String)] = [
            (63, 0x800000, "Fn"), (61, 0x080000, "右 Option"),
            (54, 0x100000, "右 Command"), (55, 0x100000, "左 Command"),
            (62, 0x040000, "右 Control"), (59, 0x040000, "左 Control"),
            (56, 0x020000, "左 Shift"), (60, 0x020000, "右 Shift"),
            (58, 0x080000, "左 Option")
        ]
        for (key, flags, name) in modifiers {
            assert(Shortcut(key: key, flags: flags).valid)
            assert(Shortcut(key: key, flags: flags).title == name)
            assert(!Shortcut(key: key, flags: 0).valid)
        }
        let postingFlags: [(UInt16, CGEventFlags)] = [
            (54, .maskCommand), (55, .maskCommand),
            (56, .maskShift), (60, .maskShift),
            (58, .maskAlternate), (61, .maskAlternate),
            (59, .maskControl), (62, .maskControl),
            (63, .maskSecondaryFn)
        ]
        let sides: [UInt16: UInt64] = [55: 8, 54: 16, 56: 2, 60: 4, 58: 32, 61: 64, 59: 1, 62: 0x2000, 63: 0]
        for (key, flag) in postingFlags {
            assert(Shortcut.postingFlags(for: key) == flag)
            let shortcut = Shortcut(key: key, flags: flag.rawValue)
            assert(shortcut.postingFlags.rawValue == (flag.rawValue | sides[key]!))
        }
        assert(Shortcut.postingFlags(for: 0) == nil)
        assert(Shortcut(key: 0, flags: 0x120000).postingFlags == CGEventFlags(rawValue: 0x120000))
        assert(Shortcut(key: 0, flags: 0x120000).title == "⇧⌘A")
        assert(Shortcut(key: 49, flags: 0x080000).valid)
        assert(!Shortcut(key: 128).valid)
        assert(!Shortcut(key: 49, flags: 1).valid)
    }

    static func testLearning() {
        var profile = Profile()
        let names = profile.bindings.map(\.name)
        assert(profile.learnUsage(5, for: "A") == "B")
        assert(profile.bindings[0].hid == HIDKey(usage: 5))
        assert(profile.bindings[1].hid == HIDKey(usage: 4))
        assert(profile.learnUsage(5, page: 12, for: "A") == nil)
        assert(profile.valid && profile.bindings.map(\.name) == names)
        assert(profile.bindings[0].hid == HIDKey(page: 12, usage: 5))
    }

    static func testGameBrickPhysicalKeys() {
        var profile = Profile()
        let original = profile
        assert(!HIDKey(usage: UInt32.max).isInput)
        assert(!HIDKey(usage: 1).isInput)
        assert(HIDKey(usage: 40).isInput && HIDKey(usage: 44).isInput)
        profile.learnUsage(UInt32.max, for: "A")
        profile.learnUsage(1, for: "B")
        assert(profile == original)

        var report = KeyboardReport()
        var state = ControllerState()
        for (actual, expected) in [(UInt8(40), UInt32(4)), (44, 5)] {
            let down = report.update([2, 0, 0, actual, 0, 0, 0, 0, 0], reportID: 2)!
            let key = profile.resolveGameBrickInput(HIDKey(usage: down.down[0]))
            assert(key == HIDKey(usage: expected))
            _ = state.input(usage: key.usage, down: true, profile: profile)
            assert(state.pressed == [key])
            let up = report.update([2, 0, 0, 0, 0, 0, 0, 0, 0], reportID: 2)!
            let released = profile.resolveGameBrickInput(HIDKey(usage: up.up[0]))
            _ = state.input(usage: released.usage, down: false, profile: profile)
            assert(state.pressed.isEmpty)
        }
        assert(profile.resolveGameBrickInput(HIDKey(usage: 4)) == HIDKey(usage: 4))
        profile.learnUsage(40, for: "↑")
        assert(profile.resolveGameBrickInput(HIDKey(usage: 40)) == HIDKey(usage: 40))
        profile.learnUsage(6, for: "B")
        assert(profile.resolveGameBrickInput(HIDKey(usage: 44)) == HIDKey(usage: 44))
    }

    static func testDeviceReconnection() {
        let identity = DeviceIdentity(
            name: "IINE_keyboard",
            transport: "Bluetooth",
            vendorID: 0x4353,
            productID: 0x9b09,
            serial: "88:00:00:01"
        )
        let unsupported = DeviceCandidate(
            registryID: 1,
            identity: DeviceIdentity(
                name: "Keyboard",
                transport: "Bluetooth",
                vendorID: 0x1234,
                productID: 0x5678,
                serial: nil
            ),
            supported: false,
            external: true
        )
        let connected = DeviceCandidate(
            registryID: 2,
            identity: identity,
            supported: true,
            external: true
        )
        assert(DeviceSelection.initial(from: []) == nil)
        assert(DeviceSelection.initial(from: [unsupported]) == nil)
        assert(DeviceSelection.initial(from: [unsupported, connected]) == 2)
        assert(DeviceSelection.reconnect(from: [connected], last: identity) == 2)
        assert(DeviceSelection.reconnect(from: [unsupported], last: identity) == nil)

        let reconnected = DeviceCandidate(
            registryID: 99,
            identity: identity,
            supported: true,
            external: true
        )
        assert(DeviceSelection.reconnect(from: [unsupported, reconnected], last: identity) == 99)
        let differentSerial = DeviceCandidate(
            registryID: 100,
            identity: DeviceIdentity(
                name: "IINE_keyboard",
                transport: "Bluetooth",
                vendorID: 0x4353,
                productID: 0x9b09,
                serial: "88:00:00:02"
            ),
            supported: true,
            external: true
        )
        assert(DeviceSelection.reconnect(from: [differentSerial], last: identity) == nil)
    }

    static func testMigration() throws {
        let v4 = """
        {"inputMethod":"其他输入法","bindings":[
          {"id":"A","usage":4,"name":"按住说话","trigger":"hold","shortcut":{"key":49,"flags":0}},
          {"id":"B","usage":5,"name":"开始 / 结束说话","trigger":"tap","shortcut":{"key":48,"flags":0}},
          {"id":"↑","usage":82,"page":12,"name":"自定义","trigger":"tap","shortcut":{"key":18,"flags":0}},
          {"id":"↓","usage":81,"name":"入口","trigger":"disabled","shortcut":{"key":19,"flags":0}},
          {"id":"←","usage":80,"name":"左","trigger":"hold"},
          {"id":"→","usage":79,"name":"右","trigger":"tap"}],
          "voiceMethods":{"微信输入法":{"A":{"key":54,"flags":1048576}}}}
        """
        let early = """
        {"bindings":[{"id":"A","usage":44},{"id":"B","usage":45}]}
        """
        let p1 = Profile.migrate(Data(early.utf8), version: 1)!
        assert(p1.bindings[0].usage == 44 && p1.bindings[1].usage == 45)
        assert(p1.bindings[0].name == "语音键 A" && p1.bindings[0].shortcut == nil)
        let p4 = Profile.migrate(Data(v4.utf8), version: 4)!
        assert(p4.bindings[0].name == "语音键 A" && p4.bindings[1].name == "语音键 B")
        assert(p4.bindings[0].shortcut == Shortcut(key: 49))
        assert(p4.bindings[1].shortcut == Shortcut(key: 48))
        assert(p4.bindings[2].name == "自定义" && p4.bindings[2].hid == HIDKey(page: 12, usage: 82))
        assert(p4.bindings[2].shortcut == Shortcut(key: 18) && p4.bindings[3].shortcut == nil)

        let v5 = """
        {"inputMethod":"豆包输入法","bindings":[
          {"id":"A","usage":5,"page":7,"name":"我的语音","holdShortcut":{"key":63,"flags":8388608},"tapShortcut":{"key":61,"flags":524288}},
          {"id":"B","usage":4,"name":"语音键 B","tapShortcut":{"key":63,"flags":8388608}},
          {"id":"↑","usage":82,"name":"自定义方向","tapShortcut":{"key":18,"flags":0},"holdShortcut":{"key":19,"flags":0}},
          {"id":"↓","usage":81,"name":"下","hold":{"key":20,"flags":0}}],
          "voiceMethods":{
            "微信输入法":{"A.hold":{"key":59,"flags":262144},"A.tap":{"key":61,"flags":524288},"B":{"key":59,"flags":262144}},
            "其他输入法":{"A":{"hold":{"key":49,"flags":0},"tap":{"key":48,"flags":0}},"B":{"tap":{"key":48,"flags":0}}},
            "豆包输入法":{"A":{"key":63,"flags":8388608},"B":{"key":63,"flags":8388608}}
          }}
        """
        var p5 = Profile.migrate(Data(v5.utf8), version: 5)!
        assert(p5.bindings[0].name == "我的语音" && p5.bindings[0].usage == 5)
        assert(p5.bindings[0].shortcut == DoubaoShortcuts.fn)
        assert(p5.bindings[1].shortcut == DoubaoShortcuts.rightOption)
        assert(p5.bindings[2].shortcut == Shortcut(key: 18))
        assert(p5.bindings[3].shortcut == Shortcut(key: 20))
        assert(p5.voiceMethods?["微信输入法"]?["A"] == Shortcut(key: 59, flags: 0x40000))
        assert(p5.voiceMethods?["微信输入法"]?["B"] == DoubaoShortcuts.rightOption)
        p5.selectInputMethod("其他输入法")
        assert(p5.bindings[0].shortcut == Shortcut(key: 49))
        assert(p5.bindings[1].shortcut == Shortcut(key: 48))
        p5.bindings[0].shortcut = Shortcut(key: 55, flags: 0x100000)
        p5.selectInputMethod("豆包输入法", doubao: .resolve([:]))
        assert(p5.bindings[0].shortcut == DoubaoShortcuts.fn)
        p5.bindings[1].shortcut = nil
        p5.selectInputMethod("其他输入法")
        assert(p5.bindings[0].shortcut == Shortcut(key: 55, flags: 0x100000))
        p5.selectInputMethod("豆包输入法", doubao: .resolve([:]))
        assert(p5.bindings[1].shortcut == nil && p5.bindings[2].shortcut == Shortcut(key: 18))
        let data = try JSONEncoder().encode(p5)
        let decoded = try JSONDecoder().decode(Profile.self, from: data)
        assert(decoded == p5)
        let legacy = """
        {"bindings":[{"id":"A","usage":4,"name":"语音自定义","trigger":"hold","shortcut":{"key":54,"flags":1048576}}],"inputMethod":"豆包输入法"}
        """
        assert(Profile.migrate(Data(legacy.utf8), version: 4)?.bindings[0].shortcut == Shortcut(key: 54, flags: 0x100000))
    }

    static func testReports() {
        var reporter = KeyboardReport()
        let first = reporter.update([0, 0, 4, 5, 79, 80, 81, 82], reportID: 0)!
        assert(first.down == [4, 5, 79, 80, 81, 82] && first.up.isEmpty)
        let next = reporter.update([3, 0, 4, 0, 0, 0, 0, 0], reportID: 0)!
        assert(next.down == [224, 225] && next.up == [5, 79, 80, 81, 82])
        let empty = reporter.update([7, 0, 0, 0, 0, 0, 0, 0, 0], reportID: 7)!
        assert(empty.down.isEmpty && empty.up == [4, 224, 225])
        assert(reporter.update([], reportID: 0) == nil)
        let withID = reporter.update([8, 0x80, 0, 4, 5, 0, 0, 0, 0], reportID: 8)!
        assert(withID.down == [4, 5, 231])
        assert(reporter.update([0, 0, 1, 0, 0, 0, 0, 0], reportID: 0) == nil)
        let zero = reporter.update([0, 0, 0, 0, 0, 0, 0, 0], reportID: 8)!
        assert(zero.up == [4, 5, 231])
    }

    static func testDoubao() {
        let defaults = DoubaoShortcuts.resolve([:])
        assert(defaults.a == DoubaoShortcuts.fn)
        assert(defaults.b == DoubaoShortcuts.rightOption && !defaults.disabled)
        let current = DoubaoShortcuts.resolve([
            "isStartASRShortcutEnable": true,
            "isGloableASRShortcutEnable": false,
            "asrLongPressShortcutKeyCode": 63,
            "asrLongPressShortcutModifierFlags": 0,
            "asrLongPressShortcutKeyDisplay": "fn",
            "asrShortcutKeyCode": 61,
            "asrShortcutModifierFlags": 0,
            "asrShortcutKeyDisplay": "rightoption"
        ])
        assert(current.a == DoubaoShortcuts.fn)
        assert(current.b == nil)
        assert(!current.disabled)
        assert(DoubaoShortcuts.displayShortcut("rightoption") == DoubaoShortcuts.rightOption)
        assert(!DoubaoShortcuts.resolve([
            "isStartASRShortcutEnable": false, "isGloableASRShortcutEnable": false,
            "asrLongPressShortcutKeyCode": -1, "asrShortcutKeyCode": -1
        ]).disabled)
        let values: [String: Any] = [
            "asrLongPressShortcutKeyDisplay": "右 Command",
            "asrLongPressShortcutKeyCode": 63,
            "asrShortcutKeyDisplay": "⌘Space",
            "asrShortcutKeyCode": 61
        ]
        let custom = DoubaoShortcuts.resolve(values)
        assert(custom.a == Shortcut(key: 54, flags: 0x100000))
        assert(custom.b == Shortcut(key: 49, flags: 0x100000))
        let raw = DoubaoShortcuts.resolve([
            "asrLongPressShortcutKeyCode": 49,
            "asrLongPressShortcutModifierFlags": 0x40000
        ])
        assert(raw.a == Shortcut(key: 49, flags: 0x40000))
        let modifier = DoubaoShortcuts.resolve([
            "asrLongPressShortcutKeyCode": 63,
            "asrLongPressShortcutModifierFlags": 0
        ])
        assert(modifier.a == DoubaoShortcuts.fn)
        let unset = DoubaoShortcuts.resolve([
            "asrLongPressShortcutKeyDisplay": "未设置",
            "asrShortcutKeyCode": -1
        ])
        assert(unset.a == nil && unset.b == nil && !unset.disabled)
        let off = DoubaoShortcuts.resolve([
            "isStartASRShortcutEnable": false,
            "isGloableASRShortcutEnable": false
        ])
        assert(off.a == nil && off.b == nil && off.disabled)
        var profile = Profile()
        profile.bindings[2].shortcut = Shortcut(key: 49)
        profile.selectInputMethod("豆包输入法", doubao: custom)
        assert(profile.bindings[0].shortcut == custom.a && profile.bindings[1].shortcut == custom.b)
        profile.bindings[1].shortcut = Shortcut(key: 47)
        profile.selectInputMethod("微信输入法")
        assert(profile.bindings[0].shortcut == nil && profile.bindings[1].shortcut == nil)
        profile.selectInputMethod("豆包输入法", doubao: defaults)
        assert(profile.bindings[1].shortcut == Shortcut(key: 47))
        assert(profile.bindings[2].shortcut == Shortcut(key: 49))
        profile.selectInputMethod("微信输入法")
        profile.selectInputMethod("豆包输入法", doubao: off)
        assert(profile.bindings[0].shortcut == nil)
        assert(profile.bindings[1].shortcut == Shortcut(key: 47))
    }

    static func testDoubaoActivityArchive() throws {
        let older = try NSKeyedArchiver.archivedData(withRootObject: [
            "isStartASRShortcutEnable": true,
            "isGloableASRShortcutEnable": true,
            "asrLongPressShortcutKeyDisplay": "⌘Space",
            "asrShortcutKeyDisplay": "右 Option"
        ] as [String: Any], requiringSecureCoding: false)
        let unrelated = try NSKeyedArchiver.archivedData(withRootObject: [
            "unrelated": true
        ] as [String: Any], requiringSecureCoding: false)
        let latest = try NSKeyedArchiver.archivedData(withRootObject: [
            "isStartASRShortcutEnable": true,
            "isGloableASRShortcutEnable": true,
            "asrLongPressShortcutKeyDisplay": "⌃⌥B",
            "asrShortcutKeyDisplay": "⌃⌥N"
        ] as [String: Any], requiringSecureCoding: false)
        var data = Data([0, 0, 0, 0])
        data.append(older)
        data.append(Data([0x01, 0x64, 0xCB, 0x1C]))
        data.append(unrelated)
        data.append(Data([0xAA, 0xBB, 0xCC, 0xDD]))
        data.append(latest)
        data.append(unrelated)
        data.append(Data(repeating: 0, count: 128))

        guard let settings = DoubaoShortcuts.settings(fromActivityData: data) else {
            assertionFailure("没有读取到最新豆包设置")
            return
        }
        let resolved = DoubaoShortcuts.resolve(settings)
        assert(resolved.a == Shortcut(key: 11, flags: 0xC0000))
        assert(resolved.b == Shortcut(key: 45, flags: 0xC0000))
        assert(!resolved.disabled)
        let plain = try PropertyListSerialization.data(
            fromPropertyList: ["asrShortcutKeyCode": 61], format: .binary, options: 0)
        assert(DoubaoShortcuts.settings(fromActivityData: plain)?["asrShortcutKeyCode"] as? Int == 61)
    }

    static func testDoubaoAutomaticSync() {
        var profile = Profile()
        profile.selectInputMethod("豆包输入法", doubao: .resolve([:]))
        assert(profile.bindings[0].shortcut == DoubaoShortcuts.fn)
        assert(profile.bindings[1].shortcut == DoubaoShortcuts.rightOption)

        let changed = DoubaoShortcuts.resolve([
            "asrLongPressShortcutKeyDisplay": "⌃⌥B",
            "asrShortcutKeyDisplay": "⌃⌥N"
        ])
        assert(changed.a == Shortcut(key: 11, flags: 0xC0000))
        assert(changed.b == Shortcut(key: 45, flags: 0xC0000))
        profile.syncDoubaoIfAutomatic(changed)
        assert(profile.bindings[0].shortcut == changed.a)
        assert(profile.bindings[1].shortcut == changed.b)
        profile.syncDoubaoIfAutomatic(.resolve(["asrLongPressShortcutKeyCode": -1, "asrShortcutKeyCode": -1]))
        assert(profile.bindings[0].shortcut == changed.a && profile.bindings[1].shortcut == changed.b)

        profile.bindings[0].shortcut = Shortcut(key: 0, flags: 0)
        profile.syncDoubaoIfAutomatic(.resolve([:]))
        assert(profile.bindings[0].shortcut == Shortcut(key: 0, flags: 0))

        var other = Profile()
        other.selectInputMethod("微信输入法")
        other.syncDoubaoIfAutomatic(changed)
        assert(other.bindings[0].shortcut == nil)
    }

    static func testDoubaoAutomaticMigration() throws {
        let suite = "VoiceKeyControlTest-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        var legacy = Profile()
        legacy.inputMethod = DoubaoShortcuts.method
        legacy.bindings[0].shortcut = DoubaoShortcuts.fn
        legacy.bindings[1].shortcut = DoubaoShortcuts.rightOption
        defaults.set(try JSONEncoder().encode(legacy), forKey: Profile.storageKey)

        var loaded = Profile.load(from: defaults)
        let changed = DoubaoShortcuts.resolve([
            "asrLongPressShortcutKeyDisplay": "⌃⌥B",
            "asrShortcutKeyDisplay": "⌃⌥N"
        ])
        loaded.syncDoubaoIfAutomatic(changed)
        assert(loaded.bindings[0].shortcut == changed.a)
        assert(loaded.bindings[1].shortcut == changed.b)
        defaults.removePersistentDomain(forName: suite)

        var manual = loaded
        manual.bindings[0].shortcut = Shortcut(key: 0)
        let next = DoubaoShortcuts.resolve([
            "asrLongPressShortcutKeyDisplay": "⌘K",
            "asrShortcutKeyDisplay": "⌘L"
        ])
        manual.syncDoubaoIfAutomatic(next)
        assert(manual.bindings[0].shortcut == Shortcut(key: 0))
        assert(manual.bindings[1].shortcut == next.b)

        var bothManual = Profile()
        bothManual.inputMethod = DoubaoShortcuts.method
        bothManual.bindings[0].shortcut = Shortcut(key: 0)
        bothManual.bindings[1].shortcut = Shortcut(key: 1)
        bothManual.syncDoubaoIfAutomatic(next)
        assert(bothManual.bindings[0].shortcut == Shortcut(key: 0))
        assert(bothManual.bindings[1].shortcut == Shortcut(key: 1))

        var selected = Profile()
        selected.voiceMethods = [DoubaoShortcuts.method: DoubaoShortcuts.legacyAutomatic]
        selected.selectInputMethod(DoubaoShortcuts.method, doubao: changed)
        assert(selected.bindings[0].shortcut == changed.a)
        assert(selected.bindings[1].shortcut == changed.b)
    }
}
