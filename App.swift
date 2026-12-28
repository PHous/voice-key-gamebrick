import SwiftUI
import AppKit
import Darwin

private let paper = Color(red: 0.95, green: 0.94, blue: 0.90)
private let sidebarPaper = Color(red: 0.91, green: 0.89, blue: 0.84)
private let ink = Color(red: 0.14, green: 0.17, blue: 0.18)
private let red = Color(red: 0.72, green: 0.20, blue: 0.15)
private let muted = Color(red: 0.42, green: 0.40, blue: 0.36)
private let hairline = ink.opacity(0.13)

#if !PREVIEW_RENDER
@MainActor private enum SingleInstance {
    private static var descriptor: Int32 = -1

    static func acquire() {
        let path = "/tmp/local.voicekey.gamebrick.oss-\(getuid()).lock"
        let fd = Darwin.open(path, O_CREAT | O_RDWR | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { exit(EXIT_FAILURE) }
        guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 else { close(fd); exit(EXIT_FAILURE) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            NSRunningApplication.runningApplications(withBundleIdentifier: "local.voicekey.gamebrick.oss")
                .first { $0.processIdentifier != getpid() }?
                .activate(options: [.activateAllWindows])
            exit(EXIT_SUCCESS)
        }
        descriptor = fd
    }
}

@main struct VoiceKeyApp: App {
    @StateObject private var model = Model()
    init() { SingleInstance.acquire() }

    var body: some Scene {
        Window("Voice Key · GameBrick", id: "main") {
            Dashboard(model: model)
                .frame(minWidth: 1080, minHeight: 620)
                .onDisappear { model.stop() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in model.stop() }
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in model.sleep() }
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in model.wake() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.applicationDidBecomeActive() }
        }.defaultSize(width: 1120, height: 660)
    }
}
#endif

private enum DashboardPage {
    case mapping
    case settings
}

struct Dashboard: View {
    @ObservedObject var model: Model
    @State private var selectedKey = "A"
    @State private var page: DashboardPage = .mapping
    @State private var editingShortcut: String?
    @State private var editingName: String?

    var body: some View {
        HStack(spacing: 0) {
            DeviceSidebar(model: model, page: $page)
            Rectangle().fill(hairline).frame(width: 1)
            switch page {
            case .mapping:
                mappingPage
            case .settings:
                SettingsView(model: model) {
                    page = .mapping
                }
            }
        }
        .background(paper)
        .foregroundStyle(ink)
        .preferredColorScheme(.light)
        .onChange(of: model.profile) { _, _ in model.profileChanged() }
        .sheet(isPresented: $model.showPermissionGuide) { PermissionGuide(model: model) }
        .sheet(isPresented: Binding(get: { editingName != nil }, set: { if !$0 { editingName = nil } })) {
            if let id = editingName,
               let index = model.profile.bindings.firstIndex(where: { $0.id == id }) {
                NameEditor(name: $model.profile.bindings[index].name)
            }
        }
        .sheet(isPresented: Binding(get: { editingShortcut != nil }, set: { if !$0 { editingShortcut = nil } })) {
            if let id = editingShortcut,
               let index = model.profile.bindings.firstIndex(where: { $0.id == id }) {
                ShortcutEditor(name: model.profile.bindings[index].name,
                               shortcut: $model.profile.bindings[index].shortcut)
            }
        }
    }

    private var mappingPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Rectangle().fill(hairline).frame(height: 1)
            mappingArea
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 22)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            Text(model.selectedTitle)
                .font(.system(size: 15, weight: .semibold))
            Spacer()
            Text(model.mappingStatus)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(mappingStatusColor)
            Toggle("", isOn: Binding(
                get: { model.wantsLive },
                set: { model.setMappingEnabled($0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(red)
            .disabled(model.learning != nil || (!model.wantsLive && !model.profile.ready))
            .accessibilityLabel("映射开关")
        }
        .padding(.bottom, 17)
    }

    private var mappingStatusColor: Color {
        if model.mode == .live { return .green }
        if model.wantsLive { return Color(red: 0.78, green: 0.45, blue: 0.12) }
        return muted
    }

    private var mappingArea: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("按键映射").font(.system(size: 16, weight: .semibold))
                Spacer()
                Picker("语音输入法", selection: Binding(
                    get: { model.profile.inputMethod ?? "待选择" },
                    set: { model.selectInputMethod($0) }
                )) {
                    ForEach(["待选择", "豆包输入法", "微信输入法", "其他输入法"], id: \.self) {
                        Text($0).tag($0)
                    }
                }
                .labelsHidden()
                .frame(width: 190)
                .disabled(model.mode == .live)
            }
            MappingCanvas(
                bindings: model.profile.bindings,
                pressed: model.pressed,
                selectedKey: $selectedKey,
                editable: model.mode != .live,
                fallbackBindings: model.profile.bindings,
                onSimulate: { id, down in model.simulate(id, down: down) },
                onEditName: { editingName = $0 },
                onEditShortcut: { editingShortcut = $0 },
                onClearShortcut: { id in
                    guard let index = model.profile.bindings.firstIndex(where: { $0.id == id }) else { return }
                    model.profile.bindings[index].shortcut = nil
                }
            )
            .frame(height: 370)
            if let notice = model.voiceNotice {
                Text(notice).font(.caption).foregroundStyle(red)
            }
        }
        .padding(.top, 17)
    }
}

private struct DeviceSidebar: View {
    @ObservedObject var model: Model
    @Binding var page: DashboardPage

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("VOICE KEY")
                    .font(.system(size: 11, weight: .heavy, design: .monospaced))
                    .tracking(2.5)
                    .foregroundStyle(red)
                Text("设备").font(.system(size: 20, weight: .semibold))
            }
            .padding(.horizontal, 18)
            .padding(.top, 24)
            .padding(.bottom, 17)

            Rectangle().fill(hairline).frame(height: 1)
            HStack {
                Text("我的设备")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .tracking(1.2)
                    .foregroundStyle(muted)
                Spacer()
                Button {
                    model.refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(muted)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help("刷新设备")
            }
                .padding(.horizontal, 18)
                .padding(.top, 17)
                .padding(.bottom, 8)

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(model.supportedDevices) { device in
                        deviceRow(
                            title: "GameBrick",
                            subtitle: "\(device.name) · \(device.transport)",
                            connected: model.isConnected && model.deviceID == device.id,
                            selected: isSelected(device)
                        ) {
                            model.selectDevice(device.id)
                        }
                    }
                    if let identity = model.selectedIdentity,
                       !model.supportedDevices.contains(where: { identity.matches($0.identity) }) {
                        deviceRow(
                            title: "GameBrick",
                            subtitle: "\(identity.name) · \(identity.transport)",
                            connected: false,
                            selected: true
                        ) {}
                    }
                    if model.supportedDevices.isEmpty && model.selectedIdentity == nil {
                        VStack(alignment: .leading, spacing: 7) {
                            Image(systemName: "gamecontroller")
                                .font(.system(size: 20, weight: .light))
                                .foregroundStyle(muted)
                            Text("未检测到设备")
                                .font(.system(size: 13, weight: .semibold))
                            Text(model.inputMonitoring
                                 ? "将 GameBrick 连接 Mac 蓝牙。"
                                 : "开启输入监控后会自动识别设备。")
                                .font(.caption)
                                .foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 14)
                    }
                }
            }

            Spacer(minLength: 12)
            Rectangle().fill(hairline).frame(height: 1).padding(.horizontal, 18)
            Button {
                page = .settings
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13, weight: .medium))
                    Text("设置")
                        .font(.system(size: 13, weight: .medium))
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    page == .settings ? Color.white.opacity(0.48) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 7)
            .padding(.vertical, 10)
        }
        .frame(width: 214)
        .background(sidebarPaper)
    }

    private func isSelected(_ device: Device) -> Bool {
        model.deviceID == device.id ||
            (model.deviceID == nil && model.selectedIdentity.map { $0.matches(device.identity) } == true)
    }

    private func deviceRow(
        title: String,
        subtitle: String,
        connected: Bool,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Circle()
                    .fill(connected ? Color.green : ink.opacity(0.24))
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(selected ? Color.white.opacity(0.48) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 7)
        .help(subtitle)
        .disabled(!connected && selected)
    }
}

private struct MappingAnchorKey: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] = [:]

    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct MappingCanvas: View {
    let bindings: [KeyMapping]
    let pressed: Set<HIDKey>
    @Binding var selectedKey: String
    let editable: Bool
    let fallbackBindings: [KeyMapping]
    let onSimulate: (String, Bool) -> Void
    let onEditName: (String) -> Void
    let onEditShortcut: (String) -> Void
    let onClearShortcut: (String) -> Void

    var body: some View {
        GeometryReader { proxy in
            let layout = MappingLayout(width: proxy.size.width)
            ZStack(alignment: .topLeading) {
                ControllerDiagram(
                    fallbackBindings: fallbackBindings,
                    pressed: pressed,
                    selectedKey: $selectedKey,
                    onSimulate: onSimulate
                )
                .frame(width: layout.modelWidth, height: layout.modelHeight)
                .position(x: proxy.size.width / 2, y: layout.modelCenterY)
                .zIndex(1)

                ForEach(bindings) { binding in
                    MappingRow(
                        binding: binding,
                        selected: selectedKey == binding.id,
                        pressed: pressed.contains(binding.hid),
                        editable: editable,
                        onSelect: { selectedKey = binding.id },
                        onEditName: { onEditName(binding.id) },
                        onEditShortcut: {
                            selectedKey = binding.id
                            onEditShortcut(binding.id)
                        },
                        onClear: { onClearShortcut(binding.id) }
                    )
                    .frame(width: layout.cardWidth)
                    .position(layout.position(for: binding.id))
                    .zIndex(2)
                }
            }
            .overlayPreferenceValue(MappingAnchorKey.self) { value in
                GeometryReader { _ in
                    MappingLines(
                        proxy: proxy,
                        anchors: value,
                        bindings: bindings,
                        pressed: pressed,
                        selectedKey: selectedKey
                    )
                }.allowsHitTesting(false)
            }
        }
    }
}

private struct MappingLayout {
    let width: CGFloat
    let cardWidth: CGFloat
    let cardHeight: CGFloat = 44
    let modelWidth: CGFloat = 294
    let modelHeight: CGFloat = 204
    let verticalGap: CGFloat = 18
    let leftCardGap: CGFloat = 18
    let actionButtonOffset: CGFloat = 30.5

    init(width: CGFloat) {
        self.width = width
        cardWidth = min(260, max(220, (width - modelWidth - 52) / 2))
    }

    var modelCenterY: CGFloat { cardHeight + verticalGap + modelHeight / 2 }
    var controlsCenterY: CGFloat { modelCenterY - 4 }
    var leftCardTop: CGFloat {
        modelCenterY - (cardHeight * 4 + leftCardGap * 3) / 2
    }

    private func leftCardY(_ index: Int) -> CGFloat {
        leftCardTop + cardHeight / 2 + CGFloat(index) * (cardHeight + leftCardGap)
    }

    func position(for id: String) -> CGPoint {
        switch id {
        case "↑":
            CGPoint(x: cardWidth / 2, y: leftCardY(0))
        case "←":
            CGPoint(x: cardWidth / 2, y: leftCardY(1))
        case "→":
            CGPoint(x: cardWidth / 2, y: leftCardY(2))
        case "↓":
            CGPoint(x: cardWidth / 2, y: leftCardY(3))
        case "A":
            CGPoint(x: width - cardWidth / 2, y: controlsCenterY - actionButtonOffset)
        case "B":
            CGPoint(x: width - cardWidth / 2, y: controlsCenterY + actionButtonOffset)
        default:
            CGPoint(x: width / 2, y: modelCenterY)
        }
    }
}

private struct MappingLines: View {
    let proxy: GeometryProxy
    let anchors: [String: Anchor<CGRect>]
    let bindings: [KeyMapping]
    let pressed: Set<HIDKey>
    let selectedKey: String

    var body: some View {
        Canvas { context, _ in
            for binding in bindings {
                guard let sourceAnchor = anchors["key:\(binding.id)"],
                      let targetAnchor = anchors["row:\(binding.id)"] else { continue }
                let source = proxy[sourceAnchor]
                let target = proxy[targetAnchor]
                let start = CGPoint(x: source.midX, y: source.midY)
                let end: CGPoint
                let horizontal: Bool
                if target.maxX < source.minX {
                    end = CGPoint(x: target.maxX + 9, y: target.midY)
                    horizontal = true
                } else if target.minX > source.maxX {
                    end = CGPoint(x: target.minX - 9, y: target.midY)
                    horizontal = true
                } else if target.maxY < source.minY {
                    end = CGPoint(x: target.midX, y: target.maxY + 9)
                    horizontal = false
                } else if target.minY > source.maxY {
                    end = CGPoint(x: target.midX, y: target.minY - 9)
                    horizontal = false
                } else {
                    end = CGPoint(x: target.midX, y: target.midY)
                    horizontal = true
                }
                let distance = horizontal ? abs(end.x - start.x) : abs(end.y - start.y)
                let bend = max(24, min(72, distance * 0.46))
                let active = pressed.contains(binding.hid)
                let selected = selectedKey == binding.id
                let color = active ? red : (selected ? red.opacity(0.68) : muted.opacity(0.78))

                var path = Path()
                path.move(to: start)
                if horizontal {
                    let direction: CGFloat = end.x >= start.x ? 1 : -1
                    path.addCurve(
                        to: end,
                        control1: CGPoint(x: start.x + direction * bend, y: start.y),
                        control2: CGPoint(x: end.x - direction * bend, y: end.y)
                    )
                } else {
                    let direction: CGFloat = end.y >= start.y ? 1 : -1
                    path.addCurve(
                        to: end,
                        control1: CGPoint(x: start.x, y: start.y + direction * bend),
                        control2: CGPoint(x: end.x, y: end.y - direction * bend)
                    )
                }
                context.stroke(
                    path,
                    with: .color(color),
                    style: StrokeStyle(lineWidth: active ? 2.4 : selected ? 1.8 : 1.25, lineCap: .round)
                )
                context.fill(
                    Path(ellipseIn: CGRect(x: start.x - 2.5, y: start.y - 2.5, width: 5, height: 5)),
                    with: .color(color)
                )
                context.fill(
                    Path(ellipseIn: CGRect(x: end.x - 2.2, y: end.y - 2.2, width: 4.4, height: 4.4)),
                    with: .color(color)
                )
            }
        }
    }
}

private struct MappingRow: View {
    let binding: KeyMapping
    let selected: Bool
    let pressed: Bool
    let editable: Bool
    let onSelect: () -> Void
    let onEditName: () -> Void
    let onEditShortcut: () -> Void
    let onClear: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text(binding.id)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(pressed ? red : ink.opacity(0.72))
                .frame(width: 22, height: 26)
                .background((pressed ? red.opacity(0.12) : ink.opacity(0.055)), in: RoundedRectangle(cornerRadius: 5))

            Button(action: onEditName) {
                HStack(spacing: 5) {
                    Text(binding.name)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                    Image(systemName: "pencil")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(muted.opacity(0.7))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!editable)
            .help("修改按键名称")

            Button(action: onEditShortcut) {
                Text(binding.shortcut?.title ?? "录制快捷键")
                    .font(.system(size: 11, weight: binding.shortcut == nil ? .regular : .semibold))
                    .foregroundStyle(binding.shortcut == nil ? muted : ink)
                    .lineLimit(1)
                    .frame(width: 88, height: 26)
                    .background(
                        binding.shortcut == nil ? Color.clear : Color.white.opacity(0.72),
                        in: RoundedRectangle(cornerRadius: 5)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(
                                ink.opacity(binding.shortcut == nil ? 0.22 : 0.14),
                                style: StrokeStyle(lineWidth: 1, dash: binding.shortcut == nil ? [3, 3] : [])
                            )
                    }
            }
            .buttonStyle(.plain)
            .disabled(!editable)
            .help(editable ? "录制快捷键" : "先暂停映射再修改")

            Button(action: onClear) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(muted)
                    .frame(width: 16, height: 20)
            }
            .buttonStyle(.plain)
            .opacity(binding.shortcut == nil ? 0 : 1)
            .disabled(!editable || binding.shortcut == nil)
            .help("清除快捷键")
        }
        .padding(.horizontal, 8)
        .frame(height: 44)
        .background(
            pressed ? red.opacity(0.085) : (selected ? Color.white.opacity(0.62) : Color.white.opacity(0.25)),
            in: RoundedRectangle(cornerRadius: 7)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(
                    pressed ? red.opacity(0.38) : (selected ? ink.opacity(0.18) : ink.opacity(0.08)),
                    lineWidth: 1
                )
        }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded(onSelect))
        .anchorPreference(key: MappingAnchorKey.self, value: .bounds) { ["row:\(binding.id)": $0] }
    }
}

private struct ControllerDiagram: View {
    let fallbackBindings: [KeyMapping]
    let pressed: Set<HIDKey>
    @Binding var selectedKey: String
    let onSimulate: (String, Bool) -> Void
    @State private var gestureKey: String?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 11)
                .fill(Color(red: 0.62, green: 0.60, blue: 0.55))
                .offset(y: 5)
                .shadow(color: .black.opacity(0.20), radius: 8, y: 8)
            RoundedRectangle(cornerRadius: 11)
                .fill(LinearGradient(
                    colors: [Color(red: 0.91, green: 0.89, blue: 0.83), Color(red: 0.75, green: 0.73, blue: 0.67)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.white.opacity(0.55), lineWidth: 1))

            RoundedRectangle(cornerRadius: 4)
                .fill(LinearGradient(
                    colors: [Color(white: 0.21), Color(white: 0.10)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
                .padding(10)

            HStack(spacing: 17) {
                ZStack {
                    CrossShape().fill(Color(white: 0.08)).padding(-2)
                    CrossShape()
                        .fill(LinearGradient(
                            colors: [Color(white: 0.31), Color(white: 0.13)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                        .overlay(CrossShape().stroke(Color(white: 0.52), lineWidth: 1))
                        .shadow(color: .black.opacity(0.75), radius: 2, y: 3)
                    Circle().strokeBorder(Color(white: 0.37), lineWidth: 1).frame(width: 15, height: 15)
                    ForEach(["↑", "↓", "←", "→"], id: \.self) { id in
                        arrowKey(id)
                            .anchorPreference(key: MappingAnchorKey.self, value: .bounds) { ["key:\(id)": $0] }
                            .position(
                                x: id == "←" ? 19 : id == "→" ? 97 : 58,
                                y: id == "↑" ? 19 : id == "↓" ? 97 : 58
                            )
                    }
                }.frame(width: 116, height: 116)

                VStack(spacing: 8) {
                    actionKey("A")
                    actionKey("B")
                }
            }
            .offset(y: -4)

            VStack {
                Spacer()
                HStack(spacing: 4) {
                    Text("IINE").foregroundStyle(red)
                    Text("PLAY MY WAY").foregroundStyle(Color(white: 0.83))
                    Spacer()
                    Circle().fill(isPressed("A") || isPressed("B") ? Color.green : Color(white: 0.35))
                        .frame(width: 5, height: 5)
                }
                .font(.system(size: 9, weight: .heavy, design: .monospaced))
                .padding(.horizontal, 20)
                .padding(.bottom, 15)
            }.allowsHitTesting(false)
        }
    }

    private func arrowKey(_ id: String) -> some View {
        let down = isPressed(id)
        return Text(id)
            .font(.system(size: 18, weight: .semibold, design: .monospaced))
            .foregroundStyle(down ? Color.white : Color(white: 0.61))
            .frame(width: 38, height: 38)
            .background(down ? .black.opacity(0.32) : .clear, in: RoundedRectangle(cornerRadius: 4))
            .scaleEffect(down ? 0.90 : 1)
            .animation(.spring(response: 0.19, dampingFraction: 0.72), value: down)
            .contentShape(Rectangle())
            .gesture(pressGesture(id))
            .accessibilityLabel("\(id) 键")
            .accessibilityAddTraits(.isButton)
    }

    private func actionKey(_ id: String) -> some View {
        let down = isPressed(id)
        return HStack(alignment: .bottom, spacing: 4) {
            ZStack {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(red: 0.72, green: 0.70, blue: 0.65))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(white: 0.88), lineWidth: 1))
                Circle()
                    .fill(Color(red: 0.31, green: 0.08, blue: 0.06))
                    .frame(width: 43, height: 43)
                    .offset(y: 2)
                Circle()
                    .fill(LinearGradient(
                        colors: [Color(red: 0.84, green: 0.31, blue: 0.23), red],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
                    .overlay(Circle().strokeBorder(.white.opacity(0.20), lineWidth: 1))
                    .frame(width: 42, height: 42)
                    .scaleEffect(down ? 0.91 : 1)
                    .offset(y: down ? 2 : -1)
                    .animation(.spring(response: 0.19, dampingFraction: 0.72), value: down)
            }
            .frame(width: 54, height: 53)
            .contentShape(Rectangle())
            .gesture(pressGesture(id))
            .anchorPreference(key: MappingAnchorKey.self, value: .bounds) { ["key:\(id)": $0] }
            Text(id)
                .font(.system(size: 12, weight: .heavy, design: .monospaced))
                .foregroundStyle(Color(red: 0.92, green: 0.37, blue: 0.29))
        }
        .accessibilityLabel("\(id) 键")
        .accessibilityAddTraits(.isButton)
    }

    private func isPressed(_ id: String) -> Bool {
        guard let binding = fallbackBindings.first(where: { $0.id == id }) else { return false }
        return pressed.contains(binding.hid)
    }

    private func pressGesture(_ id: String) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { _ in
                guard gestureKey != id else { return }
                gestureKey = id
                selectedKey = id
                onSimulate(id, true)
            }
            .onEnded { _ in
                guard gestureKey == id else { return }
                gestureKey = nil
                onSimulate(id, false)
            }
    }
}

struct CrossShape: Shape {
    func path(in rect: CGRect) -> Path {
        let width = rect.width
        let height = rect.height
        let points = [
            (1.0, 0.0), (2, 0), (2, 1), (3, 1), (3, 2), (2, 2),
            (2, 3), (1, 3), (1, 2), (0, 2), (0, 1), (1, 1)
        ]
        var path = Path()
        path.addLines(points.map {
            CGPoint(x: rect.minX + $0.0 * width / 3, y: rect.minY + $0.1 * height / 3)
        })
        path.closeSubpath()
        return path
    }
}

struct NameEditor: View {
    @Binding var name: String
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("按键名称").font(.title2.bold())
            TextField("名称", text: $draft)
            HStack {
                Button("取消") { dismiss() }
                Spacer()
                Button("保存") {
                    name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 360)
        .onAppear { draft = name }
    }
}

struct PermissionRows: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(spacing: 10) {
            permission(
                icon: "keyboard",
                title: "输入监控",
                detail: "读取 GameBrick 实体按键",
                granted: model.inputMonitoring,
                pane: "Privacy_ListenEvent"
            )
            permission(
                icon: "accessibility",
                title: "辅助功能",
                detail: "发送映射后的系统快捷键",
                granted: model.accessibility,
                pane: "Privacy_Accessibility"
            )
        }
    }

    private func permission(icon: String, title: String, detail: String, granted: Bool, pane: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .frame(width: 36, height: 36)
                .background(ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Label(granted ? "已授权" : "未授权", systemImage: granted ? "checkmark.circle.fill" : "exclamationmark.circle")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(granted ? Color.green : Color.orange)
            Button("打开设置") { model.requestPermission(pane) }
                .disabled(granted)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.42), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(hairline, lineWidth: 1))
    }
}

struct PermissionGuide: View {
    @ObservedObject var model: Model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("完成 Voice Key 安装").font(.title2.bold())
            Text("授权一次即可读取手柄并发送快捷键。请为 Voice Key 开启下面两项系统权限。")
                .fixedSize(horizontal: false, vertical: true)
            PermissionRows(model: model)
            Text("若系统设置中没有列出 Voice Key，可点“+”添加当前的 Voice Key GameBrick.app。")
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Button("在 Finder 中显示 App") {
                NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
            }.font(.caption)
            HStack {
                Button("刷新状态") {
                    model.refreshPermissions()
                    model.refresh()
                }
                Button("重启 App") { model.restart() }.disabled(model.restarting)
                Spacer()
                Button(model.permissionsReady ? "完成" : "稍后") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 470)
    }
}

struct SettingsView: View {
    @ObservedObject var model: Model
    let onBack: () -> Void
    @State private var advanced = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: onBack) {
                    Label("返回映射", systemImage: "chevron.left")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.plain)
                Spacer()
                Text("设置").font(.system(size: 15, weight: .semibold))
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 22)
            Rectangle().fill(hairline).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("系统权限").font(.system(size: 16, weight: .semibold))
                    PermissionRows(model: model)
                    Rectangle().fill(hairline).frame(height: 1)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("默认输入").font(.system(size: 13, weight: .medium))
                            Text("DJI Mic Mini 等外置麦克风在系统声音设置中选择")
                                .font(.caption).foregroundStyle(muted)
                        }
                        Spacer()
                        Text(model.audioName).font(.caption).foregroundStyle(muted)
                    }
                    HStack {
                        Button("刷新状态") {
                            model.refreshPermissions()
                            model.refresh()
                        }
                        Button("重启 App") { model.restart() }.disabled(model.restarting)
                        Spacer()
                    }
                    DisclosureGroup("高级诊断", isExpanded: $advanced) {
                        VStack(alignment: .leading, spacing: 12) {
                            if !model.otherDevices.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("其他外接 HID（尚未适配）").font(.caption.bold())
                                    ForEach(model.otherDevices) { device in
                                        Text(device.name)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(muted)
                                    }
                                }
                            }
                            VStack(alignment: .leading, spacing: 6) {
                                Text("实体按键编码校正").font(.caption.bold())
                                ForEach(model.profile.bindings) { binding in
                                    HStack {
                                        Text(binding.id).frame(width: 24, alignment: .leading)
                                        Text(binding.name).lineLimit(1)
                                        Spacer()
                                        Text(model.hidLabel(binding))
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(muted)
                                        Button(model.learning == binding.id ? "按下并松开" : "学习") {
                                            model.learn(binding.id)
                                        }
                                        .disabled(!model.isConnected || model.mode == .live)
                                    }
                                }
                            }
                            HStack {
                                Text("HID 事件").font(.caption.bold())
                                Spacer()
                                Button("清空") { model.log.removeAll() }
                                    .font(.caption)
                            }
                            ScrollView {
                                VStack(alignment: .leading, spacing: 3) {
                                    ForEach(Array(model.log.prefix(30).enumerated()), id: \.offset) { _, line in
                                        Text(line).font(.system(size: 10.5, design: .monospaced))
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(height: 90)
                        }
                        .padding(.top, 10)
                    }
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 20)
            }
        }
    }
}

// Capture only while the configuration sheet is open and this app has focus.
struct ShortcutEditor: View {
    let name: String
    @SwiftUI.Binding var shortcut: Shortcut?
    @Environment(\.dismiss) private var dismiss
    @State private var monitor: Any?
    @State private var candidate: Shortcut?
    @State private var modifierCandidate: Shortcut?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("设置 \(name) 快捷键").font(.title2.bold())
            Text("按下实际的组合键，或者按下并松开单独的左/右修饰键。")
                .fixedSize(horizontal: false, vertical: true)
            Text(candidate?.title ?? "等待按键…")
                .font(.system(size: 28, weight: .semibold, design: .rounded))
                .frame(maxWidth: .infinity, minHeight: 85)
                .background(Color.gray.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            Text("输入法快捷键需先在对应的输入法设置中确定；Voice Key 只发送这里录制的按键。")
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("清除") {
                    shortcut = nil
                    dismiss()
                }
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") {
                    shortcut = candidate
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(candidate == nil)
            }
        }
        .padding(24)
        .frame(width: 440)
        .onAppear {
            candidate = shortcut
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { event in
                let flags = UInt64(event.modifierFlags.rawValue) & Shortcut.modifierMask
                if event.type == .flagsChanged, let flag = Shortcut.modifierFlag(for: event.keyCode) {
                    if flags == flag {
                        modifierCandidate = Shortcut(key: event.keyCode, flags: flag)
                    } else if flags == 0,
                              let pending = modifierCandidate,
                              pending.key == event.keyCode {
                        candidate = pending
                        modifierCandidate = nil
                    } else {
                        modifierCandidate = nil
                    }
                } else if event.type == .keyDown {
                    modifierCandidate = nil
                    let value = Shortcut(key: event.keyCode, flags: flags)
                    if value.valid { candidate = value }
                }
                return nil
            }
        }
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
