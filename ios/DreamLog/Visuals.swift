import SwiftUI
import Observation

nonisolated struct DreamVisual: Decodable, Identifiable {
    var id: String
    var scene: String
    var sourceRevision: Int
    var model: String
    var createdAt: Date
    var ready: Bool
    var creativeInterpretation: Bool
    var task: TaskInfo?
}
nonisolated struct VisualPage: Decodable { var visuals: [DreamVisual]; var favoriteVisualId: String? }
nonisolated struct VisualRequest: Encodable {
    var requestId: String
    var scene: String
    var baseRevision: Int
}
nonisolated struct FavoriteVisualRequest: Encodable { var visualId: String }

@Observable
final class VisualModel {
    let dreamId: String
    var items: [DreamVisual] = []
    var scene = ""
    var pending: VisualRequest?
    var favoriteVisualId: String?
    var error: String?
    var isSending = false
    var isLoading = false
    private var epoch: Int?
    private var changes = 0
    private var reads = 0
    init(dreamId: String, scene: String = "") {
        self.dreamId = dreamId
        self.scene = String(scene.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.prefix(4000))
    }
    var working: Bool { items.contains { $0.task?.inProgress == true } }
    private func current(_ app: AppModel) -> Bool { epoch == app.journalEpoch && app.noticeSeen && !app.deleting }
    func load(_ app: AppModel) async {
        guard app.noticeSeen, !app.deleting, let client = app.client else { return }
        if epoch == nil { epoch = app.journalEpoch }
        guard current(app) else { return }
        reads += 1
        let read = reads
        isLoading = true
        defer { if read == reads { isLoading = false } }
        let generation = changes
        let result = await client.loadVisuals(dreamId)
        guard current(app), generation == changes, read == reads else { return }
        switch result {
        case let .success(page):
            items = page.visuals; favoriteVisualId = page.favoriteVisualId; error = nil
            if let pending, items.contains(where: { $0.id == pending.requestId }) { self.pending = nil; scene = "" }
        case let .failure(failure): error = failure.message
        }
    }
    func generate(_ app: AppModel, revision: Int) async {
        guard !isSending, app.noticeSeen, !app.deleting, let client = app.client else { return }
        if epoch == nil { epoch = app.journalEpoch }
        guard current(app) else { return }
        let value = pending ?? VisualRequest(requestId: newID(), scene: scene.trimmingCharacters(in: .whitespacesAndNewlines), baseRevision: revision)
        guard !value.scene.isEmpty, value.scene.count <= 4000 else { return }
        pending = value; isSending = true; changes += 1
        defer { isSending = false }
        let result = await client.generateVisual(dreamId, value)
        guard current(app) else { return }
        switch result {
        case let .success(page): items = page.visuals; favoriteVisualId = page.favoriteVisualId; pending = nil; scene = ""; error = nil
        case let .failure(failure):
            error = failure.message
            if case .server = failure { pending = nil }
        }
    }
    func retry(_ app: AppModel, task: TaskInfo) async {
        guard current(app), !isSending, let client = app.client else { return }
        isSending = true; changes += 1
        let result = await client.retryTask(task.id)
        isSending = false
        guard current(app) else { return }
        switch result {
        case .success: await load(app)
        case let .failure(failure): error = failure.message
        }
    }
    func delete(_ app: AppModel, visual: DreamVisual) async {
        guard current(app), !isSending, let client = app.client else { return }
        isSending = true; changes += 1
        defer { isSending = false }
        let result = await client.deleteVisual(dreamId, visualID: visual.id)
        guard current(app) else { return }
        switch result {
        case .success:
            items.removeAll { $0.id == visual.id }
            if favoriteVisualId == visual.id { favoriteVisualId = nil }
            error = nil
        case let .failure(failure): error = failure.message
        }
    }
    func saveFavorite(_ app: AppModel, visual: DreamVisual) async {
        guard visual.ready, current(app), !isSending, let client = app.client else { return }
        isSending = true; changes += 1
        defer { isSending = false }
        let result = await client.saveFavoriteVisual(dreamId, visualID: visual.id)
        guard current(app) else { return }
        switch result {
        case .success:
            favoriteVisualId = visual.id
            app.refreshes += 1
            error = nil
        case let .failure(failure): error = failure.message
        }
    }
}

struct VisualsView: View {
    @Environment(AppModel.self) private var app
    @State private var model: VisualModel
    @State private var deleting: DreamVisual?
    @State private var retrying: TaskInfo?
    @State private var suggestedScene = true
    let dream: Dream
    init(dream: Dream) {
        self.dream = dream
        _model = State(initialValue: VisualModel(dreamId: dream.id, scene: dream.text))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let error = model.error { ErrorCard(error) { Task { await model.load(app) } } }
            if dream.permissions.visuals {
                TextField("Describe a scene from this dream", text: $model.scene, axis: .vertical)
                    .foregroundStyle(suggestedScene ? Color.muted : Color.ink)
                    .onChange(of: model.scene) { suggestedScene = false }
                    .lineLimit(3...8).field().disabled(model.pending != nil || model.isSending)
                    .accessibilityIdentifier("visualScene")
                Button(model.pending == nil ? "Generate image" : "Retry request") { Task { await model.generate(app, revision: dream.revision) } }
                    .buttonStyle(.primary).disabled(model.isSending || model.working || model.scene.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.scene.count > 4000)
                    .accessibilityIdentifier("generateVisual")
                if model.scene.count > 4000 { Hint("Use at most 4,000 characters") }
                if model.isSending { ProgressView("Sending…") }
            } else { Hint("Image generation is off") }
            if model.isLoading && model.items.isEmpty { ProgressView("Loading images…") }
            ForEach(model.items) { visual in
                VStack(alignment: .leading, spacing: 8) {
                    Text("AI-generated · Creative interpretation").font(.caption.weight(.semibold)).foregroundStyle(Color.muted)
                    if visual.ready { DreamVisualImage(dreamId: dream.id, visual: visual) }
                    else if let task = visual.task {
                        if task.inProgress { ProgressView(task.status == .running ? "Generating image…" : "Queued for generation…") }
                        else if task.status == .failed {
                            Hint(task.errorCode == "generation_uncertain" ? "Generation was interrupted. Its result is unknown." : failureText(task))
                            if dream.permissions.visuals {
                                Button("Try again") { retrying = task }.buttonStyle(.secondary).disabled(model.isSending)
                            }
                        } else { Hint("Generation canceled") }
                    }
                    Text(visual.scene).font(.callout)
                    if visual.sourceRevision != dream.revision { Hint("Based on an earlier version of this dream") }
                    if visual.ready {
                        if model.favoriteVisualId == visual.id { Hint("This image is the dream preview") }
                        else {
                            Button("Set as dream preview") { Task { await model.saveFavorite(app, visual: visual) } }
                                .buttonStyle(.secondary).disabled(model.isSending)
                                .accessibilityIdentifier("setDreamPreview")
                        }
                    }
                    Button("Delete image", role: .destructive) { deleting = visual }.buttonStyle(.quiet).disabled(model.isSending)
                }.card()
            }
        }
        .task { await model.load(app) }
        .readsAgain(while: model.working, client: app.client) { await model.load(app) }
        .reloadable { await model.load(app) }
        .onChange(of: app.refreshes) { Task { await model.load(app) } }
        .onChange(of: dream.permissions.visuals) { Task { await model.load(app) } }
        .confirmationDialog("Delete this image? Pending generation will be canceled. Dream text stays unchanged.", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            if let visual = deleting { Button("Delete image", role: .destructive) { Task { await model.delete(app, visual: visual) } } }
        }
        .confirmationDialog("Try generating again? This makes another image request and uses image allowance. The previous request may already have been charged.", isPresented: Binding(get: { retrying != nil }, set: { if !$0 { retrying = nil } }), titleVisibility: .visible) {
            if let task = retrying { Button("Generate again") { Task { await model.retry(app, task: task) } } }
        }
    }
}

struct DreamPreviewImage: View {
    @Environment(AppModel.self) private var app
    @State private var image: UIImage?
    let dreamId: String
    let visualId: String
    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    .clipped()
                    .accessibilityLabel("Dream preview")
                    .accessibilityIdentifier("dreamPreview-\(dreamId)")
            } else { Color.clear }
        }
        .allowsHitTesting(false)
        .task(id: visualId) { await load() }
    }
    private func load() async {
        guard app.noticeSeen, !app.deleting, let client = app.client else { return }
        let epoch = app.journalEpoch
        let result = await client.loadVisual(dreamId, visualID: visualId)
        guard epoch == app.journalEpoch, app.noticeSeen, !app.deleting, !Task.isCancelled else { return }
        if case let .success(data) = result { image = UIImage(data: data) }
    }
}

private struct DreamVisualImage: View {
    @Environment(AppModel.self) private var app
    @State private var image: UIImage?
    @State private var error: String?
    let dreamId: String
    let visual: DreamVisual
    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 12))
                    .accessibilityLabel("AI-generated creative interpretation: \(visual.scene)")
                    .accessibilityIdentifier("visualImage-\(visual.id)")
            } else if let error { ErrorCard(error) { Task { await load() } } }
            else { ProgressView("Loading image…") }
        }.task(id: visual.id) { await load() }
    }
    private func load() async {
        guard app.noticeSeen, !app.deleting, let client = app.client else { return }
        let epoch = app.journalEpoch
        let result = await client.loadVisual(dreamId, visualID: visual.id)
        guard epoch == app.journalEpoch, app.noticeSeen, !app.deleting, !Task.isCancelled else { return }
        switch result {
        case let .success(data): image = UIImage(data: data); error = image == nil ? "Could not read this image." : nil
        case let .failure(failure): error = failure.message
        }
    }
}
