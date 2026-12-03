import Cocoa

// Names for desktops (Spaces): in Mission Control, where clicking a name edits it, and in the
// menu bar. macOS itself only has "Desktop 1", "Desktop 2"…

/// macOS's list of desktops. There's no public way to read it, so this uses private, read-only
/// calls, looked up at run time: if a macOS drops them, the feature is simply off.
enum Spaces {
    struct Space {
        let id: UInt64
        let key: String        // its UUID, which survives reordering and restarts
        let number: Int?       // the N in "Desktop N"; nil for full-screen apps
        let isCurrent: Bool    // showing on its display
    }
    struct Display { let uuid: String; let spaces: [Space] }

    private typealias ConnectionFn = @convention(c) () -> Int32
    private typealias DisplaySpacesFn = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias ActiveSpaceFn = @convention(c) (Int32) -> UInt64
    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) }   // RTLD_DEFAULT
    }
    private static let connection = symbol("CGSMainConnectionID", as: ConnectionFn.self)
    private static let displaySpaces = symbol("CGSCopyManagedDisplaySpaces", as: DisplaySpacesFn.self)
    private static let activeSpace = symbol("CGSGetActiveSpace", as: ActiveSpaceFn.self)

    static func displays() -> [Display] {
        guard let connection, let displaySpaces,
              let raw = displaySpaces(connection())?.takeRetainedValue() as? [[String: Any]] else { return [] }
        var n = 0
        return raw.map { d in
            let current = ((d["Current Space"] as? [String: Any])?["id64"] as? NSNumber)?.uint64Value
            let spaces = (d["Spaces"] as? [[String: Any]] ?? []).map { s -> Space in
                let id = (s["id64"] as? NSNumber)?.uint64Value ?? 0
                let uuid = s["uuid"] as? String ?? ""
                var number: Int?
                if (s["type"] as? NSNumber)?.intValue == 0 { n += 1; number = n }
                return Space(id: id, key: uuid.isEmpty ? "id-\(id)" : uuid, number: number, isCurrent: id == current)
            }
            return Display(uuid: d["Display Identifier"] as? String ?? "", spaces: spaces)
        }
    }

    static var activeID: UInt64? {
        guard let connection, let activeSpace else { return nil }
        return activeSpace(connection())
    }
}

/// The saved names, and the desktops as the menu shows them.
final class DesktopNames: ObservableObject {
    static let shared = DesktopNames()
    /// Mission Control's Spaces bar is only understood as macOS 27 draws it.
    static let isSupported: Bool = { if #available(macOS 27, *) { return true } else { return false } }()

    struct Desktop: Identifiable, Equatable { let id: String; let number: Int; let name: String; let isActive: Bool }

    @Published private(set) var desktops: [Desktop] = []
    /// Settings ▸ Desktops.
    @Published private(set) var isOn = DesktopNames.isSupported && (UserDefaults.standard.object(forKey: "NameDesktops") as? Bool ?? true)
    @Published private(set) var showInMenuBar = UserDefaults.standard.object(forKey: "DesktopNameInMenuBar") as? Bool ?? true

    private var saved = UserDefaults.standard.dictionary(forKey: "DesktopNames") as? [String: String] ?? [:]

    /// Shown in the menu bar instead of the icon. nil: show the icon.
    /// A full-screen app has no desktop name, so the last desktop's stays.
    var menuBarName: String? {
        guard isOn, showInMenuBar else { return nil }
        return (desktops.first(where: \.isActive) ?? desktops.first { $0.id == lastActive })?.name
    }
    private var lastActive: String?

    func startWatching() {
        guard Self.isSupported else { return }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.refresh() }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.refresh() }
        refresh()
    }

    func refresh() {
        guard Self.isSupported else { return }
        let active = Spaces.activeID
        let now = Spaces.displays().flatMap(\.spaces).compactMap { s in
            s.number.map { Desktop(id: s.key, number: $0, name: name(s.key, number: $0), isActive: s.id == active) }
        }
        if let d = now.first(where: \.isActive) { lastActive = d.id }
        if now != desktops { desktops = now }
    }

    func savedName(_ key: String) -> String? { saved[key] }
    func name(_ key: String, number: Int) -> String { saved[key] ?? "Desktop \(number)" }

    func rename(_ key: String, to typed: String) {
        saved[key] = DesktopLabel.cleaned(typed)
        UserDefaults.standard.set(saved, forKey: "DesktopNames")
        refresh()
    }

    func setOn(_ on: Bool) {
        isOn = on
        UserDefaults.standard.set(on, forKey: "NameDesktops")
    }

    func setShowInMenuBar(_ on: Bool) {
        showInMenuBar = on
        UserDefaults.standard.set(on, forKey: "DesktopNameInMenuBar")
    }

    /// Rename from the menu.
    func askForName(_ d: Desktop) {
        let alert = NSAlert()
        alert.messageText = "Name for Desktop \(d.number)"
        alert.informativeText = "Leave it empty to go back to “Desktop \(d.number)”."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 230, height: 24))
        field.stringValue = saved[d.id] ?? ""
        field.placeholderString = "Desktop \(d.number)"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { rename(d.id, to: field.stringValue) }
    }
}

// MARK: - Labels in Mission Control

private final class LabelPanel: NSPanel {
    var view: LabelView { contentView as! LabelView }
    override var canBecomeKey: Bool { true }   // borderless windows refuse typing by default
}

private final class LabelView: NSView, NSTextFieldDelegate {
    static let font = NSFont.systemFont(ofSize: 13)
    static func width(of s: String) -> CGFloat { ceil((s as NSString).size(withAttributes: [.font: font]).width) }

    var text = "" { didSet { if text != oldValue { needsDisplay = true } } }
    var current = false { didSet { if current != oldValue { needsDisplay = true } } }
    var boxSize = NSSize.zero { didSet { if boxSize != oldValue { needsDisplay = true; needsLayout = true } } }
    var onClick: () -> Void = {}
    var onFinish: (_ save: Bool) -> Void = { _ in }
    private(set) var field: NSTextField?

    private var box: NSRect {
        NSRect(x: (bounds.width - boxSize.width) / 2, y: (bounds.height - boxSize.height) / 2,
               width: boxSize.width, height: boxSize.height)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { if field == nil { onClick() } }

    func beginEditing(_ value: String, placeholder: String) {
        let f = NSTextField(string: value)
        f.placeholderString = placeholder
        f.font = Self.font
        f.alignment = .center
        f.textColor = .white
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.appearance = NSAppearance(named: .darkAqua)
        f.cell?.isScrollable = true
        f.cell?.wraps = false
        f.delegate = self
        addSubview(f)
        field = f
        needsLayout = true
        needsDisplay = true
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(f)
        f.currentEditor()?.selectAll(nil)
    }

    func type(_ key: NSEvent, as kind: TypingKey) {
        guard let editor = field?.currentEditor() else { return }
        switch kind {
        case .type:      editor.keyDown(with: key)
        case .selectAll: editor.selectAll(nil)
        case .copy:      editor.copy(nil)
        case .paste:     editor.paste(nil)
        case .cut:       editor.cut(nil)
        case .ignore, .pass: break
        }
    }

    func endEditing() {
        guard let f = field else { return }
        field = nil
        f.delegate = nil
        window?.makeFirstResponder(nil)
        f.removeFromSuperview()
        needsDisplay = true
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(insertNewline(_:)), #selector(insertTab(_:)): onFinish(true)
        case #selector(cancelOperation(_:)): onFinish(false)
        default: return false
        }
        return true
    }

    override func layout() {
        super.layout()
        guard let f = field else { return }
        let h = f.intrinsicContentSize.height
        f.frame = NSRect(x: box.minX + 4, y: ((bounds.height - h) / 2).rounded(), width: box.width - 8, height: h)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: field != nil ? 0.15 : current ? 0.22 : 0.07, alpha: 1).setFill()
        NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6).fill()
        if field != nil {
            NSColor.systemBlue.setStroke()
            let ring = NSBezierPath(roundedRect: box.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5)
            ring.lineWidth = 2
            ring.stroke()
            return
        }
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: NSColor.white, .paragraphStyle: style]
        let h = ceil((text as NSString).size(withAttributes: attrs).height)
        (text as NSString).draw(in: NSRect(x: box.minX + 5, y: (bounds.height - h) / 2, width: box.width - 10, height: h),
                                withAttributes: attrs)
    }
}

/// Covers "Desktop N" in Mission Control's Spaces bar with the desktop's own name. Clicking one
/// edits it; the thumbnail above still switches desktops. Mission Control keeps the keyboard to
/// itself, so key presses arrive through the event tap (KeyTap), which only runs while it's open.
/// Like the window buttons, Mission Control is read in the background.
final class DesktopLabels {
    private struct Bar { let display: CGRect; let cells: [CGRect?] }

    private let names = DesktopNames.shared
    private let reader = DispatchQueue(label: "MCClose.desktops", qos: .userInteractive)
    private var lists: [(list: AXUIElement, display: CGRect)] = []   // only touched on `reader`
    private var reading = false
    private var timer: Timer?
    private var panels: [String: LabelPanel] = [:]   // by Space.key, so an edit stays with its desktop
    private var editing: Spaces.Space?
    private var logged = false

    var isEditing: Bool { editing != nil }

    /// Mission Control opened.
    func start() {
        guard names.isOn, timer == nil else { return }
        logged = false
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.read() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Mission Control closed: an unfinished edit is saved.
    func stop() {
        timer?.invalidate()
        timer = nil
        hide()
        reader.async { [weak self] in self?.lists = [] }
        names.refresh()   // desktops may have been added, removed or reordered
    }

    func type(_ key: NSEvent, as kind: TypingKey) {
        guard let editing else { return }
        panels[editing.key]?.view.type(key, as: kind)
    }

    // MARK: Internals

    private func hide() {
        finishEditing(save: true)
        panels.values.forEach { $0.orderOut(nil) }
    }

    private func read() {
        guard !reading else { return }
        reading = true
        reader.async { [weak self] in
            let bars = self?.readBars() ?? []
            DispatchQueue.main.async {
                guard let self else { return }
                self.reading = false
                guard self.timer != nil else { return }
                if bars.isEmpty { self.hide() } else { self.apply(bars) }
            }
        }
    }

    private func readBars() -> [Bar] {
        func child(_ el: AXUIElement, _ id: String) -> AXUIElement? {
            AX.elements(el, kAXChildrenAttribute).last { AX.string($0, kAXIdentifierAttribute) == id }
        }
        if lists.isEmpty {
            for group in WindowCloser.missionControlDisplayGroups() {
                if let bar = child(group, "mc.spaces"), let list = child(bar, "mc.spaces.list"), let f = AX.frame(group) {
                    lists.append((list, f))
                }
            }
        }
        let bars = lists.compactMap { l -> Bar? in
            let buttons = AX.elements(l.list, kAXChildrenAttribute)
            return buttons.isEmpty ? nil : Bar(display: l.display, cells: buttons.map { AX.frame($0) })
        }
        if bars.count != lists.count { lists = [] }   // Mission Control closed, or a display went away
        return bars
    }

    private func apply(_ bars: [Bar]) {
        let displays = Spaces.displays()
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        var used = Set<String>()
        for bar in bars {
            guard let display = match(bar.display, displays), display.spaces.count == bar.cells.count else { continue }
            for (i, space) in display.spaces.enumerated() {
                guard let number = space.number else { continue }   // full-screen apps keep their own title
                let isEditing = editing?.key == space.key
                let text = isEditing ? panels[space.key]?.view.field?.stringValue ?? "" : names.name(space.key, number: number)
                guard let l = DesktopLabel.layout(cells: bar.cells, index: i, displayTop: bar.display.minY,
                                                  textWidth: LabelView.width(of: text), editing: isEditing) else { continue }
                show(text, space: space, layout: l, mainHeight: mainHeight)
                used.insert(space.key)
            }
        }
        if let e = editing, !used.contains(e.key) { finishEditing(save: true) }
        for (key, panel) in panels where !used.contains(key) { panel.orderOut(nil) }
        if !logged && !used.isEmpty {
            logged = true
            Log.write("desktop names: \(used.count) labels in Mission Control")
        }
    }

    private func match(_ frame: CGRect, _ displays: [Spaces.Display]) -> Spaces.Display? {
        if displays.count == 1 { return displays[0] }
        var id = CGDirectDisplayID(), count: UInt32 = 0
        CGGetDisplaysWithPoint(CGPoint(x: frame.midX, y: frame.midY), 1, &id, &count)
        guard count > 0, let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        let s = CFUUIDCreateString(nil, uuid) as String
        return displays.first { $0.uuid == s } ?? (id == CGMainDisplayID() ? displays.first { $0.uuid == "Main" } : nil)
    }

    private func show(_ text: String, space: Spaces.Space, layout l: DesktopLabel.Layout, mainHeight: CGFloat) {
        let p = panels[space.key] ?? makePanel()
        panels[space.key] = p
        let v = p.view
        v.onClick = { [weak self] in self?.beginEditing(space) }
        v.onFinish = { [weak self] in self?.finishEditing(save: $0) }
        if v.field == nil { v.text = text }
        // Collapsed, macOS draws a pill behind the current desktop; expanded, it outlines the thumbnail.
        v.current = space.isCurrent && l.collapsed
        v.boxSize = l.box
        let size = DesktopLabel.windowSize
        let rect = NSRect(x: l.centre.x - size.width / 2, y: mainHeight - l.centre.y - size.height / 2,
                          width: size.width, height: size.height)
        if p.frame != rect { p.setFrame(rect, display: true) }
        if !p.isVisible { p.orderFrontRegardless() }
    }

    private func beginEditing(_ space: Spaces.Space) {
        finishEditing(save: true)
        guard let p = panels[space.key], let n = space.number else { return }
        editing = space
        p.view.beginEditing(names.savedName(space.key) ?? "", placeholder: "Desktop \(n)")
    }

    private func finishEditing(save: Bool) {
        guard let space = editing, let n = space.number, let v = panels[space.key]?.view else { return }
        editing = nil
        if save, let typed = v.field?.stringValue { names.rename(space.key, to: typed) }
        v.endEditing()
        v.text = names.name(space.key, number: n)
    }

    private func makePanel() -> LabelPanel {
        let p = LabelPanel(contentRect: NSRect(origin: .zero, size: DesktopLabel.windowSize),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .popUpMenu   // above Mission Control, below the window buttons
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.animationBehavior = .none
        p.contentView = LabelView()
        return p
    }
}
