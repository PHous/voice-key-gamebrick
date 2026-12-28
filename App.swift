import SwiftUI
import AppKit
import UniformTypeIdentifiers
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
            [GameBrickInstall.standardID, GameBrickInstall.communityID]
                .flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
                .first { $0.processIdentifier != getpid() }?
                .activate(options: [.activateAllWindows])
            exit(EXIT_SUCCESS)
        }
        descriptor = fd
    }
}

@main struct VoiceKeyApp: App {
    init() {
        if GameBrickInstall.installed { SingleInstance.acquire() }
    }

    var body: some Scene {
        Window(GameBrickInstall.community ? GameBrickInstall.appName : "Voice Key · GameBrick", id: "main") {
            switch GameBrickInstall.launch(installed: GameBrickInstall.installed, community: GameBrickInstall.community) {
            case .dashboard:
                InstalledDashboard()
            case .dragToInstall:
                VStack(alignment: .leading, spacing: 18) {
                    Text("安装 Voice Key 社区版").font(.title2.bold())
                    Text("请先退出应用，把访达中的应用图标拖到「应用程序」，然后从那里打开。")
                    Text("更新时请先退出旧版，只替换同名的社区版。").foregroundStyle(.secondary)
                    Button("退出") { NSApplication.shared.terminate(nil) }
                        .keyboardShortcut(.defaultAction)
                }
                .padding(32)
                .frame(width: 500)
            case .installer:
                InstallerView()
            }
        }
        .defaultSize(width: GameBrickInstall.installed ? 1120 : 500,
                     height: GameBrickInstall.installed ? 660 : 310)
        .windowResizability(.contentSize)
    }
}

private struct InstalledDashboard: View {
    @StateObject private var model = Model()

    var body: some View {
        Dashboard(model: model)
            .frame(minWidth: 1080, minHeight: 620)
            .onDisappear { model.stop() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in model.stop() }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in model.sleep() }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in model.wake() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.applicationDidBecomeActive() }
    }
}
#endif

private struct InstallerView: View {
    @State private var busy = false
    @State private var message: String?
    @State private var copied = false
    @State private var updating = FileManager.default.fileExists(atPath: GameBrickInstall.destination.path)

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath))
                .resizable().frame(width: 72, height: 72)
            Text(copied ? "已安装 Voice Key GameBrick" : (updating ? "更新 Voice Key GameBrick" : "安装 Voice Key GameBrick"))
                .font(.system(size: 24, weight: .semibold))
            Text(copied ? "点「打开已安装版本」继续设置。" : (updating ? "请先退出旧版。更新会保留按键设置。" : "将图标拖到「应用程序」，或点「安装并打开」。首次打开后再按提示授权。"))
                .fixedSize(horizontal: false, vertical: true)
            if let message {
                Text(message).foregroundStyle(red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("退出") { NSApplication.shared.terminate(nil) }.disabled(busy)
                Spacer()
                if updating || copied {
                    Button("打开已安装版本") { launch() }.disabled(busy)
                }
                if !copied {
                    Button(busy ? "正在安装…" : (updating ? "更新并打开" : "安装并打开")) {
                        install()
                    }
                    .buttonStyle(KeyActionStyle(primary: true))
                    .disabled(busy)
                }
            }
            .buttonStyle(KeyActionStyle())
        }
        .padding(32)
        .frame(width: 500)
        .background(paper)
        .foregroundStyle(ink)
        .preferredColorScheme(.light)
    }

    private func install() {
        busy = true
        message = nil
        let replace = updating
        Task {
            do {
                try await Task.detached {
                    try GameBrickInstall.install(from: GameBrickInstall.source, to: GameBrickInstall.destination, updating: replace)
                }.value
                copied = true
                launch()
            } catch {
                busy = false
                updating = FileManager.default.fileExists(atPath: GameBrickInstall.destination.path)
                if (error as? CocoaError)?.code == .fileWriteNoPermission {
                    message = "请在访达中把应用拖到「应用程序」并按系统提示确认，或拖到个人文件夹下的「应用程序」。"
                } else {
                    message = error.localizedDescription
                }
            }
        }
    }

    private func launch() {
        busy = true
        do {
            try GameBrickInstall.verifyInstalled(afterCopy: copied)
            let helper = Process()
            helper.executableURL = URL(fileURLWithPath: "/bin/sh")
            helper.arguments = ["-c", """
                i=0
                while [ "$i" -lt 100 ]; do
                    if ! kill -0 "$1" 2>/dev/null; then
                        /usr/bin/open "$2" || /usr/bin/open -R "$2"
                        exit
                    fi
                    i=$((i+1))
                    sleep 0.1
                done
                /usr/bin/open -R "$2"
                """, "voicekey-install", String(getpid()), GameBrickInstall.destination.path]
            try helper.run()
            NSApplication.shared.terminate(nil)
        } catch {
            busy = false
            message = error.localizedDescription
            NSWorkspace.shared.activateFileViewerSelecting([GameBrickInstall.destination])
        }
    }
}

private enum DashboardPage {
    case mapping
    case settings
    case setup
}

struct Dashboard: View {
    @ObservedObject var model: Model
    @State private var selectedKey = ""
    @State private var page: DashboardPage = .mapping
    @State private var requestedStep: SetupStep?
    @AppStorage("gamebrick-setup-reviewed-v1") private var reviewed = false
    @State private var editingShortcut: String?
    @State private var choosingIME = false
    @State private var editingName: String?

    var body: some View {
        HStack(spacing: 0) {
            if page == .setup {
                FirstRunGuide(model: model, requested: requestedStep) { completed in
                    requestedStep = nil
                    reviewed = true
                    page = .mapping
                    choosingIME = completed && !model.profile.ready && model.canEditMappings && !model.profile.device.voiceIDs.isEmpty
                }
            } else {
                mainPages
            }
        }
        .background(paper)
        .foregroundStyle(ink)
        .preferredColorScheme(.light)
        .onAppear {
            if !reviewed && (!model.profile.ready || !model.permissionsReady || (!model.isConnected && model.selectedIdentity == nil)) {
                page = .setup
            }
        }
        .onChange(of: page) { _, next in
            // If macOS asks to reopen, continue the guide even after an earlier skip.
            if next == .setup { reviewed = false }
        }
        .onChange(of: model.profile.device.id, initial: true) { _, _ in
            selectedKey = model.profile.device.buttons.first?.id ?? ""
            editingName = nil
            editingShortcut = nil
            choosingIME = false
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)) { _ in
            model.foregroundChanged()
        }
        .onChange(of: model.showPermissionGuide, initial: true) { _, requested in
            if requested {
                page = .setup
                model.showPermissionGuide = false
            }
        }
        .sheet(isPresented: Binding(get: { editingName != nil }, set: { if !$0 { editingName = nil } })) {
            if let id = editingName,
               let index = model.profile.bindings.firstIndex(where: { $0.id == id }) {
                NameEditor(name: $model.profile.bindings[index].name)
            }
        }
        .sheet(isPresented: Binding(get: { editingShortcut != nil }, set: { if !$0 { editingShortcut = nil } })) {
            if let id = editingShortcut,
               let index = model.profile.bindings.firstIndex(where: { $0.id == id }) {
                if model.profile.voiceRole(id) != nil {
                    ShortcutEditor(name: model.profile.bindings[index].name,
                                   shortcut: $model.profile.bindings[index].shortcut,
                                   reserved: model.profile.boundIME == nil ? [] : model.profile.otherVoiceKeys(id))
                } else {
                    ActionEditor(binding: $model.profile.bindings[index])
                }
            }
        }
        .sheet(isPresented: $choosingIME) {
            if let first = model.profile.device.voiceIDs.first {
                InputMethodBinding(model: model, source: model.profile.boundIME ?? .doubao, targetKey: first)
            }
        }
    }

    private var mainPages: some View {
        HStack(spacing: 0) {
            DeviceSidebar(model: model, page: $page)
            Rectangle().fill(hairline).frame(width: 1)
            switch page {
            case .mapping:
                mappingPage
            case .settings:
                SettingsView(model: model, onBack: { page = .mapping }, onSetup: { step in
                    requestedStep = step
                    page = .setup
                })
            case .setup:
                EmptyView()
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
            Text("我的手柄")
                .font(.system(size: 20, weight: .semibold))
            Spacer()
            Text(model.mappingStatus)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(mappingStatusColor)
            Button {
                model.setMappingEnabled(!model.wantsLive)
            } label: {
                Label(model.wantsLive ? "暂停映射" : "启用映射", systemImage: model.wantsLive ? "pause.fill" : "play.fill")
            }
            .buttonStyle(KeyActionStyle(primary: !model.wantsLive))
            .disabled(model.learning != nil || choosingIME || editingShortcut != nil || editingName != nil || (!model.wantsLive && !model.profile.ready))
            .accessibilityLabel(model.wantsLive ? "暂停映射" : "启用映射")
            .accessibilityValue(model.mappingStatus)
        }
        .padding(.bottom, 17)
    }

    private var mappingStatusColor: Color {
        if model.mappingActive { return readyGreen }
        if model.wantsLive { return Color(red: 0.63, green: 0.36, blue: 0.10) }
        return muted
    }

    private var mappingArea: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if !model.profile.device.voiceIDs.isEmpty {
                    Button {
                        choosingIME = true
                    } label: {
                        HStack(spacing: 8) {
                            Text(model.profile.boundIME?.rawValue ?? "选择输入法")
                            Image(systemName: "chevron.down").font(.caption)
                        }
                    }
                    .buttonStyle(KeyActionStyle(primary: model.profile.boundIME == nil))
                    .disabled(model.learning != nil)
                } else if model.wantsLive {
                    Button("暂停并编辑") { model.setMappingEnabled(false) }
                        .buttonStyle(KeyActionStyle(quiet: true))
                }
                Spacer()
            }
            if model.profile.voiceConflict {
                Label("两个语音按键用了同一快捷键，请分别设置长按和点按。", systemImage: "exclamationmark.circle").foregroundStyle(red)
            } else if !model.actionError.isEmpty {
                Label(model.actionError, systemImage: "exclamationmark.circle").foregroundStyle(red)
            } else if !model.voiceHint.isEmpty {
                Label(model.voiceHint, systemImage: "text.cursor").foregroundStyle(muted)
            }
            MappingCanvas(
                layout: model.profile.device.layout,
                voiceIDs: model.profile.device.voiceIDs,
                bindings: model.profile.bindings,
                pressed: model.pressed,
                selectedKey: $selectedKey,
                editable: model.canEditMappings,
                onSimulate: { id, down in model.simulate(id, down: down) },
                onEditName: { editingName = $0 },
                onEditShortcut: { editingShortcut = $0 },
                onClearShortcut: { id in
                    guard let index = model.profile.bindings.firstIndex(where: { $0.id == id }) else { return }
                    model.profile.bindings[index].clearAssignment()
                }
            )
            .frame(height: 370)
            if !model.permissionsReady {
                HStack(spacing: 10) {
                    Label(model.inputMonitoring ? "开启辅助功能以发送快捷键" : "开启输入监控以识别手柄", systemImage: "lock")
                    Button("继续授权") { page = .setup }
                        .buttonStyle(KeyActionStyle(primary: true))
                }
            } else if model.isConnected && model.wantsLive && model.mode != .live && model.status.hasPrefix("未能") {
                HStack(spacing: 10) {
                    Label("映射未能启动", systemImage: "exclamationmark.triangle")
                        .help(model.status)
                    Button("重试") { model.setMappingEnabled(true) }
                        .buttonStyle(KeyActionStyle())
                }
            } else if !model.isConnected {
                Button("连接手柄") { page = .setup }
                    .buttonStyle(KeyActionStyle())
            } else if !model.profile.ready && model.profile.device.voiceIDs.isEmpty {
                Label("点「设置动作」自定义按键", systemImage: "keyboard")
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
            Text("Voice Key")
                .font(.system(size: 20, weight: .semibold))
                .padding(.horizontal, 18)
                .padding(.vertical, 22)
            Rectangle().fill(hairline).frame(height: 1)
            HStack {
                Text("设备").font(.system(size: 13, weight: .semibold))
                Spacer()
                Button { model.refresh() } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help("刷新设备")
                .accessibilityLabel("刷新设备")
            }
                .padding(.horizontal, 18)
                .padding(.top, 17)
                .padding(.bottom, 8)

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(model.supportedDevices) { device in
                        deviceRow(
                            title: device.definition?.title ?? device.name,
                            subtitle: "\(device.name) · \(device.transport)",
                            connected: model.isConnected && model.deviceID == device.id,
                            selected: page == .mapping && isSelected(device)
                        ) {
                            model.selectDevice(device.id)
                            page = .mapping
                        }
                    }
                    if let identity = model.selectedIdentity,
                       !model.supportedDevices.contains(where: { identity.matches($0.identity) }) {
                        deviceRow(
                            title: model.profile.device.title,
                            subtitle: "\(identity.name) · \(identity.transport)",
                            connected: false,
                            selected: page == .mapping
                        ) { page = .mapping }
                    }
                    if model.supportedDevices.isEmpty && model.selectedIdentity == nil {
                        deviceRow(
                            title: model.profile.device.title,
                            subtitle: model.inputMonitoring ? "等待蓝牙连接" : "等待输入监控授权",
                            connected: false,
                            selected: page == .mapping
                        ) { page = .mapping }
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
                    .fill(connected ? readyGreen : ink.opacity(0.24))
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    if model.supportedDevices.count > 1 {
                        Text(subtitle).font(.system(size: 12)).foregroundStyle(muted).lineLimit(1)
                    }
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
        .accessibilityValue(connected ? "已连接" : "未连接")
    }
}

private struct MappingCanvas: View {
    let layout: DeviceDefinition.Layout
    let voiceIDs: [String]
    let bindings: [KeyMapping]
    let pressed: Set<HIDKey>
    @Binding var selectedKey: String
    let editable: Bool
    let onSimulate: (String, Bool) -> Void
    let onEditName: (String) -> Void
    let onEditShortcut: (String) -> Void
    let onClearShortcut: (String) -> Void

    private func row(_ binding: KeyMapping) -> some View {
        MappingRow(
            binding: binding,
            voice: voiceIDs.contains(binding.id),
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
    }

    var body: some View {
        switch layout {
        case .list:
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(bindings) { binding in row(binding) }
                }
            }
        case .gameBrick:
            gameBrickCanvas
        }
    }

    private var gameBrickCanvas: some View {
        GeometryReader { proxy in
            let layout = MappingLayout(width: proxy.size.width)
            ZStack(alignment: .topLeading) {
                ControllerDiagram(
                    bindings: bindings,
                    pressed: pressed,
                    selectedKey: $selectedKey,
                    onSimulate: onSimulate
                )
                .frame(width: layout.modelWidth, height: layout.modelHeight)
                .position(x: proxy.size.width / 2, y: layout.modelCenterY)
                .zIndex(1)

                ForEach(bindings) { binding in
                    row(binding)
                        .frame(width: layout.cardWidth)
                        .position(layout.position(for: binding.id))
                        .zIndex(2)
                }
            }
            .overlay {
                MappingLines(layout: layout, bindings: bindings, pressed: pressed, selectedKey: selectedKey)
                    .allowsHitTesting(false)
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
            CGPoint(x: cardWidth / 2, y: leftCardY(2))
        case "→":
            CGPoint(x: cardWidth / 2, y: leftCardY(3))
        case "↓":
            CGPoint(x: cardWidth / 2, y: leftCardY(1))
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
    let layout: MappingLayout
    let bindings: [KeyMapping]
    let pressed: Set<HIDKey>
    let selectedKey: String

    var body: some View {
        Canvas { context, _ in
            for binding in bindings {
                let row = layout.position(for: binding.id)
                let isAction = binding.id == "A" || binding.id == "B"
                let side: CGFloat = isAction ? 1 : -1
                // Keep direction lines in row order so they never cross the D-pad.
                let portX = isAction
                    ? layout.width / 2 + 90
                    : (layout.width - layout.modelWidth) / 2 - 3
                let rowX = row.x - side * (layout.cardWidth / 2 + 5)
                let portY = isAction ? row.y : layout.controlsCenterY + (row.y - layout.controlsCenterY) * 0.74
                let start = CGPoint(x: portX, y: portY)
                let end = CGPoint(x: rowX, y: row.y)
                let bend = (end.x - start.x) / 2
                let active = pressed.contains(binding.hid)
                let selected = selectedKey == binding.id
                let color = active ? red : (selected ? red.opacity(0.68) : muted.opacity(0.78))

                var path = Path()
                path.move(to: start)
                path.addCurve(
                    to: end,
                    control1: CGPoint(x: start.x + bend, y: start.y),
                    control2: CGPoint(x: end.x - bend, y: end.y)
                )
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

private struct MappingEditStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.65 : 1)
    }
}

private struct MappingRow: View {
    let binding: KeyMapping
    let voice: Bool
    private var prompt: String { voice ? "录制" : "设置动作" }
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
                    Text(binding.name == "语音键 A" ? "按住说话" : (binding.name == "语音键 B" ? "点按启停" : binding.name))
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                    if editable {
                        Image(systemName: "pencil")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(muted.opacity(0.7))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(MappingEditStyle())
            .disabled(!editable)
            .help(editable ? "修改按键名称" : "先暂停映射再编辑")

            Button(action: onEditShortcut) {
                Text(binding.title ?? (editable ? prompt : "未设置"))
                    .minimumScaleFactor(0.78)
                    .font(.system(size: 12, weight: binding.assigned ? .semibold : .medium))
                    .foregroundStyle(binding.assigned ? ink : muted)
                    .lineLimit(1)
                    .frame(width: 102, height: 28)
                    .background(Color.white.opacity(0.62), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(hairline))
            }
            .buttonStyle(MappingEditStyle())
            .disabled(!editable)
            .help(editable ? (voice ? "录制快捷键" : "选择 AI 助手、网页、应用、快捷指令或快捷键") : "先暂停映射再修改")
            .accessibilityLabel("\(binding.name)，\(binding.title ?? prompt)")
            .contextMenu {
                if binding.assigned && editable {
                    Button(voice ? "清除快捷键" : "清除动作", role: .destructive, action: onClear)
                }
            }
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
    }
}

private struct ControllerDiagram: View {
    let bindings: [KeyMapping]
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
            Text(id)
                .font(.system(size: 12, weight: .heavy, design: .monospaced))
                .foregroundStyle(Color(red: 0.92, green: 0.37, blue: 0.29))
        }
        .accessibilityLabel("\(id) 键")
        .accessibilityAddTraits(.isButton)
    }

    private func isPressed(_ id: String) -> Bool {
        guard let binding = bindings.first(where: { $0.id == id }) else { return false }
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
            Text("按键名称").font(.system(size: 18, weight: .semibold))
            TextField("名称", text: $draft)
            HStack {
                Button("取消") { dismiss() }.buttonStyle(KeyActionStyle(quiet: true))
                Spacer()
                Button("保存") {
                    name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    dismiss()
                }
                .buttonStyle(KeyActionStyle(primary: true))
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .background(paper)
        .foregroundStyle(ink)
        .preferredColorScheme(.light)
        .frame(width: 360)
        .onAppear { draft = name }
    }
}

private let readyGreen = Color(red: 0.14, green: 0.42, blue: 0.27)

private struct KeyActionStyle: ButtonStyle {
    var primary = false
    var quiet = false
    @Environment(\.isEnabled) private var enabled

    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .padding(.horizontal, 13)
            .frame(minHeight: 34)
            .foregroundStyle(primary ? .white : ink)
            .background(primary ? red : (quiet ? .clear : Color.white.opacity(hovered ? 1 : 0.76)), in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(primary || quiet ? .clear : (hovered ? red.opacity(0.5) : hairline)))
            .shadow(color: (primary ? red : ink).opacity(enabled && !quiet ? 0.10 : 0), radius: 3, y: 2)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.12), value: hovered)
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
            .contentShape(Rectangle())
    }
}

private struct FirstRunGuide: View {
    @ObservedObject var model: Model
    var requested: SetupStep? = nil
    let finish: (Bool) -> Void
    @State private var attempted: SetupStep?
    @State private var couldNotOpen = false

    private var step: SetupStep {
        if requested == .accessibility && !model.accessibility { return .accessibility }
        return model.setupStep
    }

    private func openPermission() {
        let permission = step
        guard permission == .input || permission == .accessibility else { return }
        let retry = attempted == permission
        attempted = permission
        couldNotOpen = !model.requestPermission(permission, retry: retry)
    }
    private var title: String {
        switch step {
        case .input: "开启输入监控"
        case .accessibility: "开启辅助功能"
        case .pairing: "连接 \(model.profile.device.title)"
        case .complete: "手柄已连接"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text("开始使用 Voice Key").font(.system(size: 20, weight: .semibold))
                Spacer()
                if step != .complete {
                    Button("稍后设置") { finish(false) }.buttonStyle(KeyActionStyle())
                }
            }
            Rectangle().fill(hairline).frame(height: 1)
            HStack(spacing: 12) {
                milestone(.input, "允许访问")
                Rectangle().fill(hairline).frame(height: 1)
                milestone(.pairing, "连接手柄")
                Rectangle().fill(hairline).frame(height: 1)
                milestone(.complete, model.profile.ready ? "开始使用" : "选择输入法")
            }
            .frame(width: 408, alignment: .leading)
            VStack(alignment: .leading, spacing: 16) {
                Text(title).font(.system(size: 20, weight: .semibold))
                switch step {
                case .input, .accessibility:
                    let input = step == .input
                    Text(input ? "输入监控让 Voice Key 识别手柄按下和松开。语音由输入法处理，无需授权 Voice Key 使用麦克风。"
                               : "辅助功能让 Voice Key 把手柄按键转换成你设置的快捷键，发送给当前应用。")
                    Text("在「\(input ? "输入监控" : "辅助功能")」中开启「\(GameBrickInstall.appName)」，再回到这里。")
                    Button(attempted == step ? "打开系统设置" : (input ? "开启输入监控" : "开启辅助功能"), action: openPermission)
                    .buttonStyle(KeyActionStyle(primary: true))
                    if attempted == step {
                        Text("如果系统提示退出并重新打开，请按提示操作。重新打开后会继续设置。")
                            .foregroundStyle(muted)
                        if couldNotOpen {
                            Text("打开「系统设置 → 隐私与安全性」，选择「\(input ? "输入监控" : "辅助功能")」。").foregroundStyle(red)
                        }
                        DisclosureGroup("找不到应用或未生效？") {
                            Text("将下方图标拖入权限列表，或点「在访达中显示」后用「＋」添加。")
                            HStack(spacing: 12) {
                                Label {
                                    Text(GameBrickInstall.appName)
                                } icon: {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath))
                                        .resizable().frame(width: 28, height: 28)
                                }
                                .padding(8)
                                .background(paper, in: RoundedRectangle(cornerRadius: 6))
                                .onDrag { NSItemProvider(object: Bundle.main.bundleURL as NSURL) }
                                Button("在访达中显示") {
                                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                                }
                                Spacer()
                                Button("重新检查") { model.refreshPermissions() }
                                Button("重启应用") { model.restart() }.disabled(model.restarting)
                            }
                            .buttonStyle(KeyActionStyle())
                        }
                    }
                case .pairing:
                    ForEach(model.profile.device.pairingSteps, id: \.self) { step in
                        Text(step)
                    }
                    Button("打开蓝牙设置") {
                        attempted = step
                        couldNotOpen = !model.openBluetoothSettings()
                    }
                    .buttonStyle(KeyActionStyle(primary: true))
                    if attempted == step {
                        if couldNotOpen { Text("请打开「系统设置 → 蓝牙」，然后点「重新检测手柄」。").foregroundStyle(red) }
                        if let hint = model.profile.device.pairingHint { Text(hint) }
                        Button("重新检测手柄") { model.refresh() }.buttonStyle(KeyActionStyle())
                    }
                case .complete:
                    ProgressView().controlSize(.small)
                }
            }
            .font(.system(size: 14))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
            .background(Color.white.opacity(0.52), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(hairline))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 22)
        .onChange(of: step, initial: true) { _, next in
            if next == .complete {
                finish(true)
                return
            }
            if requested == next && attempted == nil {
                openPermission()
                return
            }
            attempted = nil
            couldNotOpen = false
        }
    }

    private func milestone(_ item: SetupStep, _ name: String) -> some View {
        let done: Bool
        switch item {
        case .input: done = model.permissionsReady
        case .accessibility: done = model.accessibility
        case .pairing: done = model.isConnected
        case .complete: done = model.profile.ready
        }
        let active = step == item || (item == .input && step == .accessibility)
        let number = item == .input ? 1 : item == .pairing ? 2 : 3
        return HStack(spacing: 8) {
            Image(systemName: done ? "checkmark.circle.fill" : "\(number).circle")
                .foregroundStyle(done ? readyGreen : (active ? red : muted))
                .accessibilityHidden(true)
            Text(name).font(.system(size: 13, weight: .medium))
        }
        .fixedSize()
        .accessibilityValue(done ? "已完成" : (active ? "当前步骤" : "待完成"))
    }
}

private struct SettingsView: View {
    @ObservedObject var model: Model
    let onBack: () -> Void
    let onSetup: (SetupStep) -> Void
    @State private var calibrating = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("设置").font(.system(size: 20, weight: .semibold))
                Spacer()
                Button(action: onBack) {
                    Label("返回映射", systemImage: "chevron.left")
                }
                .buttonStyle(KeyActionStyle())
            }
            .padding(.bottom, 17)
            Rectangle().fill(hairline).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("系统权限").font(.system(size: 15, weight: .semibold))
                    VStack(spacing: 0) {
                        permission(.input, "输入监控", icon: "keyboard", reason: "识别手柄按键",
                                   granted: model.inputMonitoring)
                        Rectangle().fill(hairline).frame(height: 1).padding(.leading, 56)
                        permission(.accessibility, "辅助功能", icon: "accessibility", reason: "发送快捷键",
                                   granted: model.accessibility)
                    }
                    .background(Color.white.opacity(0.52), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(hairline))
                    if !model.isConnected && model.permissionsReady {
                        Button("连接手柄") { onSetup(.pairing) }
                            .buttonStyle(KeyActionStyle())
                    }
                    if !model.permissionsReady {
                        DisclosureGroup("已开启但未生效？") {
                            HStack(spacing: 10) {
                                Button("重新检查") { model.refreshPermissions() }
                                Button("重启应用") { model.restart() }.disabled(model.restarting)
                                Spacer()
                            }
                            .buttonStyle(KeyActionStyle())
                            .padding(.top, 10)
                        }
                    }
                    if model.isConnected && !model.wantsLive {
                        calibration
                    }
                }
                .padding(.vertical, 22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 22)
        .onAppear { model.refreshPermissions() }
        .onDisappear { model.cancelLearning() }
    }

    private func permission(_ step: SetupStep, _ title: String, icon: String, reason: String, granted: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .medium))
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 14, weight: .medium))
                if !granted { Text(reason).font(.system(size: 12)).foregroundStyle(muted) }
            }
            Spacer()
            if granted {
                Label("已开启", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(readyGreen)
            } else {
                Button("去开启") { onSetup(step) }
                    .buttonStyle(KeyActionStyle(primary: true))
                    .accessibilityLabel("开启" + title)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 64)
    }

    private var calibration: some View {
        DisclosureGroup("按键校准", isExpanded: $calibrating) {
            VStack(spacing: 0) {
                ForEach(model.profile.bindings) { binding in
                    Rectangle().fill(hairline).frame(height: 1)
                    HStack(spacing: 12) {
                        Text(binding.id).font(.system(size: 13, weight: .semibold, design: .monospaced)).frame(width: 24)
                        Text(binding.name).lineLimit(1)
                        Spacer()
                        if model.learning == binding.id {
                            Text("请按下并松开手柄上的 \(binding.id) 键")
                            Button("取消") { model.cancelLearning() }
                        } else {
                            Button("校准") { model.learn(binding.id) }.disabled(model.learning != nil)
                        }
                    }
                    .frame(height: 46)
                    .buttonStyle(KeyActionStyle())
                }
            }
            .padding(.top, 10)
        }
        .onChange(of: calibrating) { _, expanded in
            if !expanded { model.cancelLearning() }
        }
        .onDisappear { model.cancelLearning() }
        .padding(16)
        .background(Color.white.opacity(0.52), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(hairline))
    }
}

struct InputMethodBinding: View {
    @ObservedObject var model: Model
    @Environment(\.dismiss) private var dismiss
    @State var source: BoundIME
    @State private var problem: String?
    @State private var recorded: Shortcut?
    let targetKey: String

    private var wechatConflict: Bool {
        guard let recorded else { return false }
        return model.profile.otherVoiceKeys(targetKey).contains(recorded)
    }

    private var startOnConfirm: Bool {
        !model.profile.ready && model.permissionsReady && model.isConnected
    }

    private func confirmDoubao() {
        let snapshot = DoubaoShortcuts.read()
        let device = model.profile.device
        let keys = device.voiceMappings(snapshot)
        if let missing = device.voiceIDs.first(where: { keys[$0]?.valid != true }) {
            let mode = model.profile.voiceRole(missing) == .longPress ? "按住说话" : "点按启停"
            problem = snapshot.isDisabled(model.profile.voiceRole(missing))
                ? "请先在豆包中开启「\(mode)」，再点确认。"
                : "未读到「\(mode)」快捷键，请在豆包中设置后再试。"
            return
        }
        guard Set(keys.values).count == keys.count else {
            problem = "请在豆包中为按住说话和点按启停设置不同快捷键。"
            return
        }
        apply(keys)
    }

    private func apply(_ keys: [String: Shortcut]) {
        let resume = model.wantsLive
        if model.wantsLive { model.setMappingEnabled(false) }
        guard model.canEditMappings else {
            problem = "请结束校准后重试。"
            return
        }
        model.applyVoiceShortcuts(keys, using: source, enable: startOnConfirm)
        guard model.profile.boundIME == source, keys.allSatisfy({ current($0.key) == $0.value }) else {
            problem = "绑定失败，请检查快捷键后重试。"
            return
        }
        if resume && !model.wantsLive { model.setMappingEnabled(true) }
        dismiss()
    }

    private func current(_ id: String) -> Shortcut? {
        model.profile.bindings.first { $0.id == id }?.shortcut
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("选择输入法").font(.title3.bold())
            HStack(spacing: 12) {
                ForEach(BoundIME.allCases, id: \.self) { method in
                    Button {
                        source = method
                        problem = nil
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Image(systemName: method == .doubao ? "waveform" : "message.fill")
                                Spacer()
                                Image(systemName: source == method ? "checkmark.circle.fill" : "circle")
                            }.foregroundStyle(source == method ? red : muted)
                            Text(method.rawValue).font(.headline)
                            Text(method == .doubao ? "读取语音快捷键" : "手动录制快捷键")
                                .font(.caption).foregroundStyle(muted)
                        }
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        .background(source == method ? red.opacity(0.06) : Color.white.opacity(0.8),
                                    in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(source == method ? red : hairline))
                    }.buttonStyle(.plain)
                    .accessibilityAddTraits(source == method ? .isSelected : [])
                }
            }
            if source == .wechat {
                HStack {
                    Text("微信语音快捷键")
                    Spacer()
                    Menu(recorded?.title ?? "请按下快捷键") {
                        ForEach([63, 61, 54, 62, 60] as [UInt16], id: \.self) { key in
                            if let flags = Shortcut.modifierFlag(for: key) {
                                let value = Shortcut(key: key, flags: flags)
                                Button(value.title) { recorded = value }
                            }
                        }
                    }.frame(width: 190)
                }
                .modifier(ShortcutCapture(candidate: $recorded))
                if wechatConflict {
                    Text("另一颗语音键已使用这个快捷键，请换一个。").foregroundStyle(red)
                }
            }
            if let problem {
                Text(problem).foregroundStyle(red)
            }
            HStack {
                Button("取消") { dismiss() }.buttonStyle(KeyActionStyle())
                if model.profile.boundIME != nil {
                    Button("解除绑定") {
                        if model.wantsLive { model.setMappingEnabled(false) }
                        guard model.canEditMappings else { return }
                        model.profile.inputMethod = nil
                        dismiss()
                    }.buttonStyle(KeyActionStyle())
                    .help("保留当前快捷键")
                }
                Spacer()
                Button("确认") {
                    switch source {
                    case .doubao: confirmDoubao()
                    case .wechat:
                        if let recorded { apply([targetKey: recorded]) }
                    }
                }.buttonStyle(KeyActionStyle(primary: true))
                .disabled(source == .wechat && (recorded == nil || wechatConflict))
            }
        }
        .padding(24)
        .frame(width: 500)
        .background(paper)
        .foregroundStyle(ink)
        .preferredColorScheme(.light)
    }
}

// Capture only while the configuration sheet is open and this app has focus.
struct ShortcutEditor: View {
    let name: String
    @SwiftUI.Binding var shortcut: Shortcut?
    var reserved: Set<Shortcut> = []
    @Environment(\.dismiss) private var dismiss
    @State private var candidate: Shortcut?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("为「\(name)」录制快捷键").font(.system(size: 18, weight: .semibold))
            Text("按下组合键，或单独按下并松开一个修饰键。")
                .fixedSize(horizontal: false, vertical: true)
            Text(candidate?.title ?? "等待按键…")
                .font(.system(size: 28, weight: .semibold, design: .rounded))
                .frame(maxWidth: .infinity, minHeight: 85)
                .background(Color.white.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            if let candidate, reserved.contains(candidate) {
                Text("另一颗语音键已使用这个快捷键，请换一个。").foregroundStyle(red)
            }
            HStack {
                if shortcut != nil {
                    Button("清除快捷键") {
                        shortcut = nil
                        dismiss()
                    }
                    .buttonStyle(KeyActionStyle())
                }
                Spacer()
                Button("取消") { dismiss() }.buttonStyle(KeyActionStyle(quiet: true))
                Button("保存") {
                    shortcut = candidate
                    dismiss()
                }
                .buttonStyle(KeyActionStyle(primary: true))
                .disabled(candidate == nil || candidate.map(reserved.contains) == true)
            }
        }
        .padding(24)
        .background(paper)
        .foregroundStyle(ink)
        .preferredColorScheme(.light)
        .frame(width: 440)
        .onAppear { candidate = shortcut }
        .modifier(ShortcutCapture(candidate: $candidate))
    }
}

private struct ShortcutCapture: ViewModifier {
    @SwiftUI.Binding var candidate: Shortcut?
    @State private var monitor: Any?
    @State private var modifierCandidate: Shortcut?

    func body(content: Content) -> some View {
        content.onAppear {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { event in
                guard NSApp.isActive, let window = NSApp.keyWindow,
                      event.window == nil || event.window === window else { return event }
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
                } else if event.type == .keyDown, !event.isARepeat {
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

private struct ActionEditor: View {
    private enum Tab: String, CaseIterable {
        case assistant = "AI 助手", web = "网页", app = "应用", workflow = "快捷指令", keyboard = "快捷键"
    }

    @Binding var binding: KeyMapping
    @Environment(\.dismiss) private var dismiss
    @State private var tab: Tab = .assistant
    @State private var assistant: ButtonAction.Assistant = .dot
    @State private var address = ""
    @State private var appPath = ""
    @State private var workflow = ""
    @State private var chord: Shortcut?

    init(binding: Binding<KeyMapping>) {
        _binding = binding
        let key = binding.wrappedValue
        if let action = key.action {
            switch action.type {
            case .openURL:
                if let preset = action.assistant {
                    _assistant = State(initialValue: preset)
                } else {
                    _tab = State(initialValue: .web)
                    _address = State(initialValue: action.target)
                }
            case .openApp:
                _tab = State(initialValue: .app)
                _appPath = State(initialValue: action.target)
            case .runShortcut:
                _tab = State(initialValue: .workflow)
                _workflow = State(initialValue: action.target)
            }
        } else if let shortcut = key.shortcut {
            _tab = State(initialValue: .keyboard)
            _chord = State(initialValue: shortcut)
        }
    }

    private var action: ButtonAction? {
        switch tab {
        case .assistant: return assistant.action
        case .web: return ButtonAction(type: .openURL, target: address.trimmingCharacters(in: .whitespacesAndNewlines))
        case .app: return ButtonAction(type: .openApp, target: appPath)
        case .workflow: return ButtonAction(type: .runShortcut, target: workflow.trimmingCharacters(in: .whitespacesAndNewlines))
        case .keyboard: return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("\(binding.id)  ·  \(binding.name)").font(.system(size: 18, weight: .semibold)).lineLimit(1)
            Picker("动作类型", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()

            VStack(alignment: .leading, spacing: 10) {
                fields
            }
            .frame(maxWidth: .infinity, minHeight: 106, alignment: .leading)
            HStack {
                if binding.assigned {
                    Button("清除动作") {
                        binding.clearAssignment()
                        dismiss()
                    }.buttonStyle(KeyActionStyle())
                }
                Spacer()
                Button("取消") { dismiss() }.buttonStyle(KeyActionStyle(quiet: true))
                Button("保存") {
                    var updated = binding
                    updated.action = action
                    updated.shortcut = tab == .keyboard ? chord : nil
                    binding = updated
                    dismiss()
                }
                .buttonStyle(KeyActionStyle(primary: true))
                .disabled(tab == .keyboard ? chord?.valid != true : action?.valid != true)
            }
        }
        .padding(24)
        .frame(width: 510)
        .background(paper)
        .foregroundStyle(ink)
        .preferredColorScheme(.light)
    }

    @ViewBuilder private var fields: some View {
        switch tab {
        case .assistant:
            Picker("打开", selection: $assistant) {
                ForEach(ButtonAction.Assistant.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Text(verbatim: assistant.action.target).foregroundStyle(muted)
            Text(assistant == .dot ? "进入 Dot 后，点电话按钮开始通话。首次使用可能需要登录或设置 Dot。" : "使用默认浏览器打开。登录后，点输入框即可使用语音键。")
                .fixedSize(horizontal: false, vertical: true)
        case .web:
            TextField("https://example.com", text: $address)
            Text("粘贴助手或对话的 HTTPS 地址，不能包含账号密码。")
                .foregroundStyle(!address.isEmpty && action?.valid != true ? red : muted)
        case .app:
            Button("选择应用…") {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.applicationBundle]
                panel.directoryURL = URL(fileURLWithPath: "/Applications")
                panel.canChooseDirectories = false
                panel.allowsMultipleSelection = false
                if panel.runModal() == .OK, let url = panel.url { appPath = url.path }
            }.buttonStyle(KeyActionStyle())
            Text(appPath.isEmpty ? "按下手柄按键时，打开或切换到所选应用。" : appPath)
                .lineLimit(2).truncationMode(.middle).foregroundStyle(muted)
        case .workflow:
            TextField("快捷指令的完整名称或标识符", text: $workflow)
            Text("按下即运行。请先在「快捷指令」中检查内容和权限，只绑定你信任的指令。")
                .foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            if !workflow.isEmpty && action?.valid != true {
                Text("请输入有效名称，不能以 - 开头。").foregroundStyle(red)
            }
        case .keyboard:
            Text("按下组合键，或单独按下并松开一个修饰键。")
            Text(chord?.title ?? "等待按键…")
                .font(.system(size: 24, weight: .semibold, design: .rounded))
                .frame(maxWidth: .infinity, minHeight: 60)
                .background(Color.white.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                .modifier(ShortcutCapture(candidate: $chord))
        }
    }
}
