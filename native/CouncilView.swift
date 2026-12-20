import SwiftUI

private struct CouncilRound: Decodable {
    struct Group: Decodable, Identifiable {
        struct Agent: Decodable, Identifiable {
            struct Proposal: Decodable { let title, idea: String }
            struct Review: Decodable { let choice, strength, concern: String }
            struct Vote: Decodable {
                let choice: String?
                let ranking: [String]?
                let reason: String
                var preferences: [String] { ranking ?? [choice].compactMap { $0 } }
            }
            let id, role: String
            let points: Int
            let proposal: Proposal?
            let review: Review?
            let vote: Vote?
            let votes: Int?
        }
        let name, focus: String
        let agents: [Agent]
        let winner: String?
        let margin: Int?
        struct Count: Decodable {
            struct Transfer: Decodable { let voter, source, target: String }
            let counts: [String:Int]
            let eliminated: [String]
            let transfers: [Transfer]
            let tiebreak: Bool
        }
        let rounds: [Count]?
        func role(_ key: String) -> String { agents.first { $0.id == key }?.role ?? key }
        var id: String { name }
    }
    let id, stage, message: String
    let completed: Int
    let groups: [Group]
    var finished: Bool { ["complete","failed","stopped"].contains(stage) }
    var count: Int { groups.reduce(0) { $0 + $1.agents.count } }
}

struct CouncilLauncher: View {
    @ObservedObject var session: BuildSession
    @State private var presented = false
    var body: some View {
        HStack {
            Button { presented = true } label: {
                Label("Agent Council", systemImage:"person.3.sequence.fill")
            }.disabled(session.client == nil)
            Text("Compare directions before building.").font(.caption).foregroundStyle(.secondary)
        }
        .sheet(isPresented:$presented) {
            if let client = session.client {
                CouncilView(session:session, client:client, original:session.goal)
            }
        }
    }
}

@MainActor struct CouncilView: View {
    @ObservedObject var session: BuildSession
    let client: ServiceClient?
    let original: String
    var savedReplay = false
    @Environment(\.dismiss) private var dismiss
    @State private var count = 3
    @State private var round: CouncilRound?
    @State private var selection = [String:String]()
    @State private var running = false
    @State private var stopping = false
    @State private var error = ""
    @State private var preview = false
    @State private var exampleStep = 0
    @State private var filter = ""
    var rankedDemo: Bool { round?.id == "ranked-example" }
    var example: Bool { rankedDemo || round?.id == "pizza-example" }
    var step: Int { example ? exampleStep : stages.firstIndex(of:round?.stage ?? "mapping") ?? -1 }
    private var visibleGroups: [CouncilRound.Group] {
        (round?.groups ?? []).filter { filter.isEmpty || filter == $0.name }
    }
    @State private var polling: Task<Void,Never>?
    typealias Theme = PromptAidTheme
    let stages = ["mapping","proposing","discussing","voting","complete"]
    let labels = ["Categories","Proposals","Meeting","Vote","Decision"]
    var complete: Bool { round?.stage == "complete" && (!example || exampleStep == 4) }
    var directions: [String] {
        (round?.groups ?? []).compactMap { group in
            let id = selection[group.name] ?? group.winner
            guard let proposal = group.agents.first(where:{$0.id == id})?.proposal else { return nil }
            return "• \(group.name) — \(proposal.title)\n\(proposal.idea)"
        }
    }
    var draft: String { (example ? "I want to create a website for a pizza shop" : original) + "\n\nSelected directions (preserve all original requirements):\n" + directions.joined(separator:"\n\n") }
    var ready: Bool { complete && directions.count == round?.groups.count }

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Label("Agent Council",systemImage:"person.3.fill").font(.title2.bold())
                Spacer()
                if let r = round, r.count > 0 {
                    Text("\(r.groups.count) \(r.groups.count == 1 ? "category" : "categories")  ·  \(r.count) agents").foregroundStyle(Theme.purple)
                }
                Button("Close") { dismiss() }.disabled(running)
            }
            Text(example ? "Example · I want to create a website for a pizza shop" : original.isEmpty ? "Enter a build goal or explore the recorded example." : original).lineLimit(2).foregroundStyle(Theme.muted).textSelection(.enabled)
            if savedReplay && round == nil {
                Text(error.isEmpty ? "Opening saved example…" : "The saved example could not be opened.")
            } else if round == nil && !running {
                setup
            } else {
                stagesView
                if let r = round, (r.groups.count > 1 || rankedDemo), !preview {
                    HStack {
                        Picker("Show",selection:$filter) {
                            Text("All categories").tag("")
                            ForEach(r.groups) { g in
                                Text(g.name + (complete && g.margin == 0 && selection[g.name] == nil ? " · Tie" : "")).tag(g.name)
                            }
                        }.frame(maxWidth:280)
                        Spacer()
                        if example { Text(rankedDemo ? "Illustrative ballots · no usage or points" : "Recorded run · no usage or points").font(.caption).foregroundStyle(Theme.muted) }
                    }
                }
                if let r = round, !r.message.isEmpty { Text(r.message).foregroundStyle(Theme.tangerine) }
                ScrollView {
                    VStack(alignment:.leading,spacing:18) {
                        if preview {
                            Text(draft).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                        } else {
                            ForEach(visibleGroups) { group in category(group) }
                        }
                    }.padding(3)
                }
            }
            if !error.isEmpty { Text(error).foregroundStyle(Theme.tangerine).textSelection(.enabled) }
            Spacer(minLength:0)
            Divider()
            if !savedReplay || round != nil { controls }
        }
        .padding(22).frame(width:760,height:590).background(Theme.canvas)
        .interactiveDismissDisabled(running)
        .onAppear {
            guard savedReplay, round == nil else { return }
            do {
                let url = URL(fileURLWithPath:CommandLine.arguments[0]).resolvingSymlinksInPath()
                    .deletingLastPathComponent().deletingLastPathComponent()
                    .appendingPathComponent("Resources/council-ranked.json")
                let saved = try JSONDecoder().decode(CouncilRound.self,from:Data(contentsOf:url))
                guard saved.id == "ranked-example" else { throw CocoaError(.fileReadCorruptFile) }
                exampleStep = 3
                round = saved
            } catch { self.error = error.localizedDescription }
        }
        .onDisappear { polling?.cancel() }
    }

    var setup: some View {
        VStack(alignment:.leading,spacing:17) {
            Text("How many perspectives per category?").font(.headline)
            Picker("Agents",selection:$count) {
                ForEach(2...7,id:\.self) { n in Text("\(n)").tag(n) }
            }.pickerStyle(.segmented).labelsHidden()
            Text("For two categories, \(2*count) agents propose ideas and review each other’s work. Each ranks the eligible proposals. If nobody has a majority, votes move from eliminated ideas to the next remaining choice.")
            Text("The winning margin earns points for future selection. You resolve any remaining ties. Scores stay on this Mac.")
            Text("Uses your signed-in Codex account. Sends the goal, constraints and success criteria only. Up to five categories and \(1+15*count) model calls. No project files change.").font(.callout).foregroundStyle(Theme.muted)
        }.padding(22).frame(maxWidth:.infinity,alignment:.leading).background(Theme.surface,in:RoundedRectangle(cornerRadius:14))
    }

    var stagesView: some View {
        let index = step
        return VStack(alignment:.leading,spacing:10) {
            HStack(spacing:6) {
                ForEach(labels.indices,id:\.self) { i in
                    VStack(alignment:.leading,spacing:7) {
                        Capsule().fill(i <= index ? Theme.gold : Theme.border).frame(height:4)
                        Text(labels[i]).font(.callout.weight(.medium)).foregroundStyle(i == index ? Theme.gold : Theme.muted)
                    }
                }
            }
            if running {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(stopping ? "Stopping…" : index <= 0 ? "Finding the decisions in your goal…" : "\(round?.completed ?? 0) of \(round?.count ?? 0) contributions received")
                }.font(.caption)
            }
        }
    }

    private func category(_ g: CouncilRound.Group) -> some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Text(g.name).font(.title3.bold())
                Spacer()
                if complete, let margin = g.margin {
                    Text(margin == 0 ? "Tie · choose a direction" : (example ? "Example +\(margin) pts" : "Winner +\(margin) pts"))
                        .foregroundStyle(Theme.gold).font(.callout.bold())
                }
            }
            Text(g.focus).foregroundStyle(Theme.muted)
            if (complete || step == 3), let rounds = g.rounds {
                RunoffView(group:g, rounds:rounds)
            }
            if example && step == 0 {
                Text(g.agents.map { $0.role }.joined(separator:"   /   ")).foregroundStyle(Theme.purple)
            } else {
                ForEach(g.agents) { a in agent(a,g) }
            }
            if (!example || step >= 3) && g.agents.contains(where:{$0.vote != nil}) {
                DisclosureGroup("Ballots and reasons") {
                    ForEach(g.agents) { a in
                        if let vote = a.vote {
                            let recipient = vote.preferences.map { g.role($0) }.joined(separator:" › ")
                            Text("**\(a.role) → \(recipient)**  \(vote.reason)").frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,3)
                        }
                    }
                }.font(.callout)
            }
        }
    }

    private func agent(_ a: CouncilRound.Group.Agent, _ g: CouncilRound.Group) -> some View {
        let selected = (selection[g.name] ?? g.winner) == a.id
        let reviewer = g.agents.first(where:{$0.review?.choice == a.id})
        let votes = a.votes ?? g.agents.filter { $0.vote?.preferences.first == a.id }.count
        return VStack(alignment:.leading,spacing:8) {
            HStack {
                Text(a.id + "  ·  " + a.role).font(.headline).foregroundStyle(Theme.purple)
                Text("\(a.points + (complete && !example && a.id == g.winner ? g.margin ?? 0 : 0)) pts").font(.caption).foregroundStyle(Theme.muted)
                Spacer()
                if complete && a.id == g.winner { Image(systemName:"crown.fill").foregroundStyle(Theme.gold).accessibilityLabel("Vote winner") }
                if complete || step == 3 {
                    ProgressView(value:Double(votes),total:Double(g.agents.count)).tint(Theme.gold).frame(width:86)
                    Text("\(votes)/\(g.agents.count)").monospacedDigit()
                }
                if complete {
                    Button(selected ? "Selected" : "Choose") { selection[g.name] = a.id }.disabled(selected)
                }
            }
            if let p = a.proposal {
                Text(p.title).bold()
                Text(p.idea).textSelection(.enabled)
            } else { Text("Awaiting proposal").foregroundStyle(Theme.muted) }
            if (!example || step >= 2), let reviewer, let review = reviewer.review {
                Divider()
                Text("Feedback from \(reviewer.role)").font(.caption.bold()).foregroundStyle(Theme.muted)
                Label(review.strength,systemImage:"plus.circle").foregroundStyle(Color.mint)
                Label(review.concern,systemImage:"minus.circle").foregroundStyle(Theme.tangerine)
            }
        }.padding(13).frame(maxWidth:.infinity,alignment:.leading)
        .background(Theme.surface,in:RoundedRectangle(cornerRadius:12))
        .overlay(RoundedRectangle(cornerRadius:12).stroke(selected ? Theme.gold : Theme.border))
    }

    var controls: some View {
        HStack {
            if example {
                if savedReplay {
                    Button("Restart replay") { exampleStep = 0; selection = [:]; preview = false; filter = "" }
                } else {
                    Button("Back to setup") { round = nil; selection = [:]; filter = ""; preview = false }
                }
                Spacer()
                Button("Previous") { exampleStep -= 1; preview = false; selection = [:] }.disabled(exampleStep == 0)
                if exampleStep < 4 {
                    Button("Next · " + labels[min(4,exampleStep+1)]) { exampleStep += 1 }.buttonStyle(.borderedProminent)
                } else {
                    Button(preview ? "Back to votes" : "Preview goal") { preview.toggle() }.disabled(!ready)
                }
            } else if running {
                Text("You can stop before scoring.").foregroundStyle(Theme.muted)
                Spacer()
                Button("Stop council",role:.destructive) { stop() }.disabled(stopping || round == nil)
            } else if complete {
                Button(preview ? "Back to votes" : "Preview goal") { preview.toggle() }.disabled(!ready)
                Spacer()
                if !ready { Text("Resolve tied categories first.").foregroundStyle(Theme.gold) }
                if draft.unicodeScalars.count > 12000 { Text("Goal exceeds 12,000 characters.") }
                Button("Use in goal") {
                    session.approved = false
                    session.goal = draft
                    session.saveDraft()
                    dismiss()
                }.buttonStyle(.borderedProminent).disabled(!ready || draft.unicodeScalars.count > 12000 || original != session.goal)
            } else if let r = round, !r.finished {
                Button("Reconnect") { observe(r.id) }
                Button("Stop council") { stop() }
            } else {
                if round == nil {
                    Button("Pizza shop replay") { loadDemo("/council-example") }
                    Button("Try ranked voting") { loadDemo("/council-ranked-example") }
                }
                if round != nil { Button("Change settings") { round = nil; error = "" } }
                Spacer()
                Button(round == nil ? "Start council" : "Try again") { observe(nil) }.buttonStyle(.borderedProminent).disabled(original.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }
    }

    func loadDemo(_ path: String) {
        guard let client else { return }
        running = true; error = ""; exampleStep = path == "/council-example" ? 0 : 3; filter = ""
        polling = Task {
            defer { running = false }
            do { round = try await client.request(path) }
            catch { self.error = error.localizedDescription }
        }
    }

    func observe(_ existing: String?) {
        guard let client else { return }
        running = true
        error = ""
        if existing == nil { round = nil; selection = [:]; filter = "" }
        polling = Task {
            defer { running = false; stopping = false }
            do {
                if existing == nil {
                    round = try await client.request("/councils",method:"POST",body:[
                        "goal":original,"count":count,"constraints":session.constraints,"criteria":session.successCriteria])
                }
                while let r = round, !r.finished {
                    try await Task.sleep(nanoseconds:700_000_000)
                    round = try await client.request("/councils/"+r.id)
                }
            } catch { self.error = error.localizedDescription }
        }
    }

    func stop() {
        guard let client, let r = round else { return }
        stopping = true
        Task {
            do {
                let _: CouncilRound = try await client.request("/councils/"+r.id+"/stop",method:"POST")
                if !running { observe(r.id) }
            } catch { stopping = false; self.error = error.localizedDescription }
        }
    }
}

private struct RunoffView: View {
    typealias Theme = PromptAidTheme
    let group: CouncilRound.Group
    let rounds: [CouncilRound.Group.Count]
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Label("Ranked choice",systemImage:"list.number").bold()
                Spacer()
                Text("\(group.agents.count / 2 + 1) votes for a majority").font(.caption)
            }
            ForEach(rounds.indices,id:\.self) { i in
                let round = rounds[i]
                Divider()
                HStack(alignment:.top,spacing:12) {
                    Text("Round \(i+1)").font(.callout.bold()).foregroundStyle(Theme.purple)
                    VStack(alignment:.leading,spacing:4) {
                        Text(group.agents.compactMap { a in
                            round.counts[a.id].map { "\(a.role) \($0)" }
                        }.joined(separator:"   ·   ")).monospacedDigit()
                        ForEach(round.transfers.indices,id:\.self) { j in
                            let t = round.transfers[j]
                            Text("\(group.role(t.voter))’s ballot moved from \(group.role(t.source)) to \(group.role(t.target)).")
                                .foregroundStyle(Color.mint)
                        }
                        if !round.eliminated.isEmpty {
                            Text("Eliminated " + round.eliminated.map { group.role($0) }.joined(separator:", ") +
                                 (round.tiebreak ? " after comparing lower preferences" : "")).foregroundStyle(Theme.muted)
                        } else if let winner = group.winner {
                            Text(group.role(winner) + " reached a majority.").foregroundStyle(Theme.gold).bold()
                        } else {
                            Text("Unresolved tie. Choose a direction in Decision.").foregroundStyle(Theme.gold)
                        }
                    }
                }.font(.callout)
            }
        }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
            .background(Theme.field,in:RoundedRectangle(cornerRadius:12))
    }
}
