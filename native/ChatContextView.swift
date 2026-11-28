import SwiftUI

@MainActor struct ChatContextSection: View {
    @ObservedObject var session: BuildSession
    var body: some View {
        DisclosureGroup("Use a Codex chat (optional)") {
            VStack(alignment:.leading,spacing:8) {
                Text("Bring in saved context from a chat in this project. Review or edit it before starting.").font(.caption).foregroundStyle(.secondary)
                TextField("Codex chat link or chat ID",text:$session.chatReference).textFieldStyle(.roundedBorder)
                    .disabled(session.importingChat)
                Toggle("Use as reference from another project",isOn:$session.referenceOnlyChat).font(.caption).disabled(session.importingChat)
                HStack {
                    Button(session.importingChat ? "Importing…" : "Import chat context") { session.importChat() }
                        .disabled(session.importingChat || session.chatReference.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    if session.importingChat { ProgressView().controlSize(.small) }
                }
                if !session.chatNotice.isEmpty { Text(session.chatNotice).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                Text("Context to include · \(session.chatContext.unicodeScalars.count)/12,000 characters").font(.caption)
                    .foregroundStyle(session.chatContext.unicodeScalars.count > 12000 ? Color.red : Color.secondary)
                TextEditor(text:$session.chatContext).frame(height:120).border(Color.secondary.opacity(0.25)).accessibilityLabel("Imported chat context")
                Text("You can also paste an excerpt here. Starting sends the reviewed text to the coding worker. It does not post to or continue the linked chat.").font(.caption).foregroundStyle(.secondary)
                if !session.chatContext.isEmpty || !session.chatReference.isEmpty {
                    Button("Remove chat context") { session.clearChat() }.disabled(session.importingChat)
                }
            }.padding(.top,8)
        }
    }
}
