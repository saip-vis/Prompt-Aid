import SwiftUI

struct ResultCard: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(16).frame(maxWidth:.infinity,alignment:.leading)
            .background(PromptAidTheme.surface,in:RoundedRectangle(cornerRadius:12))
            .overlay(RoundedRectangle(cornerRadius:12).stroke(PromptAidTheme.border,lineWidth:1))
    }
}

@MainActor struct BuildResultsView: View {
    @ObservedObject var session: BuildSession
    @State private var pizzaReplay = false
    private let replayID = "example:pizza-ranked"
    var pastRuns: [BuildRecord] {
        let saved = session.history.filter { $0.spec.root == session.root && $0.id != session.job?.id }
        if let current = session.job { return [current]+saved }
        return saved
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("Results").font(.title2).fontWeight(.medium)
                Spacer()
                Group {
                    Picker("Past runs",selection:Binding(get:{ pizzaReplay ? replayID : (session.job?.id ?? "") },set:{ id in
                        if id == replayID { pizzaReplay = true; return }
                        if let record = pastRuns.first(where:{ $0.id == id }) { session.select(record) }
                    })) {
                        Text("Choose a run").tag("")
                        Text("Pizza shop · Ranked voting demo").tag(replayID)
                        ForEach(pastRuns) { record in Text(record.historyLabel).tag(record.id) }
                    }.frame(maxWidth:260).disabled(session.active || session.busy)
                }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment:.leading,spacing:20) {
                        if let job = session.job {
                            ResultVersionInfo(job:job)
                            if job.spec.timedImprovement == true { ImprovementProgress(session:session,job:job) }
                            ResultSummaryView(session:session,job:job)
                            if !session.active {
                                if !job.spec.checks.isEmpty { BuildComparisonView(session:session) }
                                if job.spec.checks.contains(where:{ $0.kind == "creator_offer" }) {
                                    CheckLearningView(session:session,job:job).id(job.id)
                                }
                            }
                            if job.state == "needs_input",job.payload.pauseRequested != true,job.payload.turn < job.spec.maxTurns {
                                VStack(alignment:.leading,spacing:8) {
                                    Text("A quick question").font(.headline)
                                    Text(session.status).font(.body)
                                    TextField("Your answer",text:$session.answer)
                                    Button("Approve answer & continue") { session.resume() }.disabled(session.busy || session.answer.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                                }.modifier(ResultCard())
                            }
                            if let criteria = job.payload.criteria,!criteria.isEmpty {
                                VStack(alignment:.leading,spacing:12) {
                                    HStack { Text("Your review").font(.headline);Spacer();Text("\(criteria.filter { $0.status == "confirmed" }.count) of \(criteria.count) reviewed").font(.caption).foregroundStyle(.secondary) }
                                    Text("Confirm what you personally checked. Passing tests is only part of the picture.").font(.subheadline).foregroundStyle(.secondary)
                                    ForEach(Array(criteria.enumerated()),id:\.offset) { index,criterion in
                                        CriterionEvidenceRow(session:session,job:job,index:index,criterion:criterion)
                                    }
                                }.id("review")
                            }
                            DisclosureGroup("Technical details") { ResultTechnicalDetails(session:session,job:job) }
                                .font(.subheadline).padding(.top,4)
                            if !session.active {
                                HStack {
                                    Button("New session") { session.newBuild();proxy.scrollTo("top",anchor:.top) }
                                    Button("Run checks again") { session.recheck() }.disabled(job.spec.checks.isEmpty).help("Reruns the approved checks for up to three minutes. No coding worker or new AI request.")
                                }.disabled(session.busy)
                            }
                        } else {
                            VStack(alignment:.leading,spacing:12) {
                                Image(systemName:"doc.text.magnifyingglass").font(.system(size:28)).foregroundStyle(.secondary)
                                Text("Your results will appear here").font(.title3).fontWeight(.medium)
                                Text(session.status.isEmpty ? "Describe a change on the left, choose your checks, and start building." : session.status).font(.body).foregroundStyle(.secondary).textSelection(.enabled)
                                Button("Open pizza shop ranked voting demo") { pizzaReplay = true }
                                    .disabled(session.active || session.busy)
                                if !pastRuns.isEmpty { Text("You can also open a saved run above.").font(.caption).foregroundStyle(.secondary) }
                            }.modifier(ResultCard())
                        }
                    }.padding(8).frame(maxWidth:.infinity,alignment:.leading).id("top")
                }.onChange(of:session.job?.id) { _ in proxy.scrollTo("top",anchor:.top) }
            }
        }.padding(.leading,8).frame(minWidth:350)
        .sheet(isPresented:$pizzaReplay) {
            CouncilView(session:session,client:nil,original:"",savedReplay:true)
        }
        .onAppear {
            if CommandLine.arguments.contains("--pizza-replay") { pizzaReplay = true }
        }
    }
}

@MainActor struct ResultSummaryView: View {
    @ObservedObject var session: BuildSession
    let job: BuildRecord
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(alignment:.top,spacing:10) {
                Image(systemName:job.outcome?.code == "verified" ? "checkmark.circle" : "circle.dotted")
                    .font(.system(size:22)).foregroundStyle(job.outcome?.code == "verified" ? Color.green : PromptAidTheme.purple)
                Text(job.resultsTitle).font(.system(size:22,weight:.medium)).fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:0)
                if session.active { ProgressView().controlSize(.small) }
            }
            Text(job.resultsMessage).font(.body).foregroundStyle(.secondary).textSelection(.enabled)
            if session.status != job.payload.message {
                Text(session.status).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if !session.active && !job.payload.checks.isEmpty {
                HStack(spacing:24) {
                    ResultFigure(value:"\(job.payload.checks.filter(\.passed).count)/\(job.payload.checks.count)",label:"Checks passed")
                    ResultFigure(value:String(job.payload.turn),label:job.payload.turn == 1 ? "Attempt" : "Attempts")
                    if let duration = session.comparison?.result?.workerMS,duration>0 {
                        ResultFigure(value:String(format:"%.0f s",duration/1000),label:"Coding time")
                    }
                }.padding(.top,4)
            }
        }.modifier(ResultCard())
    }
}

struct ResultFigure: View {
    let value: String;let label: String
    var body: some View {
        VStack(alignment:.leading,spacing:4) {
            Text(value).font(.system(size:24,weight:.medium)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

@MainActor struct CriterionEvidenceRow: View {
    @ObservedObject var session: BuildSession
    let job: BuildRecord;let index: Int;let criterion: CriterionEvidence
    var canConfirm: Bool { job.state == "needs_review" && job.payload.checkStamp != nil && criterion.status != "confirmed" && !job.payload.checks.isEmpty && job.payload.checks.allSatisfy(\.passed) }
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(alignment:.top,spacing:8) {
                Image(systemName:criterion.status == "confirmed" ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(criterion.status == "confirmed" ? Color.green : PromptAidTheme.purple)
                Text(criterion.text).font(.body).textSelection(.enabled)
            }
            if let checks = criterion.automatedEvidence,!checks.isEmpty {
                Text(criterion.automatedStatus == "passed" ? "Supporting tests passed" : "Supporting tests need review").font(.caption).foregroundStyle(.secondary)
            }
            if criterion.status == "confirmed" {
                Text("Reviewed by you").font(.caption).foregroundStyle(.green)
                Text(criterion.evidence).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            } else if canConfirm {
                DisclosureGroup("Review this item") {
                    VStack(alignment:.leading,spacing:8) {
                        TextField("What did you test or observe?",text:Binding(get:{ session.verificationNotes[index] ?? "" },set:{ session.verificationNotes[index] = $0 }))
                        Button("Confirm this item") { session.confirm(index) }.disabled(session.busy || (session.verificationNotes[index] ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    }.padding(.top,8)
                }.font(.subheadline)
            } else {
                Text(job.spec.checks.isEmpty ? "No automated checks were selected. Inspect the result files yourself; this item remains unverified." : job.state == "budget_exhausted" || job.state == "stopped" ? "This session ended before final verification. Run the checks again to review this item." : "Available after the checks pass.").font(.caption).foregroundStyle(.secondary)
            }
        }.modifier(ResultCard())
    }
}

@MainActor struct ResultTechnicalDetails: View {
    @ObservedObject var session: BuildSession
    let job: BuildRecord
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text("Attempt \(job.payload.turn) of \(job.spec.maxTurns)").font(.caption)
            Text(job.payload.message).font(.caption).textSelection(.enabled)
            if let path = job.payload.worktree { Text(path).font(.system(.caption,design:.monospaced)).textSelection(.enabled) }
            if let preflight = job.payload.preflight,!preflight.isEmpty {
                DisclosureGroup("Environment checks") {
                    ForEach(Array(preflight.enumerated()),id:\.offset) { _,item in
                        Text(item.label+" · "+item.status).font(.caption)
                        if !item.reason.isEmpty { Text(item.reason).font(.caption) }
                        if let details = item.details { Text(details).font(.system(.caption,design:.monospaced)).textSelection(.enabled) }
                    }
                }
            }
            DisclosureGroup("All check results") {
                ForEach(Array(job.payload.checks.enumerated()),id:\.offset) { _,check in
                    Text(check.title).font(.subheadline)
                    Text(check.details).font(.system(.caption,design:.monospaced)).textSelection(.enabled)
                    if let cases = check.cases,!cases.isEmpty { SourceCasesView(cases:cases) }
                }
            }
            ComparisonDetailsView(session:session)
            if let summary = job.payload.workerSummary { DisclosureGroup("AI report · not independent proof") { Text(summary).font(.caption).textSelection(.enabled) } }
            if !session.events.isEmpty {
                DisclosureGroup("Activity log") {
                    ForEach(session.events) { event in Text(event.summary).font(.system(.caption,design:.monospaced)).textSelection(.enabled).padding(.vertical,4) }
                }
            }
            if !session.diff.isEmpty { DisclosureGroup("Code changes") { Text(session.diff).font(.system(.caption,design:.monospaced)).textSelection(.enabled) } }
        }.padding(.top,12)
    }
}
