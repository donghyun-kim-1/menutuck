import Foundation
import Security

/// Facts about MenuTuck's own code signature.
enum SigningInfo {
    /// The Apple Developer Team ID, or nil for ad-hoc and self-signed builds.
    ///
    /// Matters on macOS 27: assessment mode was observed to hide the menu bar items of apps without
    /// a Team ID even when they are on the allow-list (tested with an unrelated ad-hoc signed app).
    static let teamIdentifier: String? = {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dictionary = info as? [String: Any]
        else { return nil }
        let team = dictionary[kSecCodeInfoTeamIdentifier as String] as? String
        return team?.isEmpty == false ? team : nil
    }()

    static var hasTeam: Bool { teamIdentifier != nil }
}

/// Where MenuTuck is running from.
enum AppLocation {
    /// On macOS 27, while assessment mode hides items, the system also leaves off the menu bar the
    /// items of apps started from outside /Applications (a build folder, the home folder), even when
    /// they are allowed. That includes MenuTuck's own toggle. Confirmed on macOS 27.2 by capture:
    /// the same signed build kept its toggle visible from /Applications and lost it from ./build.
    static var isInApplicationsFolder: Bool {
        Bundle.main.bundleURL.standardizedFileURL.path.hasPrefix("/Applications/")
    }
}
