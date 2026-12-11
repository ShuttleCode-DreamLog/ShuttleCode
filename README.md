# UM EECS 498-002 F26 ShuttleCode

| Video  |  Wiki |  Agile |
|:-----:|:-----:|:--------:|
|[<img src="https://eecs441.eecs.umich.edu/img/admin/video.png">][video]|[<img src="https://eecs441.eecs.umich.edu/img/admin/wiki.png">][wiki]|[<img src="https://eecs441.eecs.umich.edu/img/admin/trello.png">][agile]|
<!-- reusing the icons from eecs441 -->

![Elevator Pitch](https://raw.githubusercontent.com/ShuttleCode-DreamLog/ShuttleCode/main/assets/title.png)
![Team](/assets/team.png)

[video]: https://youtu.be/nVqI2iSnUSc
[wiki]: https://github.com/ShuttleCode-DreamLog/ShuttleCode/wiki
[agile]: https://trello.com/b/cxQWQ9NF/shuttlecode

## Getting Started

<img src="docs/images/dreamlog-home.png" width="300" alt="DreamLog Home: record a dream, reopen the latest entry and explore recurring patterns">

DreamLog is an iPhone dream journal. Capture a dream by voice or text, revisit your journal, and explore AI summaries, discussions and recurring patterns. Life notes add context you choose, while privacy controls let you decide what AI can use.

[Watch the final project presentation and demo](https://youtu.be/nVqI2iSnUSc).

DreamLog runs as a native iOS app with a Python HTTPS backend. Follow these steps to run both on your Mac.

### 1. Set up your environment

Install Xcode 26 or later by following Apple’s [Installing Xcode and Simulators](https://developer.apple.com/documentation/safari-developer-tools/installing-xcode-and-simulators) steps: get Xcode from the Mac App Store and open it once so it finishes its first launch. If it has no iOS 26+ simulator, add one with Apple’s [component installation guide](https://developer.apple.com/documentation/xcode/downloading-and-installing-additional-xcode-components). Then select Xcode under Settings → Locations → Command Line Tools.

Install [uv](https://docs.astral.sh/uv/getting-started/installation/) and the [Google Cloud CLI](https://docs.cloud.google.com/sdk/docs/install-sdk). Git and OpenSSL are also used; both come with macOS and Xcode’s Command Line Tools, so nothing more needs installing. uv installs the project’s pinned Python 3.14 runtime and backend packages automatically.

### 2. Clone the project

```sh
git clone https://github.com/ShuttleCode-DreamLog/ShuttleCode.git
cd ShuttleCode
```

Run the remaining commands from this directory.

### 3. Enable Vertex AI

The AI features call Gemini models on Vertex AI through a Google Cloud project with billing. Sign in, then create the project under an ID of your own (6 to 30 lowercase letters, digits and hyphens, unique across Google Cloud):

```sh
gcloud auth login
export VERTEX_PROJECT='YOUR_PROJECT_ID'
gcloud projects create "$VERTEX_PROJECT"
```

Link a billing account and enable the Vertex AI API. The first command lists your billing account IDs; if it prints nothing, [create a billing account](https://docs.cloud.google.com/billing/docs/how-to/create-billing-account) first.

```sh
gcloud billing accounts list
gcloud billing projects link "$VERTEX_PROJECT" --billing-account=YOUR_BILLING_ACCOUNT_ID
gcloud services enable aiplatform.googleapis.com --project="$VERTEX_PROJECT"
```

To use a project you already have, skip `gcloud projects create`; your account needs the Vertex AI User role on it. Check the setup with one request, which answers with `"content":"ready"`:

```sh
curl -s -H "Authorization: Bearer $(gcloud auth print-access-token)" -H 'Content-Type: application/json' \
  "https://aiplatform.googleapis.com/v1/projects/$VERTEX_PROJECT/locations/global/endpoints/openapi/chat/completions" \
  -d '{"model":"google/gemini-3.1-flash-lite","messages":[{"role":"user","content":"Reply with the single word: ready"}]}'
```

No SDK or API key is needed: the backend requests a short-lived token from this gcloud sign-in for each hour of use.

### 4. Start the backend

In the same terminal, where `VERTEX_PROJECT` is set:

```sh
./scripts/run-local.sh
```

The script installs locked dependencies, creates a local HTTPS certificate and starts the server at `https://127.0.0.1:8443`. Keep this terminal open. Data and certificates are stored in `backend/.local/`.

The default models are `gemini-3.1-flash-lite` for text, `gemini-embedding-001` for embeddings, and `gemini-3.1-flash-image` for images. If your project uses different supported models, export `TEXT_MODEL`, `EMBEDDING_MODEL` or `IMAGE_MODEL` before starting. Without provider access, journal storage works but AI requests fail.

### 5. Run the iOS app

Open `ios/DreamLog.xcodeproj`, select the **DreamLog** scheme and boot an iPhone simulator. In a second terminal at the repository root, trust the backend certificate:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl keychain booted add-root-cert backend/.local/server.crt
```

Choose **Product → Run** in Xcode. Acknowledge the privacy notice, create an account or sign in, then create a sample dream with the green **+**. A few seconds after **Save dream**, open the dream from Journal: its page shows the AI summary and analysis. No third-party Swift packages need to be installed. Use invented sample data for the course build; test voice input on a supported device with microphone access enabled.

Both Debug and Release builds connect to `https://127.0.0.1:8443`. The course VM was retired on 6 December 2026. To run on a physical phone, configure a reachable HTTPS address and trusted certificate using the [physical phone setup](https://github.com/ShuttleCode-DreamLog/ShuttleCode/blob/42da6a2/docs/LocalDevelopment.md#another-backend-address-or-a-physical-phone) section of the local development guide.

### Dependencies

The launcher installs all backend packages from [pyproject.toml and the lockfile](https://github.com/ShuttleCode-DreamLog/ShuttleCode/tree/42da6a2/backend). Apple frameworks come with Xcode’s iOS SDK.

| Layer | Direct dependencies |
| --- | --- |
| iOS | SwiftUI, Observation, Foundation, UIKit, Security, CryptoKit, SQLite3, AVFoundation, Speech, PhotosUI, Network, UserNotifications, Synchronization |
| Backend | Starlette, Granian, uvloop, aiosqlite, sqliteai-vector, httpx with HTTP/2, msgspec, sse-starlette, tzdata |
| AI | Google Cloud CLI for local authentication; Vertex AI text, embedding and image APIs |
| Testing | Swift Testing, XCTest, pytest, pytest-asyncio |
| Tools | Xcode, Git, uv, Python 3.14, OpenSSL |

### Testing

See the [local development guide](https://github.com/ShuttleCode-DreamLog/ShuttleCode/blob/42da6a2/docs/LocalDevelopment.md) for test commands, certificate setup and troubleshooting.

## Project documentation

See the [project wiki](https://github.com/ShuttleCode-DreamLog/ShuttleCode/wiki) for [architecture](https://github.com/ShuttleCode-DreamLog/ShuttleCode/wiki/Project-Architecture-and-Features), [UI/UX flows](https://github.com/ShuttleCode-DreamLog/ShuttleCode/wiki/View-UI-UX), [team contributions](https://github.com/ShuttleCode-DreamLog/ShuttleCode/wiki/Team-Roster) and the full project exhibits.

For development, see [local setup and testing](docs/LocalDevelopment.md), [API contracts](docs/API.md), [architecture and file map](docs/Architecture.md), and the current [coding instructions](CLAUDE.md).
