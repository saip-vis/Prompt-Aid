import AppKit
import SwiftUI
import Combine

@MainActor final class BuildSession: ObservableObject {
    @Published var roots: [String] = []
    @Published var root = UserDefaults.standard.string(forKey:"PromptAid.selectedProject") ?? "" { willSet { if newValue != root { saveDraft() } } didSet { UserDefaults.standard.set(root,forKey:"PromptAid.selectedProject");if oldValue != root { latestVersion = nil;versionUnavailable = false;useLatestResult = true;versionLoaded = false;if draftReady { restoreDraft() } } } }
    @Published var versionLoaded = false
    @Published var useLatestResult = true;@Published var latestVersion: StartingVersion?;@Published var versionUnavailable = false;@Published var versionNotice = ""
    var continuingLatest: Bool { useLatestResult && latestVersion != nil }
    @Published var referenceOnlyChat = false; @Published var chatReference = ""; @Published var chatContext = ""; @Published var chatNotice = ""; @Published var importingChat = false
    @Published var goal = ""; @Published var constraints = ""
    @Published var successCriteria = ""; @Published var showCriteria = false
    @Published var verificationNotes: [Int:String] = [:]; @Published var projectMemory = ""
    @Published var demo: CreatorDemo?;@Published var comparison: BuildComparison?
    @Published var comparisonBaselineID = "";@Published var replayIndex = 0
    @Published var checkKind = "command"; @Published var command = ""; @Published var filePath = ""; @Published var requiredText = ""
    @Published var answer = ""
    @Published var designResearch = true
    @Published var timedMode = false;@Published var focus = "ui";@Published var allowFeatureAdditions = false;@Published var showChatProject = false
    @Published var maxTurns = 3; @Published var minutes = 10; @Published var approved = false
    @Published var job: BuildRecord?; @Published var history: [BuildRecord] = []; @Published var events: [BuildEvent] = []
    @Published var diff = ""; @Published var status = "Connecting to the local workspace…"; @Published var busy = false
    @Published var workerAvailable = false
    @Published var suggestions: [SuggestedCheck] = []; @Published var selectedChecks: Set<String> = []
    @Published var useSuggestedChecks = true; @Published var loadingChecks = false
    @Published var checkpointAvailable = false
    @Published var checkNotice = ""; @Published var readinessMessage = ""; @Published var projectReady = false
    @Published var advanced = false; @Published var showConstraints = false
    private(set) var client: ServiceClient?; private var poll: Task<Void,Never>?
    private var suggestionRequest = UUID()
    var active: Bool { guard let job else { return false }; return ["queued","preparing","preflight","working","checking","correcting","stopping"].contains(job.state) }
    var hasChecks: Bool { useSuggestedChecks ? suggestions.contains { selectedChecks.contains($0.id) } : (checkKind == "command" ? !command.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty : !filePath.isEmpty && (checkKind != "file_contains" || !requiredText.isEmpty)) }
    private let draftStore = BuildDraftStore()
    private var draftReady = false
    private var draftSelection: Set<String>?
    private var checksIdentity = ""
    @Published var startError = ""
    @Published var draftNotice = ""
    func saveDraft() {
        guard draftReady,job == nil,!root.isEmpty,!loadingChecks else { return }
        var draft = BuildDraft()
        draft.root = root;draft.goal = goal;draft.constraints = constraints;draft.criteria = successCriteria
        draft.chatReference = chatReference;draft.chatContext = chatContext;draft.referenceOnly = referenceOnlyChat
        draft.timed = timedMode;draft.focus = focus;draft.research = designResearch;draft.features = allowFeatureAdditions
        draft.minutes = minutes;draft.turns = maxTurns;draft.latest = useLatestResult;draft.suggested = useSuggestedChecks
        draft.selected = selectedChecks;draft.checkKind = checkKind;draft.command = command;draft.filePath = filePath;draft.requiredText = requiredText
        do { try draftStore.save(draft);if draftNotice != "Draft saved on this Mac" { draftNotice = "Draft saved on this Mac" } }
        catch { let message = "Draft could not be saved: "+error.localizedDescription;if draftNotice != message { draftNotice = message } }
    }
    private func restoreDraft() {
        let saved = draftStore.load(root)
        let draft = saved ?? BuildDraft(root:root)
        goal = draft.goal;constraints = draft.constraints;successCriteria = draft.criteria
        chatReference = draft.chatReference;chatContext = draft.chatContext;referenceOnlyChat = draft.referenceOnly;chatNotice = ""
        timedMode = draft.timed;focus = draft.focus;designResearch = draft.research;allowFeatureAdditions = draft.features
        minutes = min(30,max(1,draft.minutes));maxTurns = min(draft.timed ? 20 : 5,max(1,draft.turns))
        useLatestResult = draft.latest;useSuggestedChecks = draft.suggested;draftSelection = saved == nil ? nil : draft.selected
        checkKind = draft.checkKind;command = draft.command;filePath = draft.filePath;requiredText = draft.requiredText
        approved = false;startError = "";showConstraints = !constraints.isEmpty;showCriteria = !successCriteria.isEmpty
        draftNotice = saved == nil ? "" : "Draft restored · review before starting"
    }
    var startBlocker: String? {
        if busy { return "Please wait for the current request to finish." }
        if job != nil { return "Choose New session to prepare another build." }
        if client == nil { return "Reconnect to the local workspace before starting." }
        if root.isEmpty { return "Choose a project folder first." }
        if loadingChecks { return "Checking the starting version and available tests…" }
        if !versionLoaded { return "Refresh the starting version and checks, or reconnect." }
        if useLatestResult && versionUnavailable { return versionNotice }
        if !(continuingLatest || projectReady || checkpointAvailable) { return readinessMessage }
        if !workerAvailable { return "Install Codex CLI and sign in, then reconnect." }
        if goal.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { return "Describe what you would like to build." }
        if importingChat { return "Wait for the chat context to finish importing." }
        if chatContext.unicodeScalars.count > 12000 { return "Shorten the imported chat context to 12,000 characters." }
        if !hasChecks && !timedMode { return "Select a check, add your own in Advanced options, or use a timed session." }
        if !useSuggestedChecks && hasChecks && checkKind == "command" {
            do { _ = try commandArguments(command) } catch { return "Fix the custom command: "+error.localizedDescription }
        }
        if !approved { return "Review the goal and checks, then tick the approval box." }
        return nil
    }
    var canStart: Bool { startBlocker == nil }
    func connect() async {
        do {
            client = try ServiceClient.configured()
            guard let client else { throw ServiceError.message("Set up the local workspace first. See docs/build-mode.md for the setup command.") }
            let config: BuildConfiguration = try await client.request("/builds/config")
            roots = config.roots; if !roots.contains(root) { root = roots.first ?? "" }; workerAvailable = config.workerAvailable
            demo = try? await client.request("/builds/demo")
            let saved: BuildList = try await client.request("/builds"); history = saved.builds
            status = workerAvailable ? "Describe what you want to build. We’ll suggest how to check it." : "Codex CLI is unavailable. Install it and sign in before starting."
            if job == nil {
                draftReady = true;restoreDraft()
                if let running = history.first(where:{ ["queued","preparing","preflight","working","checking","correcting","stopping"].contains($0.state) }) {
                    select(running);return
                }
            }
            await findChecks();startError = ""
        } catch { status = error.localizedDescription;startError = status }
    }
    func changeProject(_ value: String) {
        if value == "__open__" { openProject();return }
        if value == "__new__" { createProject();return }
        if value == "__chat__" { showChatProject = true;return }
        if value == demo?.spec?.root { loadDemo();return }
        root = value;approved = false
        Task { await findChecks() }
    }
    func loadDemo() {
        guard !active,!busy,let spec = demo?.spec else { return }
        saveDraft();draftReady = false
        rememberCurrentRun()
        clearChat()
        poll?.cancel();job = nil;events = [];diff = "";comparison = nil;verificationNotes = [:]
        timedMode = false
        root = spec.root;goal = spec.goal;constraints = spec.constraints.joined(separator:"\n")
        successCriteria = (spec.acceptanceCriteria ?? []).joined(separator:"\n");showCriteria = true
        maxTurns = spec.maxTurns;minutes = max(1,spec.maxSeconds/60);useSuggestedChecks = true;approved = false;advanced = false
        draftReady = true
        status = "Fictional creator-inbox demo. Starting code is deliberately flawed; approve to measure it and supervise a fix."
        Task { await findChecks() }
    }
    func newBuild() {
        guard !active,!busy else { return }
        rememberCurrentRun()
        poll?.cancel();job = nil;events = [];diff = "";answer = "";verificationNotes = [:];comparison = nil
        draftReady = true
        if draftStore.load(root) != nil { restoreDraft() } else { useSuggestedChecks = true;useLatestResult = true }
        approved = false;advanced = false
        status = "Continue the latest saved result, or choose project files to start fresh."
        Task { await findChecks() }
    }
    func openProject() {
        guard !active,!busy else { return }
        let panel = NSOpenPanel();panel.title = "Choose your project folder";panel.prompt = "Use project";panel.canChooseDirectories = true;panel.canChooseFiles = false;panel.allowsMultipleSelection = false
        panel.message = "Choose the specific Git repository containing the files you want to improve."
        guard panel.runModal() == .OK,let url = panel.url else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                guard let client else { return }
                let result: ProjectCreated = try await client.request("/projects/open",method:"POST",body:["root":url.path,"approved":true])
                roots = result.roots;root = result.root;approved = false
                await findChecks();status = "Selected project. Review the goal, then start."
            } catch { status = error.localizedDescription;readinessMessage = status }
        }
    }
    func createProject() {
        guard !active,!busy else { return }
        let panel = NSSavePanel();panel.title = "Start a new project";panel.prompt = "Create project";panel.nameFieldStringValue = "NewProject";panel.canCreateDirectories = true
        panel.message = "Creates a new folder with an initial Git checkpoint. Existing folders are never overwritten."
        guard panel.runModal() == .OK,let url = panel.url else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                guard let client else { return }
                let result: ProjectCreated = try await client.request("/projects/new",method:"POST",body:["root":url.path,"approved":true])
                roots = result.roots;root = result.root;clearChat();useSuggestedChecks = true;timedMode = true;maxTurns = 6
                await findChecks();advanced = false
                status = "New project ready. Describe what you want to build and choose a time budget."
            } catch { status = error.localizedDescription;readinessMessage = status }
        }
    }
    func useChatProject(_ project: ChatProject,reference: String) {
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                guard let client else { return }
                let result: ProjectCreated = try await client.request("/projects/open",method:"POST",body:["root":project.root,"approved":true])
                let asReference = referenceOnlyChat
                roots = result.roots;root = result.root;clearChat();referenceOnlyChat = asReference;useSuggestedChecks = true;chatReference = reference;timedMode = true;maxTurns = 6
                await findChecks();importChat();showChatProject = false
                status = "Selected “"+project.title+"”. Timed agents work in a separate worktree; the original chat stays unchanged."
            } catch { status = error.localizedDescription }
        }
    }
    func pause() {
        guard let client,let id = job?.id,active,job?.spec.timedImprovement == true else { return }
        Task { @MainActor in
            do { let value: BuildRecord = try await client.request("/builds/"+id+"/pause",method:"POST",body:[:]);guard job?.id == id else { return };job = value }
            catch { status = error.localizedDescription }
        }
    }
    func continueTimed() { answer = "Continue the approved timed improvement session within the remaining budget.";resume() }
    func clearChat() { referenceOnlyChat = false;chatReference = "";chatContext = "";chatNotice = "";approved = false }
    func importChat() {
        guard let client,!importingChat,job == nil else { return }
        let project = root;let reference = chatReference;let referenceOnly = referenceOnlyChat
        importingChat = true;approved = false
        Task { @MainActor in
            defer { importingChat = false }
            do {
                let result: ChatContextImport = try await client.request("/chats/import",method:"POST",body:["root":project,"reference":reference,"reference_only":referenceOnly])
                guard root == project,chatReference == reference,referenceOnlyChat == referenceOnly,job == nil else { return }
                chatContext = result.context
                chatNotice = "Imported “"+result.title+"”. "+result.warnings.joined(separator:" ")
            } catch {
                guard root == project,chatReference == reference,referenceOnlyChat == referenceOnly,job == nil else { return }
                chatNotice = error.localizedDescription
            }
        }
    }
    func chooseLatestResult(_ value: Bool) {
        useLatestResult = value;approved = false
        Task { await findChecks(refreshVersions:false) }
    }
    func findChecks(refreshVersions: Bool = true) async {
        guard let client,!root.isEmpty else { return }
        let project = root; let request = UUID(); suggestionRequest = request
        approved = false;versionLoaded = false; loadingChecks = true; projectReady = false;checkpointAvailable = false
        let identity = project+"|"+(continuingLatest ? latestVersion?.id ?? "" : "project")
        let retainedSelection = draftSelection ?? (checksIdentity == identity ? selectedChecks : nil)
        suggestions = []; selectedChecks = []; checkNotice = "";projectMemory = ""; readinessMessage = "Checking your project…"
        do {
            var query = URLComponents(); query.queryItems = [URLQueryItem(name:"root",value:project)]
            if refreshVersions {
                let versions: ProjectVersions = try await client.request("/projects/versions?"+(query.percentEncodedQuery ?? ""))
                guard root == project,suggestionRequest == request else { return }
                latestVersion = versions.latest;versionUnavailable = versions.unavailable;versionNotice = versions.notice
            }
            if continuingLatest,let version = latestVersion {
                query.queryItems?.append(contentsOf:[URLQueryItem(name:"base_build_id",value:version.id),URLQueryItem(name:"base_stamp",value:version.stamp)])
            }
            let result: CheckSuggestions = try await client.request("/builds/suggestions?"+(query.percentEncodedQuery ?? ""))
            guard root == project,suggestionRequest == request else { return }
            suggestions = result.suggestions
            // Start with one relevant suite; the user can add other project suites.
            let preferred = result.suggestions.first { $0.id == "python-tests" } ?? result.suggestions.first
            selectedChecks = Set(result.suggestions.contains { $0.check.kind == "creator_offer" } ? result.suggestions.map(\.id) : preferred.map { [$0.id] } ?? [])
            if let retainedSelection { selectedChecks = retainedSelection.intersection(Set(suggestions.map(\.id))) }
            draftSelection = nil;checksIdentity = identity
            checkNotice = result.notices.joined(separator:"\n");projectReady = result.ready;checkpointAvailable = result.checkpointAvailable ?? false;versionLoaded = true;readinessMessage = result.readinessMessage
            if let memory = result.environmentMemory {
                let checks = memory.results.preflight?.contains(where:{ $0.status == "blocked" }) == true ? memory.results.preflight ?? [] : memory.results.checks ?? memory.results.preflight ?? []
                projectMemory = checks.map { $0.label+": "+($0.status == "blocked" ? "couldn’t run last time" : $0.status == "passed" || $0.status == "ready" ? "worked last time" : "needs attention") }.joined(separator:"\n")
            }
            if suggestions.isEmpty { advanced = !timedMode }
        } catch {
            guard root == project,suggestionRequest == request else { return }
            checkNotice = "Couldn’t detect checks: "+error.localizedDescription
            readinessMessage = "Reconnect to check this project again."
        }
        if suggestionRequest == request { loadingChecks = false }
    }
    func start() {
        guard canStart else { return };saveDraft();startError = "";busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                guard let client else { return }
                let checks: [CompletionCheck]
                if useSuggestedChecks { checks = suggestions.filter { selectedChecks.contains($0.id) }.map(\.check) }
                else {
                    let argv = checkKind == "command" ? try commandArguments(command) : []
                    checks = [CompletionCheck(kind:checkKind,label:checkKind == "command" ? "Custom check" : "Required file",argv:argv,path:checkKind == "command" ? nil : filePath,text:checkKind == "file_contains" ? requiredText : nil)]
                }
                let spec = BuildSpecification(root:root,goal:goal,constraints:constraints.split(separator:"\n").map(String.init),checks:checks,maxTurns:maxTurns,maxSeconds:minutes*60,approved:true,acceptanceCriteria:successCriteria.split(separator:"\n").map(String.init),chatContext:chatContext.isEmpty ? nil : chatContext,baseBuildID:continuingLatest ? latestVersion?.id : nil,baseStamp:continuingLatest ? latestVersion?.stamp : nil,checkpointOnStart:continuingLatest ? false : checkpointAvailable,designResearch:designResearch,timedImprovement:timedMode,allowFeatureAdditions:allowFeatureAdditions,focus:focus)
                let object = try JSONSerialization.jsonObject(with:JSONEncoder().encode(spec)) as! [String:Any]
                let created: BuildRecord = try await client.request("/builds",method:"POST",body:object)
                select(created); approved = false
            } catch { status = error.localizedDescription;startError = status;approved = false }
        }
    }
    func select(_ record: BuildRecord) {
        saveDraft();draftReady = false
        rememberCurrentRun()
        comparison = nil;comparisonBaselineID = "";replayIndex = 0
        poll?.cancel();root = record.spec.root;goal = record.spec.goal;constraints = record.spec.constraints.joined(separator:"\n")
        maxTurns = record.spec.maxTurns;minutes = max(1,record.spec.maxSeconds/60);approved = false;successCriteria = (record.spec.acceptanceCriteria ?? []).joined(separator:"\n");verificationNotes = [:]
        designResearch = record.spec.designResearch ?? true
        timedMode = record.spec.timedImprovement ?? false;focus = record.spec.focus ?? "ui";allowFeatureAdditions = record.spec.allowFeatureAdditions ?? false
        showCriteria = !successCriteria.isEmpty
        if let check = record.spec.checks.first { checkKind = check.kind;command = displayCommand(check.argv);filePath = check.path ?? "";requiredText = check.text ?? "" }
        useSuggestedChecks = false
        chatContext = record.spec.chatContext ?? "";chatReference = "";chatNotice = ""
        job = record;events = [];diff = "";status = record.payload.message
        poll = Task { @MainActor in
            while !Task.isCancelled {
                do {
                    try await refresh()
                    if !active { await loadDiff();await loadComparison();break }
                    try await Task.sleep(nanoseconds:500_000_000)
                } catch is CancellationError { return }
                catch {
                    status = "Connection interrupted. Retrying the local service… "+error.localizedDescription
                    try? await Task.sleep(nanoseconds:1_000_000_000)
                }
            }
        }
    }
    private func rememberCurrentRun() {
        guard let current = job else { return }
        if let index = history.firstIndex(where:{ $0.id == current.id }) { history[index] = current }
        else { history.insert(current,at:0) }
    }
    func refresh() async throws {
        guard let client,let id = job?.id else { return }
        let value: BuildRecord = try await client.request("/builds/"+id)
        let after = events.last?.seq ?? 0
        let updates: BuildEvents = try await client.request("/builds/"+id+"/events?after="+String(after))
        try Task.checkCancellation()
        guard job?.id == id else { return }
        job = value; events.append(contentsOf:updates.events); if events.count>200 { events.removeFirst(events.count-200) };status = value.payload.message
    }
    func stop() {
        guard let client,let id = job?.id,(active || job?.payload.pauseRequested == true) else { return }
        Task { @MainActor in
            do { let value: BuildRecord = try await client.request("/builds/"+id+"/stop",method:"POST",body:[:]);guard job?.id == id else { return };job = value;status = value.payload.message }
            catch { status = error.localizedDescription }
        }
    }
    func resume() {
        guard let client,let id = job?.id,!answer.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                let value: BuildRecord = try await client.request("/builds/"+id+"/resume",method:"POST",body:["answer":answer,"max_seconds":minutes*60,"approved":true])
                answer = "";select(value)
            } catch { status = error.localizedDescription }
        }
    }
    func loadDiff() async {
        guard let client,let id = job?.id else { return }
        do { let result: BuildDiff = try await client.request("/builds/"+id+"/diff");try Task.checkCancellation();guard job?.id == id else { return };diff = result.diff }
        catch { status = error.localizedDescription }
    }
    func recheck() {
        guard let client,let id = job?.id,!active,!busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do { let value: BuildRecord = try await client.request("/builds/"+id+"/recheck",method:"POST",body:["approved":true,"max_seconds":180]);select(value) }
            catch { status = error.localizedDescription }
        }
    }
    func confirm(_ index: Int) {
        guard let client,let id = job?.id,!active,!busy,let note = verificationNotes[index],!note.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do { let value: BuildRecord = try await client.request("/builds/"+id+"/criteria/"+String(index)+"/confirm",method:"POST",body:["approved":true,"evidence":note]);guard job?.id == id else { return };job = value;status = value.payload.message }
            catch { status = error.localizedDescription }
        }
    }
    func loadComparison() async {
        guard let client,let id = job?.id else { return }
        let baseline = comparisonBaselineID
        comparison = nil
        do {
            var query = URLComponents();if !baseline.isEmpty { query.queryItems = [URLQueryItem(name:"baseline_id",value:baseline)] }
            let value: BuildComparison = try await client.request("/builds/"+id+"/comparison"+(query.percentEncodedQuery.map { "?"+$0 } ?? ""))
            guard job?.id == id,comparisonBaselineID == baseline,!Task.isCancelled else { return };comparison = value;replayIndex = max(0,value.replay.count-1)
        } catch { status = error.localizedDescription }
    }
}

@MainActor struct BuildView: View {
    @ObservedObject var session: BuildSession
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("P").font(.system(size:22,weight:.medium,design:.serif))
                    .foregroundStyle(PromptAidTheme.canvas).frame(width:36,height:36)
                    .background(PromptAidTheme.gold,in:RoundedRectangle(cornerRadius:10))
                VStack(alignment:.leading,spacing:3) {
                    Text("Prompt Aid · Build").font(.system(size:23,weight:.semibold))
                    Text("Describe a change. Choose checks. Review the result.").foregroundStyle(.secondary)
                }
                Spacer()
                if session.active { Button("Stop build",role:.destructive) { session.stop() }.buttonStyle(.borderedProminent).tint(PromptAidTheme.tangerine).foregroundStyle(PromptAidTheme.canvas) }
                Button("Reconnect") { Task { await session.connect() } }.disabled(session.active)
            }
            Divider()
            HSplitView {
                BuildTaskForm(session:session)
                BuildResultsView(session:session)

            }
        }.padding(20).frame(minWidth:800,minHeight:650)
        .foregroundStyle(PromptAidTheme.text).tint(PromptAidTheme.purple).accentColor(PromptAidTheme.purple)
        .background(PromptAidTheme.canvas).preferredColorScheme(.dark).task { await session.connect() }
        .sheet(isPresented:$session.showChatProject) { ChatProjectChooser(session:session) }
        .onReceive(session.objectWillChange.debounce(for:.milliseconds(350),scheduler:RunLoop.main)) { _ in session.saveDraft() }
        .onChange(of:session.timedMode) { _ in session.approved = false }
        .onChange(of:session.designResearch) { _ in session.approved = false }
        .onChange(of:session.focus) { _ in session.approved = false }
        .onChange(of:session.allowFeatureAdditions) { _ in session.approved = false }
        .onChange(of:session.chatReference) { _ in session.approved = false }
        .onChange(of:session.referenceOnlyChat) { _ in session.approved = false }
        .onChange(of:session.chatContext) { _ in session.approved = false }
        .onChange(of:session.goal) { _ in session.approved = false }
        .onChange(of:session.constraints) { _ in session.approved = false }
        .onChange(of:session.successCriteria) { _ in session.approved = false }
        .onChange(of:session.command) { _ in session.approved = false }
        .onChange(of:session.checkKind) { _ in session.approved = false }
        .onChange(of:session.filePath) { _ in session.approved = false }
        .onChange(of:session.requiredText) { _ in session.approved = false }
        .onChange(of:session.maxTurns) { _ in session.approved = false }
        .onChange(of:session.minutes) { _ in session.approved = false }
    }
}

@MainActor struct BuildTaskForm: View {
    @ObservedObject var session: BuildSession
    var body: some View {
VStack(alignment:.leading,spacing:10) {
                ScrollView {
                    VStack(alignment:.leading,spacing:12) {
                        projectSection
                        goalSection
                        CouncilLauncher(session:session)
                        ChatContextSection(session:session)
                        ImprovementOptions(session:session)
                        checksSection
                        advancedSection
                    }.padding(8)
                }
                Divider()
                VStack(alignment:.leading,spacing:8) {
                    Text(session.readinessMessage).font(.caption).foregroundStyle(session.projectReady ? Color.secondary : PromptAidTheme.tangerine)
                    Button("Refresh starting version & checks") { Task { await session.findChecks() } }.disabled(session.loadingChecks)
                    Text(session.useSuggestedChecks ? "Checks: "+session.suggestions.filter { session.selectedChecks.contains($0.id) }.map(\.title).joined(separator:", ") : "Check: Custom check").font(.caption).foregroundStyle(.secondary)
                    if let reason = session.startBlocker { Text(reason).font(.caption).foregroundStyle(PromptAidTheme.tangerine).accessibilityIdentifier("start-blocker") }
                    if !session.startError.isEmpty { Text(session.startError).font(.caption).foregroundStyle(PromptAidTheme.tangerine).textSelection(.enabled) }
                    Toggle("I approve this goal, criteria and checks",isOn:$session.approved)
                    Button(session.continuingLatest ? "Continue from latest result" : session.checkpointAvailable ? "Create checkpoint & start" : session.timedMode ? "Start improvement session" : "Start building") { session.start() }.buttonStyle(.borderedProminent).foregroundStyle(PromptAidTheme.canvas).disabled(!session.canStart)
                    Text("Review changes before applying them. Your original files stay untouched.").font(.caption).foregroundStyle(.secondary)
                }.padding(.horizontal,8)
                }.disabled(session.job != nil || session.busy).frame(minWidth:340,idealWidth:410)
    }
    @ViewBuilder var projectSection: some View {
                        Text("Project").font(.headline)
                        Picker("Project",selection:Binding(get:{ session.root },set:{ session.changeProject($0) })) {
                            ForEach(session.roots,id:\.self) { Text(URL(fileURLWithPath:$0).lastPathComponent).tag($0) }
                            Divider()
                            Text("Choose project folder…").tag("__open__")
                            Text("Start a new project…").tag("__new__")
                            Text("Paste a Codex chat…").tag("__chat__")
                        }.labelsHidden()
                        Text(session.root).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        StartingVersionPicker(session:session)
    }

    @ViewBuilder var goalSection: some View {
                        Text("What would you like to build?").font(.headline)
                        if !session.draftNotice.isEmpty { Text(session.draftNotice).font(.caption).foregroundStyle(.secondary) }
                        TextEditor(text:$session.goal).font(.body).frame(height:100).modifier(PromptAidField())
                            .accessibilityLabel("What would you like to build?")
                        DisclosureGroup("Anything to preserve or avoid? (optional)",isExpanded:$session.showConstraints) {
                            Text("One instruction per line, such as ‘Keep the current design’ or ‘Add no dependencies’.").font(.caption).foregroundStyle(.secondary)
                            TextEditor(text:$session.constraints).font(.body).frame(height:65).modifier(PromptAidField()).accessibilityLabel("Constraints")
                        }
                        DisclosureGroup("What should be true when finished? (optional)",isExpanded:$session.showCriteria) {
                            Text("One observable result per line. For a Copy button: ‘Copies the saved text’ and ‘Shows Copied’. You’ll confirm these after automated checks pass. Leave blank to review the goal as a whole.").font(.caption).foregroundStyle(.secondary)
                            TextEditor(text:$session.successCriteria).font(.body).frame(height:75).modifier(PromptAidField()).accessibilityLabel("Success criteria")
                        }
    }

    @ViewBuilder var checksSection: some View {
                        Divider()
                        Text("How we’ll check the changes").font(.headline)
                        if session.loadingChecks { ProgressView("Finding this project’s checks…") }
                        else {
                            Text("Choose the checks to run after each attempt. If one fails, the worker can try fixing it.").font(.caption).foregroundStyle(.secondary)
                            ForEach(session.suggestions) { suggestion in
                                VStack(alignment:.leading,spacing:4) {
                                    Toggle(suggestion.title,isOn:Binding(get:{ session.selectedChecks.contains(suggestion.id) },set:{ selected in
                                        if selected { session.selectedChecks.insert(suggestion.id) } else { session.selectedChecks.remove(suggestion.id) }
                                        session.approved = false
                                    })).disabled(!session.useSuggestedChecks)
                                    Text(suggestion.description).font(.caption).foregroundStyle(.secondary)
                                    DisclosureGroup(suggestion.check.kind == "creator_offer" ? "Show protected check" : "Show command") {
                                        Text(suggestion.checkExplanation).font(.system(.caption,design:.monospaced)).textSelection(.enabled)
                                        Text("Detected from "+suggestion.evidence).font(.caption).foregroundStyle(.secondary)
                                    }
                                }.padding(.vertical,3)
                            }
                            if !session.checkNotice.isEmpty { Text(session.checkNotice).font(.caption).foregroundStyle(.secondary) }
                            if !session.projectMemory.isEmpty { DisclosureGroup("Last checks for this project") { Text(session.projectMemory).font(.caption).foregroundStyle(.secondary) } }
                        }
    }

    @ViewBuilder var advancedSection: some View {
                        DisclosureGroup("Advanced options",isExpanded:$session.advanced) {
                            VStack(alignment:.leading,spacing:10) {
                                Toggle("Use my own check instead",isOn:Binding(get:{ !session.useSuggestedChecks },set:{ session.useSuggestedChecks = !$0;session.approved = false }))
                                if !session.useSuggestedChecks {
                                    Picker("Check",selection:$session.checkKind) { Text("Run a command").tag("command"); Text("File exists").tag("file_exists"); Text("File contains text").tag("file_contains") }
                                    if session.checkKind == "command" {
                                        TextField("Test command",text:$session.command)
                                        Text("Runs in the separate worktree. Quotes are supported; pipelines need an explicit shell.").font(.caption).foregroundStyle(.secondary)
                                    } else {
                                        TextField("Relative file path",text:$session.filePath)
                                        if session.checkKind == "file_contains" { TextField("Required text",text:$session.requiredText) }
                                    }
                                }
                                if !session.timedMode {
                                    Stepper("Up to \(session.maxTurns) attempts",value:$session.maxTurns,in:1...5)
                                    Stepper("\(session.minutes)-minute limit",value:$session.minutes,in:1...30)
                                }
                            }.padding(.top,5)
                        }
    }

}

@MainActor final class BuildAppDelegate: NSObject,NSApplicationDelegate,NSWindowDelegate {
    let session = BuildSession();var window: NSWindow?
    func applicationDidFinishLaunching(_ notification:Notification) {
        installEditingMenu()
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1000,height:800),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        window.title = "Prompt Aid · Build";window.appearance = NSAppearance(named:.darkAqua);window.backgroundColor = PromptAidTheme.window;window.contentViewController = NSHostingController(rootView:BuildView(session:session));window.minSize = NSSize(width:800,height:650);window.delegate = self;window.center();window.makeKeyAndOrderFront(nil);self.window = window;NSApp.activate(ignoringOtherApps:true)
    }
    func windowShouldClose(_ sender:NSWindow)->Bool {
        if session.active { session.status = "Use Stop build before closing this active session.";return false }
        session.saveDraft();NSApp.terminate(nil);return true
    }
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        guard session.active else { session.saveDraft();return .terminateNow }
        session.stop()
        Task { @MainActor in
            for _ in 0..<30 {
                try? await Task.sleep(nanoseconds:250_000_000)
                try? await session.refresh()
                if !session.active { sender.reply(toApplicationShouldTerminate:true);return }
            }
            session.status = "Could not confirm Stop. Check the local service before quitting."
            sender.reply(toApplicationShouldTerminate:false)
        }
        return .terminateLater
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool { true }
}
