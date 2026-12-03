import SwiftUI

/// The pill at the bottom of the screen while you hold ⌃⌥ and talk: bars that move with your
/// voice and the words as they are heard, then the clean text, then a tick.
struct TalkView: View {
    @Environment(TalkController.self) private var talk
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        pill
            .scaleEffect(shown || reduceMotion ? 1 : 0.8, anchor: .bottom)
            .offset(y: shown || reduceMotion ? 0 : 22)
            .opacity(shown ? 1 : 0)
            .blur(radius: shown || reduceMotion ? 0 : 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 26)
            .padding(.horizontal, 30)
            .onChange(of: talk.showCount, initial: true) { appear() }
    }

    private func appear() {
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) { shown = false }
        DispatchQueue.main.async {
            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.4, bounce: 0.34)) { shown = true }
        }
    }

    private var pill: some View {
        let phase = talk.phase
        return HStack(alignment: .center, spacing: 12) {
            leading(phase)
                .frame(width: 44, height: 26)
            text(phase)
        }
        .padding(.leading, 14).padding(.trailing, 18).padding(.vertical, 11)
        .frame(minWidth: 150)
        // As wide as its words, up to the text's own limit.
        .fixedSize()
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Glow.water.opacity(phase == .listening ? 0.55 : 0.3), lineWidth: 1))
        .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.38, bounce: 0.18), value: phase)
        .animation(.smooth(duration: 0.18), value: talk.words)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }

    @ViewBuilder
    private func leading(_ phase: TalkController.Phase) -> some View {
        switch phase {
        case .listening:
            VoiceBars(levels: talk.levels).transition(.opacity)
        case .cleaning:
            Mark(size: 20).modifier(Breathing(active: !reduceMotion)).transition(.opacity)
        case .typed, .copied:
            Tick().transition(.opacity)
        case .note, .idle:
            Mark(size: 20).transition(.opacity)
        }
    }

    @ViewBuilder
    private func text(_ phase: TalkController.Phase) -> some View {
        switch phase {
        case .listening:
            if talk.words.isEmpty {
                Text("Listening…").font(.system(size: 14)).foregroundStyle(.secondary)
            } else {
                // The end of what was said is what matters while it is still being said.
                Text(talk.words).font(.system(size: 14)).lineLimit(2).truncationMode(.head)
                    .frame(maxWidth: 400, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .cleaning:
            Text(talk.words).font(.system(size: 14)).lineLimit(2).truncationMode(.head)
                .frame(maxWidth: 400, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .modifier(Shimmer(active: !reduceMotion))
        case .typed(let app):
            Text(app.map { "Typed in \($0)" } ?? "Typed").font(.system(size: 14))
        case .copied:
            Text("Tarn couldn’t type there. It is on your clipboard.").font(.system(size: 14))
        case .note(let message):
            Text(message).font(.system(size: 14)).frame(maxWidth: 400, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        case .idle:
            Text(" ").font(.system(size: 14))
        }
    }
}

/// Bars that follow the voice: the newest loudness in the middle, older ones toward the edges.
struct VoiceBars: View {
    let levels: [Float]

    var body: some View {
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(0..<levels.count, id: \.self) { i in
                Capsule()
                    .fill(Color.water)
                    .frame(width: 2.6, height: height(i))
            }
        }
        .animation(.spring(duration: 0.16, bounce: 0.25), value: levels)
        .accessibilityHidden(true)
    }

    /// Mirrored around the middle, so the bars swell from the centre like a voice print.
    private func height(_ i: Int) -> CGFloat {
        let mid = Double(levels.count - 1) / 2
        let distance = abs(Double(i) - mid)
        let index = max(0, levels.count - 1 - Int(distance.rounded()) * 2)
        let level = Double(levels[min(levels.count - 1, index)])
        let shape = 1 - distance / (mid + 1) * 0.45
        return 4 + CGFloat(level * shape) * 22
    }
}
