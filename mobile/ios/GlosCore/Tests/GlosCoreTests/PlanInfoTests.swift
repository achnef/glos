import XCTest
@testable import GlosCore

final class PlanInfoTests: XCTestCase {
    func testFullName() {
        XCTAssertEqual(Profile(firstName: " Jan ", lastName: "Kowalski").fullName, "Jan Kowalski")
        XCTAssertEqual(Profile(lastName: "Kowalski").fullName, "Kowalski")
        XCTAssertEqual(Profile(firstName: " ").fullName, "")
    }

    func testAdminFlag() {
        XCTAssertEqual(PlanInfo.parse(Data(#"{"admin":true,"usage":{}}"#.utf8))?.admin, true)
        XCTAssertEqual(PlanInfo.parse(Data(#"{"usage":{}}"#.utf8))?.admin, false)
    }

    func testBlockedAnswer() {
        let until = "2026-12-30T00:00:00.000Z"
        XCTAssertEqual(CloudClient.blockedUntil(Data(#"{"error":"account blocked","until":"\#(until)","reason":""}"#.utf8)), until)
        XCTAssertEqual(CloudClient.blockedUntil(Data(#"{"error":"account blocked","until":null,"reason":"x"}"#.utf8)), "")
        XCTAssertNil(CloudClient.blockedUntil(Data(#"{"error":"not an admin"}"#.utf8)))
        XCTAssertNotEqual(CloudClient.blockedText(until: until), CloudClient.blockedText(until: ""))
    }

    func testParsesPlusInSlowMode() throws {
        let json = #"{"ok":true,"billing":true,"account":{"id":"abc123","email":"a@b.pl","plan":"plus"},"usage":{"words":120000,"limit":100000,"plan":"plus","phase":"slow","period":"month","resets":"2027-01-01T00:00:00.000Z","warn":false}}"#
        let p = try XCTUnwrap(PlanInfo.parse(Data(json.utf8)))
        XCTAssertEqual(p.accountId, "abc123")
        XCTAssertEqual(p.plan, "plus")
        XCTAssertEqual(p.phase, "slow")
        XCTAssertEqual(p.words, 120_000)
        XCTAssertEqual(p.limit, 100_000)
        XCTAssertTrue(p.isPaid)
        XCTAssertTrue(p.billing)
        XCTAssertNotNil(p.resets)
    }

    func testBetaHasNoLimit() throws {
        let json = #"{"ok":true,"billing":false,"account":{"id":"x","email":"","plan":"beta"},"usage":{"words":5,"limit":null,"plan":"beta","phase":"full","period":"week","resets":"2026-12-21T00:00:00.000Z","warn":false}}"#
        let p = try XCTUnwrap(PlanInfo.parse(Data(json.utf8)))
        XCTAssertNil(p.limit)
        XCTAssertFalse(p.billing)
        XCTAssertFalse(p.isPaid)
    }

    func testStoreKeyOnlyWhenBillingOn() {
        XCTAssertEqual(PlanInfo.storeKey(fromConfig: Data(#"{"billing":true,"revenuecat":{"ios":"appl_x","android":null}}"#.utf8)), "appl_x")
        XCTAssertNil(PlanInfo.storeKey(fromConfig: Data(#"{"billing":false,"revenuecat":{"ios":"appl_x"}}"#.utf8)))
        XCTAssertNil(PlanInfo.storeKey(fromConfig: Data(#"{"billing":true,"revenuecat":{"ios":null}}"#.utf8)))
    }
}
