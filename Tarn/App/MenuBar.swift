import AppKit
import Observation
import SwiftUI

/// What the menu bar icon's menu holds, worked out from settings alone so it can be tested and
/// listed by a Debug hook without opening the real menu.
enum MenuBarMenu {
    enum Action: String, Equatable {
        case ask, tidy, pauseScreen, resumeScreen, turnOnScreen, openTarn, settings, quit
    }

    struct Entry: Equatable {
        var title: String
        var action: Action?
        /// What the menu shows on the right ("⌥Space"); empty for none.
        var shortcut = ""
        var enabled = true

        static let separator = Entry(title: "", action: nil)
        var isSeparator: Bool { action == nil }
    }

    static func entries(settings: AppSettings, paused: Bool) -> [Entry] {
        let ready = settings.onboarded
        let screen: Entry = if !settings.screenAsk {
            Entry(title: "Turn On ⌥⌘", action: .turnOnScreen, enabled: ready)
        } else if paused {
            Entry(title: "Resume ⌥⌘", action: .resumeScreen, enabled: ready)
        } else {
            Entry(title: "Pause ⌥⌘", action: .pauseScreen, enabled: ready)
        }
        let quickBarKeys = settings.quickBar ? MenuBarShortcut(settings.quickBarShortcut)?.display ?? "" : ""
        return [
            Entry(title: "Ask Tarn…", action: .ask, shortcut: quickBarKeys, enabled: ready),
            Entry(title: "Tidy files…", action: .tidy, enabled: ready),
            screen,
            .separator,
            Entry(title: "Open Tarn", action: .openTarn),
            Entry(title: "Settings…", action: .settings, shortcut: "⌘,"),
            .separator,
            Entry(title: "Quit Tarn", action: .quit, shortcut: "⌘Q"),
        ]
    }
}

/// A shortcut saved as text ("option+space", "command+shift+k"), read for display in the menu.
/// The quick bar registers the real global shortcut; the menu only shows which keys it is.
struct MenuBarShortcut: Equatable {
    var modifiers: NSEvent.ModifierFlags
    /// The key as NSMenuItem wants it: a lowercase character, or " " for Space.
    var key: String

    init?(_ text: String) {
        var mods: NSEvent.ModifierFlags = []
        var key: String?
        for part in text.lowercased().split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            switch part {
            case "option", "opt", "alt", "⌥": mods.insert(.option)
            case "command", "cmd", "⌘": mods.insert(.command)
            case "control", "ctrl", "⌃": mods.insert(.control)
            case "shift", "⇧": mods.insert(.shift)
            case "space": key = " "
            case "return", "enter": key = "\r"
            case let p where p.count == 1: key = p
            default: return nil
            }
        }
        guard let key, !mods.isEmpty else { return nil }
        self.modifiers = mods
        self.key = key
    }

    /// In the order macOS menus print them: ⌃⌥⇧⌘, then the key.
    var display: String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        switch key {
        case " ": s += "Space"
        case "\r": s += "↩"
        default: s += key.uppercased()
        }
        return s
    }
}

/// Where the menu's panel goes: hanging under the icon, kept on the screen.
enum MenuBarPlacement {
    /// `anchor` is the icon in screen points (AppKit: y grows upwards). The panel is centred
    /// under it and pushed sideways to stay `margin` inside the screen.
    static func origin(anchor: CGRect, panel: CGSize, screen: CGRect, gap: CGFloat = 6, margin: CGFloat = 8) -> CGPoint {
        var x = anchor.midX - panel.width / 2
        x = max(min(x, screen.maxX - margin - panel.width), screen.minX + margin)
        let y = max(anchor.minY - gap - panel.height, screen.minY + margin)
        return CGPoint(x: x.rounded(), y: y.rounded())
    }
}

/// Tarn's own menu under its menu bar icon (macOS 27 and later). A panel that doesn't bring Tarn
/// forward and that may sit over another app's full-screen window, which is the point: macOS 27
/// does not open the ordinary menu of an app with a Dock icon while another app is full screen.
final class MenuBarPanel: NSPanel {
    var onEscape: (() -> Void)?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        // The window's own shadow is a hard rectangle behind rounded glass; the view draws a soft one.
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        identifier = NSUserInterfaceItemIdentifier("tarn-menu-bar")
        title = "Tarn menu"
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

/// The menu's rows: the same entries the ordinary menu has, in Tarn's glass look.
struct MenuBarPanelView: View {
    let entries: [MenuBarMenu.Entry]
    let choose: (MenuBarMenu.Action) -> Void
    @State private var hovered: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(entries.enumerated()), id: \.offset) { i, entry in
                if entry.isSeparator {
                    Divider().padding(.vertical, 4).padding(.horizontal, 9)
                } else {
                    Button {
                        if let action = entry.action { choose(action) }
                    } label: {
                        HStack(spacing: 18) {
                            Text(entry.title)
                            Spacer(minLength: 0)
                            if !entry.shortcut.isEmpty { Text(entry.shortcut).foregroundStyle(.secondary) }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(hovered == i && entry.enabled ? Color.primary.opacity(0.1) : Color.clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!entry.enabled)
                    .onHover { inside in
                        if inside { hovered = i } else if hovered == i { hovered = nil }
                    }
                }
            }
        }
        .font(.system(size: 13))
        .padding(6)
        .frame(width: MenuBarPanelView.width)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
        .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
        // Clear room around the glass for that shadow, with space to spare: a shadow cut off by
        // the window's edge shows as a faint box (the window is this much bigger than the glass).
        .padding(MenuBarPanelView.margin)
        // The panel is often not the key window; its rows still draw as active.
        .environment(\.controlActiveState, .key)
    }

    static let width: CGFloat = 232
    static let margin: CGFloat = 28
}

/// The small Tarn mark in the menu bar. It shows that Tarn is still running after its window
/// closes (⌥⌘ and the quick bar keep working then) and gives a way to bring it back or quit.
///
/// An NSStatusItem rather than SwiftUI's MenuBarExtra: its menu can be opened and read by the
/// Debug hooks below, and the icon can dim while ⌥⌘ is paused.
///
/// On macOS 27 and later the menu is Tarn's own panel (MenuBarPanel), shown through the status
/// item's expanded-interface session; on macOS 26 it is an ordinary NSMenu.
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private weak var model: AppModel?
    private var item: NSStatusItem?
    private let menu = NSMenu()
    private var panel: MenuBarPanel?
    private var clickMonitors: [Any] = []

    init(model: AppModel) {
        self.model = model
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
    }

    /// Shows or hides the icon to match Settings, now and whenever the setting changes.
    func start() {
        guard let model else { return }
        withObservationTracking {
            sync(show: model.settings.menuBarIcon, paused: model.screenAskPaused || !model.settings.screenAsk, waiting: model.cardsWaitingMark > 0)
        } onChange: { [weak self] in
            Task { @MainActor in self?.start() }
        }
    }

    private var marked = false

    private func sync(show: Bool, paused: Bool, waiting: Bool) {
        if show, item == nil {
            let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            i.button?.image = Self.markImage(waiting: waiting)
            marked = waiting
            i.button?.toolTip = "Tarn"
            i.button?.setAccessibilityLabel("Tarn")
            if #available(macOS 27.0, *) {
                i.expandedInterfaceDelegate = self
            } else {
                i.menu = menu
            }
            item = i
        } else if !show, let i = item {
            hidePanel()
            NSStatusBar.system.removeStatusItem(i)
            item = nil
        }
        // A paused ⌥⌘ shows as a dimmed mark, so a glance tells whether holding it will work.
        item?.button?.appearsDisabled = paused
        // A card waiting for an answer, with no notification permission: a dot beside the mark.
        if let b = item?.button, waiting != marked {
            b.image = Self.markImage(waiting: waiting)
            b.toolTip = waiting ? "Tarn is waiting for your answer" : "Tarn"
            marked = waiting
        }
    }

    var isShown: Bool { item != nil }

    // MARK: The menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuild()
        #if DEBUG
        Self.say("MENUBAR needs-update items=\(menu.numberOfItems) active=\(NSApp.isActive)")
        #endif
    }

    #if DEBUG
    // Whether macOS got as far as opening the menu: for the report that it stays shut when
    // another app is full screen.
    func menuWillOpen(_ menu: NSMenu) { Self.say("MENUBAR will-open items=\(menu.numberOfItems)") }
    func menuDidClose(_ menu: NSMenu) { Self.say("MENUBAR did-close") }
    #endif

    private func rebuild() {
        menu.removeAllItems()
        guard let model else { return }
        for entry in MenuBarMenu.entries(settings: model.settings, paused: model.screenAskPaused) {
            if entry.isSeparator {
                menu.addItem(.separator())
                continue
            }
            let mi = NSMenuItem(title: entry.title, action: #selector(choose(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = entry.action?.rawValue
            mi.isEnabled = entry.enabled
            switch entry.action {
            case .ask:
                // Shown only: the quick bar's own global shortcut does the work.
                if model.settings.quickBar, let s = MenuBarShortcut(model.settings.quickBarShortcut) {
                    mi.keyEquivalent = s.key
                    mi.keyEquivalentModifierMask = s.modifiers
                }
            case .settings:
                mi.keyEquivalent = ","
            case .quit:
                mi.keyEquivalent = "q"
            default: break
            }
            menu.addItem(mi)
        }
    }

    @objc private func choose(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let action = MenuBarMenu.Action(rawValue: raw) else { return }
        perform(action)
    }

    func perform(_ action: MenuBarMenu.Action) {
        guard let model else { return }
        switch action {
        case .ask: model.screenAsk?.openQuickBar()
        case .tidy: model.showFilesWindow()
        case .pauseScreen: model.setScreenAskPaused(true)
        case .resumeScreen, .turnOnScreen: model.setScreenAskPaused(false)
        case .openTarn: model.showMainWindow()
        case .settings: model.showSettingsWindow()
        case .quit: NSApp.terminate(nil)
        }
    }

    // MARK: The panel (macOS 27 and later)

    var panelShown: Bool { panel != nil }

    /// The icon's place on screen: where the pointer is when it is in a menu bar (the icon is
    /// in every display's menu bar, and a click is what usually opens this), otherwise the
    /// status item's own window.
    private func anchor(atIcon: Bool = false) -> (rect: CGRect, screen: CGRect)? {
        // The status item's window, when it really is at the top of a screen.
        var own: (rect: CGRect, screen: CGRect)?
        if let w = item?.button?.window, let s = NSScreen.screens.first(where: { $0.frame.intersects(w.frame) }),
           abs(w.frame.maxY - s.frame.maxY) < 2 {
            own = (w.frame, s.frame)
        }
        // Opened from code (the video, Debug hooks): under the icon, wherever the pointer is.
        if atIcon, let own { return own }
        let bar = max(NSStatusBar.system.thickness, own?.rect.height ?? 0)
        let mouse = NSEvent.mouseLocation
        if let own, own.rect.insetBy(dx: -2, dy: -2).contains(mouse) { return own }
        if let s = NSScreen.screens.first(where: { $0.frame.contains(mouse) }), mouse.y >= s.frame.maxY - bar {
            return (CGRect(x: mouse.x - 19, y: s.frame.maxY - bar, width: 38, height: bar), s.frame)
        }
        if let own { return own }
        // No place known: the right end of the main screen's menu bar.
        guard let s = NSScreen.main ?? NSScreen.screens.first else { return nil }
        return (CGRect(x: s.frame.maxX - 240, y: s.frame.maxY - bar, width: 38, height: bar), s.frame)
    }

    private func showPanel(atIcon: Bool = false) {
        guard let model, let place = anchor(atIcon: atIcon) else { return }
        hidePanel()
        let entries = MenuBarMenu.entries(settings: model.settings, paused: model.screenAskPaused)
        let p = MenuBarPanel()
        let host = NSHostingView(rootView: MenuBarPanelView(entries: entries) { [weak self] action in
            self?.endSession()
            self?.perform(action)
        })
        p.contentView = host
        // The window is the glass plus a clear margin; the glass is what gets placed.
        let window = host.fittingSize, m = MenuBarPanelView.margin
        let glass = CGSize(width: window.width - 2 * m, height: window.height - 2 * m)
        let origin = MenuBarPlacement.origin(anchor: place.rect, panel: glass, screen: place.screen)
        p.setContentSize(window)
        p.setFrameOrigin(NSPoint(x: origin.x - m, y: origin.y - m))
        p.onEscape = { [weak self] in self?.endSession() }
        p.orderFrontRegardless()
        p.makeKey()
        panel = p
        // A click anywhere else closes it. Clicks in a menu bar are left to macOS, which ends
        // the session itself (closing here too would let the same click open it again).
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let bar = place.rect.height
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            MainActor.assumeIsolated {
                let m = NSEvent.mouseLocation
                if let s = NSScreen.screens.first(where: { $0.frame.contains(m) }), m.y >= s.frame.maxY - bar { return }
                self?.endSession()
            }
        }) { clickMonitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated {
                if let self, event.window !== self.panel { self.endSession() }
            }
            return event
        }) { clickMonitors.append(l) }
        #if DEBUG
        Self.say("MENUBAR panel shown at \(NSStringFromRect(p.frame)) rows=\(entries.filter { !$0.isSeparator }.count) anchor=\(NSStringFromRect(place.rect)) icon-window=\(item?.button?.window.map { NSStringFromRect($0.frame) + " " + $0.className } ?? "none") button=\(item?.button.map { NSStringFromRect($0.convert($0.bounds, to: nil)) } ?? "none") mouse=\(NSStringFromPoint(NSEvent.mouseLocation))")
        #endif
    }

    private func hidePanel() {
        for m in clickMonitors { NSEvent.removeMonitor(m) }
        clickMonitors = []
        guard let p = panel else { return }
        panel = nil
        p.orderOut(nil)
        #if DEBUG
        Self.say("MENUBAR panel hidden")
        #endif
    }

    /// Closes the panel and tells macOS the icon is no longer in use.
    private func endSession() {
        if #available(macOS 27.0, *) { item?.expandedInterfaceSession?.cancel() }
        hidePanel()
    }

    // MARK: The icon

    /// Tarn's mark (website/assets/mark.svg: a ridge above a lake) as an 18-point template image,
    /// so macOS tints it for light and dark menu bars.
    static func markImage(waiting: Bool = false) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { rect in
            let s = rect.width / 32
            NSColor.black.set()
            let ridge = NSBezierPath()
            ridge.move(to: NSPoint(x: 3 * s, y: 19 * s))
            ridge.line(to: NSPoint(x: 11 * s, y: 8.5 * s))
            ridge.line(to: NSPoint(x: 15.5 * s, y: 14 * s))
            ridge.line(to: NSPoint(x: 19.5 * s, y: 9.5 * s))
            ridge.line(to: NSPoint(x: 29 * s, y: 19 * s))
            ridge.lineWidth = 2.6 * s
            ridge.lineCapStyle = .round
            ridge.lineJoinStyle = .round
            ridge.stroke()
            let lake = NSBezierPath()
            lake.move(to: NSPoint(x: 6 * s, y: 23.5 * s))
            lake.curve(to: NSPoint(x: 26 * s, y: 23.5 * s), controlPoint1: NSPoint(x: 10 * s, y: 21.2 * s), controlPoint2: NSPoint(x: 22 * s, y: 21.2 * s))
            lake.curve(to: NSPoint(x: 6 * s, y: 23.5 * s), controlPoint1: NSPoint(x: 22 * s, y: 27 * s), controlPoint2: NSPoint(x: 10 * s, y: 27 * s))
            lake.fill()
            if waiting { NSBezierPath(ovalIn: NSRect(x: 24 * s, y: 1 * s, width: 7 * s, height: 7 * s)).fill() }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Tarn"
        return image
    }
}

@available(macOS 27.0, *)
extension MenuBarController: @preconcurrency NSStatusItemExpandedInterfaceDelegate {
    func statusItem(_ statusItem: NSStatusItem, didBegin expandedInterfaceSession: NSStatusItemExpandedInterfaceSession) {
        #if DEBUG
        Self.say("MENUBAR session-begin active=\(NSApp.isActive)")
        #endif
        showPanel()
    }

    func statusItemDidEndExpandedInterfaceSession(_ statusItem: NSStatusItem, animated: Bool) {
        #if DEBUG
        Self.say("MENUBAR session-end")
        #endif
        hidePanel()
    }
}

// MARK: - Windows from anywhere

extension AppModel {
    /// Brings back the main window, creating it if every window was closed, and puts Tarn in
    /// front. Used by the menu bar icon, the Dock icon and failed Services requests.
    func showMainWindow(activate: Bool = true) {
        if let w = NSApp.windows.first(where: Self.isMainWindow), w.isMiniaturized { w.deminiaturize(nil) }
        if let openWindowAction {
            openWindowAction(id: "main")
        } else {
            // No window has existed yet, so no SwiftUI action was kept: ask the way a Dock click
            // does, and SwiftUI opens the window (see AppDelegate.applicationShouldHandleReopen).
            Self.sendReopenToSelf()
        }
        if activate { NSApp.activate() }
    }

    /// The "reopen" Apple event the Dock sends when its icon is clicked, sent by Tarn to itself.
    /// An app needs no permission to send Apple events to itself.
    static func sendReopenToSelf() {
        let me = NSAppleEventDescriptor(processIdentifier: ProcessInfo.processInfo.processIdentifier)
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEReopenApplication),
                                           targetDescriptor: me, returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        _ = try? event.sendEvent(options: [.noReply], timeout: 1)
    }

    func showSettingsWindow() {
        NSApp.activate()
        if let openSettingsAction {
            openSettingsAction()
        } else {
            showMainWindow()
            openSettingsRequest += 1
        }
    }

    /// SwiftUI names the main window's NSWindow after the scene id ("main", "main-AppWindow-1").
    static func isMainWindow(_ w: NSWindow) -> Bool {
        w.identifier?.rawValue.hasPrefix("main") == true
    }

    var hasVisibleMainWindow: Bool {
        NSApp.windows.contains { Self.isMainWindow($0) && $0.isVisible }
    }
}

#if DEBUG
/// Debug hooks, so the menu bar icon can be checked and filmed without a hand on the mouse:
///   -TarnMenuBarList YES          prints the menu's items to stdout ("MENU title<TAB>keys<TAB>on|off").
///   -TarnMenuBarOpen 6            opens the menu for that many seconds, then closes it.
///   -TarnMenuBarOpenAfter 8       waits that many seconds before opening it (time to put another app in front).
///   -TarnMenuBarLegacyToo YES     adds a second icon, "old", with the ordinary NSMenu.
///   -TarnMenuBarCloseWindows YES  closes every window first (to test bringing the window back).
///   -TarnMenuBarAction openTarn   chooses that item (MenuBarMenu.Action) as a click would.
///   -TarnMenuBarQuitAfter 8       quits after that many seconds.
///   -TarnMenuBarIconPNG path      writes the menu bar icon, drawn at 4x, to a PNG.
extension MenuBarController {
    /// The icon's controller, for the feature video's menu bar scene.
    static weak var current: MenuBarController?

    /// Where the icon is on screen (AppKit points).
    var demoIconFrame: CGRect? { item?.button?.window?.frame }

    /// Opens the real menu as a click on the icon would, and closes it after `seconds`
    /// (returns once it has closed).
    func demoOpenMenu(seconds: Double) {
        guard let button = item?.button else { return }
        if #available(macOS 27.0, *) {
            // The panel itself; the click that starts macOS's session can't be made from code.
            showPanel(atIcon: true)
            RunLoop.current.run(until: Date().addingTimeInterval(seconds))
            hidePanel()
            return
        }
        let menu = self.menu
        let t = Timer(timeInterval: seconds, repeats: false) { _ in
            MainActor.assumeIsolated { menu.cancelTracking() }
        }
        RunLoop.main.add(t, forMode: .common)
        button.performClick(nil)
    }

    /// -TarnMenuBarLegacyToo YES: a second icon ("old") with the ordinary NSMenu, to compare
    /// the two side by side while another app is full screen.
    private static var legacyItem: NSStatusItem?
    private func addLegacyItem() {
        let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        i.button?.title = "old"
        i.menu = menu
        Self.legacyItem = i
    }

    func debugAutomation() {
        let d = UserDefaults.standard
        Self.current = self
        guard let model else { return }
        if d.bool(forKey: "TarnMenuBarLegacyToo") { addLegacyItem() }
        if d.bool(forKey: "TarnMenuBarList") {
            for e in MenuBarMenu.entries(settings: model.settings, paused: model.screenAskPaused) {
                Self.say(e.isSeparator ? "MENU ---" : "MENU \(e.title)\t\(e.shortcut)\t\(e.enabled ? "on" : "off")")
            }
            Self.say("MENU shown=\(isShown)")
        }
        if let path = d.string(forKey: "TarnMenuBarIconPNG") {
            // The icon as drawn, at 4x, for checking its shape (the menu bar itself is drawn by
            // another process and can't be captured without Screen Recording).
            let image = Self.markImage()
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 72, pixelsHigh: 72, bitsPerSample: 8, samplesPerPixel: 4,
                                       hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSColor.white.setFill()
            NSRect(x: 0, y: 0, width: 72, height: 72).fill()
            image.draw(in: NSRect(x: 0, y: 0, width: 72, height: 72))
            NSGraphicsContext.restoreGraphicsState()
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            Self.say("MENU icon written to \(path), status button \(item?.button.map { NSStringFromRect($0.frame) } ?? "none")")
        }
        Task {
            if d.bool(forKey: "TarnMenuBarCloseWindows") {
                try? await Task.sleep(for: .seconds(1.5))
                for w in NSApp.windows where w.isVisible && w.styleMask.contains(.titled) { w.close() }
                try? await Task.sleep(for: .seconds(1))
                Self.say("WINDOWS after close: main visible=\(model.hasVisibleMainWindow)")
            }
            if let raw = d.string(forKey: "TarnMenuBarAction"), let action = MenuBarMenu.Action(rawValue: raw) {
                try? await Task.sleep(for: .seconds(0.5))
                perform(action)
                try? await Task.sleep(for: .seconds(1.5))
                Self.say("ACTION \(raw): main visible=\(model.hasVisibleMainWindow) paused=\(model.screenAskPaused) screenAsk=\(model.settings.screenAsk)")
            }
            let open = d.double(forKey: "TarnMenuBarOpen")
            if open > 0, item?.button != nil {
                let after = d.double(forKey: "TarnMenuBarOpenAfter")
                if after > 0 { try? await Task.sleep(for: .seconds(after)) }
                // Just after launch the icon has no place yet.
                for _ in 0..<40 where (item?.button?.window?.frame.height ?? 0) == 0 { try? await Task.sleep(for: .milliseconds(100)) }
                Self.say("MENU opening for \(open)s")
                if #available(macOS 27.0, *) {
                    showPanel(atIcon: true)
                    try? await Task.sleep(for: .seconds(open))
                    hidePanel()
                } else {
                    demoOpenMenu(seconds: open)
                }
                Self.say("MENU closed")
            }
            let quit = d.double(forKey: "TarnMenuBarQuitAfter")
            if quit > 0 {
                try? await Task.sleep(for: .seconds(quit))
                NSApp.terminate(nil)
            }
        }
    }

    static func say(_ s: String) {
        FileHandle.standardOutput.write(Data("\(s)\n".utf8))
    }
}
#endif
