import Foundation
import Testing
@testable import WorkbenchCore

@Suite struct ProtocolTests {
    /// 向量是用 server/src/protocol.ts 的 canonicalJson 实际跑出来的；三端必须逐字节一致。
    @Test func canonicalJsonMatchesProtocolTsVectors() throws {
        let url = Bundle.module.url(forResource: "canonical-json-vectors", withExtension: "json", subdirectory: "Fixtures")!
        let fixture = try JSON.parse(String(contentsOf: url, encoding: .utf8)).objectValue!
        let inputs = fixture["inputs"]!.arrayValue!, expected = fixture["out"]!.arrayValue!
        #expect(inputs.count == expected.count)
        for (input, out) in zip(inputs, expected) {
            guard case .string(let want) = out else { Issue.record("bad fixture"); continue }
            #expect(JSON.canonical(input) == want.units, "\(JSON.canonicalString(input)) != \(want.string)")
        }
    }

    @Test(arguments: [
        (0.0, "0"), (-5, "-5"), (1.5, "1.5"), (1e21, "1e+21"), (1e-7, "1e-7"), (0.000001, "0.000001"),
        (1.25e-6, "0.00000125"), (1e20, "100000000000000000000"), (123.456, "123.456"), (5e-324, "5e-324"),
    ])
    func jsNumberFollowsEcmaScript(value: Double, expected: String) {
        #expect(JSON.jsNumber(value) == expected)
    }

    private func record(_ updatedAt: String, deletedAt: String? = nil, note: String = "") -> SyncRecord {
        SyncRecord(kind: "checkin", id: "c1", updatedAt: updatedAt, deletedAt: deletedAt,
                   data: JSONObject([("id", .str("c1")), ("note", .str(note))]))
    }

    @Test func newerUpdatedAtWinsAndADeleteIsJustAnotherWrite() {
        let edit = record("2026-10-01T10:00:00.000Z")
        let laterDelete = record("2026-10-01T11:00:00.000Z", deletedAt: "2026-10-01T11:00:00.000Z")
        let earlierDelete = record("2026-10-01T09:00:00.000Z", deletedAt: "2026-10-01T09:00:00.000Z")
        #expect(SyncProtocol.isNewer(laterDelete, than: edit))
        #expect(SyncProtocol.isNewer(edit, than: earlierDelete))
        #expect(!SyncProtocol.isNewer(edit, than: edit))
    }

    @Test func tiesPickOneWinnerRegardlessOfOrder() {
        let a = record("2026-10-01T10:00:00.000Z", note: "a"), b = record("2026-10-01T10:00:00.000Z", note: "b")
        #expect(SyncProtocol.compare(a, b) != 0)
        #expect(SyncProtocol.compare(a, b) == -SyncProtocol.compare(b, a))
    }

    @Test func parseAcceptsAValidRecordAndKeepsItsData() {
        let parsed = SyncProtocol.parse(SyncProtocol.toJSON(record("2026-10-01T10:00:00.000Z")))
        #expect(parsed?.id == "c1")
        #expect(parsed?.data["note"]?.stringValue == "")
    }

    @Test(arguments: [
        "null", "[]",
        #"{"kind":"setting","id":"c1","updatedAt":"2026-10-01T10:00:00.000Z","deletedAt":null,"data":{"id":"c1"}}"#,
        #"{"kind":"checkin","id":"","updatedAt":"2026-10-01T10:00:00.000Z","deletedAt":null,"data":{"id":""}}"#,
        #"{"kind":"checkin","id":"c1","updatedAt":"2026-10-01 10:00","deletedAt":null,"data":{"id":"c1"}}"#,
        #"{"kind":"checkin","id":"c1","updatedAt":"2026-10-01T10:00:00.000Z","deletedAt":"yesterday","data":{"id":"c1"}}"#,
        #"{"kind":"checkin","id":"c1","updatedAt":"2026-10-01T10:00:00.000Z","deletedAt":null,"data":[]}"#,
        #"{"kind":"checkin","id":"c1","updatedAt":"2026-10-01T10:00:00.000Z","deletedAt":null,"data":{"id":"other"}}"#,
    ])
    func parseRejectsInvalidRecords(json: String) throws {
        #expect(SyncProtocol.parse(try JSON.parse(json)) == nil)
    }

    @Test func parseRejectsOversizedRecords() {
        let big = record("2026-10-01T10:00:00.000Z", note: String(repeating: "x", count: 70 * 1024))
        #expect(SyncProtocol.parse(SyncProtocol.toJSON(big)) == nil)
    }

    @Test func serverUrlIsNormalized() throws {
        #expect(try SyncConfigRules.normalizeServerUrl(" https://1.2.3.4:8443/ ") == "https://1.2.3.4:8443")
    }

    @Test(arguments: ["http://1.2.3.4:8443", "https://1.2.3.4:8443/api", "not a url"])
    func serverUrlMustBeBareHttps(input: String) {
        #expect(throws: SyncError.self) { try SyncConfigRules.normalizeServerUrl(input) }
    }

    @Test func pemBlocksAreExtractedAndGarbageIsRejected() throws {
        let pem = "-----BEGIN CERTIFICATE-----\nAQID\n-----END CERTIFICATE-----\n"
        #expect(try SyncConfigRules.parseCertificates(pem) == [Data([1, 2, 3])])
        #expect(throws: SyncError.self) { try SyncConfigRules.parseCertificates("hello") }
    }

    @Test func lonelySurrogatesSurviveParseAndSerialize() throws {
        let value = try JSON.parse(#"{"s":"\ud800x"}"#)
        #expect(JSON.canonicalString(value) == #"{"s":"\ud800x"}"#)
    }
}
