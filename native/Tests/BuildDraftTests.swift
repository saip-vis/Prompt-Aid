import XCTest
@testable import PromptAidCore

final class BuildDraftTests: XCTestCase {
    func testDraftsSurviveStoreRecreationAndRemainProjectIsolated() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:directory) }
        let store = BuildDraftStore(directory:directory)
        var first = BuildDraft(root:"/project/a")
        first.goal = "Improve search";first.chatContext = "Private project context";first.timed = true
        first.minutes = 22;first.turns = 9;first.latest = false;first.selected = ["python-tests"]
        first.constraints = "Preserve the API";first.criteria = "Search finds past reviews"
        first.suggested = false;first.command = "python3 -m unittest"
        try store.save(first)
        var second = BuildDraft(root:"/project/b");second.goal = "Different project"
        try store.save(second)
        let reopened = BuildDraftStore(directory:directory)
        XCTAssertEqual(reopened.load(first.root),first)
        XCTAssertEqual(reopened.load(second.root),second)
        XCTAssertNil(reopened.load("/project/ab"))
        XCTAssertNil(reopened.load("/project/a/"))
    }
    func testPrivateFilesContainNoApprovalOrVerification() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:directory) }
        let store = BuildDraftStore(directory:directory)
        try store.save(BuildDraft(root:"/project"))
        let files = try FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil)
        XCTAssertEqual(files.count,1)
        let attrs = try FileManager.default.attributesOfItem(atPath:files[0].path)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue,0o600)
        let dirAttrs = try FileManager.default.attributesOfItem(atPath:directory.path)
        XCTAssertEqual((dirAttrs[.posixPermissions] as? NSNumber)?.intValue,0o700)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:files[0])) as? [String:Any])
        for field in ["approved","token","verified","job"] { XCTAssertNil(object[field]) }
    }
    func testCorruptOrWrongProjectDraftIsNotRestored() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:directory) }
        let store = BuildDraftStore(directory:directory)
        try store.save(BuildDraft(root:"/project"))
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil).first)
        try JSONEncoder().encode(BuildDraft(root:"/different-project")).write(to:file)
        XCTAssertNil(store.load("/project"))
        try Data("broken JSON".utf8).write(to:file)
        XCTAssertNil(store.load("/project"))
    }
    func testEditedDraftReplacesPriorTextAndPreservesNoChecksSelection() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:directory) }
        let store = BuildDraftStore(directory:directory)
        var draft = BuildDraft(root:"/project");draft.goal = "Old goal";draft.selected = ["old-check"]
        try store.save(draft)
        draft.goal = "Edited goal";draft.selected = [];draft.chatContext = ""
        try store.save(draft)
        XCTAssertEqual(store.load(draft.root),draft)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:directory.path).count,1)
    }
}
