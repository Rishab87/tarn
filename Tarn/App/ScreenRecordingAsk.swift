import AppKit
import Observation
import SwiftUI

/// Asking for Screen Recording, the one permission "Ask about your screen" needs, the same way
/// everywhere: the onboarding practice step, the card people who update see once, and (if the
/// ask panel adopts `ScreenRecordingRow`) the box that opens when ⌥⌘ is held without it.
///
/// macOS shows its own Screen Recording dialog only the first time an app asks; later requests
/// show nothing. So "Allow" asks macOS on the first press and opens System Settings at Privacy &
/// Security → Screen Recording after that. Whether Tarn has asked is saved, so this holds across
/// launches.
@MainActor @Observable
final class ScreenRecordingAccess {
    static let shared = ScreenRecordingAccess()

    enum Action: Equatable { case none, askMacOS, openSettings }

    /// What a press of Allow does.
    nonisolated static func action(asked: Bool, granted: Bool) -> Action {
        if granted { return .none }
        return asked ? .openSettings : .askMacOS
    }

    private(set) var granted: Bool
    private(set) var asked = false

    /// Where `asked` is kept. AppModel points these at its settings at boot.
    @ObservationIgnored var loadAsked: () -> Bool = { false } { didSet { asked = loadAsked() } }
    @ObservationIgnored var saveAsked: (Bool) -> Void = { _ in }
    /// The effects of Allow; tests replace them.
    @ObservationIgnored var askMacOS: () -> Void = { ScreenCapture.requestPermission() }
    @ObservationIgnored var openSettings: () -> Void = { NSWorkspace.shared.open(ScreenAskController.screenRecordingSettings) }
    @ObservationIgnored var check: () -> Bool = { ScreenCapture.permitted }

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var watchers = 0
    /// Debug: -TarnScreenRecording granted|missing shows that state whatever macOS says.
    @ObservationIgnored private let forced: Bool?

    init(forced: Bool? = ScreenRecordingAccess.debugForced) {
        self.forced = forced
        granted = forced ?? false
        if forced == nil { granted = check() }
    }

    var buttonTitle: String { asked ? "Open Settings" : "Allow" }

    func allow() {
        switch Self.action(asked: asked, granted: granted) {
        case .none: break
        case .askMacOS:
            noteAsked()
            askMacOS()
        case .openSettings:
            openSettings()
        }
        refresh()
    }

    /// Something else asked macOS (holding ⌥⌘ on the practice screen), so the dialog is used up.
    func noteAsked() {
        guard !asked else { return }
        asked = true
        saveAsked(true)
    }

    func refresh() {
        let now = forced ?? check()
        if now != granted { granted = now }
    }

    /// macOS has no callback for privacy changes: check every two seconds while a view that shows
    /// the state is on screen.
    func startWatching() {
        watchers += 1
        refresh()
        guard timer == nil else { return }
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stopWatching() {
        watchers = max(0, watchers - 1)
        guard watchers == 0 else { return }
        timer?.invalidate()
        timer = nil
    }

    nonisolated static var debugForced: Bool? {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "TarnScreenRecording") {
        case "granted": return true
        case "missing": return false
        default: return nil
        }
        #else
        return nil
        #endif
    }
}

/// The card shown once to people who used Tarn before "Ask about your screen" was on by default.
enum ScreenAskIntro {
    /// On the launch that switched the feature on for an existing install, and only if it is still
    /// on, Screen Recording is missing, and the card was never shown.
    static func shows(switchedOnThisLaunch: Bool, onboarded: Bool, screenAsk: Bool, granted: Bool, alreadyShown: Bool) -> Bool {
        switchedOnThisLaunch && onboarded && screenAsk && !granted && !alreadyShown
    }
}

// MARK: - Views

/// One line on why Tarn needs Screen Recording, with live status and the Allow button. Reusable
/// anywhere: the practice step, the intro card and the ask panel.
struct ScreenRecordingRow: View {
    var access = ScreenRecordingAccess.shared

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: access.granted ? "checkmark.circle.fill" : "circle.dashed")
                .font(.system(size: 17))
                .foregroundStyle(access.granted ? Color.water : .secondary)
                .contentTransition(.symbolEffect(.replace))
            VStack(alignment: .leading, spacing: 3) {
                Text(access.granted ? "Screen Recording is allowed. Tarn can see what you circle." : "Tarn needs macOS’s Screen Recording permission to see what you circle.")
                    .fixedSize(horizontal: false, vertical: true)
                if !access.granted, access.asked {
                    Text("After you switch Tarn on in System Settings, macOS may ask you to quit and reopen Tarn.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if !access.granted {
                Button(access.buttonTitle) { access.allow() }
                    .buttonStyle(.glass)
            }
        }
        .animation(.smooth, value: access.granted)
        .animation(.smooth, value: access.asked)
        .onAppear { access.startWatching() }
        .onDisappear { access.stopWatching() }
    }
}

/// "New: ask about anything on your screen", over the main window once after the update.
struct ScreenAskIntroCard: View {
    @Environment(AppModel.self) private var model
    var access = ScreenRecordingAccess.shared

    var body: some View {
        ZStack {
            // Dim the chat behind so the card reads on its own.
            Color.black.opacity(0.32).ignoresSafeArea()
                .contentShape(.rect)
                .onTapGesture {}
            VStack(alignment: .leading, spacing: 14) {
                Text("New: ask about anything on your screen")
                    .font(.display(24))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Hold ⌥⌘ in any app, circle something, and ask Tarn about it. To see the part you circle, macOS asks you to allow Screen Recording once. Tarn looks only while you hold ⌥⌘, and nothing leaves your Mac.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if access.granted {
                    Label("Screen Recording is allowed.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.water)
                } else if access.asked {
                    Text("After you switch Tarn on in System Settings, macOS may ask you to quit and reopen Tarn.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    Spacer()
                    if access.granted {
                        Button("Done") { model.dismissScreenAskIntro() }
                            .buttonStyle(.glass)
                            .keyboardShortcut(.defaultAction)
                    } else {
                        Button("Not now") { model.dismissScreenAskIntro() }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .keyboardShortcut(.cancelAction)
                        Button(access.buttonTitle) { access.allow() }
                            .buttonStyle(.glass)
                            .keyboardShortcut(.defaultAction)
                    }
                }
                .padding(.top, 4)
            }
            .padding(24)
            .frame(width: 480)
            // Tinted toward the window colour: clear glass over the chat's own text was hard to read.
            .glassEffect(.regular.tint(Color(nsColor: .windowBackgroundColor).opacity(0.75)), in: .rect(cornerRadius: 24))
            .animation(.smooth, value: access.granted)
            .animation(.smooth, value: access.asked)
        }
        .onAppear { access.startWatching() }
        .onDisappear { access.stopWatching() }
        .transition(.opacity)
    }
}
