import XCTest
@testable import PromptAidCore
final class BuildModelsTests: XCTestCase {
    func testCommandParsingDoesNotExpandShellSyntax() throws {
        XCTAssertEqual(try commandArguments("python3 -m unittest -v"),["python3","-m","unittest","-v"])
        XCTAssertEqual(try commandArguments("node 'script with spaces.js' \"literal $HOME\""),["node","script with spaces.js","literal $HOME"])
        XCTAssertEqual(try commandArguments("echo a && echo b"),["echo","a","&&","echo","b"])
        XCTAssertThrowsError(try commandArguments("node 'unfinished"))
        XCTAssertThrowsError(try commandArguments(" "))
    }
    func testSuggestedChecksAndQuotedCommandsPreserveApprovedArguments() throws {
        let arguments = ["python3", "space name.py", "literal'quote", "", "$HOME"]
        XCTAssertEqual(try commandArguments(displayCommand(arguments)), arguments)
        let payload = #"{"root":"/project","ready":true,"readiness_message":"Ready","notices":[],"suggestions":[{"id":"python","title":"Python tests","description":"Run tests","evidence":"tests/","check":{"kind":"command","label":"Python tests","argv":["python3","-m","pytest"],"timeout_seconds":120}}]}"#
        let value = try JSONDecoder().decode(CheckSuggestions.self, from: Data(payload.utf8))
        XCTAssertEqual(value.suggestions.first?.check.timeoutSeconds,120)
        let encoded = try JSONEncoder().encode(value.suggestions[0].check)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with:encoded) as? [String:Any])
        XCTAssertEqual(object["timeout_seconds"] as? Int,120)
    }
    func testOutcomeEvidenceSupportsLegacyHistoryAndExplicitManualCriteria() throws {
        let payload = #"{"id":"job","state":"needs_review","spec":{"root":"/project","goal":"Copy text","constraints":[],"checks":[],"max_turns":1,"max_seconds":180,"approved":true},"payload":{"turn":1,"message":"Review behavior","worktree":"/worktree","checks":[{"label":"Python","passed":false,"status":"blocked","reason":"Runtime missing","details":"Python blocked"}],"criteria":[{"text":"Copies exact saved text","status":"pending","evidence":"Not observed"}]},"outcome":{"code":"blocked_setup","title":"Blocked by setup","summary":"Checks could not run"}}"#
        let record = try JSONDecoder().decode(BuildRecord.self,from:Data(payload.utf8))
        XCTAssertEqual(record.outcome?.code,"blocked_setup")
        XCTAssertEqual(record.payload.checks[0].title,"Couldn’t run · Python")
        XCTAssertEqual(record.payload.criteria?[0].status,"pending")
        XCTAssertNil(record.spec.acceptanceCriteria)
    }
    func testProtectedLinksAndRecordedSourceEvidenceDecodeWithoutInventedValues() throws {
        let checkJSON = #"{"kind":"creator_offer","label":"Budget","argv":[],"path":"extract_offers.py","rule":"budget","criterion_indices":[0]}"#
        let check = try JSONDecoder().decode(CompletionCheck.self,from:Data(checkJSON.utf8))
        XCTAssertEqual(check.rule,"budget");XCTAssertEqual(check.criterionIndices,[0])
        let json = #"{"case_id":"missing-budget","passed":false,"reason":"Unsupported amount","expected":{"budget":null},"actual":{"budget":2500},"source":"Please share your rate."}"#
        let evidence = try JSONDecoder().decode(SourceCaseEvidence.self,from:Data(json.utf8))
        XCTAssertEqual(evidence.expected?.display,"budget: unknown")
        XCTAssertEqual(evidence.actual?.display,"budget: 2500")
        XCTAssertFalse(evidence.passed)
    }

    func testAuditAndRegressionMemoryDecodeUnknownsWithoutDefaultingLabels() throws {
        let json = #"{"id":"memory-one","body":"Please share rates","reason":"Keep unknowns","expected":{"budget":null,"currency":null,"deadline":null,"deliverables":[],"needs_review":true}}"#
        let saved = try JSONDecoder().decode(RegressionCase.self,from:Data(json.utf8))
        XCTAssertNil(saved.expected.budget);XCTAssertTrue(saved.expected.needsReview)
        let report = #"{"status":"needs_attention","summary":"Valid controls rejected","faults_caught":10,"faults_total":10,"controls_accepted":0,"controls_total":1,"tests":[{"name":"Valid control","passed":false}]}"#
        let audit = try JSONDecoder().decode(CheckStrengthAudit.self,from:Data(report.utf8))
        XCTAssertEqual(audit.status,"needs_attention");XCTAssertEqual(audit.controlsAccepted,0)
        XCTAssertFalse(audit.tests[0].passed)
    }

    func testImportedContextIsOptionalAndEditableInSavedSpecification() throws {
        let json = #"{"root":"/project","goal":"Improve search","constraints":[],"checks":[],"max_turns":1,"max_seconds":60,"approved":true,"chat_context":"User: preserve existing buttons"}"#
        let spec = try JSONDecoder().decode(BuildSpecification.self,from:Data(json.utf8))
        XCTAssertEqual(spec.chatContext,"User: preserve existing buttons")
        let encoded = try JSONEncoder().encode(spec)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with:encoded) as? [String:Any])
        XCTAssertEqual(object["chat_context"] as? String,spec.chatContext)
    }

    func testTimedAgentStatusAndExplicitSessionOptionsDecode() throws {
        let json = #"{"turn":2,"message":"Checking work","worktree":"/result","checks":[],"agent_role":"evaluator","remaining_seconds":83.5,"pause_requested":true,"evaluation":{"decision":"improve","summary":"Fix navigation labels","next_prompt":"Label the menu button","evidence":[{"path":"index.html","observation":"Menu control has no label"}]}}"#
        let payload = try JSONDecoder().decode(BuildPayload.self,from:Data(json.utf8))
        XCTAssertEqual(payload.agentRole,"evaluator");XCTAssertEqual(payload.remainingSeconds,83.5)
        XCTAssertEqual(payload.evaluation?.evidence.first?.path,"index.html");XCTAssertEqual(payload.pauseRequested,true)
        let spec = BuildSpecification(root:"/project",goal:"Polish frontend",constraints:[],checks:[],maxTurns:6,maxSeconds:600,approved:true,timedImprovement:true,allowFeatureAdditions:false,focus:"ui")
        let value = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(spec)) as? [String:Any])
        XCTAssertEqual(value["timed_improvement"] as? Bool,true);XCTAssertEqual(value["allow_feature_additions"] as? Bool,false)
    }
    func testAutomaticDesignBriefAndSourceLinksDecode() throws {
        let json = #"{"turn":0,"message":"Researching","worktree":"/result","checks":[],"agent_role":"ideator","design_brief":{"status":"ready","direction":"Quiet editorial layout","rationale":"Clear hierarchy","priorities":["Visible focus"],"skills":["unslop"],"sources":[{"title":"WCAG","url":"https://www.w3.org/WAI/","takeaway":"Keep focus visible"}],"limitations":"Not visually tested","research_observed":true}}"#
        let payload = try JSONDecoder().decode(BuildPayload.self,from:Data(json.utf8))
        XCTAssertEqual(payload.agentRole,"ideator");XCTAssertEqual(payload.designBrief?.sources.first?.title,"WCAG")
        XCTAssertEqual(payload.designBrief?.researchObserved,true)
    }

    func testCheckpointReadinessKeepsStartAvailableForUnsavedWork() throws {
        let json = #"{"root":"/project","suggestions":[],"notices":[],"ready":false,"checkpoint_available":true,"readiness_message":"Save a local checkpoint and start"}"#
        let result = try JSONDecoder().decode(CheckSuggestions.self,from:Data(json.utf8))
        XCTAssertFalse(result.ready);XCTAssertEqual(result.checkpointAvailable,true)
        let spec = BuildSpecification(root:"/project",goal:"Polish",constraints:[],checks:[],maxTurns:1,maxSeconds:60,approved:true,checkpointOnStart:true,timedImprovement:true)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(spec)) as? [String:Any])
        XCTAssertEqual(object["checkpoint_on_start"] as? Bool,true)
    }

    func testFailedBeforeCodingIsUnambiguouslyNotRunning() throws {
        let json = #"{"id":"failed","state":"failed","spec":{"root":"/project","goal":"Improve","constraints":[],"checks":[],"max_turns":6,"max_seconds":1200,"approved":true},"payload":{"turn":0,"message":"Choose the actual project","worktree":null,"checks":[],"remaining_seconds":1199}}"#
        let record = try JSONDecoder().decode(BuildRecord.self,from:Data(json.utf8))
        XCTAssertFalse(record.running);XCTAssertEqual(record.sessionStatus,"Failed before coding started")
        XCTAssertEqual(record.resultsTitle,"Failed before coding started");XCTAssertTrue(record.resultsMessage.contains("No coding agent ran"))
    }

    func testTimeAndCycleLimitsHaveSpecificSavedWorkMessages() throws {
        let json = #"{"id":"limit","state":"budget_exhausted","spec":{"root":"/project","goal":"Improve","constraints":[],"checks":[],"max_turns":6,"max_seconds":1200,"approved":true},"payload":{"turn":6,"message":"Turn budget reached.","worktree":"/result","checks":[],"remaining_seconds":526}}"#
        let cycle = try JSONDecoder().decode(BuildRecord.self,from:Data(json.utf8))
        XCTAssertEqual(cycle.resultsTitle,"Cycle limit reached");XCTAssertTrue(cycle.resultsMessage.contains("6 of 6 cycles"))
        XCTAssertFalse(cycle.resultsTitle.contains("attention"));XCTAssertTrue(cycle.resultsMessage.contains("changes are saved"))
        let timed = json.replacingOccurrences(of:"Turn budget reached.",with:"Time budget exhausted.")
        let clock = try JSONDecoder().decode(BuildRecord.self,from:Data(timed.utf8))
        XCTAssertEqual(clock.resultsTitle,"Time limit reached");XCTAssertTrue(clock.resultsMessage.contains("20-minute time limit"))
    }

    func testStartingVersionMetadataAndFingerprintRoundTrip() throws {
        let json = #"{"latest":{"id":"parent","created_at":"2026-11-29T02:03:35.485151+00:00","goal":"Keep earlier UI improvements","stamp":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","state":"budget_exhausted","path":"/saved/result"},"unavailable":false,"notice":""}"#
        let versions = try JSONDecoder().decode(ProjectVersions.self,from:Data(json.utf8))
        XCTAssertEqual(versions.latest?.id,"parent");XCTAssertFalse(versions.unavailable)
        let spec = BuildSpecification(root:"/project",goal:"Continue",constraints:[],checks:[],maxTurns:6,maxSeconds:600,approved:true,baseBuildID:versions.latest?.id,baseStamp:versions.latest?.stamp,timedImprovement:true)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(spec)) as? [String:Any])
        XCTAssertEqual(object["base_build_id"] as? String,"parent");XCTAssertEqual(object["base_stamp"] as? String,versions.latest?.stamp)
    }

}
