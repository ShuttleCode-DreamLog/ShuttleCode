import os
from datetime import datetime, timezone
from uuid import uuid4
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

import msgspec
from starlette.responses import Response
import db
import config
import tasks
from web import RequestError, json_response, read_body, resolve_user


async def save_output(connection, identity, dream_id, output_type, dream_revision, content, model, instruction_version, sources=()):
    # A generation is a new record with a new ID, not an upsert: the old output's tags and corrections must go with it (wiki 4.3.4).
    for row in await connection.execute_fetchall("SELECT id FROM outputs WHERE dream_id=? AND type=?", (dream_id, output_type)):
        await connection.execute("UPDATE outputs SET status='outdated' WHERE id=?", (row["id"],))
        await source_changed(connection, "output", row["id"])
    output_id = str(uuid4())
    await connection.execute("INSERT INTO outputs(id,user_id,dream_id,type,dream_revision,content,model,instruction_version,created_at) VALUES(?,?,?,?,?,?,?,?,?)", (output_id, identity, dream_id, output_type, dream_revision, msgspec.json.encode(content).decode(), model, instruction_version, config.now()))
    await connection.executemany("INSERT INTO sources(id,user_id,output_id,label,kind,source_id,source_revision,source_date,cut_to) VALUES(?,?,?,?,?,?,?,?,?)", [(str(uuid4()), identity, output_id, *source) for source in sources])
    await connection.execute("DELETE FROM outputs WHERE dream_id=? AND type=? AND id<>?", (dream_id, output_type, output_id))
    return output_id


async def source_changed(connection, kind, source_id):
    await connection.execute("UPDATE outputs SET status='outdated' WHERE id IN (SELECT output_id FROM sources WHERE kind=? AND source_id=? AND output_id IS NOT NULL)", (kind, source_id))
    # AI integration point: from the discussion increment, also mark stale every discussion whose ok reply has such a sources row.
    # Later replies were written with the earlier ones in view, so the whole discussion goes stale, not one reply (wiki 4.3.5).
    await connection.execute("UPDATE messages SET state='stale' WHERE dream_id IN (SELECT r.dream_id FROM sources s JOIN messages r ON r.id=s.message_id WHERE s.kind=? AND s.source_id=? AND r.state='ok')", (kind, source_id))


async def source_removed(connection, kind, source_id, deleted):
    # An exclusion removes only the sections resting on the source and keeps its rows, so a later deletion still finds every record (wiki 4.3.5).
    for row in await connection.execute_fetchall("SELECT s.output_id,s.label,o.content FROM sources s JOIN outputs o ON o.id=s.output_id WHERE s.kind=? AND s.source_id=?", (kind, source_id)):
        content = msgspec.json.decode(row["content"])
        content["sections"] = [] if deleted else [section for section in content.get("sections", []) if row["label"] not in section["citations"]]
        content["removed_sources"] = content.get("removed_sources", 0) + int(deleted)
        await connection.execute("UPDATE outputs SET status='outdated',content=? WHERE id=?", (msgspec.json.encode(content).decode(), row["output_id"]))
    # AI integration point: from the discussion increment, also mark stale or trim the discussions whose replies were given the source.
    # This reads the sources rows, so it runs before a deletion removes them.
    for row in await connection.execute_fetchall("SELECT r.dream_id,MIN(r.seq) AS first,MAX(r.state='ok') AS used FROM sources s JOIN messages r ON r.id=s.message_id WHERE s.kind=? AND s.source_id=? AND r.dream_id IS NOT NULL GROUP BY r.dream_id", (kind, source_id)):
        if deleted:
            await connection.execute("DELETE FROM messages WHERE dream_id=? AND role='assistant' AND seq>=?", (row["dream_id"], row["first"]))
        if deleted or row["used"]:
            await connection.execute("UPDATE messages SET state='stale' WHERE dream_id=?", (row["dream_id"],))
    if deleted:
        await connection.execute("DELETE FROM sources WHERE kind=? AND source_id=?", (kind, source_id))


async def dream_text_changed(connection, dream_id):
    await connection.execute("UPDATE outputs SET status='outdated' WHERE dream_id=?", (dream_id,))
    await connection.execute("UPDATE messages SET state='stale' WHERE dream_id=?", (dream_id,))
    await source_changed(connection, "dream", dream_id)
    # A foundation module imports a component module only inside the calling function (wiki 4.1.1, rule 4).
    import patterns
    await patterns.clear_dream_groups(connection, dream_id)
    owner = await connection.execute_fetchall("SELECT user_id FROM dreams WHERE id=?", (dream_id,))
    if owner:
        await patterns.schedule_refresh(connection, owner[0]["user_id"])
    # AI integration point: discussion staleness and visual versions join here in their increments (wiki 4.3.5).


async def description_revision(connection, dream):
    # The organization made for the present revision, or 0: a tag or summary correction raises it and so makes indexing new work (wiki 4.3.3, note 3).
    rows = await connection.execute_fetchall("SELECT revision FROM outputs WHERE dream_id=? AND type='organization' AND dream_revision=?", (dream["id"], dream["revision"]))
    return rows[0]["revision"] if rows else 0


def index_version():
    return f"{os.environ.get('EMBEDDING_MODEL', '')}:{config.EMBEDDING_DIMENSIONS}"


# 【代码评审速查】schedule_processing：看一条梦现在的状态，把它接下来该做的 AI 任务排进 tasks 表（后台 worker 再去领取执行）。
# 任务链：(transcribe 语音转文字，还没做) → organize 摘要、标签、标题 → analyze 分析 + index_dream 生成向量 → match_patterns 归入 pattern。
# 调用位置（凡是可能让下一步任务变成可以做的事件，都调用它一次）：
#   dreams.py：保存梦且正文变了、AI 开关打开或关闭分析、修改标签、organize 完成；
#   tasks.py：organize / transcribe 因非额度原因失败、服务重启时恢复卡住的任务；
#   patterns.py：index_dream / match_patterns 发现描述已经过期、启动时给还没有向量的梦补建（run_after 错开时间）。
# 步骤：① 读出这条梦 → ② 算 pending / ready / ended 三个状态 → ③ 排 organize，整理结束后再排 analyze
#      → ④ 整理结束（或者不分析）就排 index_dream → ⑤ 向量已经建好就排 match_patterns。
# 对应需求：保存文本梦时，每个新的正文 revision 都安排 organize；只改标题、心情、日期不排任何任务（revision 不变，key 也不变）；
#   wiki 4.3.6 rule 2-4 规定的先后顺序。
# 设计理由：
#  - 这是一个“按现状补齐”的函数，不记“上一步做到哪了”：每次都从数据库重新判断，所以调用多少次、从哪里调用都没关系。
#  - 幂等靠 request_key：key 里带 dream_id 和 revision，tasks.schedule 用 INSERT … ON CONFLICT(request_key) DO UPDATE … WHERE status='obsolete'，
#    同一个 key 已经有任务（等待、运行、完成、失败）就什么都不做，只有被标成 obsolete 的才重新激活。所以重复调用不会重复花 Vertex 额度。
#  - 正文一改 revision 就加 1，key 跟着变，新的一轮任务自然产生；旧 revision 的任务执行时发现过期，返回 Obsolete。
#  - 参数 connection 是调用方的事务：任务和触发它的修改（比如保存梦）在同一个事务里提交，要么一起成功，要么一起回滚，
#    不会出现梦存上了、任务却丢了，或者梦没存上、任务却排上了。
#  - cap_reached / ceiling_reached 是额度用完（个人每日上限 / 全站上限），不算“结束”：额度失败会挡住后面所有步骤，
#    等额度恢复后重试；其他原因的失败算结束，后面的步骤照常进行，不让一个失败卡住整条链。
# 常见修改：加一个在 organize 之后运行的新任务时，仿照 analyze：放在 `if ended:` 下面，request_key 带上 dream_id 和 revision，
#   再在 tasks.handlers 里注册处理函数；语音转写（rule 1）加在函数末尾的 AI integration point。
async def schedule_processing(connection, dream_id, run_after=None):
    # ① 读出这条梦。内部函数，调用方已经按 user_id 检查过归属，这里只按 id 查。
    rows = await connection.execute_fetchall("SELECT * FROM dreams WHERE id=?", (dream_id,))
    # 梦已经被删除（单条删除或整本日记删除），没有东西要排。
    if not rows:
        return
    dream = rows[0]
    # Organizing waits while recorded audio may still become the text, so a voice dream is organized once (wiki 4.3.6, rule 2).
    # ② pending：语音梦的录音还可能变成正文，要等转写结束。三个条件同时成立才算 pending：
    #   录音还在等上传或已上传（expected / uploaded）、用户允许转写、转写任务没有因为额度以外的原因失败。
    #   转写因额度失败时仍然算 pending，后面全部等着；因为别的原因失败，就不再等，用现有的正文继续。
    #   这样 organize 只在最终正文确定后跑一次，不会先整理一遍、转写完又整理一遍。
    pending = dream["audio_status"] in ("expected", "uploaded") and dream["allow_transcription"] and not await connection.execute_fetchall("SELECT 1 FROM tasks WHERE dream_id=? AND type='transcribe' AND status='failed' AND error_code NOT IN ('cap_reached','ceiling_reached')", (dream_id,))
    # ready：有正文，而且不用再等录音，才能开始处理。
    ready = bool(dream["text"]) and not pending
    # Organization of this revision has ended when its output exists or its task failed for a reason other than a limit.
    # ended：当前 revision 的整理已经结束。UNION ALL 合并两种情况，查到任意一行就算结束：
    #   outputs 表里已经有这个 revision 的 organization 结果；或者这个 revision 的 organize 任务因额度以外的原因失败了。
    #   execute_fetchall 返回行的列表，空列表在 Python 里是 False，所以 ended 可以直接当布尔值用。
    ended = await connection.execute_fetchall("SELECT 1 FROM outputs WHERE dream_id=? AND type='organization' AND dream_revision=? UNION ALL SELECT 1 FROM tasks WHERE request_key=? AND status='failed' AND error_code NOT IN ('cap_reached','ceiling_reached')", (dream_id, dream["revision"], f"organize:{dream_id}:{dream['revision']}"))
    # ③ 用户允许 AI 分析才整理和分析。allow_analysis 对应 Dream Detail 的 AI use 里的 “Analysis” 开关；
    #   “Keep out of AI processing” 会把所有开关一起关掉。
    if ready and dream["allow_analysis"]:
        # 排 organize。key 是 organize:梦ID:revision，同一个 revision 只会有一个 organize 任务。
        await tasks.schedule(connection, "organize", f"organize:{dream_id}:{dream['revision']}", dream["user_id"], dream_id, None, dream["revision"])
        # Analysis waits until organization of this revision has ended, so it can use the summary and tags; a limit holds both back (rule 3).
        # 整理结束后才排 analyze，分析时就能用上摘要和标签。organize 完成时会再调用一次本函数，那时 ended 为真，analyze 就排上了。
        # key 末尾的 :initial 表示这是该 revision 自动做的第一次分析，和用户点 Update Analysis 产生的分析区分开。
        if ended:
            await tasks.schedule(connection, "analyze", f"analyze:{dream_id}:{dream['revision']}:initial", dream["user_id"], dream_id, None, dream["revision"])
    # Indexing follows organization, or starts at once when analysis is off and organization will not run (rule 4).
    # ④ 用户允许 pattern（allow_patterns，对应 “Patterns and search” 开关）或允许历史参考（allow_history）才建向量。
    #   向量要用上整理出的标签，所以等整理结束；如果关了分析，organize 永远不会跑，等下去就永远建不了，所以直接开始，搜索也能找到这条梦。
    if ready and (dream["allow_patterns"] or dream["allow_history"]) and (ended or not dream["allow_analysis"]):
        # state = 梦ID:正文 revision:描述 revision。描述 revision 是 organization 结果自己的版本号，用户改了标签就加 1，
        # key 跟着变，向量就会按改过的标签重建（description_revision 上面的注释）。
        state = f"{dream_id}:{dream['revision']}:{await description_revision(connection, dream)}"
        # key 末尾再加 index_version()（嵌入模型名 + 维度）：换了嵌入模型，key 不同，所有梦都会重建向量。
        # 只允许历史参考、不允许 pattern 时 key 再带 ":history"，和允许 pattern 时建的向量区分开。
        index_key = f"index_dream:{state}:{index_version()}" + (":history" if not dream["allow_patterns"] else "")
        # run_after：最早什么时候执行。启动时补建向量会把每条梦错开一段时间，新写的梦不用排在整本日记后面。
        await tasks.schedule(connection, "index_dream", index_key, dream["user_id"], dream_id, None, dream["revision"], run_after)
        # ⑤ 向量已经建好（同一个 key 的 index_dream 已经 completed），并且允许 pattern 和分析，就排 match_patterns，把这条梦的标签归入 pattern。
        # 平时是 index_dream 完成时自己排 match_patterns（patterns.py 的 index_dream 末尾），key 和这里相同，不会重复；
        # 这里补的是另一种情况：向量早就建好了，用户后来才打开分析，index_dream 不会再跑，只能在这里排上。
        if dream["allow_patterns"] and dream["allow_analysis"] and await connection.execute_fetchall("SELECT 1 FROM tasks WHERE request_key=? AND status='completed'", (index_key,)):
            await tasks.schedule(connection, "match_patterns", f"match_patterns:{state}", dream["user_id"], dream_id, None, dream["revision"])
    # AI integration point: rule 1 (transcribe) is added with voice capture (wiki 4.1, rule 6).


def utc_day():
    return datetime.fromtimestamp(config.now() / 1000, timezone.utc).date().isoformat()


async def limit_reached(connection, identity, kind, day):
    counts = {r["user_id"]: r["count"] for r in await connection.execute_fetchall("SELECT user_id,count FROM usage WHERE user_id IN (?,'all') AND day=? AND kind=?", (identity, day, kind))}
    return "cap_reached" if counts.get(identity, 0) >= config.CAPS[kind] else "ceiling_reached" if counts.get("all", 0) >= config.CEILINGS[kind] else None


async def is_cap_reached(identity, kind):
    return await limit_reached(db.rwdb, identity, kind, utc_day())


async def charge(identity, kind):
    day = utc_day()
    async with db.tx() as connection:
        reached = await limit_reached(connection, identity, kind, day)
        if reached is None:
            # A charge that arrives just after the journal was deleted must not recreate the user's counter.
            await connection.execute("INSERT INTO usage(user_id,day,kind,count) SELECT ?,?,?,1 WHERE EXISTS(SELECT 1 FROM users WHERE id=?) ON CONFLICT(user_id,day,kind) DO UPDATE SET count=count+1", (identity, day, kind, identity))
            await connection.execute("INSERT INTO usage(user_id,day,kind,count) VALUES('all',?,?,1) ON CONFLICT(user_id,day,kind) DO UPDATE SET count=count+1", (day, kind))
    return reached


async def me_value(identity):
    rows = await db.rwdb.execute_fetchall("SELECT * FROM users WHERE id=?", (identity,))
    if not rows:
        raise RequestError(404, "not_found", "Journal no longer exists.")
    row = rows[0]
    account = await db.rwdb.execute_fetchall("SELECT email FROM accounts WHERE user_id=?", (identity,))
    day = utc_day()
    usage = {r["kind"]: r["count"] for r in await db.rwdb.execute_fetchall("SELECT kind,count FROM usage WHERE user_id=? AND day=?", (identity, day))}
    return {"user_id": identity, "email": account[0]["email"] if account else None, "timezone": row["timezone"], "reminder_weekday": row["reminder_weekday"], "use_history": bool(row["use_history"]), "limits": config.LIMITS, "usage": [{"kind": kind, "used": usage.get(kind, 0), "cap": cap} for kind, cap in config.CAPS.items()], "checkin_keep_days": config.CHECKIN_KEEP_DAYS}


async def get_me(request):
    return json_response(await me_value(await resolve_user(request)))


class SettingsUpdate(msgspec.Struct):
    timezone: str | msgspec.UnsetType = msgspec.UNSET
    reminder_weekday: int | None | msgspec.UnsetType = msgspec.UNSET
    use_history: bool | msgspec.UnsetType = msgspec.UNSET


async def put_me(request):
    identity = await resolve_user(request)
    fields = await read_body(request, SettingsUpdate)
    changes = {}
    if fields.timezone is not msgspec.UNSET:
        try:
            ZoneInfo(fields.timezone)
            changes["timezone"] = fields.timezone
        except (ZoneInfoNotFoundError, ValueError):
            pass
    if fields.reminder_weekday is not msgspec.UNSET:
        weekday = fields.reminder_weekday
        if weekday is not None and (type(weekday) is not int or not 1 <= weekday <= 7):
            raise RequestError(400, "invalid_request", "Reminder weekday must be 1 through 7 or null.")
        changes["reminder_weekday"] = weekday
    if fields.use_history is not msgspec.UNSET:
        changes["use_history"] = int(fields.use_history)
    if changes:
        async with db.tx() as connection:
            before = await connection.execute_fetchall("SELECT use_history FROM users WHERE id=?", (identity,))
            # Column names come solely from the fixed allowlist above.
            await connection.execute(f"UPDATE users SET {','.join(f'{column}=?' for column in changes)} WHERE id=?", (*changes.values(), identity))
            if before and before[0]["use_history"] and changes.get("use_history") == 0:
                # Discussions that drew on a note or an earlier dream, directly or through their analysis, start afresh (wiki 4.3.6).
                await connection.execute("UPDATE messages SET state='stale' WHERE dream_id IN (SELECT r.dream_id FROM sources s JOIN messages r ON r.id=s.message_id WHERE s.kind IN ('memory','dream') AND r.state='ok' AND r.user_id=?)", (identity,))
    return json_response(await me_value(identity))


async def delete_me(request):
    identity = await resolve_user(request)
    async with db.tx() as connection:
        dreams = await connection.execute_fetchall("SELECT id FROM dreams WHERE user_id=?", (identity,))
        await connection.execute("DELETE FROM usage WHERE user_id=?", (identity,))
        await connection.execute("DELETE FROM users WHERE id=?", (identity,))
    directory = request.app.state.data_dir
    for dream in dreams:
        for path in (directory / "audio").glob(f"{dream['id']}.*"):
            path.unlink(missing_ok=True)
    return Response(status_code=204)
