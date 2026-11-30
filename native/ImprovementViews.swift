import AppKit
import SwiftUI

@MainActor struct ImprovementOptions: View {
    @ObservedObject var session: BuildSession
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Toggle("Timed improvement session",isOn:Binding(get:{ session.timedMode },set:{ session.timedMode = $0;session.maxTurns = $0 ? 6 : 3 }))
            if session.timedMode {
                Text("Builder makes one improvement. Evaluator checks it and chooses the next step. Stops early when finished or when it needs your decision.").font(.caption).foregroundStyle(.secondary)
                Picker("Focus",selection:$session.focus) {
                    Text("Design & usability").tag("ui")
                    Text("Accessibility").tag("accessibility")
                    Text("Reliability").tag("reliability")
                    Text("Performance").tag("performance")
                }
                if session.focus == "ui" {
                    Toggle("Research design references",isOn:$session.designResearch)
                    Text("Ideator chooses a direction and relevant installed skills automatically. Research shares the session timer; no design approval interruptions.").font(.caption).foregroundStyle(.secondary)
                }
                Stepper("Up to \(session.minutes) minutes",value:$session.minutes,in:1...30)
                Stepper("Up to \(session.maxTurns) improvement cycles",value:$session.maxTurns,in:1...20)
                Text("Stops at whichever comes first: the time limit, cycle limit, completion, or a decision that needs you.").font(.caption).foregroundStyle(.secondary)
                Toggle("Allow small feature additions within this goal",isOn:$session.allowFeatureAdditions).font(.caption)
                Text("Original files stay untouched. Available UI-polish guidance is supplied to the builder. AI assessments still need your final review.").font(.caption).foregroundStyle(.secondary)
                if !session.hasChecks { Text("No automated checks selected. The evaluator can review files, but results will remain unverified.").font(.caption).foregroundStyle(PromptAidTheme.tangerine) }
            }
        }.padding(.vertical,8)
    }
}

@MainActor struct ImprovementProgress: View {
    @ObservedObject var session: BuildSession
    let job: BuildRecord
    var remaining: String {
        let seconds = max(0,Int(job.payload.remainingSeconds ?? Double(job.spec.maxSeconds)))
        return String(format:"%d:%02d",seconds/60,seconds%60)
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("Improvement session").font(.headline)
                Spacer()
                if job.running || (job.state == "needs_input" && job.payload.pauseRequested == true) { Text(remaining+" remaining").font(.subheadline).monospacedDigit() }
                else { Text("Not running").font(.subheadline).foregroundStyle(.secondary) }
            }
            Text(job.sessionStatus).font(.subheadline).bold()
            if let brief = job.payload.designBrief {
                VStack(alignment:.leading,spacing:8) {
                    Text("Design direction").font(.subheadline).bold()
                    Text(brief.direction).textSelection(.enabled)
                    DisclosureGroup("References & priorities") {
                        Text(brief.rationale).font(.caption).textSelection(.enabled)
                        ForEach(Array(brief.priorities.enumerated()),id:\.offset) { _,priority in Text("• "+priority).font(.caption) }
                        ForEach(Array(brief.sources.enumerated()),id:\.offset) { _,source in
                            if let url = URL(string:source.url),url.scheme == "https" { Link(source.title,destination:url).font(.caption) }
                            Text(source.takeaway).font(.caption).foregroundStyle(.secondary)
                        }
                        if !brief.skills.isEmpty { Text("Selected skills: "+brief.skills.joined(separator:", ")).font(.caption) }
                        Text(brief.status == "fallback" ? "Research unavailable · continuing with local guidance" : "Automatically selected · references are advisory").font(.caption).foregroundStyle(.secondary)
                        Text(brief.limitations).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }
            if job.state == "budget_exhausted" { Text(job.resultsMessage).font(.body).textSelection(.enabled) }
            if job.state == "failed" || job.payload.evaluation == nil { Text(job.payload.message).font(.caption).textSelection(.enabled) }
            if let improvement = job.payload.currentImprovement,!improvement.isEmpty {
                if job.state == "budget_exhausted" { DisclosureGroup("Suggested next step · not started") { Text(improvement).font(.caption).textSelection(.enabled) } }
                else { Text(improvement).font(.body).textSelection(.enabled) }
            }
            if let evaluation = job.payload.evaluation {
                DisclosureGroup("What was checked") {
                    Text(evaluation.summary).font(.caption).textSelection(.enabled)
                    ForEach(Array(evaluation.evidence.enumerated()),id:\.offset) { _,item in
                        Text(item.path+": "+item.observation).font(.caption).textSelection(.enabled)
                    }
                    Text("Evaluator assessment · not independent visual proof").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let guides = job.payload.guidance,!guides.isEmpty { Text("Guidance provided: "+guides.joined(separator:", ")).font(.caption).foregroundStyle(.secondary) }
            HStack {
                if session.active {
                    Button("Pause") { session.pause() }.disabled(session.busy || job.state == "stopping")
                    Button("Stop",role:.destructive) { session.stop() }.disabled(job.state == "stopping")
                } else if job.state == "needs_input",job.payload.pauseRequested == true {
                    Button("Continue with remaining time") { session.continueTimed() }.disabled(session.busy || (job.payload.remainingSeconds ?? 0)<1)
                    Button("Stop",role:.destructive) { session.stop() }.disabled(session.busy)
                }
                if job.state == "failed" && job.payload.turn == 0 { Button("Edit & retry") { session.newBuild() } }
                if !session.active,let path = job.payload.worktree { Button("Open result folder") { NSWorkspace.shared.open(URL(fileURLWithPath:path)) } }
                Text("Cycle \(job.payload.turn)/\(job.spec.maxTurns)").font(.caption).foregroundStyle(.secondary)
            }
        }.modifier(ResultCard())
    }
}

@MainActor struct ChatProjectChooser: View {
    @ObservedObject var session: BuildSession
    @State private var reference = ""
    @State private var preview: ChatProject?
    @State private var approved = false
    @State private var busy = false
    @State private var error = ""
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Choose a project from a Codex chat").font(.title2)
            TextField("Paste a Codex chat link or ID",text:$reference).textFieldStyle(.roundedBorder).disabled(busy)
            Button(busy ? "Checking…" : "Find project") { find() }.disabled(busy || reference.isEmpty)
            if let preview {
                Text(preview.title).font(.headline)
                Text(preview.root).font(.caption).textSelection(.enabled)
                if !preview.ready {
                    Text(preview.notice).font(.caption).foregroundStyle(.secondary)
                }
                Button("Choose a different project folder…") { chooseFolder(preview) }
                Text("Adds this exact folder to Prompt Aid’s project list and imports a saved chat excerpt. Timed agents use a separate worktree; this does not post to the original chat.").font(.caption).foregroundStyle(.secondary)
                Toggle("I approve using this project folder and chat context",isOn:$approved)
                Button("Use this project") { session.useChatProject(preview,reference:reference) }.buttonStyle(.borderedProminent).foregroundStyle(PromptAidTheme.canvas).disabled(!approved || !preview.ready || session.busy)
            }
            if !session.status.isEmpty { Text(session.status).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
            if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
            Spacer()
            Button("Cancel") { session.showChatProject = false }.keyboardShortcut(.cancelAction).disabled(session.busy)
        }.padding(24).frame(width:560,height:430)
        .onChange(of:reference) { _ in preview = nil;approved = false }
    }
    func find() {
        busy = true;error = "";approved = false
        let value = reference
        Task { @MainActor in
            defer { busy = false }
            do {
                guard let client = try ServiceClient.configured() else { throw ServiceError.message("Start the local service first.") }
                let result: ChatProject = try await client.request("/projects/chat",method:"POST",body:["reference":value])
                guard reference == value else { return };preview = result
            } catch { self.error = error.localizedDescription }
        }
    }
    func chooseFolder(_ value: ChatProject) {
        let panel = NSOpenPanel();panel.title = "Choose the Git project folder";panel.canChooseDirectories = true;panel.canChooseFiles = false;panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK,let url = panel.url else { return }
        preview = ChatProject(title:value.title,root:url.path,ready:true,notice:"");approved = false
        session.referenceOnlyChat = true
    }
}

@MainActor struct StartingVersionPicker: View {
    @ObservedObject var session: BuildSession
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            Text("Starting version").font(.subheadline).bold()
            if let job = session.job {
                if let parent = job.payload.startingVersion { Text("Saved result from "+parent.label).font(.caption) }
                else { Text(job.spec.baseBuildID == nil ? "Project files at session start" : "Saved result selected for this session").font(.caption) }
            } else {
            if session.latestVersion != nil || session.versionUnavailable {
                Picker("Starting version",selection:Binding(get:{ session.useLatestResult },set:{ session.chooseLatestResult($0) })) {
                    Text("Latest saved result").tag(true)
                    Text("Project files · start fresh").tag(false)
                }.labelsHidden()
            }
            if session.continuingLatest,let version = session.latestVersion {
                Text("Continue from "+version.label).font(.caption)
                if ["failed","blocked_setup","stopped","needs_input"].contains(version.state) { Text("Partial saved result · review before continuing").font(.caption).foregroundStyle(PromptAidTheme.tangerine) }
                Text(version.goal).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Text("Keeps earlier improvements. New edits in your original project folder are not included.").font(.caption).foregroundStyle(.secondary)
                Button("Open starting files") { NSWorkspace.shared.open(URL(fileURLWithPath:version.path)) }
            } else if session.useLatestResult && session.versionUnavailable {
                Text(session.versionNotice).font(.caption).foregroundStyle(PromptAidTheme.tangerine)
            } else {
                Text("Starts from the files currently in your project folder.").font(.caption).foregroundStyle(.secondary)
                if session.latestVersion != nil { Text("Earlier Prompt Aid improvements will not be included.").font(.caption).foregroundStyle(PromptAidTheme.tangerine) }
            }
            }
        }.padding(.vertical,6)
    }
}

struct ResultVersionInfo: View {
    let job: BuildRecord
    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            Text("Saved version").font(.headline)
            if let parent = job.payload.startingVersion { Text("Continued from "+parent.label).font(.caption) }
            else { Text(job.spec.baseBuildID == nil ? "Started from project files" : "Continuing a saved result").font(.caption) }
            if let path = job.payload.worktree {
                Text("Result folder: "+path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                Text("Your original project folder has not been updated.").font(.caption).foregroundStyle(.secondary)
            }
        }.modifier(ResultCard())
    }
}
