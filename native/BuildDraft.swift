import Foundation
import CryptoKit

// Drafts contain user text, never approval, authentication, or verification state.
struct BuildDraft: Codable, Equatable {
    var root = ""
    var goal = ""
    var constraints = ""
    var criteria = ""
    var chatReference = ""
    var chatContext = ""
    var referenceOnly = false
    var timed = false
    var focus = "ui"
    var research = true
    var features = false
    var minutes = 10
    var turns = 3
    var latest = true
    var suggested = true
    var selected: Set<String> = []
    var checkKind = "command"
    var command = ""
    var filePath = ""
    var requiredText = ""
}

struct BuildDraftStore {
    let directory: URL
    init(directory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/prompt-aid/drafts",isDirectory:true)) { self.directory = directory }
    private func location(_ root: String) -> URL {
        let digest = SHA256.hash(data:Data(root.utf8)).map { String(format:"%02x",$0) }.joined()
        return directory.appendingPathComponent(digest+".json")
    }
    func save(_ draft: BuildDraft) throws {
        guard !draft.root.isEmpty else { return }
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try JSONEncoder().encode(draft).write(to:location(draft.root),options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:location(draft.root).path)
    }
    func load(_ root: String) -> BuildDraft? {
        guard let data = try? Data(contentsOf:location(root)),let draft = try? JSONDecoder().decode(BuildDraft.self,from:data),draft.root == root else { return nil }
        return draft
    }
}
