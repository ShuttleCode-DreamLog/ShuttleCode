# Run DreamLog on another Mac

## Requirements

- Xcode 26 or later, with an iOS 26+ simulator runtime. The current implementation was compiled with Xcode 27.
- uv installed following https://docs.astral.sh/uv/getting-started/installation/ . uv installs the pinned Python 3.14 runtime and dependencies.
- Git and OpenSSL (macOS includes these command-line tools).

Clone the code repository and run commands from its root. No wiki checkout or cloud account is required to run Foundation. The design source remains the project wiki; `docs/Foundation.md` records the implementation scope.

## Backend

```sh
./scripts/run-local.sh
```

The script runs `uv sync --locked`, creates a local HTTPS certificate valid for 100 days if absent, and starts Granian on port 8443. Certificate/key/database files stay in ignored `backend/.local/`. Foundation sends no AI calls. AI calls go to Vertex AI in the Google Cloud project `dreamlog-511515` (`VERTEX_PROJECT`). Vertex AI takes a short-lived OAuth token instead of a key: the backend mints each one from your gcloud sign-in. Sign in once with the Google account that was granted access to the project, then keep that account in its own configuration so it stays separate from any other gcloud account on the Mac:

```sh
gcloud auth login
gcloud config configurations create dreamlog
gcloud config set account YOUR_GOOGLE_EMAIL
gcloud config set project dreamlog-511515
CLOUDSDK_ACTIVE_CONFIG_NAME=dreamlog ./scripts/run-local.sh
```

`gcloud auth login` must be the account that was just given permission on `dreamlog-511515`. `configurations create` makes `dreamlog` the active configuration, so the two `config set` lines write the account and project into it. Replace `YOUR_GOOGLE_EMAIL` with that same address. If the configuration already exists, skip `configurations create` and run `gcloud config configurations activate dreamlog` before the `config set` lines. Later launches only need the last line.

Each token lasts an hour, which Google does not extend; the backend runs `VERTEX_TOKEN_COMMAND` (the script sets `gcloud auth print-access-token`) for the next one a minute before it believes the current one expires, and again as soon as Vertex AI refuses one with 401, so the launcher need not be restarted. The command returns gcloud's cached token, which can expire well inside the assumed hour; until 10 November 2026 the backend kept sending such a token, and organize and analyze failed as `provider_config` until a restart. Without a gcloud sign-in that command fails, AI calls fail as `provider_config`, and saving and reading still work. An exported `VERTEX_ACCESS_TOKEN` is used as given and never refreshed; the tests use that. The deployed server needs no token or key: its VM's service account issues tokens itself. The provider checks in the wiki still apply before real dreams are sent.

The backend also requires `TEXT_MODEL`; the script defaults it to `gemini-3.1-flash-lite`, and an exported value takes precedence. `EMBEDDING_MODEL` defaults to `gemini-embedding-001` the same way. `uv sync` installs the sqlite-vector extension, which the backend loads at start; if it cannot, the server still starts and pattern discovery reports `available` false. Every new text revision of a dream then schedules one `organize` call to Gemini for its summary and tags, followed by its analysis and its pattern tasks. Without a working token, or when the project may not use Vertex AI, the call fails as `provider_config`: the task waits, retries after 60 and 300 seconds, and starts again at the next server start, without affecting saving or reading.

Keep this terminal running. Running the app from Xcode does not start the backend; Notes cannot save while this server is stopped. Wait for `Listening at: https://0.0.0.0:8443` before trying Save. In a second terminal:

```sh
cd backend
uv run --locked pytest -q
uv run --locked python tests/smoke_https.py
```

The smoke test explicitly trusts the local certificate and checks authentication, settings and Journal/Notes/Profile read/write/deletion over HTTPS/HTTP2. Do not use `curl -k` or disable certificate validation in the app.

## VS Code Python interpreter

Open `ShuttleCode` as the workspace folder. Its `.vscode/settings.json` points discovery and the default interpreter at `backend/.venv`, created by `uv sync --locked`. Run `Developer: Reload Window`, then `Python: Select Interpreter` and select that environment. If it is still absent, use `Enter interpreter path…` and paste the absolute path to `backend/.venv/bin/python`. A previously selected interpreter may require this explicit selection even after changing workspace settings. Do not select the underlying system Python: dependencies are installed in the virtual environment.

## iOS Simulator

Open `ios/DreamLog.xcodeproj`, select the shared DreamLog scheme and an iPhone simulator running iOS 26+. Run it once to boot the simulator, then trust this checkout's certificate:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl keychain booted add-root-cert backend/.local/server.crt
```

Run the app again. The Debug configuration's server URL is the backend on this Mac, `https://127.0.0.1:8443`; the Release configuration's is the deployed course server `https://34.66.84.214`. Point a Debug build at the course server only to check a feature that is about to ship: pass `DREAMLOG_SERVER_URL=https://34.66.84.214` to `xcodebuild` (or set it in the target's Debug build setting without committing it) and trust the server's committed certificate instead of the local one: `xcrun simctl keychain booted add-root-cert backend/deploy/dreamlog.crt`. Everyday development and AI-driven test runs stay on the local backend so they do not load the shared server's database and Vertex quota. The short development notice appears before the tabs. The Add dream tab or Type a dream on the Journal opens an editor; Done saves automatically, Revert abandons edits. Notes retains Save and supports Add photos; photo-only notes are allowed. Tap a saved row to read, edit or delete it. Unsent Journal text remains as a local draft; unsent Notes/photos stay only in the open editor. Settings lets you edit name, age, gender and other profile fields, add/remove fields and Save profile. It also exposes history, the shared privacy text and Delete my journal. See [Architecture.md](Architecture.md) and [API.md](API.md).

To see the Garden with more than a bubble or two, seed the simulator's local journal with invented dreams: `python3 scripts/seed-local.py` (it picks the user with the most dreams in `backend/.local/data/dreamlog.db`, or pass `--user`), then wait for the tags it prints. A task that failed with `provider_config` while the gcloud sign-in was missing waits and resumes when the launcher restarts.

Run tests with Product → Test or:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test \
  -project ios/DreamLog.xcodeproj -scheme DreamLog \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

Choose a simulator name installed on your Mac. For a real app/backend lifecycle test, boot and trust the certificate of the configured backend on the selected simulator, then use the `DreamLogHTTPS` scheme with `-parallel-testing-enabled NO`. It uses the app's server URL: the local backend, because the test schemes build the Debug configuration; pass `DREAMLOG_SERVER_URL=https://34.66.84.214` for a ship check against the deployed server. This explicitly enables the optional HTTPS integration test; the normal DreamLog scheme runs the isolated unit tests and skips that one network test.

The `DreamLogUI` scheme runs actual screen interaction tests against the configured backend: first Notes save/reopen/delete and Journal automatic save/Revert/delete. Use the same simulator certificate trust and disable parallel clones as above. It creates only invented entries and deletes its own entries; it does not clear existing journals.

Keep simulator signing enabled: Keychain tests require the signed test host. No paid developer account is needed for a simulator. Personal signing team/bundle overrides and Xcode user settings are not committed.

## Another backend address or a physical phone

To use the deployed server from a physical phone, send `backend/deploy/dreamlog.crt` to the phone (AirDrop or email), install the downloaded profile in Settings, then turn on full trust for it under Settings → General → About → Certificate Trust Settings. This certificate is a certificate authority ([ProductionTransition.md](ProductionTransition.md)): trust it only on test phones and remove it when testing ends.

The Xcode build setting `DREAMLOG_SERVER_URL` is the single app endpoint configuration: `https://127.0.0.1:8443` in Debug, `https://34.66.84.214` in Release. Override it in a local configuration or on the build command, for example `DREAMLOG_SERVER_URL=https://api.example.org`. The generated Info.plist supplies it to AppModel. Use the HTTPS origin only, without `/v1`.

For a physical phone the localhost address refers to the phone. Use the Mac's LAN IP and generate a certificate whose subjectAltName contains that IP, point the app at `https://<Mac-LAN-IP>:8443`, and ensure the Mac firewall permits the connection. Install and explicitly trust that local certificate on the phone. The certificate is a local certificate authority: trust only a certificate generated by the developer, keep its private key private, and remove the trust when testing ends. Renew the certificate after 100 days and reinstall it on test devices.

The same backend reads `DATA_DIR`, `TLS_CERT`, `TLS_KEY`, `PORT`, `VERTEX_PROJECT`, `TEXT_MODEL` and `EMBEDDING_MODEL` from the environment, and locally `VERTEX_TOKEN_COMMAND` or a fixed `VERTEX_ACCESS_TOKEN`. `scripts/run-local.sh` sets local defaults; production systemd supplies its environment file. The script does not change API behavior or ownership rules.

## Common failures

- `_UIKBFeedbackGenerator` / missing `hapticpatternlibrary.plist`: a known system keyboard-feedback issue reported with simulator TextField/TextEditor. Apple DTS identifies FB18465343 and has no recommended workaround in [its response](https://developer.apple.com/forums/thread/812392). The app's Notes save path does not call a haptic API. This console entry alone does not indicate a failed save; check whether the note can be reopened and whether the memory request returned success or an application error.
- `xcodebuild requires Xcode`: select Xcode in Settings → Locations → Command Line Tools, or use the DEVELOPER_DIR prefix above.
- Notes Save fails / Done asks to discard: keep the editor open, start `./scripts/run-local.sh`, and retry Save without losing the text. The updated editor shows a save-failure alert and Done also offers Save and close or Keep editing. A backend must be running for storage; Xcode only starts the app.
- Connection/certificate error: check the running backend, port, server URL, certificate dates/SAN and simulator trust. Trust the certificate separately on each simulator you use.
- Keychain error: retain code signing, unlock the device, then retry. The app intentionally does not generate a temporary fallback ID.
- Schema version error: do not silently overwrite the database. Backend schema version 12 upgrades earlier versions additively, including `dreams.favorite_visual_id` for the journal thumbnail, and preserves existing records; other mismatches refuse startup. The phone draft schema remains version 1.

The app never shows its identity. Reinstalling alone does not reliably clear Keychain or delete server data; use Delete my journal for a full reset.

## Dream scene image generation

The local launcher defaults `IMAGE_MODEL=gemini-3.1-flash-image` and `IMAGE_LOCATION=global`. Image calls reuse the same gcloud OAuth credentials and Google Cloud project as text calls; that project must have access and billing for the selected image model. The image model uses Vertex's native `generateContent` API rather than the text chat-completions endpoint. The production service must supply these environment settings if different defaults are needed.

In a saved dream, open Visuals, describe one scene and choose Generate image. It creates one saved illustration, independent of text analysis. A scene request counts toward the daily image allowance; a failed attempt may already have been charged. UI progress uses the existing task stream, not percentage estimates. Pending work survives navigation; completed images survive restart. Version 11 of the SQLite schema adds only the image table/index; version 12 adds the optional journal thumbnail pointer. Both preserve existing journals. On a saved image, Set as dream preview uses that file as the full Journal/Home card background without another generation. The updated privacy notice appears before ordinary app traffic.
