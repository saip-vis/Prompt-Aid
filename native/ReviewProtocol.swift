import Foundation

struct Review: Decodable {
    let targetThreadID: String?
    let targetThreadTitle: String?
    let original: String
    let improved: String
    let changes: [String]?
    let questions: [String]?
    let limitations: [String]?
    let evidence: [String]?
    let sources: [SourceEvidence]?
    let projectRoot: String?
    let assumptions: [String]?
    let pending: Bool?
    var isPreparing: Bool { pending == true }

    static func read(_ url: URL) throws -> Review {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
        guard size <= 128_000 else { throw ServiceError.message("Review is too large.") }
        let data = try Data(contentsOf: url)
        guard data.count <= 128_000 else { throw ServiceError.message("Review is too large.") }
        let review = try JSONDecoder().decode(Review.self, from: data)
        guard !review.original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              review.original.count <= 12000, review.improved.count <= 16000,
              review.isPreparing || !review.improved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ServiceError.message("Invalid review text.")
        }
        if let target = review.targetThreadID {
            guard UUID(uuidString:target) != nil else { throw ServiceError.message("Invalid destination chat ID.") }
        }
        guard (review.targetThreadTitle?.count ?? 0) <= 200 else { throw ServiceError.message("Destination title is too long.") }
        return review
    }
    func accepts(_ update: Review) -> Bool {
        isPreparing && !update.isPreparing && update.original == original && update.projectRoot == projectRoot && update.targetThreadID == targetThreadID
    }
}

extension Review {
    var destinationLabel: String {
        guard let id = targetThreadID else { return "Runs in this Codex chat." }
        return "Send to “"+(targetThreadTitle ?? "Codex chat")+"” · "+String(id.prefix(8))
    }
    func result(action: String,prompt: String,destinationReference: String? = nil) throws -> [String:String] {
        guard action == "run" else { return ["action":action] }
        let reference = destinationReference ?? targetThreadID ?? ""
        if let id = try destinationThreadID(reference) { return ["action":"run_in_thread","prompt":prompt,"threadId":id] }
        return ["action":"run","prompt":prompt]
    }
}

// Opt-in, content-free timing. The host can separate review preparation from UI
// startup without recording prompts, file paths, model input or credentials.
@MainActor enum LaunchMetrics {
    static var started = ProcessInfo.processInfo.systemUptime
    static var events: [String:Double] = [:]
    static func record(_ event: String) {
        guard let path = ProcessInfo.processInfo.environment["PROMPT_AID_LAUNCH_METRICS"] else { return }
        events[event] = (ProcessInfo.processInfo.systemUptime - started) * 1000
        guard let data = try? JSONSerialization.data(withJSONObject:events, options:.sortedKeys) else { return }
        try? data.write(to:URL(fileURLWithPath:path), options:.atomic)
        try? FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:path)
    }
}

func destinationThreadID(_ reference: String) throws -> String? {
    let text = reference.trimmingCharacters(in:.whitespacesAndNewlines)
    if text.isEmpty { return nil }
    if let id = UUID(uuidString:text) { return id.uuidString.lowercased() }
    guard text.count <= 2048,let url = URLComponents(string:text),url.user == nil,url.password == nil,url.query == nil,url.fragment == nil else { throw ServiceError.message("Paste a Codex chat link or UUID.") }
    let local = url.scheme == "codex" && ["thread","threads","chat","chats"].contains(url.host ?? "")
    let web = url.scheme == "https" && url.host == "chatgpt.com" && url.path.hasPrefix("/codex/")
    guard local || web,let id = UUID(uuidString:URL(fileURLWithPath:url.path).lastPathComponent) else { throw ServiceError.message("Use a saved Codex chat link with its UUID. Cloud task links are not supported.") }
    return id.uuidString.lowercased()
}
