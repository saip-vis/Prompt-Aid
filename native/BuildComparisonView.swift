import SwiftUI

struct SourceCasesView: View {
    let cases: [SourceCaseEvidence]
    var body: some View {
        DisclosureGroup("Source assertions · \(cases.filter(\.passed).count)/\(cases.count) passed") {
            ForEach(cases) { item in
                VStack(alignment:.leading,spacing:4) {
                    Text((item.passed ? "Passed · " : "Failed · ")+item.caseID).font(.caption).fontWeight(.medium)
                    Text("Expected: "+(item.expected?.display ?? "unknown")).font(.caption)
                    Text("Actual: "+(item.actual?.display ?? "unknown")).font(.caption)
                    if let source = item.source { Text(source).font(.caption).foregroundStyle(.secondary) }
                }.textSelection(.enabled).padding(.vertical,4)
            }
        }
    }
}

@MainActor struct BuildComparisonView: View {
    @ObservedObject var session: BuildSession
    @State private var showBefore = false
    @State private var selectedCheck = ""
    @State private var selectedExample = ""
    var body: some View {
        if let comparison = session.comparison,let after = comparison.result,let before = comparison.baseline {
            VStack(alignment:.leading,spacing:16) {
                Text("Before & after").font(.headline)
                Text(comparison.mode == "cross_run" ? "Comparing saved runs. Starting conditions may differ." : "Saved results. Switching views won’t run the AI again.")
                    .font(.subheadline).foregroundStyle(.secondary)
                VStack(spacing:12) {
                    ComparisonScore(label:"Before",entry:before,highlight:false)
                    ComparisonScore(label:"After",entry:after,highlight:true)
                }
                Picker("View result",selection:$showBefore) {
                    Text("Before").tag(true)
                    Text("After").tag(false)
                }.pickerStyle(.segmented).controlSize(.large).accessibilityLabel("Before or After")
                let entry = showBefore ? before : after
                let check = entry.checks.first { $0.label == selectedCheck } ?? entry.checks.first
                if let check {
                    Picker("Check",selection:Binding(get:{ check.label },set:{ selectedCheck = $0;selectedExample = "" })) {
                        ForEach(Array(entry.checks.enumerated()),id:\.offset) { _,item in Text(item.label).tag(item.label) }
                    }
                    if let cases = check.cases,!cases.isEmpty {
                        let preferred = comparison.changedExample(checkLabel:check.label)
                        let example = cases.first { $0.caseID == selectedExample } ?? cases.first { $0.caseID == preferred } ?? cases[0]
                        Picker("Example",selection:Binding(get:{ example.caseID },set:{ selectedExample = $0 })) {
                            ForEach(cases) { item in Text(item.caseID.replacingOccurrences(of:"-",with:" ").capitalized).tag(item.caseID) }
                        }
                        ComparisonExampleView(example:example,before:showBefore,source:source(check.label,example.caseID))
                    } else {
                        Text(check.title).font(.subheadline)
                    }
                }
                if session.job?.spec.checks.contains(where:{ $0.kind == "creator_offer" }) == true {
                    Text("Results cover this run’s frozen examples, including any saved project corrections. They do not cover every possible input.").font(.caption).foregroundStyle(.secondary)
                }
            }.modifier(ResultCard())
            .onChange(of:session.job?.id) { _ in showBefore = false;selectedCheck = "";selectedExample = "" }
        }
    }
    func source(_ label: String,_ id: String) -> String? {
        guard session.comparisonBaselineID.isEmpty else { return nil }
        return session.job?.payload.checks.first { $0.label == label }?.cases?.first { $0.caseID == id }?.source
    }
}

struct ComparisonScore: View {
    let label: String;let entry: RecordedAttempt;let highlight: Bool
    var total: Int { entry.casesTotal>0 ? entry.casesTotal : entry.checksTotal }
    var passed: Int { entry.casesTotal>0 ? entry.casesPassed : entry.checksPassed }
    var body: some View {
        VStack(alignment:.leading,spacing:4) {
            HStack { Text(label).font(.subheadline);Spacer();Text("\(passed) of \(total) passed").font(.subheadline).monospacedDigit() }
            ProgressView(value:Double(passed),total:Double(max(1,total))).tint(highlight ? Color.green : Color.secondary)
        }
    }
}

struct ComparisonExampleView: View {
    let example: SourceCaseEvidence;let before: Bool;let source: String?
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Label(example.passed ? "Passed" : "Needs a fix",systemImage:example.passed ? "checkmark.circle" : "exclamationmark.circle")
                    .foregroundStyle(example.passed ? Color.green : Color.red)
                Spacer()
                Text(before ? "Before the change" : "After the change").foregroundStyle(.secondary)
            }.font(.subheadline)
            if let source { Text(source).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled) }
            HStack(alignment:.top,spacing:16) {
                value("Expected",example.expected?.display ?? "unknown")
                value(before ? "Before" : "After",example.actual?.display ?? "unknown")
            }
        }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color.primary.opacity(0.035),in:RoundedRectangle(cornerRadius:8))
    }
    func value(_ title: String,_ text: String) -> some View {
        VStack(alignment:.leading,spacing:4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(text).font(.body).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}

@MainActor struct ComparisonDetailsView: View {
    @ObservedObject var session: BuildSession
    var body: some View {
        DisclosureGroup("Comparison, usage & saved attempts") {
            VStack(alignment:.leading,spacing:12) {
                Picker("Compare with",selection:$session.comparisonBaselineID) {
                    Text("This run’s starting code").tag("")
                    ForEach(session.history.filter { $0.spec.root == session.job?.spec.root && $0.id != session.job?.id }) { record in Text(record.historyLabel).tag(record.id) }
                }
                if let comparison = session.comparison {
                    ForEach(Array(comparison.notes.enumerated()),id:\.offset) { _,note in Text(note).font(.caption).foregroundStyle(.secondary) }
                    if !comparison.replay.isEmpty {
                        let index = min(session.replayIndex,comparison.replay.count-1)
                        let entry = comparison.replay[index]
                        Picker("Saved attempt",selection:$session.replayIndex) {
                            ForEach(Array(comparison.replay.enumerated()),id:\.offset) { index,item in Text(item.label).tag(index) }
                        }
                        metrics(entry)
                        if let output = entry.output { DisclosureGroup("Output preview · first 3 records") { Text(output).font(.system(.caption,design:.monospaced)).textSelection(.enabled) } }
                        ForEach(Array(entry.checks.enumerated()),id:\.offset) { _,check in
                            Text(check.title).font(.caption)
                            if let cases = check.cases,!cases.isEmpty { SourceCasesView(cases:cases) }
                        }
                    }
                }
                Button("Refresh saved results") { Task { await session.loadComparison() } }
            }.padding(.top,8)
        }.onChange(of:session.comparisonBaselineID) { _ in Task { await session.loadComparison() } }
    }
    func metrics(_ entry: RecordedAttempt) -> some View {
        VStack(alignment:.leading,spacing:4) {
            Text("\(entry.checksPassed)/\(entry.checksTotal) checks · \(entry.casesPassed)/\(entry.casesTotal) source assertions").font(.caption)
            if let duration = entry.elapsedMS { Text(String(format:"Recorded phase: %.2f s",duration/1000)).font(.caption) }
            if let worker = entry.workerMS { Text(String(format:"Coding worker: %.2f s",worker/1000)).font(.caption) }
            Text("Reported input/output tokens: \(entry.usage["input_tokens"] ?? 0) / \(entry.usage["output_tokens"] ?? 0)").font(.caption)
            if let cached = entry.usage["cached_input_tokens"] { Text("Reported cached input tokens: \(cached)").font(.caption) }
        }
    }
}
