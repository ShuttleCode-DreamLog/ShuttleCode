# DreamLog JSON API

This page lists implemented routes. Routes and fields that the remaining Skeletal cards need are agreed in [SkeletalContracts.md](SkeletalContracts.md).

Origin: `https://127.0.0.1:8443`, the backend on the developer's Mac, which Debug and Release builds both use; the course server at `https://34.66.84.214` served the same paths until the app stopped using it on 6 December 2026. Every route below except `POST /v1/accounts` and `POST /v1/sessions` requires `Authorization: Bearer <lowercase UUID>`, the account's user ID that those two routes return (see Accounts). The app stores it only in device-only Keychain. Standalone development clients should use their own test UUID; never copy or print a real user's credential.

Send `Content-Type: application/json` for JSON bodies. Timestamps are Unix milliseconds. IDs are lowercase UUIDs chosen by the client before saving and reused on retry. Unknown body fields do not grant access. Errors use `{"error":"code","message":"message","request_id":"…","current_revision":null}` and the `X-Request-ID` header; conflicts include the current revision.

| Resource | Read | Write | Delete |
| --- | --- | --- | --- |
| Device settings | `GET /v1/me` | `PUT /v1/me` | `DELETE /v1/me` deletes all owned data |
| Journal | `GET /v1/dreams`, `GET /v1/dreams/{id}` | `PUT /v1/dreams/{id}`, `PUT /v1/dreams/{id}/permissions`, `PUT /v1/dreams/{id}/visuals/favorite` | `DELETE /v1/dreams/{id}` |
| Life notes | `GET /v1/memories`, `GET /v1/memories/{id}`, `POST /v1/memories/search` | `PUT /v1/memories/{id}` | `DELETE /v1/memories/{id}` |
| Note photos | `GET /v1/memories/{id}/photos/{photo_id}` | `PUT /v1/memories/{id}/photos/{photo_id}` | `DELETE /v1/memories/{id}/photos/{photo_id}` |
| Profile | `GET /v1/me/profile` | `PUT /v1/me/profile` | Remove keys or send empty `fields`; whole-user deletion also clears it |
| AI tasks | In `dream.tasks` and journal `status` | `POST /v1/tasks/{id}/retry` | Deleted with their dream or the whole journal |
| Analysis | `GET /v1/dreams/{id}/analysis` | `POST /v1/dreams/{id}/analysis/refresh` | Deleted with its dream |
| Patterns | `GET /v1/patterns` | `PUT /v1/patterns/groups/{id}/label`, `POST …/dismiss`, `POST …/split`, `DELETE /v1/patterns/groups/{id}`, `POST …/dreams`, `POST /v1/patterns/groups` | Groups without members, corrections or a user label are removed by the next refresh |

Lists return `{"items":[…],"has_more":false}`. Pass `limit` (1–200, default 50) and `offset` (default 0). Journal order is date descending, creation time descending, ID ascending; Notes order is recording time descending, ID ascending. Notes additionally accepts `ongoing=true` or `ongoing=false`.

Note search: `POST /v1/memories/search` with `{"query":"a walk by the lake","ongoing":true}` (`ongoing` optional) and the list's paging, ranked like dream search. The wording is embedded once (one unit of the day's text allowance); on the first page, up to `MAX_SEARCH_EMBEDS` (10) notes with Allow AI use on and no vector for their current revision are embedded first, newest first, and kept in `memory_vectors`, so later searches reuse them (notes are not indexed on save). Notes within `SEARCH_MAX_DISTANCE` (0.42, measured on dreams) come back closest first with `similarity`, then notes that carry the words literally with `similarity` null; `ranked` is true. A note with Allow AI use off is never embedded, and switching it off drops its vector. When the vector extension is missing, the allowance is used up or the embedding call fails, `ranked` is false and the search is literal title/text matching in list order (`%`, `_` and `\` match themselves; letters match regardless of ASCII case). A blank query lists every note; one longer than `max_message_chars` returns 413 `too_large`.

## Journal

Create with `base_revision: 0`; edit with the last returned revision:

```json
{
  "base_revision": 0,
  "text": "Invented dream by a blue lake.",
  "dream_date": "2026-10-08",
  "title": "Lake",
  "mood": "calm",
  "source": "text"
}
```

Text and dream_date are required. Dates use real `YYYY-MM-DD` calendar dates. Source is required on creation and immutable afterwards. Optional title/mood: omission preserves, null clears; blank title becomes null. Mood values: calm, happy, excited, confused, sad, anxious, afraid, angry. Optional creation permissions: transcription, analysis, discussion, history, patterns and visuals, all booleans defaulting true. Stored permissions are preserved by this route; change them with the permissions route below.

Success: 201 on creation, 200 on update/repeat, `{"dream":{…}}`. The object contains `id`, `text`, `revision`, `dream_date`, `title`, `mood`, `source`, `permissions`, `tasks`, `organization`, `favorite_visual_id`, `created_at`, `updated_at`. `tasks` and `organization` are described under AI tasks and Summary and tags below. Text limit: 20,000 characters; title: 120. Text must not be whitespace only. Text changes increase revision; metadata changes do not. A different text with a stale revision gets 409 `revision_conflict`.

Search: `POST /v1/dreams/search` with `{"query":"a quiet lake","tags":["lake"],"mood":"calm"}`. Optional `tags` (every listed tag must be among the dream's current tags, after normalization: trimmed, lower case, single spaces, with the user's corrections), `mood`, `from_date` and `to_date` narrow the dreams; the older single `tag` field still works. `query` then ranks the narrowed dreams by meaning: the wording is embedded once (one unit of the day's text allowance) and compared with each dream's vector, dreams within `SEARCH_MAX_DISTANCE` (cosine distance 0.42, measured on 21 October 2026) are returned closest first with their `similarity` (1 − distance), and a dream that carries the words literally but has no vector (its patterns switch is off, or it is not indexed yet) follows them with `similarity` null. The response's `ranked` is true then. When the vector extension is missing, the allowance is used up or the embedding call fails, `ranked` is false and the search is literal case-insensitive SQLite title/text matching in journal order (non-ASCII case folding is limited; `%` and `_` are literal characters). Search text is sent in the body, not the URL. Unsent local drafts are not server search results.

Tags to filter by: `GET /v1/tags` returns `{"tags":[{"category":"place","text":"blue lake","count":2}]}`, every effective tag of the user's current organizations with the number of dreams carrying it, most frequent first.

Journal list items contain id, dream_date, title, mood, revision, preview, summary, tags, similarity, status, favorite_visual_id and updated_at. `summary` is the current organization's summary, or null; `tags` are its effective tags as `{"category","text"}` in the order they were found, with the user's corrections applied and removed tags left out, or `[]`; `favorite_visual_id` is the saved image used as the Journal/Home card background, or null.

## Dream permissions

`PUT /v1/dreams/{id}/permissions` changes the six AI switches of an owned dream:

```json
{"analysis": false, "history": false}
```

Each of `transcription`, `analysis`, `discussion`, `history`, `patterns` and `visuals` is an optional boolean; only the switches sent change. Send all six as false for the app's "Keep out of AI processing" control. `{}` or a repeat of the stored values changes nothing. Success is 200 with `{"dream":{…}}`. The text revision is not raised, so an open editor keeps saving with its revision; `updated_at` changes only when a switch changes. `null`, numbers, strings or a non-object body get 400; another user's or a missing dream gets 404. Unknown fields are ignored and never change other dream fields. A change takes effect at once (wiki 4.3.6): turning `history` off removes the sections of other dreams' analyses that cited this dream and marks those analyses `outdated`; turning `analysis` or `patterns` off takes the dream out of its pattern groups and refreshes the findings; turning a switch on, or `analysis` off, schedules the dream's processing again as its switches allow. `transcription` has no effect until voice capture.

## Notes

Notes use the wiki's memory contract:

```json
{
  "base_revision": 0,
  "title": "Exam week",
  "text": "Invented life note: preparing for exams.",
  "event_date": null,
  "event_precision": "unknown",
  "is_ongoing": false,
  "allow_analysis": true
}
```

Required: base_revision and text, at most 2,000 characters. Text may be empty for a photo note; whitespace-only text is rejected. Optional title, at most 120 characters: omission preserves it, null or blank clears it (schema version 6). A note left untitled is named by the worker (`title_note`, schema version 10): when it is created, its text changes, or it still has no title, a note with text and Allow AI use on has its text, and only its text, sent to Gemini for a title of at most 48 characters (one unit of the day's `text` allowance). That title is written at the same revision and follows later text changes; sending it back unchanged keeps it the AI's, and any other title is the user's own and is never replaced. Other changes make no call. A note without a date uses null + unknown. A dated note uses exact or approximate. New notes default to no date, not ongoing and analysis allowed; a supplied date defaults to exact. On editing, omitted optional fields retain their values: send both date and precision when changing/removing a date. checkin_id is read-only and cannot be set by this endpoint.

Success: 201 on creation, 200 on update/repeat, `{"memory":{…}}`. Its fields are id, title, text, recorded_at, event_date, event_precision, is_ongoing, allow_analysis, checkin_id, revision, updated_at, title_pending (true while the title for the current revision is being written) and photos. recorded_at never changes. A change to title/text/date/precision/ongoing raises the revision. A permission-only change keeps it. On a stale content edit, 409 preserves the content but applies an explicitly supplied analysis permission; reload before resolving the conflict. With it on, and the account's history switch on, the note can be context for dream analyses; turning it off removes the analysis sections that cited the note and marks those analyses `outdated`, while a content change only marks them `outdated`. Neither starts an analysis.

## Note photos

Create the note first, then PUT raw image bytes to `/v1/memories/{id}/photos/{photo_id}` with the same Bearer header and `Content-Type: image/jpeg` or `image/png`. A note supports at most 5 photos, at most 5 MB per photo. IDs are client-generated and reused on retry; a photo ID cannot be moved between notes. Basic format framing and size are checked; the backend does not decode or re-encode images.

Upload returns 201 new / 200 repeated with `{"photo":{"id":"…","content_type":"image/jpeg","byte_count":123,"created_at":123}}`. Memory objects include a photos array of that metadata. GET returns raw bytes with the stored image content type and Cache-Control: no-store. DELETE returns 204, or 404 for a missing/foreign photo. Note/user deletion cascades attachments atomically. Photo changes do not change the note text revision; photos are not currently AI inputs.

```sh
curl --cacert backend/.local/server.crt \
  -H 'Authorization: Bearer <test-user-uuid>' \
  -H 'Content-Type: image/jpeg' \
  -X PUT https://127.0.0.1:8443/v1/memories/<note-uuid>/photos/<photo-uuid> \
  --data-binary @sample.jpg
```

The native app downsizes selected images and uploads JPEG. Text save and each attachment upload are separate; a failed upload does not undo already-saved text/photos. See [EditorAndPhotos.md](EditorAndPhotos.md) for retry behavior and explicit future AI integration points.

## Profile

Read: `{"profile":{"fields":{},"revision":0,"updated_at":null}}` before any save. Write:

```json
{
  "base_revision": 0,
  "fields": {"name":"Sample Person","age":"21","city":"Ann Arbor","favorite_color":"blue"}
}
```

Success: 200 with the same profile envelope. This replaces the complete fields dictionary. Omitted keys and blank values are removed; `fields:{}` clears all values. Changes increment revision; a stale changed dictionary gets 409, while an identical retry is unchanged. Profiles are independent of `/v1/me` updates.

All values are strings of at most 200 characters. Keys follow `[a-z][a-z0-9_]{0,39}`; at most 30 keys. Values are trimmed. Age, when present, is a whole number string from 0 through 150. Extra ordinary keys need no database change. Profile fields are not AI inputs.

## AI tasks

AI work runs in the backend's task worker, never inside a request. Each new text revision of a text dream whose `analysis` switch is on schedules `organize`, and `analyze` once organization has ended; with `patterns` on, `index_dream` and `match_patterns` follow and `refresh_findings` updates the findings (Pattern discovery below). `transcribe`, `generate_image` and `generate_video` arrive with their increments; the shapes below are final.

Task object, as it appears in `dream.tasks`:

```json
{"id": "5b0c…", "type": "organize", "status": "failed", "error_code": "network", "dream_id": "9f1e…", "subject_id": null, "source_revision": 2, "updated_at": 1760371200000}
```

`type` is one of `organize`, `analyze`, `index_dream`, `match_patterns`, `refresh_findings`, `generate_image`, `generate_video`, `title_note`, `retag` (the `transcribe` type and the dream's `audio_status`, `audio_ms` and `heard_text` fields went with schema version 15 on 6 December 2026: voice input is recognised on the phone, so no audio reaches the server); `status` is `waiting`, `running`, `completed`, `failed`, `canceled` or `obsolete`. `error_code` is set when `failed`, or `waiting` after a failed attempt; it names a category, never content. `dream.tasks` holds, for the dream's present revision, the newest task of each type (generation tasks are left out), so it is `[]` until work exists.

Journal items' `status` is `attention` when the newest `organize` or `analyze` task of the present revision failed (a `provider_refused` organization or analysis leaves no mark), otherwise `processing` while one is `waiting` or `running`, otherwise `ready`.

There is no list of tasks: the app reads them with the record, when a screen opens, the app returns to the foreground, or the user pulls to refresh. While a screen shows work in progress it also holds `GET /v1/tasks/changes` open (12 November 2026): a server-sent event stream that sends `changed` with data `{}` once when it opens and again each time one of this user's tasks settles, with a comment ping every 15 s. The screen reads its records again on each event and closes the stream when the work ends. The stream carries no task data; a missing or invalid Bearer ID gets 401 before it opens.

`POST /v1/tasks/{id}/retry`, no body: 200 with `{"task":{…}}`. A `failed` task returns to `waiting` with its attempts reset; a `waiting` or `running` one is returned unchanged, so repeating the request is harmless. `completed`, `canceled` or `obsolete` get 409 `invalid_state`; another user's or a missing task 404. While the daily limit for the task's kind of work is used up, a retry gets 429 with `cap_reached` (this user) or `ceiling_reached` (all users); the limits reset at 00:00 UTC and `GET /v1/me` shows today's `usage`.

The worker claims at most three attempts per task, waiting 15 s and 60 s between them, or 60 s and 300 s after `rate_limited` and `provider_config`; then the task is `failed` until the user retries it. A server restart resumes interrupted work, and tasks that failed with `provider_config` (a key or model fault) start again.

## Summary and tags

When `organize` completes, `dream.organization` holds the result for the revision it was made from, and a dream the user left untitled takes the generated title (at most 48 characters) as its `title`, as metadata without a new revision; a title the user typed is never replaced, and the user can rename the dream afterwards as before:

```json
{"status": "current", "dream_revision": 2, "summary": "A night walk by a blue lake.",
 "tags": [{"category": "place", "text": "blue lake", "original_text": "blue lake", "excerpt": "by the Blue Lake", "feeling": null, "corrected": false, "removed": false}],
 "created_at": 1760371200000}
```

It is `null` until the first result. After a text edit it stays visible with `status` `outdated` until the new revision is organized; the journal `summary` is null meanwhile. `category` is `person`, `place`, `object`, `action`, `emotion` or `theme`; `feeling` is `stated` or `inferred` for an emotion and null otherwise. Every excerpt is a passage of the dream text as written, checked by the backend; items without a matching excerpt are dropped, labels are lower case, and at most 30 tags are kept. `corrected` and `removed` reflect the user's tag corrections (below); `summary` is always the generated one. Only the dream text is sent to Gemini, never the title, mood or notes, and the daily `text` limit counts each attempt.

## Correcting the tags

`PUT /v1/dreams/{id}/corrections` changes what the current organization says, without changing the dream:

```json
{"category": "person", "original_text": "teacher", "text": "my aunt"}
```

`category` is a tag category; since 6 November 2026 the summary is only the generated one, so `summary` is refused with 400 and a summary correction stored earlier is ignored. The correction names the tag by its `original_text` (from `organization.tags`). `text` is the new wording, normalized like a tag (trimmed, lower case, single spaces); an empty `text` removes the tag, and sending the tag's original text takes the correction back. A rename to the present text of another tag of the same category removes the tag instead, so no tag appears twice. Repeating a request changes nothing. Success is 200 with `{"dream":{…}}`. 409 `invalid_state` without a current organization (none yet, or outdated after a text edit), 400 for an unknown category, a missing `original_text` or one that matches no tag, or an empty summary, 413 over 60 characters for a tag or 600 for a summary.

Corrections are kept apart from the generated rows, so a retry or a new organization never overwrites them, and they are dropped with the organization when the dream's text changes. Each change raises the organization's revision, marks analyses that were given the description as outdated, and removes the tag from its pattern group (its texts are rewritten at the next refresh) and indexes and matches the dream again from the corrected text.

## Analysis

After `organize` ends (completed, or failed for any reason but a limit), the worker runs `analyze` once per revision. `GET /v1/dreams/{id}/analysis` returns `{"analysis": {…} or null, "task": {…} or null}`; `task` is the work the analysis waits for (transcript, summary or analysis of the present revision), otherwise the newest `analyze` task.

```json
{"id": "c2d4…", "status": "current", "dream_revision": 2,
 "sections": [{"kind": "waking_life", "text": "The note from October 13 about the deadline mirrors the rush.", "citations": ["DREAM", "M1"]}],
 "withheld": 0, "removed_sources": 0, "dream_date": "2026-10-15", "mood": "anxious", "model": "gemini-3.1-flash-lite", "instruction_version": "analyze-2", "created_at": 1760371200000,
 "context": [{"label": "DREAM", "kind": "dream", "source_id": "9f1e…", "source_revision": 2, "source_date": "2026-10-15", "available": true, "cut_to": null},
             {"label": "M1", "kind": "memory", "source_id": "77aa…", "source_revision": 1, "source_date": "2026-10-13", "available": true, "cut_to": null, "title": "Exam week"}]}
```

Section kinds, in stored order (instruction `analyze-2`, the four-part analysis spec): `dream_replay` and `emotional_undercurrent` (second-person, immersive), `symbols` (a markdown list of `- **Name:** …` lines), `waking_life` (connects to a life note only when one fits, otherwise speaks generally). Each `text` is the section's body in inline markdown without its heading; the app shows the title. An answer missing any of the four is retried. Every citation was checked against the supplied labels; sections that failed even after one repair call are left out and counted in `withheld`. Context: `DREAM`, `DESC` (summary and tags), and the life notes (`M1`…) whose date window reaches the dream's date (30 days, or ongoing), newest first, at most 20; none when the history switch in Settings is off, or when a note's own switch excludes it. With history on, `analyze-4` retrieves up to 20 earlier, same-owner, history-permitted dreams using current model/revision vectors, then selects at most three using current summaries (or explicitly labeled 600-character excerpts). It sends only selected originals as `D1`…; oversized originals are skipped rather than truncated (24,000 UTF-8 bytes of history, further limited by a 64,000-byte content allowance after the current dream and notes). These are initial budgets, not calibrated relevance thresholds. The optional `related_dreams` section follows the four required sections and must cite DREAM and supplied D labels; Symbols and Waking Life may also cite supplied D labels, together with DREAM; Dream Replay and Emotional Undercurrent cannot use history. Related Dreams is omitted when it would merely repeat those comparisons. The app aggregates available dreams cited across all visible sections into one Referenced dreams list. Broad mood similarity alone is insufficient for summary selection. No selected history means no related section. The app links available cited dreams only. Vector/selector provider failure or invalid selection falls back to the four-part analysis. Candidate summaries are not analysis sources; only originals actually supplied are saved in `sources`. Selection and generation recheck permissions/revisions; a changed source discards the result. History off hides historical sections of existing results; per-dream exclusion/deletion uses the existing source invalidation rules. The selector adds one charged text call; a missing current-dream vector may require a charged query embedding. Dream vectors support history independently of the patterns switch; tag occurrences remain patterns-only. Retrieval is SQLite vector full scan, not an approximate index. The title is never sent. A life note entry carries the note's current `title` (null when untitled) for the app to name it by; it is not sent to the model either. `available` is false once a source has changed; a source excluded now has no entry and is counted in `removed_sources`, as is a deleted one.

Each life note entry also carries `choice`: `"added"` when the user added it, `"removed"` when the user took it out since this analysis ran (it stays listed until the next run), or null. `pending_notes` lists the added notes this analysis has not used yet, as `[{"source_id", "title", "source_date"}]`. It is empty when the history switch is off, because no note is sent then.

`PUT /v1/dreams/{id}/analysis/notes/{memory_id}` with `{"choice": "added" | "removed"}` records the user's choice for that dream, and `DELETE` on the same path clears it, so the note goes back to the automatic pick. Both answer with the `GET /v1/dreams/{id}/analysis` body.
- Added notes, at most `MAX_ADDED_MEMORIES` (4), come first as M1… on top of the up to 20 automatic ones. They skip the date window. A removed note is never picked automatically.
- A changed choice marks the analysis `outdated` and runs nothing; the next refresh uses it. A choice changed while an analysis is running is saved, and that analysis is then marked `outdated` instead of being retried.
- Errors: 400 for any other choice; 403 `not_permitted` when the dream's `analysis` switch is off; 404 for a dream or note that isn't the user's; 409 `not_permitted` when adding a note whose "Allow AI use" is off; 409 `too_many` when adding a fifth note. Notes whose "Allow AI use" was turned off after they were added don't count toward the limit and are never sent.

`status` becomes `outdated` when the dream's text, mood or date changes or a source changes. Excluding a note (its "Allow future AI context" off) or an earlier dream (its `history` switch off) removes the sections that cite it; deleting it removes every section. The user then refreshes: `POST /v1/dreams/{id}/analysis/refresh` with `{"refresh_id": "<new UUID>"}` answers 202 with the scheduled `task`, or 200 with work already on its way or the task of a repeated `refresh_id`; 403 `not_permitted` when the dream's `analysis` switch is off, 409 when it has no text, 429 at the daily limit.

## Discussion

A dream has at most one discussion (wiki 4.6.6). Asking never changes the dream; only `messages`, their `sources`, the `conversations` row, the attached notes (`conversation_memories`) and the usage counter are written.

`GET /v1/dreams/{id}/conversation` returns `{"conversation": {"dream_id", "goal", "messages": [...], "corrections": [...], "analysis_withheld", "memories": [{"id", "title", "text", "allow_analysis"}]}}` and creates nothing. `memories` are the life notes the user attached. A message is

```json
{"id": "6a1c…", "seq": 2, "role": "assistant", "text": "The frozen lake may echo…", "state": "ok", "reply_to": "51d0…", "offer": "remember_in_profile",
 "context": [{"label": "DREAM", "kind": "dream", "source_id": "9f1e…", "source_revision": 2, "source_date": "2026-10-15", "available": true, "cut_to": null}],
 "created_at": 1760371200000}
```

`POST /v1/dreams/{id}/conversation/messages` with `{"message_id": "<app-made UUID>", "text": "…"}` answers with `text/event-stream` (sse-starlette): `start` (`user_message_id`, `context_restarted`), any number of `delta` (`text`), then exactly one of `done` (`user_message`, `message`) or `error` (`error`, `message`, `request_id`; codes `provider_error`, `provider_refused`, `rate_limited`, `cap_reached`, `ceiling_reached`, `context_changed`). Before the stream: 404, 403 `not_permitted` when the dream's `discussion` switch is off, 409 `invalid_state` for a dream without text or a message ID reused with other text, 409 `turn_in_progress` while a reply in the same discussion is being written, 429 at the daily limit, 400 for empty text, 413 over `max_message_chars`. Repeating the same `message_id` and text after an error requests the reply again; after a saved reply it returns that reply without a call. Each reply costs one `text` unit.

The reply is built from the dream, its summary and tags (`DESC`), its current analysis (`ANALYSIS`, only while current and, with the history switch off, only when it used no note or earlier dream), the life notes and earlier dreams `select_context` picks for analysis, every attached note with AI use on while the history switch is on (as one more `M` label when `select_context` did not pick it), the latest 10 answered pairs in state `ok`, and any correction notes. The model starts its reply with `OFFER: add_to_dream | remember_in_profile | none`; that line is never sent or stored, and `offer` keeps the first two values only. The offer is a hint: the app puts **Remember in profile** (a new life note with the message text, saved by the ordinary `PUT /v1/memories/{id}`) and **Add to dream** (the dream editor with the message appended) on every message the user wrote.

`POST /v1/dreams/{id}/conversation/messages/{message_id}/fact` (3 December 2026) writes the sentence on the app's Save to Life notes card: one first-person life fact of at most 200 characters, from the user message, the reply that offered `remember_in_profile`, and, while the history switch is on, up to five of the user's latest notes with AI use on as examples of their wording (`fact-1`). It answers `{"fact": "…"}` and keeps it in `messages.fact` (schema version 13), which every message now carries (null until written); a second call returns the kept fact without an AI call. 404 for another user's dream or message, 409 unless the message is in use and its reply offered `remember_in_profile` with discussion on, 429 when the day's text limit is used up, 503 when the provider fails. It counts as one text generation.

A message becomes `stale` (kept, shown, never sent again) when the dream's text, mood or date changes, a source of an `ok` reply changes or is excluded, or the history switch is turned off in a discussion that used a note or earlier dream. Deleting a source deletes every reply from the first one that used it. `POST /v1/dreams/{id}/conversation/restart` deletes every message of the discussion, with their sources and facts, and returns the emptied conversation (attached notes stay); it makes no call and creates no row, and a reply still being written ends with `context_changed`. `PUT /v1/dreams/{id}/conversation/memories/{memory_id}` attaches an owned note to the discussion (idempotent; 404 for another user's dream or note, 403 `not_permitted` when the note's AI use is off, 409 `too_many` beyond `max_attached_memories`, 3) and `DELETE` on the same path detaches it; both return the conversation. Attaching affects the next turn. Detaching a note an `ok` reply was given sets every message `stale`, and a turn whose attached note was detached meanwhile ends with `context_changed`. The goal and correction routes of wiki 4.6.6 are not implemented; their stored values are returned and sent.

## Patterns

Pattern discovery runs by itself: after organization, `index_dream` embeds the dream and its tags (inferred emotions excluded), `match_patterns` asks Gemini whether each new tag joins a candidate group, starts one with a similar ungrouped tag of another dream, or stays alone, and `refresh_findings` writes each group's label, description and explanation. Candidates come only from the same user, from identical tags and from tags within cosine distance 0.40 (sqlite-vector); distance never creates a membership, the model must name a specific shared element. Every number is counted by the backend.

`GET /v1/patterns` (optional `from_date` and `to_date`, both or neither; default the last 30 days in the user's time zone):

```json
{"available": true, "period": {"from_date": "2026-09-16", "to_date": "2026-10-15"}, "eligible_dreams": 5, "previous_eligible_dreams": 0,
 "findings": [{"group_id": "1a2b…", "label": "Missed transit", "label_corrected": false, "kind": "recurring", "status": "current",
               "explanation": "…3 recorded dreams…", "supporting_dreams": 3, "period_count": 3, "previous_count": 0, "trend": null,
               "examples": [{"dream_id": "9f1e…", "dream_date": "2026-10-13", "title": null, "category": "action", "description": "missing the bus",
                             "excerpt": "The bus kept leaving", "shared_element": "a vehicle departing just before arrival", "difference": null}],
               "notes": [], "dismissal_notes": []}],
 "insufficient_history": false, "task": {…}}
```

`kind` is `recurring` from 3 supporting dreams, `related` from 2; smaller groups are not shown, and `insufficient_history` is true without findings. `supporting_dreams` counts distinct dreams; `period_count` of `eligible_dreams` (dreams with text whose `patterns` and `analysis` switches are on, dated in the period) and the previous period of equal length give `trend` (`more_often_recorded_recently`, `less_often_recorded_recently`, `same`, or null). `status` is `refreshing`, with `explanation` null, while the evidence differs from what the explanation was written for; opening the screen then schedules one refresh unless that evidence was already tried or the newest refresh failed. `available` is false when the server's vector extension did not load: stored findings still show, nothing new is matched.

All six actions return the patterns response. `POST /v1/patterns/groups` with `{"label": "…", "dream_ids": […]}` makes a pattern by hand (the app's Add pattern): the label is the user's own (1–60 characters, 400/413), with at least two distinct dreams (400), all the user's (404). `DELETE /v1/patterns/groups/{id}` dismisses the whole pattern (the app's Dismiss): it leaves the findings and every route answers 404 for it, the dreams stay, and the row is kept with `dismissed_at` holding its tags, so neither the pattern nor those tags are offered to the AI as candidates again. `POST …/dreams` with `{"dream_id": "…"}` adds a dream by hand. Dreams added by hand (schema version 9, `pattern_dreams`) need no tag: they count as supporting dreams, appear as examples described "Added by you" with the start of their text (200 characters) as the excerpt, which is also their evidence in the next refresh, and are removed by `…/dismiss` and moved by `…/split` like tag members. Adding lifts the dream's earlier correction for that pattern and its separations from the members; 409 when the dream already supports it, has no text, or is kept out of patterns or AI processing. Correction notes are stored and returned but never sent to the AI (`match-2`, 10 November 2026). `PUT …/label` with `{"label": "…"}` sets the user's own label (null or empty removes it; at most 60 characters); it is never sent to the AI. `POST …/dismiss` with `{"dream_id": "…", "note": "…"}` removes the dream from the group for good: it is never matched back into that group, nor grouped again with the group's other dreams; repeating it changes only the note, and an empty note removes it. 409 when the dream does not support the group. `POST …/split` with `{"dream_ids": […], "label": "…", "note": "…"}` moves those dreams into a new group and keeps both sides apart from then on; 409 unless every listed dream supports the group and one remains, so a repeat answers 409. Notes are at most 300 characters (413); the app no longer sends any. Editing a member dream, turning its `patterns` or `analysis` switch off, or deleting it marks its groups `refreshing` at once: the explanation is withheld and rewritten by the next refresh, while the label, description and member texts stay until it replaces them (6 November 2026); deleting it also empties the notes of splits it took part in.

## Accounts

Schema version 14 (`login` branch, 3 December 2026; merged over the voice, visuals and fact-card schemas on 6 December 2026). An account is an email and a password for one user ID; the app shows sign-in after the privacy notice and sends no other request until it has an account.

- `POST /v1/accounts` with `{"email":"ana@example.com","password":"…"}` creates a user and its account: 201 `{"user_id":"<uuid>"}`. An email already in use gets 409 `email_taken`.
- `POST /v1/sessions` with the same body: 200 `{"user_id":"<uuid>"}` for the account. A wrong password and an unknown email both get 401 `invalid_credentials`.
- Both trim and lowercase the email and require an `@` with a dot after it (at most 254 characters) and a password of 8 to 256 characters, else 400. The password is stored only as an scrypt hash (`n=2^14, r=8, p=1`, 16-byte salt) in `accounts.password_hash`; the parameters are stored with it.
- The returned user ID is the Bearer credential for every other route and does not change; there are no session tokens or expiry (proof of concept). Signing out is local only. `DELETE /v1/me` also deletes the account, so the email can register again.
- `resolve_user` still creates a user row for an unknown well-formed Bearer UUID, so standalone clients and the backend tests keep working; such a user has no account and cannot sign in.

## Device settings and deletion

`GET /v1/me` returns user_id, email (null for a user without an account), timezone, reminder_weekday, use_history, limits, usage and checkin_keep_days. The UUID is a credential and is not displayed by the app. `PUT /v1/me` accepts partial timezone, reminder_weekday (1–7 or null) and use_history; omitted fields remain unchanged. An unknown timezone is ignored. The app's timezone alignment preserves server history and cannot modify Profile.

DELETE success is 204 with no body. A missing individual note/journal returns 404; clients may treat this as already deleted after user confirmation. Whole-user deletion clears all owned database rows and journal files. Missing or invalid credentials get 401. Invalid bodies get 400, excessive size 413, stale content 409, unexpected failures a sanitized 500.

## Call from a collaborator's terminal

From the repository root, with the local backend running, substitute your own test credential and entry ID:

```sh
curl --cacert backend/.local/server.crt \
  -H 'Authorization: Bearer <test-user-uuid>' \
  -H 'Content-Type: application/json' \
  -X PUT https://127.0.0.1:8443/v1/memories/<note-uuid> \
  --data '{"base_revision":0,"text":"Invented sample note."}'

curl --cacert backend/.local/server.crt \
  -H 'Authorization: Bearer <test-user-uuid>' \
  https://127.0.0.1:8443/v1/memories
```

Use the returned revision on edit. Use the same credential and ID for GET/DELETE. A separate test UUID has separate settings, profile, journals and notes. The runnable smoke test `backend/tests/smoke_https.py` exercises these operations with invented data and deletes its temporary user afterwards.

## Manual tag library

`GET /v1/tag-library` returns `{"tags":[{"id","text","color"}]}` for the current journal. `POST /v1/tag-library` with `{"text":"Home"}` creates a tag (201) or reuses an existing case-insensitive, whitespace-normalized name (200), returning `{"tag":{…}}`. Names contain 1–60 characters. The stable color is one of `sage`, `blue`, `rose`, `amber`, `violet`, `teal`.

`PUT /v1/tag-library/{id}` with `{"text":"New name"}` renames the tag everywhere it is attached and returns the library; a duplicate name returns 409. `DELETE /v1/tag-library/{id}` returns 204 and removes its associations from dreams, without touching dream text or AI-generated tags.

Dream responses include `custom_tags`. `PUT /v1/dreams/{id}/tags` with `{"tag_ids":["<UUID>"]}` replaces the dream's manual selection and returns the dream. The normal dream save also accepts optional `tag_ids`, allowing new entries to save their text and tags atomically. Omitting this field preserves the selection; an empty list clears it. Up to 50 owned tags may be attached; unavailable/foreign IDs return 404 without partial changes. Manual tags appear in journal rows and tag filters independently of AI output. None of these operations schedules AI generation.

Schema 8 includes `user_tags`, `dream_user_tags` and `imported_tag_links` with cascading journal/dream deletion. The phone's local draft schema 2 adds nullable `tag_ids`, preserving version 1 drafts. Drag grouping remains outside this increment. See library-only automatic selection below.

Current dream tags matching an existing library name are linked and shown as selected on their source dreams; unmatched names are not imported. Journal rows, detail selection and filters share `visible_user_tags`. Import links preserve original categories and stop deleted or deselected tags reappearing on reload; obsolete AI output stops contributing its automatic associations. Renaming a library tag updates its displayed name on every linked dream without changing original AI output or triggering generation. The picker uses a dark system blur material.

## Dream scene images (schema 11)

`POST /v1/dreams/{dream_id}/visuals` accepts `{"request_id":"<lowercase UUID>","scene":"A scene from this dream","base_revision":1}`. It checks ownership, the saved text revision, the dream's visuals permission, and image allowance, then returns 202 with `{"visuals":[…]}`. The scene is trimmed, required, and limited to 4,000 characters. Only that scene is sent to the image model; no dream history, analysis or life notes are added. Repeating the same request returns 200 without creating work; reusing its ID for different input returns 409. Different request IDs create separate images. Text, text revision, organization, analysis and the journal preview are unchanged.

`GET /v1/dreams/{dream_id}/visuals` returns `favorite_visual_id` plus saved and pending image metadata, newest first: `id`, `scene`, `source_revision`, `model`, `created_at`, `ready`, `creative_interpretation: true`, and `task` in the existing task format. `GET /v1/dreams/{dream_id}/visuals/{visual_id}` returns authenticated PNG/JPEG bytes with `Cache-Control: no-store` once ready; otherwise 404. `DELETE` on that path returns 204, cancels pending work, and clears the journal thumbnail if that image was selected. Dream/user deletion cascades images. Image metadata and bytes are stored in `dream_visuals`; the task's subject_id is the image ID.

`PUT /v1/dreams/{dream_id}/visuals/favorite` with `{"visual_id":"<UUID>"}` names an already-saved image (content present) as the journal thumbnail and returns `{"dream":{…}}`. It does not generate an image, change dream text, bump revision, or touch `updated_at`. A pending, missing, or foreign image returns 404. The journal list and Home latest-dream card load the existing visual bytes as the full card background; the motif glyph stays.

The worker calls Vertex Gemini GenerateContent using `IMAGE_MODEL` (local/default: `gemini-3.1-flash-image`) and `IMAGE_LOCATION` (default: `global`), requests one square 1K illustration and stores at most 10 MB. It charges the existing image allowance per attempt. The submitted scene and source revision remain a snapshot if text is edited afterwards. Revoking visuals cancels waiting/running/failed image jobs; already-saved images remain viewable. Permission and existence are rechecked before the call and before saving its result.

Image requests are not automatically retried after provider errors. A persisted dispatch marker prevents restart or storage failure from silently purchasing a second generation; an interrupted call becomes `generation_uncertain`. The existing task retry route explicitly starts another attempt and the UI warns it uses allowance and may be charged again. Request-level HTTP uncertainty instead reuses the same request ID and reconciles from the image list. The UI shows queued/generating states, waits on the existing task-change stream, and labels each image **AI-generated · Creative interpretation**. Notice version 6 discloses scene transmission. Image editing remains a separate feature. Schema 12 adds `dreams.favorite_visual_id` without rewriting earlier journals.

### Library-only automatic selection
`organize-3` selects at most five distinct, relevant labels from the current user’s existing library. Unknown, deleted, renamed or foreign labels are rejected; an empty library yields no automatic tags. Reading old AI output no longer creates library entries. Existing library records and attached labels remain. In + Add tag, Suggested tags offers curated starter names; explicit Save uses POST /v1/tag-library, and Done saves the dream selection. Initial curated suggestions do not create records or invoke AI; explicit regeneration is described below.

Creating a library tag (`POST /v1/tag-library`, a new name only) schedules a `retag` task, 10 seconds later, for each of the user's dreams whose current revision is organized, whose analysis is allowed and whose AI tags are fewer than five; a dream with a retag already waiting gets none, so a burst of new tags makes one call per dream. `retag` offers the library tags not already on the dream (AI tags, including ones the user removed, and the user's own picks) and adds the selected ones, with excerpts, to the current organization without a new summary or title. Added tags raise the organization's description revision, so indexing and pattern matching run again; the analysis stays current. An edited dream's pending retag ends obsolete without a call (schema version 16, 8 December 2026).

`POST /v1/tag-library/suggestions` accepts `{"requirements":"","previous":[]}`; both fields are optional. Requirements allow 1,000 characters; previous accepts up to 20 labels of at most 60 characters. One explicit request counts against text usage and returns `{"suggestions":["…"]}` with up to 12 normalized, distinct names excluding existing and previous labels. No dream text is sent and no tags/associations are written. Returns 429 for usage limits, 502 for provider/empty-result errors, 504 for a 45-second timeout, and 404 if the journal was deleted while generating. The app retains old suggestions on failure.
