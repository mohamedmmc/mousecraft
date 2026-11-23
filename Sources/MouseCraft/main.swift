import AppKit

let app = NSApplication.shared
let arguments = CommandLine.arguments

if let index = arguments.firstIndex(of: "--snapshot") {
    let folder = arguments.dropFirst(index + 1).first ?? "snapshots"
    Snapshot.run(outputDirectory: folder)
    exit(0)
}

if let index = arguments.firstIndex(of: "--test-swipe") {
    // Diagnostic: `open -n MouseCraft.app --args --test-swipe left|right <result-file>`
    let rest = Array(arguments.dropFirst(index + 1))
    SwipeSelfTest.run(direction: rest.first ?? "left", output: rest.dropFirst().first)
    exit(0)
}

let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory) // menu bar app, no Dock icon
app.run()
