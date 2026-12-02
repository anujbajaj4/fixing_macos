// DesktopNames: give macOS desktops (Spaces) real names.
// Shows the current name in the menu bar and covers "Desktop N" in Mission Control.
// Written against macOS 27, where Mission Control lives in WindowManager (not the Dock).

import AppKit
import ApplicationServices
import ServiceManagement

// MARK: - Spaces (private but long-stable CoreGraphics calls; read-only)

@_silgen_name("CGSMainConnectionID") func CGSMainConnectionID() -> Int32
@_silgen_name("CGSCopyManagedDisplaySpaces") func CGSCopyManagedDisplaySpaces(_ c: Int32) -> Unmanaged<CFArray>?
@_silgen_name("CGSGetActiveSpace") func CGSGetActiveSpace(_ c: Int32) -> UInt64

struct Space {
    let id: UInt64
    let key: String      // UUID, which survives reordering and restarts
    let number: Int?     // the N in "Desktop N"; nil for full-screen apps
    let isCurrent: Bool  // current on its own display
}

struct Display {
    let uuid: String
    let spaces: [Space]
}

func readDisplays() -> [Display] {
    guard let raw = CGSCopyManagedDisplaySpaces(CGSMainConnectionID())?.takeRetainedValue() as? [[String: Any]] else { return [] }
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

// MARK: - Saved names

enum Names {
    static func get(_ s: Space) -> String? {
        (UserDefaults.standard.dictionary(forKey: "names") as? [String: String])?[s.key]
    }
    static func set(_ name: String, for s: Space) {
        var all = UserDefaults.standard.dictionary(forKey: "names") as? [String: String] ?? [:]
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        all[s.key] = trimmed.isEmpty ? nil : trimmed
        UserDefaults.standard.set(all, forKey: "names")
    }
    static func display(_ s: Space) -> String { get(s) ?? s.number.map { "Desktop \($0)" } ?? "Full Screen" }
}

// MARK: - Mission Control labels

final class LabelPanel: NSPanel {
    var view: LabelView { contentView as! LabelView }
    override var canBecomeKey: Bool { true }  // borderless windows refuse typing by default
}

final class LabelView: NSView, NSTextFieldDelegate {
    var text = "" { didSet { if text != oldValue { needsDisplay = true } } }
    var current = false { didSet { if current != oldValue { needsDisplay = true } } }
    /// The window never changes size (macOS animates that, stretching the text); only this box inside it does.
    static let windowSize = NSSize(width: 240, height: 28)
    var boxSize = NSSize.zero { didSet { if boxSize != oldValue { needsDisplay = true; needsLayout = true } } }
    private var box: NSRect {
        NSRect(x: (bounds.width - boxSize.width) / 2, y: (bounds.height - boxSize.height) / 2, width: boxSize.width, height: boxSize.height)
    }
    var onClick: () -> Void = {}
    var onFinish: (_ save: Bool) -> Void = { _ in }
    private(set) var field: NSTextField?
    static let font = NSFont.systemFont(ofSize: 13)

    static func width(of s: String) -> CGFloat { ceil((s as NSString).size(withAttributes: [.font: font]).width) }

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

    static func command(for key: NSEvent) -> Selector? {
        switch key.charactersIgnoringModifiers?.lowercased() {
        case "a": #selector(NSText.selectAll(_:))
        case "c": #selector(NSText.copy(_:))
        case "v": #selector(NSText.paste(_:))
        case "x": #selector(NSText.cut(_:))
        default: nil
        }
    }

    func type(_ key: NSEvent) {
        guard let editor = field?.currentEditor() else { return }
        if key.modifierFlags.contains(.command), let command = Self.command(for: key) {
            editor.perform(command, with: nil)
        } else {
            editor.keyDown(with: key)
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
        (text as NSString).draw(in: NSRect(x: box.minX + 5, y: (bounds.height - h) / 2, width: box.width - 10, height: h), withAttributes: attrs)
    }
}

/// Mission Control keeps the keyboard to itself, so while a name is being edited (and only then)
/// this catches key presses and hands them to the text field.
final class KeyCatcher {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private let deliver: (NSEvent) -> Void

    init?(deliver: @escaping (NSEvent) -> Void) {
        self.deliver = deliver
        let callback: CGEventTapCallBack = { _, type, event, info in
            let me = Unmanaged<KeyCatcher>.fromOpaque(info!).takeUnretainedValue()
            return me.handle(type, event) ? nil : Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: 1 << CGEventType.keyDown.rawValue, callback: callback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return nil }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        source = nil
    }

    /// Returns true if the key belongs to the text field and nobody else should see it.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        guard type == .keyDown, let key = NSEvent(cgEvent: event) else { return false }
        // Leave system shortcuts alone: ⌃ combinations, the Mission Control key, and ⌘ ones that aren't text editing.
        if key.modifierFlags.contains(.control) || [99, 160].contains(key.keyCode) { return false }
        if key.modifierFlags.contains(.command), LabelView.command(for: key) == nil, ![51, 123, 124].contains(key.keyCode) { return false }
        DispatchQueue.main.async { [deliver] in deliver(key) }
        return true
    }
}

final class Overlay {
    var onRename: () -> Void = {}
    private var panels: [String: LabelPanel] = [:]  // by Space.key
    private var editing: Space?
    private var keys: KeyCatcher?
    private var lists: [(list: AXUIElement, displayFrame: CGRect)] = []
    private var app: AXUIElement?
    private var timer: Timer?
    private var fast = false

    func start() { schedule(fast: false) }

    private func schedule(fast: Bool) {
        self.fast = fast
        timer?.invalidate()
        let t = Timer(timeInterval: fast ? 1.0 / 60 : 0.1, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = fast ? 0 : 0.02
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        if lists.isEmpty { findLists() }
        guard !lists.isEmpty, update() else { return close() }
        if !fast { schedule(fast: true) }
    }

    private func close() {
        finishEditing(save: true)
        lists = []
        panels.values.forEach { $0.orderOut(nil) }
        if fast { schedule(fast: false) }
    }

    private func findLists() {
        if app == nil, let wm = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.WindowManager").first {
            app = AXUIElementCreateApplication(wm.processIdentifier)
            AXUIElementSetMessagingTimeout(app!, 0.25)
        }
        guard let app else { return }
        var value: AnyObject?
        let err = AXUIElementCopyAttributeValue(app, kAXChildrenAttribute as CFString, &value)
        if err == .invalidUIElement || err == .cannotComplete { self.app = nil; return }  // WindowManager restarted
        for display in value as? [AXUIElement] ?? [] where ident(display) == "mc.display" {
            guard let strip = children(display)?.last(where: { ident($0) == "mc.spaces" }),
                  let list = children(strip)?.first(where: { ident($0) == "mc.spaces.list" }),
                  let frame = frame(display) else { continue }
            lists.append((list, frame))
        }
    }

    /// Places a label over each desktop. Returns false once Mission Control has closed.
    private func update() -> Bool {
        let displays = readDisplays()
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        var used = Set<String>()
        for (list, displayFrame) in lists {
            guard let buttons = children(list) else { return false }
            guard let display = match(displayFrame, displays), display.spaces.count == buttons.count else { continue }
            let frames = buttons.map(frame)
            for (i, space) in display.spaces.enumerated() {
                guard space.number != nil, let f = frames[i] else { continue }
                let isEditing = editing?.key == space.key
                let name = isEditing ? panels[space.key]?.view.field?.stringValue ?? "" : Names.display(space)
                // WindowManager reports each cell's *centre* as its position.
                let gaps = [i - 1, i + 1].filter(frames.indices.contains).compactMap { frames[$0].map { abs($0.minX - f.minX) } }
                let maxWidth = min(max(40, (gaps.min() ?? f.width) - 2), LabelView.windowSize.width)
                let width = min(max(LabelView.width(of: name) + (isEditing ? 32 : 20), isEditing ? 130 : 96), maxWidth)
                // Collapsed, macOS draws a pill behind the current desktop; expanded, it outlines the thumbnail instead.
                let collapsed = f.minY < f.height / 4
                let height: CGFloat = collapsed ? 24 : isEditing ? 22 : 18
                let centreY = f.minY + f.height / 2 - 11
                let centre = NSPoint(x: f.minX, y: primaryHeight - centreY)
                show(name, current: space.isCurrent && collapsed, box: NSSize(width: width, height: height), at: centre, for: space)
                used.insert(space.key)
            }
        }
        for (key, panel) in panels where !used.contains(key) { panel.orderOut(nil) }
        return true
    }

    private func match(_ frame: CGRect, _ displays: [Display]) -> Display? {
        if displays.count == 1 { return displays[0] }
        var id = CGDirectDisplayID(), count: UInt32 = 0
        CGGetDisplaysWithPoint(CGPoint(x: frame.midX, y: frame.midY), 1, &id, &count)
        guard count > 0, let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        let s = CFUUIDCreateString(nil, uuid) as String
        return displays.first { $0.uuid == s } ?? (id == CGMainDisplayID() ? displays.first { $0.uuid == "Main" } : nil)
    }

    private func show(_ text: String, current: Bool, box: NSSize, at centre: NSPoint, for space: Space) {
        let size = LabelView.windowSize
        let rect = NSRect(origin: NSPoint(x: centre.x - size.width / 2, y: centre.y - size.height / 2), size: size)
        let p = panels[space.key] ?? makePanel()
        panels[space.key] = p
        let v = p.view
        v.onClick = { [weak self] in self?.beginEditing(space) }
        v.onFinish = { [weak self] in self?.finishEditing(save: $0) }
        if v.field == nil { v.text = text }
        v.current = current
        v.boxSize = box
        if p.frame != rect { p.setFrame(rect, display: true) }
        if !p.isVisible { p.orderFrontRegardless() }
    }

    private func beginEditing(_ space: Space) {
        finishEditing(save: true)
        guard let p = panels[space.key], let n = space.number else { return }
        editing = space
        p.view.beginEditing(Names.get(space) ?? "", placeholder: "Desktop \(n)")
        keys = KeyCatcher { [weak view = p.view] in view?.type($0) }
    }

    private func finishEditing(save: Bool) {
        guard let space = editing, let v = panels[space.key]?.view else { return }
        editing = nil
        keys?.stop()
        keys = nil
        if save, let value = v.field?.stringValue { Names.set(value, for: space) }
        v.endEditing()
        v.text = Names.display(space)
        onRename()
    }

    private func makePanel() -> LabelPanel {
        let p = LabelPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .screenSaver
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.animationBehavior = .none
        p.contentView = LabelView()
        return p
    }

    private func attr(_ e: AXUIElement, _ n: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, n as CFString, &v) == .success ? v : nil
    }
    private func ident(_ e: AXUIElement) -> String? { attr(e, "AXIdentifier") as? String }
    private func children(_ e: AXUIElement) -> [AXUIElement]? { attr(e, kAXChildrenAttribute) as? [AXUIElement] }
    private func frame(_ e: AXUIElement) -> CGRect? {
        guard let p = attr(e, kAXPositionAttribute), let s = attr(e, kAXSizeAttribute) else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &point)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        return CGRect(origin: point, size: size)
    }
}

// MARK: - Menu bar

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let overlay = Overlay()

    func applicationDidFinishLaunching(_ n: Notification) {
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        installEditMenu()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refresh), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        refresh()
        overlay.onRename = { [weak self] in self?.refresh() }
        overlay.start()
        if !AXIsProcessTrusted() { askForAccess() }
    }

    private var activeSpace: Space? {
        let id = CGSGetActiveSpace(CGSMainConnectionID())
        return readDisplays().flatMap(\.spaces).first { $0.id == id }
    }

    @objc private func refresh() {
        item.button?.title = activeSpace.map(Names.display) ?? "Desktop"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        refresh()
        menu.removeAllItems()
        let active = activeSpace
        if let active, active.number != nil {
            add(menu, "Rename This Desktop…", #selector(rename), key: "r").representedObject = active.key
            menu.addItem(.separator())
        }
        menu.addItem(.sectionHeader(title: "Click a desktop to rename it"))
        for s in readDisplays().flatMap(\.spaces) where s.number != nil {
            let i = add(menu, Names.display(s), #selector(rename))
            i.representedObject = s.key
            i.state = s.id == active?.id ? .on : .off
        }
        menu.addItem(.separator())
        if !AXIsProcessTrusted() { add(menu, "Show Names in Mission Control…", #selector(askForAccess)) }
        add(menu, "Open at Login", #selector(toggleLogin)).state = SMAppService.mainApp.status == .enabled ? .on : .off
        add(menu, "Quit DesktopNames", #selector(quit), key: "q")
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        menu.addItem(i)
        return i
    }

    @objc private func rename(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String,
              let space = readDisplays().flatMap(\.spaces).first(where: { $0.key == key }), let number = space.number else { return }
        let alert = NSAlert()
        alert.messageText = "Name for Desktop \(number)"
        alert.informativeText = "Leave it empty to go back to “Desktop \(number)”."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 230, height: 24))
        field.stringValue = Names.get(space) ?? ""
        field.placeholderString = "Desktop \(number)"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { Names.set(field.stringValue, for: space) }
        refresh()
    }

    @objc private func askForAccess() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            NSAlert(error: error).runModal()
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    /// Menu-bar-only apps have no Edit menu, so ⌘C/⌘V/⌘A wouldn't work in the name field without this.
    private func installEditMenu() {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let holder = NSMenuItem()
        holder.submenu = edit
        let main = NSMenu()
        main.addItem(holder)
        NSApp.mainMenu = main
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
