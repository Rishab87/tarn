import AppKit
import MarkdownUI
import SwiftUI

/// The drop shelf under the top of the screen. It slides out when files are dragged, takes the
/// drop, and is one piece of glass that springs between its states: waiting, three options,
/// working, and the result.
struct ShelfView: View {
    @Environment(ShelfController.self) private var shelf
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// False while the shelf is up out of sight.
    @State private var out = false

    /// The size the notch drop zone has grown to, so it can shrink back to exactly the notch.
    @State private var grown: CGSize = .zero

    var body: some View {
        let phase = shelf.phase
        Group {
            if let notch = shelf.notch {
                notchSurface(phase, notch: notch)
            } else {
                surface(phase)
                    .offset(y: out ? 8 : -150)
                    .scaleEffect(out || reduceMotion ? 1 : 0.7, anchor: .top)
                    .opacity(out ? 1 : 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: shelf.showCount, initial: true) { slide(phase != .hidden) }
        .onChange(of: phase == .hidden) { _, hidden in if hidden { slide(false) } }
    }

    private func slide(_ show: Bool) {
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : show ? .spring(duration: 0.5, bounce: 0.28) : .spring(duration: 0.38, bounce: 0.05)) { out = show }
    }

    /// Whichever state is showing.
    @ViewBuilder
    private func stage(_ phase: ShelfController.Phase) -> some View {
        ZStack(alignment: .top) {
            switch phase {
            case .hidden: Color.clear.frame(width: 220, height: 30)
            case .waiting: waitingView.transition(swap)
            case .choose: choose.transition(swap)
            case .reading(let action, let done, let total): progress(action == .table ? "Reading for the table" : "Reading", done: done, total: total).transition(swap)
            case .writing(let action): writing(action).transition(swap)
            case .naming: naming.transition(swap)
            case .plan: plan.transition(swap)
            case .tidied(let message): tidied(message).transition(swap)
            case .result(let action): result(action).transition(swap)
            case .note(let message): note(message).transition(swap)
            }
        }
    }

    /// On a Mac with a notch: the notch itself grows into the drop zone. A black shape the size of
    /// the notch (so it can't be told from it) springs wider and down as files are dragged, takes
    /// the drop, holds the options and the result, and shrinks back into the notch when done.
    private func notchSurface(_ phase: ShelfController.Phase, notch: CGSize) -> some View {
        let waiting = phase == .waiting
        let idle = !out
        // Shrunk back, it is exactly the notch.
        let sx = idle ? min(1, notch.width / max(grown.width, 1)) : (shelf.targeted && waiting ? 1.06 : 1)
        let sy = idle ? min(1, notch.height / max(grown.height, 1)) : (shelf.targeted && waiting ? 1.1 : 1)
        return stage(phase)
            .padding(.horizontal, 20)
            .padding(.top, notch.height + (waiting ? 0 : 8))
            .padding(.bottom, waiting ? 4 : 16)
            .frame(minWidth: notch.width + 96)
            .opacity(out ? 1 : 0)
            .background(NotchShape().fill(.black))
            .overlay(NotchShape().stroke(Glow.water.opacity(shelf.targeted ? 0.9 : 0), lineWidth: 2))
            .background(GeometryReader { g in
                Color.clear.onChange(of: g.size, initial: true) { _, size in grown = size }
            })
            .scaleEffect(x: reduceMotion && idle ? 1 : sx, y: reduceMotion && idle ? 1 : sy, anchor: .top)
            .opacity(reduceMotion && idle ? 0 : 1)
            .shadow(color: .black.opacity(out ? 0.4 : 0), radius: 16, y: 8)
            .onHover { shelf.hovering = $0 }
            .dropDestination(for: URL.self) { urls, _ in
                guard !urls.isEmpty, !shelf.busy else { return false }
                shelf.dropped(urls)
                return true
            } isTargeted: { shelf.targeted = $0 }
            .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.46, bounce: 0.22), value: phase)
            .animation(.spring(duration: 0.3, bounce: 0.4), value: shelf.targeted)
            // Black like the notch, whatever the Mac's appearance.
            .environment(\.colorScheme, .dark)
            .environment(\.controlActiveState, .key)
    }

    private func surface(_ phase: ShelfController.Phase) -> some View {
        let waiting = phase == .waiting
        let radius: CGFloat = waiting ? 23 : 24
        return stage(phase)
        .padding(waiting ? 0 : 14)
        .glassEffect(.regular, in: .rect(cornerRadius: radius))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(Glow.water.opacity(shelf.targeted ? 0.95 : 0.35), lineWidth: shelf.targeted ? 2 : 1))
        .shadow(color: .black.opacity(0.24), radius: 18, y: 8)
        .scaleEffect(shelf.targeted && waiting ? 1.07 : 1)
        .onHover { shelf.hovering = $0 }
        // Anything dragged onto the shelf, in whatever state it is in.
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty, !shelf.busy else { return false }
            shelf.dropped(urls)
            return true
        } isTargeted: { shelf.targeted = $0 }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.44, bounce: 0.2), value: phase)
        .animation(.spring(duration: 0.3, bounce: 0.35), value: shelf.targeted)
        .environment(\.controlActiveState, .key)
    }

    private var swap: AnyTransition { reduceMotion ? .opacity : AnyTransition(.blurReplace) }

    // MARK: States

    /// Files are in the air: somewhere to put them.
    private var waitingView: some View {
        HStack(spacing: 10) {
            Image(systemName: shelf.targeted ? "arrow.down.circle.fill" : "tray.and.arrow.down")
                .font(.system(size: 16))
                .foregroundStyle(shelf.targeted ? Color.water : .secondary)
                .contentTransition(.symbolEffect(.replace))
            Text(shelf.targeted ? "Let go" : "Drop here for Tarn")
                .font(.system(size: 14))
                .contentTransition(.opacity)
        }
        .padding(.horizontal, 22)
        .frame(minWidth: 230)
        .frame(height: 46)
        .contentShape(.rect)
    }

    /// Dropped: the three things Tarn can do with them.
    private var choose: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    ForEach(Array(ShelfAction.allCases.enumerated()), id: \.element) { i, action in
                        Button { shelf.run(action) } label: { Label(action.label, systemImage: action.symbol) }
                            .buttonStyle(.glass)
                            .modifier(Arrive(index: i, reduceMotion: reduceMotion))
                    }
                }
            }
            Text("Drop more to add them. Read on this Mac; one Undo puts every file back.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .fixedSize()
    }

    private var header: some View {
        HStack(spacing: 10) {
            FileStack(urls: shelf.urls)
            Text(title).font(.system(size: 14)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 12)
            Button { shelf.close() } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)) }
                .buttonStyle(.borderless)
                .help("Close")
                .accessibilityLabel("Close")
        }
    }

    private var title: String {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey]
        let folders = shelf.urls.filter { u in (try? u.resourceValues(forKeys: keys)).map { $0.isDirectory == true && $0.isPackage != true } ?? false }
        if shelf.urls.count == 1 { return shelf.urls[0].lastPathComponent }
        if folders.count == shelf.urls.count { return "\(folders.count) folders" }
        return "\(shelf.urls.count) files"
    }

    private func progress(_ what: String, done: Int, total: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            HStack(spacing: 10) {
                Text("\(what) \(min(done + 1, total)) of \(total)…")
                    .font(.system(size: 13)).foregroundStyle(.secondary).monospacedDigit()
                    .contentTransition(.numericText())
                Spacer(minLength: 8)
                Button("Stop") { shelf.stop() }.buttonStyle(.borderless).font(.system(size: 13))
            }
            ProgressView(value: Double(done), total: Double(max(1, total)))
                .tint(Color.water)
                .animation(.smooth(duration: 0.25), value: done)
        }
        .frame(width: 400)
    }

    /// The model is writing: the words as they come.
    private func writing(_ action: ShelfAction) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            HStack(spacing: 8) {
                Mark(size: 16).modifier(Breathing(active: !reduceMotion))
                Text(action == .table ? "Building the table…" : "Summarizing…")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                    .modifier(Shimmer(active: !reduceMotion))
                Spacer()
                Button("Stop") { shelf.stop() }.buttonStyle(.borderless).font(.system(size: 13))
            }
            if !shelf.answer.isEmpty {
                Text(shelf.answer)
                    .font(.system(size: 12.5, design: action == .table ? .monospaced : .default))
                    .lineLimit(6)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: 420)
    }

    /// Tidy is naming: each file's new name appears as it is read.
    private var naming: some View {
        let rows = shelf.files?.rows ?? []
        let done = rows.filter { $0.state == .ready }.count
        return VStack(alignment: .leading, spacing: 10) {
            header
            HStack(spacing: 10) {
                Text("Reading and naming \(min(done + 1, max(1, rows.count))) of \(rows.count)…")
                    .font(.system(size: 13)).foregroundStyle(.secondary).monospacedDigit()
                    .contentTransition(.numericText())
                Spacer(minLength: 8)
                Button("Stop") { shelf.stop() }.buttonStyle(.borderless).font(.system(size: 13))
            }
            ProgressView(value: Double(done), total: Double(max(1, rows.count)))
                .tint(Color.water)
                .animation(.smooth(duration: 0.25), value: done)
            names(rows.filter { $0.state == .ready && $0.include }, limit: 4)
        }
        .frame(width: 440)
    }

    /// The names are ready.
    private var plan: some View {
        let rows = shelf.files?.rows ?? []
        let changing = rows.filter(\.include)
        return VStack(alignment: .leading, spacing: 10) {
            header
            names(changing, limit: 8)
            HStack(spacing: 10) {
                Text("\(changing.count) of \(rows.count) will change")
                    .font(.system(size: 12.5)).foregroundStyle(.secondary).monospacedDigit()
                Spacer(minLength: 8)
                Button("Check names…") { shelf.openTidyWindow() }
                    .buttonStyle(.borderless).font(.system(size: 13))
                    .help("Open the full list to edit a name or untick a file")
                Button { shelf.applyTidy() } label: { Text("Apply").frame(minWidth: 54) }
                    .primaryButton()
                    .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 440)
    }

    /// Old name, arrow, new name (and the folder it goes into), newest at the bottom.
    private func names(_ rows: [TidyRow], limit: Int) -> some View {
        let shown = rows.suffix(limit)
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(shown) { row in
                HStack(spacing: 7) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: row.source.path)).resizable().frame(width: 16, height: 16)
                    Text(row.source.lastPathComponent)
                        .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: 150, alignment: .leading)
                    Image(systemName: "arrow.right").font(.system(size: 9)).foregroundStyle(.tertiary)
                    Text((row.folder.isEmpty ? "" : row.folder + "/") + row.proposedName)
                        .font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 8)), removal: .opacity))
            }
            if rows.count > shown.count {
                Text("and \(rows.count - shown.count) more").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .animation(.spring(duration: 0.35, bounce: 0.2), value: rows.count)
    }

    /// Done: what changed, and one Undo for all of it.
    private func tidied(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Tick()
                Text(message).font(.system(size: 13.5)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                Button("Undo") { shelf.undoTidy() }.buttonStyle(.glass)
                Button { shelf.close() } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)) }
                    .buttonStyle(.borderless).accessibilityLabel("Close")
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(shelf.changes.prefix(8)) { change in
                    HStack(spacing: 7) {
                        Text(change.from)
                            .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: 150, alignment: .leading)
                        Image(systemName: "arrow.right").font(.system(size: 9)).foregroundStyle(.tertiary)
                        Text(change.to).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                    }
                }
                if shelf.changes.count > 8 {
                    Text("and \(shelf.changes.count - 8) more").font(.caption).foregroundStyle(.tertiary)
                }
            }
        }
        .frame(width: 440)
    }

    @ViewBuilder
    private func result(_ action: ShelfAction) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if action == .table {
                HStack(spacing: 8) {
                    Tick()
                    Text("Copied \(shelf.tableRows) rows as CSV. Paste it into Numbers or Excel.").font(.system(size: 13))
                }
                Text(ReadText.preview(shelf.answer, lines: 6, width: 62))
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 12))
                HStack {
                    Spacer()
                    Button("Save as a file") { shelf.saveTable() }.buttonStyle(.glass)
                }
            } else {
                ScrollView {
                    Markdown(shelf.answer).markdownTheme(.tarn)
                        .markdownTextStyle(\.text) { FontSize(13.5) }
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 250)
                .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    ShelfCopyButton { shelf.copyAnswer() }
                }
            }
        }
        .frame(width: 440)
    }

    private func note(_ message: String) -> some View {
        HStack(spacing: 10) {
            Mark(size: 16)
            Text(message).font(.system(size: 13.5)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            Button { shelf.close() } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)) }
                .buttonStyle(.borderless).accessibilityLabel("Close")
        }
        .frame(minWidth: 280, maxWidth: 440)
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// The notch's outline: square to the top of the screen with small outward curves where it meets
/// the edge, and rounded at the bottom. The same outline at every size, so the notch seems to grow.
struct NotchShape: Shape {
    var ear: CGFloat = 7
    var radius: CGFloat = 20

    func path(in r: CGRect) -> Path {
        let e = min(ear, r.width / 6), c = min(radius, r.height / 2, r.width / 4)
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + e, y: r.minY + e), control: CGPoint(x: r.minX + e, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + e, y: r.maxY - c))
        p.addQuadCurve(to: CGPoint(x: r.minX + e + c, y: r.maxY), control: CGPoint(x: r.minX + e, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - e - c, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - e, y: r.maxY - c), control: CGPoint(x: r.maxX - e, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - e, y: r.minY + e))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - e, y: r.minY))
        p.closeSubpath()
        return p
    }
}

/// "Copy", then a tick for a moment.
private struct ShelfCopyButton: View {
    let action: () -> Void
    @State private var copied = false

    var body: some View {
        Button {
            action()
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.6))
                copied = false
            }
        } label: {
            Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.glass)
        .animation(.smooth(duration: 0.2), value: copied)
    }
}

/// The icons of the first few dropped files, fanned like a small pile.
private struct FileStack: View {
    let urls: [URL]

    var body: some View {
        let shown = Array(urls.prefix(3))
        ZStack {
            ForEach(Array(shown.enumerated()), id: \.offset) { i, url in
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .frame(width: 24, height: 24)
                    .rotationEffect(.degrees(Double(i - shown.count / 2) * 9))
                    .offset(x: CGFloat(i) * 7)
            }
        }
        .frame(width: 24 + CGFloat(max(0, shown.count - 1)) * 7, height: 26, alignment: .leading)
        .accessibilityHidden(true)
    }
}

/// One option arriving a beat after the one before it.
private struct Arrive: ViewModifier {
    let index: Int
    let reduceMotion: Bool
    @State private var here = false

    func body(content: Content) -> some View {
        content
            .opacity(here ? 1 : 0)
            .offset(y: here || reduceMotion ? 0 : 7)
            .onAppear {
                withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(duration: 0.4, bounce: 0.3).delay(0.08 + Double(index) * 0.05)) { here = true }
            }
    }
}
