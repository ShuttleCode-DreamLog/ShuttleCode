import Foundation
import SQLite3

actor LocalStore {
    let folder: URL
    private var database: OpaquePointer?
    init(folder: URL) { self.folder = folder }

    func open() -> Result<Void, StoreError> {
        guard database == nil else { return .success(()) }
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
            var protectedFolder = folder
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try protectedFolder.setResourceValues(values)
            let recordings = folder.appending(path: "Recordings")
            try manager.createDirectory(at: recordings, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUnlessOpen])
            var protectedRecordings = recordings
            try protectedRecordings.setResourceValues(values)
        } catch { return .failure(.filesFailed) }
        guard sqlite3_open(folder.appending(path: "local.sqlite").path, &database) == SQLITE_OK else {
            if let database { sqlite3_close(database) }
            database = nil
            return .failure(.openFailed)
        }
        var version: OpaquePointer?
        guard sqlite3_prepare_v2(database, "PRAGMA user_version", -1, &version, nil) == SQLITE_OK else {
            sqlite3_close(database)
            database = nil
            return .failure(.openFailed)
        }
        let hasVersion = sqlite3_step(version) == SQLITE_ROW
        let storedVersion = sqlite3_column_int(version, 0)
        sqlite3_finalize(version)
        guard hasVersion && (storedVersion == 0 || storedVersion == 1 || storedVersion == 2) else {
            sqlite3_close(database)
            database = nil
            return .failure(.openFailed)
        }
        let sql = """
        CREATE TABLE IF NOT EXISTS drafts (
            dream_id TEXT PRIMARY KEY,text TEXT NOT NULL DEFAULT '',title TEXT,mood TEXT,
            dream_date TEXT NOT NULL,source TEXT NOT NULL,permissions TEXT NOT NULL,
            base_revision INTEGER NOT NULL DEFAULT 0,unsent INTEGER NOT NULL DEFAULT 1,
            conflict INTEGER NOT NULL DEFAULT 0,audio_file TEXT,audio_ms INTEGER,
            audio_uploaded INTEGER NOT NULL DEFAULT 0,audio_send_started INTEGER NOT NULL DEFAULT 0,
            unconfirmed INTEGER NOT NULL DEFAULT 0,sent_text TEXT,updated_at INTEGER NOT NULL
        );
        PRAGMA user_version=2;
        """
        let status = sqlite3_exec(database, sql, nil, nil, nil)
        guard status == SQLITE_OK else {
            sqlite3_close(database)
            database = nil
            return .failure(.statementFailed(code: status))
        }
        var columns: OpaquePointer?
        sqlite3_prepare_v2(database, "PRAGMA table_info(drafts)", -1, &columns, nil)
        var hasTags = false
        while sqlite3_step(columns) == SQLITE_ROW {
            if let name = sqlite3_column_text(columns, 1), String(cString: name) == "tag_ids" { hasTags = true }
        }
        sqlite3_finalize(columns)
        if !hasTags && sqlite3_exec(database, "ALTER TABLE drafts ADD COLUMN tag_ids TEXT", nil, nil, nil) != SQLITE_OK {
            sqlite3_close(database); self.database = nil
            return .failure(.openFailed)
        }
        return .success(())
    }
    // 【代码评审速查】saveDraft：把一份草稿（Draft）写进手机 SQLite 的 drafts 表，没有就插入，有就覆盖。
    // 调用位置：只有 DreamModel.writeDraft，而它由 change()（每次输入）和 persist()（save() 发请求前记下“已发出”、失败后保留状态）调用。
    // 数据库文件：Application Support/DreamLog/local.sqlite，App 启动时 AppModel.start() 调用 open() 打开并建表。
    // 步骤：① 检查数据库已打开 → ② 把权限编码成 JSON 文本 → ③ 拼出 upsert SQL → ④ 编译语句
    //      → ⑤ 绑定文本列 → ⑥ 绑定整数列 → ⑦ 执行，返回成功或失败。
    // 拼出来的 SQL 是：
    //   INSERT INTO drafts(dream_id,text,…,tag_ids) VALUES(?,?,…,?)
    //   ON CONFLICT(dream_id) DO UPDATE SET text=excluded.text,…,tag_ids=excluded.tag_ids
    // 对应验收标准：“Unsent text persists in local SQLite drafts”；项目规则要求原子 upsert，不用 DELETE + INSERT。
    // 设计理由：
    //  - upsert 是一条语句，原子执行：要么写进新草稿，要么旧草稿原样保留，不会出现“删了旧的、新的没写进去”的空档。
    //    dream_id 是主键，所以一条梦在本地永远只有一行草稿。
    //  - 用 ? 占位符再绑定值，而不是把文本拼进 SQL：用户正文里有单引号（比如 I'm）也不会把 SQL 弄坏，也不会被当成 SQL 执行。
    //  - 直接用 SQLite C API，不用 Core Data / SwiftData / ORM：只有一张小表，手写一条 upsert 最直接，也不加依赖（项目规则禁止 ORM）。
    //  - LocalStore 是 actor：同一时间只有一个调用在用这个数据库连接，两次写入不会交错。调用方因此要 await。
    //  - 每次都重新 prepare，不缓存语句：change() 已经把连续输入合并成少量写入，这点开销可以忽略。
    // 常见修改：草稿加一列时，① open() 里参照 tag_ids 用 ALTER TABLE 加列；② 列名追加到 columns 末尾；
    //   ③ 在 texts 或 numbers 里加 (19, 值)，编号必须等于它在 columns 里的位置（从 1 开始）；④ drafts() 的 SELECT 也要读出来。
    func saveDraft(_ draft: Draft) -> Result<Void, StoreError> {
        // ① database 是 open() 成功后才有的连接指针；没打开（比如手机锁着、文件打不开）就不写。
        guard let database else { return .failure(.openFailed) }
        if draft.isEmptyNewText { return deleteDraft(draft.dreamId) }
        // ② SQLite 没有对象类型，AI 开关（Permissions 结构体）先编码成 JSON 字符串再存，读的时候 drafts() 再解码回来。
        guard let permissions = try? JSONEncoder().encode(draft.permissions), let permissionText = String(data: permissions, encoding: .utf8) else { return .failure(.filesFailed) }
        // ③ 列名只写这一次，下面的 SQL 由它生成；列的顺序就是下面绑定用的编号（dream_id 是 1，tag_ids 是 18）。
        let columns = ["dream_id", "text", "title", "mood", "dream_date", "source", "permissions", "base_revision", "unsent", "conflict", "audio_file", "audio_ms", "audio_uploaded", "audio_send_started", "unconfirmed", "sent_text", "updated_at", "tag_ids"]
        // 三段拼接：列名用逗号连起来；VALUES 里放 18 个 ?；DO UPDATE SET 里每列写成 列=excluded.列。
        // excluded 指“这次本来要插入的那一行”，所以冲突时就用新值覆盖旧值。
        // dropFirst() 去掉 dream_id：它是判断冲突的主键，不需要更新自己。
        let sql = "INSERT INTO drafts(\(columns.joined(separator: ","))) VALUES(\(Array(repeating: "?", count: columns.count).joined(separator: ","))) ON CONFLICT(dream_id) DO UPDATE SET \(columns.dropFirst().map { "\($0)=excluded.\($0)" }.joined(separator: ","))"
        // ④ prepare 把 SQL 文本编译成一条可执行的语句，statement 是指向它的指针；SQL 写错时这里就失败。
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { return .failure(.statementFailed(code: sqlite3_errcode(database))) }
        // defer：不管从哪里 return，离开函数前都释放这条语句，C API 不会自动回收，不释放就会泄漏内存。
        defer { sqlite3_finalize(statement) }
        // SQLITE_TRANSIENT（值是 -1）：告诉 SQLite 立刻复制一份传进来的字符串。
        // Swift 把 String 转成 C 字符串时用的是临时缓冲区，调用一结束就释放；不复制的话，执行时 SQLite 会读到已经释放的内存。
        // Swift 导入不了这个 C 宏，所以用 unsafeBitCast 把 -1 转成它要求的函数指针类型。
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        // ⑤ 文本列：(编号, 值)。SQLite 的 C API 按类型分成不同的 bind 函数，所以文本和整数分两组。
        // 可选值（title、mood、audioFile、sentText、tagIds）为 nil 时存成 NULL。
        // mood、source 是枚举，存它们的 rawValue 字符串；tagIds 是字符串数组，和 permissions 一样编码成 JSON 文本。
        let texts: [(Int32, String?)] = [(1,draft.dreamId),(2,draft.text),(3,draft.title),(4,draft.mood?.rawValue),(5,draft.dreamDate),(6,draft.source.rawValue),(7,permissionText),(11,draft.audioFile),(16,draft.sentText),(18,draft.tagIds.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) })]
        for (column, value) in texts {
            // -1 表示字符串长度由 SQLite 自己算（读到结尾的 \0 为止）。
            if let value { sqlite3_bind_text(statement, column, value, -1, transient) }
            else { sqlite3_bind_null(statement, column) }
        }
        // ⑥ 整数列。SQLite 没有布尔类型，Bool 存成 0 / 1；updatedAt 存成从 1970 年起的毫秒数，和后端时间戳的单位一致。
        // audioMs 可能是 nil（没有录音），用 map 转换，nil 仍然是 nil，存成 NULL。
        let numbers: [(Int32, Int64?)] = [(8,Int64(draft.baseRevision)),(9,draft.unsent ? 1 : 0),(10,draft.conflict ? 1 : 0),(12,draft.audioMs.map(Int64.init)),(13,draft.audioUploaded ? 1 : 0),(14,draft.audioSendStarted ? 1 : 0),(15,draft.unconfirmed ? 1 : 0),(17,Int64(draft.updatedAt.timeIntervalSince1970 * 1000))]
        for (column, value) in numbers {
            if let value { sqlite3_bind_int64(statement, column, value) }
            else { sqlite3_bind_null(statement, column) }
        }
        // ⑦ 执行。INSERT 这类不返回数据行的语句，成功时 step 返回 SQLITE_DONE；其他返回值都当失败，把错误码带回去。
        // 用 Result 返回而不是 throw（项目规则）：调用方 writeDraft 失败时显示 “Could not save this draft on the phone…”。
        let status = sqlite3_step(statement)
        return status == SQLITE_DONE ? .success(()) : .failure(.statementFailed(code: status))
    }
    func drafts(_ id: String? = nil) -> Result<[Draft], StoreError> {
        guard let database else { return .failure(.openFailed) }
        var statement: OpaquePointer?
        let sql = "SELECT dream_id,text,title,mood,dream_date,source,permissions,base_revision,unsent,conflict,audio_file,audio_ms,audio_uploaded,audio_send_started,unconfirmed,sent_text,updated_at,tag_ids FROM drafts" + (id == nil ? "" : " WHERE dream_id=?") + " ORDER BY updated_at DESC,dream_id"
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { return .failure(.statementFailed(code: sqlite3_errcode(database))) }
        defer { sqlite3_finalize(statement) }
        if let id { sqlite3_bind_text(statement, 1, id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        func text(_ column: Int32) -> String? {
            guard let value = sqlite3_column_text(statement, column) else { return nil }
            return String(cString: value)
        }
        var drafts: [Draft] = []
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            guard let id = text(0), let content = text(1), let date = text(4), let source = text(5), let permissions = text(6), let decoded = try? JSONDecoder().decode(Permissions.self, from: Data(permissions.utf8)) else { return .failure(.statementFailed(code: SQLITE_CORRUPT)) }
            var draft = Draft(dreamId: id, dreamDate: date)
            draft.text = content; draft.title = text(2); draft.mood = text(3).map { Mood(rawValue: $0) ?? .unknown }
            draft.source = DreamSource(rawValue: source) ?? .unknown; draft.permissions = decoded
            draft.baseRevision = Int(sqlite3_column_int64(statement, 7)); draft.unsent = sqlite3_column_int(statement, 8) != 0
            draft.conflict = sqlite3_column_int(statement, 9) != 0; draft.audioFile = text(10)
            draft.audioMs = sqlite3_column_type(statement, 11) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(statement, 11))
            draft.audioUploaded = sqlite3_column_int(statement, 12) != 0; draft.audioSendStarted = sqlite3_column_int(statement, 13) != 0
            draft.unconfirmed = sqlite3_column_int(statement, 14) != 0; draft.sentText = text(15)
            draft.updatedAt = Date(timeIntervalSince1970: Double(sqlite3_column_int64(statement, 16)) / 1000)
            if let tags = text(17) {
                guard let ids = try? JSONDecoder().decode([String].self, from: Data(tags.utf8)) else { return .failure(.statementFailed(code: SQLITE_CORRUPT)) }
                draft.tagIds = ids
            }
            drafts.append(draft)
            status = sqlite3_step(statement)
        }
        return status == SQLITE_DONE ? .success(drafts) : .failure(.statementFailed(code: status))
    }
    func draft(_ id: String) -> Result<Draft?, StoreError> { drafts(id).map { $0.first { $0.dreamId == id } } }
    func deleteDraft(_ id: String) -> Result<Void, StoreError> {
        guard let database else { return .failure(.openFailed) }
        let existing = draft(id)
        guard case let .success(draft) = existing else { return existing.map { _ in () } }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, "DELETE FROM drafts WHERE dream_id=?", -1, &statement, nil) == SQLITE_OK else { return .failure(.statementFailed(code: sqlite3_errcode(database))) }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        let status = sqlite3_step(statement)
        guard status == SQLITE_DONE else { return .failure(.statementFailed(code: status)) }
        if let recording = draft?.audioFile {
            return Result { try FileManager.default.removeItem(at: folder.appending(path: "Recordings").appending(path: recording)) }.mapError { _ in .filesFailed }
        }
        return .success(())
    }
    func deleteEverything() -> Result<Void, StoreError> {
        if let database {
            guard sqlite3_close(database) == SQLITE_OK else { return .failure(.filesFailed) }
            self.database = nil
        }
        return Result {
            if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
        }.mapError { _ in .filesFailed }
    }
}
