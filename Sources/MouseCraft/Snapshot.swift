import AppKit
import MouseCraftCore
import SwiftUI

/// Developer helper: `MouseCraft --snapshot <folder>` renders each settings tab to a PNG and exits.
/// Uses default settings and touches nothing on disk except the output folder.
enum Snapshot {
    static func run(outputDirectory: String) {
        let config = AppConfig()
        let pages: [(String, AnyView)] = [
            ("1-defilement", AnyView(ScrollTab(scroll: .constant(config.scroll)))),
            ("2-boutons", AnyView(ButtonsTab(buttons: .constant(config.buttons), gestures: .constant(config.gestures),
                                             lastDetected: 3))),
            ("3-applications", AnyView(AppsTab(excluded: .constant(["com.apple.Safari"]), smoothDisabled: .constant([])))),
        ]
        let url = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

        for (name, view) in pages {
            let size = NSSize(width: 620, height: 1500)
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
            host.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            host.cacheDisplay(in: host.bounds, to: rep)
            let file = url.appendingPathComponent("\(name).png")
            try? rep.representation(using: .png, properties: [:])?.write(to: file)
            print(file.path)
        }
    }
}
