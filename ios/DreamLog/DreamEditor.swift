import SwiftUI

// The prototype's capture screen: the title and text boxes, then date and mood; Save dream saves and closes. Title and text are edited
// together, as on a life note; a title left empty is named by the AI with the summary and tags, and a title of the user's own is
// never replaced. The microphone below the text box speaks into it on the phone (`Dictation`); the dream stays a text dream.
struct DreamEditorView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: DreamModel
    @State private var confirmingDelete = false
    @State private var confirmingDiscard = false
    @State private var confirmingClose = false
    @State private var dictation = Dictation()
    @FocusState private var textFocused: Bool
    let newEntry: Bool
    let presented: Bool

    // `presented` is the editor opened over a dream's screen: it starts editing and always offers Done.
    init(id: String, newEntry: Bool = false, presented: Bool = false, appending: String? = nil) {
        _model = State(initialValue: DreamModel(id: id, newEntry: newEntry, editing: presented, appending: appending))
        self.newEntry = newEntry
        self.presented = presented
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                if model.isLoading { ProgressView("Loading entry…") }
                if let error = model.error { ErrorCard(error) }
                if let draft = model.draft {
                    if model.isEditing { capture(draft) }
                    else if let dream = model.dream {
                        HStack(alignment: .firstTextBaseline) {
                            Hint([displayDate(dream.dreamDate), dream.mood.map { $0.rawValue.capitalized }].compactMap(\.self).joined(separator: " · "))
                            Spacer()
                            Button("Edit", systemImage: "pencil") { model.isEditing = true }.buttonStyle(.secondary)
                        }
                        Text(dream.text).font(.callout).textSelection(.enabled)
                    }
                } else if !model.isLoading {
                    Button("Try again") { Task { await model.load(app) } }.buttonStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .dreamPage()
        .page(header, aboveBar: false)
        .disabled(model.isSending)
        .confirmationDialog("Delete this journal entry and any draft on this phone? This cannot be undone.", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete entry", role: .destructive) { Task { await dictation.cancel(); await model.delete(app); if model.deleted { dismiss() } } }
        }
        .confirmationDialog("Revert changes to this journal entry?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
            Button("Revert changes", role: .destructive) { Task { await model.revert(app) } }
        }
        // The life note editor's Cancel: unsaved changes are saved, dropped, or kept for more editing.
        .confirmationDialog("This dream has unsaved changes.", isPresented: $confirmingClose, titleVisibility: .visible) {
            Button("Save and close") { saveAndClose() }
            Button("Discard", role: .destructive) { Task { await model.revert(app); if model.error == nil { dismiss() } } }
            Button("Keep editing", role: .cancel) {}
        }
        // Over a dream's screen only Done closes the editor, so its save finishes before that screen reads the dream again.
        .interactiveDismissDisabled(presented || model.isSending)
        .task { app.editing.insert(model.id); await model.load(app) }
        .onDisappear { Task { await dictation.finish(); app.recording = false; await model.close(app); app.editing.remove(model.id) } }
        .onChange(of: scenePhase) { _, phase in if phase != .active { Task { await dictation.finish(); await model.close(app) } } }
        // Delete my journal waits while the microphone is open (AppModel.isBusy).
        .onChange(of: dictation.phase) { _, phase in app.recording = phase != .idle }
    }

    private var title: String { model.draft?.title?.isEmpty == false ? model.draft!.title! : newEntry ? "New dream" : "Dream" }
    @ViewBuilder private var header: some View {
        if model.isEditing {
            Header(title) {
                BackButton { Task { await dictation.finish(); if await model.close(app) { dismiss() } } }
            } trailing: {
                if model.isSending { ProgressView() } else if !presented, let draft = model.draft {
                    // Over a dream's screen, Delete Dream stays on that screen (EGMUIUX S03).
                    Button { confirmingDelete = true } label: { Image(systemName: "trash").font(.system(size: 20)).foregroundStyle(Color.danger) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(draft.baseRevision == 0 && !draft.unconfirmed && model.dream == nil ? "Discard draft" : "Delete journal entry")
                }
            }
        } else {
            Header(title) {
                if newEntry || presented { BackButton(label: "Done") { dismiss() } } else { BackButton() }
            } trailing: { EmptyView() }
        }
    }

    @ViewBuilder private func capture(_ draft: Draft) -> some View {
        Eyebrow("Capture before it fades")
        Text("What do you remember?").font(.display)
        TextField("Title (optional)", text: Binding(get: { model.draft?.title ?? "" }, set: { value in
            model.change(app) { $0.title = value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : value }
        }))
        .font(.heading).field().accessibilityIdentifier("dreamTitle")
        TextEditor(text: Binding(get: { model.draft?.text ?? "" }, set: { value in model.change(app) { $0.text = value } }))
            .font(.callout).scrollContentBackground(.hidden)
            .frame(minHeight: 240).fixedSize(horizontal: false, vertical: true)
            .focused($textFocused)
            .disabled(dictation.phase != .idle)
            .accessibilityLabel("Journal text")
            .accessibilityIdentifier("journalText")
            .overlay(alignment: .topLeading) {
                if draft.text.isEmpty {
                    Text("A place, a feeling, a tiny detail…").font(.callout).foregroundStyle(Color.muted).padding(.top, 8).padding(.leading, 5).allowsHitTesting(false)
                }
            }
            .field()
        Hint("\(draft.text.unicodeScalars.count) / \(app.limits.maxDreamChars) characters")
        voiceInput(draft)
        LabeledRow("Date") {
            DatePicker("Date", selection: Binding(get: { journalDay(model.draft?.dreamDate ?? journalDate()) }, set: { value in model.change(app) { $0.dreamDate = journalDate(value) } }), displayedComponents: .date)
                .labelsHidden()
        }
        LabeledRow("Mood") {
            Picker("Mood", selection: Binding(get: { model.draft?.mood }, set: { value in model.change(app) { $0.mood = value } })) {
                Text("Not specified").tag(Mood?.none)
                ForEach(Mood.allCases.filter { $0 != .unknown }, id: \.self) { mood in Text(mood.rawValue.capitalized).tag(Optional(mood)) }
            }.labelsHidden()
        }
        TagSelectionControl(selectedIDs: draft.tagIds ?? [], initialTags: model.dream?.customTags ?? []) { ids in
            model.change(app) { $0.tagIds = ids }
            return true
        }
        if draft.unconfirmed { Hint("Not confirmed by the server yet") }
        if draft.conflict {
            VStack(alignment: .leading, spacing: 10) {
                Text("The stored entry changed").font(.heading)
                Button("Reload stored version") { Task { await model.load(app) } }.buttonStyle(.secondary)
                if model.conflictReloaded, let dream = model.dream {
                    Hint("Stored text")
                    Text(dream.text).font(.callout).textSelection(.enabled)
                    Button("Keep both") { model.keepBoth(app) }.buttonStyle(.secondary)
                    Button("Use my text") { Task { await model.useMyText(app) } }.buttonStyle(.secondary)
                    Button("Use the stored text", role: .destructive) { confirmingDiscard = true }.buttonStyle(.secondary)
                }
            }.card()
        } else if model.missing {
            Button("Save as a new journal entry") { Task { await model.saveAsNew(app) } }.buttonStyle(.secondary)
        }
        // Cancel and Save end the page as on a life note, below the same hairline (10 November 2026, replacing Revert and ✓ in the
        // header); ‹ still saves on the way out, as leaving always has.
        Rectangle().fill(Color.line).frame(height: 1).padding(.top, 8)
        HStack(spacing: 10) {
            Button("Cancel") { cancel() }.buttonStyle(.secondary).accessibilityIdentifier("cancelJournal")
            Button("Save dream") { saveAndClose() }.buttonStyle(.primary).disabled(!saveable(draft)).accessibilityIdentifier("saveDream")
        }.padding(.top, 8)
    }
    // A new dream with no text is only dropped on the way out, so it counts as nothing to save, as close() treats it.
    private func saveable(_ draft: Draft) -> Bool {
        draft.baseRevision != 0 || draft.unconfirmed || !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    // The prototype's record dock: the microphone in the middle; while listening Confirm above it, Cancel and Keyboard beside it.
    @ViewBuilder private func voiceInput(_ draft: Draft) -> some View {
        let listening = dictation.phase == .listening
        VStack(spacing: 6) {
            dockAction("Confirm", systemImage: "checkmark", shown: listening) { Task { await dictation.finish() } }
            HStack {
                dockAction("Cancel", systemImage: "xmark", shown: listening) { Task { await dictation.cancel() } }
                Spacer()
                Button {
                    Task {
                        if listening { await dictation.finish() } else {
                            textFocused = false
                            await dictation.start(after: model.draft?.text ?? "") { text in model.change(app) { $0.text = text } }
                        }
                    }
                } label: {
                    Image(systemName: "mic").font(.system(size: 30)).foregroundStyle(listening ? .white : Color.ink)
                        .frame(width: 84, height: 84)
                        .background(listening ? Color.danger : Color.soft, in: Circle())
                        .overlay(Circle().strokeBorder(listening ? Color.danger : Color.bubble))
                }
                .buttonStyle(.plain)
                .disabled(dictation.phase == .preparing || draft.conflict)
                .accessibilityLabel(listening ? "Stop voice input" : "Start voice input")
                .accessibilityIdentifier("voiceInput")
                Spacer()
                dockAction("Keyboard", systemImage: "keyboard", shown: listening) { Task { await dictation.finish(); textFocused = true } }
            }
            Hint(dictation.phase == .listening ? "Listening…" : dictation.phase == .preparing ? "Preparing voice input…" : "Tap to speak")
            if let error = dictation.error { Text(error).font(.caption).foregroundStyle(Color.danger) }
        }
        .frame(maxWidth: 340).frame(maxWidth: .infinity)
    }
    private func dockAction(_ title: String, systemImage: String, shown: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) { Image(systemName: systemImage).font(.system(size: 22)); Text(title).font(.caption2) }.frame(width: 70, height: 60)
        }
        .buttonStyle(.plain).foregroundStyle(Color.sage)
        .opacity(shown ? 1 : 0).disabled(!shown).accessibilityHidden(!shown)
    }
    private func cancel() {
        Task {
            await dictation.finish()
            guard let draft = model.draft else { return }
            if draft.unsent && saveable(draft) { confirmingClose = true } else if await model.close(app) { dismiss() }
        }
    }
    private func saveAndClose() { Task { await dictation.finish(); if await model.close(app) { dismiss() } } }
}
