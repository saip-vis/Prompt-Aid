import SwiftUI

@MainActor struct CheckLearningView: View {
    @ObservedObject var session: BuildSession
    let job: BuildRecord
    @State private var cases: [RegressionCase] = []
    @State private var status = ""
    @State private var busy = false
    @State private var showCorrection = false
    @State private var retiring: RegressionCase?
    var audit: CheckStrengthAudit? { job.payload.checkAudit }
    var auditScore: String {
        guard let audit else { return "Not measured for this run yet." }
        return "\(audit.faultsCaught)/\(audit.faultsTotal) known mistakes caught · \(audit.controlsAccepted)/\(audit.controlsTotal) valid controls accepted"
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Make your checks better").font(.headline)
            DisclosureGroup("Check strength") {
                VStack(alignment:.leading,spacing:8) {
                    Text(auditScore).font(.subheadline)
                    if let audit {
                        Text(audit.summary).font(.caption).foregroundStyle(.secondary)
                        ForEach(Array(audit.tests.enumerated()),id:\.offset) { _,test in
                            Label(test.name,systemImage:test.passed ? "checkmark.circle" : "exclamationmark.circle").font(.caption)
                        }
                        if let limitation = audit.limitations { Text(limitation).font(.caption).foregroundStyle(.secondary) }
                    }
                    Button(audit == nil ? "Test these checks" : "Test checks again") { runAudit() }.disabled(busy)
                    Text("Uses controlled outputs. No AI request or changes to your project.").font(.caption).foregroundStyle(.secondary)
                }.padding(.top,8)
            }
            Button("Remember a correction…") { showCorrection = true }.disabled(busy)
            Text("Save an expected result you have checked. Future offer-check runs in this project will reuse it; this run keeps its original examples.").font(.caption).foregroundStyle(.secondary)
            if let pack = job.payload.verificationPack {
                Text("This run: \(pack.caseCount) frozen messages · \(pack.memoryIDs?.count ?? 0) saved corrections added").font(.caption).foregroundStyle(.secondary)
            }
            DisclosureGroup("Saved corrections (\(cases.count)/4)") {
                ForEach(cases) { item in
                    VStack(alignment:.leading,spacing:6) {
                        Text(item.body).lineLimit(3).font(.caption).textSelection(.enabled)
                        Text(item.expected.summary).font(.caption).textSelection(.enabled)
                        Text(item.expected.deliverables.joined(separator:", ")).font(.caption)
                        Text(item.expected.needsReview ? "Human review required" : "No review flag expected").font(.caption).foregroundStyle(.secondary)
                        Text(item.reason).font(.caption).foregroundStyle(.secondary)
                        Button("Retire correction…") { retiring = item }.font(.caption).disabled(busy)
                    }.padding(.vertical,6)
                }
                Text("Retiring removes a case from future builds. Past snapshots stay intact.").font(.caption).foregroundStyle(.secondary)
            }
            if !status.isEmpty { Text(status).font(.caption).textSelection(.enabled) }
        }.modifier(ResultCard()).task { await loadCases() }
        .sheet(isPresented:$showCorrection,onDismiss:{ Task { await loadCases() } }) { CorrectionEditor(job:job) }
        .confirmationDialog("Retire this correction from future builds?",isPresented:Binding(get:{ retiring != nil },set:{ if !$0 { retiring = nil } }),titleVisibility:.visible) {
            Button("Retire correction") { if let item = retiring { retire(item) } }
            Button("Cancel",role:.cancel) { retiring = nil }
        }
    }
    func client() throws -> ServiceClient {
        guard let client = try ServiceClient.configured() else { throw ServiceError.message("Start the local service first.") };return client
    }
    func loadCases() async {
        do {
            var query = URLComponents();query.queryItems = [URLQueryItem(name:"root",value:job.spec.root)]
            let value: RegressionList = try await client().request("/regressions?"+(query.percentEncodedQuery ?? ""));cases = value.cases
        } catch { status = error.localizedDescription }
    }
    func runAudit() {
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                let _: CheckStrengthAudit = try await client().request("/builds/"+job.id+"/audit",method:"POST",body:[:])
                if session.job?.id == job.id { try await session.refresh() }
                status = "Check-strength audit saved."
            } catch { status = error.localizedDescription }
        }
    }
    func retire(_ item: RegressionCase) {
        busy = true
        Task { @MainActor in
            defer { busy = false;retiring = nil }
            do {
                struct Result: Decodable { let retired: Bool }
                let _: Result = try await client().request("/regressions/"+item.id+"/retire",method:"POST",body:["root":job.spec.root,"approved":true])
                await loadCases();status = "Retired for future builds."
            } catch { status = error.localizedDescription }
        }
    }
}

@MainActor struct CorrectionEditor: View {
    let job: BuildRecord
    @Environment(\.dismiss) private var dismiss
    @State private var message = ""
    @State private var budget = ""
    @State private var currency = ""
    @State private var deadline = ""
    @State private var deliverables = ""
    @State private var needsReview = false
    @State private var reason = ""
    @State private var synthetic = false
    @State private var approved = false
    @State private var busy = false
    @State private var status = ""
    var signature: String { [message,budget,currency,deadline,deliverables,reason,String(needsReview),String(synthetic)].joined(separator:"\n") }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Remember a correction").font(.title2)
            Text("Your expected result becomes a future check for this project. It does not retrain the model.").foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    Text("Source message · up to 1,500 characters").font(.headline)
                    TextEditor(text:$message).frame(height:100).border(Color.secondary.opacity(0.3))
                    Text("Expected result").font(.headline)
                    TextField("Budget · blank if unknown",text:$budget)
                    TextField("Currency · e.g. USD; blank if unknown",text:$currency)
                    TextField("Deadline · YYYY-MM-DD; blank if unknown",text:$deadline)
                    Text("Deliverables · one exact source phrase per line").font(.caption)
                    TextEditor(text:$deliverables).frame(height:60).border(Color.secondary.opacity(0.3))
                    Toggle("This offer needs human review",isOn:$needsReview)
                    TextField("Why should this case be remembered?",text:$reason)
                    Toggle("This is fictional sample data",isOn:$synthetic)
                    Text("Stored locally for this project. Source text and expected results may be included in future coding requests when a check fails. Save only expectations you have verified.").font(.caption).foregroundStyle(.secondary)
                    Toggle("I checked this expected result and approve saving it",isOn:$approved)
                }.textFieldStyle(.roundedBorder)
            }
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy)
                Spacer()
                Button("Save correction") { save() }.disabled(!approved || busy || message.isEmpty || reason.isEmpty).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:570,height:650)
        .onChange(of:signature) { _ in approved = false }
    }
    func save() {
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                guard let client = try ServiceClient.configured() else { throw ServiceError.message("Start the local service first.") }
                var amount: Any = NSNull()
                if !budget.trimmingCharacters(in:.whitespaces).isEmpty {
                    guard let value = Double(budget),value.isFinite,value>=0 else { throw ServiceError.message("Enter a positive number for the budget, or leave it blank.") };amount = value
                }
                let expected: [String:Any] = ["budget":amount,"currency":currency.isEmpty ? NSNull() : currency as Any,"deadline":deadline.isEmpty ? NSNull() : deadline as Any,"deliverables":deliverables.split(separator:"\n").map(String.init),"needs_review":needsReview]
                let _: RegressionCase = try await client.request("/builds/"+job.id+"/corrections",method:"POST",body:["body":message,"expected":expected,"reason":reason,"synthetic":synthetic,"approved":approved])
                dismiss()
            } catch { status = error.localizedDescription }
        }
    }
}
