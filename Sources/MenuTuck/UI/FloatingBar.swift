import AppKit
import MenuTuckCore
import SwiftUI

/// A small panel under the menu bar showing hidden items, for when the menu bar is too crowded
/// (or the notch is in the way) to widen it. Typing searches every item by name; ↑↓ or ⇥ select,
/// ↵ opens, Esc clears the search and then closes.
@MainActor
final class FloatingBarController: NSObject {
    private weak var controller: AppController?
    private var panel: FloatingBarPanel?
    private var monitors: [Any] = []
    private var hoverTimer: Timer?
    private var state = FloatingBarState()
    private var anchor: NSPoint = .zero
    private var visibleFrame: NSRect = .zero

    init(controller: AppController) {
        self.controller = controller
    }

    var isVisible: Bool { panel?.isVisible == true }
    /// For the snapshot test.
    var windowNumber: Int? { panel?.windowNumber }
    var panelFrame: NSRect? { panel?.frame }
    /// The item under the pointer, as the floating bar sees it (for the hover test).
    private(set) var hoveredItemID: String?
    /// For tests: the search text, and the item ↵ would open.
    var query: String {
        get { state.query }
        set { state.query = newValue }
    }
    var selectedItemID: String? { selectedItem()?.id }
    var visibleItemIDs: [String] { entries().map(\.id) }

    /// Where an item's button or row is on screen (AppKit coordinates), for tests.
    func screenFrame(of itemID: String) -> NSRect? {
        panel?.hoverViews.allObjects.first { $0.itemID == itemID && $0.window != nil }?.screenFrame
    }

    /// - Parameter anchor: AppKit screen point the panel hangs from (usually the toggle).
    func show(anchor: NSPoint) {
        guard let controller else { return }
        close()

        guard let screen = NSScreen.screens.first(where: { FloatingBarPlacement.contains($0.frame, anchor) })
            ?? NSScreen.main ?? NSScreen.screens.first
        else { return }  // no display attached (e.g. clamshell transition)
        self.anchor = anchor
        visibleFrame = screen.visibleFrame
        state = FloatingBarState()

        let view = FloatingBarView(
            model: controller.model, state: state,
            // Less the panel's own 5 pt side padding.
            maxContentWidth: FloatingBarPlacement.maxContentWidth(visibleFrame: visibleFrame) - 10,
            onActivate: { [weak controller] item in Task { await controller?.activate(item) } },
            onMove: { [weak controller] item, section in controller?.requestMove(item, to: section, source: "floatingBar") },
            onOpenSettings: { [weak controller] tab in controller?.openSettings(tab: tab) },
            onHoverChange: { [weak self] id, hovering in
                guard let self else { return }
                // Enter/exit of neighbouring buttons can arrive in either order.
                if hovering { self.hoveredItemID = id } else if self.hoveredItemID == id { self.hoveredItemID = nil }
            },
            onSizeChange: { [weak self] size in self?.fit(to: size) }
        )
        let hosting = FirstMouseHostingView(rootView: view)
        let frame = FloatingBarPlacement.frame(size: hosting.fittingSize, anchor: anchor, visibleFrame: visibleFrame)

        let panel = FloatingBarPanel(contentRect: frame)
        panel.contentView = hosting
        panel.orderFrontRegardless()
        panel.makeKey()
        self.panel = panel
        installMonitors()
        startHoverPolling()
    }

    func close() {
        hoverTimer?.invalidate()
        hoverTimer = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        panel?.orderOut(nil)
        panel = nil
        hoveredItemID = nil
    }

    /// The content changed size (search results, items found): resize, keeping the top edge and
    /// the side towards the anchor in place.
    private func fit(to size: CGSize) {
        guard let panel, size.width > 0, size.height > 0 else { return }
        let frame = FloatingBarPlacement.frame(size: size, anchor: anchor, visibleFrame: visibleFrame).integral
        guard frame != panel.frame.integral else { return }
        panel.setFrame(frame, display: true)
    }

    // MARK: Keyboard

    private func entries() -> [MenuBarItem] {
        guard let controller else { return [] }
        return FloatingBarView.entries(model: controller.model, query: state.query)
    }

    private func selectedItem() -> MenuBarItem? {
        let list = entries()
        if let id = state.selection, let item = list.first(where: { $0.id == id }) { return item }
        return state.query.isEmpty ? nil : list.first
    }

    private func moveSelection(by step: Int) {
        let list = entries()
        guard !list.isEmpty else { return }
        let next: Int
        if let current = selectedItem(), let index = list.firstIndex(where: { $0.id == current.id }) {
            next = (index + step + list.count) % list.count
        } else {
            next = step > 0 ? 0 : list.count - 1
        }
        state.selection = list[next].id
    }

    /// Handles the panel's keys. Returns true when the key was used.
    private func handleKey(code: UInt16, shift: Bool, windowNumber: Int) -> Bool {
        guard let panel, windowNumber == panel.windowNumber else { return false }
        // While a Korean (or other) input method is composing, its keys are its own.
        if let editor = panel.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
        switch Int(code) {
        case 0x35:  // Esc
            if state.query.isEmpty { close() } else { state.query = "" }
        case 0x24, 0x4C:  // Return, Enter
            if let item = selectedItem(), let controller { Task { await controller.activate(item) } }
        case 0x7D: moveSelection(by: 1)  // ↓
        case 0x7E: moveSelection(by: -1)  // ↑
        case 0x30: moveSelection(by: shift ? -1 : 1)  // ⇥
        case 0x7B where state.query.isEmpty: moveSelection(by: -1)  // ← (only while not editing text)
        case 0x7C where state.query.isEmpty: moveSelection(by: 1)  // →
        default: return false
        }
        return true
    }

    // MARK: Hover and monitors

    /// Hover from the pointer position, 60×/s while the panel is open (a few rectangle tests per tick).
    /// `.common` mode keeps it running while a menu or a drag is tracking the mouse.
    private func startHoverPolling() {
        hoverTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.panel?.updateHover() }
        }
        RunLoop.main.add(timer, forMode: .common)
        hoverTimer = timer
        panel?.updateHover()
    }

    private func installMonitors() {
        // Click anywhere else closes the panel.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            let code = event.keyCode, shift = event.modifierFlags.contains(.shift), window = event.windowNumber
            let used = MainActor.assumeIsolated { self?.handleKey(code: code, shift: shift, windowNumber: window) ?? false }
            return used ? nil : event
        }) { monitors.append(local) }
    }
}

/// What the floating bar shows: the search text and the keyboard selection.
@MainActor
final class FloatingBarState: ObservableObject {
    @Published var query = "" {
        didSet { if query != oldValue { selection = nil } }
    }
    /// Chosen with the arrow keys. While searching, nil means the first result.
    @Published var selection: String?
}

/// Takes the first click even while the panel is not key. Without this the first click only made
/// the non-activating panel key and never reached the button, so items needed two clicks.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class FloatingBarPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        isFloatingPanel = true
        hidesOnDeactivate = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    }

    override var canBecomeKey: Bool { true }

    /// The buttons' hover views (weak), polled by `FloatingBarController`.
    let hoverViews = NSHashTable<PointerHover.HoverView>.weakObjects()

    /// Re-evaluates hover for every button against the current pointer.
    func updateHover() {
        let pointer = NSEvent.mouseLocation
        for view in hoverViews.allObjects { view.updateHover(pointer: pointer) }
    }
}

struct FloatingBarView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: FloatingBarState
    let maxContentWidth: CGFloat
    let onActivate: (MenuBarItem) -> Void
    let onMove: (MenuBarItem, MenuBarSection) -> Void
    let onOpenSettings: (SettingsTab) -> Void
    var onHoverChange: (_ id: String, _ hovering: Bool) -> Void = { _, _ in }
    var onSizeChange: (CGSize) -> Void = { _ in }

    static let cornerRadius: CGFloat = 11
    /// Search results shown at once; typing more narrows them.
    static let resultLimit = 8

    // MARK: Contents

    static func hiddenItems(_ model: AppModel) -> [MenuBarItem] { model.items(in: .hidden) }

    static func alwaysHiddenItems(_ model: AppModel) -> [MenuBarItem] {
        model.settings.floatingBarIncludesAlwaysHidden && model.settings.alwaysHiddenSectionEnabled
            ? model.items(in: .alwaysHidden) : []
    }

    /// Every item, best match first (search covers shown items too, like the menu bar itself).
    static func searchResults(_ model: AppModel, query: String) -> [MenuBarItem] {
        let candidates = model.items.map {
            ItemSearch.Candidate(id: $0.id, name: $0.displayName, ownerName: $0.ownerName, bundleID: $0.key.ownerBundleID)
        }
        let byID = Dictionary(model.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ItemSearch.rank(query, in: candidates).compactMap { byID[$0] }
    }

    /// What is on the bar, in keyboard order.
    static func entries(model: AppModel, query: String) -> [MenuBarItem] {
        query.trimmingCharacters(in: .whitespaces).isEmpty
            ? hiddenItems(model) + alwaysHiddenItems(model)
            : Array(searchResults(model, query: query).prefix(resultLimit))
    }

    private var isSearching: Bool { !state.query.trimmingCharacters(in: .whitespaces).isEmpty }
    private var moveTargets: [MenuBarSection] {
        MenuBarSection.allCases.filter { model.settings.alwaysHiddenSectionEnabled || $0 != .alwaysHidden }
    }

    /// The highlighted item: the arrow-key choice, or the first result while searching.
    private func isSelected(_ item: MenuBarItem, in list: [MenuBarItem]) -> Bool {
        if let id = state.selection, list.contains(where: { $0.id == id }) { return id == item.id }
        return isSearching && list.first?.id == item.id
    }

    // MARK: Body

    var body: some View {
        EqualWidthStack(spacing: 4) {
            if model.hasAccessibility { searchField }
            content
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 5)
        .background(VisualEffectBackground(cornerRadius: Self.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        )
        .fixedSize()
        .background(GeometryReader { proxy in
            Color.clear.preference(key: FloatingBarSizeKey.self, value: proxy.size)
        })
        .onPreferenceChange(FloatingBarSizeKey.self) { onSizeChange($0) }
    }

    private var searchField: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            SearchField(text: $state.query, placeholder: "항목 검색")
            if isSearching {
                Button { state.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 7)
        .frame(minWidth: 200, minHeight: 24)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
    }

    @ViewBuilder
    private var content: some View {
        if !model.hasAccessibility {
            Button("손쉬운 사용 권한이 필요합니다 — 설정 열기") { onOpenSettings(.permissions) }
                .buttonStyle(.link)
                .font(.system(size: 12))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
        } else if isSearching {
            resultList
        } else {
            iconRows
        }
    }

    @ViewBuilder
    private var iconRows: some View {
        let hidden = Self.hiddenItems(model), alwaysHidden = Self.alwaysHiddenItems(model)
        let list = hidden + alwaysHidden
        if list.isEmpty {
            note(model.isScanning ? "검색 중…" : "숨긴 항목이 없습니다")
        } else {
            FlowLayout(spacing: 1, lineSpacing: 2, maxWidth: maxContentWidth) {
                ForEach(hidden) { button(for: $0, in: list) }
                if !hidden.isEmpty && !alwaysHidden.isEmpty {
                    Capsule()
                        .fill(Color.primary.opacity(0.18))
                        .frame(width: 1, height: 16)
                        .padding(.horizontal, 5)
                        .frame(height: 26)
                }
                ForEach(alwaysHidden) { button(for: $0, in: list) }
            }
        }
    }

    @ViewBuilder
    private var resultList: some View {
        let all = Self.searchResults(model, query: state.query)
        let shown = Array(all.prefix(Self.resultLimit))
        if shown.isEmpty {
            note("‘\(state.query)’와 일치하는 항목이 없습니다")
        } else {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(shown) { item in
                    FloatingBarResultRow(
                        item: item, image: model.images[item.id], isSelected: isSelected(item, in: shown),
                        onActivate: { onActivate(item) },
                        onHoverChange: { hovering in onHoverChange(item.id, hovering) }
                    )
                }
                if all.count > shown.count {
                    Text("외 \(all.count - shown.count)개 — 더 입력해 좁혀 보세요")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.top, 2)
                }
            }
            .frame(minWidth: 300, maxWidth: min(maxContentWidth, 420), alignment: .leading)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
    }

    private func button(for item: MenuBarItem, in list: [MenuBarItem]) -> some View {
        FloatingBarItemButton(
            item: item, image: model.images[item.id], isSelected: isSelected(item, in: list),
            moveTargets: moveTargets.filter { $0 != item.section },
            onActivate: { onActivate(item) },
            onMove: { onMove(item, $0) },
            onHoverChange: { hovering in onHoverChange(item.id, hovering) }
        )
    }
}

/// The search field: an AppKit text field that takes the keyboard as soon as the panel shows it.
/// (SwiftUI's focus state does not reach a non-activating panel of a background app, so typing went
/// nowhere.) Korean and other input methods compose in it as usual.
struct SearchField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> FocusingTextField {
        let field = FocusingTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.placeholderString = placeholder
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.lineBreakMode = .byClipping
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: FocusingTextField, context: Context) {
        context.coordinator.text = $text
        let composing = (field.currentEditor() as? NSTextView)?.hasMarkedText() == true
        if field.stringValue != text, !composing { field.stringValue = text }
    }

    /// Fixed width: the field must not grow with what is typed (the panel would widen per key).
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: FocusingTextField, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 140, height: 18)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            text.wrappedValue = field.stringValue
        }
    }

    final class FocusingTextField: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window === window else { return }
                window.makeFirstResponder(self)
            }
        }
    }
}

private struct FloatingBarSizeKey: PreferenceKey {
    static let defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}

/// A vertical stack whose children all get the widest child's width (so the search field spans
/// the icon row below it, however wide that is).
struct EqualWidthStack: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        return CGSize(width: width, height: heights.reduce(0, +) + spacing * CGFloat(max(subviews.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for subview in subviews {
            let proposed = ProposedViewSize(width: bounds.width, height: nil)
            let height = subview.sizeThatFits(proposed).height
            subview.place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: height))
            y += height + spacing
        }
    }
}

/// Lays buttons out left to right, starting a new line when `maxWidth` would be exceeded.
struct FlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat
    var maxWidth: CGFloat

    private func lines(_ subviews: Subviews) -> (rows: [[Int]], sizes: [CGSize]) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        return (FlowRows.rows(widths: sizes.map(\.width), spacing: spacing, maxWidth: maxWidth), sizes)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let (rows, sizes) = lines(subviews)
        var width: CGFloat = 0, height: CGFloat = 0
        for (index, row) in rows.enumerated() {
            width = max(width, row.map { sizes[$0].width }.reduce(0, +) + spacing * CGFloat(row.count - 1))
            height += (row.map { sizes[$0].height }.max() ?? 0) + (index > 0 ? lineSpacing : 0)
        }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (rows, sizes) = lines(subviews)
        var y = bounds.minY
        for row in rows {
            let lineHeight = row.map { sizes[$0].height }.max() ?? 0
            var x = bounds.minX
            for index in row {
                subviews[index].place(at: CGPoint(x: x, y: y + (lineHeight - sizes[index].height) / 2),
                                      proposal: ProposedViewSize(sizes[index]))
                x += sizes[index].width + spacing
            }
            y += lineHeight + lineSpacing
        }
    }
}

/// One item on the floating bar: transparent icon, a soft rounded highlight on hover like the menu
/// bar's own, a tinted one when chosen with the keyboard, and a dimmed look while pressed.
struct FloatingBarItemButton: View {
    let item: MenuBarItem
    let image: NSImage?
    var isSelected = false
    let moveTargets: [MenuBarSection]
    let onActivate: () -> Void
    let onMove: (MenuBarSection) -> Void
    var onHoverChange: (Bool) -> Void = { _ in }

    @State private var isHovering = false

    var body: some View {
        Button(action: onActivate) {
            ItemImageView(item: item, image: image, height: 20)
                .padding(.horizontal, 5)
                .frame(minWidth: 26, minHeight: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isSelected ? Color.accentColor.opacity(0.32) : Color.primary.opacity(isHovering ? 0.12 : 0))
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(PressDimmingButtonStyle())
        // SwiftUI's onHover only fires while the window is key; the floating bar often is not
        // (it never activates MenuTuck), so hover used to start working only after a click.
        .background(PointerHover(itemID: item.id) { hovering in
            isHovering = hovering
            onHoverChange(hovering)
        })
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .help("\(item.displayName) — \(item.ownerName)")
        .contextMenu {
            Button("클릭", action: onActivate)
            Divider()
            ForEach(moveTargets, id: \.self) { section in
                Button("\(section.displayName) 영역으로 이동") { onMove(section) }
            }
        }
    }
}

/// One search result: icon, name, app name and section; filled with the accent colour when it is
/// the one ↵ opens.
struct FloatingBarResultRow: View {
    let item: MenuBarItem
    let image: NSImage?
    let isSelected: Bool
    let onActivate: () -> Void
    var onHoverChange: (Bool) -> Void = { _ in }

    @State private var isHovering = false

    var body: some View {
        Button(action: onActivate) {
            HStack(spacing: 8) {
                ItemImageView(item: item, image: image, height: 16)
                    .frame(width: 24)
                Text(item.displayName)
                    .lineLimit(1)
                if item.ownerName != item.displayName {
                    Text(item.ownerName)
                        .lineLimit(1)
                        .foregroundStyle(isSelected ? AnyShapeStyle(Color.white.opacity(0.75)) : AnyShapeStyle(.secondary))
                }
                Spacer(minLength: 12)
                Text(item.section.displayName)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(isSelected ? AnyShapeStyle(Color.white.opacity(0.85)) : AnyShapeStyle(.secondary))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(isSelected ? Color.white.opacity(0.2) : Color.primary.opacity(0.07)))
            }
            .font(.system(size: 13))
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? Color.accentColor : Color.primary.opacity(isHovering ? 0.1 : 0))
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(PressDimmingButtonStyle())
        .background(PointerHover(itemID: item.id) { hovering in
            isHovering = hovering
            onHoverChange(hovering)
        })
        .help("\(item.displayName) — \(item.ownerName)")
    }
}

struct PressDimmingButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.55 : 1)
    }
}

/// The same translucent, blurred material macOS uses for menus and popovers, with rounded corners.
struct VisualEffectBackground: NSViewRepresentable {
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        view.maskImage = Self.roundedMask(radius: cornerRadius)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// The captured item picture (background removed), an SF Symbol for Apple items, or the owning
/// app's icon — in that order.
struct ItemImageView: View {
    let item: MenuBarItem
    let image: NSImage?
    let height: CGFloat

    var body: some View {
        if let image {
            Image(nsImage: image)
                .renderingMode(image.isTemplate ? .template : .original)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(.primary)
                .frame(height: height)
        } else if let symbol = SystemItemSymbol.name(identifier: item.key.identifier, ownerBundleID: item.key.ownerBundleID) {
            // Apple items share near-identical app icons; a symbol tells Wi-Fi from Battery without
            // Screen Recording.
            Image(systemName: symbol)
                .font(.system(size: height * 0.62, weight: .medium))
                .foregroundStyle(.primary)
                .frame(minWidth: height, minHeight: height)
        } else if let icon = NSRunningApplication(processIdentifier: item.pid)?.icon {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: height - 2, height: height - 2)
                .frame(height: height)
        } else {
            Image(systemName: "questionmark.square.dashed")
                .foregroundStyle(.secondary)
                .frame(height: height)
        }
    }
}

/// Hover for one floating-bar button, decided from the pointer position rather than from mouse
/// events. Mouse-moved/entered events do not reach the panel when it was opened from the toggle's
/// menu (it appears while the menu still tracks the mouse) until it has been clicked once, and
/// SwiftUI's `.onHover` needs a key window. `FloatingBarController` polls the pointer while the panel
/// is open and calls `updateHover(pointer:)` on every registered view.
struct PointerHover: NSViewRepresentable {
    let itemID: String
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> HoverView {
        let view = HoverView()
        view.itemID = itemID
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: HoverView, context: Context) {
        view.itemID = itemID
        view.onChange = onChange
    }

    final class HoverView: NSView {
        var itemID = ""
        var onChange: (Bool) -> Void = { _ in }
        private var inside = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            (window as? FloatingBarPanel)?.hoverViews.add(self)
        }

        /// Exactly this button's bounds on screen (SwiftUI does not clip, so `visibleRect` would be
        /// the whole panel).
        var screenFrame: NSRect? {
            guard let window else { return nil }
            return window.convertToScreen(convert(bounds, to: nil))
        }

        /// - Parameter pointer: AppKit screen coordinates.
        func updateHover(pointer: NSPoint) {
            guard let frame = screenFrame, !isHiddenOrHasHiddenAncestor else { return set(false) }
            set(frame.contains(pointer))
        }

        // Clicks must reach the SwiftUI button on top.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private func set(_ value: Bool) {
            guard value != inside else { return }
            inside = value
            onChange(value)
        }
    }
}
