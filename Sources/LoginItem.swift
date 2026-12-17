import Foundation
import ServiceManagement

/// Launch at login: SMAppService on macOS 13+, a LaunchAgent in ~/Library/LaunchAgents on older systems.
/// The choice is also kept in the defaults ("login"), so a moved or renamed app registers itself again.
enum LoginItem {
    static let label = "agency.peretz.rozkladka.login"
    static var agentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isOn: Bool {
        if #available(macOS 13.0, *) { return SMAppService.mainApp.status == .enabled }
        return FileManager.default.fileExists(atPath: agentURL.path)
    }

    static func set(_ on: Bool) throws {
        UserDefaults.standard.set(on, forKey: "login")
        if #available(macOS 13.0, *) {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return
        }
        if on {
            let plist: [String: Any] = [
                "Label": label,
                "ProgramArguments": ["/usr/bin/open", "-a", Bundle.main.bundlePath],
                "RunAtLoad": true,
            ]
            try FileManager.default.createDirectory(at: agentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: agentURL)
        } else {
            try? FileManager.default.removeItem(at: agentURL)
        }
    }

    /// At launch: when login was on (or the old agent points at another copy of the app), register this copy.
    static func refresh() {
        let wanted = UserDefaults.standard.object(forKey: "login") as? Bool
        if #available(macOS 13.0, *) {
            if wanted == true, SMAppService.mainApp.status != .enabled { try? set(true) }
            return
        }
        guard FileManager.default.fileExists(atPath: agentURL.path) else {
            if wanted == true { try? set(true) }
            return
        }
        if let data = try? Data(contentsOf: agentURL),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let args = plist["ProgramArguments"] as? [String], args.last != Bundle.main.bundlePath {
            try? set(true)
        }
    }
}
