import Foundation
import FinderSync

enum ExtensionStatus {
    static let extensionBundleID = "com.macrightclick.app.FinderExtension"
    static let applicationsURL = URL(fileURLWithPath: "/Applications/MacRightClick.app")

    enum RegistrationState: Equatable {
        case notRegistered
        case registeredDisabled
        case enabled
    }

    static func state() -> RegistrationState {
        let output = runPluginKit(["-mAvvv", "-p", "com.apple.FinderSync"])
        let blocks = output.components(separatedBy: "\n\n")
        for block in blocks where block.contains(extensionBundleID) || block.contains("MacRightClickFinderExtension") {
            let trimmed = block.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("+") { return .enabled }
            if trimmed.hasPrefix("-") { return .registeredDisabled }
            return .registeredDisabled
        }

        let short = runPluginKit(["-m", "-i", extensionBundleID]).trimmingCharacters(in: .whitespacesAndNewlines)
        if short.hasPrefix("+") { return .enabled }
        if !short.isEmpty { return .registeredDisabled }
        return .notRegistered
    }

    static func isEnabled() -> Bool {
        state() == .enabled
    }

    static func appexURL(from appURL: URL = Bundle.main.bundleURL) -> URL {
        appURL
            .appendingPathComponent("Contents/PlugIns/MacRightClickFinderExtension.appex", isDirectory: true)
    }

    @discardableResult
    static func installToApplications() throws -> URL {
        let runningApp = Bundle.main.bundleURL
        guard runningApp.pathExtension == "app" else {
            throw NSError(domain: "MacRightClick", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Launch MacRightClick.app, then install from Setup."
            ])
        }

        let fm = FileManager.default
        if runningApp.standardizedFileURL == applicationsURL.standardizedFileURL {
            return applicationsURL
        }

        // Copy next to the destination first, so a failed copy leaves the
        // installed app untouched.
        let staged = applicationsURL.deletingLastPathComponent()
            .appendingPathComponent(".MacRightClick-\(UUID().uuidString).app")
        defer { try? fm.removeItem(at: staged) }
        try fm.copyItem(at: runningApp, to: staged)
        if fm.fileExists(atPath: applicationsURL.path) {
            _ = try fm.replaceItemAt(applicationsURL, withItemAt: staged)
        } else {
            try fm.moveItem(at: staged, to: applicationsURL)
        }
        registerWithLaunchServices(applicationsURL)
        return applicationsURL
    }

    @discardableResult
    static func registerExtension(in appURL: URL = Bundle.main.bundleURL) -> String {
        let appex = appexURL(from: appURL)
        var log = runPluginKit(["-a", appex.path])
        log += runPluginKit(["-e", "use", "-i", extensionBundleID])
        return log
    }

    static func enableViaPluginKit() {
        _ = registerExtension()
        if FileManager.default.fileExists(atPath: applicationsURL.path) {
            _ = registerExtension(in: applicationsURL)
        }
    }

    /// Version of the copy in /Applications when it is newer than this one.
    static func newerInstalledVersion() -> String? {
        guard let running = version(of: Bundle.main.bundleURL),
              let installed = version(of: applicationsURL),
              isVersion(installed, newerThan: running)
        else { return nil }
        return "\(installed.marketing) (\(installed.build))"
    }

    private static func version(of appURL: URL) -> (marketing: String, build: String)? {
        guard let data = try? Data(contentsOf: appURL.appendingPathComponent("Contents/Info.plist")),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let marketing = plist["CFBundleShortVersionString"] as? String,
              let build = plist["CFBundleVersion"] as? String
        else { return nil }
        return (marketing, build)
    }

    private static func isVersion(
        _ lhs: (marketing: String, build: String),
        newerThan rhs: (marketing: String, build: String)
    ) -> Bool {
        let marketing = lhs.marketing.compare(rhs.marketing, options: .numeric)
        if marketing != .orderedSame { return marketing == .orderedDescending }
        return lhs.build.compare(rhs.build, options: .numeric) == .orderedDescending
    }

    static func installRegisterAndEnable(replacingInstalled: Bool = true) throws {
        let installed = replacingInstalled ? try installToApplications() : applicationsURL
        _ = registerExtension(in: installed)
        if state() != .enabled {
            showSystemManagementInterface()
        }
    }

    @discardableResult
    static func disableExtension() -> String {
        let log = runPluginKit(["-e", "ignore", "-i", extensionBundleID])
        terminateExtension()
        return log
    }

    static func showSystemManagementInterface() {
        FIFinderSyncController.showExtensionManagementInterface()
    }

    private static func terminateExtension() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        process.arguments = ["MacRightClickFinderExtension"]
        try? process.run()
        process.waitUntilExit()
    }

    private static func registerWithLaunchServices(_ appURL: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister")
        process.arguments = ["-f", appURL.path]
        try? process.run()
        process.waitUntilExit()
    }

    @discardableResult
    static func runPluginKit(_ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
        process.arguments = arguments
        let output = PipeCollector()
        process.standardOutput = output.pipe
        process.standardError = output.pipe
        do {
            try process.run()
        } catch {
            output.cancel()
            return ""
        }
        process.waitUntilExit()
        return output.text()
    }
}
