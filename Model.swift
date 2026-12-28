import SwiftUI
import IOKit.hid
import IOKit.hidsystem
import CoreGraphics
import AppKit
import CoreAudio
import ApplicationServices
import Darwin

struct Device: Identifiable {
    let id: UInt64
    let name: String
    let transport: String
    let raw: IOHIDDevice
    let usagePage: UInt32
    let usage: UInt32
    let vendorID: UInt32?
    let productID: UInt32?
    let locationID: UInt32?
    let serial: String?
    var preferred: Bool { ["iine", "gamebrick", "l116"].contains { name.lowercased().contains($0) } }
    var keyboard: Bool { usagePage == 1 && usage == 6 }
    var gameBrickKeyboard: Bool { keyboard && vendorID == 0x4353 && productID == 0x9b09 }
    var external: Bool {
        let builtIn = IOHIDDeviceGetProperty(raw, "Built-In" as CFString) as? Bool ?? false
        let kind = transport.lowercased()
        return !builtIn && (kind.contains("usb") || kind.contains("bluetooth") || kind.contains("ble"))
    }
    var supported: Bool { external && keyboard && (preferred || gameBrickKeyboard) }
    var identity: DeviceIdentity {
        DeviceIdentity(name: name, transport: transport, vendorID: vendorID, productID: productID, serial: serial)
    }
    var candidate: DeviceCandidate {
        DeviceCandidate(registryID: id, identity: identity, supported: supported, external: external)
    }
    var label: String { "\(preferred ? "★ " : "")\(name) · \(transport)\(keyboard ? " · 键盘" : "") · \(String(id, radix: 16))" }

    init?(_ raw: IOHIDDevice) {
        var id: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(IOHIDDeviceGetService(raw), &id) == KERN_SUCCESS, id != 0 else { return nil }
        func property(_ key: String) -> Any? { IOHIDDeviceGetProperty(raw, key as CFString) }
        self.id = id
        self.raw = raw
        name = property(kIOHIDProductKey) as? String ?? "未命名 HID 设备"
        transport = property(kIOHIDTransportKey) as? String ?? ""
        usagePage = property(kIOHIDPrimaryUsagePageKey) as? UInt32 ?? 0
        usage = property(kIOHIDPrimaryUsageKey) as? UInt32 ?? 0
        vendorID = property(kIOHIDVendorIDKey) as? UInt32
        productID = property(kIOHIDProductIDKey) as? UInt32
        locationID = property(kIOHIDLocationIDKey) as? UInt32
        serial = property(kIOHIDSerialNumberKey) as? String
    }
}

// The sender-ID bridge is private macOS API. Resolve it at runtime so systems
// lacking any symbol can still preview without swallowing ordinary keyboard input.
private final class HIDSenderBridge {
    typealias CopyEvent = @convention(c) (CGEvent) -> Unmanaged<CFTypeRef>?
    typealias SenderID = @convention(c) (CFTypeRef) -> UInt64
    typealias CreateClient = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
    typealias CopyServices = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    typealias RegistryID = @convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?
    typealias CopyProperty = @convention(c) (CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?
    private let copyEvent: CopyEvent
    private let senderID: SenderID
    private let client: CFTypeRef
    private let copyServices: CopyServices
    private let registryID: RegistryID
    private let copyProperty: CopyProperty

    init?() {
        func symbol<T>(_ name: String, _ type: T.Type) -> T? {
            guard let address = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
            return unsafeBitCast(address, to: type)
        }
        guard let copyEvent = symbol("CGEventCopyIOHIDEvent", CopyEvent.self),
              let senderID = symbol("IOHIDEventGetSenderID", SenderID.self),
              let create = symbol("IOHIDEventSystemClientCreate", CreateClient.self),
              let client = create(kCFAllocatorDefault)?.takeRetainedValue(),
              let copyServices = symbol("IOHIDEventSystemClientCopyServices", CopyServices.self),
              let registryID = symbol("IOHIDServiceClientGetRegistryID", RegistryID.self),
              let copyProperty = symbol("IOHIDServiceClientCopyProperty", CopyProperty.self) else { return nil }
        self.copyEvent = copyEvent
        self.senderID = senderID
        self.client = client
        self.copyServices = copyServices
        self.registryID = registryID
        self.copyProperty = copyProperty
    }

    func sender(of event: CGEvent) -> UInt64? {
        guard let hid = copyEvent(event)?.takeRetainedValue() else { return nil }
        let sender = senderID(hid)
        return sender == 0 ? nil : sender
    }

    private func property(_ key: String, of service: CFTypeRef) -> CFTypeRef? {
        copyProperty(service, key as CFString)?.takeRetainedValue()
    }

    private func stringProperty(_ key: String, of service: CFTypeRef) -> String? {
        property(key, of: service) as? String
    }

    private func numberProperty(_ key: String, of service: CFTypeRef) -> UInt32? {
        guard let value = property(key, of: service) else { return nil }
        if let number = value as? NSNumber { return number.uint32Value }
        if let text = value as? String { return UInt32(text) }
        return nil
    }

    private func matchScore(_ service: CFTypeRef, device: Device) -> Int? {
        guard (property("Built-In", of: service) as? Bool) != true else { return nil }
        var score = 0
        guard let productName = stringProperty(kIOHIDProductKey, of: service), !productName.isEmpty,
              productName.caseInsensitiveCompare(device.name) == .orderedSame else { return nil }
        if let transport = stringProperty(kIOHIDTransportKey, of: service), !transport.isEmpty, !device.transport.isEmpty {
            guard transport.caseInsensitiveCompare(device.transport) == .orderedSame else { return nil }
            score += 30
        }
        if let vendor = device.vendorID, vendor != 0,
           let other = numberProperty(kIOHIDVendorIDKey, of: service), other != 0 {
            guard vendor == other else { return nil }
            score += 20
        }
        if let product = device.productID, product != 0,
           let other = numberProperty(kIOHIDProductIDKey, of: service), other != 0 {
            guard product == other else { return nil }
            score += 20
        }
        if let location = device.locationID, location != 0,
           let other = numberProperty(kIOHIDLocationIDKey, of: service), other != 0 {
            guard location == other else { return nil }
            score += 20
        }
        if let page = numberProperty(kIOHIDPrimaryUsagePageKey, of: service), page != 0,
           let usage = numberProperty(kIOHIDPrimaryUsageKey, of: service), usage != 0 {
            guard page == device.usagePage, usage == device.usage else { return nil }
            score += 60
        }
        if let serial = DeviceIdentity.usableSerial(device.serial),
           let other = DeviceIdentity.usableSerial(stringProperty(kIOHIDSerialNumberKey, of: service)) {
            guard serial.caseInsensitiveCompare(other) == .orderedSame else { return nil }
            score += 10
        }
        return score
    }

    private func isAmbiguous(_ device: Device, in devices: [Device]) -> Bool {
        let serial = DeviceIdentity.usableSerial(device.serial)?.lowercased()
        return devices.contains { other in
            guard other.id != device.id, other.keyboard else { return false }
            return other.name.caseInsensitiveCompare(device.name) == .orderedSame &&
                other.transport.caseInsensitiveCompare(device.transport) == .orderedSame &&
                other.vendorID == device.vendorID &&
                other.productID == device.productID &&
                other.usagePage == device.usagePage &&
                other.usage == device.usage &&
                (other.locationID ?? 0) == (device.locationID ?? 0) &&
                (serial == nil || DeviceIdentity.usableSerial(other.serial) == nil ||
                 DeviceIdentity.usableSerial(other.serial)?.lowercased() == serial)
        }
    }

    func senderIDs(for device: Device, devices: [Device]) -> Set<UInt64> {
        guard let services = copyServices(client)?.takeRetainedValue() else { return [] }
        var exact = Set<UInt64>()
        var scored: [UInt64: Int] = [:]
        for index in 0..<CFArrayGetCount(services) {
            guard let raw = CFArrayGetValueAtIndex(services, index) else { continue }
            let service = Unmanaged<CFTypeRef>.fromOpaque(raw).takeUnretainedValue()
            guard let id = (registryID(service)?.takeRetainedValue() as? NSNumber)?.uint64Value, id != 0 else { continue }
            if id == device.id { exact.insert(id); continue }
            if let score = matchScore(service, device: device) { scored[id] = score }
        }
        let best = scored.values.max()
        let matches = Set(scored.compactMap { id, score in
            score == best ? id : nil
        })
        if isAmbiguous(device, in: devices) {
            return exact
        }
        return exact.union(matches)
    }
}

@MainActor final class Model: ObservableObject {
    enum Mode: String { case demo = "模拟", probe = "读取设备", live = "已启用" }
    @Published var profile: Profile
    @Published var devices: [Device] = []
    @Published var deviceID: UInt64? = nil
    @Published var selectedIdentity: DeviceIdentity? = nil
    @Published var mode: Mode = .demo
    @Published var status = "等待连接 GameBrick"
    @Published var log: [String] = []
    @Published var pressed: Set<HIDKey> = []
    @Published var lastEntry: String?
    @Published var learning: String?
    @Published var audioName = "读取中"
    @Published var inputMonitoring = false
    @Published var accessibility = false
    @Published var showPermissionGuide = false
    @Published var restarting = false
    @Published var voiceNotice: String? = nil
    @Published private(set) var wantsLive = false

    var permissionsReady: Bool { inputMonitoring && accessibility }
    var supportedDevices: [Device] { devices.filter(\.supported) }
    var otherDevices: [Device] { devices.filter { $0.external && $0.keyboard && !$0.supported } }
    var selectedDevice: Device? { devices.first { $0.id == deviceID } }
    var isConnected: Bool { active != nil && active?.id == deviceID }
    var speaking: Bool { profile.bindings.prefix(2).contains { pressed.contains($0.hid) } }
    var heldName: String? { profile.bindings.first { pressed.contains($0.hid) }?.name }
    var selectedTitle: String {
        guard let name = selectedIdentity?.name.lowercased() else { return "GameBrick" }
        return name.contains("iine") || name.contains("gamebrick") || name.contains("l116") ? "GameBrick" : (selectedIdentity?.name ?? "GameBrick")
    }
    var selectedSubtitle: String {
        if let device = selectedDevice {
            return "\(device.name) · \(device.transport) · 六键映射"
        }
        if let identity = selectedIdentity {
            return "\(identity.name) · \(identity.transport) · 等待重新连接"
        }
        return "打开手柄并切换到 H 档后会自动连接"
    }
    var connectionTitle: String {
        if isConnected { return "已连接" }
        return selectedIdentity == nil ? "未连接" : "等待连接"
    }
    var mappingStatus: String {
        if mode == .live && isConnected, let tap, CGEvent.tapIsEnabled(tap: tap) { return "映射已启用" }
        if wantsLive { return isConnected ? "正在启用映射" : "连接后自动启用映射" }
        return isConnected ? "映射已暂停" : "映射未启用"
    }

    private var state = ControllerState()
    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
    private var managerOpen = false
    private var active: Device?
    private var timer: Timer?
    private var permissionTimer: Timer?
    private var inputPermissionMissingSince: TimeInterval?
    private var accessPermissionMissingSince: TimeInterval?
    private let permissionGracePeriod: TimeInterval = 1.0
    private var pendingLearn: HIDKey?
    private var learningBlocked = Set<HIDKey>()
    private var activeKeys = Set<HIDKey>()
    private var report = KeyboardReport()
    private var deduplicator = HIDValueDeduplicator()
    private var reportBuffer: UnsafeMutablePointer<UInt8>?
    private var sleeping = false
    private var senderBridge: HIDSenderBridge?
    private var senderIDs = Set<UInt64>()
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var previewMonitor: Any?
    private let source = CGEventSource(stateID: .hidSystemState)
    private let eventTag: Int64 = 0x564B4742
    private var sentModifiers: [String: UInt64] = [:]
    private var discoveryTick = 0
    private var audioTick = 0
    private var activeMissingTicks = 0
    private let selectedIdentityKey = "gamebrick-selected-device-v1"

    init() {
        profile = Profile.load()
        if let data = UserDefaults.standard.data(forKey: selectedIdentityKey),
           let identity = try? JSONDecoder().decode(DeviceIdentity.self, from: data) {
            selectedIdentity = identity
        }
        profile.syncDoubaoIfAutomatic(DoubaoShortcuts.read())
        persist()
        source?.localEventsSuppressionInterval = 0
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitLocalKeyboardEvents, .permitSystemDefinedEvents],
            state: .eventSuppressionStateSuppressionInterval
        )
        IOHIDManagerSetDeviceMatching(manager, nil)
        registerManagerCallbacks()
        refreshPermissions(initial: true)
        if inputMonitoring && !managerOpen { refresh() }
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPermissions() }
        }
    }

    private func registerManagerCallbacks() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, result, _, _ in
            guard result == kIOReturnSuccess, let context else { return }
            MainActor.assumeIsolated {
                Unmanaged<Model>.fromOpaque(context).takeUnretainedValue().discoverAndReconnect()
            }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, result, _, device in
            guard result == kIOReturnSuccess, let context else { return }
            MainActor.assumeIsolated {
                let model = Unmanaged<Model>.fromOpaque(context).takeUnretainedValue()
                if let removed = Device(device) {
                    model.handleRemoval(of: removed.id)
                } else {
                    model.discoverAndReconnect()
                }
            }
        }, context)
    }

    private func settledPermission(
        granted: Bool,
        current: Bool,
        missingSince: inout TimeInterval?,
        now: TimeInterval
    ) -> Bool {
        if granted {
            missingSince = nil
            return true
        }
        guard current else {
            missingSince = nil
            return false
        }
        if missingSince == nil { missingSince = now }
        return now - (missingSince ?? now) < permissionGracePeriod
    }

    func refreshPermissions(initial: Bool = false) {
        guard !restarting else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let inputGranted = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
        let accessGranted = AXIsProcessTrusted()
        let previousInput = inputMonitoring
        let previousAccess = accessibility
        inputMonitoring = settledPermission(
            granted: inputGranted,
            current: inputMonitoring,
            missingSince: &inputPermissionMissingSince,
            now: now
        )
        accessibility = settledPermission(
            granted: accessGranted,
            current: accessibility,
            missingSince: &accessPermissionMissingSince,
            now: now
        )
        let inputChanged = inputMonitoring != previousInput
        let accessChanged = accessibility != previousAccess
        if initial && !permissionsReady && !UserDefaults.standard.bool(forKey: "voicekey-permission-guide-shown") {
            UserDefaults.standard.set(true, forKey: "voicekey-permission-guide-shown")
            showPermissionGuide = true
        }
        if inputChanged {
            if inputMonitoring {
                if active == nil { refresh() }
            } else {
                closeDevice(reason: "等待输入监控授权 · 开启后可自动读取手柄", preserveSelection: true)
                closeManager()
                devices = []
            }
        }
        if accessChanged && !accessibility {
            disableTapAndRelease()
            mode = active == nil ? .demo : .probe
            status = active == nil ? "等待设备连接" : "已连接 · 等待辅助功能授权"
        }
        guard !sleeping else { return }
        if inputMonitoring && managerOpen && active == nil {
            discoverAndReconnect()
        }
        if wantsLive && permissionsReady && active != nil { enableMapping() }
    }

    func requestPermission(_ pane: String) {
        if pane == "Privacy_ListenEvent" {
            _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        } else if pane == "Privacy_Accessibility" {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        }
        refreshPermissions()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    func applicationDidBecomeActive() {
        refreshPermissions()
        syncDoubaoShortcuts()
    }

    func refresh() {
        guard !sleeping, !restarting else { return }
        if active != nil { closeDevice(reason: "正在重新扫描设备", preserveSelection: true) }
        syncDoubaoShortcuts()
        closeManager()
        guard inputMonitoring else {
            devices = []
            status = "等待输入监控授权 · 开启后可自动读取手柄"
            return
        }
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        managerOpen = result == kIOReturnSuccess
        if managerOpen {
            IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        }
        refreshAudio()
        if !managerOpen {
            status = "HID 刷新失败 (\(result))，请检查输入监控权限"
            return
        }
        discoverAndReconnect()
    }

    private func closeManager() {
        if managerOpen {
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(manager, 0)
        }
        managerOpen = false
    }

    private func readDevices() -> [Device] {
        guard let copied = IOHIDManagerCopyDevices(manager) else { return [] }
        let set = copied as NSSet
        var found: [Device] = []
        set.enumerateObjects { object, _ in
            let value = object as CFTypeRef
            guard CFGetTypeID(value) == IOHIDDeviceGetTypeID() else { return }
            let raw = unsafeBitCast(value, to: IOHIDDevice.self)
            if let device = Device(raw) { found.append(device) }
        }
        return found.sorted {
            if $0.supported != $1.supported { return $0.supported }
            if $0.preferred != $1.preferred { return $0.preferred }
            if $0.keyboard != $1.keyboard { return $0.keyboard }
            return $0.label < $1.label
        }
    }

    private func discoverAndReconnect() {
        guard !sleeping, inputMonitoring, managerOpen else { return }
        let found = readDevices()
        devices = found
        if let active, !found.contains(where: { $0.id == active.id }) {
            activeMissingTicks += 1
            if activeMissingTicks >= 2 {
                handleRemoval(of: active.id)
            }
            return
        }
        activeMissingTicks = 0
        if active != nil { return }

        let candidates = found.map(\.candidate)
        if let reconnected = DeviceSelection.reconnect(from: candidates, last: selectedIdentity) {
            deviceID = reconnected
            if let identity = found.first(where: { $0.id == reconnected })?.identity {
                selectedIdentity = identity
            }
            openSelected()
            return
        }
        if selectedIdentity == nil, let initial = DeviceSelection.initial(from: candidates) {
            deviceID = initial
            if let identity = found.first(where: { $0.id == initial })?.identity {
                selectedIdentity = identity
            }
            openSelected()
            return
        }
        deviceID = nil
        if selectedIdentity != nil {
            status = wantsLive ? "等待设备重新连接 · 映射会自动恢复" : "等待设备连接"
        } else if found.isEmpty {
            status = "等待连接 GameBrick"
        } else {
            status = "未检测到支持的设备 · 其他 HID 仍待适配"
        }
    }

    func selectDevice(_ id: UInt64?) {
        guard let id, let device = devices.first(where: { $0.id == id }), device.supported else { return }
        guard id != deviceID || active == nil else { return }
        closeDevice(reason: "正在切换设备", preserveSelection: false)
        deviceID = id
        selectedIdentity = device.identity
        persistSelectedIdentity()
        openSelected()
    }

    private func openSelected() {
        guard !sleeping, inputMonitoring, active == nil, let device = selectedDevice else { return }
        let result = IOHIDDeviceOpen(device.raw, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            status = "无法读取设备 (\(result)) · 请检查输入监控权限"
            return
        }
        active = device
        deviceID = device.id
        selectedIdentity = device.identity
        persistSelectedIdentity()
        activeMissingTicks = 0
        mode = .probe
        previewMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            let consumed = MainActor.assumeIsolated { self?.shouldConsumePreviewEvent(event) ?? false }
            return consumed ? nil : event
        }
        status = "已连接 · 正在被动预览"
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputValueCallback(device.raw, { context, result, _, value in
            guard result == kIOReturnSuccess, let context else { return }
            let element = IOHIDValueGetElement(value)
            MainActor.assumeIsolated {
                Unmanaged<Model>.fromOpaque(context).takeUnretainedValue().receive(
                    page: IOHIDElementGetUsagePage(element),
                    usage: IOHIDElementGetUsage(element),
                    value: IOHIDValueGetIntegerValue(value)
                )
            }
        }, context)
        if device.keyboard {
            let size = max(9, IOHIDDeviceGetProperty(device.raw, kIOHIDMaxInputReportSizeKey as CFString) as? Int ?? 64)
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
            reportBuffer = buffer
            IOHIDDeviceRegisterInputReportCallback(device.raw, buffer, size, { context, result, _, _, reportID, bytes, length in
                guard result == kIOReturnSuccess, let context, length > 0 else { return }
                MainActor.assumeIsolated {
                    Unmanaged<Model>.fromOpaque(context).takeUnretainedValue().receiveReport(
                        Array(UnsafeBufferPointer(start: bytes, count: length)),
                        reportID: reportID
                    )
                }
            }, context)
        }
        IOHIDDeviceRegisterRemovalCallback(device.raw, { context, _, _ in
            guard let context else { return }
            MainActor.assumeIsolated {
                let model = Unmanaged<Model>.fromOpaque(context).takeUnretainedValue()
                if let id = model.active?.id {
                    model.handleRemoval(of: id)
                } else {
                    model.discoverAndReconnect()
                }
            }
        }, context)
        IOHIDDeviceScheduleWithRunLoop(device.raw, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        if wantsLive && permissionsReady && profile.ready {
            enableMapping()
        } else if wantsLive {
            status = permissionsReady ? "已连接 · 等待配置快捷键" : "已连接 · 等待系统权限"
        } else {
            status = "已连接 · 映射未启用"
        }
    }

    private func handleRemoval(of id: UInt64) {
        devices.removeAll { $0.id == id }
        let selectedWasRemoved = active?.id == id || deviceID == id
        if selectedWasRemoved {
            closeDevice(reason: wantsLive ? "设备已断开 · 等待重新连接并恢复映射" : "设备已断开 · 等待重新连接", preserveSelection: true)
            deviceID = nil
        }
        DispatchQueue.main.async { [weak self] in self?.discoverAndReconnect() }
    }

    private func closeDevice(reason: String, preserveSelection: Bool) {
        if let previewMonitor { NSEvent.removeMonitor(previewMonitor) }
        previewMonitor = nil
        disableTapAndRelease()
        if let active {
            IOHIDDeviceUnscheduleFromRunLoop(active.raw, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDDeviceRegisterInputValueCallback(active.raw, nil, nil)
            IOHIDDeviceRegisterRemovalCallback(active.raw, nil, nil)
            if let reportBuffer {
                IOHIDDeviceRegisterInputReportCallback(active.raw, reportBuffer, 0, nil, nil)
            }
            IOHIDDeviceClose(active.raw, 0)
        }
        reportBuffer?.deallocate()
        reportBuffer = nil
        active = nil
        mode = .demo
        learning = nil
        pendingLearn = nil
        activeKeys.removeAll()
        learningBlocked.removeAll()
        report = KeyboardReport()
        deduplicator = HIDValueDeduplicator()
        activeMissingTicks = 0
        if !preserveSelection {
            deviceID = nil
            selectedIdentity = nil
        } else if let id = deviceID, !devices.contains(where: { $0.id == id }) {
            deviceID = nil
        }
        status = reason
    }

    func stop() {
        wantsLive = false
        closeDevice(reason: "映射已停止 · 等待连接", preserveSelection: true)
    }

    func sleep() {
        sleeping = true
        closeDevice(reason: "已睡眠 · 唤醒后自动恢复", preserveSelection: true)
        closeManager()
    }

    func wake() {
        sleeping = false
        refresh()
        refreshPermissions()
    }

    func reset() {
        dispatch(state.reset())
        sync()
    }

    func setMappingEnabled(_ enabled: Bool) {
        if enabled { start(live: true) } else { disableMapping() }
    }

    func disableMapping() {
        wantsLive = false
        disableTapAndRelease()
        mode = active == nil ? .demo : .probe
        syncDoubaoShortcuts()
        status = active == nil ? "等待设备连接" : "已连接 · 映射已暂停"
    }

    func start(live: Bool) {
        if !live { disableMapping(); return }
        syncDoubaoShortcuts()
        guard profile.ready else {
            status = "请先为至少一颗按键设置快捷键"
            return
        }
        wantsLive = true
        guard permissionsReady else {
            showPermissionGuide = true
            status = "请开启输入监控和辅助功能权限"
            return
        }
        if active == nil {
            if selectedDevice == nil { discoverAndReconnect() }
            if active == nil && selectedDevice != nil { openSelected() }
        }
        if active == nil {
            status = "等待设备连接 · 连接后自动启用映射"
        } else {
            enableMapping()
        }
    }

    private func enableMapping() {
        guard wantsLive, profile.ready, learning == nil, let active, permissionsReady else { return }
        if let tap, mode == .live, CGEvent.tapIsEnabled(tap: tap) { return }
        if mode != .live { syncDoubaoShortcuts() }
        guard profile.ready else { return }
        disableTapAndRelease()
        mode = .probe
        guard source != nil, active.external else {
            status = "未能拦截原始按键 · 请选择外接手柄"
            return
        }
        if senderBridge == nil { senderBridge = HIDSenderBridge() }
        guard let senderBridge else {
            status = "未能拦截原始按键 · 系统来源识别不可用"
            return
        }
        senderIDs = senderBridge.senderIDs(for: active, devices: devices)
        guard !senderIDs.isEmpty else {
            status = "已连接 · 正在识别手柄事件来源"
            return
        }
        let mask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let newTap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                return MainActor.assumeIsolated {
                    Unmanaged<Model>.fromOpaque(context).takeUnretainedValue().filterEvent(type: type, event: event)
                }
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ),
        let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0) else {
            status = "未能拦截原始按键 · 请确认辅助功能权限"
            return
        }
        tap = newTap
        tapSource = runLoopSource
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: newTap, enable: true)
        guard CGEvent.tapIsEnabled(tap: newTap) else {
            disableTapAndRelease()
            status = "等待系统允许映射"
            return
        }
        _ = state.reset()
        sync()
        mode = .live
        status = "已连接 · 映射已启用"
    }

    private func shouldConsumePreviewEvent(_ event: NSEvent) -> Bool {
        guard mode == .probe, permissionsReady, let active, active.external, let raw = event.cgEvent else { return false }
        if senderBridge == nil { senderBridge = HIDSenderBridge() }
        guard let senderBridge, let sender = senderBridge.sender(of: raw) else { return false }
        if senderIDs.isEmpty { senderIDs = senderBridge.senderIDs(for: active, devices: devices) }
        return senderIDs.contains(sender)
    }

    private func filterEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            return Unmanaged.passUnretained(event)
        }
        guard mode == .live, [.keyDown, .keyUp, .flagsChanged].contains(type),
              event.getIntegerValueField(.eventSourceUserData) != eventTag,
              let sender = senderBridge?.sender(of: event), senderIDs.contains(sender) else {
            return Unmanaged.passUnretained(event)
        }
        return nil
    }

    private func restoreTapIfNeeded() {
        guard wantsLive, permissionsReady, mode == .live, let tap, !CGEvent.tapIsEnabled(tap: tap) else { return }
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func disableTapAndRelease() {
        reset()
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        tap = nil
        tapSource = nil
        senderIDs.removeAll()
        sentModifiers.removeAll()
    }

    func learn(_ id: String) {
        guard mode == .probe else { return }
        reset()
        learning = id
        pendingLearn = nil
        learningBlocked = activeKeys
        append("请按下并松开 \(id)")
    }

    func receiveReport(_ bytes: [UInt8], reportID: UInt32) {
        guard let delta = report.update(bytes, reportID: reportID) else { return }
        for usage in delta.up { receive(page: 7, usage: usage, value: 0) }
        for usage in delta.down { receive(page: 7, usage: usage, value: 1) }
    }

    func receive(page: UInt32, usage: UInt32, value: Int) {
        let key = HIDKey(page: page, usage: usage)
        guard let active, key.isInput else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard deduplicator.accepts(key, value: value, now: now) else { return }
        if value != 0 {
            guard activeKeys.insert(key).inserted else { return }
        } else {
            guard activeKeys.remove(key) != nil else { return }
        }
        append("HID \(page):\(usage) = \(value)")
        if let learning {
            if learningBlocked.contains(key) {
                if value == 0 { learningBlocked.remove(key) }
                return
            }
            if value != 0, pendingLearn == nil { pendingLearn = key }
            if value == 0, pendingLearn == key {
                let swapped = profile.learnUsage(usage, page: page, for: learning)
                persist()
                append("已识别 \(learning) → \(page):\(usage)" + (swapped.map { " · 已交换 \($0)" } ?? ""))
                self.learning = nil
                pendingLearn = nil
            }
            return
        }
        let mapped = active.supported ? profile.resolveGameBrickInput(key) : key
        dispatch(state.input(usage: mapped.usage, page: mapped.page, down: value != 0, profile: profile))
        sync()
    }

    func hidLabel(_ binding: KeyMapping) -> String {
        let key = binding.hid
        let label = "\(key.page):\(key.usage)"
        if selectedDevice?.supported == true, let alternate = profile.gameBrickAlternate(for: binding) {
            return label + " / \(alternate.page):\(alternate.usage)"
        }
        return label
    }

    func simulate(_ id: String, down: Bool) {
        guard mode != .live, learning == nil, let binding = profile.bindings.first(where: { $0.id == id }) else { return }
        dispatch(state.input(usage: binding.usage, page: binding.hid.page, down: down, profile: profile))
        sync()
    }

    private func tick() {
        guard !sleeping else { return }
        restoreTapIfNeeded()
        discoveryTick += 1
        if discoveryTick >= 8 && inputMonitoring && managerOpen {
            discoveryTick = 0
            discoverAndReconnect()
            if wantsLive && permissionsReady && active != nil && mode != .live {
                enableMapping()
            }
        }
        audioTick += 1
        if audioTick >= 50 {
            audioTick = 0
            refreshAudio()
        }
    }

    private func sync() {
        if pressed != state.pressed { pressed = state.pressed }
        if lastEntry != state.lastEntry { lastEntry = state.lastEntry }
    }

    func selectInputMethod(_ name: String) {
        guard mode != .live else { return }
        let doubao = name == DoubaoShortcuts.method ? DoubaoShortcuts.read() : nil
        profile.selectInputMethod(name, doubao: doubao)
        voiceNotice = doubao?.disabled == true ? "豆包输入法的语音快捷键已关闭" : nil
        profileChanged()
    }

    private func syncDoubaoShortcuts() {
        guard mode != .live, profile.inputMethod == DoubaoShortcuts.method else { return }
        let settings = DoubaoShortcuts.read()
        profile.syncDoubaoIfAutomatic(settings)
        voiceNotice = settings.disabled ? "豆包输入法的语音快捷键已关闭" : nil
        persist()
    }

    func append(_ text: String) { log = Array(([text] + log).prefix(50)) }

    func profileChanged() {
        guard mode != .live else { return }
        reset()
        persist()
    }

    private func persist() {
        if profile.valid, let data = try? JSONEncoder().encode(profile) {
            UserDefaults.standard.set(data, forKey: Profile.storageKey)
        }
    }

    private func persistSelectedIdentity() {
        if let selectedIdentity,
           let data = try? JSONEncoder().encode(selectedIdentity) {
            UserDefaults.standard.set(data, forKey: selectedIdentityKey)
        }
    }

    private func post(_ shortcut: Shortcut, id: String, down: Bool) {
        guard mode == .live, let source,
              let event = CGEvent(keyboardEventSource: source, virtualKey: shortcut.key, keyDown: down) else { return }
        let heldFlags = sentModifiers.values.reduce(UInt64(0), |)
        if Shortcut.postingFlags(for: shortcut.key) != nil {
            if down {
                sentModifiers[id] = shortcut.postingFlags.rawValue
            } else {
                sentModifiers.removeValue(forKey: id)
            }
            event.type = .flagsChanged
            event.flags = CGEventFlags(rawValue: sentModifiers.values.reduce(UInt64(0), |))
        } else {
            event.flags = CGEventFlags(rawValue: shortcut.postingFlags.rawValue | heldFlags)
        }
        event.setIntegerValueField(.eventSourceUserData, value: eventTag)
        event.post(tap: .cghidEventTap)
    }

    private func dispatch(_ outputs: [Output]) {
        for case .shortcut(let binding, let down) in outputs {
            append("\(mode == .live ? "发送" : "预览") · \(binding.name) · \(down ? "按下" : "松开") · \(binding.shortcut?.title ?? "未设置")")
            if let shortcut = binding.shortcut { post(shortcut, id: binding.id, down: down) }
        }
    }

    private func refreshAudio() {
        var input = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &input) == noErr, input != 0 {
            address.mSelector = kAudioObjectPropertyName
            var name: Unmanaged<CFString>?
            size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            if AudioObjectGetPropertyData(input, &address, 0, nil, &size, &name) == noErr, let name {
                audioName = name.takeRetainedValue() as String
            } else {
                audioName = "未知输入设备"
            }
        } else {
            audioName = "未检测到默认输入"
        }
    }

    func restart() {
        guard !restarting else { return }
        restarting = true
        stop()
        status = "正在重启 Voice Key…"
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", """
            pid="$1"; app="$2"
            alive() { kill -0 "$pid" 2>/dev/null; }
            i=0
            while alive && [ "$i" -lt 40 ]; do
                sleep 0.1
                i=$((i+1))
            done
            if alive; then kill -TERM "$pid" 2>/dev/null || true; fi
            i=0
            while alive && [ "$i" -lt 30 ]; do
                sleep 0.1
                i=$((i+1))
            done
            if alive; then kill -KILL "$pid" 2>/dev/null || true; fi
            i=0
            while alive && [ "$i" -lt 20 ]; do
                sleep 0.1
                i=$((i+1))
            done
            if alive; then exit 1; fi
            exec /usr/bin/open "$app"
            """, "voicekey-restart", String(getpid()), Bundle.main.bundlePath]
        do {
            try helper.run()
            NSApplication.shared.terminate(nil)
        } catch {
            restarting = false
            status = "重启失败：\(error.localizedDescription)"
        }
    }
}
