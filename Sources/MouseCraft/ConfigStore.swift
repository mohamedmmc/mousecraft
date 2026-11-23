import AppKit
import Combine
import MouseCraftCore
import ServiceManagement

/// Observable settings, persisted as JSON in ~/Library/Application Support/MouseCraft/config.json.
final class ConfigStore: ObservableObject {
    @Published var config: AppConfig {
        didSet {
            guard config != oldValue else { return }
            onChange?(config)
            scheduleSave()
        }
    }

    var onChange: ((AppConfig) -> Void)?

    let fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("MouseCraft", isDirectory: true).appendingPathComponent("config.json")
    }()

    private var pendingSave: DispatchWorkItem?

    init() {
        config = AppConfig()
        if let data = try? Data(contentsOf: fileURL) {
            do {
                config = try JSONDecoder().decode(AppConfig.self, from: data)
            } catch {
                // Keep the unreadable file for inspection, start from defaults.
                let backup = fileURL.deletingPathExtension().appendingPathExtension("invalid.json")
                try? FileManager.default.removeItem(at: backup)
                try? FileManager.default.moveItem(at: fileURL, to: backup)
                NSLog("MouseCraft: invalid config moved to \(backup.path): \(error)")
            }
        }
    }

    func resetToDefaults() {
        config = AppConfig()
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(config).write(to: fileURL, options: .atomic)
        } catch {
            NSLog("MouseCraft: could not save config: \(error)")
        }
    }
}

/// Live, non-persisted state shown in the UI.
final class LiveState: ObservableObject {
    @Published var accessibilityGranted = false
    @Published var tapRunning = false
    @Published var lastDetectedButton: Int?
    /// Name of another app that intercepts mouse buttons or scrolling, if any.
    @Published var conflictingApp: String?
    var conflictingAppURL: URL?
}

enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("MouseCraft: login item error: \(error)")
        }
    }
}

enum ConflictDetector {
    /// Finds another (non-Apple) app with an active event tap on scrolling or extra mouse buttons:
    /// it would modify the same events as MouseCraft and the two would fight (double reversal…).
    static func conflictingApp() -> NSRunningApplication? {
        var count: UInt32 = 0
        guard CGGetEventTapList(0, nil, &count) == .success, count > 0 else { return nil }
        var taps = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(count))
        guard CGGetEventTapList(count, &taps, &count) == .success else { return nil }

        let mouseEvents: [CGEventType] = [.scrollWheel, .otherMouseDown, .otherMouseUp, .otherMouseDragged]
        let mouseMask = mouseEvents.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        let ownPID = getpid()
        let ownBundleID = Bundle.main.bundleIdentifier

        for tap in taps.prefix(Int(count)) {
            guard tap.enabled, tap.options == .defaultTap, tap.tappingProcess != ownPID,
                  tap.eventsOfInterest & mouseMask != 0,
                  tap.eventsOfInterest != CGEventMask.max, // "all events" taps are usually shortcut tools
                  let app = NSRunningApplication(processIdentifier: tap.tappingProcess),
                  let id = app.bundleIdentifier, !id.hasPrefix("com.apple."), id != ownBundleID else { continue }
            return app
        }
        return nil
    }
}
