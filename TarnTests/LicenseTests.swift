import Foundation
import Testing
@testable import Tarn

private let day: TimeInterval = 86_400
private let tarnProducts: [LicenseTier: String] = [.tarn: "pdt_tarn", .threeMacs: "pdt_3macs"]

/// Answers the license server's calls from a script, so no test goes online.
private final class LicenseServerStub: URLProtocol, @unchecked Sendable {
    /// By host, so tests that run at the same time don't share answers: path → (status, body).
    nonisolated(unsafe) static var answers: [String: [String: (Int, String)]] = [:]
    nonisolated(unsafe) static var asked: [String: [(path: String, body: [String: String])]] = [:]
    static let lock = NSLock()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let host = request.url!.host!, path = request.url!.lastPathComponent
        var data = request.httpBody ?? Data()
        if let s = request.httpBodyStream {
            s.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let n = s.read(&buffer, maxLength: buffer.count), n > 0 { data.append(contentsOf: buffer[0..<n]) }
        }
        let body = (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
        let answer = Self.lock.withLock {
            Self.asked[host, default: []].append((path, body))
            return Self.answers[host]?[path]
        }
        guard let answer else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: answer.0, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(answer.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor
private final class Desk {
    let host = "t\(UUID().uuidString.prefix(8).lowercased()).test"
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("license-\(UUID().uuidString).json")
    var now = Date(timeIntervalSince1970: 1_800_000_000)

    func licensing(keep: UserDefaults? = nil, products: [LicenseTier: String] = tarnProducts) -> Licensing {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [LicenseServerStub.self]
        let server = LicenseServer(base: URL(string: "https://\(host)")!, products: products, session: URLSession(configuration: c))
        return Licensing(file: file, server: server, keep: keep, clock: { self.now })
    }
    func answer(_ path: String, _ status: Int, _ body: String = "{}") {
        LicenseServerStub.lock.withLock { LicenseServerStub.answers[host, default: [:]][path] = (status, body) }
    }
    func offline() { LicenseServerStub.lock.withLock { LicenseServerStub.answers[host] = [:] } }
    var asked: [(path: String, body: [String: String])] { LicenseServerStub.lock.withLock { LicenseServerStub.asked[host] ?? [] } }
    static func activation(product: String = "pdt_tarn") -> String {
        #"{"id": "lki_1", "license_key_id": "lic_1", "name": "Mac", "product": {"product_id": "\#(product)", "name": "Tarn"}}"#
    }
}

@Suite("License: the rules")
struct LicenseRuleTests {
    @Test func whoMayUseTarn() {
        #expect(License.status(License.firstRecord(onboarded: true)) == .ownedBefore)
        #expect(License.status(License.firstRecord(onboarded: false)) == .needsKey)
        var r = LicenseRecord()
        r.key = "K"
        #expect(License.status(r) == .needsKey)
        r.instance = "lki_1"
        #expect(License.status(r) == .paid)
    }

    @Test func oneNoIsNotEnoughToTakeAKeyAway() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        var r = LicenseRecord()
        r.key = "K"; r.instance = "lki_1"; r.checked = t
        #expect(!License.checkDue(r, now: t.addingTimeInterval(6 * day)))
        #expect(License.checkDue(r, now: t.addingTimeInterval(7 * day)))
        r = License.afterCheck(r, valid: false, now: t)
        #expect(License.status(r) == .paid)
        // A second no within the day changes nothing; a yes clears it.
        #expect(License.status(License.afterCheck(r, valid: false, now: t.addingTimeInterval(day / 2))) == .paid)
        #expect(License.afterCheck(r, valid: true, now: t.addingTimeInterval(day)).doubted == nil)
        #expect(!License.checkDue(r, now: t.addingTimeInterval(day / 2)))
        #expect(License.checkDue(r, now: t.addingTimeInterval(day)))
        let gone = License.afterCheck(r, valid: false, now: t.addingTimeInterval(day))
        #expect(License.status(gone) == .needsKey)
        #expect(gone.ended)
    }

    /// An old free version installed after the sale began, then updated, is not "had it before".
    @Test func settingUpAnOldVersionLaterIsNotOwningIt() throws {
        let since = try #require(License.paidSince("2026-12-31"))
        // Noon UTC the day after: launch day itself still counts as before, everywhere on earth.
        #expect(since == Date(timeIntervalSince1970: 1_798_804_800))
        func owned(_ setUp: Date?, onboarded: Bool = true) -> Bool {
            License.firstRecord(onboarded: onboarded, setUp: setUp, paidSince: since).ownedBefore
        }
        #expect(owned(since.addingTimeInterval(-60)))
        #expect(!owned(since))
        #expect(!owned(since.addingTimeInterval(300 * day)))
        #expect(!owned(since.addingTimeInterval(-day), onboarded: false))
        // No date to go by: the benefit of the doubt.
        #expect(owned(nil))
        #expect(License.firstRecord(onboarded: true, setUp: .distantFuture, paidSince: nil).ownedBefore)
        #expect(License.paidSince("") == nil)
        #expect(License.backupShowsOwner(appVersion: "0.4.1", oldest: since.addingTimeInterval(-day), paidSince: since))
        #expect(!License.backupShowsOwner(appVersion: "0.4.1", oldest: since.addingTimeInterval(day), paidSince: since))
    }

    @Test func theLinkAfterTheCheckoutCarriesTheKey() throws {
        func key(_ s: String) throws -> String? { License.key(in: try #require(URL(string: s))) }
        #expect(try key("tarn://activate?key=ABCD-1234") == "ABCD-1234")
        #expect(try key("TARN://Activate?x=1&key=AB%20CD") == "ABCD")
        for s in ["tarn://activate", "tarn://activate?key=", "tarn://open?key=A", "https://activate?key=A", "file:///activate?key=A",
                  "tarn://activate?key=" + String(repeating: "A", count: 201)] {
            #expect(try key(s) == nil, "\(s)")
        }
    }

    @Test func aBackupFromBeforeItWasSoldShowsTheOwner() {
        for v in ["0.1.0", "0.4.1", "0.4.12"] { #expect(License.backupShowsOwner(appVersion: v)) }
        for v in ["0.5.0", "0.5.1", "0.10.0", "1.0", "", nil] { #expect(!License.backupShowsOwner(appVersion: v)) }
    }

    @Test func pastedKeysAreTidied() {
        #expect(License.tidy("  ABCD-1234\n") == "ABCD-1234")
        #expect(License.tidy("“ABCD-1234”.") == "ABCD-1234")
        #expect(License.tidy(" \n ") == "")
        #expect(License.masked("ABCD-1234") == "•••• 1234")
    }

    @Test func aRecordFromAnotherVersionLoads() throws {
        let r = try JSONDecoder().decode(LicenseRecord.self, from: Data(#"{"key": "K", "somethingNew": 1}"#.utf8))
        #expect(r.key == "K")
        #expect(!r.ownedBefore)
        #expect(r.tier == nil)
        // A tier from a newer version keeps the key; a known one is read back.
        let newer = try JSONDecoder().decode(LicenseRecord.self, from: Data(#"{"key": "K", "instance": "lki_1", "tier": "gold"}"#.utf8))
        #expect(License.status(newer) == .paid)
        #expect(newer.tier == nil)
        var mine = LicenseRecord()
        mine.tier = .threeMacs
        #expect(try JSONDecoder().decode(LicenseRecord.self, from: JSONEncoder().encode(mine)).tier == .threeMacs)
    }

    @Test func theTwoTiers() {
        #expect(LicenseTier.allCases.map(\.macs) == [1, 3])
        #expect(LicenseTier.allCases.map(\.price) == ["$19.99", "$34.99"])
        #expect(License.price == "$19.99")
        #expect(LicenseTier.allCases.map(\.line) == ["tarn, for 1 Mac", "tarn, for up to 3 Macs"])
        #expect(Set(LicenseTier.allCases.map(\.infoKey)).count == 2)
    }

    /// The build carries a product id for every tier. The first is sold already; the 3-Mac one may
    /// be empty until it exists on the server.
    @Test func theBuildNamesEveryProduct() {
        let info = Bundle.main.infoDictionary ?? [:]
        for tier in LicenseTier.allCases { #expect(info[tier.infoKey] is String, "\(tier.infoKey)") }
        #expect((info["TarnLicenseProduct"] as? String ?? "").hasPrefix("pdt_"))
    }
}

@MainActor
@Suite("License: the key")
struct LicensingTests {
    @Test func activatesAndIsRememberedAndRemoved() async {
        let d = Desk(), l = d.licensing()
        l.load(onboarded: false)
        #expect(l.status == .needsKey)
        d.answer("activate", 201, Desk.activation())
        #expect(await l.activate(" KEY-1 \n", device: "MacBook Air · M5"))
        #expect(l.status == .paid)
        // The key and the kind of Mac, and nothing else.
        #expect(d.asked.last?.body == ["license_key": "KEY-1", "name": "MacBook Air · M5"])

        let again = d.licensing()
        again.load(onboarded: true)
        #expect(again.status == .paid)
        d.answer("deactivate", 200)
        #expect(await again.remove())
        #expect(again.status == .needsKey)
        #expect(d.asked.last?.body == ["license_key": "KEY-1", "license_key_instance_id": "lki_1"])
    }

    @Test(arguments: [(403, LicenseServer.Failure.notActive), (404, .unknownKey), (422, .tooMany), (500, .trouble)])
    func saysWhyAKeyWasRefused(status: Int, failure: LicenseServer.Failure) async {
        let d = Desk(), l = d.licensing()
        l.load(onboarded: false)
        d.answer("activate", status)
        #expect(await l.activate("KEY", device: "Mac") == false)
        #expect(l.problem == failure.message)
        #expect(l.status == .needsKey)
    }

    @Test(arguments: [("pdt_tarn", LicenseTier.tarn), ("pdt_3macs", .threeMacs)])
    func everyTierIsAcceptedAndRemembered(product: String, tier: LicenseTier) async {
        let d = Desk(), l = d.licensing()
        l.load(onboarded: false)
        d.answer("activate", 201, Desk.activation(product: product))
        #expect(await l.activate("KEY", device: "Mac"))
        #expect(l.status == .paid)
        #expect(l.record.tier == tier)

        let again = d.licensing()
        again.load(onboarded: false)
        #expect(again.record.tier == tier)
        d.answer("deactivate", 200)
        #expect(await again.remove())
        #expect(again.record.tier == nil)
    }

    @Test func aRefundedKeyForgetsItsTier() async {
        let d = Desk(), l = d.licensing()
        l.load(onboarded: false)
        d.answer("activate", 201, Desk.activation(product: "pdt_3macs"))
        await l.activate("KEY", device: "Mac")
        d.answer("validate", 200, #"{"valid": false}"#)
        d.now += 7 * day
        await l.checkIfDue()
        d.now += day
        await l.checkIfDue()
        #expect(l.status == .needsKey)
        #expect(l.record.tier == nil)
    }

    /// Dodo's answer when every activation is used: 422, LICENSE_KEY_LIMIT_REACHED.
    @Test func aKeyWithNoMacsLeftSaysHowToFreeOne() async {
        let d = Desk(), l = d.licensing()
        l.load(onboarded: false)
        d.answer("activate", 422, #"{"code": "LICENSE_KEY_LIMIT_REACHED", "message": "License key activation limit reached"}"#)
        #expect(await l.activate("KEY", device: "Mac") == false)
        #expect(l.problem == LicenseServer.Failure.tooMany.message)
        let message = LicenseServer.Failure.tooMany.message
        #expect(message.contains("Remove"))
        // The server doesn't say how many Macs the key is for.
        #expect(message.allSatisfy { !$0.isNumber })
        #expect(l.status == .needsKey)
        // Another 422 is not about the person's Macs.
        d.answer("activate", 422, #"{"code": "INVALID_REQUEST", "message": "Invalid request format"}"#)
        #expect(await l.activate("KEY", device: "Mac") == false)
        #expect(l.problem == LicenseServer.Failure.trouble.message)
    }

    /// The 3-Mac tier's id stays empty until it exists on the server. Then only tarn sells, and
    /// nothing matches an empty id.
    @Test(arguments: ["pdt_3macs", ""])
    func whileThe3MacProductIsEmptyOnlyTarnIsAccepted(other: String) async {
        let empty: [LicenseTier: String] = [.tarn: "pdt_tarn", .threeMacs: ""]
        let d = Desk(), l = d.licensing(products: empty)
        l.load(onboarded: false)
        d.answer("activate", 201, Desk.activation(product: other))
        d.answer("deactivate", 200)
        #expect(await l.activate("KEY", device: "Mac") == false)
        #expect(l.status == .needsKey)
        #expect(d.asked.map(\.path) == ["activate", "deactivate"])
        d.answer("activate", 201, Desk.activation())
        #expect(await l.activate("KEY", device: "Mac"))
        #expect(l.record.tier == .tarn)
    }

    @Test func aKeyForAnotherProductIsGivenBack() async {
        let d = Desk(), l = d.licensing()
        l.load(onboarded: false)
        d.answer("activate", 201, Desk.activation(product: "pdt_other"))
        d.answer("deactivate", 200)
        #expect(await l.activate("KEY", device: "Mac") == false)
        #expect(l.status == .needsKey)
        #expect(d.asked.map(\.path) == ["activate", "deactivate"])
    }

    @Test func beingOfflineNeverLocksAnyoneOut() async {
        let d = Desk(), l = d.licensing()
        l.load(onboarded: false)
        d.answer("activate", 201, Desk.activation())
        await l.activate("KEY", device: "Mac")
        d.offline()
        for _ in 0..<30 {
            d.now += 7 * day
            await l.checkIfDue()
        }
        #expect(l.status == .paid)
        #expect(l.record.doubted == nil)
        // Removing needs the server: otherwise the key would stay used up.
        #expect(await l.remove() == false)
        #expect(l.status == .paid)
        #expect(l.problem == LicenseServer.Failure.offline.message)
    }

    @Test func aRefundedKeyStopsAfterASecondNo() async {
        let d = Desk(), l = d.licensing()
        l.load(onboarded: false)
        d.answer("activate", 201, Desk.activation())
        await l.activate("KEY", device: "Mac")
        d.answer("validate", 200, #"{"valid": false}"#)
        d.now += 7 * day
        await l.checkIfDue()
        #expect(l.status == .paid)
        d.now += day
        await l.checkIfDue()
        #expect(l.status == .needsKey)
        #expect(l.record.ended)
    }

    @Test func havingHadTarnSurvivesALostDataFolder() throws {
        let name = "tarn-license-\(UUID().uuidString)"
        let keep = try #require(UserDefaults(suiteName: name))
        defer { keep.removePersistentDomain(forName: name) }
        let d = Desk()
        d.licensing(keep: keep).load(onboarded: true)
        try FileManager.default.removeItem(at: d.file)
        let l = d.licensing(keep: keep)
        l.load(onboarded: false)
        #expect(l.status == .ownedBefore)

        // And a Mac where it was never free doesn't become free.
        let name2 = name + "-2"
        let keep2 = try #require(UserDefaults(suiteName: name2))
        defer { keep2.removePersistentDomain(forName: name2) }
        let d2 = Desk()
        d2.licensing(keep: keep2).load(onboarded: false)
        try FileManager.default.removeItem(at: d2.file)
        let l2 = d2.licensing(keep: keep2)
        l2.load(onboarded: true)
        #expect(l2.status == .needsKey)
    }
}
