import AppKit
import MenuTuckCore

/// One menu bar item belonging to another app.
struct MenuBarItem: Identifiable {
    let id: String
    let key: MenuBarItemKey
    let element: AXUIElement
    let pid: pid_t
    /// Global, top-left origin.
    let frame: CGRect
    let displayName: String
    let section: MenuBarSection

    var ownerName: String { key.ownerName }
    var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
}

/// A move between sections waiting for its turn, or running (the ⌘-drag and the check after it).
enum MoveState: Equatable {
    case queued, moving
}

/// The result of the last move request, shown on the items tab.
struct MoveFeedback: Equatable {
    let itemID: String
    let outcome: MoveOutcome
    let at: Date
}

enum SettingsTab: Hashable {
    case general, items, permissions, about
}

/// Everything the SwiftUI views observe.
@MainActor
final class AppModel: ObservableObject {
    @Published var settings: MenuTuckSettings
    @Published var barState: BarState = .expanded
    @Published var items: [MenuBarItem] = []
    @Published var controlFrames = ControlItemFrames()
    @Published var layoutIssues: [LayoutIssue] = []
    @Published var hasAccessibility = Permissions.hasAccessibility
    @Published var hasScreenRecording = Permissions.hasScreenRecording
    @Published var launchAtLogin = LoginItem.isEnabled
    @Published var isScanning = false
    @Published var lastScan: Date?
    @Published var statusMessage: String?
    @Published var images: [String: NSImage] = [:]
    @Published var settingsTab: SettingsTab = .general
    @Published var isRecordingHotKey = false
    @Published var hidingBackend: HidingBackendKind = .dividerLength
    /// What the system is asked to hide right now (macOS 27 assessment mode only).
    @Published var visibilityPlan: VisibilityPlan?
    /// Items with a move queued or running.
    @Published var moveStates: [String: MoveState] = [:]
    @Published var moveFeedback: MoveFeedback?

    init(settings: MenuTuckSettings) { self.settings = settings }

    func items(in section: MenuBarSection) -> [MenuBarItem] {
        items.filter { $0.section == section }
    }
}
