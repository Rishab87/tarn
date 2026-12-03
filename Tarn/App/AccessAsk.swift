import AppKit
import AVFoundation
import ApplicationServices
import Observation
import SwiftUI

/// Asking for Accessibility, the permission that lets Tarn type what it writes into the app the
/// person is using, the same way everywhere: onboarding, the card people who update see once,
/// Settings, and the box when something could have been typed but wasn't.
///
/// macOS shows its own Accessibility dialog only the first time an app asks, and the person then
/// has to switch Tarn on in System Settings themselves. So "Allow" asks macOS on the first press
/// (which also puts Tarn in that list) and opens Privacy & Security → Accessibility after that.
/// Unlike Screen Recording it takes effect at once, with no restart.
@MainActor @Observable
final class AccessibilityAccess {
    static let shared = AccessibilityAccess()
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    private(set) var granted: Bool
    private(set) var asked = false

    /// Where `asked` is kept. AppModel points these at its settings at boot.
    @ObservationIgnored var loadAsked: () -> Bool = { false } { didSet { asked = loadAsked() } }
    @ObservationIgnored var saveAsked: (Bool) -> Void = { _ in }
    /// The effects of Allow; tests replace them.
    @ObservationIgnored var askMacOS: () -> Void = {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }
    @ObservationIgnored var openSettings: () -> Void = { NSWorkspace.shared.open(AccessibilityAccess.settingsURL) }
    @ObservationIgnored var check: () -> Bool = { AXIsProcessTrusted() }
    /// Called when the permission arrives while Tarn is running.
    @ObservationIgnored var onGranted: () -> Void = {}

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var watchers = 0
    @ObservationIgnored private let forced: Bool?

    init(forced: Bool? = AccessibilityAccess.debugForced) {
        self.forced = forced
        granted = forced ?? false
        if forced == nil { granted = check() }
    }

    var buttonTitle: String { asked ? "Open Settings" : "Allow" }

    func allow() {
        switch ScreenRecordingAccess.action(asked: asked, granted: granted) {
        case .none: break
        case .askMacOS:
            asked = true
            saveAsked(true)
            askMacOS()
        case .openSettings:
            // Asking again puts Tarn back in the list if it was removed from it (the cure for a
            // switch that is on but doesn't count, see `stuck`).
            askMacOS()
            openSettings()
        }
        refresh()
    }

    /// The person came back from System Settings and macOS still says no. Usually the switch
    /// simply isn't on yet; sometimes it is on but belongs to an older copy of Tarn with another
    /// signature, and then only removing that entry and allowing again helps. The row says so.
    private(set) var stuck = false

    /// Tarn became the app in front again.
    func cameBack() {
        refresh()
        if asked, !granted { stuck = true }
    }

    func refresh() {
        let now = forced ?? check()
        guard now != granted else { return }
        granted = now
        if now {
            stuck = false
            onGranted()
        }
    }

    /// macOS has no callback for privacy changes: check every second while a view that shows the
    /// state is on screen (the person is in System Settings flipping the switch).
    func startWatching() {
        watchers += 1
        refresh()
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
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
        switch UserDefaults.standard.string(forKey: "TarnAccessibility") {
        case "granted": return true
        case "missing": return false
        default: return nil
        }
        #else
        return nil
        #endif
    }
}

/// The microphone, for hold-to-talk. macOS asks once; after a "Don't Allow" only System Settings
/// can change it.
@MainActor @Observable
final class MicrophoneAccess {
    static let shared = MicrophoneAccess()
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!

    enum State: Equatable { case notAsked, granted, refused }

    private(set) var state: State

    @ObservationIgnored var check: () -> State = {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .notAsked
        default: .refused
        }
    }
    @ObservationIgnored var askMacOS: () async -> Bool = { await AVCaptureDevice.requestAccess(for: .audio) }
    @ObservationIgnored var openSettings: () -> Void = { NSWorkspace.shared.open(MicrophoneAccess.settingsURL) }
    @ObservationIgnored private let forced: State?

    init(forced: State? = MicrophoneAccess.debugForced) {
        self.forced = forced
        state = forced ?? .notAsked
        if forced == nil { state = check() }
    }

    var granted: Bool { state == .granted }
    var buttonTitle: String { state == .refused ? "Open Settings" : "Allow" }

    func refresh() {
        let now = forced ?? check()
        if now != state { state = now }
    }

    /// Asks macOS (the first time), or opens System Settings after a refusal. True when allowed.
    @discardableResult
    func allow() async -> Bool {
        refresh()
        switch state {
        case .granted: return true
        case .refused:
            openSettings()
            return false
        case .notAsked:
            if forced != nil { return false }
            let ok = await askMacOS()
            refresh()
            return ok
        }
    }

    nonisolated static var debugForced: State? {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "TarnMicrophone") {
        case "granted": return .granted
        case "missing": return .notAsked
        case "refused": return .refused
        default: return nil
        }
        #else
        return nil
        #endif
    }
}

/// The one-time card for people who had Tarn before it could type and listen (`TypeIntroCard`).
enum TypeIntro {
    /// Once, for an install that finished onboarding on an earlier version, unless both
    /// permissions are already there.
    static func shows(onboarded: Bool, alreadyShown: Bool, accessibility: Bool, microphone: Bool) -> Bool {
        onboarded && !alreadyShown && !(accessibility && microphone)
    }
}

// MARK: - Views

/// One permission: what it is for, live status, and Allow. The same look as the Calendar,
/// Reminders and Notes rows.
struct AccessRow: View {
    let symbol: String
    let name: String
    let line: String
    let granted: Bool
    let button: String
    let action: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                Text(line)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if granted {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(Color.water)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                    .accessibilityLabel("\(name) allowed")
            } else {
                Button(button, action: action)
                    .buttonStyle(.glass)
                    .transition(.opacity)
            }
        }
        .animation(.spring(duration: 0.35, bounce: 0.3), value: granted)
    }
}

/// Accessibility: lets Tarn type into the app in front.
struct AccessibilityRow: View {
    var access = AccessibilityAccess.shared

    var body: some View {
        AccessRow(symbol: "keyboard", name: "Accessibility",
                  line: access.granted ? "Allowed. Tarn types what it writes into the app you’re using."
                      : access.stuck ? "Still off for this Tarn. If its switch is already on, select Tarn in that list, remove it with –, then press Open Settings here and switch it on again."
                      : access.asked ? "Switch Tarn on under Privacy & Security → Accessibility. It works at once, with no restart."
                      : "Lets Tarn type what it writes straight into the app you’re using. Tarn needs it to work in other apps.",
                  granted: access.granted, button: access.buttonTitle) { access.allow() }
            .onAppear { access.startWatching() }
            .onDisappear { access.stopWatching() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in access.cameBack() }
    }
}

/// The microphone: for hold ⌃⌥ to talk.
struct MicrophoneRow: View {
    var access = MicrophoneAccess.shared

    var body: some View {
        AccessRow(symbol: "mic", name: "Microphone",
                  line: access.granted ? "Allowed. Tarn listens only while you hold ⌃⌥."
                      : access.state == .refused ? "Switched off for Tarn. Turn it on under Privacy & Security → Microphone."
                      : "For hold ⌃⌥ to talk. Tarn listens only while you hold the keys, and the sound never leaves your Mac.",
                  granted: access.granted, button: access.buttonTitle) { Task { await access.allow() } }
            .onAppear { access.refresh() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in access.refresh() }
    }
}

/// The onboarding screen before the practice: the two permissions that let Tarn work inside
/// other apps. Skipping leaves Tarn copying to the clipboard, as before.
struct AccessStep: View {
    @Environment(AppModel.self) private var model
    var next: () -> Void
    var accessibility = AccessibilityAccess.shared
    var microphone = MicrophoneAccess.shared

    var body: some View {
        let any = accessibility.granted || microphone.granted
        VStack(spacing: 0) {
            Text("Type and talk in any app")
                .font(.display(40))
                .multilineTextAlignment(.center)
                .padding(.bottom, 10)
            Text("Tarn can put what it writes straight into Mail, Slack or your browser, and turn what you say into clean text. Both stay on your Mac.")
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 500)
                .padding(.bottom, 26)
            VStack(spacing: 14) {
                AccessibilityRow()
                Divider().opacity(0.5)
                MicrophoneRow()
            }
            .padding(20)
            .frame(maxWidth: 540)
            .glassEffect(.regular, in: .rect(cornerRadius: 20))
            .padding(.bottom, 26)
            Group {
                if any {
                    Button { model.markTypeIntroShown(); next() } label: { Text("Continue").frame(minWidth: 150) }
                        .primaryButton()
                } else {
                    Button { model.markTypeIntroShown(); next() } label: { Text("Skip for now").frame(minWidth: 150) }
                        .buttonStyle(.glass)
                }
            }
            .controlSize(.extraLarge)
            .keyboardShortcut(.defaultAction)
            Text("Tarn needs Accessibility to type into your apps. If you skip it, Tarn asks again the first time it has something to type.")
                .font(.callout)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 480)
                .padding(.top, 14)
        }
    }
}

/// "New: Tarn types for you", over the main window once after the update.
struct TypeIntroCard: View {
    @Environment(AppModel.self) private var model
    var accessibility = AccessibilityAccess.shared
    var microphone = MicrophoneAccess.shared

    var body: some View {
        let any = accessibility.granted || microphone.granted
        ZStack {
            Color.black.opacity(0.32).ignoresSafeArea()
                .contentShape(.rect)
                .onTapGesture {}
            VStack(alignment: .leading, spacing: 14) {
                Text("New: Tarn types and listens")
                    .font(.display(24))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Hold ⌥⌘ and click in any text box: Tarn fixes, shortens or continues what you wrote, right there. Hold ⌃⌥ and talk: what you say is typed as clean text. Both stay on your Mac.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 12) {
                    AccessibilityRow()
                    MicrophoneRow()
                }
                .padding(.vertical, 4)
                HStack(spacing: 10) {
                    Spacer()
                    if any {
                        Button("Done") { withAnimation(.smooth) { model.markTypeIntroShown() } }
                            .buttonStyle(.glass)
                            .keyboardShortcut(.defaultAction)
                    } else {
                        Button("Not now") { withAnimation(.smooth) { model.markTypeIntroShown() } }
                            .buttonStyle(.glass)
                            .keyboardShortcut(.cancelAction)
                    }
                }
            }
            .padding(24)
            .frame(width: 500)
            .glassEffect(.regular.tint(Color(nsColor: .windowBackgroundColor).opacity(0.75)), in: .rect(cornerRadius: 24))
        }
        .transition(.opacity)
    }
}
