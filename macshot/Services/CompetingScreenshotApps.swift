import Cocoa

/// Detects and optionally quits other screenshot apps (CleanShot X, Shottr,
/// official macshot, etc.) that commonly bind ⌘⇧4 / ⌘⇧3 and silently intercept
/// MacShotty's global shortcuts.
enum CompetingScreenshotApps {

    static let autoQuitKey = "autoQuitCompetingScreenshotApps"
    static let suppressPromptKey = "suppressCompetingScreenshotAppPrompt"

    /// Known screenshot apps whose global shortcuts overlap with MacShotty.
    static let knownBundleIDs: Set<String> = [
        "pl.maketheweb.cleanshotx",
        "pl.maketheweb.cleanshotx-setapp",
        "cc.ffitch.shottr",
        "com.sw33tlie.macshot.macshot",
        "com.xnipapp.xnip",
        "com.monosnap.monosnap",
        "com.lightshot.app",
        "com.skitch.skitch",
        "com.techsmith.snagit2024",
        "com.techsmith.snagit2025",
        "com.techsmith.snagit2026",
        "com.dropshareapp.Dropshare5",
    ]

    static var autoQuitOnLaunch: Bool {
        get { UserDefaults.standard.bool(forKey: autoQuitKey) }
        set { UserDefaults.standard.set(newValue, forKey: autoQuitKey) }
    }

    static var suppressPrompt: Bool {
        get { UserDefaults.standard.bool(forKey: suppressPromptKey) }
        set { UserDefaults.standard.set(newValue, forKey: suppressPromptKey) }
    }

    /// Pure filter used by both runtime detection and unit tests.
    static func matchingBundleIDs(
        in runningBundleIDs: [String],
        excluding ownBundleID: String? = Bundle.main.bundleIdentifier
    ) -> [String] {
        var seen = Set<String>()
        var matches: [String] = []
        for id in runningBundleIDs {
            if let ownBundleID, id == ownBundleID { continue }
            guard knownBundleIDs.contains(id), seen.insert(id).inserted else { continue }
            matches.append(id)
        }
        return matches
    }

    /// Currently running competing screenshot apps.
    static func runningApps(
        excluding ownBundleID: String? = Bundle.main.bundleIdentifier
    ) -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { app in
            guard !app.isTerminated, let id = app.bundleIdentifier else { return false }
            if let ownBundleID, id == ownBundleID { return false }
            return knownBundleIDs.contains(id)
        }
    }

    /// Human-readable display names for a list of running apps (e.g. "CleanShot X").
    static func displayNames(for apps: [NSRunningApplication]) -> [String] {
        var seen = Set<String>()
        var names: [String] = []
        for app in apps {
            let name = app.localizedName ?? app.bundleIdentifier ?? "Screenshot App"
            if seen.insert(name).inserted {
                names.append(name)
            }
        }
        return names
    }

    struct QuitResult {
        let terminatedNames: [String]
        let failedNames: [String]
    }

    /// Ask each competing app to quit cleanly and invoke `completion` once all
    /// requested apps have exited (or after `timeout` seconds) so the caller can
    /// re-register global hotkeys immediately afterward.
    @MainActor
    static func quit(
        _ apps: [NSRunningApplication],
        timeout: TimeInterval = 1.5,
        completion: @escaping (QuitResult) -> Void
    ) {
        guard !apps.isEmpty else {
            completion(QuitResult(terminatedNames: [], failedNames: []))
            return
        }

        var pendingPIDs = Set<pid_t>()
        var namesByPID: [pid_t: String] = [:]
        var immediatelyFailed: [String] = []

        for app in apps {
            let name = app.localizedName ?? app.bundleIdentifier ?? "Screenshot App"
            if app.isTerminated { continue }
            if app.terminate() {
                pendingPIDs.insert(app.processIdentifier)
                namesByPID[app.processIdentifier] = name
            } else {
                immediatelyFailed.append(name)
            }
        }

        guard !pendingPIDs.isEmpty else {
            completion(QuitResult(terminatedNames: [], failedNames: immediatelyFailed))
            return
        }

        var completed = false
        var observer: NSObjectProtocol?
        var terminatedNames: [String] = []

        func finish() {
            guard !completed else { return }
            completed = true
            if let observer {
                NSWorkspace.shared.notificationCenter.removeObserver(observer)
            }
            let stillRunning = apps.filter { pendingPIDs.contains($0.processIdentifier) && !$0.isTerminated }
            let stillRunningNames = stillRunning.map { $0.localizedName ?? $0.bundleIdentifier ?? "Screenshot App" }
            for pid in pendingPIDs where !stillRunning.contains(where: { $0.processIdentifier == pid }) {
                if let name = namesByPID[pid], !terminatedNames.contains(name) {
                    terminatedNames.append(name)
                }
            }
            completion(QuitResult(
                terminatedNames: terminatedNames,
                failedNames: immediatelyFailed + stillRunningNames
            ))
        }

        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { note in
            MainActor.assumeIsolated {
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                let pid = app.processIdentifier
                if pendingPIDs.remove(pid) != nil {
                    if let name = namesByPID[pid] {
                        terminatedNames.append(name)
                    }
                    if pendingPIDs.isEmpty {
                        finish()
                    }
                }
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
            finish()
        }
    }
}
