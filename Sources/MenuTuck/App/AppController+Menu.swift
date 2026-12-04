import AppKit
import MenuTuckCore

/// The toggle's context menu (right-click or ⌃-click).
extension AppController {
    func buildMenu() -> NSMenu {
        let menu = NSMenu()
        // A notch hiding the always-hidden divider is expected and handled; it is not worth a warning here.
        let quiet: Set<LayoutIssue> = [.controlItemsNotLocated, .alwaysHiddenDividerNotVisible]
        if let issue = model.layoutIssues.first(where: { !quiet.contains($0) }) {
            let warning = NSMenuItem(title: "⚠︎ \(issue.message)", action: nil, keyEquivalent: "")
            warning.isEnabled = false
            menu.addItem(warning)
            menu.addItem(.separator())
        }
        menu.addItem(ClosureMenuItem(title: model.barState == .collapsed ? "숨긴 항목 보기" : "숨기기") { [weak self] in
            guard let self else { return }
            self.setState(self.model.barState.toggled, source: "menu")
        })
        menu.addItem(ClosureMenuItem(title: "모두 보기 (항상 숨김 포함)") { [weak self] in
            self?.setState(.expandedAll, source: "menu")
        })
        menu.addItem(ClosureMenuItem(title: "플로팅 바 열기") { [weak self] in self?.toggleFloatingBar() })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: "다시 검색") { [weak self] in
            Task { await self?.rescan(scope: .full) }
        })
        menu.addItem(ClosureMenuItem(title: "설정…", keyEquivalent: ",") { [weak self] in self?.openSettings() })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: "MenuTuck 종료", keyEquivalent: "q") { NSApp.terminate(nil) })
        return menu
    }
}

/// NSMenuItem that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, keyEquivalent: String = "", action handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: keyEquivalent)
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func run() { handler() }
}
