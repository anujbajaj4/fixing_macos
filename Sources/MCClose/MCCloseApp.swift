import SwiftUI
import ServiceManagement

// Entry point. A menu bar–only app: LSUIElement = YES in Info.plist, so no Dock icon.
@main
struct MCCloseApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = AppState.shared
    @StateObject private var desktops = DesktopNames.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent(state: state, desktops: desktops)
        } label: {
            // One thing only: the desktop's name, or an icon when there's no name to show.
            if state.trusted, let name = desktops.menuBarName {
                Text(name)
            } else {
                Image(systemName: state.trusted ? "xmark.rectangle" : "exclamationmark.triangle")
            }
        }
        .menuBarExtraStyle(.menu)
    }
}

struct MenuContent: View {
    @ObservedObject var state: AppState
    @ObservedObject var desktops: DesktopNames

    var body: some View {
        Text(state.headline)
        Text("In Mission Control, point at a window, then use its buttons or:")
        Text(Shortcut.summary)
        if let update = state.updateVersion {
            Button("Update to \(update)…") { state.installUpdate() }
        }
        if desktops.isOn && !desktops.desktops.isEmpty {
            Divider()
            Menu("Rename Desktop") {
                ForEach(desktops.desktops) { d in
                    Button(d.isActive ? "\(d.name) (this one)…" : "\(d.name)…") { desktops.askForName(d) }
                }
            }
        }
        Divider()
        if !state.trusted {
            Button("Set Up…") { AppDelegate.showWelcome() }
        }
        Button("Settings…") { AppDelegate.showSettings() }.keyboardShortcut(",")
        Divider()
        Button("Open Log") { NSWorkspace.shared.open(Log.url) }
        Button("Diagnose Mission Control…") { AppDelegate.diagnose() }
        Button("Check for Updates") { state.checkForUpdates(userInitiated: true) }
        if state.trusted {
            Button("Set Up…") { AppDelegate.showWelcome() }
        }
        Divider()
        Text("Version \(AppState.version)")
        Button("Quit Mission Control Fixed") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

// MARK: - State shared by the menu, the welcome window and the delegate

final class AppState: ObservableObject {
    static let shared = AppState()
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    static let bundleID = Bundle.main.bundleIdentifier ?? "io.github.anujbajaj4.MCClose"
    static let repo = "anujbajaj4/fixing_macos"
    /// The installer from the Pages mirror, or from the release if the mirror isn't reachable.
    static let installCommand = "(curl -fsSL --connect-timeout 10 https://anujbajaj4.github.io/fixing_macos/install.sh"
        + " || curl -fsSL --connect-timeout 10 https://github.com/\(repo)/releases/latest/download/install.sh) | /bin/bash"

    @Published var trusted = AX.isTrusted(prompt: false)
    @Published var missionControlOpen = false
    @Published var startAtLogin = SMAppService.mainApp.status == .enabled
    @Published var showCloseButton = !UserDefaults.standard.bool(forKey: "HideCloseButton")
    @Published var updateVersion: String? = UserDefaults.standard.string(forKey: "UpdateAvailable")
        .flatMap { Version.isNewer($0, than: AppState.version) ? $0 : nil }

    var onShowCloseButtonChange: ((Bool) -> Void)?
    @Published var buttonTheme = ButtonTheme(rawValue: UserDefaults.standard.string(forKey: "ButtonTheme") ?? "") ?? .system
    var onButtonThemeChange: ((ButtonTheme) -> Void)?

    func setButtonTheme(_ theme: ButtonTheme) {
        buttonTheme = theme
        onButtonThemeChange?(theme)
    }

    /// Buttons ride in and out with the windows (Settings ▸ "Move buttons with the windows").
    static var moveWithWindows: Bool { UserDefaults.standard.object(forKey: "MoveWithWindows") as? Bool ?? true }
    @Published var moveWithWindows = AppState.moveWithWindows

    func setMoveWithWindows(_ on: Bool) {
        moveWithWindows = on
        UserDefaults.standard.set(on, forKey: "MoveWithWindows")
    }

    /// Which buttons show on each window, in order (Settings ▸ Buttons).
    static var buttonConfig: ButtonConfig { ButtonConfig(serialized: UserDefaults.standard.stringArray(forKey: "Buttons")) }
    @Published var buttons = AppState.buttonConfig
    var onButtonsChange: (() -> Void)?

    func setButtons(_ config: ButtonConfig) {
        buttons = config
        UserDefaults.standard.set(config.serialized, forKey: "Buttons")
        onButtonsChange?()
    }

    /// Shortcuts switched off in Settings.
    @Published var disabledShortcuts = Set(UserDefaults.standard.stringArray(forKey: "DisabledShortcuts") ?? [])

    func isShortcutEnabled(_ action: WindowAction) -> Bool { !disabledShortcuts.contains(action.rawValue) }

    func setShortcut(_ action: WindowAction, enabled: Bool) {
        if enabled { disabledShortcuts.remove(action.rawValue) } else { disabledShortcuts.insert(action.rawValue) }
        UserDefaults.standard.set(Array(disabledShortcuts).sorted(), forKey: "DisabledShortcuts")
    }

    var headline: String {
        if !trusted { return "Needs Accessibility permission" }
        return missionControlOpen ? "Mission Control is open" : "Mission Control Fixed is on"
    }

    func setShowCloseButton(_ on: Bool) {
        showCloseButton = on
        onShowCloseButtonChange?(on)
    }

    func setStartAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            Log.write("Start at Login \(on ? "on" : "off") failed: \(error.localizedDescription)")
        }
        startAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// Opens System Settings at Accessibility and adds Mission Control Fixed to the list (switched off).
    func requestAccessibility() {
        _ = AX.isTrusted(prompt: true)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Each new build has a new signature, and macOS keeps the old, now-useless entry
    /// switched on. Removing it lets macOS ask again for this build.
    func resetAccessibility() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        p.arguments = ["reset", "Accessibility", AppState.bundleID]
        try? p.run()
        p.waitUntilExit()
        Log.write("tccutil reset Accessibility exited \(p.terminationStatus)")
        requestAccessibility()
    }

    // MARK: Update check (GitHub, at most once every 30 days)

    func checkForUpdates(userInitiated: Bool = false) {
        let defaults = UserDefaults.standard
        if !userInitiated, let last = defaults.object(forKey: "LastUpdateCheck") as? Date,
           Date().timeIntervalSince(last) < 30 * 24 * 3600 { return }

        guard let url = URL(string: "https://api.github.com/repos/\(AppState.repo)/releases/latest") else { return }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: request) { data, _, _ in
            let tag = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["tag_name"] as? String
            DispatchQueue.main.async {
                guard let tag else {
                    // Offline or rate-limited: try again next launch, don't stamp.
                    if userInitiated { Self.alert("Couldn't check for updates", "Check your internet connection and try again.") }
                    return
                }
                defaults.set(Date(), forKey: "LastUpdateCheck")
                let latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
                if Version.isNewer(latest, than: AppState.version) {
                    let isNew = defaults.string(forKey: "UpdateAvailable") != latest
                    defaults.set(latest, forKey: "UpdateAvailable")
                    self.updateVersion = latest
                    Log.write("update available: \(latest)")
                    if userInitiated || isNew {
                        self.offerUpdate(latest)
                    }
                } else {
                    defaults.removeObject(forKey: "UpdateAvailable")
                    self.updateVersion = nil
                    if userInitiated { Self.alert("Mission Control Fixed is up to date", "You have version \(AppState.version), the latest.") }
                }
            }
        }.resume()
    }

    private func offerUpdate(_ latest: String) {
        let alert = NSAlert()
        alert.messageText = "Mission Control Fixed \(latest) is available"
        alert.informativeText = "You have \(AppState.version). Updating takes a few seconds and reopens Mission Control Fixed."
        alert.addButton(withTitle: "Update")
        alert.addButton(withTitle: "Later")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { installUpdate() }
    }

    private var updating = false
    /// Set by the app delegate: stop handling input before this copy is replaced.
    var beforeUpdate: (() -> Void)?

    /// Runs the same one-line installer as a first install, then quits. The installer
    /// replaces the app and opens the new version. This copy gets out of the way first:
    /// it removes its event tap and quits, so it can't stall the keyboard and mouse
    /// while its files and permission are being replaced (that lagged a user's Mac in 1.0.0).
    func installUpdate() {
        guard !updating else { return }   // one update at a time
        updating = true
        Log.write("installing update: removing input handling and quitting; the installer reopens Mission Control Fixed")
        beforeUpdate?()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", "sleep 1; (" + AppState.installCommand + ") >> \"$HOME/Library/Logs/MCClose-update.log\" 2>&1"]
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch {
            updating = false
            Self.alert("Update failed to start", "Paste this into Terminal instead:\n\n\(AppState.installCommand)")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NSApp.terminate(nil) }
    }

    static func alert(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

// MARK: - App delegate: wires the pieces together

final class AppDelegate: NSObject, NSApplicationDelegate {
    private static weak var current: AppDelegate?
    private let watcher = MissionControlWatcher()
    private let keyTap = KeyTap()
    private let overlay = WindowButtonsOverlay()
    private let labels = DesktopLabels()
    private var permissionTimer: Timer?
    private var started = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.current = self
        let state = AppState.shared
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        Log.write("Mission Control Fixed \(AppState.version) launched on macOS \(os); Accessibility \(state.trusted ? "granted" : "not granted")")

        state.beforeUpdate = { [weak self] in
            self?.keyTap.shutDown()
            self?.overlay.stop()
            self?.labels.stop()
        }
        DesktopNames.shared.startWatching()
        state.onButtonThemeChange = { [weak self] theme in self?.overlay.theme = theme }
        state.onButtonsChange = { [weak self] in self?.overlay.reloadButtons() }
        state.onShowCloseButtonChange = { [weak self] on in
            guard let self else { return }
            self.overlay.showButtons = on
        }

        if state.trusted {
            startEverything()
        } else {
            AppDelegate.showWelcome()
        }
        // Keep an eye on the permission: it can be granted, or revoked, at any time.
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.checkPermission()
        }
        state.checkForUpdates()
    }

    private func checkPermission() {
        let state = AppState.shared
        let trusted = AX.isTrusted(prompt: false)
        if trusted != state.trusted {
            state.trusted = trusted
            Log.write("Accessibility permission \(trusted ? "granted" : "removed")")
        }
        if trusted && !started { startEverything() }
    }

    private func startEverything() {
        guard !started else { return }
        started = true

        // Shortcuts act only while Mission Control is open and the pointer is on a window.
        keyTap.isActive = { [weak self] in self?.watcher.isActive ?? false }
        keyTap.isShortcutEnabled = { AppState.shared.isShortcutEnabled($0) }
        keyTap.isPointerOnThumbnail = { [weak self] in self?.overlay.isPointerOnThumbnail() ?? false }
        keyTap.onShortcut = { action in WindowCloser.performUnderMouse(action) }
        // Clicks on the buttons are caught by the tap: Mission Control would take them otherwise.
        keyTap.buttonAt = { [weak self] point, option in self?.overlay.button(at: point, optionHeld: option) }
        keyTap.onButton = { [weak self] action in self?.overlay.perform(action) }
        keyTap.isTyping = { [weak self] in self?.labels.isEditing ?? false }
        keyTap.onType = { [weak self] key, kind in self?.labels.type(key, as: kind) }
        if !keyTap.start() {
            // The permission can take a moment to apply to a running app; try again shortly.
            started = false
            return
        }

        // Track thumbnails (and show the buttons) while Mission Control is open.
        watcher.onChange = { [weak self] active in
            AppState.shared.missionControlOpen = active
            // Input handling is on only while Mission Control is open.
            self?.keyTap.setEnabled(active)
            if active { self?.overlay.start(); self?.labels.start() } else { self?.overlay.leave(); self?.labels.stop() }
        }
        watcher.start()
    }

    static func diagnose() {
        guard let d = current else { return }
        Diagnostics.run(watcherActive: { [weak d] in d?.watcher.isActive ?? false },
                        watcherSource: { [weak d] in d?.watcher.lastSource ?? "" })
    }

    static func showSettings() {
        AppWindow.settings.show { close in SettingsView(state: AppState.shared, close: close) }
    }

    static func showWelcome() {
        AppWindow.welcome.show { close in WelcomeView(state: AppState.shared, close: close) }
    }
}

// MARK: - Windows hosted in AppKit (SwiftUI Window scenes don't open reliably in menu-bar apps)

final class AppWindow {
    static let welcome = AppWindow(title: "Welcome to Mission Control Fixed")
    static let settings = AppWindow(title: "Mission Control Fixed Settings")
    private let title: String
    private var window: NSWindow?
    init(title: String) { self.title = title }

    func show<Content: View>(_ content: (_ close: @escaping () -> Void) -> Content) {
        if window?.isVisible != true {
            let hosting = NSHostingController(rootView: content { [weak self] in self?.window?.close() })
            hosting.sizingOptions = .preferredContentSize
            let window = NSWindow(contentViewController: hosting)
            window.title = title
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        if #available(macOS 14, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()   // macOS 14+ won't take focus from Terminal; this still puts it on top
    }
}

struct WelcomeView: View {
    @ObservedObject var state: AppState
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Control windows from Mission Control")
                .font(.title2.bold())
            Text("Open Mission Control: every window gets its own buttons in its corner, just like its title bar: close, minimize, full screen, and zoom (+ fills the screen without a separate space; Option-clicking green does the same).")
                .fixedSize(horizontal: false, vertical: true)
            if DesktopNames.isSupported {
                Text("Name your desktops too: move the pointer to the top of Mission Control, click “Desktop 1” and type.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Shortcuts: " + Shortcut.summary)
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 14) {
                GridRow {
                    StepIcon(done: state.trusted)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Allow Accessibility").bold()
                        if state.trusted {
                            Text("Done. Mission Control Fixed can see Mission Control and close windows.")
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text("In System Settings, switch on Mission Control Fixed under Privacy & Security ▸ Accessibility. This step ticks by itself.")
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack {
                                Button("Open Accessibility Settings") { state.requestAccessibility() }
                                    .keyboardShortcut(.defaultAction)
                                Button("Reset Permission") { state.resetAccessibility() }
                                    .help("Use this if Mission Control Fixed is already switched on but this step doesn't tick.")
                            }
                            Text("Already switched on but no tick? Click Reset Permission, then switch it on again.")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                GridRow {
                    StepIcon(done: state.startAtLogin)
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("Start Mission Control Fixed when I log in", isOn: Binding(
                            get: { state.startAtLogin }, set: { state.setStartAtLogin($0) }))
                            .bold()
                        Text("Optional. You can change this later in Settings.")
                            .foregroundStyle(.secondary)
                    }
                }
                GridRow {
                    Image(systemName: "rectangle.3.group").frame(width: 20)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Try it").bold()
                        Text("Press F3 or swipe up with three fingers, point at a window, click a button or press ⌘M.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Divider()
            HStack(alignment: .top) {
                Image(systemName: "xmark.rectangle")
                Text(DesktopNames.shared.isOn && DesktopNames.shared.showInMenuBar
                     ? "Your desktop's name at the top right of the menu bar is Mission Control Fixed: click it for the menu. If you can't see it, the notch may be hiding it."
                     : "Mission Control Fixed lives in the menu bar at the top right. If you can't see it, the notch may be hiding it.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(state.trusted ? "Done" : "Later") { close() }
            }
        }
        .padding(24)
        .frame(width: 460)
    }
}

private struct StepIcon: View {
    let done: Bool
    var body: some View {
        Image(systemName: done ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(done ? Color.green : Color.secondary)
            .frame(width: 20)
    }
}
