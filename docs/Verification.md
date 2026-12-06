# Foundation verification — 8 October 2026

Dated log. Entries about the course server (the Google Cloud VM at 34.66.84.214) describe a deployment that ended on 6 December 2026; since then the backend runs only on the developer's Mac.

## Completed on this Mac

- Backend: Python 3.14.8, Granian 2.8.4, Starlette 1.7.0. `uv.lock` pins the dependency set; `uv sync --locked` succeeded through the local launcher.
- `backend/.venv/bin/python -m pytest -q`: **20 passed**. Coverage includes invalid/missing/uppercase Bearer identity, write-free reads of known users, two-user settings isolation, nullable reminders, ignored unknown timezone, strict input types/body limit, error/request-ID format, all base tables populated and deleted together, representative schema checks, effective tags, foreign keys, file ownership, preserved server-wide usage, repeated deletion, canceled transactions, schema mismatch and sanitized fault logs.
- Xcode 27 / Swift 6, iPhone 17 Pro simulator on iOS 26.5: **13 passed, 0 failed, 0 skipped** with the DreamLogHTTPS scheme. Twelve isolated tests cover privacy gating, explicit reminder null, Bearer headers, at-most-one automatic settings PUT with preserved history, old notice reappearance, fresh-identity reset of restored defaults, deletion success/failure/cancel/recovery, server-authoritative history, busy deletion prevention, six shared privacy parts, in-flight cancellation and incompatible local schema refusal.
- The thirteenth test uses the actual signed iOS app's AppModel/APIClient and the local Granian HTTPS server: first-launch gate → acknowledgment → GET and timezone alignment → history update → DELETE → new identity and first-launch notice. It uses the simulator's native certificate trust, with no TLS bypass.
- `backend/tests/smoke_https.py`: real HTTPS certificate validation, HTTP/2, 401 without credentials, successful GET/PUT/DELETE.
- Real Granian fault check at LOG_LEVEL=DEBUG: a deliberately content-bearing exception produces the safe 500 format. The captured process log contains its type, file/line and request ID; it contains neither the marker text nor the local placeholder key. The fault route is disabled for ordinary local startup.
- The ordinary simulator app was launched and its first-launch notice visually checked. The ordinary server log showed no API request while that notice remained unacknowledged.
- The built app plist contains the configured DreamLogServerURL. Shared schemes and synchronized source folders are checked in. Local startup script syntax and Git whitespace checks pass.

Simulator Keychain tests initially failed with signing disabled (`-34018`). Keeping local simulator signing enabled resolves that; no fake identity or mock Keychain was added.

## How to repeat

Follow `docs/LocalDevelopment.md`. The normal DreamLog scheme runs isolated tests and skips the network test. To include it, start `scripts/run-local.sh`, boot the selected simulator, trust `backend/.local/server.crt`, then run:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test \
  -project ios/DreamLog.xcodeproj -scheme DreamLogHTTPS \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -parallel-testing-enabled NO
```

Disabling parallel simulator clones ensures the network test uses the simulator where the certificate was trusted.

## Not claimed

- No remote Ubuntu/cloud deployment, managed database migration or App Store submission has been performed. The user selected local-first; deployment artifacts and transition notes are provided.
- No physical-phone verification or second developer's clone has been run. The documented clone workflow and native simulator/backend lifecycle were verified on this Mac.
- Provider plan/retention terms, quotas, actual AI calls, notice wording approval and course-end date remain team checks. This increment has no AI adapters or processing.
- At the original Foundation check Journal/Notes were placeholders. Subsequent verification below supersedes both limitations. Recording, reminders, AI context, discussion and generated media remain later increments. Privacy copy is now brief and provisional at the user's request.
- SQLite remains the backend database. A managed database engine or cross-device/account-recovery feature requires the separate design changes recorded in `docs/ProductionTransition.md`.

## Text journal verification — 8 October 2026

- Backend: **35 passed**, including 15 new journal cases for create/read/repeated save/edit/delete, ownership and ID collisions, revision conflicts, metadata/null handling, limits, dates, source/permission stability, deterministic pagination and literal search escaping.
- Signed iPhone 17 Pro / iOS 26.5 simulator: **21 passed, 0 failed, 0 skipped** with DreamLogHTTPS. Eight added isolated tests cover durable draft reopening/upsert, draft/server row merging, null metadata encoding, Unicode scalar limits, uncertain-save recovery without duplicate PUT, read-without-auto-save, conflict preservation and deletion failure/retry.
- The real HTTPS app lifecycle test now creates a text entry, verifies its list/detail, edits it to revision 2, deletes it, confirms it disappears, then deletes the whole journal and checks the first-launch notice reset. Native simulator certificate trust and the ordinary Granian server are used throughout.
- The HTTP/2 smoke test also creates, reads, lists and deletes a text entry. All test journal content is invented.
- No automated UI tapping or physical-device check is claimed for the new editor. UI interaction checks for + → typing → Save → open → Edit → Delete remain team checks; the connected models, local store and actual HTTPS API lifecycle passed.

## Notes, Profile and collaborator foundation — 8 October 2026

- Backend: **57 passed**. New coverage includes Notes create/read/repeat/edit/delete, optional event dates, ongoing filters, ownership collisions, permission changes surviving content conflicts, malformed bodies/limits, Profile replacement/removal/clearing, custom fields, age validation, user isolation and preservation across device-settings updates.
- Upgrade: version 1 SQLite records survive the additive version 2 profiles-table upgrade; foreign keys remain valid. Other unsupported versions still refuse startup. The phone draft schema remains unchanged.
- Signed iPhone 17 Pro / iOS 26.5 simulator: **25 passed, 0 failed, 0 skipped**, including four new tests for explicit null note dates, retained input and conflict recovery, deletion failure, Profile failure recovery and literal custom field keys.
- The real HTTPS AppModel/APIClient lifecycle now exercises Notes create/list/detail/edit/delete, Profile save/reload/remove-field and whole-user reset, in addition to Journal. The HTTP/2 smoke independently exercises Journal, Notes and Profile read/write/deletion/clearing with native certificate validation.
- SwiftUI screens compile; no automated UI tapping or physical-phone verification is claimed. The shortened notice retains the six shared parts and increments noticeVersion to 2. This build performs no AI calls.
- [Architecture.md](Architecture.md) supplies the collaborator file map and extension points; [API.md](API.md) supplies route contracts, JSON examples, ownership and revision rules. [CLAUDE.md](../CLAUDE.md) records the user's updated minimum-implementation scope.

## Default journal commits and note photos — 9 October 2026

- Backend: **62 passed**. Added real PNG fixtures cover upload/repeated upload, byte reads, metadata in note list/detail, photo removal, foreign-user and cross-note ID refusal, count/size/type/framing validation, note/user cascading deletion, photo-only notes and additive version 1/2 upgrades to version 3.
- DreamLogHTTPS: **27 passed, 0 failed, 0 skipped** on the signed iPhone 17 Pro / iOS 26.5 simulator. Added tests cover default journal commit on close, Revert without another write, and a photo-only note's failed upload retaining its ID/data for retry. The recovery fixture now uses the current date instead of a date frozen to 8 October.
- Actual HTTPS app lifecycle: creates a photo-only note, uploads a generated JPEG, reopens its bytes, removes it, edits/deletes the note, and retains the existing settings/profile/journal lifecycle checks. No provider calls or certificate bypass.
- DreamLogUI: **1 interaction test completed successfully** against the ordinary local backend. It acknowledges the notice through the real scrollable screen, creates the first Notes entry with its new UUID, saves/reopens/deletes it, then creates a Journal through default Done commit, edits and Reverts its text, and deletes that test entry. No existing user records are erased.
- The independent HTTP/2 smoke passes Journal/Notes/Profile/photo upload/read/delete using invented records and an encoded PNG fixture. Git whitespace checks pass in both the code and wiki repositories.
- Photo-library selection on a physical phone is not claimed; the native picker screen compiles and the resulting photo upload/reopen/delete path is verified through APIClient/models. Voice and actual AI processing remain absent. Existing real-service, release and privacy wording checks remain separate.
- Design changes are in [EditorAndPhotos.md](EditorAndPhotos.md), [API.md](API.md), [CLAUDE.md](../CLAUDE.md), and the wiki's Section 2 plus the Detailed Implementation amendment. `AI integration point` comments identify where future processing work belongs.

## Notes Save and Done recovery — 9 October 2026

- Investigation found no process listening on local port 8443 while the user was running the iOS 27 simulator. The local HTTPS backend was restarted and its certificate trusted on that simulator without relaunching the user's app or discarding its input. The earlier haptic console message does not diagnose the failed network save.
- Save now returns success/failure, reports blocked editor states, and permits a new editor to save before its initial load task. Failed saves display an alert and retain text/photos. Done offers Save and close, Discard, and Keep editing; it closes after successful saving only.
- DreamLogHTTPS: **29 passed, 0 failed, 0 skipped** on the separate iPhone 17 Pro / iOS 26.5 simulator. New cases verify saving before initial load and refusing an unacknowledged journal with feedback, retained input and no API request. Existing failure/conflict/photo-retry and actual HTTPS lifecycle cases also pass. Result: `/private/tmp/dreamlog-note-fix-unit.xcresult`.
- DreamLogUI: **1 passed**. The real-screen test saves/reopens/deletes the first note, creates a second note using Done → Save and close, verifies it appears in the list and can be reopened/deleted, and retains the Journal automatic-save/Revert checks. Result: `/private/tmp/dreamlog-note-fix-ui.xcresult`. This test uses a separate simulator and does not relaunch the user's current editor.
- The save-failure alert itself is not covered by automated UI interaction; failed request retention is covered at the model level. No physical-phone verification is claimed. The user must keep the backend terminal running and rerun the app from Xcode to load the new UI after saving current input.

## Privacy content acknowledgment — 9 October 2026

- Notice version 3 supplies six concise shared sections covering the required topics, with unavailable AI/recording explicitly labeled and release/provider/course-end details recorded as external milestones.
- Confirmation now requires both version and the SHA-256 fingerprint of the notice introduction and section titles/text. A changed or missing fingerprint blocks normal API calls even with a matching version. Prior acknowledgment still enables whole-journal deletion without accepting changed terms; deletion and fresh identity clear the fingerprint.
- DreamLogHTTPS: **31 tests passed, 32 parameterized executions, 0 failed, 0 skipped** on the signed iPhone 17 Pro / iOS 26.5 simulator. New coverage includes matching-version changed text, legacy missing fingerprints, zero requests before renewed acknowledgment, deletion from the changed notice, stored confirmation surviving relaunch, and fingerprint cleanup. The version-change test uses a matching content fingerprint so the version check is verified independently. Existing real HTTPS Journal/Notes/Profile/photo/deletion tests pass. Final result: `/private/tmp/dreamlog-privacy-final-tests.xcresult`.
- DreamLogUI: **1 passed** against the local HTTPS backend, including acknowledging the updated privacy screen and the existing Notes Save/Save and close and Journal default-save/Revert flows. Result: `/private/tmp/dreamlog-privacy-content-ui.xcresult`.
- Git whitespace checks pass for the code and wiki. No remote Ubuntu deployment, AI/recording implementation, scheduled course-end cleanup or physical-device test is claimed. [PrivacyAcceptance.md](PrivacyAcceptance.md) records the implementation and remaining external acceptance.

## Pattern tables for story map Skeletal scope — 13 October 2026

- Backend schema version 4 adds the wiki §4.8.2 pattern tables and the `current_occurrences` view, because story map v2 places pattern discovery in Skeletal. `dream_vectors`, routes, task handlers and the sqlite-vector extension are not added.
- Backend: **63 passed** on Python 3.14.7. The base-schema test now writes one row to each pattern table, reads the corrected tag text and output revision through `current_occurrences`, checks that the dream's patterns switch hides it, checks the correction kind and pair-order constraints, and confirms whole-user deletion empties every pattern table. The additive upgrade test now also covers version 3.
- A real version 3 local database was upgraded by the ordinary `scripts/run-local.sh` start: user_version 4, all new tables and indexes present, `PRAGMA foreign_key_check` empty. The HTTP/2 smoke test passed against it. No iOS change; the app was not rebuilt for this change.

## Course server deployment — 13 October 2026

- Google Cloud e2-micro in us-central1-a, Ubuntu 26.04.1 LTS, external IP 34.66.84.214. The team reports the IP as reserved; this was not checked independently, because the local gcloud account has no access to the project. Deployed commit `e58f3f0` of the `database` branch with uv 0.13.0 and Python 3.14.4. Backend tests on the server: **63 passed**.
- The systemd unit is enabled and active. Granian listens on 443 with a certificate made from the course `selfsigned.cnf`: SAN IP 34.66.84.214, serverAuth, CA:TRUE, valid until 21 January 2027.
- From the Mac over the internet, with certificate validation: 401 without a credential, 200 for GET `/v1/me`, 204 for DELETE. The HTTP/2 smoke test, pointed at the server and its certificate, passed and deleted its temporary user.
- Restart checks: after `systemctl kill -s KILL`, systemd restarted the service (NRestarts=1). After a full VM reboot the service was listening 21 seconds after boot, at the same external IP.
- Server database after these checks: user_version 4, WAL, 20 tables, empty `PRAGMA foreign_key_check`.
- App: `DREAMLOG_SERVER_URL` now defaults to `https://34.66.84.214`. With the server certificate trusted on the iPhone 18 Pro / iOS 27.0 simulator (Xcode 27.0), DreamLogHTTPS: **31 tests passed, 0 failed**. They include the real lifecycle test against the deployed server (Journal, Notes with a photo, Profile, whole-journal deletion); the server's request log shows its requests. DreamLogUI was not run against the server, and no physical phone was checked.
- Not done: `apt upgrade`, a real `GEMINI_API_KEY` (a placeholder until the first AI increment), sqlite-vector.

## dream_vectors and Skeletal contracts — 13 October 2026

- Schema version 5 adds `dream_vectors` (wiki §4.8.2). `index_dream`, the first pattern task, writes it together with `occurrences`, so Skeletal pattern discovery needs it. Backend: **64 passed**. The base-schema test writes a `dream_vectors` row and checks its deletion with the user; the additive upgrade test covers versions 1–4.
- The version 4 local database upgraded to version 5 through `scripts/run-local.sh`: the table and its index are present, `PRAGMA foreign_key_check` is empty, and the HTTP/2 smoke test passed. The deployed server stays at version 4 until its next deploy.
- [SkeletalContracts.md](SkeletalContracts.md) records the routes and fields that the remaining Skeletal cards need, condensed from the wiki's Section 4. No route was implemented.

## Server redeploy at schema version 5 — 13 October 2026

- After pull request #2 was merged, the server checkout moved from `database` to `foundation` at `b50121e`. A `.backup` copy of the version 4 database was taken first and removed once the upgrade worked.
- The restart upgraded the database to version 5: `dream_vectors` and its index are present, the existing user was kept, and `PRAGMA foreign_key_check` is empty. From the Mac: 401 without a credential, and the HTTP/2 smoke test passed against the server.

## Dream permissions route — 13 October 2026

- `PUT /v1/dreams/{id}/permissions` changes only the switches sent, in one transaction with the ownership read, without raising the text revision. Backend: **92 passed**, 28 of them in `tests/test_permissions.py`: partial changes, all six off and back one at a time, repeats and `{}` without a write, creation permissions, a text save after a change with no reload, 404 for another user or a missing dream, 401 for missing or malformed identity, 400 for nine malformed bodies, wrong content type, malformed IDs, 413 for an oversized body, ignored unknown fields, 405 for other methods with the dream kept, concurrent changes to different switches, a seeded 300-step random sequence checked against a reference model, and list/search/delete/user deletion afterwards.
- Mutation check: six deliberately injected bugs (no ownership check, omitted switches reset, revision raised, a write when nothing changed, only the first switch applied, null accepted) each made the new tests fail; the original code was restored.
- Local Granian HTTPS: the HTTP/2 smoke test, now including a permissions change and read-back, passed; a curl walkthrough gave 201, 200 with revision 1, 400 for null, 404 for another user. Not deployed: the server deploys `foundation` after the pull request is merged. No iOS change.

## Gemini API key on the server — 13 October 2026

- The real `GEMINI_API_KEY` replaced the placeholder in `/home/ubuntu/.env.sys` (mode 600, owner `ubuntu`); it was passed over SSH standard input, not as a command argument. The service restarted cleanly. A `models.list` request to `generativelanguage.googleapis.com` with the key answered 200 and listed 63 models. No provider call is made by DreamLog code yet, and the key's plan terms (wiki 4.1 deployment checks) are not confirmed.

## Task worker and AI task interface — 15 October 2026

- `tasks.py` implements wiki 4.3.3: idempotent scheduling by `request_key`, a worker loop started in the lifespan (`START_WORKER`), claims in `run_after`/insertion order for registered types only, outcomes `Done`/`Obsolete`/`Failed`/`RunAgain`, three attempts with 15/60 s or 60/300 s delays, release of rows left running, the start-up restart rule, `dream.tasks`, journal `status` and `POST /v1/tasks/{id}/retry`. `records.py` adds `charge` and `is_cap_reached` with the server-wide ceiling (4.3.8); `providers.py` holds `ProviderError`. No task type has a handler yet, so production schedules nothing.
- Backend: **109 passed**, 17 of them in `tests/test_tasks.py`, which cover wiki 4.3.12 items 3–8, 16, 18 (charge after deletion), 21 and 25 with stand-in handlers and a controlled clock, plus the task fields of the dream object, journal and search status, and the fault route's task form. Three failures on the first run were test mistakes (an async generator used with `next()`, a ceiling counted one too high, a search word removed by the test's own edit), not implementation faults.
- Mutation check: 21 injected bugs in `tasks.py` and `records.py`; the first run caught 20, the missed one (generation tasks in `dream.tasks`) exposed a test that did not isolate the rule, and the strengthened test then caught it. The original code was restored and the full suite passes.
- Local Granian HTTPS: a task planted as `running` with one attempt was `waiting` after start-up; the HTTP/2 smoke test passed; the retry route answered 200 twice, 404 for another user, 401 without a credential and 409 for a completed task; SIGTERM shut the worker down without an error report. Not deployed; no iOS change.

## organize: summary and tags — 15 October 2026

- `organize` (wiki 4.5.7) is the first task handler: `dreams.py` checks the dream (same revision, text, `analysis` switch), charges one `text` unit, sends only the wrapped dream text with `organize-1` through the Gemini text adapter in `providers.py`, validates the answer (summary required and cut at a word boundary to 600 characters; unknown categories, empty or over-long labels, duplicates and excerpts not found in the text are dropped; excerpts stored as written in the text; at most 30 tags) and saves output and tags in one transaction after rechecking the dream. `records.py` adds `save_output`, `source_changed`, `dream_text_changed` and `schedule_processing`; saving a new text revision or turning a switch on schedules `organize`. `dream.organization` and journal `summary` are filled, and the tag filter now finds organized dreams.
- Backend: **144 passed**, 35 of them in `tests/test_organize.py` with a stand-in for the adapter and a mock HTTP transport for the adapter itself (request shape; 400-with-key, 401, 402, 403, 404 → `provider_config`; 422, other 400 → `provider_rejected`; 429; 500/503; `content_filter`; `length`; malformed bodies; connection failure; timeout). Three existing test files were adjusted for the new behavior: `test_journal.py` now expects the scheduled `organize` task, the generic task tests create dreams with analysis off, and the fixture sets `TEXT_MODEL`.
- Mutation check: 32 injected bugs; 30 caught at first, the two misses (display of a removed tag, metadata edits scheduling work) each led to a new test, after which both were caught.
- Trial calls from this Mac and a real local Granian run: saving an invented dream queued `organize`, the worker called Gemini at once, the 402 answer became `provider_config` with a 60-second retry, the log held `status=402 model=gemini-3.8-flash` and neither the key nor the dream text, and the HTTP/2 smoke test passed. A successful real summary awaits a topped-up prepaid balance. Not deployed: the server needs `TEXT_MODEL` in `.env.sys` first. No iOS change.

## organize against the real Gemini API — 15 October 2026

- With a free-tier key (AI Studio project without billing) on the Mac and the server, `gemini-3.1-flash-lite` became the default `TEXT_MODEL`; the other free-tier results are in [ProductionTransition.md](ProductionTransition.md). Running the real `organize-1` instruction, schema and checks on two invented dreams kept 7 of 7 items each, in English and in Chinese; the Chinese account got a Chinese summary and labels.
- Real local Granian run: saving an invented dream queued `organize`, which completed on its first attempt about 5 seconds later (246 prompt and 329 completion tokens). `dream.organization` held a current summary and 7 tags with excerpts found in the text, the journal item showed the summary with status `ready`, the tag filter found the dream with an upper-case tag, `usage` counted one `text` unit, and the log held neither the key nor the dream text. Not deployed.

## analyze: analysis with sources and life notes — 15 October 2026

- `analysis.py` implements wiki 4.6.3–4.6.5 without the MVP meaning-based candidates: terms from current tags (word fallback with `CONTEXT_STOP_WORDS`), up to 4 life notes by terms and date windows (ongoing first), up to 3 earlier dreams with at least two matching terms, `DESC`, the history switch, the `analyze` handler with label checks, one repair call and withholding, the pre-save check of everything sent (`context_changed`), and the two analysis routes. `records.py` adds `source_removed` and rule 3 of `schedule_processing`; the dream save marks the analysis on a mood or date change, and notes and dreams call `source_changed`/`source_removed` on edit, exclusion and deletion.
- Backend: **156 passed**, 12 of them in `tests/test_analysis.py`, covering wiki 4.3.12 items 10–12. A first run found one real bug: the checks for "a memory label" and "an earlier-dream label" used `startswith('M')`/`startswith('D')`, and `DREAM` and `DESC` begin with D, so `related_dreams` was always possible and a section citing only `DESC` passed as citing an earlier dream; both now require the letter followed by digits. Another first-run failure was a wrong test expectation (a note recorded before its future event date counts from its recording day, as the wiki says).
- Mutation check: 41 injected bugs; 38 caught at first, the three misses (an excluded note and a one-match dream hidden by the context limits, and analysis after a capped organize) each led to a stronger test, after which all were caught.
- Real local run with the free-tier key: a note, an earlier dream and a new dream; `organize` and `analyze` each met one 503 and completed on retry. The analysis had six sections, cited `M1` for the waking-life connection, withheld none, and listed `DREAM`, `DESC`, `M1` as context; the earlier dream did not reach two literal term matches, as base retrieval allows. The log held neither the key nor any dream or note text. Not deployed.

## Pattern discovery: indexing, matching, findings and corrections — 15 October 2026

- `patterns.py` implements wiki 4.8.1 steps 1, 2 and 4–7 (search and meaning-based analysis context are MVP and not built): sqlite-vector loading with a fallback flag, `providers.embed`, the `index_dream`, `match_patterns` and `refresh_findings` handlers, candidate selection with the correction constraints enforced before and after the call, evidence keys, `GET /v1/patterns` and the label, dismiss and split routes, the start-up back-fill, and the Arc C hooks in `dream_text_changed`, the permissions route and dream deletion. `schedule_processing` gains rule 4.
- Deployment checks on this Mac: sqlite-vector 1.1.2 loads; `vector_full_scan` with three arguments returns every row, so the per-user condition is a plain `WHERE`; a stored vector read back as little-endian floats and bound as JSON text is at distance 0 from itself. Embeddings: see [ProductionTransition.md](ProductionTransition.md).
- Backend: **183 passed**, 27 of them in `tests/test_patterns.py` with a keyword-based embedding stand-in over the real extension and a stand-in matcher that reads the sent content. They cover wiki 4.8.11 items 1–4, 6, 8–34 in their Skeletal parts, 49–53, 55–57 and the embedding adapter.
- Mutation check: 41 injected bugs; 27 caught at first. The misses showed scenarios where two constraints blocked at once, a waiting refresh hid a repeat, cleared texts hid an explanation, and two test-helper bugs (a final-only assertion, and an edit helper that sent a stale `base_revision` so the second edit never happened). After the fixes 40 are caught; the remaining one, the user condition in the vector query, is equivalent because the candidate pool is already per user.
- Real local run with the free-tier key: four invented dreams first gave zero findings, because `match-1` did not say clearly that a `new_group` targets a `U` label; the model put the target into a second decision, which the checks rightly dropped. After clarifying the instruction, five invented dreams (train, bus and ferry missed; exam room; happy station) gave two recurring findings of the three transport dreams in about 95 seconds, with the station and exam-room dreams left out. Quality to tune at the real-service checks (wiki 4.8.11 items 38–42): the second finding groups by the common noun "public transport", weak members such as "pier" joined, and flash-lite still writes "O1"/"U1" into some `difference` texts although `match-1` now forbids it. The log held neither the key nor any dream text. Not deployed.

## Summary and tag corrections — 15 October 2026

- `PUT /v1/dreams/{id}/corrections` follows wiki 4.5.3: normalized tag text, a repeat changes nothing, a rename to another tag's present text becomes a removal, the original text takes a correction back, and a change raises the organization's revision, calls `source_changed`, and for a tag deletes its pattern membership, empties its group's texts, schedules a refresh and calls `schedule_processing`. The story map has no card for it; the user asked for it.
- Backend: **188 passed**, 5 of them in `tests/test_corrections.py` (validation, the summary cycle, rename/remove/restore/duplicate, outdated analysis, pattern reset and re-indexing). Mutation check: 17 injected bugs, 16 caught; the unknown-category check is equivalent at the HTTP level, because a category without tags already fails the tag lookup with 400.
- Real local run: after real `organize` and `analyze`, a summary correction, a tag rename, removal and restore answered 200 with the expected organization, an unknown tag 400, and the analysis became `outdated`. No key or dream text in the log. Not deployed.

## Deployment of the Skeletal backend — 15 October 2026

- The course server runs `foundation` at `15ffbdf` (pull request #4): `git pull`, `uv sync --locked`, `systemctl restart dreamlog`. Schema version 5 opened in place, sqlite-vector loaded, and the start-up back-fill indexed the one existing dream.
- Over the internet with a temporary test user: four invented dreams went through `organize`, `analyze`, `index_dream`, `match_patterns` and `refresh_findings` in about 40 seconds; an analysis cited `M1` and `D1`; `GET /v1/patterns` answered `available` true with one recurring and one related finding; a rename, a correction and the resulting outdated analysis behaved as locally; the HTTPS smoke test passed. The test user was deleted afterwards, leaving no rows, and the log held no traceback, key or dream text.

## App: the Skeletal screens — 15 October 2026

- The app follows EGMUIUX (S01–S10) for the ten app-side cards: queued-draft resend, date and tag filters, the dream switches with "Keep out of AI processing", summary and tags with task state, retry and corrections, the analysis with sources and the context used (life notes included), and the Patterns tab with List, Garden, rename, dismiss and split. The privacy notice moved to version 4 because AI processing now runs on the server.
- Unit tests, iPhone 18 Pro simulator on iOS 27: **37 passed** in the DreamLog scheme. The six new tests cover decoding of the server's shapes with unknown enum values, the reset time of the daily limit, the resend (stops at the first unreachable save, reads an uncertain save before sending it again, leaves an open editor's draft alone), the permission, correction and retry requests, the limit wording of a refused refresh, and the reload after a split answered 409. Their first run found two real bugs: `DreamModel.retry` read and modified `dream` in one assignment (a Swift exclusivity crash), and the reload after a split conflict cleared the conflict message. Both are fixed. The DreamLogHTTPS scheme also passed against the deployed server.
- UI tests against the deployed server: `EditorTests`, updated to the new tabs and to Dream Detail, passed. `ScreensTests` adds three invented sample dreams (Rainy, Blue and Night bridge) and one life note once, waits for the worker, and keeps a screenshot of each screen in the result bundle; the samples stay in the simulator's journal so the screens have content.
- Seen on those screens, all from the server: five related findings and none recurring, each explanation reading only "2 recorded dreams", `difference` texts that still contain "O3"/"U4" labels, and an analysis context of `DREAM`, `DESC` and `M1` because the earlier dreams did not share two terms. These belong to the backend tuning of wiki 4.8.11 items 38–42. The iOS changes are on `database` only and are not merged into `foundation`.

## Vertex AI in place of the Gemini API — 16 October 2026

- Cause: on the `skeletal_draft` server every `organize` and `analyze` attempt failed as `provider_unavailable`; the free-tier key's `gemini-3.1-flash-lite`, `gemini-3.5-flash-lite` and `gemini-flash-lite-latest` all answered 503 "high demand", and only `gemini-3.5-flash` answered.
- Backend tests: **189 passed**, including a new one for the metadata-server token, its reuse and its failure as `provider_config`. A live call from the Mac through the new adapter, with a gcloud token for `leonzc4078@gmail.com`, returned a summary and five items under the organize schema and a 768-value embedding.
- Server: `VERTEX_PROJECT=dreamlog-511515` added to `.env.sys`; the VM was stopped, its access scope changed to `cloud-platform` and started again, keeping 34.66.84.214. Before the scope change the VM's token got 403 `PERMISSION_DENIED`; afterwards both endpoints answered 200.
- Over the internet with a temporary test user: one invented dream went through `organize`, `analyze`, `index_dream` and `match_patterns`, its analysis was `current`, and `DELETE /v1/me` answered 204. An earlier attempt of that check left one empty user row (a `GET /v1/me` with a random ID before a refused save); it holds no content.

## Prototype-based front end — 21 October 2026

- Every SwiftUI screen was rebuilt on the user-test prototype `DreamLog_User_Test.html`: five tabs (Journal, Pattern, Add dream, Life notes, Settings), the sage-green/paper visual system with serif headings, eyebrow labels, cards, pills and the shared button styles in `Theme.swift`. Models, `APIClient` and `LocalStore` are unchanged; every implemented feature stays on its screen (filters, AI switches, corrections, analysis sources, pattern rename/split/dismiss, Garden, note photos, profile fields).
- Xcode 27 / Swift 6, iPhone 18 Pro simulator on iOS 27.0, against the deployed server. DreamLogUI: `ScreensTests` **1 passed** (75 s, screenshots S01–S10 in the result bundle) and `EditorTests` **1 passed** (61 s). DreamLog scheme: 37 tests; `cancellationWaitsForInFlightRequestToEnd` failed once because the stub `URLProtocol` had not counted `stopLoading` yet (a timing race in the test double; `APIClient` is untouched) and the whole `FoundationTests` suite passed on rerun (**36 passed**).
- Found and fixed while verifying: on an iOS 27 `ScrollView`, `.refreshable` cancels its task as soon as the content changes, so the in-flight load answered "The request was interrupted" and emptied the list. `reloadable` in `Theme.swift` runs the load in its own task; a probe UI test confirmed launch, pull to refresh and tab switches no longer produce the error. A styled large navigation title did not draw on iOS 27, so tab roots use inline serif titles and the prototype's h2 in the content.
- Not claimed: dark-mode visual check (colors are defined, not reviewed), physical device, the `DreamLogHTTPS` scheme, and the prototype's voice, conversation, visualization and annotation screens, which the backend does not have.

## Prototype parity: shell, screens, tags and note titles — 21 October 2026

- The app now draws the prototype's shell itself (`Shell.swift`: left-aligned serif header with ‹/⌂ and the page's controls, bottom bar with the green +), opens on Home (theme bubbles from the dreams' emotion and theme tags), names a dream by its first sentence until renamed from the header, folds the non-prototype content of Dream Detail, notes and Settings under More, and carries no explanatory small print.
- Backend schema version 6: `memories.title` (added to earlier databases by `ALTER TABLE` at startup) and `tags` on journal items from the `effective_tags` view (with its new `position` column). `pytest`: **192 passed**, including the version 1–5 upgrade cases with a kept note, title validation (413 over 120 characters, 400 for a non-string) and the tag list on a journal item after `organize`.
- Xcode 27 / iPhone 18 Pro simulator on iOS 27.0 against the local backend (`CLOUDSDK_ACTIVE_CONFIG_NAME=dreamlog ./scripts/run-local.sh`, real Vertex AI calls): DreamLogHTTPS **37 passed**; DreamLogUI `ScreensTests` **passed** (205 s, three invented dreams seeded, summaries, tags, analyses and four patterns generated; screenshots S00–S10 in the result bundle) and `EditorTests` **passed** (52 s, naming the dream from the header's title dialog, Done saving, Revert, deletion, note Save note and Done flows through the drawn header and bar).
- Found while verifying: the first-sentence title made the uncertain-save test fixture stale (the stored dream must carry the title the save sent), and the Life notes screenshot was taken before the list reloaded; both tests were adjusted. UIKit refuses to select a hidden tab (`_UITabModel` assertion), which is why Home replaces the selected screen instead of being a tab.
- Deployed the same day: the course server runs `skeletal_draft` at `e571f10` with schema version 6 (see [ProductionTransition.md](ProductionTransition.md)); a throwaway user's note title and journal `tags` came back as documented. Home now holds the Garden (pattern findings as bubbles) and `scripts/seed-local.py` seeded eight invented dreams locally, after which 12 dreams produced 10 findings. Not claimed: dark mode and a physical device.

## Many users at once — 21 October 2026

- Rows belong to the Bearer UUID alone (`user_id` on all 18 user-owned tables; the profile is one such row), never to profile fields. `tests/test_concurrency.py` has 25 users create and edit a dream three times, a note and a profile concurrently through the ASGI client: each reads back only its own rows, another user's IDs answer 404 for GET, PUT and DELETE without changing anything, two simultaneous stale edits of one dream end 200 + 409 with one new revision, and half the users deleting while the others read leaves exactly the others' rows with foreign keys intact. Backend: **196 passed**.
- Over real HTTPS, 30 throwaway users each sent six requests in parallel to the local backend (1.8 s wall, p50 248 ms, p95 430 ms) and 15 to the course server (1.1 s wall, p50 152 ms, p95 256 ms): no error, no unexpected status, no cross-user row, and every user deleted itself afterwards. The server serializes writes through one connection and an asyncio lock (SQLite WAL, one worker), which is the course's proof-of-concept scale, not a load target.

## Debug builds use the developer's backend — 21 October 2026

- Rule (CLAUDE.md, Server Targets): the Debug configuration's `DREAMLOG_SERVER_URL` is `https://127.0.0.1:8443`, Release's is `https://34.66.84.214`; a Debug build or test run is pointed at the course server only to check a feature that is about to ship. `xcodebuild -showBuildSettings` shows the two values. The same rule is in README.md, LocalDevelopment.md, ProductionTransition.md, API.md, Architecture.md, BeginnerGuide.zh-CN.md and the wiki (4.4.5 amendment, 4.10 point 17, the AGENTS.md page).
- Verified: a fresh Debug build on the iPhone 18 Pro / iOS 27 simulator carries `DreamLogServerURL = https://127.0.0.1:8443` in its Info.plist and, on launch, the local backend's log shows its `GET /v1/me`, `/v1/dreams` and `/v1/patterns` with status 200 while the course server receives nothing. The simulator's identity is unchanged (Keychain), so it now reads the local database's copy of the same invented dreams.

## Dismiss and split a pattern — 22 October 2026

- Backend against wiki 4.8.7, step by step: dismissal writes the `dismissed` correction (repeat updates only the note), separates the dream from every other member, deletes its memberships and refreshes only when one was deleted; 409 for a dream that does not support the group, 404 for another user's dream, 413 over `MAX_PATTERN_NOTE_CHARS`. Split checks that every listed dream supports the group and one remains, creates the new group with the label, moves the memberships, writes `split` corrections on both sides and the separations, clears both groups' texts and refreshes; a repeat answers 409. `forbidden()` re-reads both tables after every matching call. `pytest -k "dismiss or split or correction"`: **6 passed**.
- Live on the local backend with a throwaway user (five invented bridge dreams and one unrelated, real Vertex AI): the group formed after 45 s with 4 dreams; dismiss → 3 with the note listed, repeat → unchanged, empty note → note gone, non-member → 409; split of one dream → 2 remain and a repeat → 409; the one-dream group is not a finding. `DELETE /v1/me` left 0 rows.
- Found and fixed in the app: the server lists one example per matched tag, so a dream with two tags in a group appeared twice in Supporting dreams, the split toggles and the dismiss buttons, with duplicate `ForEach` ids; `Finding.dreams` now lists each dream once. The dismiss note is refused in the alert when it is over the limit, as the split note already was. DreamLog unit tests: **36 passed, 1 skipped** (the gated HTTPS smoke test).
- Seen, unchanged: after a dismissal the group's AI texts are cleared and `refresh_findings` gets one attempt plus one retry to name it (wiki 4.8.6, step 5); when both fail the group stays "Unnamed theme" with status current until its membership changes, because `tried_key` stops further paid attempts.

## Four-part analysis prompt — 6 November 2026

- `analyze-2` replaces the analysis instruction with the agreed spec (Dream Replay, Emotional Undercurrent, Symbols, Waking Life; English; about 350–500 words). The spec's plain-markdown output is kept inside the existing JSON schema: one section per kind, each `text` the body in markdown without its heading, so citation checking, repair, `withheld`, source rows and invalidation are unchanged. An answer missing any of the four kinds is retried.
- Context follows the spec's input layout: `DREAM`, `DESC`, then `LIFE NOTES (most recent first; may be empty)` as `- M1 · <date>: <text>` lines. Notes are every allowed note whose date window reaches the dream (30 days, or ongoing), newest first, at most 20, instead of the top 4 by shared terms; the model chooses which fit. Earlier dreams are no longer sent, and the term-matching helpers and their constants are gone.
- The app titles the four kinds and renders section text as inline markdown (bold, preserved line breaks). Stored `analyze-1` outputs still decode; their kinds show as "Reflection" until Update Analysis.
- Backend: **194 passed**. The iOS changes were not built (Linux host).

## Manual tag library — 6 November 2026

- `feature/manual-tag-library`: user-owned tag create/rename/delete, normalized duplicate reuse, persistent colors, per-dream selection, new-dream draft persistence and journal filtering. No new AI behavior or drag grouping.
- Backend: **207 passed**, including tag ownership, atomic creation/attachment, rename/delete propagation and no AI tasks on selection changes. Existing database versions 1–6 upgrade to schema 7; phone drafts upgrade to local schema 2.
- iPhone 18 Pro / iOS 27 simulator: FoundationTests **40 passed**, including tag request failures and draft reopening. DreamLogUI `TagLibraryTests` **1 passed** against local HTTPS: open full-screen mask, create/select, reopen, rename and delete; screenshot attached to the result bundle. The test creates no dream and requests no AI generation.
- Runtime check found an old Granian parent/worker still listening alongside the new server. After normal termination did not stop them, the confirmed old processes were removed. The current local backend now serves the new tag routes. No remote deployment performed.

### Existing tags and blurred picker

- Schema 8 links existing effective dream tags to the user library, preserving original categories and sharing labels between Journal, detail and filters. Rename, deselect and delete persist across subsequent reads; import markers prevent deleted tags being recreated by opening the picker. Original AI outputs are retained and no AI generation is requested.
- Backend **209 passed**, including shared existing labels, ownership, rename/filter consistency and deletion without resurrection. Local HTTPS check confirms an existing dream's 3 selected tags are all in the library and match its Journal labels.
- Picker now uses dark `.regularMaterial` for a blurred background. The full create/select/reopen/rename/delete UI test passed again on the iPhone 18 Pro simulator against the updated local server.

### Main compatibility — 10 November 2026

- Merged `origin/main` at `b41b5c2` into `feature/manual-tag-library`; retained the folding/reorderable detail sections and placed main's Conversation analysis entry inside Analysis.
- Backend: **218 passed**. Debug simulator unit tests: **44 passed**; the optional HTTPS integration suite remained skipped. Release simulator build: **succeeded**.
- Debug and Release endpoint settings remain local and course-server respectively. No remote deployment or live Release API verification performed.

- Release compatibility: tolerate an absent `organization.summary_corrected` field from the AI-only-summary backend. Release unit tests with command-line `ENABLE_TESTABILITY=YES`: **45 passed**, including absent/false/true summary flag cases. Live server version could not be confirmed because SSH host-key verification failed.
