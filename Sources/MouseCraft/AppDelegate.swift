import AppKit
import Carbon.HIToolbox
import MouseCraftCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let store = ConfigStore()
    let live = LiveState()
    private let engine = InputEngine.shared
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var permissionTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        KeyboardLayout.refresh()
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil, queue: .main) { _ in KeyboardLayout.refresh() }

        engine.update(config: store.config)
        store.onChange = { [weak self] config in
            self?.engine.update(config: config)
            self?.updateStatusIcon()
        }
        engine.onButtonDetected = { [weak self] button in self?.live.lastDetectedButton = button }

        engine.setFrontmostApp(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.engine.setFrontmostApp(app?.bundleIdentifier)
        }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.refreshConflict() }
        }

        setUpStatusItem()
        refreshConflict()
        // Other apps can install their event tap at any time: check again regularly (cheap call).
        Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.refreshConflict() }
        startWhenPermitted(prompt: true)

        if !live.accessibilityGranted { showSettings() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.saveNow()
    }

    /// Re-opening the app from Finder/Spotlight shows the settings (there is no Dock icon).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    // MARK: Permission

    private func startWhenPermitted(prompt: Bool) {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        live.accessibilityGranted = trusted
        if trusted, engine.start() {
            live.tapRunning = true
            permissionTimer?.invalidate()
            permissionTimer = nil
            updateStatusIcon()
            return
        }
        updateStatusIcon()
        guard permissionTimer == nil else { return }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.startWhenPermitted(prompt: false)
        }
    }

    func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    private func refreshConflict() {
        let app = ConflictDetector.conflictingApp()
        let name = app.map { $0.localizedName ?? $0.bundleIdentifier ?? "?" }
        if live.conflictingApp != name { live.conflictingApp = name }
        live.conflictingAppURL = app?.bundleURL
    }

    // MARK: Status item

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateStatusIcon()
    }

    private func updateStatusIcon() {
        guard let button = statusItem?.button else { return }
        let active = store.config.enabled && live.tapRunning
        let symbol = active ? "computermouse.fill" : "computermouse"
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "MouseCraft")
        button.appearsDisabled = !active
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let status: String
        if !live.accessibilityGranted {
            status = "⚠︎ Autorisation Accessibilité requise"
        } else if !store.config.enabled {
            status = "En pause"
        } else {
            status = "Actif"
        }
        let header = NSMenuItem(title: "MouseCraft — \(status)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        if let other = live.conflictingApp {
            let warning = NSMenuItem(title: "⚠︎ « \(other) » modifie aussi la souris", action: #selector(showConflictingApp), keyEquivalent: "")
            warning.target = self
            menu.addItem(warning)
        }
        if !live.accessibilityGranted {
            let item = NSMenuItem(title: "Ouvrir les réglages d'Accessibilité…", action: #selector(openAccessibilityFromMenu), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let toggle = NSMenuItem(title: "Activer MouseCraft", action: #selector(toggleEnabled), keyEquivalent: "")
        toggle.target = self
        toggle.state = store.config.enabled ? .on : .off
        menu.addItem(toggle)

        let reverse = NSMenuItem(title: "Inverser la molette", action: #selector(toggleReverse), keyEquivalent: "")
        reverse.target = self
        reverse.state = store.config.scroll.reverseVertical ? .on : .off
        menu.addItem(reverse)

        let smooth = NSMenuItem(title: "Défilement fluide", action: #selector(toggleSmooth), keyEquivalent: "")
        smooth.target = self
        smooth.state = store.config.scroll.smooth ? .on : .off
        menu.addItem(smooth)

        if let middle = store.config.mapping(for: 2), middle.dragMode == .gestures, middle.smoothSpaces {
            let follow = NSMenuItem(title: "Bouton du milieu + glisser : l'écran suit la souris",
                                    action: #selector(toggleSwipeDirection), keyEquivalent: "")
            follow.target = self
            follow.state = middle.spacesFollowMouse ? .on : .off
            menu.addItem(follow)
        }

        menu.addItem(.separator())

        let settings = NSMenuItem(title: "Réglages…", action: #selector(showSettingsFromMenu), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        let quit = NSMenuItem(title: "Quitter MouseCraft", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    @objc private func toggleEnabled() { store.config.enabled.toggle() }
    @objc private func toggleReverse() { store.config.scroll.reverseVertical.toggle() }
    @objc private func toggleSmooth() { store.config.scroll.smooth.toggle() }

    @objc private func toggleSwipeDirection() {
        guard let i = store.config.buttons.firstIndex(where: { $0.button == 2 }) else { return }
        store.config.buttons[i].spacesFollowMouse.toggle()
    }
    @objc private func showSettingsFromMenu() { showSettings() }
    @objc private func openAccessibilityFromMenu() { openAccessibilitySettings() }

    @objc private func showConflictingApp() {
        if let url = live.conflictingAppURL {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    // MARK: Settings window

    func showSettings() {
        if settingsWindow == nil {
            let view = SettingsView(store: store, live: live,
                                    openAccessibility: { [weak self] in self?.openAccessibilitySettings() },
                                    openConflictingApp: { [weak self] in self?.showConflictingApp() })
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 620),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = "MouseCraft"
            window.contentView = NSHostingView(rootView: view)
            window.isReleasedWhenClosed = false
            window.center()
            window.setFrameAutosaveName("MouseCraftSettings")
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}
