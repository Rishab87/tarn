import Foundation

// Tarn is a one-time purchase. Anyone who had Tarn before it was sold keeps it free. This file is
// the rules alone (docs/LICENSE_KEYS.md); Licensing.swift keeps the record on disk and talks to
// the license server.

/// What this Mac knows about its copy of Tarn (license.json).
struct LicenseRecord: Codable, Equatable {
    /// Tarn was already in use here before it was sold: free for good.
    var ownedBefore = false
    var key: String?
    /// This Mac's activation of the key. Giving the key up needs both.
    var instance: String?
    /// When the server last said the key is good.
    var checked: Date?
    /// The server first said the key is no longer good (refunded, or removed from this Mac).
    var doubted: Date?
    /// The key stopped working. Shown in Settings until another one is entered.
    var ended = false
    /// What the key was bought as, from its product when it was activated.
    var tier: LicenseTier?

    init() {}

    // Every field is optional on disk, so a file from another version still loads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ownedBefore = try c.decodeIfPresent(Bool.self, forKey: .ownedBefore) ?? false
        key = try c.decodeIfPresent(String.self, forKey: .key)
        instance = try c.decodeIfPresent(String.self, forKey: .instance)
        checked = try c.decodeIfPresent(Date.self, forKey: .checked)
        doubted = try c.decodeIfPresent(Date.self, forKey: .doubted)
        ended = try c.decodeIfPresent(Bool.self, forKey: .ended) ?? false
        // A tier this version doesn't know must not lose the key.
        tier = try? c.decodeIfPresent(LicenseTier.self, forKey: .tier)
    }
}

/// The two ways tarn is sold, each its own product on the license server (project.yml). They
/// differ only in how many Macs the key is for, so only the product tells them apart.
enum LicenseTier: String, Codable, CaseIterable {
    case tarn
    case threeMacs = "3-macs"

    var name: String { self == .tarn ? "tarn" : "tarn for 3 Macs" }

    var macs: Int { self == .tarn ? 1 : 3 }

    var price: String { self == .tarn ? "$19.99" : "$34.99" }

    /// For Settings → License.
    var line: String { macs == 1 ? "tarn, for 1 Mac" : "tarn, for up to \(macs) Macs" }

    /// Where its product id is in Info.plist (TARN_LICENSE_PRODUCT… in project.yml).
    var infoKey: String { self == .tarn ? "TarnLicenseProduct" : "TarnLicenseProduct3Macs" }
}

enum LicenseStatus: Equatable {
    /// Had Tarn before it was sold.
    case ownedBefore
    /// A key is active on this Mac.
    case paid
    case needsKey
}

enum License {
    /// The price Tarn shows: the first tier's. The website sells the other one too.
    static let price = LicenseTier.tarn.price
    static let refundDays = 14
    /// For the places with room for one line.
    static let needsKeyLine = "Tarn needs a license key. Open Tarn to add it."
    static let contact = "kumarjharishab@gmail.com"
    /// The first version that was sold. A backup from an earlier one shows its owner had Tarn before.
    static let firstPaidVersion = "0.5.0"
    /// Redirects to the checkout (website/vercel.json), so the product can change without an update.
    static let buyURL = URL(string: "https://www.tarndesk.com/buy/app")!
    /// The page after a checkout that was opened from Tarn (website/thanks.html). It remembers the
    /// key in that browser and hands it to Tarn.
    static let thanksURL = URL(string: "https://www.tarndesk.com/unlock")!

    private static let day: TimeInterval = 86_400
    /// How often a key is checked while the Mac is online.
    static let checkEvery: TimeInterval = 7 * day
    /// A key is given up only when the server still says no this long after it first did.
    static let doubtFor: TimeInterval = day

    static func status(_ r: LicenseRecord) -> LicenseStatus {
        if r.ownedBefore { return .ownedBefore }
        return r.key != nil && r.instance != nil ? .paid : .needsKey
    }

    /// The record on the first launch of a version that is sold. `onboarded`: Tarn was in use here
    /// already. `setUp`: since when, as far as this Mac can tell. Someone who installs an old free
    /// version after the sale began and then updates is asked for a key; no date means no doubt.
    static func firstRecord(onboarded: Bool, setUp: Date? = nil, paidSince: Date? = nil) -> LicenseRecord {
        var r = LicenseRecord()
        r.ownedBefore = onboarded && before(setUp, paidSince)
        return r
    }

    private static func before(_ date: Date?, _ paidSince: Date?) -> Bool {
        guard let date, let paidSince else { return true }
        return date < paidSince
    }

    /// The first moment that counts as after the sale began: "2026-12-31" is over everywhere on
    /// earth at noon UTC the next day.
    static func paidSince(_ day: String) -> Date? {
        (try? Date(day, strategy: .iso8601.year().month().day()))?.addingTimeInterval(1.5 * 86_400)
    }

    /// Whether to ask the server about the key now. Being offline never counts against it.
    static func checkDue(_ r: LicenseRecord, now: Date) -> Bool {
        guard r.key != nil, r.instance != nil else { return false }
        if let d = r.doubted { return now.timeIntervalSince(d) >= doubtFor }
        guard let c = r.checked else { return true }
        return now.timeIntervalSince(c) >= checkEvery || c > now
    }

    /// What the server's answer changes. One "no" is only noted: a paid copy stops after a second
    /// one a day later, so a fault on the server never locks anyone out.
    static func afterCheck(_ r: LicenseRecord, valid: Bool, now: Date) -> LicenseRecord {
        var r = r
        if valid {
            r.checked = now
            r.doubted = nil
        } else if let d = r.doubted, now.timeIntervalSince(d) >= doubtFor {
            r.key = nil
            r.instance = nil
            r.tier = nil
            r.doubted = nil
            r.ended = true
        } else if r.doubted == nil {
            r.doubted = now
        }
        return r
    }

    /// A backup made by a version from before Tarn was sold, on a Mac that had it by then.
    /// `oldest`: the backup's own date or its oldest chat, whichever is earlier.
    static func backupShowsOwner(appVersion: String?, oldest: Date? = nil, paidSince: Date? = nil) -> Bool {
        guard let v = appVersion, !v.isEmpty else { return false }
        return v.compare(firstPaidVersion, options: .numeric) == .orderedAscending && before(oldest, paidSince)
    }

    /// The key in tarn://activate?key=..., which the page after the checkout opens. Any website can
    /// open such a link, so it is only ever used to try a key on a Mac that has none.
    static func key(in link: URL) -> String? {
        guard link.scheme?.lowercased() == "tarn", link.host()?.lowercased() == "activate",
              let raw = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "key" })?.value else { return nil }
        let key = tidy(raw)
        return key.isEmpty || key.count > 200 ? nil : key
    }

    /// The key as pasted from an email: no spaces, line breaks or quotes around it.
    static func tidy(_ pasted: String) -> String {
        pasted.filter { !$0.isWhitespace }.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’<>.,;"))
    }

    /// Enough of the key to tell it from another one.
    static func masked(_ key: String) -> String { "•••• " + key.suffix(4) }
}
