import Foundation
import Network
import Observation
import UserNotifications

nonisolated enum AppTab: Hashable { case journal, patterns, notes, settings }

// 全app 共享这个对象，用 struct会被复制成多份, 用class传引用
// @Observable 修饰让view可以实时更新内容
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
    var refreshes = 0 // 一个计数器，当作"该刷新了"的广播信号
    // Set by "Show dreams with this tag" on a dream's screen or a mood bubble on Home; the journal takes it over as its filter.
    var requestedTag: String?
    var requestedMood: Mood?
    // Dreams open in an editor; the queued-dream resend leaves their drafts to that editor.
    var editing: Set<String> = []  // 正在编辑的梦的 ID
    var isBusy: Bool { recording || streamInProgress || savingSettings }
    var canCancelDeletion: Bool { !cleanupStarted }
    var settingsAvailable: Bool { me != nil && !loading && !savingSettings && !deleting }
    // 什么都不写的属性，整个 App 里都能访问。private 只有类的内部能用。private(set) 是外面能读、不能写。赋值操作记为private
    private(set) var client: APIClient? // 43：启动完成前是 nil；外部只能读,要么没有，要么最多一个
    //时机	client 的状态
    //start() 之前	nil
    //start() 读到 Keychain 身份之后	创建一个
    //deleteJournal() 先取消所有请求	设为 nil
    //retryDeletion() 需要向服务器发删除请求时	可能重建一个
    //erasePhone() 删完手机数据	设为 nil，然后 start() 用新身份再建一个
    let store: LocalStore   // 手机数据库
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
        //guard: 条件必须满足否则退出，这里防止二次启动
        guard !ready && !loading else { return }
        loading = true
        // defer{} 不管函数从哪里退出，都一定会执行
        defer { loading = false }
        error = nil
        let pending = defaults.bool(forKey: deletionKey)
        switch identity.read() {
        case let .failure(failure): error = "Could not read this device’s journal identity: \(failure). Unlock the phone and try again."; return
        //identity.read() 返回 Result<String?, IdentityError>，也就是"成功，带一个可能为 nil 的 ID"或者"失败，带一个错误"。case let .failure(failure) 的意思是：如果结果是失败，就把里面的错误取出来，命名为 failure。字符串里的 \(failure) 是字符串插值，相当于 Python 的 f"{failure}"。
        case let .success(existing):
            if pending, let existing {
                //上次删除到一半，身份还在，那么继续删
                client = APIClient(baseURL: baseURL, identity: existing, configuration: configuration)
                deleting = true
                ready = true
                loading = false
                await requestDeletion()
                return
            }
            if existing == nil {
                //没有身份（第一次安装，或刚删完）
                //清空旧的设置和本地数据，新建一个身份
                clearDefaults()
                defaults.removeObject(forKey: deletionKey)
                guard case .success = await store.deleteEverything() else { error = "Could not clear the previous local journal."; return }
                switch identity.create() {
                case let .failure(failure): error = "Could not store the journal identity: \(failure)."; return
                case let .success(value): client = APIClient(baseURL: baseURL, identity: value, configuration: configuration)
                }
            } //有身份， 直接用 exisisting 创建 client
            else if let existing { client = APIClient(baseURL: baseURL, identity: existing, configuration: configuration) }
        }
        guard case .success = await store.open() else { error = "Could not open the local journal. Unlock the phone and try again."; return }
        refreshNotice() //隐私声明页
        ready = true
        loading = false
        //明明有 defer，为什么还要手动写 loading = false？
        // 因为 load() 开头有一个 guard ... !loading。
        // defer 要等 start() 整个结束才执行，
        // 如果不先手动清掉 loading，load() 一进去就会直接返回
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
    func goHome() {
        showingHome = true
        homeVisits += 1
    }
    func watchConnection() async {
        var offline = false
        //for await 是一个"等事件"的循环：每当网络状态变化，
        // 循环就执行一次，没有变化就一直等着，不是在轮询。
        for await path in NWPathMonitor() {
            // 从断网恢复到有网时，refreshes 加一，所有打开的页面就会去重新加载。
            //RootView 消失时，它的 .task 会被取消，这个循环也就结束了。
            if path.status == .satisfied && offline { refreshes += 1 }
            offline = path.status != .satisfied
        }
    }
    private func refreshNotice() {
        //forKey: noticeKey 的意思是：给名叫 forKey 的参数，传入 noticeKey 这个值。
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
        guard case .success = await store.deleteEverything() else { deleteFailed = true; error = "Could not erase the local journal. Try again."; return }
        let cache = URL.cachesDirectory.appending(path: "DreamLog")
        let cacheResult = Result { if FileManager.default.fileExists(atPath: cache.path) { try FileManager.default.removeItem(at: cache) } }
        guard case .success = cacheResult else { deleteFailed = true; error = "Could not erase cached files. Try again."; return }
        clearDefaults()
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        guard case .success = identity.delete() else { deleteFailed = true; error = "Could not remove the journal identity. Try again."; return }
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
    private func clearDefaults() {
        for key in [noticeKey, noticeContentKey, reminderKey, answeredOffersKey, dreamSectionOrderKey] { defaults.removeObject(forKey: key) }
    }
}
