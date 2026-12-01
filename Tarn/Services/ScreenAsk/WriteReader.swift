import AppKit
import Vision

/// What "write here" captured at a click: the window under it (or a region around it) as a
/// picture with a ring where the click was. The text in it is read afterwards (WriteReader.text),
/// so the box can open at once.
struct WriteCapture {
    /// The picture the model sees, with the ring drawn in (downscaled like any image).
    var image: Attachment
    /// The same region at full resolution, without the ring, for text recognition.
    var crop: CGImage
    /// The click, in pixels from the top left of `crop`.
    var clickPx: CGPoint
    var pixelsPerPoint: CGFloat
    /// The region read, in overlay points (top-left origin on the display).
    var region: CGRect
    /// True when a real window was found under the click (false: the fallback region).
    var foundWindow: Bool
}

enum WriteReader {
    /// On-screen windows front to back, in global Quartz coordinates, from CGWindowList (no
    /// permission needed for bounds and owners).
    static func windows() -> [WriteGeometry.WindowInfo] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { w in
            guard let b = w[kCGWindowBounds as String] as? [String: Double], let rect = CGRect(dictionaryRepresentation: b as CFDictionary),
                  let pid = w[kCGWindowOwnerPID as String] as? Int32 else { return nil }
            return WriteGeometry.WindowInfo(bounds: rect, pid: pid, layer: w[kCGWindowLayer as String] as? Int ?? 0)
        }
    }

    /// Crops the frozen `frame` for a click at `point` (overlay points). `window` is the window
    /// under the click in overlay points, if one was found.
    static func capture(click point: CGPoint, window: CGRect?, frame: ScreenFrame) throws -> WriteCapture {
        let region = WriteGeometry.region(click: point, window: window, bounds: frame.screenFrame.size)
        guard let crop = frame.cropImage(region) else { throw ToolFailure("That spot is off the screen.") }
        let scale = frame.pixelsPerPoint
        let clickPx = CGPoint(x: (point.x - region.minX) * scale, y: (point.y - region.minY) * scale)
        let ringed = ring(crop, at: clickPx, scale: scale) ?? crop
        let image = try Attachments.image(ScreenCapture.png(ringed), name: "Where you’re writing")
        let display = CGRect(origin: .zero, size: frame.screenFrame.size)
        return WriteCapture(image: image, crop: crop, clickPx: clickPx, pixelsPerPoint: scale, region: region,
                            foundWindow: window.map { region == $0.intersection(display) } ?? false)
    }

    /// The text the model gets with the picture: what is near the click, then the whole region.
    static func context(_ c: WriteCapture) async -> String {
        let (near, all) = await text(c.crop, nearY: c.clickPx.y, band: WriteHere.nearBand * c.pixelsPerPoint)
        return WriteHere.context(near: near, all: all)
    }

    /// The picture with a teal ring around the click, so the model knows where the text goes.
    static func ring(_ image: CGImage, at p: CGPoint, scale: CGFloat) -> CGImage? {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        // CGContext's origin is bottom-left; the click is measured from the top.
        let c = CGPoint(x: p.x, y: CGFloat(h) - p.y)
        let r = 16 * scale
        ctx.setStrokeColor(CGColor(red: 0.18, green: 0.62, blue: 0.68, alpha: 1))
        ctx.setLineWidth(3.5 * scale)
        ctx.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        return ctx.makeImage()
    }

    /// Text in the picture in reading order (TextRecognition's line grouping), all of it and the
    /// lines within `band` pixels of `nearY` (pixels from the top).
    static func text(_ image: CGImage, nearY: CGFloat, band: CGFloat) async -> (near: String, all: String) {
        await withCheckedContinuation { (done: CheckedContinuation<(String, String), Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                // The same settings as TextRecognition.read, which returns no positions.
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.automaticallyDetectsLanguage = true
                try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
                let found = request.results ?? []
                let h = CGFloat(image.height)
                let near = found.filter { o in
                    // Vision boxes are 0…1 from the bottom left.
                    let top = (1 - o.boundingBox.maxY) * h, bottom = (1 - o.boundingBox.minY) * h
                    return bottom >= nearY - band && top <= nearY + band
                }
                done.resume(returning: (TextRecognition.lines(near), TextRecognition.lines(found)))
            }
        }
    }
}
