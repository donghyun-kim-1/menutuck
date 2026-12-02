import AppKit
import MenuTuckCore

extension ControlItems {
    struct DividerProbe: Encodable {
        let requestedLength: CGFloat
        /// Width AppKit actually gave the divider's window. Smaller than requested means a cap.
        let windowWidth: CGFloat?
        /// macOS 27 reports 0 here because MenuBarAgent draws the menu bar.
        let windowMinX: CGFloat?
    }

    func dividerProbe() -> DividerProbe {
        let frame = hiddenDivider.button?.window?.frame
        return DividerProbe(requestedLength: hiddenDivider.length, windowWidth: frame?.width, windowMinX: frame?.minX)
    }
}

/// A machine-readable snapshot for bug reports and for checking a new macOS release.
struct DiagnosticsReport: Encodable {
    struct Item: Encodable {
        let id: String
        let owner: String
        let name: String
        let section: MenuBarSection
        let frame: CGRect
    }

    struct Permissions: Encodable {
        let accessibility: Bool
        let screenRecording: Bool
    }

    let generatedAt: Date
    let osVersion: String
    let appVersion: String
    let teamIdentifier: String?
    let permissions: Permissions
    let barState: BarState
    let settings: MenuTuckSettings
    let controlFrames: [String: CGRect]
    let layoutIssues: [LayoutIssue]
    let dividerProbe: ControlItems.DividerProbe
    let hidingBackend: HidingBackendKind
    let concealedApps: [String]
    let splitApps: [String]
    let unhideableItems: [String]
    var hitTests: [String: String] = [:]
    let items: [Item]

    @MainActor
    init(model: AppModel, dividerProbe: ControlItems.DividerProbe) {
        generatedAt = Date()
        osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        teamIdentifier = SigningInfo.teamIdentifier
        permissions = Permissions(accessibility: model.hasAccessibility, screenRecording: model.hasScreenRecording)
        barState = model.barState
        settings = model.settings
        var frames: [String: CGRect] = [:]
        frames["toggle"] = model.controlFrames.toggle
        frames["hiddenDivider"] = model.controlFrames.hiddenDivider
        frames["alwaysHiddenDivider"] = model.controlFrames.alwaysHiddenDivider
        controlFrames = frames
        layoutIssues = model.layoutIssues
        self.dividerProbe = dividerProbe
        hidingBackend = model.hidingBackend
        concealedApps = model.visibilityPlan?.concealedBundleIDs.sorted() ?? []
        splitApps = model.visibilityPlan?.splitBundleIDs.sorted() ?? []
        unhideableItems = model.visibilityPlan?.unhideableIdentifiers.sorted() ?? []
        items = model.items.map {
            Item(id: $0.id, owner: $0.key.owner, name: $0.displayName, section: $0.section, frame: $0.frame)
        }
    }

    func jsonString() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(self) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Writes to ~/Library/Logs/MenuTuck/diagnose-<timestamp>.json.
    static func writeToLogs(_ json: String) -> URL? {
        guard let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first else { return nil }
        let directory = library.appendingPathComponent("Logs/MenuTuck", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let url = directory.appendingPathComponent("diagnose-\(stamp).json")
        do {
            try json.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}
