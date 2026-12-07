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
    private var dictation: Dictation { app.dictation }
    @State private var cancelling = false
    @State private var micFrame = CGRect.zero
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
                // Loading and the last error show together: a reload may still carry the error before it.
                if model.isLoading { ProgressView("Loading entry…") }
                if let error = model.error { ErrorCard(error) }
                // The page reads only the draft: a new dream is an empty draft, and a saved dream becomes `Draft(dream:)` in `receive()`.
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
        .overlay { if dictation.phase != .idle { RecordingOverlay(zone: cancelZone(above: micFrame), cancelling: cancelling, text: nil) } }
        .coordinateSpace(name: recordingSpace)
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
        // While a request is in flight the sheet stays, so its result still has a page to land on.
        .interactiveDismissDisabled(presented || model.isSending)
        // `app.editing` tells `JournalModel.sendQueued` to leave this dream alone, so the editor and the background resend never save
        // the same draft.
        .task {
            app.editing.insert(model.id); dictation.prewarm()
            // An editor in a tab's stack (a queued draft) is the one page a bar tap or ⌂ could leave with changes undecided, so it
            // tells the shell how to save or discard them first; a sheet covers the bar and needs no such guard (6 December 2026).
            if !(presented || newEntry) {
                app.editorGuard = AppModel.EditorGuard(unsent: { model.draft?.unsent == true }) { discarding in
                    if discarding { await model.revert(app) } else { await model.close(app) }
                }
            }
            await model.load(app)
        }
        // Leaving commits by default; once the editor is unregistered, the background resend may take over a draft whose save failed.
        .onDisappear { if !(presented || newEntry) { app.editorGuard = nil }; Task { await dictation.finish(); app.recording = false; await model.close(app); app.editing.remove(model.id) } }
        // Backgrounding commits too, as the system may kill the app; the draft is already in SQLite, so a failed commit is resent on
        // the next Journal load.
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

    // Every input goes through `model.change`, never a direct `$model.draft` binding, so each keystroke is marked unsent and written
    // to SQLite before anything else happens.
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
        // Counted in Unicode scalars to match the backend's Python `len()`, so a text the phone accepts is not refused by the server.
        Hint("\(draft.text.unicodeScalars.count) / \(app.limits.maxDreamChars) characters")
        voiceInput(draft)
        // The draft keeps the dream's day as a `yyyy-MM-dd` string, independent of time zone; `journalDay` and `journalDate` convert
        // for the picker.
        LabeledRow("Date") {
            DatePicker("Date", selection: Binding(get: { journalDay(model.draft?.dreamDate ?? journalDate()) }, set: { value in model.change(app) { $0.dreamDate = journalDate(value) } }), displayedComponents: .date)
                .labelsHidden()
        }
        // `.unknown` is the server's own value for a mood it could not tell, so the user is not offered it.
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
    // A new text dream stays in memory until it has content; leaving an empty composer saves nothing.
    private func saveable(_ draft: Draft) -> Bool {
        draft.baseRevision != 0 || draft.unconfirmed || !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    // The record dock below the text, held to talk as Home's microphone is (6 December 2026, replacing tap-to-toggle with Confirm,
    // Cancel and Keyboard): letting go keeps the words, sliding up and letting go restores the text from before.
    @ViewBuilder private func voiceInput(_ draft: Draft) -> some View {
        let listening = dictation.phase == .listening
        VStack(spacing: 6) {
            Image(systemName: "mic").font(.system(size: 30)).foregroundStyle(listening ? .white : Color.ink)
                .frame(width: 84, height: 84)
                .background(cancelling ? Color.muted : listening ? Color.danger : Color.soft, in: Circle())
                .overlay(Circle().strokeBorder(listening ? Color.danger : Color.bubble))
                .animation(.snappy, value: listening).animation(.snappy, value: cancelling)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(recordingSpace)) } action: { micFrame = $0 }
                .holdToTalk(cancelling: $cancelling, cancelZone: cancelZone(above: micFrame), begin: {
                    guard !draft.conflict else { return }
                    textFocused = false
                    await dictation.start(after: model.draft?.text ?? "") { text in model.change(app) { $0.text = text } }
                }, end: { cancelled in
                    if cancelled { await dictation.cancel() } else { await dictation.finish() }
                })
                .accessibilityLabel("Voice input").accessibilityHint("Hold to talk, let go to keep it, slide up to cancel")
                .accessibilityIdentifier("voiceInput")
            Hint(listening ? "Listening…" : dictation.phase == .preparing ? "Preparing voice input…" : "Hold to speak")
            if let error = dictation.error { Text(error).font(.caption).foregroundStyle(Color.danger) }
        }
        .frame(maxWidth: 340).frame(maxWidth: .infinity)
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
