import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    // 为什么要 @State：
    // 1. body 是 struct 的只读 getter（非 mutating），self 不可变，普通 var 能读不能赋值；
    //    body 里的闭包（如 onChange）捕获的是同一个不可变 self，所以闭包里也改不了。
    // 2. 上层 View 的 body 重算时会重新执行 RootView()，生成新的 struct，普通属性会回到初始值。
    //    body 读过的 @State、@Observable 属性、@Environment 值或上层传入的参数一变，就会重算。
    // 3. @State 把值存在 SwiftUI 管理的外部存储里，struct 只持有把手（nonmutating set），
    //    struct 重建时按它在视图树上的位置把存储交还；View 从树上移除时（如切走 tab）才销毁。
    // 为什么 private：@State 的初始值只在第一次创建存储时生效，外部传入的值会被忽略；
    // private 让编译器生成的逐属性 init 变成 private，外部无法传值，避免这个坑。
    // wasBackground 的用途：区分真正进过后台再回来和短暂的 inactive（下拉通知中心、系统弹窗），
    // 只有前者才 refreshes += 1 让所有页面重新读数据。
    @State private var wasBackground = false
    var body: some View {
        //Binding 是一个“既能读、又能写”的引用：
        // 拿到它的 View 可以读这个值，也可以把它改掉，但这个值并不归它所有。
        // $ 前缀的意思就是“给我这个值的 Binding”
        //从 Environment 拿到对象后，
        // 在 body 里用 @Bindable 包一下。
        //对象是用 @State 持有的：可以直接写 $model.xxx，因为 @State 本身就提供 $。
        //对象来自 @Environment 或者作为普通参数传进来：需要 @Bindable，才能写 $。
        @Bindable var model = model
        // Group：透明容器，不影响布局也不画任何东西，只是把 if/else 包成一个 View，后面才能统一接修饰符。
        // Group { … } 是尾随闭包，闭包是 @ViewBuilder：里面可直接写 if/switch，每个分支写一个 View，不用 return。
        // if/else 是语句不是值，不能直接接 .task；不用 Group 就得在每个分支各写一遍 .tint/.task/.onChange。
        // 注意：Group 上的修饰符作用到每个成员，即当前显示的那个分支；分支切换时旧分支的 .task 被取消，新分支的重新启动。
        // 这里无害：start() 有 guard !ready && !loading，watchConnection() 只是重新监听。
        // “整个 App 只启动一次”的任务应放到 DreamLogApp，或改用 ZStack 这类产生单一 View 的容器。
        // 对比：Group 不影响布局；VStack/HStack 竖排/横排子 View；ZStack 把子 View 叠在一起。
        Group {
            if model.deleting { DeletionView() }
            else if !model.ready {
                VStack(alignment: .leading, spacing: 16) {
                    if let error = model.error {
                        Text(error).font(.callout)
                        // Task { }：按钮的动作闭包是同步函数（非 async，从头执行到尾、中途不能暂停），不能直接 await，
                        // 所以用 Task 新开一个异步任务去跑 start()。
                        // 它继承当前 actor（MainActor），但不跟 View 绑定：View 消失也不会自动取消，发出去就不管了。
                        // 对比 .task：跟 View 绑定、自动取消；Task { }：不绑定、不自动取消，用在按钮、onChange 这类同步回调里。
                        Button("Try again") { Task { await model.start() } }.buttonStyle(.secondary)
                    } else { ProgressView("Opening DreamLog…") }
                }
                .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).dreamPage()
            } else if !model.noticeSeen { PrivacyNoticeView() }
            else if !model.signedIn { SignInView() }
            else {
                // The prototype's shell: one screen at a time above its own bottom bar; Home shows at launch and after ⌂.
                // 同样用 Group：无论当前显示 Home 还是某个 tab，都统一加上底部栏（safeAreaInset）和新建梦的 sheet。
                Group {
                    if model.showingHome { HomeView() }
                    else {
                        switch model.tab {
                        case .journal: JournalView()
                        case .patterns: PatternsView()
                        case .notes: NotesView()
                        case .settings: SettingsView()
                        }
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { BottomBar() }
                //onDismiss: { model.refreshes += 1 }：→ 编辑器一关闭就发出刷新信号，onDismiss 用来指定弹窗关闭之后要执行的代码
                //$model.newDream：一个 Binding<EntryRoute?>。值不是 nil 时弹出页面；页面关闭时，SwiftUI 通过这个 Binding 把它设回 nil。
                //{ entry in ... }：尾随闭包，entry 就是那个 EntryRoute。
                .sheet(item: $model.newDream, onDismiss: { model.refreshes += 1 }) { entry in
                    NavigationStack { DreamEditorView(id: entry.id, newEntry: true) }
                }
            }
        }
        // .tint：设置强调色，按钮、链接、开关、进度条等控件默认用它；通过 Environment 传给所有子 View。
        // .sage 是 Theme.swift 里 extension Color 定义的绿色（Color.sage，浅色和深色模式各一个值）。
        .tint(.sage)
        // .task：View 出现时启动一个异步任务，生命周期跟 View 绑定，View 消失时自动取消（结构化并发，不用手动管理）。
        // 闭包本身是 async，可以直接 await，并继承 MainActor。
        // 两个 .task 是两个独立、同时运行的任务：watchConnection() 是永不结束的 for await 循环，
        // 分开写才能让它和 start() 互不等待。
        .task { await model.start() }
        .task { await model.watchConnection() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { wasBackground = true }
            if phase == .active {
                if wasBackground && model.ready { model.refreshes += 1 }
                wasBackground = false
                // onChange 的闭包也是同步函数（非 async），同样要用 Task { } 才能 await：已就绪就 load() 重读数据，否则重新 start()。
                Task { if model.ready { await model.load() } else { await model.start() } }
            }
        }
    }
}
