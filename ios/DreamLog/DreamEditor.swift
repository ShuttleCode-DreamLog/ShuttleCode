import SwiftUI

// The prototype's capture screen: the title and text boxes, then date and mood; Save dream saves and closes. Title and text are edited
// together, as on a life note; a title left empty is named by the AI with the summary and tags, and a title of the user's own is
// never replaced. The microphone below the text box speaks into it on the phone (`Dictation`); the dream stays a text dream.
struct DreamEditorView: View {
    //@Environment(AppModel.self)：按类型从环境里取共享的 AppModel。
    @Environment(AppModel.self) private var app
    //\.dismiss 是一个 key path（指向某个属性的路径），
    // 这里取的是系统提供的"关闭当前页面"动作，用法是 dismiss()。
    @Environment(\.dismiss) private var dismiss
    //\.scenePhase：App 当前在前台还是后台。
    @Environment(\.scenePhase) private var scenePhase
    //编辑器自己的大脑。页面重画多少次都还是同一个 DreamModel
    //旧的 DreamModel 被交给新的 struct 继续使用。
    //方法调用 → Model 变化 → body 重算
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
    // 【代码评审速查】梦的编辑器：同一个 View 有“编辑”和“阅读”两种状态，由 model.isEditing 切换。
    // 功能 → 位置：
    //  - 加载中 / 错误 / 重试：body 开头的 ProgressView、ErrorCard，以及末尾的 Try again
    //  - 编辑表单（标题、正文、日期、心情、标签、冲突处理、Cancel / Save dream）：capture(draft)
    //  - 阅读状态（日期 · 心情、正文、Edit 按钮）：else if let dream 分支
    //  - 删除、放弃修改、未保存离开三种确认：三个 confirmationDialog
    //  - 打开时读取，离开或进后台时自动保存：.task / .onDisappear / .onChange(of: scenePhase)
    // 数据流：用户操作 → 调用 DreamModel 的方法 → @Observable 属性变化 → body 重算。
    // 设计理由：View 只管界面，读写 SQLite 草稿和服务器都在 DreamModel；
    // 这样 JournalModel 重发离线草稿时能复用同一套 load/save 逻辑，不用再写一遍。
    var body: some View {
        // 正文框最少 240 点高，加上日期、心情、标签，内容会超过一屏，所以放进 ScrollView。
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                // 加载和错误分开判断而不用 if/else：重新加载时，上一次的错误可能还在，两者会同时显示。
                if model.isLoading { ProgressView("Loading entry…") }
                // 显示 DreamModel 写入的错误（保存失败、冲突、读不到草稿等）。只显示，不清空输入：
                // 验收标准要求保存失败或冲突时保留用户的输入。
                if let error = model.error { ErrorCard(error) }
                // 界面只认 draft：新建的梦是一份空草稿；打开已保存的梦时，receive() 会用服务器版本生成一份 Draft(dream:)。
                if let draft = model.draft {
                    // 编辑状态：新建的梦、从详情页 Edit 打开、或本地有未发送的改动时为 true。
                    if model.isEditing { capture(draft) }
                    // 阅读状态：显示服务器上的版本。点 Edit 只改 isEditing，同一个页面切换成编辑表单，不重新创建 View。
                    else if let dream = model.dream {
                        HStack(alignment: .firstTextBaseline) {
                            // 拼成 “Nov 12, 2026 · Anxious”。没有心情时 map 得到 nil，compactMap 去掉它，就只显示日期。
                            Hint([displayDate(dream.dreamDate), dream.mood.map { $0.rawValue.capitalized }].compactMap(\.self).joined(separator: " · "))
                            Spacer()
                            Button("Edit", systemImage: "pencil") { model.isEditing = true }.buttonStyle(.secondary)
                        }
                        // textSelection：允许长按选中、复制正文。
                        Text(dream.text).font(.callout).textSelection(.enabled)
                    }
                // 加载已经结束却还没有草稿，说明读取失败（SQLite 读不出来或服务器出错）。给一个重试按钮，避免页面一直空白。
                } else if !model.isLoading {
                    Button("Try again") { Task { await model.load(app) } }.buttonStyle(.secondary)
                }
            }
            // 占满宽度、内容靠左，四周留 24 点边距，按原型 DreamLog_User_Test.html 的版式。
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        } // ScrollView { VStack { … } }  页面内容
        // Theme.swift：墨色文字加纸色背景，统一原型的配色。
        .dreamPage()  //外观和页面框架
        // Shell.swift 的 Page：隐藏系统导航栏，换成原型的 Header（标题、‹ 或 Done、删除按钮），点空白处收起键盘。
        // aboveBar: false：编辑器以弹窗打开，下面没有底部栏，不用给它留边距。
        .page(header, aboveBar: false)
        // 保存或删除进行中时，整个页面禁用，防止重复提交，也防止请求途中修改内容。
        // DreamModel 的方法里还有 guard !isSending，界面和逻辑各挡一层。
        .disabled(model.isSending)
        // 三个确认对话框：isPresented 绑定到对应的 @State 布尔值，设为 true 就弹出，用户选完后 SwiftUI 自动设回 false。
        // 删除：不可恢复的操作必须先确认（验收标准 “confirm deletion of an individual entry”）。
        // 删除成功（model.deleted）才关闭页面；失败就留在页面上显示错误，输入不会丢。
        .confirmationDialog("Delete this journal entry and any draft on this phone? This cannot be undone.", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete entry", role: .destructive) { Task { await dictation.cancel(); await model.delete(app); if model.deleted { dismiss() } } }
        }
        // Revert changes：出现冲突时，用户选择 “Use the stored text”（采用服务器版本）就会弹出这个对话框。
        // 这会丢掉本地改动，所以要先确认。
        .confirmationDialog("Revert changes to this journal entry?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
            Button("Revert changes", role: .destructive) { Task { await model.revert(app) } }
        }
        // The life note editor's Cancel: unsaved changes are saved, dropped, or kept for more editing.
        // 点 Cancel 时如果有未发送的改动，给出三个选择：Save and close 保存后关闭；Discard 丢弃本地改动，
        // 成功（没有 error）才关闭；Keep editing 什么也不做，role: .cancel 让它显示成取消样式。
        .confirmationDialog("This dream has unsaved changes.", isPresented: $confirmingClose, titleVisibility: .visible) {
            Button("Save and close") { saveAndClose() }
            Button("Discard", role: .destructive) { Task { await model.revert(app); if model.error == nil { dismiss() } } }
            Button("Keep editing", role: .cancel) {}
        }
        // Over a dream's screen only Done closes the editor, so its save finishes before that screen reads the dream again.
        // 禁止下滑关闭弹窗的两种情况：
        // 1) presented：从详情页打开时只能点 Done 关闭，保证保存完成后，详情页才重新读取这条梦；
        // 2) isSending：请求进行中不能关，避免结果回来时页面已经没了。
        .interactiveDismissDisabled(presented || model.isSending)
        // 页面出现时：先把这条梦的 ID 登记到 app.editing，再读取本地草稿和服务器版本。
        // 登记的原因：JournalModel.sendQueued 重发离线草稿时会跳过正在编辑的梦，
        // 避免编辑器和后台重发同时保存同一份草稿。
        // 用 .task 而不是 Task { }：它跟页面绑定，页面消失时读取会被自动取消。
        .task { app.editing.insert(model.id); await model.load(app) }
        // 页面消失时（Save dream、Cancel、‹、下滑关闭）调用 close()，默认就是提交：
        // 有未发送的改动就保存，空的新梦直接删掉草稿。之后取消登记，让后台重发可以接管保存失败、还留在本地的草稿。
        // 这里必须用 Task { }：onDisappear 的闭包是同步函数，而且页面已经消失，.task 会被取消，
        // 只有不绑定页面的 Task 能把保存做完。
        // 对应需求：“commit by default on leaving/backgrounding”。
        .onDisappear { Task { await dictation.finish(); app.recording = false; await model.close(app); app.editing.remove(model.id) } }
        // App 进入后台或 inactive（锁屏、切到别的 App、下拉通知中心）时也调用 close() 提交，
        // 因为 App 之后可能被系统杀掉。打字时 DreamModel.change() 已经把草稿实时写进 SQLite，
        // 所以即使这次提交失败，草稿也还在本地，下次加载日记时会重发。
        .onChange(of: scenePhase) { _, phase in if phase != .active { Task { await dictation.finish(); await model.close(app) } } }
        // Delete my journal waits while the microphone is open (AppModel.isBusy).
        .onChange(of: dictation.phase) { _, phase in app.recording = phase != .idle }
    }

    // 【title】页眉标题：用户写了标题就显示标题，否则新建的梦显示 “New dream”，已有的梦显示 “Dream”。
    // 两个 ! 强制解包是安全的：前面的 isEmpty == false 已经保证 draft 和 title 都不是 nil。
    private var title: String { model.draft?.title?.isEmpty == false ? model.draft!.title! : newEntry ? "New dream" : "Dream" }
    // 【header】页面顶部的原型 Header（Shell.swift），由 body 里的 .page(header, …) 放到页面顶端，滚动时不动。
    // @ViewBuilder：让 if/else 的两个分支可以返回不同类型的 View。
    // Header(title) { 左边 } trailing: { 右边 }：多个尾随闭包，第一个是左侧按钮，trailing: 是右侧按钮。
    // 编辑状态和阅读状态的左右按钮不同，所以分成两个分支。
    @ViewBuilder private var header: some View {
        if model.isEditing {
            Header(title) {
                // 编辑状态的 ‹：离开时也提交（close() 会保存未发送的改动）。保存成功才 dismiss()，
                // 失败（冲突、超长）就留在页面上显示错误，输入不丢。
                BackButton { Task { await dictation.finish(); if await model.close(app) { dismiss() } } }
            } trailing: {
                // 右侧：请求进行中显示转圈；否则显示删除按钮（垃圾桶），点了先弹出删除确认（confirmingDelete）。
                // 无障碍标签按情况区分：草稿从没发到服务器时读作 “Discard draft”，否则读作 “Delete journal entry”。
                if model.isSending { ProgressView() } else if !presented, let draft = model.draft {
                    // Over a dream's screen, Delete Dream stays on that screen (EGMUIUX S03).
                    Button { confirmingDelete = true } label: { Image(systemName: "trash").font(.system(size: 20)).foregroundStyle(Color.danger) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(draft.baseRevision == 0 && !draft.unconfirmed && model.dream == nil ? "Discard draft" : "Delete journal entry")
                }
            }
        } else {
            // 阅读状态：没有未保存的东西，‹ 直接关闭。
            // 新建的梦或以弹窗打开时，用 BackButton(label: "Done")：同样是 ‹ 图标，VoiceOver 读作 Done，点了 dismiss() 关闭弹窗；
            // 从列表导航进来时用默认的 BackButton()，它自己调用 dismiss()，返回上一页。右侧不放东西（EmptyView）。
            Header(title) {
                if newEntry || presented { BackButton(label: "Done") { dismiss() } } else { BackButton() }
            } trailing: { EmptyView() }
        }
    }

    // 【capture】编辑表单，也就是原型的 “capture” 页面：标题、正文、字数、日期、心情、标签、冲突处理、Cancel / Save dream。
    // 只在 model.isEditing 时由 body 调用，参数 draft 是当前草稿（只用来读取，修改都通过 model.change）。
    // @ViewBuilder 函数：函数体里可以并列写多个 View，也可以写 if，它们会直接排进 body 的 VStack 里。
    // 关键设计：所有输入框都用手写的 Binding(get:set:)，而不是 $model.draft.title 这样的直接绑定。
    // 每次输入都要经过 model.change()：标记 unsent、记录时间、实时写进 SQLite，并检查 isSending 和 epoch。
    // 直接绑定会绕过这些步骤，用户的输入就可能没存到本地。
    @ViewBuilder private func capture(_ draft: Draft) -> some View {
        Eyebrow("Capture before it fades")
        Text("What do you remember?").font(.display)
        // 标题可选：只输入空格就存成 nil，保存后 organize 任务会让 AI 根据正文起标题；用户自己写的标题 AI 不会改。
        TextField("Title (optional)", text: Binding(get: { model.draft?.title ?? "" }, set: { value in
            model.change(app) { $0.title = value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : value }
        }))
        .font(.heading).field().accessibilityIdentifier("dreamTitle")
        // 正文：TextEditor 支持多行。minHeight 240 给出足够的输入区域；fixedSize(vertical: true) 让它随内容变高，
        // 由外层 ScrollView 滚动，不在框里再嵌一层滚动。scrollContentBackground(.hidden) 去掉系统背景，改用 .field() 的样式。
        // TextEditor 没有占位文字，所以正文为空时用 overlay 叠一行灰字；allowsHitTesting(false) 让点击穿透到输入框。
        // accessibilityIdentifier 供 UI 测试定位输入框。
        // 【语法拆解】这一行从外到内分四层（上面的标题框也是这种写法）：
        //  1) TextEditor(text: …)：多行输入框。参数 text 要一个 Binding<String>，也就是一条“能读、也能写回”的字符串通道：
        //     框里显示什么由它的 get 决定；用户改了文字，就调用它的 set。
        //  2) Binding(get:set:)：手写一个 Binding，由两个闭包组成：
        //     - get: { model.draft?.text ?? "" }
        //         SwiftUI 需要显示框里的文字时调用它。
        //         model.draft 的类型是 Draft?（可能为 nil）。?. 是可选链：draft 为 nil（还在加载）时，整个表达式得到 nil，不会崩溃；
        //         ?? "" 是空合并运算符：结果是 nil 时用空字符串代替，因为 TextEditor 只接受 String，不接受 String?。
        //     - set: { value in … }
        //         每次文字变化（打字、删除、粘贴），SwiftUI 都把框里的整段新文本作为 value 传进来，不是只传新增的那个字。
        //         “value in” 是闭包参数的写法，相当于 Python 的 lambda value: …。
        //  3) model.change(app) { $0.text = value }：尾随闭包，等价于 model.change(app, edit: { $0.text = value })。
        //     函数的最后一个参数是闭包时，可以写在括号外面。
        //     这个闭包的类型是 (inout Draft) -> Void：$0 是闭包的第一个参数，也就是 change() 里草稿的副本；
        //     inout 让闭包能直接修改这个参数，$0.text = value 就是把副本的正文换成框里的新文本。
        //     这里只说“改哪个字段”，什么时候能改、怎么存进 SQLite，都由 change() 统一处理。
        //  4) 读和写都指向同一个 model.draft，形成闭环：set → change() 修改 draft → draft 是 @Observable 属性，
        //     SwiftUI 收到变化 → 重新调用 get → 框里显示新文本。
        // 为什么不写 $model.draft.text：draft 是可选值，这样写编译不通过；就算解包后直接绑定，也会绕过 change() 里的
        // 检查、unsent 标记和 SQLite 写入（见上面 capture 的说明）。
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
        // 字数提示。上限来自 GET /v1/me 返回的 limits（默认 20000）。
        // 用 unicodeScalars.count 而不是 count：后端用 Python 的 len() 计数，按 Unicode 码点算；
        // Swift 的 count 按“用户看到的字符”算，一个组合 emoji 只算 1。两边算法不一样，客户端判断没超的文本可能被服务器拒绝。
        Hint("\(draft.text.unicodeScalars.count) / \(app.limits.maxDreamChars) characters")
        voiceInput(draft)
        // 日期：草稿里存的是 "yyyy-MM-dd" 字符串，表示“做梦的那一天”，不受时区影响；
        // DatePicker 需要 Date，所以 Binding 里用 journalDay / journalDate 两个函数互相转换。
        LabeledRow("Date") {
            DatePicker("Date", selection: Binding(get: { journalDay(model.draft?.dreamDate ?? journalDate()) }, set: { value in model.change(app) { $0.dreamDate = journalDate(value) } }), displayedComponents: .date)
                .labelsHidden()
        }
        // 心情：可以不选，所以选中值的类型是 Mood?。“Not specified” 用 tag(Mood?.none) 表示 nil，
        // 其他选项用 tag(Optional(mood))，类型必须和 selection 一致（都是 Mood?），否则选中后不会生效。
        // .unknown 留给服务器表示“无法判断”，不让用户手动选。
        LabeledRow("Mood") {
            Picker("Mood", selection: Binding(get: { model.draft?.mood }, set: { value in model.change(app) { $0.mood = value } })) {
                Text("Not specified").tag(Mood?.none)
                ForEach(Mood.allCases.filter { $0 != .unknown }, id: \.self) { mood in Text(mood.rawValue.capitalized).tag(Optional(mood)) }
            }.labelsHidden()
        }
        // 标签：TagLibrary.swift 的标签库选择器。选中的标签 ID 和文字一样，先通过 change() 记进草稿，跟着这条梦一起保存。
        // 返回 true 告诉选择器“已接受”。
        TagSelectionControl(selectedIDs: draft.tagIds ?? [], initialTags: model.dream?.customTags ?? []) { ids in
            model.change(app) { $0.tagIds = ids }
            return true
        }
        // unconfirmed：请求已经发出，但没收到服务器的答复（比如中途断网），不确定有没有存上。
        // 下次保存前，DreamModel 会先向服务器确认，再决定是否重发（验收标准 “uncertain saves reconcile with the server before retrying”）。
        if draft.unconfirmed { Hint("Not confirmed by the server yet") }
        // 冲突处理（验收标准 “text revisions prevent stale edits from overwriting stored text”）：
        // 保存时带上本地的 baseRevision，服务器版本号更新的话就返回 revision_conflict，DreamModel 把 draft.conflict 设为 true。
        // 用户先点 Reload stored version 看服务器上的文本（conflictReloaded），再从三个选项里选：
        //  - Keep both：把服务器文本接在我的文本后面；
        //  - Use my text：以服务器的最新版本号为基础，用我的文本覆盖；
        //  - Use the stored text：放弃本地改动，会先弹出 Revert 确认。
        // 无论怎么选，都不会悄悄丢掉任何一方的文本。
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
        // missing：服务器上这条梦已经不存在了（比如在别处被删掉），保存会返回 not_found。
        // 提供 “Save as a new journal entry”：saveAsNew() 换一个新 ID，把草稿当成一条新梦保存，用户写的内容不会丢。
        } else if model.missing {
            Button("Save as a new journal entry") { Task { await model.saveAsNew(app) } }.buttonStyle(.secondary)
        }
        // Cancel and Save end the page as on a life note, below the same hairline (10 November 2026, replacing Revert and ✓ in the
        // header); ‹ still saves on the way out, as leaving always has.
        // 一条细分隔线，下面是 Cancel（白色）和 Save dream（绿色）。
        // Save dream 在没有可保存的内容时禁用（见 saveable）。accessibilityIdentifier 供 UI 测试点击。
        Rectangle().fill(Color.line).frame(height: 1).padding(.top, 8)
        HStack(spacing: 10) {
            Button("Cancel") { cancel() }.buttonStyle(.secondary).accessibilityIdentifier("cancelJournal")
            Button("Save dream") { saveAndClose() }.buttonStyle(.primary).disabled(!saveable(draft)).accessibilityIdentifier("saveDream")
        }.padding(.top, 8)
    }
    // A new text dream stays in memory until it has content; leaving an empty composer saves nothing.
    // 【saveable】有没有可保存的东西。满足任意一条就算有：
    // 服务器上已经有这条梦（baseRevision != 0）、有一次没确认的保存、或者正文不是空白。
    // 新建的梦正文为空，就算“没东西可存”：Save dream 按钮禁用，关闭时 close() 直接删掉这份空草稿。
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
    // 【cancel】Cancel 按钮：先结束语音输入；有未发送的改动，并且有东西可存时，弹出 “Save and close / Discard / Keep editing” 让用户选；
    // 否则没什么可丢的，直接关闭。不默默丢弃用户的输入，也不在没有改动时多问一句。
    private func cancel() {
        Task {
            await dictation.finish()
            guard let draft = model.draft else { return }
            if draft.unsent && saveable(draft) { confirmingClose = true } else if await model.close(app) { dismiss() }
        }
    }
    // 【saveAndClose】Save dream 按钮和 “Save and close”：close() 保存未发送的改动，成功（返回 true）才关闭页面；
    // 失败时留在页面上，错误由 ErrorCard 显示，输入保留。这里用 Task { }，因为按钮动作是同步函数。
    private func saveAndClose() { Task { await dictation.finish(); if await model.close(app) { dismiss() } } }
}
