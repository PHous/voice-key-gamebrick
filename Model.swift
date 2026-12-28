import SwiftUI
import IOKit.hid
import IOKit.hidsystem
import CoreGraphics
import AppKit
import ApplicationServices
import Darwin

struct Device: Identifiable {
    let id: UInt64
    var name: String { identity.name }
    var transport: String { identity.transport }
    let raw: IOHIDDevice
    let usagePage: UInt32
    let usage: UInt32
    var vendorID: UInt32? { identity.vendorID }
    var productID: UInt32? { identity.productID }
    let locationID: UInt32?
    var serial: String? { identity.serial }
    let identity: DeviceIdentity
    let definition: DeviceDefinition?
    let external: Bool
    var preferred: Bool { definition?.matchesName(name) == true }
    var keyboard: Bool { usagePage == 1 && usage == 6 }
    var supported: Bool { definition != nil }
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
        let name = property(kIOHIDProductKey) as? String ?? "未命名 HID 设备"
        let transport = property(kIOHIDTransportKey) as? String ?? ""
        usagePage = property(kIOHIDPrimaryUsagePageKey) as? UInt32 ?? 0
        usage = property(kIOHIDPrimaryUsageKey) as? UInt32 ?? 0
        let vendorID = property(kIOHIDVendorIDKey) as? UInt32
        let productID = property(kIOHIDProductIDKey) as? UInt32
        locationID = property(kIOHIDLocationIDKey) as? UInt32
        let serial = property(kIOHIDSerialNumberKey) as? String
        identity = DeviceIdentity(name: name, transport: transport, vendorID: vendorID,
                                  productID: productID, serial: serial)
        let builtIn = property("Built-In") as? Bool ?? false
        external = !builtIn && identity.externalTransport
        definition = DeviceRegistry.production.match(identity, builtIn: builtIn, page: usagePage, usage: usage)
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
    @Published var profile: Profile {
        didSet { if oldValue != profile { profileChanged() } }
    }
    @Published var devices: [Device] = []
    @Published var deviceID: UInt64? = nil
    @Published var selectedIdentity: DeviceIdentity? = nil
    @Published var mode: Mode = .demo
    @Published var status = "等待连接 \(DeviceDefinition.gameBrick.title)"
    @Published var log: [String] = []
    @Published var pressed: Set<HIDKey> = []
    @Published var lastEntry: String?
    @Published var learning: String?
    @Published var inputMonitoring = false
    @Published var accessibility = false
    @Published var showPermissionGuide = false
    @Published var restarting = false
    @Published private(set) var wantsLive = false

    var permissionsReady: Bool { inputMonitoring && accessibility }
    var setupStep: SetupStep {
        SetupStep.current(input: inputMonitoring, access: accessibility, connected: isConnected)
    }
    var supportedDevices: [Device] { devices.filter(\.supported) }
    var otherDevices: [Device] { devices.filter { $0.external && $0.keyboard && !$0.supported } }
    var selectedDevice: Device? { devices.first { $0.id == deviceID } }
    var isConnected: Bool { active != nil && active?.id == deviceID }
    var mappingActive: Bool {
        guard mode == .live, isConnected, let tap else { return false }
        return CGEvent.tapIsEnabled(tap: tap)
    }
    var mappingStatus: String {
        if mappingActive { return "映射已启用" }
        if wantsLive { return isConnected ? "正在启用映射" : "连接后自动启用映射" }
        return isConnected && profile.ready ? "映射已暂停" : "映射未启用"
    }

    private var state = ControllerState()
    private var manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
    private var managerOpen = false
    private var active: Device?
    private var timer: Timer?
    private var permissionTimer: Timer?
    private var inputPermissionMissingSince: TimeInterval?
    private var accessPermissionMissingSince: TimeInterval?
    private let permissionGracePeriod: TimeInterval = 1.0
    private var pendingLearn: HIDKey?
    private var learningBlocked = Set<HIDKey>()
    private var input = DeviceInput()
    private var reportBuffer: UnsafeMutablePointer<UInt8>?
    private var sleeping = false
    private var senderBridge: HIDSenderBridge?
    private var senderIDs = Set<UInt64>()
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var previewMonitor: Any?
    private let source = CGEventSource(stateID: .hidSystemState)
    private let eventTag: Int64 = 0x564B4742
    private var posting = ShortcutPostingState()
    private var discoveryTick = 0
    private var retry = ConnectionRetry()
    private var nextManagerAttempt: TimeInterval = 0
    private var pulse = [String: DispatchWorkItem]()
    @Published var voiceHint = ""
    @Published private(set) var actionError = ""
    private var runningShortcuts = Set<String>()
    private var lastSwitch = ProcessInfo.processInfo.systemUptime

    private var activeMissingTicks = 0
    private let selectedIdentityKey = "gamebrick-selected-device-v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: selectedIdentityKey),
           let identity = try? JSONDecoder().decode(DeviceIdentity.self, from: data) {
            selectedIdentity = identity
            profile = Profile.load(for: DeviceRegistry.production.definition(for: identity) ?? .gameBrick)
        } else {
            profile = Profile.load()
        }
        profile.save()
        source?.localEventsSuppressionInterval = 0
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitLocalKeyboardEvents, .permitSystemDefinedEvents],
            state: .eventSuppressionStateSuppressionInterval
        )
        IOHIDManagerSetDeviceMatching(manager, nil)
        registerManagerCallbacks()
        refreshPermissions()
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

    func refreshPermissions() {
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

    // Ask only after a click. A system prompt and a deep link at the same time
    // can hide one another. A repeat click always leads to the correct pane.
    @discardableResult func requestPermission(_ step: SetupStep, retry: Bool) -> Bool {
        let undecided = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeUnknown
        switch step.permissionAction(retry: retry, inputUndecided: undecided) {
        case .requestInput:
            _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        case .requestAccessibility:
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        case .settings(let pane):
            guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return false }
            return NSWorkspace.shared.open(url)
        case nil:
            return false
        }
        refreshPermissions()
        return true
    }

    func openBluetoothSettings() -> Bool {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") else { return false }
        return NSWorkspace.shared.open(url)
    }

    func foregroundChanged() {
        lastSwitch = ProcessInfo.processInfo.systemUptime
        voiceHint = ""
        append("切换前台 · 监听\(mode == .live ? "已启用" : "未启用")")
        restoreTapIfNeeded()
        if active == nil { discoverAndReconnect() }
    }

    func applicationDidBecomeActive() {
        refreshPermissions()
    }

    func refresh() {
        guard !sleeping, !restarting else { return }
        if active != nil { closeDevice(reason: "正在重新扫描设备", preserveSelection: true) }
        closeManager()
        manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
        IOHIDManagerSetDeviceMatching(manager, nil)
        registerManagerCallbacks()
        senderBridge = nil
        retry = ConnectionRetry()
        nextManagerAttempt = ProcessInfo.processInfo.systemUptime + 4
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
        let next = selectedIdentity == nil
            ? DeviceSelection.initial(from: candidates)
            : DeviceSelection.reconnect(from: candidates, last: selectedIdentity)
        if let next, let device = found.first(where: { $0.id == next }) {
            prepare(device)
            openSelected()
            return
        }
        deviceID = nil
        if candidates.filter({ $0.supported && $0.external }).count > 1 {
            status = "检测到多台手柄，请选定要使用的设备"
        } else if selectedIdentity != nil {
            status = wantsLive ? "等待设备重新连接 · 映射会自动恢复" : "等待设备连接"
        } else if found.isEmpty {
            status = "等待连接 \(profile.device.title)"
        } else {
            status = "未检测到支持的设备 · 其他 HID 仍待适配"
        }
    }

    func selectDevice(_ id: UInt64?) {
        guard let id, let device = devices.first(where: { $0.id == id }), device.supported else { return }
        guard id != deviceID || active == nil else { return }
        closeDevice(reason: "正在切换设备", preserveSelection: false)
        prepare(device)
        persistSelectedIdentity()
        openSelected()
    }

    // All previous outputs have been released by closeDevice before changing profiles.
    private func prepare(_ device: Device) {
        guard let definition = device.definition else { return }
        if profile.device != definition {
            profile.save()
            wantsLive = false
            profile = Profile.load(for: definition)
        }
        deviceID = device.id
        selectedIdentity = device.identity
    }

    private func openSelected() {
        guard !sleeping, inputMonitoring, active == nil, let device = selectedDevice,
              device.definition == profile.device else { return }
        guard retry.allow(device.id, now: ProcessInfo.processInfo.systemUptime) else { return }
        let result = IOHIDDeviceOpen(device.raw, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            retry.failed(now: ProcessInfo.processInfo.systemUptime)
            status = "正在重试读取设备 (\(result)) · 请检查输入监控权限"
            return
        }
        retry = ConnectionRetry()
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
        if profile.device.reports == .keyboard6KRO {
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
        if active?.id == id || deviceID == id { retry = ConnectionRetry() }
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
        input = DeviceInput()
        learningBlocked.removeAll()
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
        for (id, work) in pulse {
            work.cancel()
            if let shortcut = profile.bindings.first(where: { $0.id == id })?.shortcut {
                post(shortcut, id: id, down: false)
            }
        }
        pulse.removeAll()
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
        status = active == nil ? "等待设备连接" : "已连接 · 映射已暂停"
    }

    func start(live: Bool) {
        if !live { disableMapping(); return }
        if profile.voiceConflict {
            status = "请为按住说话和点按启停设置不同快捷键"
            return
        }
        guard profile.ready else {
            status = "请先为至少一颗按键设置动作或快捷键"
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
        guard wantsLive, learning == nil, let active, permissionsReady else { return }
        if let tap, mode == .live, CGEvent.tapIsEnabled(tap: tap) { return }
        guard profile.ready else { wantsLive = false; return }
        disableTapAndRelease()
        mode = .probe
        guard source != nil, active.external else {
            status = "未能拦截原始按键 · 请选择外接手柄"
            return
        }
        senderBridge = HIDSenderBridge()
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
            restoreTapIfNeeded()
            append("映射监听中断 · 已尝试重新启用")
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
        reset()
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
        posting = ShortcutPostingState()
    }

    func cancelLearning() {
        guard learning != nil else { return }
        learning = nil
        pendingLearn = nil
        learningBlocked.removeAll()
    }

    func learn(_ id: String) {
        guard !wantsLive, mode == .probe else { return }
        reset()
        learning = id
        pendingLearn = nil
        learningBlocked = input.held
        append("请按下并松开 \(id)")
    }

    func receiveReport(_ bytes: [UInt8], reportID: UInt32) {
        for (key, value) in input.changes(bytes, reportID: reportID, for: profile.device) {
            receive(page: key.page, usage: key.usage, value: value)
        }
    }

    func receive(page: UInt32, usage: UInt32, value: Int) {
        let key = HIDKey(page: page, usage: usage)
        guard active != nil, input.accept(key, value: value, now: ProcessInfo.processInfo.systemUptime) else { return }
        append("HID \(page):\(usage) = \(value)")
        if let learning {
            if learningBlocked.contains(key) {
                if value == 0 { learningBlocked.remove(key) }
                return
            }
            if value != 0, pendingLearn == nil { pendingLearn = key }
            if value == 0, pendingLearn == key {
                let swapped = profile.learnUsage(usage, page: page, for: learning)
                profile.save()
                append("已识别 \(learning) → \(page):\(usage)" + (swapped.map { " · 已交换 \($0)" } ?? ""))
                self.learning = nil
                pendingLearn = nil
            }
            return
        }
        dispatch(state.input(usage: usage, page: page, down: value != 0,
                             profile: profile, allowActions: mappingActive && wantsLive && permissionsReady))
        sync()
    }

    func hidLabel(_ binding: KeyMapping) -> String {
        let key = binding.hid
        let label = "\(key.page):\(key.usage)"
        if selectedDevice?.supported == true, let alternate = profile.device.alternate(for: binding, in: profile.bindings) {
            return label + " / \(alternate.page):\(alternate.usage)"
        }
        return label
    }

    func simulate(_ id: String, down: Bool) {
        guard !wantsLive, mode != .live, learning == nil, let binding = profile.bindings.first(where: { $0.id == id }) else { return }
        dispatch(state.input(usage: binding.usage, page: binding.hid.page, down: down, profile: profile))
        sync()
    }

    private func tick() {
        guard !sleeping else { return }
        restoreTapIfNeeded()
        discoveryTick += 1
        if discoveryTick >= 8 && inputMonitoring && !restarting {
            discoveryTick = 0
            if !managerOpen && ProcessInfo.processInfo.systemUptime >= nextManagerAttempt {
                refresh()
                return
            }
            discoverAndReconnect()
            if wantsLive && permissionsReady && active != nil && mode != .live {
                enableMapping()
            }
        }
    }

    private func sync() {
        if pressed != state.pressed { pressed = state.pressed }
        if lastEntry != state.lastEntry { lastEntry = state.lastEntry }
    }

    var canEditMappings: Bool { !wantsLive && mode != .live && learning == nil }

    func applyVoiceShortcuts(_ selected: [String: Shortcut], using method: BoundIME, enable: Bool) {
        guard canEditMappings else { return }
        var updated = profile
        updated.applyVoiceShortcuts(selected, using: method)
        guard updated.valid, updated != profile else { return }
        let firstShortcut = enable && !profile.ready && permissionsReady && isConnected
        profile = updated
        if firstShortcut {
            setMappingEnabled(true)
        }
    }

    func append(_ text: String) { log = Array(([text] + log).prefix(50)) }

    func profileChanged() {
        guard mode != .live else { return }
        actionError = ""
        if !profile.ready { wantsLive = false }
        reset()
        profile.save()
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
        guard let flags = posting.transition(shortcut, id: id, down: down) else { return }
        if Shortcut.modifierFlag(for: shortcut.key) != nil { event.type = .flagsChanged }
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: eventTag)
        event.post(tap: .cghidEventTap)
    }

    private func hasVoiceTarget() -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication else { return !NSApp.isActive }
        let own = app.processIdentifier == getpid() || NSApp.isActive
        if own {
            let field = NSApp.keyWindow?.firstResponder as? NSTextView
            return VoiceFocus.accepts(ownApp: true, editing: field?.isEditable == true, secure: false)
        }
        let target = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(target, 0.04)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(target, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return true }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.04)
        var subrole: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
        return VoiceFocus.accepts(ownApp: false, editing: false, secure: subrole as? String == "AXSecureTextField")
    }

    private func launch(_ action: ButtonAction) {
        guard mappingActive, wantsLive, permissionsReady, action.valid else { return }
        actionError = ""
        switch action.type {
        case .openURL:
            guard let url = action.webURL else { return }
            NSWorkspace.shared.open(url, configuration: .init()) { [weak self] _, error in
                if error != nil {
                    DispatchQueue.main.async { self?.actionError = "无法打开网页，请检查地址和默认浏览器" }
                }
            }
        case .openApp:
            let url = URL(fileURLWithPath: action.target)
            let failure = "应用不可用，请暂停映射并重新选择应用"
            guard Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL" else {
                actionError = failure
                return
            }
            NSWorkspace.shared.openApplication(at: url, configuration: .init()) { [weak self] _, error in
                if error != nil { DispatchQueue.main.async { self?.actionError = failure } }
            }
        case .runShortcut:
            guard let arguments = action.shortcutArguments,
                  runningShortcuts.insert(action.target).inserted else { return }
            let failure = "快捷指令未完成，请检查名称和授权，或在「快捷指令」中试运行"
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            task.arguments = arguments
            task.standardInput = FileHandle.nullDevice
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            task.terminationHandler = { [weak self] process in
                DispatchQueue.main.async { [weak self] in
                    self?.runningShortcuts.remove(action.target)
                    if process.terminationStatus != 0 { self?.actionError = failure }
                }
            }
            do { try task.run() }
            catch {
                runningShortcuts.remove(action.target)
                actionError = failure
            }
        }
    }

    private func dispatch(_ outputs: [Output]) {
        for output in outputs {
            if case .launch(let action) = output {
                launch(action)
                continue
            }
            guard case .shortcut(let binding, let down) = output else { continue }
            guard let shortcut = binding.shortcut else { continue }
            if mode == .live, let role = profile.voiceRole(binding.id) {
                // Releases always pass through, even after the foreground app changes.
                if down {
                    guard hasVoiceTarget() else {
                        voiceHint = "切到要输入文字的应用后再按"
                        append(voiceHint)
                        continue
                    }
                    voiceHint = ""
                    let elapsed = Int((ProcessInfo.processInfo.systemUptime - lastSwitch) * 1000)
                    append("切换后 \(elapsed) ms · 监听\(tap.map { CGEvent.tapIsEnabled(tap: $0) } == true ? "正常" : "中断")")
                }
                let gesture = VoiceGesture.resolve(role: role, ime: profile.boundIME)
                if gesture == .tap {
                    guard down else { continue }
                    if let previous = pulse.removeValue(forKey: binding.id) {
                        previous.cancel()
                        post(shortcut, id: binding.id, down: false)
                    }
                    post(shortcut, id: binding.id, down: true)
                    let release = DispatchWorkItem { [weak self] in
                        guard let self else { return }
                        self.pulse[binding.id] = nil
                        self.post(shortcut, id: binding.id, down: false)
                    }
                    pulse[binding.id] = release
                    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(VoiceGesture.tapDuration), execute: release)
                } else {
                    post(shortcut, id: binding.id, down: down)
                }
                if down { append("\(gesture == .tap ? "点按" : "按住") · \(binding.id) · \(shortcut.title)") }
                continue
            }
            append("\(mode == .live ? "发送" : "预览") · \(binding.name) · \(down ? "按下" : "松开") · \(shortcut.title)")
            post(shortcut, id: binding.id, down: down)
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
