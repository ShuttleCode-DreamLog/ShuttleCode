import SwiftUI

// The prototype's Home: the screen the app opens on and the one ⌂ returns to from every page. Its bubbles are the Garden,
// the recurring patterns across the dreams; a bubble opens the pattern's page.
struct HomeView: View {
    @Environment(AppModel.self) private var app
    @State private var model = JournalModel()
    @State private var patterns = PatternsModel()
    @State private var path = NavigationPath()
    private var dictation: Dictation { app.dictation }
    @State private var heard = ""
    @State private var cancelling = false
    @State private var micFrame = CGRect.zero
    @State private var dockHeight: CGFloat = 0
    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    Eyebrow("A little space for your inner world")
                    PageHeading("Your dreams, connected.", lede: "Notice what stays with you.")
                    if let latest = model.rows.first(where: { $0.item != nil }) { latestCard(latest) }
                    if let findings = patterns.response?.findings, !findings.isEmpty {
                        BubbleCluster(bubbles: findings.map { Bubble(id: $0.groupId, label: $0.name, weight: Double($0.supportingDreams)) }) {
                            path.append(PatternRoute(groupId: $0))
                        }
                        .padding(.vertical, 8)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
            // The microphone floats over the foot of the page, so it is whole on screen the moment Home opens, whatever the
            // Garden's height; the page fades out under it instead of ending at a line, and its last card can still scroll
            // clear of it. Like the discussion's composer it carries the shell's bar height itself.
            .contentMargins(.bottom, dockHeight, for: .scrollContent)
            .overlay(alignment: .bottom) {
                recordDock
                    .padding(.horizontal, 24).padding(.top, 28).padding(.bottom, 10)
                    .padding(.bottom, app.barHeight)
                    .background(LinearGradient(colors: [Color.paper.opacity(0), Color.paper], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.3)).ignoresSafeArea(edges: .bottom))
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { dockHeight = $0 }
            }
            .dreamPage()
            .page(Header("DreamLog") { HomeButton() }, aboveBar: false)
            .overlay { if dictation.phase != .idle { RecordingOverlay(zone: cancelZone(above: micFrame), cancelling: cancelling, text: heard) } }
            .coordinateSpace(name: recordingSpace)
            .routeDestinations()
            .navigationDestination(for: PatternRoute.self) { route in PatternDetailView(groupId: route.groupId, model: patterns) }
            .reloadable { await load() }
            .task { dictation.prewarm(); await load() }
            // The latest dream's title and the Garden bubbles its patterns join show by themselves while the server works on it,
            // as on Journal (wiki 4.4.6, rule 3); the wait ends with the work, the tab, or a page pushed over Home.
            .readsAgain(while: awaitingWork, client: app.client) { await load() }
            .onChange(of: path) { _, value in if value.isEmpty { Task { await load() } } }
            .onChange(of: app.refreshes) { Task { await load() } }
            .onChange(of: app.homeVisits) { path = NavigationPath() }
            // Delete my journal waits while the microphone is open (AppModel.isBusy), as it does for the editor's microphone.
            .onChange(of: dictation.phase) { _, phase in app.recording = phase != .idle }
        }
    }
    // Voice is the default way to record a dream (6 December 2026): hold the microphone to talk, let go to keep the words, slide
    // up and let go to drop them; the words open a new dream's editor to be read over and saved. Typing is the bar's +.
    private var recordDock: some View {
        let listening = dictation.phase == .listening
        // A wide pill rather than a disc (user's choice, 6 December 2026): it covers less of the Garden above it.
        return VStack(spacing: 8) {
            Text(cancelling ? "Release to cancel" : listening ? "Listening…" : dictation.phase == .preparing ? "Preparing voice input…" : "Record Your Dream")
                .font(.body.weight(.semibold)).foregroundStyle(listening ? .white : Color.ink)
                .frame(maxWidth: .infinity).frame(height: 52)
                .background(cancelling ? Color.danger : listening ? Color.sage : Color.white, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.bubble))
                .animation(.snappy, value: listening).animation(.snappy, value: cancelling)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(recordingSpace)) } action: { micFrame = $0 }
                .holdToTalk(cancelling: $cancelling, cancelZone: cancelZone(above: micFrame), begin: {
                    heard = ""
                    await dictation.start(after: "") { heard = $0 }
                }, end: { cancelled in
                    if cancelled { await dictation.cancel() } else { await dictation.finish() }
                    let text = cancelled ? "" : heard.trimmingCharacters(in: .whitespacesAndNewlines)
                    heard = ""
                    if !text.isEmpty { app.newDream = EntryRoute(id: newID(), text: text) }
                })
                .accessibilityLabel("Record your dream").accessibilityHint("Hold to talk, let go to keep it, slide up to cancel").accessibilityIdentifier("recordDream")
            if let error = dictation.error { Text(error).font(.caption).foregroundStyle(Color.danger).multilineTextAlignment(.center) }
        }
        .frame(maxWidth: .infinity)
    }
    private var awaitingWork: Bool { path.isEmpty && model.rows.first { $0.item != nil }?.status == .processing }
    private func load() async {
        async let dreams: Void = model.load(app)
        async let findings: Void = patterns.load(app)
        _ = await (dreams, findings)
    }
    private func latestCard(_ row: JournalRow) -> some View {
        NavigationLink(value: Route.dream(row.id)) {
            VStack(alignment: .leading, spacing: 8) {
                Eyebrow(row.date == journalDate() ? "Today's dream" : "Latest dream")
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(row.title).font(.heading)
                        if !row.preview.isEmpty { Text(row.preview).font(.callout).foregroundStyle(Color.muted).lineLimit(3) }
                    }
                    Spacer(minLength: 0)
                    Text(glyph(row.item?.mood)).font(.glyph).foregroundStyle(Color.motif)
                }
            }
            .multilineTextAlignment(.leading)
            .journalCard(dreamId: row.id, visualId: row.item?.favoriteVisualId)
        }.buttonStyle(.plain)
    }
}
