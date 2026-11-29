import XCTest
@testable import PromptAidCore

final class ReviewProtocolTests: XCTestCase {
    func read(_ values: [String:Any]) throws -> Review {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:file) }
        try JSONSerialization.data(withJSONObject:values).write(to:file)
        return try Review.read(file)
    }
    func testPendingAcceptsOnlySameRequestAndProjectFinalReview() throws {
        let pending = try read(["original":"Fix login", "improved":"", "pending":true, "projectRoot":"/repo"])
        let final = try read(["original":"Fix login", "improved":"Fix session handling", "projectRoot":"/repo"])
        XCTAssertTrue(pending.accepts(final))
        XCTAssertFalse(final.accepts(pending))
        XCTAssertFalse(pending.accepts(try read(["original":"Other task", "improved":"Do other work", "projectRoot":"/repo"])))
        XCTAssertFalse(pending.accepts(try read(["original":"Fix login", "improved":"Fix session", "projectRoot":"/other"])))
    }
    func testFinalReviewRequiresDraftAndBoundsInput() throws {
        XCTAssertThrowsError(try read(["original":"Fix login", "improved":""]))
        XCTAssertThrowsError(try read(["original":String(repeating:"x",count:12001), "improved":"Fix login"]))
        XCTAssertNoThrow(try read(["original":"Fix login", "improved":"Fix login", "pending":false]))
    }

    func testLinkedDestinationCannotChangeAndCancelNeverReturnsADispatch() throws {
        let id = "00000000-0000-4000-8000-000000000001"
        let pending = try read(["original":"Improve UI","improved":"","pending":true,"targetThreadID":id])
        let final = try read(["original":"Improve UI","improved":"Improve the existing UI.","targetThreadID":id,"targetThreadTitle":"Fictional project"])
        XCTAssertTrue(pending.accepts(final))
        XCTAssertFalse(pending.accepts(try read(["original":"Improve UI","improved":"Other","targetThreadID":"00000000-0000-4000-8000-000000000002"])))
        XCTAssertEqual(try final.result(action:"run",prompt:"User edited text"),["action":"run_in_thread","threadId":id,"prompt":"User edited text"])
        XCTAssertEqual(try final.result(action:"cancel",prompt:"User edited text"),["action":"cancel"])
        XCTAssertThrowsError(try read(["original":"Improve UI","improved":"Improve UI","targetThreadID":"other-host"]))
        XCTAssertEqual(try final.result(action:"run",prompt:"Edited",destinationReference:""),["action":"run","prompt":"Edited"])
        XCTAssertThrowsError(try final.result(action:"run",prompt:"Edited",destinationReference:"invalid"))
        XCTAssertEqual(try final.result(action:"cancel",prompt:"Edited",destinationReference:"invalid"),["action":"cancel"])
    }

    func testDestinationLinksRejectOtherWebsitesAndPreserveExactUUID() throws {
        let id = "00000000-0000-4000-8000-000000000001"
        XCTAssertEqual(try destinationThreadID("codex://threads/"+id),id)
        XCTAssertEqual(try destinationThreadID(id),id)
        XCTAssertNil(try destinationThreadID(" "))
        for value in ["https://evil.example/"+id,"codex://threads/"+id+"?prompt=other","file:///etc/passwd","https://chatgpt.com/codex/tasks/task_1"] {
            XCTAssertThrowsError(try destinationThreadID(value))
        }
    }
}
