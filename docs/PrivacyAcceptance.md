# Privacy foundation acceptance

The privacy notice and Settings render the same six `privacyParts` constants in `ios/DreamLog/PrivacyNotice.swift`. The concise copy covers AI input boundaries, deletion versus provider retention, server-operator access, permission switches, planned recording deletion, and whole-journal/course-end handling. Notice version 4 (15 October 2026) says that dream text, date and mood, allowed life notes and earlier dreams, and typed corrections are sent to Gemini models on Vertex AI through the team's Google Cloud project, whose terms do not let Google train its models on them, and that only invented sample dreams belong in the course project. Its first wording (15 October 2026) named the free-tier Gemini API key; the text changed on 16 October 2026 with the move to Vertex AI, and the fingerprint shows the notice again. Notice version 5 (10 November 2026) adds that a note the user allows and leaves untitled is sent to give it a title. Notice version 6 (3 December 2026) replaces the planned server-recording text with voice input on the phone: Apple's on-device speech recognition writes into the dream's text box, no audio is kept or sent, and the text is handled like typed text. Neither provider retention terms nor a course-end date is invented.

## Confirmation and upgrades

`AppModel.refreshNotice()` requires both the stored version and content fingerprint to match. The fingerprint is SHA-256 over the notice introduction and ordered section titles/text, separated by NUL characters. Editing either the version or any displayed notice text invalidates the acknowledgment. No provider or network call is needed to compute it.

`acknowledgeNotice()` stores both values before allowing normal API calls. A legacy installation with only a version must acknowledge once again. Existing acknowledgment history remains available so the changed notice offers Delete my journal without requiring acceptance. Fresh identity and whole-journal deletion clear both values.

`RootView` gates the tabs and `APIClient` independently gates requests. Only the whole-journal deletion request bypasses acknowledgment. Settings and editor loads remain guarded. Identity remains device-only Keychain data; the content fingerprint is ordinary UserDefaults data and contains no journal identity or user text.

## Remaining external acceptance

The local backend implements Starlette on Granian with HTTPS, SQLite schema initialization, Bearer user resolution and owned GET/PUT/DELETE `/v1/me`. `backend/deploy/dreamlog.service` and `environment.example` provide the Ubuntu configuration. They are deployed on the course server at `https://34.66.84.214`; see [ProductionTransition.md](ProductionTransition.md).

The current reminder value is null because reminders are a later increment. Server-side recording (audio sent to the backend), or a paid key with other provider terms, requires a new notice version. Course-end cleanup remains an operational release requirement; the notice states the project plan, not an already-running deletion schedule. See [ProductionTransition.md](ProductionTransition.md).

Regression results are recorded in [Verification.md](Verification.md).
