import SwiftUI

/// Tarn's pixel-art touches: the website's mountains beside the greeting and in onboarding, and the
/// water counter's drop. Pixels land on whole screen pixels (1.5 or 3 points each on a Retina
/// display), so they stay crisp.

/// The time of day, on the website's hours: dawn 5–8, day 8–17, dusk 17–20, night after that.
/// `-TarnScene dusk` (dawn, day, dusk, night) pins one for screenshots and demo recordings.
enum PixelTime {
    static func phase(at date: Date) -> String {
        if let pinned = UserDefaults.standard.string(forKey: "TarnScene")?.lowercased(), ["dawn", "day", "dusk", "night"].contains(pinned) { return pinned }
        switch Calendar.current.component(.hour, from: date) {
        case 5..<8: return "dawn"
        case 8..<17: return "day"
        case 17..<20: return "dusk"
        default: return "night"
        }
    }

    /// An image name from the asset catalog: "Greet" + "Dusk", say.
    static func asset(_ prefix: String, at date: Date) -> String {
        let p = phase(at: date)
        return prefix + p.prefix(1).uppercased() + p.dropFirst()
    }
}

/// The website's mountains and lake in miniature beside the greeting, lit for the time of day, with
/// no sky behind them. The images are drawn by the website's own code (website/scene.js, via
/// scripts/make_scene_sprites.mjs), so the two always match.
struct PixelScene: View {
    var body: some View {
        TimelineView(.everyMinute) { context in
            Image(PixelTime.asset("Greet", at: context.date))
                .resizable()
                .interpolation(.none)
                .frame(width: 78, height: 48)
        }
        .accessibilityHidden(true)
    }
}

/// The "Pixel sky" appearance: the website's whole scene behind the chat, lit for the time of day.
///
/// Four sets of pictures (dawn, day, dusk, night; 480x300) that cross-fade when the hour changes.
/// `animated` plays a set's sixteen frames forwards then backwards, four a second, so the stars
/// twinkle and the water shimmers; it pauses while Tarn's window isn't the active one, in Low
/// Power Mode and with Reduce Motion on. Core Animation plays the loop, so Tarn itself does no
/// work per frame. Without `animated` it is one still picture. `dim` darkens the scene where text
/// sits on top.
struct PixelBackdrop: View {
    var dim: Double = 0
    var animated = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var windowState

    /// The pictures' size (scripts/make_scene_sprites.mjs).
    private static let width = 480.0, height = 300.0

    var body: some View {
        // -TarnPixelAnimate YES keeps it moving in the background too, for measuring its cost.
        let moving = animated && !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled
            && (windowState != .inactive || UserDefaults.standard.bool(forKey: "TarnPixelAnimate"))
        TimelineView(.everyMinute) { context in
            GeometryReader { geo in
                // Whole screen pixels per art pixel (steps of half a point), just large enough to
                // cover the view. The lake stays at the bottom; extra sky is cropped.
                let pixel = max(2, (max(geo.size.width / Self.width, geo.size.height / Self.height) * 2).rounded(.up) / 2)
                let x = (((geo.size.width - Self.width * pixel) / 2) * 2).rounded() / 2
                let y = ((geo.size.height - Self.height * pixel) * 2).rounded() / 2
                PixelFrames(phase: PixelTime.asset("Backdrop", at: context.date), moving: moving)
                    .frame(width: Self.width * pixel, height: Self.height * pixel)
                    .offset(x: x, y: y)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                    .clipped()
            }
        }
        .overlay(Color.black.opacity(dim))
        .accessibilityHidden(true)
    }
}

/// The picture itself: a layer whose contents step through a time of day's frames.
private struct PixelFrames: NSViewRepresentable {
    var phase: String
    var moving: Bool

    func makeNSView(context: Context) -> PixelFramesView { PixelFramesView() }
    func updateNSView(_ view: PixelFramesView, context: Context) { view.show(phase: phase, moving: moving) }
}

final class PixelFramesView: NSView {
    static let frames = 16, frameSeconds = 0.25
    private let picture = CALayer()
    private var phase = ""
    private var moving = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        picture.magnificationFilter = .nearest   // hard pixel edges, however large
        picture.contentsGravity = .resize
        picture.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer?.addSublayer(picture)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        picture.frame = bounds
    }

    // Core Animation drops a layer's animations when its view leaves the window: start again.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { apply(fade: false) }
    }

    func show(phase: String, moving: Bool) {
        guard phase != self.phase || moving != self.moving else { return }
        let changedHour = !self.phase.isEmpty && phase != self.phase
        self.phase = phase
        self.moving = moving
        apply(fade: changedHour)
    }

    private func apply(fade: Bool) {
        let images = (0..<Self.frames).compactMap { NSImage(named: "\(phase)\($0)")?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
        guard let still = images.first else { return }
        if fade {
            // The hour changed: melt from one time of day into the next.
            let melt = CATransition()
            melt.type = .fade
            melt.duration = 4
            picture.add(melt, forKey: "hour")
        }
        picture.removeAnimation(forKey: "frames")
        picture.contents = still
        guard moving, images.count > 1 else { return }
        // Forwards then backwards, so the loop has no seam.
        let loop = CAKeyframeAnimation(keyPath: "contents")
        loop.values = images
        loop.keyTimes = (0...images.count).map { NSNumber(value: Double($0) / Double(images.count)) }
        loop.calculationMode = .discrete
        loop.duration = Double(images.count) * Self.frameSeconds
        loop.autoreverses = true
        loop.repeatCount = .infinity
        picture.add(loop, forKey: "frames")
    }
}

/// Onboarding's lake: the same mountains, larger. While the AI downloads, the water rises in the
/// drained bed a pixel row at a time (`level` 0…1).
struct PixelLake: View {
    var level: Double

    /// The 140x77 images' lake starts at row 50 (scripts/make_scene_sprites.mjs).
    private static let height = 77.0, surface = 50.0

    var body: some View {
        TimelineView(.everyMinute) { context in
            let name = PixelTime.asset("Lake", at: context.date)
            GeometryReader { geo in
                let pixel = geo.size.height / Self.height
                let water = (Self.surface + (1 - min(1, max(0, level))) * (Self.height - Self.surface)).rounded(.down)
                ZStack(alignment: .top) {
                    Image(name + "Dry").resizable().interpolation(.none)
                    Image(name).resizable().interpolation(.none)
                        .mask(alignment: .top) { Rectangle().padding(.top, water * pixel) }
                }
            }
            .aspectRatio(140.0 / 77.0, contentMode: .fit)
        }
        .accessibilityElement()
        .accessibilityLabel("Lake \(Int(min(1, max(0, level)) * 100)) percent full")
    }
}

/// A pixel-art sprite: one character per pixel, mapped to colours; "." is transparent.
struct PixelSprite: View {
    let rows: [String]
    let colors: [Character: Color]
    var pixel: CGFloat = 1.5

    var body: some View {
        Canvas { ctx, _ in
            for (y, row) in rows.enumerated() {
                for (x, ch) in row.enumerated() {
                    guard let color = colors[ch] else { continue }
                    ctx.fill(Path(CGRect(x: CGFloat(x) * pixel, y: CGFloat(y) * pixel, width: pixel, height: pixel)), with: .color(color))
                }
            }
        }
        .frame(width: CGFloat(rows.map(\.count).max() ?? 0) * pixel, height: CGFloat(rows.count) * pixel)
        .accessibilityHidden(true)
    }
}

/// The water counter's drop. `sparkle` (1…6) draws a frame of the little level-up animation that
/// plays when the water saved passes a milestone; 0 draws none.
struct PixelDrop: View {
    var sparkle = 0

    static let rows = [
        "...kk...",
        "..kook..",
        "..kook..",
        ".kwoook.",
        ".khoook.",
        "khoooosk",
        "khoooosk",
        "kooooosk",
        "koooossk",
        ".kssssk.",
        "..kkkk..",
    ]

    static let colors: [Character: Color] = [
        "k": Color(light: 0x1C5862, dark: 0x3B8994),
        "o": Color.water,
        "h": Color(light: 0x5AA6B2, dark: 0x9AD3DC),
        "w": Color(light: 0xE8F7F9, dark: 0xF4FDFF),
        "s": Color(light: 0x23656F, dark: 0x4F9EAB),
    ]

    var body: some View {
        PixelSprite(rows: Self.rows, colors: Self.colors)
            .overlay { if sparkle > 0 { Sparkle(frame: sparkle) } }
    }

    /// Three four-point stars around the drop that grow and shrink, Game Boy style. Drawn on a
    /// canvas larger than the drop (5 pixels of room at the sides, 2 above and below).
    private struct Sparkle: View {
        let frame: Int
        var body: some View {
            Canvas { ctx, _ in
                let p: CGFloat = 1.5
                let sizes = [0, 1, 2, 3, 2, 1, 0]
                for (i, spot) in [(9, 1), (-3, 4), (9, 8)].enumerated() {
                    let arm = sizes[max(0, min(sizes.count - 1, frame - i))]
                    guard arm > 0 else { continue }
                    var cells = [(0, 0)]
                    for d in 1..<arm { cells += [(d, 0), (-d, 0), (0, d), (0, -d)] }
                    for c in cells {
                        let rect = CGRect(x: CGFloat(spot.0 + 5 + c.0) * p, y: CGFloat(spot.1 + 2 + c.1) * p, width: p, height: p)
                        ctx.fill(Path(rect), with: .color(Color(light: 0xE0A21B, dark: 0xFFD66B)))
                    }
                }
            }
            .frame(width: 18 * 1.5, height: 15 * 1.5)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// Progress to the next water milestone as a row of pixel blocks.
struct PixelBar: View {
    let progress: Double
    var blocks = 20

    var body: some View {
        HStack(spacing: 1.5) {
            ForEach(0..<blocks, id: \.self) { i in
                Rectangle()
                    .fill(Double(i) < progress * Double(blocks) ? Color.water : Color.water.opacity(0.18))
                    .frame(width: 6, height: 7.5)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(Int((progress * 100).rounded())) percent of the way to the next level")
    }
}
