import CoreGraphics
import Foundation
import Testing
@testable import Tarn

@Suite("Screen ask: ⌥⌘ chord")
struct ChordDetectorTests {
    typealias M = ChordDetector.Mods

    @Test func holdingOptionCommandFiresOnceAfterTheHold() {
        var d = ChordDetector()
        d.flagsChanged([.command], at: 0)
        d.flagsChanged([.command, .option], at: 0.05)
        #expect(d.tick(at: 0.2) == nil)
        #expect(d.tick(at: 0.40) == .fresh)
        #expect(d.tick(at: 1.0) == nil) // still held: no repeat
        d.flagsChanged([], at: 1.2)
        d.flagsChanged([.option, .command], at: 2)
        #expect(d.tick(at: 2.4) == .fresh)
    }

    @Test func anOrdinaryShortcutNeverFires() {
        // ⌥⌘Esc (Force Quit): the key arrives before the hold time.
        var d = ChordDetector()
        d.flagsChanged([.option, .command], at: 0)
        d.keyDown(at: 0.15)
        #expect(d.tick(at: 0.35) == nil)
        #expect(d.tick(at: 5) == nil)
        // Still blocked while either modifier stays down, even after the key goes up.
        d.flagsChanged([.command], at: 5.1)
        d.flagsChanged([.option, .command], at: 5.2)
        #expect(d.tick(at: 6) == nil)
        d.flagsChanged([], at: 6.1)
        d.flagsChanged([.option, .command], at: 7)
        #expect(d.tick(at: 7.4) == .fresh)
    }

    @Test func clickingWhileHoldingIsNotTheChord() {
        var d = ChordDetector()
        d.flagsChanged([.option, .command], at: 0)
        d.mouseDown(at: 0.1) // ⌥⌘-drag in Finder, ⌥⌘-click in Dock
        #expect(d.tick(at: 1) == nil)
    }

    @Test func releasingEarlyDoesNothing() {
        var d = ChordDetector()
        d.flagsChanged([.option, .command], at: 0)
        d.flagsChanged([.option], at: 0.2)
        #expect(d.tick(at: 0.5) == nil)
        #expect(d.state == .idle)
    }

    @Test func shiftMakesItAnAppend() {
        var d = ChordDetector()
        d.flagsChanged([.shift], at: 0)
        d.flagsChanged([.shift, .command], at: 0.03) // not a chord yet
        d.flagsChanged([.shift, .command, .option], at: 0.06)
        #expect(d.tick(at: 0.42) == .append)
    }

    @Test func addingShiftLateRestartsTheTimerAndDecides() {
        var d = ChordDetector()
        d.flagsChanged([.option, .command], at: 0)
        d.flagsChanged([.option, .command, .shift], at: 0.2)
        #expect(d.tick(at: 0.4) == nil) // the ⌥⌘ timer was replaced
        #expect(d.tick(at: 0.56) == .append)
    }

    @Test func controlSpoilsIt() {
        var d = ChordDetector()
        d.flagsChanged([.option, .command], at: 0)
        d.flagsChanged([.option, .command, .control], at: 0.1)
        #expect(d.tick(at: 1) == nil)
        d.flagsChanged([.option, .command], at: 1.1) // ⌃ released, ⌥⌘ still down: stays blocked
        #expect(d.tick(at: 2) == nil)
    }

    @Test func otherModifierCombosAreIgnored() {
        var d = ChordDetector()
        for m: M in [[.command], [.option], [.shift, .command], [.control, .option], [.control, .command, .option]] {
            d.flagsChanged(m, at: 0)
            #expect(d.tick(at: 1) == nil)
            d.flagsChanged([], at: 1.1)
        }
    }

    @Test func deadlineIsForTheArmedChord() {
        var d = ChordDetector(hold: 0.5)
        #expect(d.deadline == nil)
        d.flagsChanged([.option, .command], at: 10)
        #expect(d.deadline == 10.5)
    }
}

@Suite("Screen ask: polling the keyboard without a permission")
struct ChordPollerTests {
    typealias Sample = ChordPoller.Sample
    let never = -1.0e9 // "no such event yet"

    /// Polls like ChordMonitor: 10 Hz while nothing is held, 60 Hz while ⌥ or ⌘ is down.
    /// `mods(t)` is what's held at time t; events are the times of key, mouse and modifier changes.
    func run(until end: Double, start: Double = 0.013, mods: (Double) -> ChordDetector.Mods,
             keys: [Double] = [], clicks: [Double] = [], flagChanges: [Double],
             flagsTimerStuckAtNow: Bool = false) -> (fired: CaptureMode?, at: Double?) {
        var p = ChordPoller()
        var t = start
        while t <= end {
            let last = { (events: [Double]) in events.filter { $0 <= t }.max() ?? self.never }
            let flagsAt = flagsTimerStuckAtNow ? t : last(flagChanges)
            if let mode = p.update(Sample(now: t, mods: mods(t), keyAt: last(keys), mouseAt: last(clicks), flagsAt: flagsAt)) {
                return (mode, t)
            }
            t += p.wantsFastPolling ? 1.0 / 60 : 0.1
        }
        return (nil, nil)
    }

    @Test func holdingOptionCommandFiresAfterTheHoldFromTheRealPress() {
        // ⌘ at 0.30 s, ⌥ at 0.34 s. The idle poll at 0.313 s sees ⌘ and switches to 60 Hz; the hold
        // is timed from the real modifier change (0.34 s), so it fires within one fast poll of 0.69 s.
        let r = run(until: 3, mods: { $0 >= 0.34 ? [.option, .command] : ($0 >= 0.30 ? [.command] : []) }, flagChanges: [0.30, 0.34])
        #expect(r.fired == .fresh)
        #expect(r.at! >= 0.69 && r.at! < 0.69 + 1.0 / 60 + 0.001)
    }

    @Test func optionCommandEscIsAShortcut() {
        let held = { (t: Double) -> ChordDetector.Mods in t >= 0.34 && t < 0.9 ? [.option, .command] : [] }
        #expect(run(until: 3, mods: held, keys: [0.52], flagChanges: [0.34, 0.9]).fired == nil)
    }

    @Test func aKeyBetweenTwoIdlePollsStillCancels() {
        // ⌥⌘ at 0.32 s and Esc at 0.36 s both land before the poll at 0.413 s notices anything.
        let held = { (t: Double) -> ChordDetector.Mods in t >= 0.32 && t < 1.2 ? [.option, .command] : [] }
        #expect(run(until: 3, mods: held, keys: [0.36], flagChanges: [0.32, 1.2]).fired == nil)
    }

    @Test func typingJustBeforeTheChordDoesNotCancelIt() {
        let held = { (t: Double) -> ChordDetector.Mods in t >= 0.34 ? [.option, .command] : [] }
        #expect(run(until: 3, mods: held, keys: [0.10, 0.25], flagChanges: [0.34]).fired == .fresh)
    }

    @Test func optionCommandClickIsNotTheChord() {
        let held = { (t: Double) -> ChordDetector.Mods in t >= 0.34 ? [.option, .command] : [] }
        #expect(run(until: 3, mods: held, clicks: [0.5], flagChanges: [0.34]).fired == nil)
    }

    @Test func shiftOptionCommandAppends() {
        let held = { (t: Double) -> ChordDetector.Mods in t >= 0.34 ? [.shift, .option, .command] : [] }
        #expect(run(until: 3, mods: held, flagChanges: [0.34]).fired == .append)
    }

    @Test func letGoBeforeTheHoldDoesNothing() {
        let held = { (t: Double) -> ChordDetector.Mods in t >= 0.34 && t < 0.55 ? [.option, .command] : [] }
        #expect(run(until: 3, mods: held, flagChanges: [0.34, 0.55]).fired == nil)
    }

    @Test func unreadableModifierTimerFallsBackToThePreviousPoll() {
        // If macOS ever stops reporting when modifiers changed, the press is assumed to have
        // happened right after the previous poll: a key since then still cancels...
        let held = { (t: Double) -> ChordDetector.Mods in t >= 0.34 ? [.option, .command] : [] }
        #expect(run(until: 3, mods: held, keys: [0.35], flagChanges: []).fired == nil)
        // ...and a clean hold still fires, timed from that poll (0.313 s), so a little early.
        let r = run(until: 3, mods: held, flagChanges: [])
        #expect(r.fired == .fresh)
        #expect(r.at! >= 0.313 + 0.35 - 0.001 && r.at! < 0.75)
    }

    @Test func aModifierTimerStuckAtNowStillCancelsAFastShortcut() {
        // ⌥⌘ at 0.34 s and Esc at 0.36 s, but the modifier timer claims "just now" at every poll.
        let held = { (t: Double) -> ChordDetector.Mods in t >= 0.34 && t < 1.2 ? [.option, .command] : [] }
        #expect(run(until: 3, mods: held, keys: [0.36], flagChanges: [], flagsTimerStuckAtNow: true).fired == nil)
        // A clean hold still fires; it's timed from the poll that saw it, so it feels ~0.1 s slower.
        let clean = run(until: 3, mods: { $0 >= 0.34 ? [.option, .command] : [] }, flagChanges: [], flagsTimerStuckAtNow: true)
        #expect(clean.fired == .fresh)
        #expect(clean.at! >= 0.413 + 0.35 - 0.001 && clean.at! < 0.413 + 0.35 + 1.0 / 60 + 0.001)
    }

    @Test func pollsFastOnlyWhileOptionOrCommandIsDown() {
        var p = ChordPoller()
        _ = p.update(Sample(now: 1, mods: [.shift], keyAt: never, mouseAt: never, flagsAt: 0.9))
        #expect(!p.wantsFastPolling)
        _ = p.update(Sample(now: 1.1, mods: [.command], keyAt: never, mouseAt: never, flagsAt: 1.05))
        #expect(p.wantsFastPolling)
        _ = p.update(Sample(now: 1.2, mods: [], keyAt: never, mouseAt: never, flagsAt: 1.15))
        #expect(!p.wantsFastPolling)
    }

    @Test func firesOncePerHold() {
        var p = ChordPoller()
        var fired = 0
        var t = 0.0
        while t < 3 {
            if p.update(Sample(now: t, mods: [.option, .command], keyAt: never, mouseAt: never, flagsAt: 0)) != nil { fired += 1 }
            t += 1.0 / 60
        }
        #expect(fired == 1)
    }
}

@Suite("Screen ask: overlay failsafe")
struct OverlayFailsafeTests {
    @Test func dismissesAfterThirtySecondsWithoutASelection() {
        let f = OverlayFailsafe(shownAt: 100)
        #expect(!f.shouldDismiss(at: 129.9, drawing: false))
        #expect(f.shouldDismiss(at: 130, drawing: false))
    }

    @Test func aStrokeInProgressGetsMoreTimeButNotForever() {
        let f = OverlayFailsafe(shownAt: 100)
        #expect(!f.shouldDismiss(at: 131, drawing: true))
        #expect(!f.shouldDismiss(at: 144.9, drawing: true))
        #expect(f.shouldDismiss(at: 145, drawing: true)) // a lost mouse-up can't hold the screen
    }
}

@Suite("Screen ask: selection to crop")
struct ScreenGeometryTests {
    @Test func loopBecomesItsPaddedBoundingBox() {
        let loop = [CGPoint(x: 100, y: 120), CGPoint(x: 180, y: 100), CGPoint(x: 220, y: 160), CGPoint(x: 140, y: 210), CGPoint(x: 104, y: 150)]
        let s = ScreenGeometry.selection(from: loop, in: CGSize(width: 1512, height: 982), padding: 10)
        #expect(s == CGRect(x: 90, y: 90, width: 140, height: 130))
    }

    @Test func diagonalDragIsARectangle() {
        let drag = [CGPoint(x: 300, y: 200), CGPoint(x: 350, y: 260), CGPoint(x: 500, y: 400)]
        #expect(ScreenGeometry.selection(from: drag, in: CGSize(width: 1000, height: 800), padding: 0) == CGRect(x: 300, y: 200, width: 200, height: 200))
    }

    @Test func strayClickIsNoSelection() {
        #expect(ScreenGeometry.selection(from: [CGPoint(x: 5, y: 5), CGPoint(x: 8, y: 9)], in: CGSize(width: 100, height: 100)) == nil)
        #expect(ScreenGeometry.selection(from: [], in: CGSize(width: 100, height: 100)) == nil)
    }

    @Test func selectionStaysOnTheDisplay() {
        let s = ScreenGeometry.selection(from: [CGPoint(x: -20, y: 5), CGPoint(x: 60, y: 50)], in: CGSize(width: 50, height: 40), padding: 10)
        #expect(s == CGRect(x: 0, y: 0, width: 50, height: 40))
    }

    @Test func retinaCropIsTwicePoints() {
        let r = ScreenGeometry.cropRect(selection: CGRect(x: 90, y: 90, width: 140, height: 130),
                                        viewSize: CGSize(width: 1512, height: 982), imageSize: CGSize(width: 3024, height: 1964))
        #expect(r == CGRect(x: 180, y: 180, width: 280, height: 260))
    }

    @Test func scaledDisplayModeSnapsOutwardToWholePixels() {
        // 1.5 px per point (a "More Space" style mode captured at its native pixels).
        let r = ScreenGeometry.cropRect(selection: CGRect(x: 10.3, y: 20.5, width: 33.3, height: 10),
                                        viewSize: CGSize(width: 1000, height: 600), imageSize: CGSize(width: 1500, height: 900))!
        #expect(r == CGRect(x: 15, y: 30, width: 51, height: 16))
        // Covers every pixel the selection touches.
        #expect(r.minX <= 10.3 * 1.5 && r.maxX >= (10.3 + 33.3) * 1.5)
    }

    @Test func cropClipsToTheImage() {
        let r = ScreenGeometry.cropRect(selection: CGRect(x: 900, y: 500, width: 200, height: 200),
                                        viewSize: CGSize(width: 1000, height: 600), imageSize: CGSize(width: 2000, height: 1200))
        #expect(r == CGRect(x: 1800, y: 1000, width: 200, height: 200))
        #expect(ScreenGeometry.cropRect(selection: .zero, viewSize: .zero, imageSize: CGSize(width: 10, height: 10)) == nil)
    }

    @Test func secondaryDisplayToGlobal() {
        // A display to the left of and above the main one (AppKit: bottom-left origin).
        let frame = CGRect(x: -1920, y: 300, width: 1920, height: 1080)
        let g = ScreenGeometry.toGlobal(CGRect(x: 100, y: 50, width: 200, height: 100), screenFrame: frame)
        #expect(g == CGRect(x: -1820, y: 300 + 1080 - 150, width: 200, height: 100))
    }

    @Test func panelGoesRightThenLeftThenBelow() {
        let v = CGRect(x: 0, y: 0, width: 1500, height: 950)
        let p = CGSize(width: 380, height: 300)
        let right = ScreenGeometry.panelOrigin(selection: CGRect(x: 100, y: 400, width: 200, height: 150), panel: p, visible: v)
        #expect(right == CGPoint(x: 314, y: 250)) // top-aligned with the selection
        let left = ScreenGeometry.panelOrigin(selection: CGRect(x: 1200, y: 400, width: 200, height: 150), panel: p, visible: v)
        #expect(left == CGPoint(x: 1200 - 14 - 380, y: 250))
        let below = ScreenGeometry.panelOrigin(selection: CGRect(x: 300, y: 500, width: 900, height: 300), panel: p, visible: v)
        #expect(below == CGPoint(x: 300, y: 500 - 14 - 300))
    }

    @Test func bigSelectionGetsTheSpotCoveringLeast() {
        // Measured case: a wide selection on a 1470×956 display, Dock at the bottom. No spot is
        // fully clear; just below the selection covers none of it once clamped above the Dock.
        let v = CGRect(x: 0, y: 90, width: 1470, height: 819)
        let o = ScreenGeometry.panelOrigin(selection: CGRect(x: 370, y: 566, width: 780, height: 310), panel: CGSize(width: 400, height: 470), visible: v)
        #expect(o == CGPoint(x: 370, y: 90))
    }

    @Test func panelNeverLeavesTheVisibleArea() {
        let v = CGRect(x: -1920, y: 300, width: 1920, height: 1050)
        let p = CGSize(width: 380, height: 300)
        for s in [CGRect(x: -1900, y: 1300, width: 60, height: 40), CGRect(x: -1910, y: 305, width: 1900, height: 1040), CGRect(x: -40, y: 310, width: 30, height: 30)] {
            let o = ScreenGeometry.panelOrigin(selection: s, panel: p, visible: v)
            let r = CGRect(origin: o, size: p)
            #expect(v.contains(r), "panel \(r) outside \(v) for selection \(s)")
        }
    }
}

@Suite("Screen ask: conversation context")
struct ScreenAskSessionTests {
    func capture(_ n: Int) -> Tarn.Attachment {
        Tarn.Attachment(id: "cap\(n)", name: "Screen capture \(n)", kind: .image, size: 1000, text: "", file: "cap\(n).jpg")
    }

    @Test func emptyReturnAsksWhatIsThis() {
        var s = ScreenAskSession()
        s.add(capture(1), mode: .fresh)
        let m = s.submit("   ")
        #expect(m?.text == "What is this?")
        #expect(m?.attachments == [capture(1)])
        #expect(s.pending.isEmpty)
    }

    @Test func nothingToAskAboutWithoutACapture() {
        var s = ScreenAskSession()
        #expect(s.submit("hello") == nil)
        s.add(capture(1), mode: .fresh)
        _ = s.submit("what app is this")
        // A follow-up with an empty box and no new capture is ignored.
        #expect(s.submit("") == nil)
    }

    @Test func freshCaptureStartsANewContext() {
        var s = ScreenAskSession()
        s.add(capture(1), mode: .fresh)
        _ = s.submit("what is this")
        s.appendAnswer(Message(id: "a1", role: .assistant, createdAt: Date(), blocks: [.text("A chart.")], status: .done))
        s.add(capture(2), mode: .fresh)
        #expect(s.messages.isEmpty)
        #expect(s.captures == [capture(2)])
    }

    @Test func appendedCaptureJoinsTheConversation() {
        var s = ScreenAskSession()
        s.add(capture(1), mode: .fresh)
        _ = s.submit("what is this")
        s.appendAnswer(Message(id: "a1", role: .assistant, createdAt: Date(), blocks: [.text("A chart.")], status: .done))
        s.add(capture(2), mode: .append)
        #expect(s.messages.count == 2)
        let m = s.submit("and how does this compare?")
        #expect(m?.attachments == [capture(2)])
        #expect(s.captures == [capture(1), capture(2)])
        // The model sees the conversation in order, with both images still as pixels.
        let h = Prompt.history(s.messages, imageDataURL: { "data:\($0.id)" })
        #expect(h.count == 3)
        #expect((h[0]["content"] as? [[String: Any]])?.count == 2)
        #expect((h[2]["content"] as? [[String: Any]])?.count == 2)
    }

    @Test func appendWithNothingOpenActsFresh() {
        var s = ScreenAskSession()
        s.add(capture(1), mode: .append)
        #expect(s.captures == [capture(1)])
        #expect(s.submit("")?.attachments == [capture(1)])
    }

    @Test func followUpWithoutCaptureStillSeesTheImage() {
        var s = ScreenAskSession()
        s.add(capture(1), mode: .fresh)
        _ = s.submit("what is this")
        s.appendAnswer(Message(id: "a1", role: .assistant, createdAt: Date(), blocks: [.text("Xcode.")], status: .done))
        let m = s.submit("how do I run the tests here?")
        #expect(m?.attachments == nil)
        #expect(Prompt.needsVision(s.messages))
    }

    @Test func pendingCapturesAreCapped() {
        var s = ScreenAskSession()
        for i in 1...6 { s.add(capture(i), mode: .append) }
        #expect(s.pending.map(\.id) == ["cap3", "cap4", "cap5", "cap6"])
    }

    @Test func continueInChatKeepsTheExchange() {
        var s = ScreenAskSession()
        s.add(capture(1), mode: .fresh)
        _ = s.submit("")
        s.appendAnswer(Message(id: "a1", role: .assistant, createdAt: Date(), blocks: [.text("It is the Wi-Fi menu.")], status: .done))
        s.appendAnswer(Message(id: "a2", role: .assistant, createdAt: Date(), status: .streaming))
        let chat = s.chat()
        #expect(chat?.title == "Screen: What is this?")
        #expect(chat?.messages.map(\.id).contains("a2") == false) // an unfinished answer stays behind
        #expect(chat?.messages.first?.attachments == [capture(1)])
        #expect(ScreenAskSession().chat() == nil)
    }
}

@Suite("Acting on the screen: click versus drag")
struct PointerGestureTests {
    @Test func aPressWithoutMovingIsAClick() {
        #expect(PointerGesture.classify([CGPoint(x: 100, y: 100)]) == .click(CGPoint(x: 100, y: 100)))
        // A trackpad tap wobbles a point or two.
        let jitter = [CGPoint(x: 100, y: 100), CGPoint(x: 101.5, y: 99), CGPoint(x: 102, y: 101), CGPoint(x: 103.9, y: 100)]
        #expect(PointerGesture.classify(jitter) == .click(CGPoint(x: 100, y: 100)))
    }

    @Test func movingFourPointsOrMoreIsAStroke() {
        #expect(PointerGesture.classify([CGPoint(x: 100, y: 100), CGPoint(x: 104, y: 100)]) == .stroke)
        #expect(PointerGesture.classify([CGPoint(x: 100, y: 100), CGPoint(x: 103, y: 103)]) == .stroke) // 4.2 pt diagonally
        // Coming back to the start doesn't turn a drag into a click.
        #expect(PointerGesture.classify([CGPoint(x: 0, y: 0), CGPoint(x: 40, y: 0), CGPoint(x: 0, y: 1)]) == .stroke)
        #expect(PointerGesture.classify([]) == .stroke)
    }
}

@Suite("Acting on the screen: what closes the overlay")
struct OverlayExitTests {
    let start = CGPoint(x: 500, y: 400)

    @Test func lettingGoOfTheKeysNeverClosesIt() {
        // Nothing in the rule looks at the keys any more: it stays until it is used, cancelled
        // or left alone.
        let e = OverlayExit(start: start, shownAt: 10)
        #expect(!e.abandoned(at: 10.4))
        #expect(!e.abandoned(at: 19.9))
    }

    @Test func leftUntouchedItGoesAwayAfterTenSeconds() {
        var e = OverlayExit(start: start, shownAt: 10)
        #expect(OverlayExit.untouched == 10)
        #expect(e.abandoned(at: 20))
        // A hand resting on the trackpad (4.5 pt) is not using it.
        e.pointer(CGPoint(x: 504, y: 402))
        #expect(e.abandoned(at: 20))
        // A real move is: it stays for the circle, however long that takes to start.
        e.pointer(CGPoint(x: 510, y: 400))
        #expect(e.engaged && !e.abandoned(at: 25))
    }

    @Test func pressingCountsAsUsingIt() {
        var e = OverlayExit(start: start, shownAt: 10)
        e.pressed() // a click or the start of a circle
        #expect(!e.abandoned(at: 60))
    }

    @Test func holdingTheKeysAgainClosesItUnlessACircleIsBeingDrawn() {
        var e = OverlayExit(start: start, shownAt: 10)
        #expect(e.chordCloses)
        e.pointer(CGPoint(x: 600, y: 400))
        #expect(e.chordCloses)
        e.pressed()
        #expect(!e.chordCloses)
        e.strokeDiscarded()
        #expect(e.chordCloses)
    }

    @Test func aKeyPressCancelsOnlyWhileNothingIsDrawn() {
        var e = OverlayExit(start: start, shownAt: 10)
        #expect(e.cancels(keyAt: 10.5))
        #expect(!e.cancels(keyAt: 9.9)) // typed before the overlay opened
        e.pressed()
        #expect(!e.cancels(keyAt: 11))
        // A stroke too small to select was thrown away: the screen is clean again.
        e.strokeDiscarded()
        #expect(e.cancels(keyAt: 12))
        // Moving alone doesn't protect against a key press.
        var moved = OverlayExit(start: start, shownAt: 10)
        moved.pointer(CGPoint(x: 600, y: 400))
        #expect(moved.cancels(keyAt: 11))
    }

    @Test func theFailsafeIsStillThirtySeconds() {
        #expect(OverlayFailsafe.timeout == 30)
        #expect(OverlayFailsafe(shownAt: 0).shouldDismiss(at: 30, drawing: false))
    }
}

@Suite("Acting on the screen: the quick bar's shortcut")
struct QuickBarShortcutTests {
    @Test func everyChoiceParses() {
        let displays = QuickBarShortcut.choices.compactMap { QuickBarShortcut.parse($0)?.display }
        #expect(displays == ["⌥Space", "⌃Space", "⌥⌘Space", "⇧⌘Space"])
        #expect(QuickBarShortcut.choices.allSatisfy { QuickBarShortcut.parse($0)?.keyCode == 49 })
    }

    @Test func carbonModifiersMatchTheKeys() {
        // Carbon's cmdKey 0x100, shiftKey 0x200, optionKey 0x800, controlKey 0x1000.
        #expect(QuickBarShortcut.parse("option+space")?.carbonModifiers == 0x0800)
        #expect(QuickBarShortcut.parse("control+space")?.carbonModifiers == 0x1000)
        #expect(QuickBarShortcut.parse("option+command+space")?.carbonModifiers == 0x0900)
        #expect(QuickBarShortcut.parse("shift+command+space")?.carbonModifiers == 0x0300)
    }

    @Test func spellingAndOrderDontMatter() {
        #expect(QuickBarShortcut.parse("Space + Alt") == QuickBarShortcut.parse("option+space"))
        #expect(QuickBarShortcut.parse("cmd+opt+space") == QuickBarShortcut.parse("option+command+space"))
        #expect(QuickBarShortcut.parse("ctrl+space")?.display == "⌃Space")
    }

    @Test func nonsenseIsRefused() {
        for raw in ["", "space", "option", "option+", "option+f13", "option+space+k", "hyper+space"] {
            #expect(QuickBarShortcut.parse(raw) == nil, "\(raw)")
        }
    }

    @Test func theDefaultIsAChoice() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(QuickBarShortcut.choices.contains(s.quickBarShortcut))
    }
}

@Suite("Acting on the screen: what each request does")
struct ActRequestTests {
    @Test func atMostThreeOptionsBesideTheField() {
        // Copy text is the circle's first option, so two more fit beside it.
        #expect(ActMenu.circlePrimary.count == 2)
        #expect(ActMenu.writePrimary.count == 3 && ActMenu.quickPrimary.count == 3)
        // Copy again is the follow-ups' third.
        #expect(ActMenu.followPrimary == [.shorter, .formal])
        #expect(ActMenu.quickPrimary == [.fix, .reply, .summarize])
        #expect(ActMenu.writePrimary == [.reply, .fix, .continueWriting])
        // Nothing is lost: each action is either beside the field or in "more", once.
        for all in [ActMenu.circle, ActMenu.write, ActMenu.quick, ActMenu.followUps] { #expect(Set(all).count == all.count) }
    }

    @Test func typedRequestsForTextAreToldApartFromQuestions() {
        let text = ["write a polite no", "Draft a reply saying I'm in", "reply yes", "Translate this to Spanish",
                    "make it shorter", "turn this into a table", "Can you write a reply?", "please fix the typos",
                    "rewrite this more casually", "tell him I'll be late", "summarize this as an email", "extract the dates"]
        for t in text { #expect(ActIntent.asksForText(t), "\(t)") }
        let questions = ["What is this?", "what does this error mean", "Why is this button grey?", "how do I turn this off",
                         "is this a scam", "tell me what this does", "Can you see the total?", "summarize this", "", "   ",
                         "explain the second paragraph", "which one is cheaper"]
        for q in questions { #expect(!ActIntent.asksForText(q), "\(q)") }
    }

    /// What is typed under "ask something else" is sorted by plain rules: a question is answered
    /// in the box, new text is typed, a change to what is there is copied, "copy" just copies.
    @Test func whatIsTypedGoesToTheRightPlace() {
        let routes: [(String, ActIntent.Route)] = [
            // Questions stay in the box.
            ("what is this", .question), ("is this email formal enough?", .question), ("why so formal", .question),
            ("a simple explanation", .question), ("tell me if this is friendly", .question), ("a bug in the code", .question),
            ("in the terminal", .question), ("no way this is real", .question), ("kind of confusing", .question),
            ("explain like i'm five", .question), ("tl;dr", .question), ("thoughts", .question), ("like what", .question),
            // New text to send is typed.
            ("write a polite no", .write), ("type me a reply in hindi", .write), ("type that I'm busy today", .write), ("reply in a friendly tone", .write), ("say I'll be ten minutes late", .write),
            ("friendly reply", .write), ("a formal email declining", .write), ("funny tweet about this", .write),
            ("let him know I'm in", .write), ("ask for the invoice", .write), ("can you draft a reply?", .write),
            ("summarize this as an email", .write),
            // A change to what is there is shown and copied.
            ("translate to hindi", .produce), ("in hindi", .produce), ("hindi", .produce), ("make it shorter", .produce),
            ("fix the typos", .produce), ("shorter", .produce), ("more formal", .produce), ("friendly tone", .produce),
            ("keep it brief", .produce), ("extract the dates", .produce), ("turn this into a table", .produce),
            ("list the names as bullets", .produce),
            // Copying.
            ("copy", .copyAll), ("copy this", .copyAll), ("Copy the text", .copyAll), ("just copy all of it", .copyAll),
            ("copy to clipboard", .copyAll), ("copy as csv", .copyTable), ("copy the table", .copyTable), ("csv", .copyTable),
            ("as csv", .copyTable), ("copy the phone number", .copyPart), ("copy just the second paragraph", .copyPart),
            ("copy the error code", .copyPart),
        ]
        for (typed, want) in routes { #expect(ActIntent.route(typed) == want, "\(typed)") }
    }

    /// With a message circled, a tone alone (or what to say) means a reply, typed into the app.
    @Test func aToneAloneRepliesToACircledMessage() {
        for t in ["friendly", "formal", "more excited", "shorter", "in two lines", "like a pirate", "yes, but ask for Friday",
                  "sorry, can't make it", "funny", "friendly, in hindi", "with emojis", "something warm"] {
            #expect(ActIntent.route(t, message: true) == .write, "\(t)")
            #expect(ActIntent.read(t, message: true).bare, "\(t)")
        }
        // A longer note of what to say is still that, not a question (it used to be sent to the
        // model as a question, which answered it or sent it back).
        #expect(ActIntent.route("haan bol de, 4 log, kabir ko nahi bola", message: true) == .write)
        #expect(ActIntent.route("tell her I already ate and I will come on saturday not friday", message: true) == .write)
        #expect(ActIntent.route("haan bol de, 4 log, kabir ko nahi bola aur table 8 baje ki") == .question)
        #expect(ActIntent.route("why is he asking about the invoice again when I sent it", message: true) == .question)
        // Still questions, still copies, still translations.
        #expect(ActIntent.route("who sent this", message: true) == .question)
        #expect(ActIntent.route("what should I say", message: true) == .question)
        #expect(ActIntent.route("no idea what this means", message: true) == .question)
        #expect(ActIntent.route("copy", message: true) == .copyAll)
        #expect(ActIntent.route("in english", message: true) == .produce)
        #expect(ActIntent.route("translate this", message: true) == .produce)
        // Without a message, what to say is not guessed at.
        #expect(ActIntent.route("yes, but ask for Friday") == .question)
        #expect(ActIntent.route("in two lines") == .question)
    }

    /// The quick bar opens with whatever was copied last. What is typed uses it only when it is
    /// about it; anything that stands by itself is asked without it.
    @Test func theQuickBarLeavesTheCopiedTextOutOfUnrelatedRequests() {
        let about = ["fix this", "what does this mean", "is it polite enough?", "shorter", "more formal", "in hindi", "translate",
                     "summarize", "explain", "reply", "write a reply", "reply to the email", "rewrite more casually", "fix the typos",
                     "make it friendlier", "copy the phone number", "tl;dr", "can you fix this?", "turn into bullet points",
                     "what's wrong with the code", "friendly reply", "formal"]
        for t in about { #expect(ActIntent.refersToText(t), "\(t)") }
        let alone = ["what is the capital of France", "write an email to my landlord about the leak", "how do I undo a git commit",
                     "translate good morning to French", "convert 5 km to miles", "explain quantum tunnelling simply",
                     "give me three names for a coffee shop", "draft a tweet about shipping Tarn 0.4.1", "who wrote Dune", "", "   ",
                     "make a table of the planets and their moons", "a polite email to my landlord", "funny tweet about mondays"]
        for t in alone { #expect(!ActIntent.refersToText(t), "\(t)") }
    }

    /// "This" with a thing after it names that thing, which may be on the screen the quick bar
    /// can't see; it doesn't tick an old copied text (a shell command was answered as the deadline).
    @Test func thisWithAThingAfterItIsNotTheCopiedText() {
        for t in ["A polite way to say this deadline is not realistic?", "how do I tell my boss this plan won't work",
                  "is this week's standup still on?", "these numbers look off, why?", "how to decline that meeting politely"] {
            #expect(!ActIntent.refersToText(t), "\(t)")
        }
        for t in ["is this a yes or a no?", "does this sound rude?", "make this shorter", "this in hindi", "translate this note",
                  "summarize these notes", "explain this error", "what is this", "rewrite this more casually", "is that right"] {
            #expect(ActIntent.refersToText(t), "\(t)")
        }
    }

    /// A big circle is shrunk until the model can't read it, so the words the Mac read go along.
    @Test func theWordsGoAlongWhenThePictureCannotBeRead() {
        // What happened on 4 December 2026: 2,940 × 1,580 pixels sent as 1,024 × 551.
        #expect(ReadText.shrunkPastReading(pixels: CGSize(width: 2940, height: 1580)))
        // A message-sized circle is sent whole, or nearly: the picture is enough.
        #expect(!ReadText.shrunkPastReading(pixels: CGSize(width: 1000, height: 600)))
        #expect(!ReadText.shrunkPastReading(pixels: CGSize(width: 1400, height: 800)))
        #expect(ReadText.shrunkPastReading(pixels: CGSize(width: 600, height: 1800)))
        let few = "Could we move our meeting to Friday at 11 instead?"
        let many = Array(repeating: "word", count: 130).joined(separator: " ")
        #expect(!ReadText.goesAlong(few, shrunk: false))
        #expect(ReadText.goesAlong(few, shrunk: true))
        #expect(ReadText.goesAlong(many, shrunk: false))
        // A label is never worth sending.
        #expect(!ReadText.goesAlong("Save", shrunk: true))
    }

    /// The wording that keeps a reply a reply and a rewrite a rewrite (each line answers a
    /// failure seen with the 9B on 4 December 2026).
    @Test func repliesAndRewritesAreAskedForPlainly() {
        let reply = TextAction.reply.instruction()
        #expect(reply.contains("the user is answering them") && reply.contains("never write to the user") && reply.contains("don’t repeat anyone’s words back"))
        #expect(reply.contains("one line to a short message") && reply.contains("a few sentences to a long one"))
        #expect(!reply.lowercased().contains("keep it short"))
        // A change to text that is handed over: the text first, in tags, then the task, then
        // the rule that everything said stays and the text is not answered (measured order).
        let said = "hey can u send the report by tmrw"
        for a in [TextAction.fix, .shorter, .longer, .formal, .friendly, .translate] {
            let r = TextAction.rewrite(a, of: said)
            #expect(r.hasPrefix("The user wrote this message") && r.contains("<message>\n\(said)\n</message>"), "\(a)")
            let task = r.components(separatedBy: "</message>").last ?? ""
            #expect(task.contains("Don’t reply to the message") && task.contains("Give only"), "\(a)")
            #expect(!task.contains(said), "\(a)")
        }
        for a in [TextAction.shorter, .longer, .formal, .friendly] { #expect(TextAction.rewrite(a, of: said).hasSuffix(TextAction.keepAll), "\(a)") }
        #expect(TextAction.keepAll.contains("Say everything the user says") && TextAction.keepAll.contains("stay a quotation"))
        #expect(TextAction.rewrite(.fix, of: said).contains("writing shortened words out in full"))
        let own = TextAction.rewrite(as: "like a pirate", of: said)
        #expect(own.contains("<message>") && own.contains("the way they describe: “like a pirate”") && own.hasSuffix(TextAction.keepAll))
        // The tags never reach the person's app.
        #expect(DeliveredText.clean("<message>\nHello there.\n</message>") == "Hello there.")
        #expect(TextServices.clean("<message>Hello there.</message>") == "Hello there.")
        // A summary and an explanation are sized to what is there.
        #expect(TextAction.summarize.instruction().contains("Match the length"))
        #expect(TextAction.friendly.instruction().contains("about the same length"))
    }

    @Test func theModelIsToldWhatKindOfTextIsWanted() {
        // A question goes as it was typed.
        #expect(ActIntent.instruction("what is this") == nil)
        #expect(ActIntent.instruction("copy") == nil)
        // A tone alone, to a message: a reply in it, and only the reply.
        let reply = ActIntent.instruction("friendly", message: true) ?? ""
        #expect(reply == TextAction.reply(told: "friendly") && reply.contains("says what the reply should do: friendly"))
        // What to say, rather than how: it decides the reply.
        #expect((ActIntent.instruction("yes, but ask for Friday", message: true) ?? "").contains("has decided what the reply says, in their own words: “yes, but ask for Friday”."))
        // A tone alone on something else: the model is told both readings.
        let open = ActIntent.instruction("more formal") ?? ""
        #expect(open.contains("the reply they would send") && open.contains("their own unfinished writing") && open.contains("“more formal”"))
        // On the person's own selected words it is a rewrite of them.
        let own = ActIntent.instruction("friendlier", ownText: true) ?? ""
        #expect(own.hasPrefix("Rewrite the attached text") && own.contains("“friendlier”"))
        #expect((ActIntent.instruction("in hindi") ?? "").hasPrefix("Translate this"))
        #expect((ActIntent.instruction("copy the phone number") ?? "").contains("character for character"))
        // A request with its own verb goes as it was typed, with the "only the text" ending.
        #expect(ActIntent.instruction("write a polite no") == TextAction.custom("write a polite no", producesText: true))
    }

    /// To a circled message, a short note of what to answer decides the reply: "polite no" and
    /// "no" to an email asking for slides came back as "I'll get started on the 15 slides", and
    /// "say yes" came back as the single word "yes" (9B, 23 December 2026).
    @Test func whatIsTypedAboutAReplyDecidesIt() {
        for t in ["a polite no", "polite no", "no", "decline, I'm at capacity", "yes, but ask for Friday", "say yes",
                  "ask what the deadline is", "write a polite no", "tell her I'm out until Monday", "draft a reply saying no"] {
            let i = ActIntent.instruction(t, message: true, channel: .email, name: "Rishab") ?? ""
            #expect(i == TextAction.reply(channel: .email, name: "Rishab", told: t, decides: true), "\(t)")
            #expect(i.contains("has decided what the reply says, in their own words: “\(t)”") && !i.contains("Answer each thing it asks"), "\(t)")
            #expect(ActIntent.route(t, message: true) == .write, "\(t)")
        }
        // Only how it should sound: the usual reply, in that tone.
        for t in ["friendly", "a formal reply", "more formal", "write a friendly reply", "reply"] {
            #expect(ActIntent.instruction(t, message: true, channel: .email, name: "Rishab") == TextAction.reply(channel: .email, name: "Rishab", told: t), "\(t)")
        }
        // New text that isn't the reply, and anything typed with no message circled, go as before.
        #expect(ActIntent.instruction("write a tweet about this", message: true) == TextAction.custom("write a tweet about this", producesText: true))
        #expect(ActIntent.instruction("say yes") == TextAction.custom("say yes", producesText: true))
        // The line that picks the answer goes; the rules on facts and form stay.
        for c in [Sense.Channel.chat, .work, .email, .post, .unknown] {
            let picked = TextAction.reply(channel: c, name: "Rishab")
            let decided = TextAction.reply(channel: c, name: "Rishab", told: "no", decides: true)
            #expect(decided.contains("“no”") && decided.contains("Nothing in the message changes that decision"), "\(c)")
            for line in ["Agree to plans", "Say yes to what is asked", "Answer each thing it asks", "answer what it asks", "agree, push back"] {
                #expect(!decided.contains(line), "\(c) \(line)")
            }
            #expect(decided.contains("never write to Rishab") && decided.hasSuffix("no quotation marks."), "\(c)")
            #expect(picked.contains("never write to Rishab") && !picked.contains("has decided"), "\(c)")
        }
        #expect(TextAction.reply(channel: .chat, name: "Rishab", told: "no", decides: true).contains("don’t guess it"))
        #expect(TextAction.reply(channel: .email, name: "Rishab", told: "no", decides: true).contains("is never made up"))
        // A work chat's way out of unknowns turned every decided "no" into "I'll check on that part".
        #expect(TextAction.reply(channel: .work, name: "Rishab").contains("say you’ll check on that part"))
        let work = TextAction.reply(channel: .work, name: "Rishab", told: "no", decides: true)
        #expect(!work.contains("check on that part") && work.contains("is not made up"))
    }

    @Test func eachActionDeliversOrAnswers() {
        // Circle: Explain and Summarize answer in the box; Reply, Table and Translate hand text over.
        #expect(ActMenu.circle.filter { ActRequest.action($0).producesText(in: .ask) } == [.reply, .table, .translate])
        #expect(ActMenu.circle.filter { !ActRequest.action($0).producesText(in: .ask) } == [.summarize, .explain])
        // Write here: everything is text for the spot that was clicked, typed requests included.
        #expect(ActMenu.write.allSatisfy { ActRequest.action($0).producesText(in: .write) })
        #expect(ActRequest.typed("something about the weather").producesText(in: .write))
        // Quick bar: Summarize answers in the box; the rest is text to paste.
        #expect(ActMenu.quick.filter { !ActRequest.action($0).producesText(in: .quick) } == [.summarize])
        // Follow-ups rewrite text that was handed over, so they hand it over again.
        #expect(ActMenu.followUps.allSatisfy { $0.producesText })
        #expect(!ActRequest.typed("what is this").producesText(in: .ask))
        #expect(ActRequest.typed("write a reply").producesText(in: .quick))
    }

    @Test func writeHereLabelsAndWords() {
        #expect(ActMenu.write.map(ActMenu.writeLabel) == ["Draft a reply", "Fix", "Continue", "Shorter", "More formal"])
        // Every write instruction points the model at the ring and ends with the shared wording.
        for a in ActMenu.write {
            let i = WriteHere.instruction(.action(a))
            #expect(i.contains("ring") && i.hasSuffix(a.instruction()), "\(a)")
        }
        #expect(WriteHere.instruction(.typed("say thanks")).contains("say thanks"))
        #expect(WriteHere.instruction(.typed("say thanks")).contains("Reply with only"))
    }

    @Test func writeHereContextPutsTheClickFirst() {
        let c = WriteHere.context(near: "Thanks for the update", all: "From: Sam\nCan we move Friday?\nThanks for the update")
        #expect(c.hasPrefix("Near the ring"))
        #expect(c.contains("The whole window:\nFrom: Sam"))
        #expect(WriteHere.context(near: "", all: "Only this").hasPrefix("The whole window"))
    }
}

@Suite("Acting on the screen: reading text first")
struct ReadTextTests {
    @Test func onlyAMeaningfulAmountOfTextGoesAlong() {
        #expect(!ReadText.meaningful("OK"))
        #expect(!ReadText.meaningful("Save  Cancel  · —"))
        #expect(ReadText.meaningful("Total due 250 dollars by Friday"))
        #expect(ReadText.words("a — b 12 ·") == 3)
    }

    @Test func longTextIsCutAndPreviewsAreShort() {
        let long = String(repeating: "word ", count: 5000)
        #expect(ReadText.forModel(long).count <= ReadText.maxChars + 4)
        let p = ReadText.preview("one\ntwo\nthree\nfour", lines: 3)
        #expect(p == "one\ntwo\nthree\n…")
        #expect(ReadText.preview(String(repeating: "x", count: 100), width: 10).count == 10)
    }

    @Test func answersAreCleanedBeforeTheyArePasted() {
        #expect(DeliveredText.clean("```\nName\tAge\nAda\t36\n```") == "Name\tAge\nAda\t36")
        #expect(DeliveredText.clean("```tsv\nA\tB\n```") == "A\tB")
        #expect(DeliveredText.clean("\"Sounds good, see you then!\"") == "Sounds good, see you then!")
        #expect(DeliveredText.clean("“Thanks!”") == "Thanks!")
        // Two quoted passages are content, not wrapping.
        #expect(DeliveredText.clean("\"Yes\" and \"no\"") == "\"Yes\" and \"no\"")
        #expect(DeliveredText.clean("  Hi Sam,\n\nSure.  ") == "Hi Sam,\n\nSure.")
    }
}

@Suite("Acting on the screen: write here geometry")
struct WriteGeometryTests {
    typealias W = WriteGeometry.WindowInfo

    @Test func picksTheFrontWindowUnderTheClickButNeverTarns() {
        let windows = [
            W(bounds: CGRect(x: 0, y: 0, width: 3000, height: 2000), pid: 99, layer: 0),   // Tarn's own overlay
            W(bounds: CGRect(x: 100, y: 0, width: 600, height: 30), pid: 5, layer: 25),     // a menu bar item
            W(bounds: CGRect(x: 380, y: 380, width: 40, height: 40), pid: 6, layer: 0),     // too small to be a window
            W(bounds: CGRect(x: 200, y: 200, width: 800, height: 600), pid: 7, layer: 0),   // Mail, in front
            W(bounds: CGRect(x: 0, y: 0, width: 1400, height: 900), pid: 8, layer: 0),      // Safari, behind
        ]
        #expect(WriteGeometry.window(at: CGPoint(x: 400, y: 400), in: windows, ownPid: 99) == CGRect(x: 200, y: 200, width: 800, height: 600))
        #expect(WriteGeometry.window(at: CGPoint(x: 1200, y: 850), in: windows, ownPid: 99) == CGRect(x: 0, y: 0, width: 1400, height: 900))
        #expect(WriteGeometry.window(at: CGPoint(x: 2000, y: 1500), in: windows, ownPid: 99) == nil)
    }

    @Test func quartzAndOverlayCoordinatesAgree() {
        // Main display 1512×982; a second display above and to the left of it.
        let mainH: CGFloat = 982
        let main = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let upper = CGRect(x: -400, y: 982, width: 1920, height: 1080)
        for screen in [main, upper] {
            let p = CGPoint(x: 300, y: 250) // overlay points on that display
            let q = WriteGeometry.localToQuartz(p, screenFrame: screen, mainHeight: mainH)
            let window = CGRect(x: q.x - 100, y: q.y - 50, width: 400, height: 300)
            let local = WriteGeometry.quartzToLocal(window, screenFrame: screen, mainHeight: mainH)
            #expect(local == CGRect(x: 200, y: 200, width: 400, height: 300))
        }
        // The upper display's top-left corner is above the main display in Quartz (negative y).
        #expect(WriteGeometry.localToQuartz(.zero, screenFrame: upper, mainHeight: mainH) == CGPoint(x: -400, y: -1080))
    }

    @Test func regionIsTheWindowOrAGenerousAreaAroundTheClick() {
        let display = CGSize(width: 1512, height: 982)
        let click = CGPoint(x: 700, y: 600)
        let window = CGRect(x: 300, y: 200, width: 900, height: 700)
        #expect(WriteGeometry.region(click: click, window: window, bounds: display) == window)
        // A window running off the display is clipped to it.
        #expect(WriteGeometry.region(click: click, window: CGRect(x: -100, y: 100, width: 1000, height: 1200), bounds: display)
                == CGRect(x: 0, y: 100, width: 900, height: 882))
        // No window: wider than tall, and more above the click than below.
        let r = WriteGeometry.region(click: click, window: nil, bounds: display)
        #expect(r == CGRect(x: 250, y: 120, width: 900, height: 640))
        #expect(click.y - r.minY > r.maxY - click.y)
        // Near an edge it stays on the display.
        let edge = WriteGeometry.region(click: CGPoint(x: 20, y: 30), window: nil, bounds: display)
        #expect(edge.minX == 0 && edge.minY == 0 && edge.width == 470)
    }
}

@Suite("Acting on the screen: the box's conversation")
struct ActSessionTests {
    func capture(_ n: Int) -> Tarn.Attachment {
        Tarn.Attachment(id: "cap\(n)", name: "Screen capture \(n)", kind: .image, size: 1000, text: "", file: "cap\(n).jpg")
    }

    @Test func anActionShowsItsLabelAndSendsItsInstruction() {
        var s = ScreenAskSession()
        s.add(capture(1), mode: .fresh)
        let m = s.submit("", instruction: TextAction.reply.instruction(), label: "Reply")
        #expect(m?.text == TextAction.reply.instruction())
        #expect(m.map(s.label) == "Reply")
        #expect(m?.attachments == [capture(1)])
        // A typed question shows as typed.
        s.appendAnswer(Message(id: "a1", role: .assistant, createdAt: Date(), blocks: [.text("Sure, Friday works.")], status: .done))
        let q = s.submit("make it warmer")
        #expect(q.map(s.label) == "make it warmer")
    }

    @Test func textReadFromThePictureIsNotAThumbnail() {
        var s = ScreenAskSession()
        s.add(capture(1), mode: .fresh)
        let m = s.submit("what is the total?")!
        s.attach(Tarn.Attachment(id: "t1", name: "Text read from the picture", kind: .text, size: 10, text: "Total 250"), to: m.id)
        #expect(s.captures == [capture(1)])
        // The model reads it with the question; the picture still goes as pixels.
        let h = Prompt.history(s.messages, imageDataURL: { "data:\($0.id)" })
        let parts = h[0]["content"] as? [[String: Any]]
        #expect((parts?[0]["text"] as? String)?.contains("Total 250") == true)
        #expect(parts?.count == 2)
    }

    @Test func theQuickBarAsksWithoutAPicture() {
        var s = ScreenAskSession(kind: .quick)
        let m = s.submit("", instruction: TextAction.fix.instruction(), label: "Fix",
                         context: [Tarn.Attachment(id: "c", name: "Copied text", kind: .text, size: 5, text: "teh cat")])
        #expect(m != nil)
        #expect(!Prompt.needsVision(s.messages))
        #expect(Prompt.userContent(s.messages[0], attachmentChars: 1000).contains("teh cat"))
        // An empty quick bar asks nothing.
        var empty = ScreenAskSession(kind: .quick)
        #expect(empty.submit("  ") == nil)
    }

    @Test func aCircleAfterWriteHereStartsOver() {
        var s = ScreenAskSession()
        s.add(capture(1), mode: .fresh, kind: .write)
        #expect(s.kind == .write)
        _ = s.submit("", instruction: "w", label: "Fix what I wrote")
        // ⇧⌥⌘ "add another part" into a write-here box is a fresh question about the circle.
        s.add(capture(2), mode: .append)
        #expect(s.kind == .ask && s.messages.isEmpty && s.captures == [capture(2)])
    }

    @Test func chatTitlesSayWhereTheyCameFrom() {
        for (kind, prefix) in [(PanelKind.ask, "Screen"), (.write, "Writing"), (.quick, "Quick")] {
            var s = ScreenAskSession(kind: kind)
            if kind != .quick { s.add(capture(1), mode: .fresh, kind: kind) }
            _ = s.submit("", instruction: "long instruction", label: "Draft a reply")
            s.appendAnswer(Message(id: "a", role: .assistant, createdAt: Date(), blocks: [.text("Hi")], status: .done))
            #expect(s.chat()?.title == "\(prefix): Draft a reply")
        }
    }

    @Test func eachBoxHasItsOwnPromptWithNoDate() {
        let prompts = [PanelKind.ask, .write, .quick].map { ScreenAskSession.systemPrompt($0) }
        #expect(Set(prompts).count == 3)
        #expect(prompts[1].contains("ring"))
        for p in prompts {
            #expect(p.contains("only that text") || p.contains("only the text"))
            #expect(!p.contains("2026"))
        }
    }
}

#if DEBUG
@Suite("Screen ask: Debug hooks")
struct ScreenAskDebugHookTests {
    /// Regression: a Debug build launched with no hook arguments switched the overlay to
    /// click-through and suppressed permission prompts, so a person could not circle or press Esc.
    @Test func plainLaunchIsNotAutomation() {
        let name = "tarn.tests.screenask.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        #expect(!ScreenAskController.automationRequested(d))
        d.set("YES", forKey: "TarnScreenAskFocus") // the focus flag alone starts no hook
        #expect(!ScreenAskController.automationRequested(d))
        for key in ScreenAskController.automationKeys {
            d.set("x", forKey: key)
            #expect(ScreenAskController.automationRequested(d))
            d.removeObject(forKey: key)
        }
    }
}
#endif
