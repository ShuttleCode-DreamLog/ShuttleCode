import Foundation
import Network
import Observation
import UserNotifications

nonisolated enum AppTab: Hashable { case journal, patterns, notes, settings }

@Observable
final class AppModel {
    var me: Me?
    var limits = Limits()
    var error: String?
    var ready = false
    var noticeSeen = false
    var hasPriorAcknowledgment = false
    var deleting = false
    var deleteFailed = false
    var savingSettings = false
    var streamInProgress = false
    var recording = false
    var tab = AppTab.journal
    // Home shows in place of the selected tab at launch and after ⌂; a bar tap leaves it (DreamLog_User_Test.html nav).
    var showingHome = true
    var homeVisits = 0
    // The bar's + and Type a dream present this editor over the screen.
    var newDream: EntryRoute?
    // The bar's + on Life notes and the page's Add note present a new note editor.
    var newNote: EntryRoute?
    // The bar's + on Pattern presents the new-pattern sheet.
    var newPattern = false
    // The drawn bar's height: its safe-area inset does not reach the pages inside a NavigationStack, so they add it as a margin.
    var barHeight: CGFloat = 0
    // Raised when the app returns to the foreground, the connection returns or the editor over the tabs closes; open screens run load() on it (wiki 4.4.6).
    var refreshes = 0
    // Set by "Show dreams with this tag" on a dream's screen or a mood bubble on Home; the journal takes it over as its filter.
    var requestedTag: String?
    var requestedMood: Mood?
    // Dreams open in an editor; the queued-dream resend leaves their drafts to that editor.
    var editing: Set<String> = []  // dreams open in an editor, which sendQueued leaves to the editor
    var isBusy: Bool { recording || streamInProgress || savingSettings }
    var canCancelDeletion: Bool { !cleanupStarted }
    var settingsAvailable: Bool { me != nil && !loading && !savingSettings && !deleting }
    var signedIn: Bool { client != nil }
    var signingIn = false
    private(set) var client: APIClient?
    let store: LocalStore
    // One speech pipeline for the whole app: Home and the editor sheet over it each owning a prepared analyzer left the
    // editor's results stream failing at once ("Voice input stopped", 6 December 2026), and one microphone needs one.
    let dictation = Dictation()
    private let defaults: UserDefaults
    private let identity: Identity
    private let baseURL: URL
    private let configuration: URLSessionConfiguration
    private var alignmentAttempted = false
    private var loading = false
    var journalEpoch: Int { operation }
    private var operation = 0
    private var cleanupStarted = false

    init(defaults: UserDefaults = .standard, identity: Identity = Identity(), baseURL: URL = URL(string: Bundle.main.object(forInfoDictionaryKey: "DreamLogServerURL") as? String ?? "https://127.0.0.1:8443")!, folder: URL? = nil, configuration: URLSessionConfiguration = .ephemeral) {
        self.defaults = defaults
        self.identity = identity
        self.baseURL = baseURL
        self.configuration = configuration
        store = LocalStore(folder: folder ?? URL.applicationSupportDirectory.appending(path: "DreamLog"))
    }
    func start() async {
        guard !ready && !loading else { return }
        loading = true
        defer { loading = false }
        error = nil
        let pending = defaults.bool(forKey: deletionKey)
        switch identity.read() {
        case let .failure(failure): error = "Could not read this device’s journal identity: \(failure). Unlock the phone and try again."; return
        case let .success(existing):
            if pending, let existing {
                // A deletion that was cut short last time, identity still present: carry on deleting.
                client = APIClient(baseURL: baseURL, identity: existing, configuration: configuration)
                deleting = true
                ready = true
                loading = false
                await requestDeletion()
                return
            }
            if existing == nil {
                // No identity (first install, signed out, or just deleted): drop the old settings and local data; sign-in, after the notice, stores the account's ID.
                clearDefaults()
                defaults.removeObject(forKey: deletionKey)
                guard case .success = await store.deleteEverything() else { error = "Could not clear the previous local journal."; return }
            }
            else if let existing { client = APIClient(baseURL: baseURL, identity: existing, configuration: configuration) }
        }
        guard case .success = await store.open() else { error = "Could not open the local journal. Unlock the phone and try again."; return }
        refreshNotice()
        ready = true
        // load() refuses while `loading` is set, and the defer runs only when start() ends.
        loading = false
        if noticeSeen { await load() }
    }
    func showJournal(tag: String) {
        requestedTag = tag
        tab = .journal; showingHome = false
    }
    func showJournal(mood: Mood) {
        requestedMood = mood
        tab = .journal; showingHome = false
    }
    func goHome() { leave { self.showingHome = true; self.homeVisits += 1 } }
    // A bar tap always returns to that section's root page, even from deep in its stack; the tab views pop on `tabVisits`
    // (6 December 2026, when a second tap on the open tab did nothing).
    var tabVisits = 0
    func visit(_ tab: AppTab) { leave { self.tab = tab; self.showingHome = false; self.tabVisits += 1 } }
    // The one page that can hold changes the user has not decided about, a queued draft's editor in a tab's stack, registers
    // how to save or discard them; a move away then waits for the answer RootView asks for (`pendingLeave`).
    struct EditorGuard {
        let unsent: () -> Bool
        let leave: (_ discarding: Bool) async -> Void
    }
    var editorGuard: EditorGuard?
    var pendingLeave: (() -> Void)?
    private func leave(_ move: @escaping () -> Void) {
        if editorGuard?.unsent() == true { pendingLeave = move } else { move() }
    }
    func watchConnection() async {
        var offline = false
        for await path in NWPathMonitor() {
            // Back online after a spell offline: every open page reads again.
            if path.status == .satisfied && offline { refreshes += 1 }
            offline = path.status != .satisfied
        }
    }
    private func refreshNotice() {
        hasPriorAcknowledgment = defaults.object(forKey: noticeKey) != nil
        noticeSeen = defaults.integer(forKey: noticeKey) == noticeVersion && defaults.string(forKey: noticeContentKey) == noticeFingerprint
        client?.noticeAcknowledged = noticeSeen
    }
    func acknowledgeNotice() async {
        defaults.set(noticeVersion, forKey: noticeKey)
        defaults.set(noticeFingerprint, forKey: noticeContentKey)
        refreshNotice()
        await load()
    }
    func signIn(email: String, password: String, register: Bool) async {
        guard ready, noticeSeen, client == nil, !signingIn else { return }
        signingIn = true
        defer { signingIn = false }
        error = nil
        // A client without an ID carries the one request an account-less phone may send; it is closed once answered.
        let gate = APIClient(baseURL: baseURL, identity: nil, configuration: configuration)
        gate.noticeAcknowledged = true
        let result = await gate.signIn(email, password: password, register: register)
        await gate.cancelAndWait()
        switch result {
        case let .failure(failure): error = failure.message
        case let .success(id):
            if case let .failure(failure) = identity.save(id) { error = "Could not store the account on this phone: \(failure)."; return }
            client = APIClient(baseURL: baseURL, identity: id, configuration: configuration)
            client?.noticeAcknowledged = noticeSeen
            await load()
        }
    }
    // Signing out keeps the server journal and removes it from this phone as deletion does, so the next account starts clean.
    func signOut() async {
        guard !isBusy, !deleting, let client else { return }
        ready = false; operation += 1
        await client.cancelAndWait()
        self.client = nil
        if let failure = await eraseLocal() { error = failure; return }
        me = nil; limits = Limits(); alignmentAttempted = false; error = nil
        await start()
    }
    func load() async {
        guard ready, noticeSeen, !deleting, !loading, !savingSettings, let client else { return }
        loading = true
        let current = operation
        defer { loading = false }
        switch await client.loadMe() {
        case let .failure(failure): if current == operation { error = failure.message }
        case let .success(value):
            guard current == operation, !deleting else { return }
            me = value; limits = value.limits; error = nil
            if !alignmentAttempted && (value.timezone != TimeZone.current.identifier || value.reminderWeekday != nil) {
                alignmentAttempted = true
                switch await client.saveMe(SettingsSave(timezone: TimeZone.current.identifier, reminderWeekday: nil, useHistory: value.useHistory)) {
                case let .success(saved): if current == operation { me = saved; limits = saved.limits }
                case let .failure(failure): if current == operation { error = failure.message }
                }
            }
        }
    }
    func saveHistory(_ enabled: Bool) async {
        guard settingsAvailable, let client, noticeSeen else { return }
        savingSettings = true
        let current = operation
        defer { savingSettings = false }
        switch await client.saveMe(SettingsSave(timezone: TimeZone.current.identifier, reminderWeekday: nil, useHistory: enabled)) {
        case let .success(saved): if current == operation { self.me = saved; limits = saved.limits; error = nil }
        case let .failure(failure): if current == operation { error = failure.message }
        }
    }
    func deleteJournal() async {
        guard !isBusy, !deleting, let client else { return }
        deleting = true; deleteFailed = false; error = nil; operation += 1
        await client.cancelAndWait()
        self.client = nil
        defaults.set(true, forKey: deletionKey)
        await retryDeletion()
    }
    func retryDeletion() async {
        if cleanupStarted { await erasePhone(); return }
        if client == nil {
            switch identity.read() {
            case let .success(value?): client = APIClient(baseURL: baseURL, identity: value, configuration: configuration)
            default: deleteFailed = true; error = "Could not read the journal identity. Retry after unlocking the phone."; return
            }
        }
        defaults.set(true, forKey: deletionKey)
        await requestDeletion()
    }
    func requestDeletion() async {
        guard let client else { return }
        deleteFailed = false
        switch await client.deleteMe() {
        case .success: await erasePhone()
        case let .failure(failure):
            if failure == .notSent { defaults.removeObject(forKey: deletionKey) }
            deleteFailed = true; error = failure.message
        }
    }
    func erasePhone() async {
        cleanupStarted = true
        defaults.set(true, forKey: deletionKey)
        if let client { await client.cancelAndWait() }
        client = nil
        if let failure = await eraseLocal() { deleteFailed = true; error = failure; return }
        defaults.removeObject(forKey: deletionKey)
        me = nil; limits = Limits(); deleting = false; deleteFailed = false; ready = false
        cleanupStarted = false; alignmentAttempted = false; operation += 1; error = nil
        await start()
    }
    func cancelDeletion() async {
        defaults.removeObject(forKey: deletionKey)
        deleting = false; deleteFailed = false; error = nil
        ready = false
        await start()
    }
    // Offer hints that were taken or dismissed stay hidden, also after a restart; whole-journal deletion clears them (wiki 4.6.7).
    var answeredOffers: Set<String> { Set(defaults.stringArray(forKey: answeredOffersKey) ?? []) }
    func answerOffer(_ replyId: String) { defaults.set(Array(answeredOffers.union([replyId])), forKey: answeredOffersKey) }
    private func eraseLocal() async -> String? {
        guard case .success = await store.deleteEverything() else { return "Could not erase the local journal. Try again." }
        let cache = URL.cachesDirectory.appending(path: "DreamLog")
        let cacheResult = Result { if FileManager.default.fileExists(atPath: cache.path) { try FileManager.default.removeItem(at: cache) } }
        guard case .success = cacheResult else { return "Could not erase cached files. Try again." }
        clearDefaults()
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        guard case .success = identity.delete() else { return "Could not remove the journal identity. Try again." }
        return nil
    }
    private func clearDefaults() {
        for key in [noticeKey, noticeContentKey, reminderKey, answeredOffersKey, dreamSectionOrderKey] { defaults.removeObject(forKey: key) }
    }
}
