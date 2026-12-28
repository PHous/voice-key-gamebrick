import Foundation
import CoreGraphics

@main struct ControlTest {
    static func main() throws {
        testVoiceDispatch()
        try testActions()
        for connected in [false, true] {
            for access in [false, true] {
                assert(SetupStep.current(input: false, access: access, connected: connected) == .input)
            }
            assert(SetupStep.current(input: true, access: false, connected: connected) == .accessibility)
        }
        assert(SetupStep.current(input: true, access: true, connected: false) == .pairing)
        assert(SetupStep.current(input: true, access: true, connected: true) == .complete)
        assert(SetupStep.input.permissionAction(retry: false, inputUndecided: true) == .requestInput)
        assert(SetupStep.input.permissionAction(retry: false, inputUndecided: false) == .settings("Privacy_ListenEvent"))
        assert(SetupStep.input.permissionAction(retry: true, inputUndecided: true) == .settings("Privacy_ListenEvent"))
        assert(SetupStep.accessibility.permissionAction(retry: false, inputUndecided: false) == .requestAccessibility)
        assert(SetupStep.accessibility.permissionAction(retry: true, inputUndecided: false) == .settings("Privacy_Accessibility"))
        for step in [SetupStep.pairing, .complete] {
            assert(step.permissionAction(retry: false, inputUndecided: true) == nil)
        }
        try testSingleMapping()
        testPostingLifecycle()
        testDirectMapping()
        testLongPressKeepsHeld()
        testShortcuts()
        testLearning()
        testGameBrickPhysicalKeys()
        testDeviceReconnection()
        testDeviceMatching()
        try testSecondDevice()
        try testMigration()
        testReports()
        testDoubao()
        try testDoubaoActivityArchive()
        print("GameBrick and simulated keypad: matching, control, reconnect, migration, reports and IME tests passed")
    }

    static func testActions() throws {
        let suite = "GameBrickActions-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let dot = ButtonAction.Assistant.dot.action
        assert(dot.webURL?.absoluteString == "https://chatgpt.com/dots")
        for assistant in ButtonAction.Assistant.allCases {
            assert(assistant.action.valid && assistant.action.assistant == assistant)
        }
        for target in ["", "not a url", "file:///a", "javascript:alert(1)", "http://example.org/",
                       "https://", "https://a:b@example.org", "https://example.org:99999",
                       "https://example.org\n", "https://example.org\\@example.com"] {
            assert(!ButtonAction(type: .openURL, target: target).valid, target)
        }
        let web = ButtonAction(type: .openURL, target: "https://example.org/agent?q=private")
        assert(web.valid && web.title == "example.org")
        let app = ButtonAction(type: .openApp, target: "/Applications/Test Assistant.app")
        assert(app.valid && app.title == "Test Assistant")
        assert(!ButtonAction(type: .openApp, target: "/bin/sh").valid)
        assert(!ButtonAction(type: .openApp, target: "Relative.app").valid)
        let workflow = ButtonAction(type: .runShortcut, target: "My workflow & $(date)")
        assert(workflow.shortcutArguments == ["run", workflow.target])
        for name in ["", " ", "--help", "-i", "name\nother"] {
            assert(ButtonAction(type: .runShortcut, target: name).shortcutArguments == nil)
        }
        var profile = Profile()
        profile.bindings[2].action = dot
        assert(profile.ready && profile.bindings[2].title == "ChatGPT Dot")
        var state = ControllerState()
        let up = profile.bindings[2].usage
        assert(state.input(usage: up, down: true, profile: profile).isEmpty)
        assert(state.input(usage: up, down: false, profile: profile).isEmpty)
        for (offset, action) in [dot, web, app, workflow].enumerated() {
            let index = offset + 2
            profile.bindings[index].action = action
            let usage = profile.bindings[index].usage
            assert(state.input(usage: usage, down: true, profile: profile, allowActions: true) == [.launch(action)])
            assert(state.input(usage: usage, down: true, profile: profile, allowActions: true).isEmpty)
            assert(state.input(usage: usage, down: false, profile: profile, allowActions: true).isEmpty)
            assert(state.input(usage: usage, down: true, profile: profile, allowActions: true) == [.launch(action)])
            assert(state.reset().isEmpty && state.pressed.isEmpty)
        }
        profile.bindings[0].action = dot
        assert(!profile.valid && state.input(usage: 4, down: true, profile: profile, allowActions: true).isEmpty)
        profile.bindings[0].clearAssignment()
        profile.applyVoiceShortcuts(["A": DoubaoShortcuts.fn, "B": DoubaoShortcuts.rightOption], using: .doubao)
        profile.learnUsage(90, for: "↑")
        profile.save(to: defaults)
        assert(Profile.load(from: defaults) == profile)
        var corrupted = profile
        corrupted.bindings[2].action = ButtonAction(type: .openURL, target: "file:///tmp/test")
        corrupted.bindings[3].shortcut = Shortcut(key: 36)
        assert(!corrupted.ready)
        let data = try JSONEncoder().encode(corrupted)
        let future = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "openApp", with: "unknown")
        defaults.set(Data(future.utf8), forKey: profile.device.storageKey)
        let restored = Profile.load(from: defaults)
        assert(restored.ready && restored.bindings.prefix(2) == profile.bindings.prefix(2))
        assert(!restored.bindings[2].assigned && restored.bindings[2].usage == 90)
        assert(restored.bindings[3].shortcut == Shortcut(key: 36) && restored.bindings[3].action == nil)
        assert(!restored.bindings[4].assigned && restored.bindings[5].action == workflow)
        print("动作预设、网址校验、快捷指令参数、按键去重、预览隔离与配置兼容测试通过")
    }

    static func testSingleMapping() throws {
        let suite = "GameBrickTest-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var profile = Profile()
        let enter = Shortcut(key: 36)
        let space = Shortcut(key: 49)
        let command = Shortcut(key: 54, flags: 0x100000)
        let chord = Shortcut(key: 40, flags: 0x120000)
        profile.bindings[0].shortcut = enter
        profile.bindings[1].shortcut = space
        profile.bindings[2].shortcut = chord
        assert(profile.inputMethod == nil && profile.ready)
        profile.inputMethod = DoubaoShortcuts.method
        profile.voiceMethods = ["微信输入法": ["A": command], "待选择": ["B": enter]]
        profile.doubaoAutomatic = ["A": enter, "B": space]
        defaults.set(try JSONEncoder().encode(profile), forKey: "gamebrick-profile-v6")
        var saved = Profile.load(from: defaults)
        let original = saved
        let preview = DoubaoShortcuts.resolve(["asrLongPressShortcutKeyCode": 63,
                                               "asrLongPressShortcutModifierFlags": 0x800000])
        assert(DeviceDefinition.gameBrick.voiceMappings(preview) == ["A": DoubaoShortcuts.fn])
        assert(Profile.load(from: defaults) == original)
        saved.applyVoiceShortcuts([:], using: .wechat)
        saved.applyVoiceShortcuts(["A": Shortcut(key: 256), "↑": enter], using: .wechat)
        assert(saved == original)
        saved.applyVoiceShortcuts(DeviceDefinition.gameBrick.voiceMappings(preview), using: .doubao)
        assert(saved.bindings[0].shortcut == DoubaoShortcuts.fn && saved.bindings[1].shortcut == space)
        assert(saved.boundIME == .doubao && saved.doubaoAutomatic == nil)
        assert(saved.bindings.dropFirst() == original.bindings.dropFirst())
        saved.applyVoiceShortcuts(["B": command], using: .wechat)
        assert(saved.bindings[0].shortcut == DoubaoShortcuts.fn && saved.bindings[1].shortcut == command)
        assert(saved.boundIME == .wechat)
        saved.bindings[0].shortcut = chord
        defaults.set(try JSONEncoder().encode(saved), forKey: "gamebrick-profile-v6")
        saved = Profile.load(from: defaults)
        assert(saved.bindings[0].shortcut == chord && saved.bindings[1].shortcut == command)
        assert(saved.boundIME == .wechat)
        assert(saved.voiceMethods == original.voiceMethods)
        assert(saved.bindings.dropFirst(2) == original.bindings.dropFirst(2))
        var held = ControllerState()
        let first = saved.bindings[1]
        assert(held.input(usage: 5, down: true, profile: saved) == [.shortcut(first, true)])
        saved.learnUsage(9, for: "B")
        assert(held.input(usage: 5, down: false, profile: saved) == [.shortcut(first, false)])
        assert(held.pressed.isEmpty && held.reset().isEmpty)
    }

    static func testVoiceDispatch() {
        var profile = Profile()
        let hold = VoiceGesture.resolve(role: profile.voiceRole("A"), ime: .doubao)
        let tap = VoiceGesture.resolve(role: profile.voiceRole("B"), ime: .doubao)
        assert(hold == .hold && tap == .tap)
        assert(VoiceGesture.tapDuration > 0 && VoiceGesture.tapDuration < 200)
        assert(VoiceGesture.resolve(role: .toggle, ime: nil) == .hold)
        profile.applyVoiceShortcuts(["A": DoubaoShortcuts.fn, "B": DoubaoShortcuts.fn], using: .doubao)
        assert(profile.voiceConflict && !profile.ready)
        profile.applyVoiceShortcuts(["B": DoubaoShortcuts.rightOption], using: .doubao)
        assert(!profile.voiceConflict && profile.ready)
        assert(!VoiceFocus.accepts(ownApp: true, editing: false, secure: false))
        assert(VoiceFocus.accepts(ownApp: true, editing: true, secure: false))
        assert(VoiceFocus.accepts(ownApp: false, editing: false, secure: false))
        assert(!VoiceFocus.accepts(ownApp: false, editing: true, secure: true))
        var retry = ConnectionRetry()
        assert(retry.allow(1, now: 0))
        retry.failed(now: 0)
        assert(!retry.allow(1, now: 0.1) && retry.allow(1, now: 0.25))
        retry.failed(now: 0.25)
        assert(!retry.allow(1, now: 0.5) && retry.allow(2, now: 0.5))
        let keys = DoubaoShortcuts.resolve(["isGloableASRShortcutEnable": false, "asrShortcutKeyCode": 61])
        assert(keys.toggleDisabled && keys.toggle == nil && !keys.longDisabled)
        assert(keys.savedToggle == DoubaoShortcuts.rightOption)
    }

    static func testPostingLifecycle() {
        var profile = Profile()
        let option = Shortcut(key: 61, flags: 0x80000)
        profile.bindings[0].shortcut = option
        profile.bindings[1].shortcut = option
        var state = ControllerState()
        var pending = ShortcutPostingState()
        func transitions(_ events: [Output]) -> [UInt64] {
            events.compactMap { event in
                guard case .shortcut(let binding, let down) = event, let value = binding.shortcut else { return nil }
                return pending.transition(value, id: binding.id, down: down)?.rawValue
            }
        }
        for usage: UInt32 in [4, 5] {
            let key = profile.resolveInput(HIDKey(usage: usage == 4 ? 40 : 44))
            assert(transitions(state.input(usage: key.usage, down: true, profile: profile)) ==
                   (usage == 4 ? [option.postingFlags.rawValue] : []))
        }
        assert(transitions(state.reset()) == [0])
        assert(transitions(state.reset()).isEmpty)
        assert(transitions(state.input(usage: 4, down: false, profile: profile)).isEmpty)
        assert(transitions(state.input(usage: 4, down: true, profile: profile)) == [option.postingFlags.rawValue])
        assert(transitions(state.input(usage: 4, down: false, profile: profile)) == [0])
        var output = ShortcutPostingState()
        let right = Shortcut(key: 54, flags: 0x100000)
        let left = Shortcut(key: 55, flags: 0x100000)
        let key = Shortcut(key: 40, flags: 0x20000)
        assert(output.transition(right, id: "A", down: true) == right.postingFlags)
        assert(output.transition(right, id: "B", down: true) == nil)
        assert(output.transition(right, id: "A", down: false) == nil)
        assert(output.transition(left, id: "↑", down: true)?.rawValue == 0x100018)
        assert(output.transition(key, id: "↓", down: true)?.rawValue == 0x120018)
        assert(output.transition(key, id: "↓", down: false)?.rawValue == 0x120018)
        assert(output.transition(left, id: "↑", down: false) == right.postingFlags)
        assert(output.transition(right, id: "B", down: false)?.rawValue == 0)
        assert(output.transition(right, id: "A", down: false) == nil)
        assert(output.transition(DoubaoShortcuts.fn, id: "A", down: true)?.rawValue == 0x800000)
        assert(output.transition(DoubaoShortcuts.fn, id: "A", down: false)?.rawValue == 0)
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
            let key = profile.resolveInput(HIDKey(usage: down.down[0]))
            assert(key == HIDKey(usage: expected))
            _ = state.input(usage: key.usage, down: true, profile: profile)
            assert(state.pressed == [key])
            let up = report.update([2, 0, 0, 0, 0, 0, 0, 0, 0], reportID: 2)!
            let released = profile.resolveInput(HIDKey(usage: up.up[0]))
            _ = state.input(usage: released.usage, down: false, profile: profile)
            assert(state.pressed.isEmpty)
        }
        assert(profile.resolveInput(HIDKey(usage: 4)) == HIDKey(usage: 4))
        profile.learnUsage(40, for: "↑")
        assert(profile.resolveInput(HIDKey(usage: 40)) == HIDKey(usage: 40))
        profile.learnUsage(6, for: "B")
        assert(profile.resolveInput(HIDKey(usage: 44)) == HIDKey(usage: 44))
    }

    static func testDeviceMatching() {
        func match(_ name: String, builtIn: Bool = false, transport: String = "Bluetooth",
                   page: UInt32 = 1, usage: UInt32 = 6) -> DeviceDefinition? {
            let identity = DeviceIdentity(name: name, transport: transport, vendorID: nil,
                                          productID: nil, serial: nil)
            return DeviceRegistry.production.match(identity, builtIn: builtIn, page: page, usage: usage)
        }
        assert(match("IINE-keyboard") == .gameBrick)
        assert(match("GameBrick", transport: "BLE") == .gameBrick)
        assert(match("L1162", transport: "USB") == .gameBrick)
        assert(match("IINE-keyboard", builtIn: true) == nil)
        assert(match("IINE-keyboard", transport: "Virtual") == nil)
        assert(match("IINE-mouse", usage: 2) == nil)
        assert(match("L1161", page: 12) == nil)
        assert(match("Keyboard") == nil)
        let unknownName = DeviceIdentity(name: "Keyboard", transport: "USB", vendorID: 0x4353,
                                         productID: 0x9b09, serial: nil)
        assert(DeviceRegistry.production.match(unknownName, builtIn: false, page: 1, usage: 6) == .gameBrick)

        var stream = DeviceInput()
        let down = stream.changes([0, 0, 40, 0, 0, 0, 0, 0], reportID: 0, for: .gameBrick)
        assert(down.count == 1 && down[0].key == HIDKey(usage: 40) && down[0].value == 1)
        assert(stream.accept(down[0].key, value: 1, now: 1))
        assert(!stream.accept(down[0].key, value: 1, now: 1.01))
        assert(!stream.accept(down[0].key, value: 1, now: 2))
        let up = stream.changes([UInt8](repeating: 0, count: 8), reportID: 0, for: .gameBrick)
        assert(up.count == 1 && up[0].key == down[0].key && up[0].value == 0)
        assert(stream.accept(up[0].key, value: 0, now: 3) && stream.held.isEmpty)
    }

    static func testSecondDevice() throws {
        // Test fixture only. Different key count, voice positions, HID page and report policy.
        let pad = DeviceDefinition(
            id: "test-pad", title: "Test Pad", vendorID: 0xFFFF, productID: 0xFF01,
            buttons: [
                .init(id: "X", name: "操作", key: HIDKey(page: 12, usage: 40)),
                .init(id: "T", name: "切换", key: HIDKey(usage: 23), voice: .toggle),
                .init(id: "P", name: "按住", key: HIDKey(usage: 19),
                      alternate: HIDKey(usage: 68), voice: .longPress)
            ])
        let registry = DeviceRegistry(devices: [.gameBrick, pad])
        let identity = DeviceIdentity(name: "Test Pad", transport: "USB", vendorID: pad.vendorID,
                                      productID: pad.productID, serial: "123")
        assert(DeviceRegistry.production.match(identity, builtIn: false, page: 1, usage: 6) == nil)
        let device = registry.match(identity, builtIn: false, page: 1, usage: 6)!
        assert(device == pad && device.layout == .list && device.voiceIDs == ["T", "P"])
        assert(registry.definition(for: identity) == pad)
        let candidate = DeviceCandidate(registryID: 200, identity: identity, supported: true, external: true)
        assert(DeviceSelection.reconnect(from: [candidate], last: identity) == 200)
        var stream = DeviceInput()
        assert(stream.changes([0, 0, 40, 0, 0, 0, 0, 0], reportID: 0, for: device).isEmpty)

        let suite = "VoiceKeyTest-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var brick = Profile()
        brick.bindings[0].shortcut = DoubaoShortcuts.fn
        brick.save(to: defaults)
        assert(defaults.data(forKey: "gamebrick-profile-v6") != nil)
        defaults.set(Data(#"{"bindings":[{"id":"A","shortcut":{"key":49,"flags":0}}]}"#.utf8),
                     forKey: "gamebrick-profile-v5")
        var profile = Profile.load(for: device, from: defaults)
        assert(profile.valid && !profile.ready && profile.bindings.map(\.id) == ["X", "T", "P"])
        let direct = Shortcut(key: 49)
        profile.bindings[0].shortcut = direct
        assert(profile.ready && profile.boundIME == nil)
        let preview = DoubaoShortcuts(longPress: .init(key: 36), toggle: DoubaoShortcuts.fn, disabled: false)
        let choices = device.voiceMappings(preview)
        assert(choices == ["P": Shortcut(key: 36), "T": DoubaoShortcuts.fn])
        profile.applyVoiceShortcuts(choices, using: .doubao)
        assert(profile.boundIME == .doubao)
        profile.applyVoiceShortcuts(["X": DoubaoShortcuts.fn, "A": direct], using: .wechat)
        assert(profile.boundIME == .doubao && profile.bindings[0].shortcut == direct)
        profile.applyVoiceShortcuts(["T": DoubaoShortcuts.rightOption], using: .wechat)
        assert(profile.boundIME == .wechat && profile.bindings[1].shortcut == DoubaoShortcuts.rightOption)
        assert(profile.bindings[2].shortcut == Shortcut(key: 36))
        profile.save(to: defaults)
        assert(Profile.load(for: device, from: defaults) == profile)
        assert(Profile.load(from: defaults) == brick)

        var state = ControllerState()
        for key in [40, 44] as [UInt32] {
            assert(state.input(usage: key, down: true, profile: profile).isEmpty)
        }
        let x = profile.bindings[0], p = profile.bindings[2]
        assert(state.input(usage: 40, page: 12, down: true, profile: profile) == [.shortcut(x, true)])
        assert(state.input(usage: 68, down: true, profile: profile) == [.shortcut(p, true)])
        assert(state.input(usage: 68, down: true, profile: profile).isEmpty)
        assert(state.input(usage: 40, page: 12, down: false, profile: profile) == [.shortcut(x, false)])
        assert(state.reset() == [.shortcut(p, false)])
        assert(state.reset().isEmpty && state.pressed.isEmpty)
        assert(state.input(usage: 68, down: true, profile: profile) == [.shortcut(p, true)])
        assert(state.input(usage: 68, down: false, profile: profile) == [.shortcut(p, false)])
        profile.learnUsage(68, for: "X")
        assert(profile.resolveInput(HIDKey(usage: 68)) == HIDKey(usage: 68))
        profile.bindings.removeLast()
        assert(!profile.valid)
        profile.save(to: defaults)
        assert(Profile.load(for: device, from: defaults).ready)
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
        let renamed = DeviceCandidate(
            registryID: 123,
            identity: DeviceIdentity(name: "GameBrick", transport: "USB", vendorID: identity.vendorID,
                                     productID: identity.productID, serial: identity.serial),
            supported: true, external: true
        )
        assert(DeviceSelection.reconnect(from: [renamed], last: identity) == 123)
        assert(DeviceSelection.reconnect(from: [connected, renamed], last: identity) == 2)
        assert(DeviceSelection.initial(from: [connected, renamed]) == nil)
        assert(DeviceSelection.reconnect(from: [connected, reconnected], last: identity) == nil)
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
        let originalKeys = p5.bindings
        p5.applyVoiceShortcuts(["A": Shortcut(key: 49)], using: .wechat)
        assert(p5.bindings[0].shortcut == Shortcut(key: 49))
        assert(p5.bindings.dropFirst() == originalKeys.dropFirst())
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
        assert(DeviceDefinition.gameBrick.voiceMappings(defaults).isEmpty && !defaults.disabled)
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
        assert(current.longPress == DoubaoShortcuts.fn)
        assert(current.toggle == nil)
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
        assert(custom.longPress == Shortcut(key: 54, flags: 0x100000))
        assert(custom.toggle == Shortcut(key: 49, flags: 0x100000))
        let raw = DoubaoShortcuts.resolve([
            "asrLongPressShortcutKeyCode": 49,
            "asrLongPressShortcutModifierFlags": 0x40000
        ])
        assert(raw.longPress == Shortcut(key: 49, flags: 0x40000))
        let modifier = DoubaoShortcuts.resolve([
            "asrLongPressShortcutKeyCode": 63,
            "asrLongPressShortcutModifierFlags": 0
        ])
        assert(modifier.longPress == DoubaoShortcuts.fn)
        let unset = DoubaoShortcuts.resolve([
            "asrLongPressShortcutKeyDisplay": "未设置",
            "asrShortcutKeyCode": -1
        ])
        assert(unset.longPress == nil && unset.toggle == nil && !unset.disabled)
        let off = DoubaoShortcuts.resolve([
            "isStartASRShortcutEnable": false,
            "isGloableASRShortcutEnable": false
        ])
        assert(off.longPress == nil && off.toggle == nil && off.disabled)
        var profile = Profile()
        profile.bindings[2].shortcut = Shortcut(key: 49)
        profile.applyVoiceShortcuts(DeviceDefinition.gameBrick.voiceMappings(custom), using: .doubao)
        assert(profile.bindings[0].shortcut == custom.longPress && profile.bindings[1].shortcut == custom.toggle)
        let before = profile
        profile.applyVoiceShortcuts(DeviceDefinition.gameBrick.voiceMappings(off), using: .doubao)
        assert(profile == before)
        profile.applyVoiceShortcuts(DeviceDefinition.gameBrick.voiceMappings(current), using: .doubao)
        assert(profile.bindings[0].shortcut == current.longPress && profile.bindings[1].shortcut == custom.toggle)
        assert(profile.bindings[2].shortcut == Shortcut(key: 49))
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
        assert(resolved.longPress == Shortcut(key: 11, flags: 0xC0000))
        assert(resolved.toggle == Shortcut(key: 45, flags: 0xC0000))
        assert(!resolved.disabled)
        let plain = try PropertyListSerialization.data(
            fromPropertyList: ["asrShortcutKeyCode": 61], format: .binary, options: 0)
        assert(DoubaoShortcuts.settings(fromActivityData: plain)?["asrShortcutKeyCode"] as? Int == 61)
    }

}
