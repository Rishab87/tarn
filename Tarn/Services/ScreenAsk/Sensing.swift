import AppKit
import NaturalLanguage
import Vision

/// Looking at what was circled, on this Mac, before any AI runs: which language the text is in,
/// whether it is a table, and which app it came from. Feeds `Sense` (Tarn/Model/Smart.swift),
/// which picks the two or three options the box offers.
enum Sensing {
    /// The language the Mac's recogniser hears in `text` (a code such as "de") and how sure it is.
    static func language(of text: String) -> (code: String?, confidence: Double) {
        let r = NLLanguageRecognizer()
        r.processString(String(text.prefix(2000)))
        guard let best = r.dominantLanguage else { return (nil, 0) }
        return (best.rawValue.split(separator: "-").first.map(String.init), r.languageHypotheses(withMaximum: 1)[best] ?? 0)
    }

    /// The Mac's languages as codes ("en", "hi").
    static var macLanguages: [String] {
        var codes = Locale.preferredLanguages.compactMap { Locale(identifier: $0).language.languageCode?.identifier }
        if codes.isEmpty { codes = ["en"] }
        return codes
    }

    /// The biggest table Apple's document recognition finds in a picture, as rows of cells. nil
    /// when there is none with at least two rows and two columns.
    static func table(in image: CGImage) async -> [[String]]? {
        var request = RecognizeDocumentsRequest()
        request.textRecognitionOptions.automaticallyDetectLanguage = true
        request.textRecognitionOptions.useLanguageCorrection = true
        guard let found = try? await request.perform(on: image) else { return nil }
        let tables = found.flatMap { $0.document.tables }
        let rows = tables.map { t in t.rows.map { row in row.map { $0.content.text.transcript } } }
            .filter(Sense.isGrid)
            .max { $0.count * ($0.first?.count ?? 0) < $1.count * ($1.first?.count ?? 0) }
        return rows
    }

    /// The title of the front window of the app `pid` (CGWindowList gives titles once Screen
    /// Recording is allowed, which a circle already needs).
    static func frontWindowTitle(pid: pid_t) -> String? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for w in list where (w[kCGWindowOwnerPID as String] as? Int32) == pid && (w[kCGWindowLayer as String] as? Int ?? 0) == 0 {
            if let name = w[kCGWindowName as String] as? String, !name.isEmpty { return name }
        }
        return nil
    }

    /// The same for an app given by its bundle id and window title (fixture runs, which have no
    /// real app in front).
    static func circle(text: String, rows: [[String]]?, bundleId: String?, title: String?) -> CircleSense {
        let lang = language(of: text)
        return Sense.circle(text: text, language: lang.code, confidence: lang.confidence, macLanguages: macLanguages,
                            tableRows: rows?.count ?? 0, tableColumns: rows?.map(\.count).max() ?? 0, app: bundleId, title: title)
    }

    /// Everything `Sense.circle` needs about one circled picture.
    static func circle(text: String, rows: [[String]]?, app: NSRunningApplication?) -> CircleSense {
        let lang = language(of: text)
        return Sense.circle(text: text, language: lang.code, confidence: lang.confidence, macLanguages: macLanguages,
                            tableRows: rows?.count ?? 0, tableColumns: rows?.map(\.count).max() ?? 0,
                            app: app?.bundleIdentifier, title: app.flatMap { frontWindowTitle(pid: $0.processIdentifier) })
    }
}
