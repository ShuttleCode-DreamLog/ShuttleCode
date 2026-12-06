import Foundation
import Observation

@Observable
final class JournalModel {
    var items: [JournalItem] = []
    var drafts: [Draft] = []
    var filter = JournalFilter()
    var hasMore = false
    var ranked = false
    var error: String?
    var isLoading = false
    var rows: [JournalRow] {
        // Old empty drafts and list snapshots must not flash a row while an editor is closing.
        let visibleDrafts = drafts.filter { !$0.isEmptyNewText }
        let draftByID = Dictionary(uniqueKeysWithValues: visibleDrafts.map { ($0.dreamId, $0) })
        let itemIDs = Set(items.map(\.id))
        let local = visibleDrafts.filter { !itemIDs.contains($0.dreamId) && ($0.baseRevision == 0 || $0.unsent) }
            .map { JournalRow(id: $0.dreamId, draft: $0) }
        return local + items.map { JournalRow(id: $0.id, item: $0, draft: draftByID[$0.id]) }
    }
    func load(_ app: AppModel, more: Bool = false) async {
        guard app.noticeSeen, !app.deleting, !isLoading, let client = app.client else { return }
        isLoading = true
        let epoch = app.journalEpoch
        // Paint local drafts before the network round-trip so returning to Journal is not a blank wait.
        switch await app.store.drafts() {
        case let .success(value): drafts = value
        case .failure:
            error = "Could not read your local drafts. Unlock the phone and try again."
            isLoading = false
            return
        }
        guard epoch == app.journalEpoch, !app.deleting else { isLoading = false; return }
        let result = await client.loadJournal(filter: filter, offset: more ? items.count : 0)
        guard epoch == app.journalEpoch, !app.deleting else { isLoading = false; return }
        switch result {
        case let .success(page):
            let existing = Set(items.map(\.id))
            items = more ? items + page.items.filter { !existing.contains($0.id) } : page.items
            hasMore = page.hasMore; ranked = page.ranked ?? false; error = nil
        case let .failure(failure):
            if !more { items = [] }
            hasMore = false; error = failure.message
        }
        isLoading = false
        // Story map v2 still resends waiting drafts on every journal load, including when the connection returns.
        // The list is shown first; queued uploads must not delay browsing, then one refresh picks up what was sent.
        //!more：只有加载第一页或刷新时才重发草稿，翻页时不重发。
        //await sendQueued(app)：把本地还没发出去的草稿逐条重发，有任意一条送到服务器就返回 true。正在编辑器里打开的梦会跳过（app.editing）。
        //epoch == app.journalEpoch：重发期间日记没有被删掉重建。
        //!app.deleting：现在也不在删除过程中。
        //全部成立时，再 load(app) 一次，让列表显示刚发出去的那些梦的服务器版本。
        if !more, await sendQueued(app), epoch == app.journalEpoch, !app.deleting {
            await load(app)
        }
    }
    // 【代码评审速查】sendQueued：把手机上还没发到服务器的草稿（离线时写的、保存失败留下的）逐条重发。
    // 调用位置：只有上面 load() 的末尾，并且只在刷新第一页时（!more）调用。Journal 的 load() 会在这些时候运行：
    //   打开 Journal（.task）、下拉刷新（.reloadable）、网络恢复（AppModel.watchConnection 让 refreshes 加 1，
    //   JournalView 的 onChange 收到后重新加载）、编辑器关闭（refreshes 加 1）。
    // 步骤：① 从 SQLite 读出所有草稿 → ② 选出要发的（有改动、没冲突、不在编辑器里）
    //      → ③ 每条新建一个 DreamModel，load() 和服务器核对 → ④ 还需要发、并且能发，就 save()
    //      → ⑤ 发不出去就停，剩下的等下一次 → ⑥ 返回是否至少发出了一条。
    // 对应需求：story map R2 “连接恢复后同步排队的梦”（课程允许跳过，DreamLog 做了）；
    //   验收标准 “Unsent text persists in local SQLite drafts … uncertain saves reconcile with the server before retrying”。
    // 设计理由：
    //  - 不另写一套上传逻辑，直接复用 DreamModel 的 load() + save()：核对上次不确定的保存、规范文本、检查长度、
    //    先记 unconfirmed 再发请求、按 revision 检查冲突，这些规则都只有一份，编辑器和后台重发的行为完全一致。
    //  - 一条一条按顺序发，不并发：代码简单；第一条发不出去，就能判断服务器连不上，不用让后面每一条都各等一次超时。
    //  - 跳过 app.editing 里的梦：编辑器打开着的那条，由编辑器自己的 DreamModel 负责保存；
    //    两个 DreamModel 同时保存同一行草稿，会互相覆盖 unconfirmed、sentText 这些状态。
    //  - 跳过有冲突的草稿：冲突必须由用户在编辑器里选择怎么处理，后台不能替用户决定。
    // 常见修改：想改成全部并发发送，可以用 withTaskGroup，但要去掉“第一条失败就停”的判断，并考虑同时发出的请求数。
    // Each waiting draft uses the dream's own save logic, one at a time. Returns whether any draft reached the server.
    private func sendQueued(_ app: AppModel) async -> Bool {
        // ① 读出 SQLite drafts 表里的所有草稿，按 updated_at 从新到旧排列（LocalStore.drafts()）。
        // 读不出来（比如手机锁着）就什么都不发，返回 false，load() 也就不会再刷新一次。
        guard case let .success(stored) = await app.store.drafts() else { return false }
        // 记录有没有至少一条送到了服务器，load() 靠它决定要不要再刷新一次列表。
        var sent = false
        // ② for … where：只遍历满足条件的草稿。
        //   unsent：有改动还没到服务器（已经保存成功的草稿，unsent 是 false，不用再发）；
        //   !conflict：有冲突的要等用户处理；
        //   !app.editing.contains：编辑器正打开着的梦交给编辑器，见上面的设计理由。
        for draft in stored where draft.unsent && !draft.conflict && !app.editing.contains(draft.dreamId) {
            // ③ 每条草稿新建一个 DreamModel，和打开编辑器时用的是同一个类，所以保存规则完全一样。
            let dream = DreamModel(id: draft.dreamId)
            // load() 读出这条草稿，并 GET 服务器上的版本，交给 receive() 核对：
            //   上次其实已经存上了 → 删掉草稿，unsent 变成 false；服务器被别处改过 → 标记冲突；
            //   服务器上找不到了 → 标记 missing。这三种情况下面都不会再发。
            // load() 还会记下当前的 journalEpoch，之后整本日记被删除，save() 里的 current(app) 就会拦住请求。
            await dream.load(app)
            // ④ 核对之后仍然有改动，并且 canSave 通过（正文不为空、长度合法、没有冲突、没有 missing、没在发送或加载中），才发。
            // 不满足就 continue 跳过这一条，继续下一条：它要么不用发了，要么得等用户在编辑器里处理。
            guard dream.draft?.unsent == true, dream.canSave(app) else { continue }
            // 走和编辑器 Save dream 完全相同的 save()：先把 unconfirmed 写进 SQLite，再发 PUT /v1/dreams/{id}。
            await dream.save(app)
            // A draft that is still unsent means the server is out of reach; the others wait for the next load.
            // ⑤ save() 之后还是 unsent，说明这次没存上（多半是连不上服务器），就 break 停下，
            // 剩下的草稿留在 SQLite 里，等下一次 load()（比如网络恢复时）再发。
            if dream.draft?.unsent == true { break }
            // 走到这里说明这条已经存上了，save() 也已经删掉了它的本地草稿。
            sent = true
        }
        // ⑥ true：至少有一条到了服务器，load() 会再刷新一次，让列表显示这些梦在服务器上的版本。
        // 刷新时再调用 sendQueued，已经发出的草稿不再是 unsent，所以不会无限循环。
        return sent
    }
}
