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
    // 【代码评审速查】change：编辑器里的每一次输入（标题、正文、日期、心情、标签）都经过这里。
    // 调用位置：DreamEditor.swift 的 capture(draft)，每个输入框的 Binding(set:) 都写成 model.change(app) { $0.字段 = 新值 }。
    // 步骤：① 检查能不能改 → ② 在副本上修改，标记 unsent、记录时间 → ③ 赋回 draft，界面立刻更新
    //      → ④ 在后台 Task 里把最新草稿写进 SQLite；连续输入时，排队中的写入会被合并。
    // 例：快速输入 "abc"：a → T1 开始写 "a"；b → T2 取消 T1（T1 已经在写，拦不住）并等它；c → T3 取消 T2 并等它；
    //     T1 写完 → T2 醒来发现自己被取消，跳过 → T3 写入 "abc"。三次按键只写两次，SQLite 里最终是 "abc"。
    // 对应验收标准：
    //  - “Unsent text persists in local SQLite drafts”：不点保存、App 被杀，输入也还在手机上；
    //  - “commit by default on leaving/backgrounding”：离开或进后台时 close() → save() 提交的，就是这里写进 SQLite 的草稿。
    // 设计理由：
    //  - 先改内存、再写 SQLite：界面不用等磁盘，打字不卡；最新输入只在内存里停留几毫秒。
    //  - 不用 $model.draft.text 直接绑定：那样会绕过 unsent 标记、SQLite 写入，以及 isSending 和 epoch 检查。
    //  - 不用 debounce（停顿 0.5 秒再写）：停顿期间 App 被杀就会丢字。这里每次输入都立刻安排写入，只合并排队中的写入，
    //    既不丢字，也不会每个字都写一次数据库。
    //  - 写入排队执行，而且总是写执行那一刻的最新草稿，所以 SQLite 里不会出现旧内容覆盖新内容。
    // 常见修改：给梦加一个可编辑字段时，在 Draft 加字段，在 LocalStore 的 drafts 表加列（参照 tag_ids 的 ALTER TABLE），
    //   编辑器里用 model.change(app) { $0.新字段 = value }；要发给服务器的话，再加进 Draft.save。
    func change(_ app: AppModel, edit: (inout Draft) -> Void) {
        // ① 三种情况忽略这次输入：draft 为 nil，说明还在加载，没有可改的草稿；
        // isSending：保存或删除正在进行，这时改动会和正在发出的内容对不上（页面也被 .disabled，这里是第二层保护）；
        // current 为 false：整本日记已经删除或正在删除，旧编辑器的输入作废。
        guard var value = draft, !isSending, current(app) else { return }
        // ② edit 是调用方传入的闭包，只改一个字段；inout 让它直接修改副本 value。
        // Draft 是 struct：先在副本上改完，再整体赋回 draft，@Observable 只通知界面一次。
        edit(&value)
        // unsent：有改动还没到服务器。save() 靠它判断要不要发请求，JournalModel.sendQueued 靠它找出要重发的离线草稿。
        // updatedAt：草稿的修改时间，LocalStore.drafts() 按它排序。
        value.unsent = true; value.updatedAt = .now
        // ③ 内存立即更新，输入框马上显示新字符，不等 SQLite。
        draft = value
        // ④ 记下上一次写入的 Task，新的写入要先取消它、再等它结束。
        let previous = writing
        // Each change cancels the write before it, so keystrokes that arrive while one write runs collapse into the next write.
        // 用不绑定页面的 Task { }：编辑器关闭后这次写入也会做完。默认 MainActor 隔离（项目设置），
        // Task 继承 MainActor，所以在里面读 self.draft 是安全的。
        writing = Task {
            // 取消上一次写入：如果它还在排队（停在下面的 await），醒来后看到 isCancelled 就跳过；
            // 如果它已经在写 SQLite，cancel 拦不住（Swift 的取消需要被取消的代码自己检查），只能等它写完。
            previous?.cancel()
            // 等上一次结束再写：写入严格按顺序，不会有两次写入同时改同一行。
            _ = await previous?.value
            // 被更新的输入取消了（交给下一次写入），或者日记已删除，就不写；这里的 .success 表示“不用写”，不是出错。
            // latest 读的是此刻的 self.draft，不是创建 Task 时的 value：不管哪一次写入真正执行，写进去的都是最新内容。
            guard !Task.isCancelled, self.current(app), let latest = self.draft else { return .success(()) }
            // 写进 SQLite 的 drafts 表（LocalStore.saveDraft 用 ON CONFLICT(dream_id) DO UPDATE，一条梦只有一行）；
            // 失败时 writeDraft 设置 error，由编辑器的 ErrorCard 显示。
            // 结果保存在 writing 里：save()、close() 等先调用 flush() 等它写完，保证发给服务器的就是 SQLite 里的那份。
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
            if let draft { _ = await persist(draft, app: app) }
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
    // 【代码评审速查】save：把本地草稿提交到服务器（PUT /v1/dreams/{id}），是所有保存路径的唯一出口：
    // 编辑器的 Save dream、‹、Cancel → Save and close、进后台都经过 close() 走到这里；
    // JournalModel.sendQueued 重发离线草稿、saveAsNew、useMyText 也调用它。
    // 步骤：① 上锁并检查 → ② 写完正在进行的草稿写入 → ③ 上次保存结果不确定时，先向服务器核对
    //      → ④ 规范文本，没有变化就不发请求 → ⑤ 检查长度 → ⑥ 先把“已发出”记进 SQLite，再发请求 → ⑦ 根据结果处理。
    // 对应验收标准：
    //  - 未发送的文本保存在本地 SQLite 草稿里；保存结果不确定时，先和服务器核对再重试（③⑥）；
    //  - 原子保存保留梦的 ID；revision 防止旧的编辑覆盖新的文本（⑦）；
    //  - 冲突或失败时保留本地输入（⑦）；
    //  - 只多了末尾空行或空格不算修改，不产生新版本，也不触发 AI 分析（④）。
    // 设计理由：梦的 ID 由手机生成（newID），保存用 PUT 加这个 ID。后端用 INSERT … ON CONFLICT(id) DO UPDATE 原子地插入或更新，
    // 所以同一份草稿重发多少次都只有一条梦，不会出现重复记录。
    func save(_ app: AppModel) async {
        // ① 正在发送时不重入（双击 Save、编辑器和后台重发同时调用）；没有 client（Keychain 里还没有身份）不发；
        // current 为 false 也不发：整本日记已经删除或正在删除，或者隐私声明还没确认。
        guard !isSending, let client = app.client, current(app) else { return }
        isSending = true
        // defer：不管从哪个 return 离开，都把 isSending 复位，不会把页面永远锁住。
        defer { isSending = false }
        // ② 等正在进行的草稿写入完成，再把最新草稿写一次，保证接下来发出去的就是 SQLite 里存的那份。写不进去就不发。
        guard await flush(app) else { return }
        // ③ unconfirmed：上一次请求发出去了，但没收到答复（断网、App 被杀、服务器 5xx），不知道服务器有没有存上。
        // 为什么不直接重发：如果上次改了正文，并且其实已经存上了，服务器的 revision 已经加 1（只有正文改动才会加），
        // 拿旧的 baseRevision 重发会和自己上次的写入冲突。所以先 GET 一次，用 receive() 核对。
        if draft?.unconfirmed == true {
            switch await client.loadDream(id) {
            case let .success(value):
                // 每个 await 之后都重新检查 current：等待期间用户可能删除了整本日记，这时结果作废。
                guard current(app) else { return }
                // receive() 用 revision 或 sentText 判断上次是否已经存上：存上了且内容一致，就删掉草稿（unsent 变成 false）；
                // 服务器被别处改过，就标记冲突。这两种情况都不需要再发请求。
                await receive(value, app: app)
                if draft?.conflict == true || draft?.unsent == false { return }
            case let .failure(failure):
            // 如果等待过程中用户删除了当前journal,没有流程了,直接退出
                guard current(app) else { return }
                // 只有 not_found 能继续往下走，其他错误（比如还是连不上）显示出来，草稿保持不动，下次再试。
                guard failure.code == "not_found", var kept = draft else { error = failure.message; return }
                // not_found 说明上次没存上，可以清掉“不确定”标记。
                kept.unconfirmed = false; kept.sentText = nil; draft = kept
                // 但如果这条梦以前在服务器上存在过（baseRevision > 0），现在却找不到了，说明它在别处被删除了：
                // 标记 missing，让用户选择另存为新的梦，而不是悄悄重新创建。
                if kept.baseRevision > 0 { missing = true; error = "This entry is no longer on the server. Save it as a new entry or discard the draft."; return }
            }
        }
        // 有冲突或服务器上已被删除时不发，必须先由用户在编辑器里处理。
        // sending 是草稿的一份副本（struct），下面的修改先作用在副本上。
        guard var sending = draft, !sending.conflict, !missing else { return }
        // A stored text that differs only by trailing blanks is kept as stored, so the server sees no text change.
        // ④ meaningfulText 去掉最后一个字后面的空行和空格。如果去掉后和服务器上的文本一样，就原样发回服务器存的那份，
        // 服务器看不出文本有变化，就不会产生新版本，也不会再跑一次 organize（AI 摘要和标签）。
        let text = meaningfulText(sending.text)
        sending.text = dream.map { meaningfulText($0.text) == text ? $0.text : text } ?? text
        // 规范之后，标题、正文、日期、心情、标签都和服务器一致：根本没有修改，不发请求，只删掉本地草稿，回到阅读状态。
        if let dream, sending.matches(dream) {
            guard case .success = await app.store.deleteDraft(id) else { error = "Could not remove the local draft."; return }
            draft = Draft(dream: dream); isEditing = false; error = nil
            return
        }
        // ⑤ 本地先检查一遍，省掉一次一定会被拒绝的请求。服务器也会检查（dreams.py），不依赖客户端。检查长度是否合法
        // 用 unicodeScalars 计数，和后端 Python 的 len() 一致。
        // “或者不比原来长”：已经超过上限的梦（比如上限调低之前存的），仍然可以编辑、缩短，这条规则和后端相同。
        let length = sending.text.unicodeScalars.count
        guard !sending.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, // 检查有效字符；
              (length <= app.limits.maxDreamChars || length <= (dream?.text.unicodeScalars.count ?? 0)), //文本长度上限被降低后，旧dreamlog如果被截断至新limit以下可以send;
              (sending.title?.unicodeScalars.count ?? 0) <= app.limits.maxTitleChars else { error = "Text or title is empty or exceeds its limit."; return }
        // ⑥ 先写日志再发请求：标记 unconfirmed，并记下这次发出的文本 sentText，写进 SQLite 之后才发请求。
        // 这样请求途中 App 被杀或断网，下次打开就知道这次“可能已经存上了”，会走步骤 ③ 核对，而不是盲目重发。
        // 这一步写不进 SQLite 就不发请求，宁可不发，也不能出现“发了却没有记录”。
        sending.unconfirmed = true; sending.sentText = sending.text
        draft = sending
        guard await persist(sending, app: app) else { return }
        // PUT /v1/dreams/{id}。sending.save 会转换成 DreamSave，带上 baseRevision：
        // 正文有改动、而服务器的 revision 已经不等于 baseRevision 时，服务器返回 409 revision_conflict（dreams.py）。
        // AI 开关（permissions）只在第一次创建时发送，之后由详情页单独修改。
        let result = await client.saveDream(id, value: sending.save)
        guard current(app) else { return }
        // ⑦ 处理结果
        switch result {
        case let .success(value):
            // 成功：用服务器返回的记录（新的 revision、服务器时间）替换本地，然后删掉草稿，退出编辑状态。
            dream = value
            if case .success = await app.store.deleteDraft(id) {
                //Draft(dream: value)（JournalModels.swift:169）
                // 用服务器刚返回的版本生成一份干净的草稿：unsent = false，baseRevision 是新的 revision。
                // 界面只从 draft 读数据，所以 draft 不能变成 nil，否则页面会变空。
                draft = Draft(dream: value); isEditing = false; error = nil
            } else { error = "Saved on the server. Retry to clear the local draft." }
        case let .failure(failure):
            // 失败：草稿保留（验收标准“冲突和失败时保留本地输入”），并按失败类型分别处理：
            var kept = sending
            // uncertainSave（无响应、解码失败、被打断、5xx）：请求可能已经到达服务器，保留 unconfirmed，下次先核对；
            // 其他失败（4xx 校验错误、请求根本没发出去）可以确定没存上，清掉“不确定”标记。
            if !failure.uncertainSave { kept.unconfirmed = false; kept.sentText = nil }
            // revision_conflict：服务器上的版本比我的 baseRevision 新，编辑器会显示冲突卡片，让用户选择怎么合并。
            kept.conflict = failure.code == "revision_conflict"
            // not_found：服务器上没有这条梦了，编辑器会显示 “Save as a new journal entry”。
            conflictReloaded = false; missing = failure.code == "not_found"
            draft = kept
            // 把这些状态写回 SQLite，App 重启后也能恢复；错误信息交给 ErrorCard 显示。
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
        if draft.baseRevision == 0 && !draft.unconfirmed && draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if case .success = await app.store.deleteDraft(id) { return true }
            error = "Could not remove the empty draft."; return false
        }
        if !draft.unsent { return true }
        guard canSave(app) else { error = "Resolve the entry conflict or text limit before leaving. Your draft is kept."; return false }
        await save(app)
        return self.draft?.unsent == false
    }
}
