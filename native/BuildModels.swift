import Foundation

struct BuildConfiguration: Decodable { let roots: [String]; let workerAvailable: Bool
    enum CodingKeys: String, CodingKey { case roots; case workerAvailable = "worker_available" }
}
struct CompletionCheck: Codable {
    let kind: String; let label: String; let argv: [String]; let path: String?; let text: String?
    var timeoutSeconds: Int? = nil
    var rule: String? = nil; var criterionIndices: [Int]? = nil
    enum CodingKeys: String, CodingKey { case kind,label,argv,path,text,rule; case timeoutSeconds = "timeout_seconds", criterionIndices = "criterion_indices" }
}
struct SuggestedCheck: Decodable, Identifiable {
    let id: String; let title: String; let description: String; let evidence: String; let check: CompletionCheck
    var checkExplanation: String {
        if check.kind == "creator_offer" { return "Runs \(check.path ?? "extractor") against frozen offer inputs; validates \(check.rule ?? "output")" }
        return displayCommand(check.argv)
    }
}
struct CheckSuggestions: Decodable {
    let root: String; let suggestions: [SuggestedCheck]; let notices: [String]; let ready: Bool; let readinessMessage: String
    var checkpointAvailable: Bool?
    var environmentMemory: EnvironmentMemory?
    enum CodingKeys: String, CodingKey { case root,suggestions,notices,ready;case checkpointAvailable = "checkpoint_available"; case readinessMessage = "readiness_message", environmentMemory = "environment_memory" }
}

// Display an argv faithfully; custom checks can round-trip quoted/empty arguments.
func displayCommand(_ arguments: [String]) -> String {
    arguments.map { argument in
        if !argument.isEmpty && argument.allSatisfy({ $0.isLetter || $0.isNumber || "-_./:=*".contains($0) }) { return argument }
        return "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }.joined(separator: " ")
}
struct BuildSpecification: Codable {
    let root: String; let goal: String; let constraints: [String]; let checks: [CompletionCheck]
    let maxTurns: Int; let maxSeconds: Int; let approved: Bool
    var acceptanceCriteria: [String]? = nil
    var chatContext: String? = nil
    var baseBuildID: String? = nil;var baseStamp: String? = nil
    var checkpointOnStart: Bool? = nil
    var designResearch: Bool? = nil
    var timedImprovement: Bool? = nil;var allowFeatureAdditions: Bool? = nil;var focus: String? = nil
    enum CodingKeys: String, CodingKey { case root,goal,constraints,checks,approved;case baseBuildID = "base_build_id",baseStamp = "base_stamp";case checkpointOnStart = "checkpoint_on_start"; case designResearch = "design_research"; case maxTurns = "max_turns", maxSeconds = "max_seconds", acceptanceCriteria = "acceptance_criteria", chatContext = "chat_context", timedImprovement = "timed_improvement", allowFeatureAdditions = "allow_feature_additions",focus }
}
struct CheckOutcome: Decodable { let label: String; let passed: Bool; let details: String; var status: String?; var reason: String?
    var cases: [SourceCaseEvidence]?
    var title: String { (status == "blocked" ? "Couldn’t run · " : passed ? "Passed · " : "Failed · ")+label }
}
struct CriterionEvidence: Decodable { let text: String; let status: String; let evidence: String
    var automatedStatus: String?;var automatedEvidence: [LinkedCheckEvidence]?
    enum CodingKeys: String,CodingKey { case text,status,evidence;case automatedStatus = "automated_status", automatedEvidence = "automated_evidence" }
}
struct LinkedCheckEvidence: Decodable { let label: String;let status: String;let casesPassed: Int;let casesTotal: Int
    var display: String {
        let count = casesTotal>0 ? " · \(casesPassed)/\(casesTotal) assertions" : ""
        return "Automated support: \(label) · \(status)\(count)"
    }
    enum CodingKeys: String,CodingKey { case label,status;case casesPassed = "cases_passed", casesTotal = "cases_total" }
}
struct RuntimeEvidence: Decodable { let label: String; let status: String; let reason: String; let details: String? }
struct BuildOutcome: Decodable { let code: String; let title: String; let summary: String }
struct EnvironmentMemory: Decodable { let updatedAt: String; let results: Results
    struct Results: Decodable { let preflight: [RuntimeEvidence]?; let checks: [RuntimeEvidence]? }
    enum CodingKeys: String,CodingKey { case results;case updatedAt = "updated_at" }
}
struct BuildPayload: Decodable {
    let turn: Int; let message: String; let worktree: String?; let checks: [CheckOutcome]
    var startingVersion: StartingVersion?;var parentBuildID: String?
    var stopReason: String?
    var designBrief: DesignBrief?
    var agentRole: String?;var currentImprovement: String?;var remainingSeconds: Double?;var evaluation: AgentEvaluation?;var pauseRequested: Bool?;var guidance: [String]?
    var checkAudit: CheckStrengthAudit?; var verificationPack: VerificationPack?
    var preflight: [RuntimeEvidence]?; var criteria: [CriterionEvidence]?; var workerSummary: String?; var checkStamp: String?
    enum CodingKeys: String,CodingKey { case turn,message,worktree,checks,preflight,criteria;case startingVersion = "starting_version",parentBuildID = "parent_build_id";case stopReason = "stop_reason";case designBrief = "design_brief";case agentRole = "agent_role",currentImprovement = "current_improvement",remainingSeconds = "remaining_seconds",evaluation,pauseRequested = "pause_requested",guidance;case checkAudit = "check_audit", verificationPack = "verification_pack";case workerSummary = "worker_summary", checkStamp = "check_stamp" }
}
struct BuildRecord: Decodable, Identifiable {
    let id: String; let state: String; let spec: BuildSpecification; let payload: BuildPayload; var outcome: BuildOutcome?;var createdAt: String?
    enum CodingKeys: String,CodingKey { case id,state,spec,payload,outcome;case createdAt = "created_at" }
    var running: Bool { ["queued","preparing","preflight","working","checking","correcting","stopping"].contains(state) }
    var limitTitle: String {
        if payload.stopReason == "time_limit" { return "Time limit reached" }
        if payload.stopReason == "cycle_limit" { return "Cycle limit reached" }
        if payload.message.lowercased().contains("time budget") { return "Time limit reached" }
        return payload.message.lowercased().contains("turn budget") || payload.turn >= spec.maxTurns && (payload.remainingSeconds ?? 0)>0 ? "Cycle limit reached" : "Time limit reached"
    }
    var sessionStatus: String {
        switch state {
        case "failed": return payload.turn == 0 ? "Failed before coding started" : "Failed · not running"
        case "blocked_setup": return "Blocked by setup · not running"
        case "stopped": return "Stopped"
        case "budget_exhausted": return limitTitle+" · not running"
        case "needs_input": return payload.pauseRequested == true ? "Paused" : "Waiting for your input"
        case "needs_review": return "Finished · ready for your review"
        case "verified": return "Review complete"
        case "queued","preparing": return "Preparing your project"
        case "preflight": return "Checking project setup"
        case "stopping": return "Stopping…"
        default:
            if payload.agentRole == "ideator" { return "Ideator · researching a design direction" }
            if payload.agentRole == "evaluator" { return "Evaluator · reviewing the result" }
            return state == "checking" ? "Running checks" : "Builder · improving your project"
        }
    }
    var resultsTitle: String {
        if state == "budget_exhausted" { return limitTitle }
        if state == "failed" { return sessionStatus }
        switch outcome?.code {
        case "verified": return "Review complete"
        case "blocked_setup": return "Checks couldn’t run"
        case "stopped": return "Run stopped"
        case "working": return "Working on your change"
        default: return !payload.checks.isEmpty && payload.checks.allSatisfy(\.passed) ? "Ready for your review" : "This run needs attention"
        }
    }
    var resultsMessage: String {
        if state == "budget_exhausted" { return (limitTitle == "Cycle limit reached" ? "Stopped after \(payload.turn) of \(spec.maxTurns) cycles." : "Stopped at the \(spec.maxSeconds/60)-minute time limit.")+" Your changes are saved. Review the result before applying it." }
        if state == "verified",outcome?.code != "verified" { return "Files changed after review. Run the checks again before confirming them." }
        if outcome?.code == "verified" { return "Checks passed and you confirmed the requested behavior. Changes are ready to inspect." }
        if outcome?.code == "blocked_setup" { return "Your work is saved. Fix the setup, then run the checks again." }
        if outcome?.code == "stopped" { return "The run was stopped. Any completed changes are still saved." }
        if outcome?.code == "working" { return payload.message }
        if state == "failed" { return payload.turn == 0 ? "No coding agent ran. Fix the issue above, then choose Edit & retry." : "Execution has stopped. Review the retained work and error details." }
        return !payload.checks.isEmpty && payload.checks.allSatisfy(\.passed) ? "The checks passed. Confirm the requested behavior below." : "Some checks need attention. Review the results below."
    }
    var historyLabel: String {
        let parser = ISO8601DateFormatter();parser.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        let date = createdAt.flatMap { parser.date(from:$0) }
        let time = date?.formatted(date:.abbreviated,time:.shortened) ?? String(id.prefix(6))
        let status = state == "failed" ? "Couldn’t finish" : outcome?.title ?? state.replacingOccurrences(of:"_",with:" ")
        return time+" · "+status
    }
}
struct BuildList: Decodable { let builds: [BuildRecord] }
struct BuildEvent: Decodable, Identifiable {
    let seq: Int; let kind: String; let payload: EventPayload
    var id: Int { seq }
    struct EventPayload: Decodable { let summary: String?; let text: String?; let command: String?; let message: String?; let label: String?; let status: String?; let details: String? }
    var summary: String { payload.text ?? payload.summary ?? payload.command ?? payload.message ?? payload.label ?? kind.replacingOccurrences(of:"_",with:" ") }
}
struct BuildEvents: Decodable { let events: [BuildEvent] }
struct BuildDiff: Decodable { let diff: String }

// Split a user-approved executable/arguments without shell expansion.
func commandArguments(_ command: String) throws -> [String] {
    var result: [String] = [], token = "", quote: Character?, escaped = false, started = false
    for c in command {
        if escaped { token.append(c); escaped = false; started = true; continue }
        if c == "\\" && quote != "'" { escaped = true; started = true; continue }
        if let q = quote { if c == q { quote = nil } else { token.append(c) }; continue }
        if c == "\"" || c == "'" { quote = c; started = true }
        else if c.isWhitespace { if started { result.append(token); token = ""; started = false } }
        else { token.append(c); started = true }
    }
    guard quote == nil && !escaped else { throw ServiceError.message("Close the quotes in the completion command.") }
    if started { result.append(token) }
    guard !result.isEmpty else { throw ServiceError.message("Enter a completion command.") }
    return result
}


struct CheckStrengthAudit: Decodable {
    let status: String;let summary: String;let faultsCaught: Int;let faultsTotal: Int;let controlsAccepted: Int;let controlsTotal: Int;let tests: [AuditExample];var limitations: String?
    struct AuditExample: Decodable { let name: String;let passed: Bool }
    enum CodingKeys: String,CodingKey { case status,summary,tests,limitations;case faultsCaught = "faults_caught", faultsTotal = "faults_total", controlsAccepted = "controls_accepted", controlsTotal = "controls_total" }
}
struct VerificationPack: Decodable {
    let synthetic: Bool;let caseCount: Int;var memoryIDs: [String]?
    enum CodingKeys: String,CodingKey { case synthetic;case caseCount = "case_count", memoryIDs = "memory_ids" }
}
struct RegressionExpectation: Decodable {
    let budget: Double?;let currency: String?;let deadline: String?;let deliverables: [String];let needsReview: Bool
    enum CodingKeys: String,CodingKey { case budget,currency,deadline,deliverables;case needsReview = "needs_review" }
    var summary: String {
        let amount = budget.map { String(format:"%g",$0) } ?? "Unknown budget"
        return amount+" · "+(currency ?? "Unknown currency")+" · "+(deadline ?? "Unknown deadline")
    }
}
struct RegressionCase: Decodable,Identifiable { let id: String;let body: String;let reason: String;let expected: RegressionExpectation }
struct RegressionList: Decodable { let cases: [RegressionCase] }

struct ChatContextImport: Decodable {
    let title: String;let context: String;let partial: Bool;let warnings: [String];let root: String
}

struct AgentEvaluation: Decodable {
    let decision: String;let summary: String;let nextPrompt: String;let evidence: [Observation]
    struct Observation: Decodable { let path: String;let observation: String }
    enum CodingKeys: String,CodingKey { case decision,summary,evidence;case nextPrompt = "next_prompt" }
}
struct ProjectCreated: Decodable { let root: String;let roots: [String] }
struct ChatProject: Decodable { let title: String;let root: String;let ready: Bool;let notice: String }

struct DesignBrief: Decodable {
    let status: String;let direction: String;let rationale: String;let priorities: [String];let skills: [String];let sources: [DesignReference];let limitations: String
    var researchObserved: Bool?
    enum CodingKeys: String,CodingKey { case status,direction,rationale,priorities,skills,sources,limitations;case researchObserved = "research_observed" }
}
struct DesignReference: Decodable { let title: String;let url: String;let takeaway: String }

struct StartingVersion: Decodable {
    let id: String;let createdAt: String;let goal: String;let stamp: String;let state: String;let path: String
    enum CodingKeys: String,CodingKey { case id,goal,stamp,state,path;case createdAt = "created_at" }
    var label: String {
        let formatter = ISO8601DateFormatter();formatter.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        return formatter.date(from:createdAt)?.formatted(date:.abbreviated,time:.shortened) ?? String(id.prefix(8))
    }
}
struct ProjectVersions: Decodable { let latest: StartingVersion?;let unavailable: Bool;let notice: String }
