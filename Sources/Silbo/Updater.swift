import AppKit
import SilboCore
import Sparkle

/// Automatic updates with Sparkle, without paying for it while idle.
///
/// Starting Sparkle's updater costs about 7 MB that stay for the life of the process, so it is not started
/// at launch. Instead, once a day a `curl` subprocess fetches the appcast (its memory goes away with it)
/// and only if it lists a newer build is Sparkle started to show its usual update window and install it.
/// "Check for Updates…" starts it right away. The feed (appcast.xml) is attached to every GitHub release by
/// scripts/release.sh and signed with the EdDSA key whose public half is `SUPublicEDKey` in Info.plist.
final class Updater: NSObject {
    private let controller: SPUStandardUpdaterController?
    private var started = false
    private var timer: Timer?
    private static let interval: TimeInterval = 24 * 60 * 60
    private static let lastCheckKey = "lastUpdateCheck"

    override init() {
        // A fork without its own key (SUPublicEDKey removed) simply gets no updater.
        let hasKey = (Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String)?.isEmpty == false
        controller = hasKey
            ? SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
            : nil
        super.init()
        guard controller != nil else { return }
        // Look every hour whether a daily check is due (a Mac that sleeps a lot still checks once a day);
        // the first look a minute after launch, so it doesn't compete with startup.
        let t = Timer(fire: Date().addingTimeInterval(60), interval: 60 * 60, repeats: true) { [weak self] _ in
            self?.checkInBackgroundIfDue()
        }
        t.tolerance = 60
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    var isAvailable: Bool { controller != nil }

    @objc func checkForUpdates(_ sender: Any?) {
        guard startIfNeeded() else { return }
        NSApp.activate(ignoringOtherApps: true)
        controller?.checkForUpdates(sender)
    }

    private func startIfNeeded() -> Bool {
        guard let controller else { return false }
        if !started {
            controller.startUpdater()
            started = true
        }
        return true
    }

    private func checkInBackgroundIfDue() {
        guard Settings.checkForUpdates, !started else { return }
        let last = UserDefaults.standard.double(forKey: Self.lastCheckKey)
        guard Date().timeIntervalSince1970 - last >= Self.interval,
              let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String else { return }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastCheckKey)
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"

        let p = Process()
        let out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        p.arguments = ["-sfL", "--max-time", "30", "--max-filesize", "1000000", feed]
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { Log.dictation.error("Update check: couldn't run curl"); return }
        // Read while curl runs (waiting for it to exit first could deadlock on a full pipe).
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            guard let latest = Appcast.latestBuild(in: String(decoding: data, as: UTF8.self)) else {
                Log.dictation.notice("Update check: couldn't read the appcast")
                return
            }
            let newer = Appcast.isNewer(latest, than: current)
            Log.dictation.info("Update check: latest build \(latest, privacy: .public), running \(current, privacy: .public)")
            guard newer else { return }
            DispatchQueue.main.async {
                guard let self, self.startIfNeeded() else { return }
                self.controller?.updater.checkForUpdatesInBackground()
            }
        }
    }
}
