import AppKit
import Observation
import SwiftUI

/// The last onboarding screen: allow Screen Recording, then try "Ask about your screen" once
/// before the first chat.
///
/// The permission row asks macOS (or opens System Settings if macOS already asked once) and ticks
/// when it is granted. Holding ⌥⌘ here lights the keys as they go down and, once the hold counts,
/// starts the real thing (the frozen screen to circle on), which also asks macOS if the row was
/// skipped. Either way the question follows something the person did. The switch turns the
/// feature off right here; "Skip for now" moves on without trying.
struct Practice: View {
    @Environment(AppModel.self) private var model
    @State private var keys = PracticeKeys()

    var body: some View {
        let on = model.settings.screenAsk
        let done = keys.fired || !on
        VStack(spacing: 0) {
            Text("Ask about anything on your screen")
                .font(.display(40))
                .multilineTextAlignment(.center)
                .padding(.bottom, 10)
            Text("Hold ⌥⌘ anywhere, circle something, ask about it.")
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.bottom, 24)

            // Ask for the permission here, before the practice, so the first ⌥⌘ just works.
            if on {
                ScreenRecordingRow()
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .frame(maxWidth: 520)
                    .glassEffect(.regular, in: .rect(cornerRadius: 18))
                    .padding(.bottom, 28)
                    .transition(.opacity)
            }

            HStack(spacing: 16) {
                KeyCap(symbol: "⌥", word: "option", lit: on && (keys.held.contains(.option) || keys.fired))
                KeyCap(symbol: "⌘", word: "command", lit: on && (keys.held.contains(.command) || keys.fired))
            }
            .opacity(on ? 1 : 0.4)
            .padding(.bottom, 20)

            status(on: on)
                .frame(minHeight: 26)
                .padding(.bottom, 26)

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ask about your screen")
                        Text("Works in every app. Turn it off here or any time in Settings.").foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Toggle("Ask about your screen", isOn: Binding(get: { model.settings.screenAsk }, set: { v in withAnimation(.smooth) { model.update { $0.screenAsk = v } } }))
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
                Divider().opacity(0.5)
                Label {
                    Text("Tarn looks only while you hold ⌥⌘, keeps only the part you circle, and never sends it anywhere.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "lock.shield").foregroundStyle(.secondary)
                }
                .font(.callout)
            }
            .padding(20)
            .frame(maxWidth: 520)
            .glassEffect(.regular, in: .rect(cornerRadius: 20))
            .padding(.bottom, 26)

            Group {
                if done {
                    Button { model.finishOnboarding() } label: { Text(model.activeModelId != nil ? "Start chatting" : "Continue to Tarn").frame(minWidth: 150) }
                        .primaryButton()
                } else {
                    Button { model.finishOnboarding() } label: { Text("Skip for now").frame(minWidth: 150) }
                        .buttonStyle(.glass)
                }
            }
            .controlSize(.extraLarge)
            .keyboardShortcut(.defaultAction)
        }
        .onAppear { keys.start(model: model) }
        .onDisappear { keys.stop() }
        .onChange(of: on) { _, v in v ? keys.start(model: model) : keys.stop() }
    }

    @ViewBuilder
    private func status(on: Bool) -> some View {
        Group {
            if !on {
                Text("Turned off. You can turn it on any time in Settings → General.")
                    .foregroundStyle(.secondary)
            } else if keys.fired {
                Label("That’s it. Now circle something and ask.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color.water)
            } else if keys.held.isSuperset(of: [.option, .command]) {
                Text("Keep holding…")
            } else {
                Text("Try it now: hold ⌥ and ⌘ together.")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.body)
        .contentTransition(.opacity)
        .animation(.smooth(duration: 0.2), value: keys.held)
        .animation(.smooth, value: keys.fired)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// One Mac modifier key, drawn the way the keyboard prints it: the symbol top right, the word
/// bottom left. Lit while the key is held.
private struct KeyCap: View {
    let symbol: String
    let word: String
    let lit: Bool

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Spacer()
                Text(symbol).font(.system(size: 26, weight: .regular))
            }
            Spacer()
            Text(word).font(.system(size: 13))
        }
        .padding(12)
        .frame(width: 104, height: 92)
        .foregroundStyle(lit ? Color.primary : Color.secondary)
        .background(Color.water.opacity(lit ? 0.32 : 0), in: .rect(cornerRadius: 16))
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.water.opacity(lit ? 0.9 : 0), lineWidth: 1.5))
        .scaleEffect(lit ? 0.95 : 1)
        .offset(y: lit ? 2 : 0)
        .animation(.spring(duration: 0.18), value: lit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(word) key")
        .accessibilityValue(lit ? "held" : "not held")
    }
}

/// Watches the keyboard for the practice screen, with no permission: the modifiers held right
/// now (for lighting the keys) and Tarn's own ChordMonitor (for the moment the hold counts).
/// Tarn's main ⌥⌘ listener only starts once onboarding is finished, so the two never both fire.
@MainActor @Observable
final class PracticeKeys {
    private(set) var held: ChordDetector.Mods = []
    private(set) var fired = false

    @ObservationIgnored private let chord = ChordMonitor()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var scripted = false

    func start(model: AppModel) {
        #if DEBUG
        // -TarnPracticeKeys option|held|fired shows the screen as if those keys were down.
        if let raw = UserDefaults.standard.string(forKey: "TarnPracticeKeys") {
            scripted = true
            held = raw == "option" ? [.option] : [.option, .command]
            fired = raw == "fired"
            return
        }
        #endif
        guard timer == nil else { return }
        chord.onChord = { [weak self, weak model] mode in
            guard let self else { return }
            self.fired = true
            // Without the permission, the capture below asks macOS, which uses up its one dialog.
            if !ScreenRecordingAccess.shared.granted { ScreenRecordingAccess.shared.noteAsked() }
            // The real thing: the frozen screen to circle on, or, the first time, macOS's
            // Screen Recording question and Tarn's note about it.
            Task { await model?.screenAsk?.begin(mode) }
        }
        chord.chordEnabled = true
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = ChordMonitor.mods(NSEvent.modifierFlags)
                if now != self.held { self.held = now }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        if scripted { return }
        chord.chordEnabled = false
        timer?.invalidate()
        timer = nil
        held = []
    }
}
