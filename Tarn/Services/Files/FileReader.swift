import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

/// What a file is, in the plain groups people sort by.
enum FileKind: String, Codable, CaseIterable, Sendable {
    case screenshot, image, pdf, document, spreadsheet, presentation, text, code, audio, video, archive, installer, other

    var label: String {
        switch self {
        case .screenshot: "Screenshot"
        case .image: "Picture"
        case .pdf: "PDF"
        case .document: "Document"
        case .spreadsheet: "Spreadsheet"
        case .presentation: "Presentation"
        case .text: "Text"
        case .code: "Code"
        case .audio: "Audio"
        case .video: "Video"
        case .archive: "Archive"
        case .installer: "Installer"
        case .other: "File"
        }
    }

    /// Kinds whose text Tarn reads (pictures through text recognition).
    var hasText: Bool { [.screenshot, .image, .pdf, .document, .spreadsheet, .presentation, .text, .code].contains(self) }
}

/// What Tarn can learn about one file on this Mac without the model: its kind, dates and the
/// text in it (document text, or the words in a picture).
struct FileFacts: Sendable {
    var url: URL
    var kind: FileKind
    var size: Int64
    var created: Date?
    var modified: Date?
    /// A date that belongs to the content: when a screenshot or photo was taken.
    var contentDate: Date?
    /// Capped; empty when there is none.
    var text: String
    var isSystemScreenshot: Bool
    var isScreenRecording: Bool
}

/// How text recognition runs. Tidy is something the person is waiting for; the index is
/// background work that must never compete with what they are doing.
enum ReadPriority: Sendable { case interactive, background }

enum FileReader {
    static let codeExtensions: Set<String> = ["swift", "py", "js", "ts", "tsx", "jsx", "c", "h", "cpp", "m", "go", "rs", "java", "kt", "rb", "php", "sh", "zsh", "sql", "css", "scss", "html", "xml", "yml", "yaml", "toml", "ini"]
    static let textExtensions: Set<String> = ["txt", "md", "markdown", "rtf", "json", "csv", "tsv", "log", "tex", "srt", "vtt", "ics", "vcf", "eml"]
    static let documentExtensions: Set<String> = ["doc", "docx", "odt", "pages", "rtf", "epub"]
    static let spreadsheetExtensions: Set<String> = ["xls", "xlsx", "numbers", "ods", "csv", "tsv"]
    static let presentationExtensions: Set<String> = ["ppt", "pptx", "key", "odp"]
    static let archiveExtensions: Set<String> = ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz"]
    static let installerExtensions: Set<String> = ["dmg", "pkg", "mpkg", "iso"]

    static func kind(of url: URL, screenshot: Bool = false) -> FileKind {
        let ext = url.pathExtension.lowercased()
        if screenshot { return .screenshot }
        if ext == "pdf" { return .pdf }
        if spreadsheetExtensions.contains(ext) { return .spreadsheet }
        if presentationExtensions.contains(ext) { return .presentation }
        if documentExtensions.contains(ext) { return .document }
        if codeExtensions.contains(ext) { return .code }
        if textExtensions.contains(ext) { return .text }
        if archiveExtensions.contains(ext) { return .archive }
        if installerExtensions.contains(ext) { return .installer }
        guard let type = UTType(filenameExtension: ext) else { return .other }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .sourceCode) { return .code }
        if type.conforms(to: .plainText) { return .text }
        return .other
    }

    /// Reads one file. `maxChars` caps the text kept; `pdfPages` caps how far into a PDF it reads.
    static func facts(_ url: URL, maxChars: Int, pdfPages: Int, priority: ReadPriority) async -> FileFacts {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey, .contentModificationDateKey])
        let name = url.lastPathComponent
        let screenshot = Screenshots.isScreenshot(url)
        let recording = Screenshots.isScreenRecordingName(name)
        var facts = FileFacts(url: url, kind: kind(of: url, screenshot: screenshot && !recording), size: Int64(values?.fileSize ?? 0),
                              created: values?.creationDate, modified: values?.contentModificationDate,
                              contentDate: Screenshots.date(fromName: name), text: "",
                              isSystemScreenshot: screenshot, isScreenRecording: recording)
        switch facts.kind {
        case .screenshot, .image:
            // Very large pictures are photos or scans; reading them costs more than it gives back.
            guard facts.size < 60 << 20, let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { break }
            if facts.contentDate == nil { facts.contentDate = photoDate(src) }
            if let cg = downscaled(src, maxSide: 2200) {
                facts.text = String(await recognise(cg, priority: priority).prefix(maxChars))
            }
        case .pdf:
            facts.text = pdfText(url, pages: pdfPages, maxChars: maxChars)
            // A scan has no text layer: read the words on its first page instead.
            if facts.text.trimmingCharacters(in: .whitespacesAndNewlines).count < 20, let page = firstPageImage(url) {
                facts.text = String(await recognise(page, priority: priority).prefix(maxChars))
            }
        case .document, .text, .code, .spreadsheet, .presentation:
            facts.text = plainText(url, size: facts.size, maxChars: maxChars)
        default:
            break
        }
        facts.text = tidyWhitespace(facts.text)
        return facts
    }

    // MARK: Pictures

    static func downscaled(_ src: CGImageSource, maxSide: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(src, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
        ] as CFDictionary)
    }

    /// When a photo was taken, from its EXIF data.
    static func photoDate(_ src: CGImageSource) -> Date? {
        guard let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let raw = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f.date(from: raw)
    }

    /// A small JPEG for the vision model, which needs far fewer pixels than text recognition.
    static func jpeg(_ url: URL, maxSide: Int = 768) -> Data? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let cg = downscaled(src, maxSide: maxSide) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    /// Interactive reads use the shared `TextRecognition`. Background reads run the same Vision
    /// request on a background-priority queue, because `TextRecognition.read` always runs at
    /// user-initiated priority, which is wrong for an index the person never asked to wait for.
    /// Lines are put in reading order by the shared helper either way.
    static func recognise(_ image: CGImage, priority: ReadPriority) async -> String {
        if priority == .interactive { return await TextRecognition.read(image) }
        return await withCheckedContinuation { (done: CheckedContinuation<String, Never>) in
            DispatchQueue.global(qos: .background).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                // Search needs the words, not polished sentences; skipping correction is quicker.
                request.usesLanguageCorrection = false
                request.automaticallyDetectsLanguage = true
                do {
                    try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
                    done.resume(returning: TextRecognition.lines(request.results ?? []))
                } catch {
                    done.resume(returning: "")
                }
            }
        }
    }

    // MARK: Documents

    static func pdfText(_ url: URL, pages: Int, maxChars: Int) -> String {
        guard let pdf = PDFDocument(url: url), !pdf.isLocked else { return "" }
        var out = ""
        for i in 0..<min(pdf.pageCount, pages) {
            guard let s = pdf.page(at: i)?.string else { continue }
            out += s + "\n"
            if out.count >= maxChars { break }
        }
        return String(out.prefix(maxChars))
    }

    /// The first page of a PDF as a picture, for scans.
    static func firstPageImage(_ url: URL, maxSide: CGFloat = 1800) -> CGImage? {
        guard let pdf = PDFDocument(url: url), !pdf.isLocked, let page = pdf.page(at: 0) else { return nil }
        let box = page.bounds(for: .mediaBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let scale = maxSide / max(box.width, box.height)
        let image = page.thumbnail(of: CGSize(width: box.width * scale, height: box.height * scale), for: .mediaBox)
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    /// Text files are read from the start only, so a 2 GB log costs the same as a note.
    static func plainText(_ url: URL, size: Int64, maxChars: Int) -> String {
        if Documents.isRich(url) {
            guard size < 25 << 20, let data = try? Data(contentsOf: url), let t = try? Documents.text(url, data) else { return "" }
            return String(t.prefix(maxChars))
        }
        guard let h = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? h.close() }
        guard let data = try? h.read(upToCount: maxChars * 2), !FolderAccess.looksBinary(data) else { return "" }
        return String(String(decoding: data, as: UTF8.self).prefix(maxChars))
    }

    static func tidyWhitespace(_ s: String) -> String {
        s.replacing(/[ \t]+/, with: " ").replacing(/\n\s*\n+/, with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Recognises files macOS itself made with its screenshot tool (⇧⌘3, ⇧⌘4, ⇧⌘5).
enum Screenshots {
    /// "Screenshot 2026-11-30 at 14.23.05.png", "Screen Shot 2020-01-01 at 1.23.45 PM.png",
    /// "Screen Recording 2026-11-30 at 14.23.05.mov", with an optional " (2)" or " 2" when
    /// several land in the same second.
    private static let pattern = /^(Screenshot|Screen Shot|Screen Recording) (\d{4})-(\d{2})-(\d{2}) at (\d{1,2})[.:](\d{2})[.:](\d{2})( ?[AP]M)?( \(\d+\)| \d+)?\.[A-Za-z0-9]+$/

    static func isSystemScreenshotName(_ name: String) -> Bool {
        name.wholeMatch(of: pattern) != nil
    }

    static func isScreenRecordingName(_ name: String) -> Bool {
        name.hasPrefix("Screen Recording ") && isSystemScreenshotName(name)
    }

    /// macOS marks every screenshot it saves with a Spotlight attribute, in any language.
    static func hasScreenCaptureMark(_ url: URL) -> Bool {
        getxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) > 0
    }

    /// A screenshot or screen recording that macOS named. The name is the main signal; the
    /// Spotlight mark also catches screenshots named in other languages, but only for names
    /// that still look untouched (a person's own name is never "renamed back").
    static func isScreenshot(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        if isSystemScreenshotName(name) { return true }
        return hasScreenCaptureMark(url) && name.firstMatch(of: /\d{4}-\d{2}-\d{2}/) != nil
    }

    /// The moment in a macOS screenshot name, in local time.
    static func date(fromName name: String) -> Date? {
        guard let m = name.wholeMatch(of: pattern), let y = Int(m.2), let mo = Int(m.3), let d = Int(m.4),
              var h = Int(m.5), let mi = Int(m.6), let s = Int(m.7) else { return nil }
        if let ampm = m.8?.trimmingCharacters(in: .whitespaces) {
            if ampm == "PM", h < 12 { h += 12 }
            if ampm == "AM", h == 12 { h = 0 }
        }
        return Calendar.current.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))
    }
}
