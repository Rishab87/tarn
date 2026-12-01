import CoreGraphics
import Foundation

// Pure logic behind acting on the screen: circle-to-act, "write here", the quick bar, and letting
// go of ⌥⌘ to cancel. No AppKit here, so every rule is unit-tested in TarnTests.

/// Which job the floating box is doing. Each has its own system prompt and its own one-click row.
enum PanelKind: Equatable {
    /// Something was circled: ask about it, or act on it.
    case ask
    /// A click without a drag: Tarn writes text for the spot that was clicked.
    case write
    /// The global shortcut: no picture, just a box (and the copied text, if any).
    case quick
}

/// One request from the box: a one-click action, or something typed.
enum ActRequest: Equatable {
    case action(TextAction)
    case typed(String)

    var action: TextAction? {
        if case .action(let a) = self { return a }
        return nil
    }

    /// Short words for the bubble in the box ("Reply", or what was typed).
    var label: String {
        switch self {
        case .action(let a): a.label
        case .typed(let t): t
        }
    }

    /// True when the answer is text for another app, delivered to the clipboard (TextDelivery)
    /// rather than read in the box.
    func producesText(in kind: PanelKind) -> Bool {
        switch self {
        case .action(let a): a.producesText
        case .typed(let t): kind == .write || ActIntent.asksForText(t)
        }
    }
}

/// The one-click options, per box. At most three sit beside the field (the owner's rule: the box
/// stays quiet and the field is the main way in); the rest are behind one small "more" menu.
enum ActMenu {
    /// Under a circled region, after Copy text (which needs no AI). Explain is also Return on an
    /// empty field ("What is this?").
    static let circlePrimary: [TextAction] = [.summarize, .reply]
    static let circleMore: [TextAction] = [.explain, .table, .translate]
    /// At a click without a drag ("I'm writing here").
    static let writePrimary: [TextAction] = [.reply, .fix, .continueWriting]
    static let writeMore: [TextAction] = [.shorter, .formal]
    /// In the quick bar, on the copied text.
    static let quickPrimary: [TextAction] = [.fix, .reply, .summarize]
    static let quickMore: [TextAction] = [.shorter, .translate]
    /// After Tarn wrote something: rewrite it and hand it over again (Copy again is the third).
    static let followPrimary: [TextAction] = [.shorter, .formal]
    static let followMore: [TextAction] = [.longer, .friendly]

    static var circle: [TextAction] { circlePrimary + circleMore }
    static var write: [TextAction] { writePrimary + writeMore }
    static var quick: [TextAction] { quickPrimary + quickMore }
    static var followUps: [TextAction] { followPrimary + followMore }

    /// The label a write-here action shows at the click.
    static func writeLabel(_ a: TextAction) -> String {
        a == .reply ? "Draft a reply" : a.label
    }
}

/// Decides whether a typed request asks for text to put somewhere ("write a polite no", "turn
/// this into a table") or asks a question to answer in the box ("what does this error mean?").
/// When unsure it says question: answering in the box never touches the clipboard.
enum ActIntent {
    /// Verbs that start a request for text to use elsewhere.
    static let writeVerbs: Set<String> = [
        "write", "draft", "reply", "respond", "compose", "rewrite", "rephrase", "reword", "paraphrase",
        "translate", "fix", "correct", "proofread", "polish", "shorten", "expand", "lengthen", "simplify",
        "make", "turn", "convert", "extract", "transcribe", "copy", "format", "say", "tell", "decline", "accept",
        "thank", "apologize", "apologise", "continue", "finish", "complete", "summarise", "summarize", "list",
    ]
    /// Polite openings that don't change what is asked ("can you write…" still asks for text).
    static let openings = ["please ", "can you ", "could you ", "would you ", "will you ", "pls ", "now "]
    static func asksForText(_ typed: String) -> Bool {
        var s = typed.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return false }
        var stripped = true
        while stripped {
            stripped = false
            for o in openings where s.hasPrefix(o) {
                s = String(s.dropFirst(o.count)).trimmingCharacters(in: .whitespaces)
                stripped = true
            }
        }
        let words = s.split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init)
        guard let first = words.first else { return false }
        // "Summarize this" answers in the box like the Summarize button; "summarize this as an
        // email" asks for text.
        if first == "summarize" || first == "summarise" || first == "list" {
            return s.contains(" as ") || s.contains(" into ") || s.contains("email") || s.contains("message")
        }
        // "Tell me…" is a question; "tell him I'm late" is text to send.
        if first == "tell", words.dropFirst().first == "me" { return false }
        // "Can you write a reply?" still asks for text: the verb decides, not the question mark.
        return writeVerbs.contains(first)
    }
}

/// Reading the text in a circled picture before asking the model. Measured in docs/SCREEN_ASK.md.
enum ReadText {
    /// Fewer words than this is a label or a button, which the model reads fine from pixels;
    /// passing it along adds nothing.
    static let minWords = 5
    /// The most text passed along with one picture. A full window of text is about 2,000 words.
    static let maxChars = 12_000

    static func words(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).filter { $0.contains(where: \.isLetter) || $0.contains(where: \.isNumber) }.count
    }

    /// True when the text read from a picture is worth giving the model along with it.
    static func meaningful(_ text: String) -> Bool { words(text) >= minWords }

    /// The text as the model gets it: trimmed to `maxChars`.
    static func forModel(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count > maxChars ? String(t.prefix(maxChars)) + "\n[…]" : t
    }

    /// A short preview for the "Copied" confirmation: the first few lines, each cut short.
    static func preview(_ text: String, lines: Int = 3, width: Int = 60) -> String {
        let all = text.split(separator: "\n", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) }
        var shown = all.prefix(lines).map { $0.count > width ? String($0.prefix(width - 1)) + "…" : $0 }
        if all.count > lines { shown.append("…") }
        return shown.joined(separator: "\n")
    }
}

/// The overlay's pointer gesture: a click without a drag means "I'm writing here"; a stroke
/// means "this is what I mean".
enum PointerGesture: Equatable {
    case click(CGPoint)
    case stroke

    /// How far the pointer may wander during a click (points). A trackpad tap moves a point or two.
    static let clickSlop: CGFloat = 4

    /// A press and release whose points all stay within `clickSlop` of where it started is a click.
    static func classify(_ points: [CGPoint]) -> PointerGesture {
        guard let start = points.first else { return .stroke }
        let far = points.contains { hypot($0.x - start.x, $0.y - start.y) >= clickSlop }
        return far ? .stroke : .click(start)
    }
}

/// Letting go of ⌥⌘ cancels the overlay, unless the person has already started to circle or click.
///
/// The overlay opens while ⌥⌘ is held. If the keys come up before the pointer has moved more than a
/// few points and before any press, the person changed their mind (or held ⌥⌘ by accident): the
/// overlay closes at once. Once they move or press, letting go is just their hand relaxing and the
/// overlay stays for the circle or the click. Any ordinary key press closes it while nothing has
/// been drawn. Esc always closes it. The 30-second failsafe (OverlayFailsafe) still applies.
struct OverlayExit: Equatable {
    /// How far the pointer may drift before letting go no longer cancels (points).
    static let slop: CGFloat = 6

    let start: CGPoint
    /// When the overlay opened (same clock as key times).
    let shownAt: TimeInterval
    /// Moved past `slop`, or pressed: letting go no longer cancels.
    private(set) var engaged = false
    /// A stroke is in progress or a selection was made: key presses no longer cancel.
    private(set) var drawn = false

    init(start: CGPoint, shownAt: TimeInterval) {
        self.start = start
        self.shownAt = shownAt
    }

    mutating func pointer(_ p: CGPoint) {
        if hypot(p.x - start.x, p.y - start.y) > Self.slop { engaged = true }
    }

    /// The mouse went down in the overlay (the start of a circle or a click).
    mutating func pressed() {
        engaged = true
        drawn = true
    }

    /// A stroke ended without a selection: the screen is clean again, so keys cancel once more.
    mutating func strokeDiscarded() { drawn = false }

    /// The modifier keys held now. True: close the overlay.
    func cancels(mods: ChordDetector.Mods) -> Bool {
        guard !engaged else { return false }
        return !mods.isSuperset(of: [.option, .command])
    }

    /// A key went down at `t` (any key; Esc is handled before this). True: close the overlay.
    func cancels(keyAt t: TimeInterval) -> Bool {
        t > shownAt && !drawn
    }
}

/// Where "write here" looks for context: the window under the click, or a generous region
/// around the click when no window is found.
enum WriteGeometry {
    struct WindowInfo: Equatable {
        /// Global Quartz coordinates (points, top-left of the main display is the origin).
        var bounds: CGRect
        var pid: Int32
        var layer: Int
    }

    /// The front ordinary window under `point` (Quartz coordinates), skipping Tarn's own windows.
    /// `windows` is front to back, as CGWindowList returns them.
    static func window(at point: CGPoint, in windows: [WindowInfo], ownPid: Int32) -> CGRect? {
        windows.first { $0.pid != ownPid && $0.layer == 0 && $0.bounds.width >= 80 && $0.bounds.height >= 60 && $0.bounds.contains(point) }?.bounds
    }

    /// A region around the click when there is no window to use: wide, and taller above the click
    /// than below, because the message being answered is usually above where you type.
    static func fallback(click p: CGPoint, bounds: CGSize) -> CGRect {
        let r = CGRect(x: p.x - 450, y: p.y - 480, width: 900, height: 640)
        return r.intersection(CGRect(origin: .zero, size: bounds))
    }

    /// Converts a global Quartz rectangle (top-left origin at the main display) to one display's
    /// overlay coordinates (top-left origin at that display). `mainHeight` is the main display's
    /// height; `screenFrame` is the display in AppKit coordinates (bottom-left origin).
    static func quartzToLocal(_ r: CGRect, screenFrame: CGRect, mainHeight: CGFloat) -> CGRect {
        let appKitMinY = mainHeight - r.maxY
        return CGRect(x: r.minX - screenFrame.minX, y: screenFrame.maxY - (appKitMinY + r.height), width: r.width, height: r.height)
    }

    /// The overlay point (top-left origin on one display) in global Quartz coordinates.
    static func localToQuartz(_ p: CGPoint, screenFrame: CGRect, mainHeight: CGFloat) -> CGPoint {
        CGPoint(x: screenFrame.minX + p.x, y: mainHeight - screenFrame.maxY + p.y)
    }

    /// The region to read for a click: the window clipped to the display, or the fallback when
    /// the window is missing or too small to hold anything.
    static func region(click: CGPoint, window: CGRect?, bounds: CGSize) -> CGRect {
        let display = CGRect(origin: .zero, size: bounds)
        if let w = window?.intersection(display), !w.isNull, w.width >= 80, w.height >= 60, w.contains(click) { return w }
        return fallback(click: click, bounds: bounds)
    }
}

/// What "write here" tells the model, around the shared action wording (TextAction).
enum WriteHere {
    /// Text lines within this distance above or below the click count as "near" it (points).
    static let nearBand: CGFloat = 70

    static func instruction(_ request: ActRequest) -> String {
        switch request {
        case .action(.reply):
            "Draft what they should write at the ring: a reply to the message shown in this window (the most recent one above the ring). " + TextAction.reply.instruction()
        case .action(.continueWriting):
            "Their unfinished text is at the ring. " + TextAction.continueWriting.instruction()
        case .action(let a):
            "“This” means the text they wrote at the ring, not the rest of the window. " + a.instruction()
        case .typed(let t):
            TextAction.custom("Write what they should put at the ring. Their request: \(t)", producesText: true)
        }
    }

    /// The text attachment: what is near the click first, then the whole window.
    static func context(near: String, all: String) -> String {
        var parts: [String] = []
        let n = near.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { parts.append("Near the ring (where they are writing):\n\(n)") }
        let a = ReadText.forModel(all)
        if !a.isEmpty { parts.append("The whole window:\n\(a)") }
        return parts.joined(separator: "\n\n")
    }
}

/// The global shortcut that opens the quick bar, stored as modifiers and a key joined by "+"
/// ("option+space"). Settings offers a short list instead of a recorder: each one is checked to
/// be free on a stock Mac, and a recorder would let people pick ⌘Space and break Spotlight.
struct QuickBarShortcut: Equatable, Hashable {
    struct Mods: OptionSet, Hashable {
        let rawValue: Int
        static let command = Mods(rawValue: 1)
        static let shift = Mods(rawValue: 2)
        static let option = Mods(rawValue: 4)
        static let control = Mods(rawValue: 8)
    }

    var mods: Mods
    /// The key's macOS virtual key code (49 is Space).
    var keyCode: UInt32
    var keyName: String

    static let choices = ["option+space", "control+space", "option+command+space", "shift+command+space"]
    static let keys: [String: (code: UInt32, symbol: String)] = [
        "space": (49, "Space"), "return": (36, "Return"), "k": (40, "K"), "j": (38, "J"), "t": (17, "T"),
    ]

    /// nil for anything that isn't at least one modifier and one known key.
    static func parse(_ raw: String) -> QuickBarShortcut? {
        var mods: Mods = []
        var key: String?
        for part in raw.lowercased().split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            switch part {
            case "command", "cmd": mods.insert(.command)
            case "shift": mods.insert(.shift)
            case "option", "alt", "opt": mods.insert(.option)
            case "control", "ctrl": mods.insert(.control)
            default:
                guard key == nil, keys[part] != nil else { return nil }
                key = part
            }
        }
        guard let key, let k = keys[key], !mods.isEmpty else { return nil }
        return QuickBarShortcut(mods: mods, keyCode: k.code, keyName: k.symbol)
    }

    /// As macOS menus write it: ⌃⌥⇧⌘ order, then the key.
    var display: String {
        var s = ""
        if mods.contains(.control) { s += "⌃" }
        if mods.contains(.option) { s += "⌥" }
        if mods.contains(.shift) { s += "⇧" }
        if mods.contains(.command) { s += "⌘" }
        return s + keyName
    }

    /// Carbon's modifier mask for RegisterEventHotKey (cmdKey, shiftKey, optionKey, controlKey).
    var carbonModifiers: UInt32 {
        var m: UInt32 = 0
        if mods.contains(.command) { m |= 0x0100 }
        if mods.contains(.shift) { m |= 0x0200 }
        if mods.contains(.option) { m |= 0x0800 }
        if mods.contains(.control) { m |= 0x1000 }
        return m
    }
}
