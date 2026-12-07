import SwiftUI
import Observation

@Observable
final class DiscussionModel {
    let dreamId: String
    var conversation: Conversation?
    var pending: PendingTurn?
    var streamingText = ""
    var contextRestarted = false
    var turnError: APIError?
    var error: String?
    var isRestarting = false
    var answeredOffers: Set<String> = []
    // Facts the AI wrote during this visit, and messages whose fact could not be written, which fall back to the message text.
    var facts: [String: String] = [:]
    var factFailed: Set<String> = []
    private var epoch: Int?
    private var changes = 0
    private var turn: Task<Void, Never>?
    init(dreamId: String) { self.dreamId = dreamId }
    var turnInProgress: Bool { pending?.state == .sending }
    var discussionOff: Bool { turnError?.code == "not_permitted" }
    var canRestart: Bool { !turnInProgress && !isRestarting && conversation?.messages.contains { $0.state == .ok } == true }
    // A last message the user wrote whose reply was removed or never sent after a restart cannot be requested again (discussion logic 1).
    var replyRemoved: Bool { conversation?.messages.last.map { $0.role == .user && $0.state == .stale } ?? false }
    private func current(_ app: AppModel) -> Bool { epoch == app.journalEpoch && !app.deleting && app.noticeSeen }

    func load(_ app: AppModel) async {
        guard !turnInProgress, !isRestarting, app.noticeSeen, !app.deleting, let client = app.client else { return }
        epoch = app.journalEpoch
        answeredOffers = app.answeredOffers
        let started = changes
        let result = await client.loadConversation(dreamId)
        // A read that started before the last change is dropped, so it cannot replace that change's result (wiki 4.4.6, rule 6).
        guard current(app), started == changes, !turnInProgress else { return }
        switch result {
        case let .success(value):
            conversation = value; error = nil
            // A message whose reply never arrived, also after the app was closed, can be requested again (discussion logic 1).
            pending = value.messages.last.flatMap { $0.role == .user && $0.state == .ok ? PendingTurn(messageId: $0.id, text: $0.text, state: .failed) : nil }
        case let .failure(failure): error = failure.message
        }
    }
    func send(_ app: AppModel, text: String) async { await start(app, messageID: newID(), text: text) }
    func requestAgain(_ app: AppModel) async {
        guard let pending, pending.state != .sending else { return }
        await start(app, messageID: pending.messageId, text: pending.text)
    }
    // Leaving the screen ends the request; nothing of the reply is saved and the message can be requested again (discussion logic 4).
    func cancel() { turn?.cancel() }
    // The turn runs in its own task, so leaving the screen can cancel it while a caller still waits for its end.
    private func start(_ app: AppModel, messageID: String, text: String) async {
        guard !turnInProgress, !isRestarting, let client = app.client else { return }
        if epoch == nil { epoch = app.journalEpoch }
        changes += 1
        pending = PendingTurn(messageId: messageID, text: text, state: .sending)
        streamingText = ""; turnError = nil; contextRestarted = false
        turn = Task {
            app.streamInProgress = true
            defer { app.streamInProgress = false }
            for await event in client.sendTurn(dreamId, messageID: messageID, text: text) {
                guard current(app) else { return }
                switch event {
                case let .start(restarted): contextRestarted = restarted
                case let .delta(piece): streamingText += piece
                case let .done(value): receive(value); pending = nil
                case let .failed(failure):
                    streamingText = ""
                    if failure.code == "turn_in_progress" { pending?.state = .stillWorking } else { pending?.state = .failed; turnError = failure }
                }
            }
            if pending?.state == .sending { pending?.state = .failed; turnError = .interrupted; streamingText = "" }
        }
        await turn?.value
    }
    private func receive(_ value: TurnDone) {
        // After Request again the user's message is already listed, so a returned message replaces its own ID, never adds twice.
        var messages = conversation?.messages ?? []
        for message in [value.userMessage, value.message] {
            if let index = messages.firstIndex(where: { $0.id == message.id }) { messages[index] = message } else { messages.append(message) }
        }
        conversation = Conversation(dreamId: dreamId, goal: conversation?.goal, messages: messages, corrections: conversation?.corrections ?? [], analysisWithheld: conversation?.analysisWithheld ?? false, memories: conversation?.memories ?? [])
        streamingText = ""
    }
    func restart(_ app: AppModel) async {
        guard canRestart, let client = app.client else { return }
        if epoch == nil { epoch = app.journalEpoch }
        isRestarting = true; changes += 1
        defer { isRestarting = false }
        let result = await client.restartConversation(dreamId)
        guard current(app) else { return }
        switch result {
        case let .success(value): conversation = value; pending = nil; contextRestarted = false; error = nil
        case let .failure(failure): error = failure.message
        }
    }
    // Attaching affects the next turn; detaching a note a reply was given returns the discussion with its messages stale.
    func attach(_ app: AppModel, memoryID: String, detaching: Bool = false) async {
        guard !isRestarting, let client = app.client else { return }
        if epoch == nil { epoch = app.journalEpoch }
        changes += 1
        let result = detaching ? await client.detachNote(dreamId, memoryID: memoryID) : await client.attachNote(dreamId, memoryID: memoryID)
        guard current(app) else { return }
        switch result {
        case let .success(value):
            // A reply still streaming keeps its place; the returned messages cannot contain it yet.
            conversation = turnInProgress ? Conversation(dreamId: value.dreamId, goal: value.goal, messages: conversation?.messages ?? value.messages, corrections: value.corrections, analysisWithheld: value.analysisWithheld, memories: value.memories) : value
            error = nil
        case let .failure(failure): error = failure.message
        }
    }
    // The newest reply in use points at one action on the message it answers, until that hint is taken or dismissed (discussion logic 6).
    var offer: (messageId: String, offer: Offer, replyId: String)? {
        guard let reply = conversation?.messages.last(where: { $0.role == .assistant }), reply.state == .ok, let offer = reply.offer, offer != .unknown,
              let messageId = reply.replyTo, !answeredOffers.contains(reply.id) else { return nil }
        return (messageId, offer, reply.id)
    }
    func writeFact(_ app: AppModel, messageID: String) async {
        guard facts[messageID] == nil, !factFailed.contains(messageID), let client = app.client else { return }
        let result = await client.writeFact(dreamId, messageID: messageID)
        guard current(app) else { return }
        switch result {
        case let .success(fact): facts[messageID] = fact
        // A card that left the screen cancels its request; it asks again when it returns rather than falling back for good.
        case let .failure(failure): if !Task.isCancelled, failure != .interrupted { factFailed.insert(messageID) }
        }
    }
    func answerOffer(_ app: AppModel, replyId: String) {
        app.answerOffer(replyId)
        answeredOffers.insert(replyId)
    }
}

// A message the user wrote, handed to the life-note editor or the dream editor; nothing is saved until that editor saves.
struct Handoff: Identifiable {
    let id = newID()
    let text: String
    let toDream: Bool
}

// The prototype's conversation screen: "Reflect together", the thread, and the composer "Ask about this dream…".
struct DiscussionView: View {
    @Environment(AppModel.self) private var app
    @State private var model: DiscussionModel
    @State private var message = ""
    @State private var confirmingRestart = false
    @State private var handoff: Handoff?
    @State private var choosingNote = false
    @State private var dreamTitle: String
    let dreamId: String

    init(dreamId: String, title: String) {
        self.dreamId = dreamId
        _model = State(initialValue: DiscussionModel(dreamId: dreamId))
        _dreamTitle = State(initialValue: title)
    }
    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    Eyebrow("Reflect together")
                    if let error = model.error { ErrorCard(error) { Task { await model.load(app) } } }
                    if model.conversation?.analysisWithheld == true { Hint("This dream's analysis is not given to the AI in this discussion.") }
                    if model.conversation?.messages.contains(where: { $0.state == .stale }) == true { Hint("Dimmed messages are no longer sent to the AI.") }
                    ChatBubble(text: "What would you like to explore about this dream?", user: false)
                    ForEach(model.conversation?.messages ?? []) { row($0) }
                    offerCard
                    if let pending = model.pending, model.conversation?.messages.contains(where: { $0.id == pending.messageId }) != true {
                        ChatBubble(text: pending.text, user: true)
                    }
                    if model.contextRestarted { Hint("This reply starts afresh: earlier messages were not sent.") }
                    if !model.streamingText.isEmpty { ChatBubble(text: model.streamingText, user: false) }
                    pendingBlock
                    if model.replyRemoved { Hint("The reply to this message is no longer available.") }
                    Color.clear.frame(height: 1).id("end")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
            .onChange(of: model.streamingText) { reader.scrollTo("end", anchor: .bottom) }
            .onChange(of: model.conversation?.messages.count) { reader.scrollTo("end", anchor: .bottom) }
            // The fact card grows when its sentence arrives, after the reply that brought it has already scrolled into view.
            .onChange(of: model.facts.count + model.factFailed.count) { reader.scrollTo("end", anchor: .bottom) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        .dreamPage()
        .page(Header(dreamTitle, leading: { BackButton() }, trailing: {
            if model.canRestart { Button("Start afresh") { confirmingRestart = true }.buttonStyle(.quiet) }
            HomeButton()
        }), aboveBar: false)
        .task { await model.load(app) }
        .reloadable { await model.load(app) }
        .onChange(of: app.refreshes) { Task { await model.load(app) } }
        .onDisappear { model.cancel() }
        .confirmationDialog("Earlier messages stay on this screen and are no longer sent to the AI service.", isPresented: $confirmingRestart, titleVisibility: .visible) {
            Button("Start afresh") { Task { await model.restart(app) } }
        }
        .sheet(isPresented: $choosingNote) {
            NotePicker(attached: Set(model.conversation?.memories.map(\.id) ?? [])) { id in Task { await model.attach(app, memoryID: id) } }
        }
        .sheet(item: $handoff, onDismiss: { app.refreshes += 1 }) { handoff in
            NavigationStack {
                if handoff.toDream { DreamEditorView(id: dreamId, presented: true, appending: handoff.text) }
                else { NoteEditorView(id: handoff.id, newEntry: true, text: handoff.text) }
            }
        }
    }

    @ViewBuilder private func row(_ message: Message) -> some View {
        VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 4) {
            ChatBubble(text: message.text, user: message.role == .user).opacity(message.state == .stale ? 0.55 : 1)
            if message.role != .user, !message.context.isEmpty {
                DisclosureGroup("Sources") {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(message.context) { entry in Hint(entry.available ? entry.name : "\(entry.name) · changed since") }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.font(.caption).foregroundStyle(Color.muted).padding(.trailing, 25)
            }
        }.frame(maxWidth: .infinity, alignment: message.role == .user ? .trailing : .leading)
    }

    // Both actions on every message the user wrote (wiki 4.6.6, rule 2); the model's offer only points at one of them.
    // The prototype's "A fact from this discussion" card under the newest reply; it waits while a turn is under way, and a
    // message no longer sent to the AI is not offered. As in the prototype it has no Not now: the next reply replaces it.
    @ViewBuilder private var offerCard: some View {
        if model.pending == nil, model.streamingText.isEmpty, let offered = model.offer,
           let message = model.conversation?.messages.first(where: { $0.id == offered.messageId && $0.state == .ok }) {
            let toLife = offered.offer == .rememberInProfile
            // A dream detail keeps the user's words; a life fact is the AI's sentence, or the message itself if it could not be written.
            let text = toLife ? message.fact ?? model.facts[message.id] ?? (model.factFailed.contains(message.id) ? message.text : nil) : message.text
            VStack(alignment: .leading, spacing: 4) {
                Eyebrow(toLife ? "New fact" : "New detail")
                if let text {
                    Text(text).font(.system(.callout, design: .serif)).padding(.bottom, 6)
                    // A life fact opens the note editor, where it can still be discarded; it is its own note, never part of the
                    // dream, so its card has that one action (6 December 2026). A dream detail keeps Add to Life notes at hand
                    // too: the model only guesses, and a message about waking life offered as a dream detail is still kept as a
                    // note, in the user's own words.
                    HStack(spacing: 10) {
                        if toLife { Button("Add to Life notes") { take(text, toDream: false, offered: offered) }.buttonStyle(.secondary).font(.callout).lineLimit(1).fixedSize() }
                        else {
                            Button("Add to dream") { take(text, toDream: true, offered: offered) }.buttonStyle(.secondary).font(.callout).lineLimit(1).fixedSize()
                            Button("Add to Life notes") { take(message.text, toDream: false, offered: offered) }.buttonStyle(.quiet).font(.callout).lineLimit(1).fixedSize()
                        }
                    }
                } else { ProgressView().padding(.vertical, 6) }
            }
            .padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.card, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.line))
            // Discard puts the card away without opening anything; the next reply would have replaced it anyway.
            .overlay(alignment: .topTrailing) {
                Button { model.answerOffer(app, replyId: offered.replyId) } label: { Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(Color.muted).padding(12) }
                    .buttonStyle(.plain).accessibilityLabel("Discard")
            }
            .padding(.trailing, 25)
            .accessibilityElement(children: .contain)
            .task(id: message.id) { if toLife, message.fact == nil { await model.writeFact(app, messageID: message.id) } }
        }
    }
    private func take(_ text: String, toDream: Bool, offered: (messageId: String, offer: Offer, replyId: String)?) {
        if let offered { model.answerOffer(app, replyId: offered.replyId) }
        handoff = Handoff(text: text, toDream: toDream)
    }

    @ViewBuilder private var pendingBlock: some View {
        if let pending = model.pending {
            switch pending.state {
            case .sending: if model.streamingText.isEmpty { ProgressView().padding(.vertical, 4) }
            case .stillWorking:
                Hint("A reply to this message is still being written.")
                Button("Check again") { Task { await model.load(app) } }.buttonStyle(.secondary)
            case .failed:
                Text(model.turnError.map(turnFailureText) ?? "No reply arrived for this message.").font(.callout)
                if !model.discussionOff { Button("Request again") { Task { await model.requestAgain(app) } }.buttonStyle(.secondary) }
                Hint(dangerLine)
            }
        }
    }

    private var composer: some View {
        let length = message.unicodeScalars.count
        let blank = message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 4) {
            if model.discussionOff { Hint("Discussion is off for this dream.") } else {
                HStack(alignment: .bottom, spacing: 7) {
                    // The prototype's + left of the field attaches a life note (Re-Design, Life notes 2).
                    Button { choosingNote = true } label: { Image(systemName: "plus") }
                        .buttonStyle(.secondary).accessibilityLabel("Add a life note").accessibilityIdentifier("attachNote")
                        .disabled(app.me?.useHistory != true || (model.conversation?.memories.count ?? 0) >= app.limits.maxAttachedMemories || model.conversation == nil)
                    TextField("Ask about this dream…", text: $message, axis: .vertical).lineLimit(1...5).field().accessibilityLabel("Message")
                    Button { let text = message; message = ""; Task { await model.send(app, text: text) } } label: { Image(systemName: "arrow.up") }
                        .buttonStyle(.primary).accessibilityLabel("Send message")
                        .disabled(blank || length > app.limits.maxMessageChars || model.turnInProgress || model.isRestarting || model.pending?.state == .stillWorking)
                }
                if length > app.limits.maxMessageChars { Hint("\(length) / \(app.limits.maxMessageChars) characters") }
                attachedNotes
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        // The shell's bar does not inset pages inside a NavigationStack, so the composer sits above it itself.
        .padding(.bottom, app.barHeight)
        .background(Color.paper.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(Color.line).frame(height: 1) }
    }
}

extension DiscussionView {
    // Re-Design, Life notes 2: the + beside the message field attaches a life note to the whole discussion; its chips sit below.
    var attachedNotes: some View {
        let notes = model.conversation?.memories ?? []
        return Wrap(spacing: 7) {
            ForEach(notes) { note in
                Button { Task { await model.attach(app, memoryID: note.id, detaching: true) } } label: {
                    HStack(spacing: 4) { Text(note.label).strikethrough(!note.allowAnalysis); Image(systemName: "xmark").imageScale(.small) }
                        .font(.caption).foregroundStyle(note.allowAnalysis ? Color.ink : Color.muted)
                        .padding(.horizontal, 10).padding(.vertical, 5).background(Color.soft, in: Capsule())
                }.buttonStyle(.plain).accessibilityLabel("Remove \(note.label)")
            }
        }
    }
}

// Lists the notes that can be given to the AI; picking one attaches it and closes the sheet.
struct NotePicker: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var model = NotesModel()
    let attached: Set<String>
    let choose: (String) -> Void
    var body: some View {
        let notes = model.items.filter { $0.allowAnalysis && !attached.contains($0.id) }
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 13) {
                    if let error = model.error { ErrorCard(error) { Task { await model.load(app) } } }
                    if notes.isEmpty && !model.isLoading && model.error == nil { EmptyCard("No notes to add") }
                    ForEach(notes) { note in Button { choose(note.id); dismiss() } label: { NoteCard(note: note) }.buttonStyle(.plain) }
                    if model.hasMore { Button("Load more") { Task { await model.load(app, more: true) } }.buttonStyle(.secondary).disabled(model.isLoading) }
                    if model.isLoading { ProgressView().frame(maxWidth: .infinity) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
            .dreamPage()
            .page(Header("Add a life note", leading: { Button("Cancel") { dismiss() }.buttonStyle(.quiet) }, trailing: { EmptyView() }), aboveBar: false)
            .task { await model.load(app) }
        }
    }
}

// The prototype's chat bubbles: the AI's on the left in soft green, the user's indented on the right.
struct ChatBubble: View {
    let text: String
    let user: Bool
    var body: some View {
        Text(text).font(.callout).textSelection(.enabled)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(user ? Color.line : Color.soft, in: RoundedRectangle(cornerRadius: 18))
            .padding(user ? .leading : .trailing, user ? 40 : 25)
            .frame(maxWidth: .infinity, alignment: user ? .trailing : .leading)
    }
}
