import AppKit
import ApplicationServices

// Typing into the app the person is using. macOS allows it only with the Accessibility
// permission; without it everything here reports that it did nothing, and Tarn copies instead.

/// Thin wrappers over macOS's C Accessibility calls.
enum AX {
    /// The longest one question to another app may take. macOS's own default is 6 seconds, and a
    /// browser or an Electron app that is building its accessibility tree can use all of it.
    static let callTimeout: Float = 0.3

    /// Once, at launch: every question Tarn asks another app gives up after `callTimeout`.
    static func boundWaits() {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), callTimeout)
    }

    private static let queue = DispatchQueue(label: "app.tarn.accessibility", qos: .userInitiated, attributes: .concurrent)
    private final class Once<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: CheckedContinuation<T?, Never>?
        init(_ c: CheckedContinuation<T?, Never>) { waiting = c }
        func resume(_ v: T?) {
            lock.lock(); let c = waiting; waiting = nil; lock.unlock()
            c?.resume(returning: v)
        }
    }

    /// Asks another app something away from the main thread and stops waiting after `seconds`
    /// (nil then). Nothing of Tarn's own, its overlay or its box, may wait for another app:
    /// 0.4.0 asked the app in front about its text field before showing the overlay, and with a
    /// browser in front that took seconds.
    static func background<T>(within seconds: Double, _ work: @escaping () -> T?) async -> T? {
        await withCheckedContinuation { (c: CheckedContinuation<T?, Never>) in
            let once = Once(c)
            queue.async { once.resume(work()) }
            queue.asyncAfter(deadline: .now() + seconds) { once.resume(nil) }
        }
    }
    static var trusted: Bool {
        #if DEBUG
        if let forcedTrust { return forcedTrust }
        // -TarnAccessibility granted|missing shows that state whatever macOS says (views only:
        // the real calls still fail without the real permission).
        if let forced = AccessibilityAccess.debugForced { return forced }
        #endif
        return AXIsProcessTrusted()
    }

    #if DEBUG
    /// Tests: as if macOS had (or hadn't) allowed Accessibility. Keys go to `Keys.recorder`.
    nonisolated(unsafe) static var forcedTrust: Bool?
    #endif

    static func value(_ e: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, attribute as CFString, &v) == .success ? v : nil
    }

    static func string(_ e: AXUIElement, _ attribute: String) -> String? { value(e, attribute) as? String }

    static func element(_ e: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let v = value(e, attribute), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    static func range(_ e: AXUIElement, _ attribute: String) -> NSRange? {
        guard let v = value(e, attribute), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var r = CFRange()
        guard AXValueGetValue(v as! AXValue, .cfRange, &r), r.location >= 0, r.length >= 0 else { return nil }
        return NSRange(location: r.location, length: r.length)
    }

    /// On screen, in Quartz coordinates (the origin is the top left of the main display).
    static func frame(_ e: AXUIElement) -> CGRect? {
        guard let p = value(e, kAXPositionAttribute), let s = value(e, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }

    static func settable(_ e: AXUIElement, _ attribute: String) -> Bool {
        var b: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(e, attribute as CFString, &b) == .success && b.boolValue
    }

    @discardableResult
    static func select(_ e: AXUIElement, _ r: NSRange) -> Bool {
        var c = CFRange(location: r.location, length: r.length)
        guard let v = AXValueCreate(.cfRange, &c) else { return false }
        return AXUIElementSetAttributeValue(e, kAXSelectedTextRangeAttribute as CFString, v) == .success
    }
}

/// The text field the person was in when they called Tarn, as macOS's Accessibility describes it.
struct FocusedField: @unchecked Sendable {
    var pid: pid_t
    var element: AXUIElement
    var role: String
    /// Everything in the field, when the app says (nil: it keeps that to itself).
    var value: String?
    var selectedText: String
    /// UTF-16 offsets of the selection; length 0 is the cursor.
    var selection: NSRange?
    /// On screen, in Quartz coordinates.
    var frame: CGRect?
    /// Tarn can move the selection itself (to replace one paragraph, or everything).
    var canSelect: Bool

    static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]

    var hasText: Bool { !(value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var hasSelection: Bool { !selectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The field with the keyboard in the app `pid`. nil without the permission, when nothing
    /// that takes text has the keyboard, and always for a password field.
    /// Several questions to the app, each of which may time out: call it through
    /// `AX.background`, never on the main thread. `budget` is the most the whole read may take.
    static func focused(in pid: pid_t, budget: Double = 1.0) -> FocusedField? {
        guard AXIsProcessTrusted() else { return nil }
        let deadline = CFAbsoluteTimeGetCurrent() + budget
        let app = AXUIElementCreateApplication(pid)
        // An app that is busy must not hold Tarn's box up.
        AXUIElementSetMessagingTimeout(app, AX.callTimeout)
        guard let e = AX.element(app, kAXFocusedUIElementAttribute) else {
            wakeAccessibility(app)
            return nil
        }
        return describe(e, pid: pid, deadline: deadline)
    }

    static func describe(_ e: AXUIElement, pid: pid_t, deadline: CFAbsoluteTime = .infinity) -> FocusedField? {
        AXUIElementSetMessagingTimeout(e, AX.callTimeout)
        func late() -> Bool { CFAbsoluteTimeGetCurrent() > deadline }
        let role = AX.string(e, kAXRoleAttribute) ?? ""
        if late() { return nil }
        if AX.string(e, kAXSubroleAttribute) == "AXSecureTextField" { return nil }
        let selection = AX.range(e, kAXSelectedTextRangeAttribute)
        // A text field by name, or anything with a cursor in it (a web page's editable area).
        guard textRoles.contains(role) || selection != nil, !late() else { return nil }
        return FocusedField(pid: pid, element: e, role: role, value: AX.string(e, kAXValueAttribute),
                            selectedText: AX.string(e, kAXSelectedTextAttribute) ?? "", selection: selection, frame: AX.frame(e),
                            canSelect: AX.settable(e, kAXSelectedTextRangeAttribute))
    }

    /// The field again, as it is now (after Tarn typed, or the person carried on).
    func refreshed() -> FocusedField? { FocusedField.describe(element, pid: pid) }

    /// Electron apps (Slack, Discord) describe their text fields only once an assistive app asks.
    /// This is their documented switch for it; other apps ignore it.
    static func wakeAccessibility(_ app: AXUIElement) {
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }

    /// One text box found in a window: what it is and where.
    struct Candidate: Equatable {
        var role: String
        var subrole: String
        var frame: CGRect
        var hint: String
    }

    /// The message box among a window's text boxes: the place a reply goes. Wide, low in the
    /// window, never a search or address field, never a password field, never the toolbar's.
    static func messageBox(_ boxes: [Candidate], window: CGRect) -> CGRect? {
        let usable = boxes.filter { c in
            let hint = c.hint.lowercased()
            if c.subrole == "AXSecureTextField" || c.subrole == "AXSearchField" { return false }
            if ["search", "address", "url", "find", "filter"].contains(where: { hint.contains($0) }) { return false }
            if c.frame.width < 140 || c.frame.height < 14 { return false }
            // A one-line field in the top fifth of the window is a toolbar's (an address bar).
            if c.role != "AXTextArea", c.frame.midY < window.minY + window.height * 0.2 { return false }
            return true
        }
        return usable.max { a, b in score(a, window) < score(b, window) }?.frame
    }

    private static func score(_ c: Candidate, _ window: CGRect) -> CGFloat {
        (c.frame.maxY - window.minY) + min(c.frame.width, 900) * 0.4 + (c.role == "AXTextArea" ? 150 : 0)
    }

    /// Where the message box of the front window of the app `pid` is on screen (Quartz
    /// coordinates), looking through the window's parts for at most half a second.
    static func composer(in pid: pid_t) -> CGPoint? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        wakeAccessibility(app)
        // The window in front; an app in the background may only say which windows it has.
        let windows = AX.value(app, kAXWindowsAttribute) as? [AXUIElement]
        guard let window = AX.element(app, kAXFocusedWindowAttribute) ?? AX.element(app, kAXMainWindowAttribute) ?? windows?.first,
              let bounds = AX.frame(window) else { return nil }
        var found: [Candidate] = []
        var queue: [(AXUIElement, Int)] = [(window, 0)]
        var seen = 0
        let deadline = Date().addingTimeInterval(0.5)
        while !queue.isEmpty, seen < 1200, Date() < deadline {
            let (e, depth) = queue.removeFirst()
            seen += 1
            let role = AX.string(e, kAXRoleAttribute) ?? ""
            if textRoles.contains(role) {
                // Any text box counts (some apps only say a box is editable once it has the keyboard).
                if let frame = AX.frame(e) {
                    let hint = [kAXDescriptionAttribute, kAXPlaceholderValueAttribute, kAXTitleAttribute].compactMap { AX.string(e, $0) }.joined(separator: " ")
                    found.append(Candidate(role: role, subrole: AX.string(e, kAXSubroleAttribute) ?? "", frame: frame, hint: hint))
                }
                continue
            }
            guard depth < 16, let children = AX.value(e, kAXChildrenAttribute) as? [AXUIElement] else { continue }
            for child in children.prefix(80) { queue.append((child, depth + 1)) }
        }
        return messageBox(found, window: bounds).map { CGPoint(x: $0.midX, y: $0.midY) }
    }

    /// True when Accessibility says the thing at a point is something text can't go into (a
    /// button, a link, a picture, a menu). Unknown counts as "might take text".
    static func refusesText(at point: CGPoint, pid: pid_t) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success, let e = hit else { return false }
        if AX.string(e, kAXSubroleAttribute) == "AXSecureTextField" { return true }
        return ["AXButton", "AXLink", "AXMenuItem", "AXMenuBarItem", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXImage", "AXToolbar", "AXMenuButton"]
            .contains(AX.string(e, kAXRoleAttribute) ?? "")
    }

    /// True when the thing at a point on screen (Quartz coordinates) in the app `pid` takes text:
    /// only then is it safe for Tarn to click there for the person.
    static func takesText(at point: CGPoint, pid: pid_t) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.35)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success, var e = hit else { return false }
        // The text itself, or a paragraph inside an editable area: look a few levels up.
        for _ in 0..<6 {
            let role = AX.string(e, kAXRoleAttribute) ?? ""
            if AX.string(e, kAXSubroleAttribute) == "AXSecureTextField" { return false }
            if textRoles.contains(role) { return true }
            if role == "AXButton" || role == "AXLink" || role == "AXMenuItem" || role == "AXCheckBox" { return false }
            if AX.range(e, kAXSelectedTextRangeAttribute) != nil, AX.settable(e, kAXSelectedTextRangeAttribute) { return true }
            guard let parent = AX.element(e, kAXParentAttribute) else { break }
            e = parent
        }
        return false
    }
}

/// Everything on the clipboard, kept so Tarn can borrow it for a moment and put it back exactly
/// (pictures and files too, not only text).
struct ClipboardKeep {
    private var items: [[(NSPasteboard.PasteboardType, Data)]]
    private(set) var changeCount: Int

    /// Clipboard managers leave alone what carries these marks (the nspasteboard.org convention).
    static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    static let autoGenerated = NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType")
    /// More than this is a big picture or a file somebody is in the middle of copying: leave it.
    static let maxBytes = 24 << 20

    init(_ board: NSPasteboard = .general) {
        changeCount = board.changeCount
        var total = 0
        var kept: [[(NSPasteboard.PasteboardType, Data)]] = []
        for item in board.pasteboardItems ?? [] {
            var one: [(NSPasteboard.PasteboardType, Data)] = []
            for type in item.types {
                guard let data = item.data(forType: type) else { continue }
                total += data.count
                one.append((type, data))
            }
            kept.append(one)
        }
        items = total <= Self.maxBytes ? kept : []
    }

    /// Puts `text` on the clipboard for a moment, marked so clipboard managers skip it. Returns
    /// the clipboard's change count with the text on it.
    static func lend(_ text: String, to board: NSPasteboard = .general) -> Int {
        board.clearContents()
        board.setString(text, forType: .string)
        board.setData(Data(), forType: transient)
        board.setData(Data(), forType: autoGenerated)
        return board.changeCount
    }

    /// Puts back what was there, unless something else has been copied since `lent` (nil: always).
    func restore(ifStill lent: Int?, to board: NSPasteboard = .general) {
        if let lent, board.changeCount != lent { return }
        board.clearContents()
        let restored = items.map { one -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in one { item.setData(data, forType: type) }
            return item
        }
        if !restored.isEmpty { board.writeObjects(restored) }
    }
}

/// Key presses in the app in front, as the person would make them.
@MainActor
enum Keys {
    static let a: CGKeyCode = 0, c: CGKeyCode = 8, v: CGKeyCode = 9, z: CGKeyCode = 6, w: CGKeyCode = 13, r: CGKeyCode = 15, right: CGKeyCode = 124

    /// What was pressed, for tests and scripted runs (no real key is pressed while this is set).
    static var recorder: ((String) -> Void)?

    static func press(_ key: CGKeyCode, command: Bool = true) {
        if let recorder {
            recorder("\(command ? "⌘" : "")\(name(key))")
            return
        }
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
            // Exactly these modifiers, whatever the person still has held.
            event?.flags = command ? .maskCommand : []
            event?.post(tap: .cghidEventTap)
        }
    }

    /// One plain click at a point on screen (Quartz coordinates), with no modifier keys.
    static func click(at p: CGPoint) {
        if let recorder {
            recorder("click \(Int(p.x)),\(Int(p.y))")
            return
        }
        let source = CGEventSource(stateID: .combinedSessionState)
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
            event?.flags = []
            event?.post(tap: .cghidEventTap)
        }
    }

    static func name(_ key: CGKeyCode) -> String {
        switch key {
        case a: "A"
        case c: "C"
        case v: "V"
        case z: "Z"
        case w: "W"
        case r: "R"
        case right: "→"
        default: "key\(key)"
        }
    }
}
