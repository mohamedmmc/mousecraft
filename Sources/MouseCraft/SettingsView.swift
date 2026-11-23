import AppKit
import MouseCraftCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Labels

extension MouseAction {
    var label: String {
        switch self {
        case .doNothing: return "Ne rien faire"
        case .native: return "Clic normal"
        case .back: return "Page précédente"
        case .forward: return "Page suivante"
        case .missionControl: return "Mission Control"
        case .appExpose: return "Fenêtres de l'app (App Exposé)"
        case .showDesktop: return "Afficher le bureau"
        case .launchpad: return "Launchpad / Apps"
        case .spaceLeft: return "Espace de gauche"
        case .spaceRight: return "Espace de droite"
        case .lookUp: return "Définition (Look Up)"
        case .spotlight: return "Spotlight"
        case .smartZoom: return "Zoom intelligent"
        case .middleClick: return "Clic du milieu"
        case .commandClick: return "⌘-clic (lien dans un nouvel onglet)"
        case .playPause: return "Lecture / Pause"
        case .nextTrack: return "Piste suivante"
        case .previousTrack: return "Piste précédente"
        case .volumeUp: return "Volume +"
        case .volumeDown: return "Volume −"
        case .mute: return "Couper le son"
        case .keyboardShortcut: return "Raccourci clavier…"
        case .openApp: return "Ouvrir une application…"
        }
    }
}

// MARK: - Root

struct SettingsView: View {
    @ObservedObject var store: ConfigStore
    @ObservedObject var live: LiveState
    var openAccessibility: () -> Void
    var openConflictingApp: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if !live.accessibilityGranted {
                Banner(icon: "lock.shield", color: .orange,
                       text: "MouseCraft a besoin de l'autorisation Accessibilité pour lire et modifier la souris. Ouvrez Réglages Système › Confidentialité et sécurité › Accessibilité et activez MouseCraft.",
                       buttonTitle: "Ouvrir les réglages", action: openAccessibility)
            }
            if let other = live.conflictingApp {
                Banner(icon: "exclamationmark.triangle", color: .yellow,
                       text: "« \(other) » intercepte aussi la molette ou les boutons de la souris : les deux apps vont se contredire (scroll inversé deux fois…). Désactivez-la ou quittez-la.",
                       buttonTitle: "Ouvrir \(other)", action: openConflictingApp)
            }
            TabView {
                ScrollTab(scroll: $store.config.scroll)
                    .tabItem { Label("Défilement", systemImage: "scroll") }
                ButtonsTab(buttons: $store.config.buttons, gestures: $store.config.gestures,
                           lastDetected: live.lastDetectedButton)
                    .tabItem { Label("Boutons", systemImage: "computermouse") }
                AppsTab(excluded: $store.config.excludedApps, smoothDisabled: $store.config.smoothDisabledApps)
                    .tabItem { Label("Applications", systemImage: "square.grid.2x2") }
                GeneralTab(store: store, live: live, openAccessibility: openAccessibility)
                    .tabItem { Label("Général", systemImage: "gearshape") }
            }
            .padding(12)
        }
        .frame(minWidth: 580, minHeight: 560)
    }
}

struct Banner: View {
    let icon: String
    let color: Color
    let text: String
    let buttonTitle: String
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundColor(color).font(.title2)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button(buttonTitle, action: action)
        }
        .padding(12)
        .background(color.opacity(0.15))
    }
}

// MARK: - Scroll tab

struct ScrollTab: View {
    @Binding var scroll: ScrollConfig

    var body: some View {
        Form {
            Section {
                Toggle("Inverser la molette verticale de la souris", isOn: $scroll.reverseVertical)
                Toggle("Inverser le défilement horizontal de la souris", isOn: $scroll.reverseHorizontal)
                Toggle("Inverser aussi le trackpad et la Magic Mouse", isOn: $scroll.reverseTrackpad)
            } header: {
                Text("Sens du défilement")
            } footer: {
                Text("Indépendant du réglage « Défilement naturel » de macOS : vous pouvez avoir un sens pour la souris et un autre pour le trackpad.")
                    .font(.caption).foregroundColor(.secondary)
            }

            Section("Fluidité et vitesse") {
                Toggle("Défilement fluide", isOn: $scroll.smooth)
                SliderRow(title: "Vitesse", value: $scroll.speed, range: 0.3...3, format: "×%.1f")
                SliderRow(title: "Douceur de l'animation", value: $scroll.smoothness, range: 0.08...0.5, format: "%.2f s")
                    .disabled(!scroll.smooth)
                Toggle("Accélérer quand la molette tourne vite", isOn: $scroll.acceleration)
                    .disabled(!scroll.smooth)
                SliderRow(title: "Force de l'accélération", value: $scroll.accelerationStrength, range: 0.2...2, format: "%.1f")
                    .disabled(!scroll.smooth || !scroll.acceleration)
            }

            Section {
                ModifierPicker(title: "Défilement horizontal", selection: $scroll.horizontalModifier)
                ModifierPicker(title: "Défilement précis (lent)", selection: $scroll.preciseModifier)
                ModifierPicker(title: "Zoom avant / arrière", selection: $scroll.zoomModifier)
            } header: {
                Text("Touches + molette")
            } footer: {
                Text("Maintenez la touche choisie pendant que vous tournez la molette.")
                    .font(.caption).foregroundColor(.secondary)
            }

            Section("Défiler en glissant (bouton maintenu)") {
                SliderRow(title: "Vitesse", value: $scroll.dragScrollSpeed, range: 0.5...6, format: "×%.1f")
                Picker("Style", selection: $scroll.dragScrollGrabStyle) {
                    Text("Attraper la page (comme une main)").tag(true)
                    Text("Comme la molette").tag(false)
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let format: String

    var body: some View {
        LabeledContent(title) {
            HStack {
                Slider(value: $value, in: range)
                Text(String(format: format, value))
                    .monospacedDigit()
                    .frame(width: 56, alignment: .trailing)
            }
        }
    }
}

struct ModifierPicker: View {
    let title: String
    @Binding var selection: ModifierKey

    var body: some View {
        Picker(title, selection: $selection) {
            ForEach(ModifierKey.allCases) { Text($0.label).tag($0) }
        }
    }
}

// MARK: - Buttons tab

struct ButtonsTab: View {
    @Binding var buttons: [ButtonMapping]
    @Binding var gestures: GestureConfig
    let lastDetected: Int?

    var body: some View {
        Form {
            Section {
                LabeledContent("Dernier bouton détecté") {
                    if let b = lastDetected {
                        Text(ButtonMapping.displayName(for: b)).bold()
                    } else {
                        Text("Appuyez sur un bouton de la souris…").foregroundColor(.secondary)
                    }
                }
                if let b = lastDetected, !buttons.contains(where: { $0.button == b }) {
                    Button("Configurer « \(ButtonMapping.displayName(for: b)) »") {
                        buttons.append(ButtonMapping(button: b))
                    }
                }
            } footer: {
                Text("Les clics gauche et droit ne sont jamais modifiés. Les boutons 4 et 5 sont les boutons latéraux de la plupart des souris.")
                    .font(.caption).foregroundColor(.secondary)
            }

            ForEach($buttons) { $mapping in
                ButtonSection(mapping: $mapping) {
                    buttons.removeAll { $0.button == mapping.button }
                }
            }

            Section {
                SliderRow(title: "Changer d'Espace / d'app", value: $gestures.spacesSpeed, range: 0.3...1.5, format: "×%.2f")
                SliderRow(title: "Mission Control / App Exposé", value: $gestures.missionControlSpeed, range: 0.2...1.5, format: "×%.2f")
            } header: {
                Text("Vitesse des gestes fluides (maintenir + glisser)")
            } footer: {
                Text("Plus bas = il faut déplacer la souris plus loin, le mouvement est plus doux. À ×1, l'Espace suit exactement le pointeur.")
                    .font(.caption).foregroundColor(.secondary)
            }

            Section {
                Button("Rétablir les boutons par défaut") { buttons = AppConfig.defaultButtons }
            }
        }
        .formStyle(.grouped)
    }
}

struct ButtonSection: View {
    @Binding var mapping: ButtonMapping
    let onRemove: () -> Void

    var body: some View {
        Section {
            ActionPicker(title: "Clic", action: $mapping.click, allowNative: true)
            ActionPicker(title: "Double-clic", action: $mapping.doubleClick, allowNative: false)
            ActionPicker(title: "Maintenir", action: $mapping.hold, allowNative: false)
            Picker("Maintenir et glisser", selection: $mapping.dragMode) {
                ForEach(DragMode.allCases) { Text($0.label).tag($0) }
            }
            if mapping.dragMode == .gestures {
                ActionPicker(title: "   ↑ Vers le haut", action: $mapping.dragUp, allowNative: false)
                ActionPicker(title: "   ↓ Vers le bas", action: $mapping.dragDown, allowNative: false)
                Toggle("   ← → Changer d'Espace / d'app plein écran en douceur (comme le trackpad)",
                       isOn: $mapping.smoothSpaces)
                if mapping.smoothSpaces {
                    Picker("   Sens", selection: $mapping.spacesFollowMouse) {
                        Text("L'écran suit la souris").tag(true)
                        Text("Inversé").tag(false)
                    }
                } else {
                    ActionPicker(title: "   ← Vers la gauche", action: $mapping.dragLeft, allowNative: false)
                    ActionPicker(title: "   → Vers la droite", action: $mapping.dragRight, allowNative: false)
                }
            }
        } header: {
            HStack {
                Text(mapping.displayName)
                Spacer()
                Button(role: .destructive, action: onRemove) {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Ne plus modifier ce bouton")
            }
        }
    }
}

struct ActionPicker: View {
    let title: String
    @Binding var action: MouseAction
    let allowNative: Bool

    private var options: [MouseAction] {
        MouseAction.simpleActions.filter { allowNative || $0 != .native }
    }

    private var kind: Binding<String> {
        Binding(
            get: { action.typeName },
            set: { newKind in
                switch newKind {
                case "keyboardShortcut":
                    if case .keyboardShortcut = action { return }
                    action = .keyboardShortcut(keyCode: KeyboardLayout.unsetKeyCode, modifiers: 0)
                case "openApp":
                    if let path = Self.chooseApp() { action = .openApp(path: path) }
                default:
                    if let simple = MouseAction.simpleActions.first(where: { $0.typeName == newKind }) {
                        action = simple
                    }
                }
            })
    }

    var body: some View {
        LabeledContent(title) {
            HStack {
                Picker(title, selection: kind) {
                    ForEach(options, id: \.typeName) { Text($0.label).tag($0.typeName) }
                    Divider()
                    Text("Raccourci clavier…").tag("keyboardShortcut")
                    Text("Ouvrir une application…").tag("openApp")
                }
                .labelsHidden()
                .fixedSize()

                if case let .keyboardShortcut(keyCode, modifiers) = action {
                    ShortcutRecorder(keyCode: keyCode, modifiers: modifiers) { code, mods in
                        action = .keyboardShortcut(keyCode: code, modifiers: mods)
                    }
                }
                if case let .openApp(path) = action {
                    Text(FileManager.default.displayName(atPath: path))
                        .lineLimit(1)
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    static func chooseApp() -> String? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Choisir"
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}

struct ShortcutRecorder: View {
    let keyCode: UInt16
    let modifiers: UInt64
    let onChange: (UInt16, UInt64) -> Void

    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button(recording ? "Tapez le raccourci…" : KeyboardLayout.describe(keyCode: keyCode, modifiers: modifiers)) {
            recording ? stop() : start()
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { // Escape cancels
                stop()
                return nil
            }
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            onChange(event.keyCode, UInt64(mods.rawValue))
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }
}

// MARK: - Apps tab

struct AppsTab: View {
    @Binding var excluded: [String]
    @Binding var smoothDisabled: [String]

    var body: some View {
        Form {
            AppListSection(title: "MouseCraft désactivé dans ces apps",
                           footer: "Utile pour les jeux, logiciels de 3D ou de dessin qui gèrent eux-mêmes la souris.",
                           bundleIDs: $excluded)
            AppListSection(title: "Défilement fluide désactivé dans ces apps",
                           footer: "Le sens du défilement et les boutons restent actifs dans ces apps.",
                           bundleIDs: $smoothDisabled)
        }
        .formStyle(.grouped)
    }
}

struct AppListSection: View {
    let title: String
    let footer: String
    @Binding var bundleIDs: [String]

    var body: some View {
        Section {
            if bundleIDs.isEmpty {
                Text("Aucune application").foregroundColor(.secondary)
            }
            ForEach(bundleIDs, id: \.self) { id in
                HStack {
                    AppLabel(bundleID: id)
                    Spacer()
                    Button(role: .destructive) {
                        bundleIDs.removeAll { $0 == id }
                    } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless)
                }
            }
            Button("Ajouter une application…") {
                guard let path = ActionPicker.chooseApp(),
                      let id = Bundle(path: path)?.bundleIdentifier,
                      !bundleIDs.contains(id) else { return }
                bundleIDs.append(id)
            }
        } header: {
            Text(title)
        } footer: {
            Text(footer).font(.caption).foregroundColor(.secondary)
        }
    }
}

struct AppLabel: View {
    let bundleID: String

    var body: some View {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        HStack {
            if let url {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable().frame(width: 18, height: 18)
                Text(FileManager.default.displayName(atPath: url.path))
            } else {
                Text(bundleID)
            }
        }
    }
}

// MARK: - General tab

struct GeneralTab: View {
    @ObservedObject var store: ConfigStore
    @ObservedObject var live: LiveState
    var openAccessibility: () -> Void

    @State private var launchAtLogin = LoginItem.isEnabled

    var body: some View {
        Form {
            Section {
                Toggle("Activer MouseCraft", isOn: $store.config.enabled)
                Toggle("Lancer MouseCraft à l'ouverture de session", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { LoginItem.set($0) }
            }

            Section("État") {
                LabeledContent("Autorisation Accessibilité") {
                    if live.accessibilityGranted {
                        Label("Accordée", systemImage: "checkmark.circle.fill").foregroundColor(.green)
                    } else {
                        Button("Ouvrir les réglages", action: openAccessibility)
                    }
                }
                LabeledContent("Interception de la souris") {
                    Text(live.tapRunning ? "En marche" : "Arrêtée")
                        .foregroundColor(live.tapRunning ? .green : .secondary)
                }
            }

            Section("Réglages") {
                Button("Afficher le fichier de configuration") {
                    store.saveNow()
                    NSWorkspace.shared.activateFileViewerSelecting([store.fileURL])
                }
                Button("Tout réinitialiser", role: .destructive) { store.resetToDefaults() }
            }

            Section {
                Text("MouseCraft — app personnelle pour souris sur macOS.")
                    .font(.caption).foregroundColor(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
