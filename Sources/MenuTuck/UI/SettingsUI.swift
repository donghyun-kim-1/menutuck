import AppKit
import MenuTuckCore
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private weak var controller: AppController?
    private var window: NSWindow?

    init(controller: AppController) {
        self.controller = controller
    }

    var isVisible: Bool { window?.isVisible == true }
    var isKeyWindow: Bool { window?.isKeyWindow == true }

    func show() {
        guard let controller else { return }
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView(model: controller.model, controller: controller))
            let window = NSWindow(contentViewController: hosting)
            window.title = "MenuTuck 설정"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        controller?.setHotKeyRecording(false)
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    let controller: AppController

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $model.settingsTab) {
                GeneralSettingsView(model: model, controller: controller)
                    .tabItem { Label("일반", systemImage: "gearshape") }
                    .tag(SettingsTab.general)
                ItemsSettingsView(model: model, controller: controller)
                    .tabItem { Label("항목", systemImage: "menubar.rectangle") }
                    .tag(SettingsTab.items)
                PermissionsSettingsView(model: model, controller: controller)
                    .tabItem { Label("권한", systemImage: "lock.shield") }
                    .tag(SettingsTab.permissions)
                AboutView(controller: controller)
                    .tabItem { Label("정보", systemImage: "info.circle") }
                    .tag(SettingsTab.about)
            }
            if let message = model.statusMessage {
                HStack {
                    Image(systemName: "info.circle")
                    Text(message).lineLimit(2)
                    Spacer()
                    Button { model.statusMessage = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless)
                }
                .font(.callout)
                .padding(10)
                .background(.quaternary)
            }
        }
        .frame(width: 700, height: 560)
    }
}

// MARK: - General

struct GeneralSettingsView: View {
    @ObservedObject var model: AppModel
    let controller: AppController

    private static let delayChoices: [(TimeInterval, String)] = [
        (0, "끄기"), (5, "5초"), (10, "10초"), (20, "20초"), (30, "30초"), (60, "1분"),
    ]

    private func binding<T>(_ keyPath: WritableKeyPath<MenuTuckSettings, T>) -> Binding<T> {
        Binding(
            get: { model.settings[keyPath: keyPath] },
            set: { value in controller.updateSettings { $0[keyPath: keyPath] = value } }
        )
    }

    var body: some View {
        Form {
            Section("동작") {
                Toggle("로그인 시 자동 실행", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { controller.setLaunchAtLogin($0) }
                ))
                .disabled(!LoginItem.isAvailable)
                Picker("자동으로 다시 숨기기", selection: binding(\.autoHideDelay)) {
                    ForEach(Self.delayChoices, id: \.0) { Text($0.1).tag($0.0) }
                }
                Toggle("토글 버튼 클릭 시 플로팅 바 열기", isOn: binding(\.toggleOpensFloatingBar))
                Toggle("‘항상 숨김’ 영역 사용", isOn: binding(\.alwaysHiddenSectionEnabled))
                Toggle("플로팅 바에 ‘항상 숨김’ 항목도 표시", isOn: binding(\.floatingBarIncludesAlwaysHidden))
                    .disabled(!model.settings.alwaysHiddenSectionEnabled)
                Toggle("항목 이미지 캡처 (화면 기록 권한 필요)", isOn: binding(\.captureItemImages))
                Toggle("메뉴 막대 빈 곳을 클릭하면 보기/숨기기", isOn: binding(\.emptyMenuBarClickToggles))
                if model.hidingBackend == .assessmentMode {
                    Toggle(isOn: binding(\.clockOpensNotificationCenter)) {
                        Text("시계를 클릭하면 알림 센터 열기")
                        Text("macOS 27은 항목을 숨기는 동안 시계와 오른쪽 위 모서리 클릭을 막습니다. 켜 두면 MenuTuck이 클릭을 대신 전달합니다. 화면 기록 권한이 없으면 그 순간 숨긴 항목이 잠깐 보일 수 있습니다.")
                    }
                }
                if model.hidingBackend == .assessmentMode, !AppLocation.isInApplicationsFolder {
                    Label("MenuTuck이 /Applications 밖에서 실행 중입니다. macOS 27은 이 경우 항목을 숨기는 동안 MenuTuck 토글(‹)도 함께 숨깁니다. /Applications로 옮겨 다시 실행하세요. 그때까지는 메뉴 막대 빈 곳 클릭이나 단축키로 펼치고, 펼치면 ‘항상 숨김’ 항목도 함께 보입니다.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            Section("단축키") {
                HotKeyRecorder(title: "숨긴 항목 보기/숨기기", combo: binding(\.toggleHotKey),
                               onRecordingChange: controller.setHotKeyRecording)
                HotKeyRecorder(title: "플로팅 바 열기", combo: binding(\.floatingBarHotKey),
                               onRecordingChange: controller.setHotKeyRecording)
            }
            Section("배치") {
                Text("⌘를 누른 채 메뉴 막대 항목을 끌어서 구분자 왼쪽에 놓으면 숨겨집니다. ‘|’ 왼쪽은 숨김, ‘‖’ 왼쪽은 항상 숨김입니다. 토글(‹)은 숨김 구분자 오른쪽에 있어야 합니다.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("구분자 위치 초기화 후 재시작") { controller.resetControlItemPositions() }
                    Button("이미지 캐시 비우기") { controller.clearImageCache() }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Click, then press the new shortcut. Esc cancels; the ✕ button clears.
struct HotKeyRecorder: View {
    let title: String
    @Binding var combo: KeyCombo?
    let onRecordingChange: (Bool) -> Void

    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                Button(isRecording ? "새 단축키를 누르세요…" : (combo?.displayString ?? "없음")) {
                    isRecording ? stop() : start()
                }
                .frame(minWidth: 140)
                if combo != nil && !isRecording {
                    Button { combo = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless)
                        .help("단축키 지우기")
                }
            }
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        isRecording = true
        onRecordingChange(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let modifiers = KeyCombo.Modifiers(eventModifierFlags: event.modifierFlags.rawValue)
            if event.keyCode == 0x35, modifiers.isEmpty {  // Esc
                stop()
                return nil
            }
            let candidate = KeyCombo(keyCode: event.keyCode, modifiers: modifiers)
            if candidate.isValidGlobalShortcut {
                combo = candidate
                stop()
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if isRecording {
            isRecording = false
            onRecordingChange(false)
        }
    }
}

// MARK: - Items

/// The arrangement editor: the sections side by side in menu bar order (always hidden ‖ hidden |
/// shown). Drag an item onto another section, or use its ⋯ menu (keyboard and VoiceOver). Moves
/// replay a ⌘-drag in the menu bar one at a time and report where the item really landed.
struct ItemsSettingsView: View {
    @ObservedObject var model: AppModel
    let controller: AppController

    @State private var dropTarget: MenuBarSection?

    /// Left to right, as in the menu bar.
    private var sections: [MenuBarSection] {
        model.settings.alwaysHiddenSectionEnabled ? [.alwaysHidden, .hidden, .visible] : [.hidden, .visible]
    }

    private var splits: [SplitApps.Split] {
        model.hidingBackend == .assessmentMode ? controller.splitApps() : []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("메뉴 막대 배치").font(.headline)
                Text("항목 \(model.items.count)개").foregroundStyle(.secondary)
                if model.isScanning { ProgressView().controlSize(.small) }
                Spacer()
                Button("다시 검색") { Task { await controller.rescan() } }
            }
            Text("항목을 다른 영역으로 끌어 놓거나 ⋯ 메뉴로 옮기세요. 왼쪽부터 메뉴 막대와 같은 순서입니다. 숨기기 방식: \(model.hidingBackend.displayName)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            notices
            HStack(alignment: .top, spacing: 8) {
                ForEach(sections, id: \.self) { section in
                    SectionColumn(
                        section: section, items: model.items(in: section), model: model,
                        splitBundles: Set(splits.map(\.bundleID)),
                        moveTargets: { item in sections.filter { $0 != item.section } },
                        isDropTarget: dropTarget == section,
                        onTargeted: { targeted in
                            if targeted { dropTarget = section } else if dropTarget == section { dropTarget = nil }
                        },
                        onDrop: { ids in drop(ids, on: section) },
                        onMove: { item, target in controller.requestMove(item, to: target) },
                        onActivate: { item in Task { await controller.activate(item) } }
                    )
                }
            }
            .frame(maxHeight: .infinity)
            if !model.settings.alwaysHiddenSectionEnabled {
                Label("‘항상 숨김’ 영역은 꺼져 있습니다. 일반 탭에서 켤 수 있습니다.", systemImage: "eye.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text("이동은 메뉴 막대에서 ⌘+드래그를 대신 수행합니다. 그동안 메뉴 막대가 잠시 모두 펼쳐지고 포인터가 움직입니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
    }

    @ViewBuilder
    private var notices: some View {
        if let feedback = model.moveFeedback {
            FeedbackBanner(outcome: feedback.outcome) { model.moveFeedback = nil }
        }
        // A notch hiding the always-hidden divider is expected and handled: no warning.
        ForEach(model.layoutIssues.filter {
            $0 != .alwaysHiddenDividerNotVisible && (model.hidingBackend == .dividerLength || $0 != .hiddenDividerRightOfToggle)
        }, id: \.self) { issue in
            Label(issue.message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.callout)
        }
        ForEach(splits, id: \.bundleID) { split in
            Label(split.message, systemImage: "rectangle.split.2x1")
                .foregroundStyle(.orange)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let plan = model.visibilityPlan, !plan.unhideableIdentifiers.isEmpty {
            Label("시스템이 숨길 수 없는 항목(표시됨): \(plan.unhideableIdentifiers.sorted().joined(separator: ", "))",
                  systemImage: "eye")
                .foregroundStyle(.secondary)
                .font(.callout)
        }
    }

    private func drop(_ ids: [String], on section: MenuBarSection) -> Bool {
        dropTarget = nil
        controller.noteMove("drop \(ids.joined(separator: ",")) on \(section.rawValue)")
        let items = ids.compactMap { id in model.items.first { $0.id == id } }
        guard !items.isEmpty else { return false }
        for item in items { controller.requestMove(item, to: section, source: "drop") }
        return true
    }
}

/// The last move's result: green for done, red for failed, plain for nothing to do.
private struct FeedbackBanner: View {
    let outcome: MoveOutcome
    let onClose: () -> Void

    private var style: (symbol: String, tint: Color) {
        switch outcome.kind {
        case .success: ("checkmark.circle.fill", .green)
        case .failure: ("xmark.octagon.fill", .red)
        case .info: ("info.circle.fill", .secondary)
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: style.symbol).foregroundStyle(style.tint)
            Text(outcome.message)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(action: onClose) { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .accessibilityLabel("알림 닫기")
        }
        .font(.callout)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(style.tint.opacity(0.1)))
        .accessibilityElement(children: .combine)
    }
}

/// One section: title, count and what it does, then its items (scrolls when long), or an empty
/// drop zone. The whole card accepts dropped items.
private struct SectionColumn: View {
    let section: MenuBarSection
    let items: [MenuBarItem]
    @ObservedObject var model: AppModel
    let splitBundles: Set<String>
    let moveTargets: (MenuBarItem) -> [MenuBarSection]
    let isDropTarget: Bool
    let onTargeted: (Bool) -> Void
    let onDrop: ([String]) -> Bool
    let onMove: (MenuBarItem, MenuBarSection) -> Void
    let onActivate: (MenuBarItem) -> Void

    private var symbol: String {
        switch section {
        case .visible: "eye"
        case .hidden: "eye.slash"
        case .alwaysHidden: "lock"
        }
    }

    private var subtitle: String {
        switch section {
        case .visible: "항상 보임"
        case .hidden: "토글(‹)로 펼쳐 봄"
        case .alwaysHidden: "‘모두 보기’에서만 보임"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: symbol).foregroundStyle(.secondary)
                Text(section.displayName).font(.system(size: 13, weight: .semibold))
                Text("\(items.count)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
                Spacer(minLength: 0)
            }
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
            if items.isEmpty {
                VStack(spacing: 4) {
                    Image(systemName: "tray").font(.title3)
                    Text("비어 있음").font(.callout)
                    Text("여기로 끌어 놓기").font(.caption)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                )
                .accessibilityElement(children: .combine)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(items) { item in
                            ItemRow(
                                item: item, image: model.images[item.id], state: model.moveStates[item.id],
                                isSplit: item.key.ownerBundleID.map(splitBundles.contains) ?? false,
                                moveTargets: moveTargets(item),
                                onMove: { onMove(item, $0) }, onActivate: { onActivate(item) }
                            )
                        }
                    }
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(isDropTarget ? 0.08 : 0.035)))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isDropTarget ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: isDropTarget ? 2 : 1)
        )
        .dropDestination(for: String.self) { ids, _ in onDrop(ids) } isTargeted: { onTargeted($0) }
        .animation(.easeOut(duration: 0.12), value: isDropTarget)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(section.displayName) 영역, 항목 \(items.count)개")
    }
}

/// One item: icon, name and app, move status, and a ⋯ menu to click it or move it. Draggable onto
/// another section.
private struct ItemRow: View {
    let item: MenuBarItem
    let image: NSImage?
    let state: MoveState?
    let isSplit: Bool
    let moveTargets: [MenuBarSection]
    let onMove: (MenuBarSection) -> Void
    let onActivate: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            ItemImageView(item: item, image: image, height: 16)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.displayName).lineLimit(1)
                if item.ownerName != item.displayName {
                    Text(item.ownerName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .help("\(item.displayName) — \(item.ownerName)")
            Spacer(minLength: 2)
            if isSplit {
                Image(systemName: "rectangle.split.2x1")
                    .foregroundStyle(.orange)
                    .help("같은 앱의 항목이 여러 영역에 나뉘어 있습니다. macOS 27에서는 앱 단위로 표시가 우선합니다.")
                    .accessibilityLabel("영역이 나뉜 앱")
            }
            switch state {
            case .moving?:
                ProgressView().controlSize(.small).accessibilityLabel("이동 중")
            case .queued?:
                Image(systemName: "clock").foregroundStyle(.secondary).help("이동 대기 중").accessibilityLabel("이동 대기 중")
            case nil:
                EmptyView()
            }
            Menu {
                Button("클릭", action: onActivate)
                Divider()
                ForEach(moveTargets, id: \.self) { target in
                    Button("\(target.displayName) 영역으로 이동") { onMove(target) }
                }
            } label: {
                // The label text is what VoiceOver reads (an image alone read as "더 보기" on every row).
                Label("\(item.displayName) 작업", systemImage: "ellipsis.circle")
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(state != nil)
            .help("클릭하거나 다른 영역으로 이동")
        }
        .font(.system(size: 12))
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.04)))
        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .opacity(state == nil ? 1 : 0.6)
        .draggable(item.id) {
            HStack(spacing: 6) {
                ItemImageView(item: item, image: image, height: 16)
                Text(item.displayName).font(.system(size: 12))
            }
            .padding(6)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }
}

// MARK: - Permissions

struct PermissionsSettingsView: View {
    @ObservedObject var model: AppModel
    let controller: AppController

    var body: some View {
        Form {
            Section {
                permissionRow(
                    title: "손쉬운 사용 (필수)",
                    detail: "메뉴 막대 항목의 위치를 읽고, 숨긴 항목을 클릭하고, 항목을 옮기는 데 필요합니다.",
                    granted: model.hasAccessibility,
                    request: Permissions.requestAccessibility,
                    pane: .accessibility
                )
                permissionRow(
                    title: "화면 기록 (선택)",
                    detail: "플로팅 바와 항목 목록에 실제 항목 모양을 보여 줍니다. 없으면 앱 아이콘을 씁니다.",
                    granted: model.hasScreenRecording,
                    request: Permissions.requestScreenRecording,
                    pane: .screenRecording
                )
            }
            Section {
                Text("직접 빌드한 앱은 다시 빌드할 때마다 서명이 바뀌어 macOS가 권한을 초기화할 수 있습니다. 그럴 때는 시스템 설정에서 MenuTuck을 지웠다가 다시 허용해 주세요.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("권한 상태 새로고침") { controller.refreshPermissions() }
            }
        }
        .formStyle(.grouped)
    }

    private func permissionRow(title: String, detail: String, granted: Bool,
                               request: @escaping () -> Void, pane: Permissions.Pane) -> some View
    {
        HStack(alignment: .top) {
            Image(systemName: granted ? "checkmark.circle.fill" : "xmark.circle")
                .foregroundStyle(granted ? .green : .secondary)
                .font(.title3)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                if !granted {
                    HStack {
                        Button("권한 요청", action: request)
                        Button("시스템 설정 열기") { Permissions.openSystemSettings(pane) }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - About

struct AboutView: View {
    let controller: AppController

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "개발 빌드"
    }

    var body: some View {
        VStack(spacing: 12) {
            // The bundle's AppIcon.icns, the same icon Finder and the Dock show.
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)
            Text("MenuTuck").font(.title.bold())
            Text("버전 \(version)").foregroundStyle(.secondary)
            Text("메뉴 막대 항목을 숨김·항상 숨김 영역으로 나눠 정리하는 작은 앱입니다. macOS 27에서는 앱 숨기기에 시스템의 비공개 기능을 쓰고, 그 밖에는 공개 macOS API만 사용합니다.")
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            HStack {
                Button("진단 정보 복사") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(controller.diagnosticsReport().jsonString(), forType: .string)
                    controller.model.statusMessage = "진단 정보를 클립보드에 복사했습니다."
                }
                Button("종료") { NSApp.terminate(nil) }
            }
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
