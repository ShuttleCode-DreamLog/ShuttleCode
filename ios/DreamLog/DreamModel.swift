import Foundation
import Observation

@Observable
final class DreamModel {
    var id: String
    var dream: Dream?
    var draft: Draft?
    var error: String?
    var isEditing: Bool
    var isLoading = false
    var isSending = false
    var missing = false
    var deleted = false
    var conflictReloaded = false
    private let newEntry: Bool
    private var epoch: Int?
    private var writing: Task<Result<Void, StoreError>, Never>?
    // Text from a discussion message (Add to dream, wiki 4.6.6, rule 2); it joins the draft once that is known, so unsent text is kept.
    private var appending: String?

    init(id: String, newEntry: Bool = false, editing: Bool = false, appending: String? = nil) { self.id = id; self.newEntry = newEntry; isEditing = newEntry || editing; self.appending = appending }
    private func current(_ app: AppModel) -> Bool { epoch == app.journalEpoch && !app.deleting && app.noticeSeen }
    private func persist(_ value: Draft, app: AppModel) async -> Bool {
        guard current(app) else { return false }
        switch await writeDraft(value, app: app) {
        case .success: return true
        case .failure: return false
        }
    }
    private func writeDraft(_ value: Draft, app: AppModel) async -> Result<Void, StoreError> {
        guard current(app) else { return .failure(.filesFailed) }
        let result = await app.store.saveDraft(value)
        if case .failure = result { error = "Could not save this draft on the phone. Unlock the phone and try again." }
        return result
    }
    // Every edit is written to SQLite at once rather than after a pause, so a kill mid-typing loses nothing; only writes still
    // queued are merged, and whichever write runs stores the draft as it is at that moment.
    func change(_ app: AppModel, edit: (inout Draft) -> Void) {
        guard var value = draft, !isSending, current(app) else { return }
        edit(&value)
        value.unsent = true; value.updatedAt = .now
        draft = value
        let previous = writing
        // Each change cancels the write before it, so keystrokes that arrive while one write runs collapse into the next write.
        writing = Task {
            previous?.cancel()
            _ = await previous?.value
            guard !Task.isCancelled, self.current(app), let latest = self.draft else { return .success(()) }
            return await self.writeDraft(latest, app: app)
        }
    }
    private func flush(_ app: AppModel) async -> Bool {
        writing?.cancel()
        _ = await writing?.value
        writing = nil
        guard let value = draft else { return true }
        return await persist(value, app: app)
    }
    func load(_ app: AppModel) async {
        guard !isLoading, app.noticeSeen, !app.deleting, let client = app.client else { return }
        if let epoch, epoch != app.journalEpoch { return }
        epoch = app.journalEpoch
        isLoading = true
        defer {
            isLoading = false
            if let added = appending, draft != nil {
                appending = nil
                isEditing = true
                change(app) { $0.text = $0.text.isEmpty ? added : $0.text + "\n\n" + added }
            }
        }
        guard await flush(app), current(app) else { return }
        switch await app.store.draft(id) {
        // Closing an editor stores the saved dream as a draft with nothing unsent; that copy must not turn an editor opened
        // with Edit back into reading, so a stored draft can only start editing.
        case let .success(value): if let value { draft = value; isEditing = isEditing || value.unsent }
        case .failure: error = "Could not read this draft. Unlock the phone and try again."; return
        }
        if draft == nil && newEntry && dream == nil {
            draft = Draft(dreamId: id, dreamDate: journalDate())
            return
        }
        if let draft, draft.baseRevision == 0 && !draft.unconfirmed { isEditing = true; return }
        switch await client.loadDream(id) {
        case let .success(value):
            guard current(app) else { return }
            error = nil
            await receive(value, app: app)
        case let .failure(failure):
            guard current(app) else { return }
            if failure.code == "not_found" {
                if var draft {
                    draft.unconfirmed = false; draft.sentText = nil
                    self.draft = draft
                    missing = draft.baseRevision > 0
                    _ = await persist(draft, app: app)
                } else { missing = true }
            }
            error = failure.message
        }
    }
    private func receive(_ value: Dream, app: AppModel) async {
        dream = value; missing = false
        guard var kept = draft, kept.unsent else { draft = Draft(dream: value); return }
        if kept.unconfirmed {
            let known = kept.baseRevision == value.revision || kept.sentText == value.text
            kept.baseRevision = known ? value.revision : kept.baseRevision
            kept.conflict = !known
            kept.unconfirmed = false; kept.sentText = nil
            kept.source = value.source; kept.permissions = value.permissions
        }
        if kept.matches(value) {
            if case .success = await app.store.deleteDraft(id) { draft = Draft(dream: value); isEditing = false }
            else { error = "Saved on the server, but the local draft could not be removed." }
        } else {
            draft = kept; isEditing = true
            conflictReloaded = kept.conflict
            _ = await persist(kept, app: app)
        }
    }
    func saveTags(_ app: AppModel, ids: [String]) async -> Bool {
        guard !isSending, current(app), let client = app.client else { return false }
        isSending = true
        defer { isSending = false }
        let result = await client.saveDreamTags(id, ids: ids)
        guard current(app) else { return false }
        switch result {
        case let .success(value):
            dream = value
            if var draft {
                draft.tagIds = value.customTags?.map(\.id); self.draft = draft
                guard await persist(draft, app: app) else { return false }
            }
            app.refreshes += 1; error = nil
            return true
        case let .failure(failure): error = failure.message; return false
        }
    }
    func canSave(_ app: AppModel) -> Bool {
        guard let draft else { return false }
        let length = draft.text.unicodeScalars.count
        let withinLimit = length <= app.limits.maxDreamChars || length <= (dream?.text.unicodeScalars.count ?? 0)
        return !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && withinLimit && (draft.title?.unicodeScalars.count ?? 0) <= app.limits.maxTitleChars && !draft.conflict && !missing && !isSending && !isLoading
    }
    // The phone picks the dream's ID and saves with PUT; the server upserts on it, so a resent draft never makes a second dream.
    func save(_ app: AppModel) async {
        guard !isSending, let client = app.client, current(app) else { return }
        isSending = true
        defer { isSending = false }
        guard await flush(app) else { return }
        // An unconfirmed save may already be stored with a higher revision; resending blind would conflict with our own write, so the
        // stored dream is read and reconciled first.
        if draft?.unconfirmed == true {
            switch await client.loadDream(id) {
            case let .success(value):
                guard current(app) else { return }
                await receive(value, app: app)
                if draft?.conflict == true || draft?.unsent == false { return }
            case let .failure(failure):
                guard current(app) else { return }
                guard failure.code == "not_found", var kept = draft else { error = failure.message; return }
                kept.unconfirmed = false; kept.sentText = nil; draft = kept
                // A dream the server once held but no longer has was deleted elsewhere; the user chooses Save as new rather than it being
                // recreated silently.
                if kept.baseRevision > 0 { missing = true; error = "This entry is no longer on the server. Save it as a new entry or discard the draft."; return }
            }
        }
        guard var sending = draft, !sending.conflict, !missing else { return }
        // A stored text that differs only by trailing blanks is kept as stored, so the server sees no text change.
        let text = meaningfulText(sending.text)
        sending.text = dream.map { meaningfulText($0.text) == text ? $0.text : text } ?? text
        if let dream, sending.matches(dream) {
            guard case .success = await app.store.deleteDraft(id) else { error = "Could not remove the local draft."; return }
            draft = Draft(dream: dream); isEditing = false; error = nil
            return
        }
        // Checked here as the server does (`dreams.py`): scalars match Python `len()`, and a dream already over a lowered limit may
        // still be saved while it grows no longer.
        let length = sending.text.unicodeScalars.count
        guard !sending.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              (length <= app.limits.maxDreamChars || length <= (dream?.text.unicodeScalars.count ?? 0)),
              (sending.title?.unicodeScalars.count ?? 0) <= app.limits.maxTitleChars else { error = "Text or title is empty or exceeds its limit."; return }
        // The send is recorded in SQLite before the request leaves, so a kill mid-request is reconciled next time instead of resent
        // blind; if it cannot be recorded, nothing is sent.
        sending.unconfirmed = true; sending.sentText = sending.text
        draft = sending
        guard await persist(sending, app: app) else { return }
        // AI permissions travel only with the first save; afterwards the dream's screen changes them on its own.
        let result = await client.saveDream(id, value: sending.save)
        guard current(app) else { return }
        switch result {
        case let .success(value):
            dream = value
            if case .success = await app.store.deleteDraft(id) {
                // The page reads only the draft, so it is rebuilt from the saved dream rather than cleared.
                draft = Draft(dream: value); isEditing = false; error = nil
            } else { error = "Saved on the server. Retry to clear the local draft." }
        case let .failure(failure):
            var kept = sending
            if !failure.uncertainSave { kept.unconfirmed = false; kept.sentText = nil }
            kept.conflict = failure.code == "revision_conflict"
            conflictReloaded = false; missing = failure.code == "not_found"
            draft = kept
            _ = await persist(kept, app: app)
            error = failure.message
        }
    }
    func keepBoth(_ app: AppModel) {
        guard let dream else { return }
        change(app) { draft in
            draft.text += "\n\n" + dream.text
            draft.baseRevision = dream.revision; draft.conflict = false
        }
        conflictReloaded = false; error = nil
    }
    func useMyText(_ app: AppModel) async {
        guard let dream else { return }
        change(app) { $0.baseRevision = dream.revision; $0.conflict = false }
        conflictReloaded = false
        await save(app)
    }
    func discardChanges(_ app: AppModel) async {
        guard await flush(app), current(app), let dream else { return }
        if case .success = await app.store.deleteDraft(id) {
            draft = Draft(dream: dream); isEditing = false; error = nil; conflictReloaded = false
        } else { error = "Could not discard the local changes. Try again." }
    }
    func revert(_ app: AppModel) async {
        guard !isSending, await flush(app), current(app) else { return }
        guard draft?.unconfirmed != true else { error = "Check the stored entry before reverting an unconfirmed save."; await load(app); return }
        if dream != nil { await discardChanges(app); return }
        guard case .success = await app.store.deleteDraft(id) else { error = "Could not revert the local draft."; return }
        draft = Draft(dreamId: id, dreamDate: journalDate()); error = nil
    }
    func saveAsNew(_ app: AppModel) async {
        guard await flush(app), var kept = draft, current(app) else { return }
        let oldID = id
        kept.dreamId = newID(); kept.baseRevision = 0; kept.source = .text
        kept.conflict = false; kept.unconfirmed = false; kept.sentText = nil
        guard await persist(kept, app: app) else { return }
        guard case .success = await app.store.deleteDraft(oldID) else { error = "Could not remove the old draft. Your text is kept."; return }
        id = kept.dreamId; draft = kept; dream = nil; missing = false
        await save(app)
    }
    func delete(_ app: AppModel) async {
        guard !isSending, current(app), let client = app.client else { return }
        isSending = true
        defer { isSending = false }
        guard await flush(app) else { return }
        let localOnly = dream == nil && draft?.baseRevision == 0 && draft?.unconfirmed == false
        if !localOnly {
            let result = await client.deleteDream(id)
            guard current(app) else { return }
            if case let .failure(failure) = result, failure.code != "not_found" { error = failure.message; return }
        }
        guard case .success = await app.store.deleteDraft(id) else { error = "Could not erase the local draft. Try again."; return }
        deleted = true
    }
    // Switches, corrections and retries each return the record; it replaces what is shown (wiki 4.4.6, rule 4).
    private func apply(_ result: Result<Dream, APIError>, app: AppModel) {
        guard current(app) else { return }
        switch result {
        case let .success(value):
            dream = value; error = nil
            if draft?.unsent != true { draft = Draft(dream: value) }
        case let .failure(failure): error = failure.message
        }
    }
    func savePermissions(_ app: AppModel, _ value: [String: Bool]) async {
        guard !isSending, current(app), let client = app.client else { return }
        isSending = true
        defer { isSending = false }
        apply(await client.savePermissions(id, value), app: app)
    }
    func correct(_ app: AppModel, _ value: DreamCorrection) async {
        guard !isSending, current(app), let client = app.client else { return }
        isSending = true
        defer { isSending = false }
        apply(await client.saveCorrection(id, value), app: app)
    }
    func retry(_ app: AppModel, task: TaskInfo) async {
        guard !isSending, current(app), let client = app.client else { return }
        isSending = true
        defer { isSending = false }
        let result = await client.retryTask(task.id)
        guard current(app) else { return }
        switch result {
        case let .success(value):
            let tasks = dream?.tasks.map { $0.id == value.id ? value : $0 }
            if let tasks { dream?.tasks = tasks }
            error = nil
        case let .failure(failure): error = failure.message
        }
    }
    @discardableResult func close(_ app: AppModel) async -> Bool {
        guard !deleted, !isSending, await flush(app), current(app), let draft else { return deleted }
        if draft.isEmptyNewText {
            if case .success = await app.store.deleteDraft(id) { return true }
            error = "Could not remove the empty draft."; return false
        }
        if !draft.unsent { return true }
        guard canSave(app) else { error = "Resolve the entry conflict or text limit before leaving. Your draft is kept."; return false }
        await save(app)
        return self.draft?.unsent == false
    }
}
