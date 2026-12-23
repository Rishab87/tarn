import Foundation
import Observation

/// The license server's public endpoints (Dodo Payments, docs.dodopayments.com/features/license-keys).
/// They need no account or secret. Tarn sends the key and the kind of Mac ("MacBook Air · M5"),
/// never the Mac's own name, and nothing about what it is used for.
struct LicenseServer {
    var base: URL
    /// Tarn's products. Any seller's key activates on the shared server, so the product is checked.
    /// A tier whose id is empty isn't sold yet, and its keys are refused like anyone else's.
    var products: [LicenseTier: String]
    var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        return URLSession(configuration: c)
    }()

    static var current: LicenseServer {
        let info = Bundle.main.infoDictionary
        var base = info?["TarnLicenseServer"] as? String ?? ""
        var products: [LicenseTier: String] = [:]
        for tier in LicenseTier.allCases { products[tier] = info?[tier.infoKey] as? String ?? "" }
        #if DEBUG
        // Test hooks: a stand-in server and products (-TarnLicenseProduct, -TarnLicenseProduct3Macs).
        base = UserDefaults.standard.string(forKey: "TarnLicenseServer") ?? base
        for tier in LicenseTier.allCases { products[tier] = UserDefaults.standard.string(forKey: tier.infoKey) ?? products[tier] }
        #endif
        return LicenseServer(base: URL(string: base) ?? URL(string: "https://live.dodopayments.com")!, products: products)
    }

    /// The tier a product is sold as, if it is one of Tarn's.
    func tier(of product: String) -> LicenseTier? {
        guard !product.isEmpty else { return nil }
        return LicenseTier.allCases.first { products[$0] == product }
    }

    struct Failure: LocalizedError, Equatable {
        var message: String
        var errorDescription: String? { message }

        static let unknownKey = Failure(message: "Tarn doesn’t recognise that key. Copy it again from your email.")
        static let notActive = Failure(message: "That key is no longer active. It may have been refunded.")
        /// The server doesn't say how many Macs the key is for, so this doesn't either.
        static let tooMany = Failure(message: "That key is already in use on another Mac. On the Mac you no longer use, open Tarn’s Settings → License and choose Remove, then try again. Can’t get to that Mac? Write to \(License.contact).")
        static let offline = Failure(message: "Tarn couldn’t reach the license server. Check your internet connection and try again.")
        static let trouble = Failure(message: "The license server had a problem. Try again in a minute.")
    }

    /// Puts the key on this Mac and returns the activation's id and what the key was bought as.
    func activate(key: String, device: String) async throws -> (instance: String, tier: LicenseTier) {
        struct Reply: Decodable {
            struct Product: Decodable { var product_id: String }
            var id: String
            var product: Product
        }
        struct Refusal: Decodable { var code: String? }
        let (data, code) = try await post("licenses/activate", ["license_key": key, "name": device])
        switch code {
        case 200, 201: break
        case 403: throw Failure.notActive
        case 404: throw Failure.unknownKey
        case 422:
            // LICENSE_KEY_LIMIT_REACHED: no activations left. Any other 422 is about the request.
            let reason = (try? JSONDecoder().decode(Refusal.self, from: data))?.code
            throw reason == nil || reason == "LICENSE_KEY_LIMIT_REACHED" ? Failure.tooMany : Failure.trouble
        default: throw Failure.trouble
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw Failure.trouble }
        guard let tier = self.tier(of: reply.product.product_id) else {
            // A real key, for something else: give the activation back.
            try? await deactivate(key: key, instance: reply.id)
            throw Failure.unknownKey
        }
        return (reply.id, tier)
    }

    /// Whether the key still works on this Mac. Throws when there is no clear answer.
    func isValid(key: String, instance: String) async throws -> Bool {
        struct Reply: Decodable { var valid: Bool }
        let (data, code) = try await post("licenses/validate", ["license_key": key, "license_key_instance_id": instance])
        guard code == 200, let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw Failure.trouble }
        return reply.valid
    }

    /// Takes the key off this Mac, so it can go on another one.
    func deactivate(key: String, instance: String) async throws {
        let (_, code) = try await post("licenses/deactivate", ["license_key": key, "license_key_instance_id": instance])
        // 403 and 404: the server no longer has this activation, which is what was asked for.
        guard (200..<300).contains(code) || code == 403 || code == 404 else { throw Failure.trouble }
    }

    private func post(_ path: String, _ body: [String: String]) async throws -> (Data, Int) {
        var req = URLRequest(url: base.appendingPathComponent(path))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(body)
        do {
            let (data, response) = try await session.data(for: req)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch is URLError {
            throw Failure.offline
        }
    }
}

/// Keeps license.json and says whether this copy may work (AppModel.mayWork).
@MainActor @Observable
final class Licensing {
    private(set) var record = LicenseRecord()
    private(set) var busy = false
    var problem: String?
    /// A key that came by link and didn't work yet, so the field can show it.
    var offered: String?

    @ObservationIgnored private let file: URL
    @ObservationIgnored private let server: LicenseServer
    /// A second copy of who had Tarn before it was sold, so deleting Tarn's data folder doesn't
    /// change it. Nil for test profiles, which must never touch the person's own.
    @ObservationIgnored private let keep: UserDefaults?
    @ObservationIgnored private let clock: () -> Date

    init(file: URL = Paths.data.appendingPathComponent("license.json"), server: LicenseServer = .current,
         keep: UserDefaults? = Paths.isDefault ? .standard : nil, clock: @escaping () -> Date = Date.init) {
        self.file = file
        self.server = server
        self.keep = keep
        self.clock = clock
    }

    var status: LicenseStatus {
        #if DEBUG
        // Test hook: -TarnLicense before | paid | none.
        switch UserDefaults.standard.string(forKey: "TarnLicense") {
        case "before": return .ownedBefore
        case "paid": return .paid
        case "none": return record.key == nil ? .needsKey : .paid
        default: break
        }
        #endif
        return License.status(record)
    }

    /// The day Tarn began to be sold (TARN_PAID_SINCE in project.yml). Nil in Debug builds.
    nonisolated static var paidSince: Date? { License.paidSince(Bundle.main.infoDictionary?["TarnPaidSince"] as? String ?? "") }

    /// Since when Tarn is on this Mac: its data folder, or the first model's download when the
    /// folder was copied from another Mac.
    nonisolated static func setUpDate(models: [InstalledModel], data: URL = Paths.data) -> Date? {
        let folder = try? data.resourceValues(forKeys: [.creationDateKey]).creationDate
        return (models.map(\.installedAt) + [folder].compactMap { $0 }).min()
    }

    /// Reads the record, or makes the first one. Call before `onboarded` can change.
    func load(onboarded: Bool, setUp: Date? = nil, paidSince: Date? = Licensing.paidSince) {
        if let saved = JSONFile.read(LicenseRecord.self, from: file) {
            record = saved
        } else {
            var r = License.firstRecord(onboarded: onboarded, setUp: setUp, paidSince: paidSince)
            if let before = keep?.object(forKey: Self.ownedKey) as? Bool { r.ownedBefore = before }
            record = r
        }
        save()
    }

    /// A backup from before Tarn was sold was restored here.
    func noteOwnedBefore() {
        guard !record.ownedBefore else { return }
        record.ownedBefore = true
        save()
    }

    /// Asks the server about the key when a week has passed. Offline changes nothing.
    func checkIfDue() async {
        guard License.checkDue(record, now: clock()), let key = record.key, let instance = record.instance else { return }
        guard let valid = try? await server.isValid(key: key, instance: instance) else { return }
        // The person may have removed or changed the key while the answer was on its way.
        guard record.key == key, record.instance == instance else { return }
        record = License.afterCheck(record, valid: valid, now: clock())
        save()
    }

    /// Puts a pasted key on this Mac. True when it worked; otherwise `problem` says why.
    @discardableResult
    func activate(_ pasted: String, device: String) async -> Bool {
        let key = License.tidy(pasted)
        guard !busy, !key.isEmpty else { return false }
        busy = true
        problem = nil
        defer { busy = false }
        do {
            let (instance, tier) = try await server.activate(key: key, device: device)
            record.key = key
            record.instance = instance
            record.tier = tier
            record.checked = clock()
            record.doubted = nil
            record.ended = false
            offered = nil
            save()
            return true
        } catch {
            problem = error.localizedDescription
            return false
        }
    }

    /// Takes the key off this Mac. Keeps it when the server couldn't be told, so the activation
    /// isn't lost.
    @discardableResult
    func remove() async -> Bool {
        guard !busy, let key = record.key, let instance = record.instance else { return false }
        busy = true
        problem = nil
        defer { busy = false }
        do {
            try await server.deactivate(key: key, instance: instance)
            record.key = nil
            record.instance = nil
            record.tier = nil
            record.checked = nil
            record.doubted = nil
            save()
            return true
        } catch {
            problem = error.localizedDescription
            return false
        }
    }

    private static let ownedKey = "TarnOwnedBefore"

    private func save() {
        try? JSONFile.write(record, to: file)
        keep?.set(record.ownedBefore, forKey: Self.ownedKey)
    }
}

extension AppModel {
    /// How someone asked for work: inside Tarn (its window, a menu), or with keys held in another app.
    enum AskedFrom { case tarn, shortcut }

    /// Whether Tarn may start new AI work. Without a license key it says so: the card in Tarn's
    /// window, or a line at the bottom of the screen for keys held in another app, which are too
    /// easy to press by accident to bring a window up. Chats, backups and undo never ask.
    func mayWork(_ from: AskedFrom = .tarn) -> Bool {
        guard licensing.status == .needsKey else { return true }
        switch from {
        case .tarn:
            keyCardOpen = true
            showMainWindow()
        case .shortcut:
            talk?.tell(License.needsKeyLine)
        }
        return false
    }

    /// "MacBook Air · M5": tells the buyer's Macs apart without sending the name they gave one.
    var licenseDevice: String {
        guard let hw = hardware else { return "Mac" }
        return "\(hw.machineName) · \(hw.chipShort)"
    }

    /// Checks the key now and then while Tarn runs.
    func startLicenseChecks() {
        Task { [weak self] in
            while let self {
                if !Self.offline { await self.licensing.checkIfDue() }
                try? await Task.sleep(for: .seconds(6 * 3600))
            }
        }
    }
}
