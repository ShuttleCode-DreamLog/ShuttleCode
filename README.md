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

Install Xcode 26 or later with an iOS 26+ simulator using Apple’s [component installation guide](https://developer.apple.com/documentation/xcode/downloading-and-installing-additional-xcode-components). Open Xcode once to finish setup, then select it under Settings → Locations → Command Line Tools.

Install [uv](https://docs.astral.sh/uv/getting-started/installation/) and the [Google Cloud CLI](https://docs.cloud.google.com/sdk/docs/install-sdk). Git and OpenSSL must also be available. uv installs the project’s pinned Python 3.14 runtime and backend packages automatically.

For AI features, follow Google’s [Set up a project and a development environment](https://docs.cloud.google.com/gemini-enterprise-agent-platform/machine-learning/start/cloud-environment) guide for Vertex AI: select or create a project your Google account can access, verify billing and enable the API. Its gcloud tab is the sign-in step 3 uses; no SDK or API key is needed.

### 2. Clone the project

```sh
git clone https://github.com/ShuttleCode-DreamLog/ShuttleCode.git
cd ShuttleCode
```

Run the remaining commands from this directory.

### 3. Start the backend

Sign in and replace the placeholder with your authorized Google Cloud project ID:

```sh
gcloud auth login
export VERTEX_PROJECT='YOUR_PROJECT_ID'
./scripts/run-local.sh
```

The script installs locked dependencies, creates a local HTTPS certificate and starts the server at `https://127.0.0.1:8443`. Keep this terminal open. Data and certificates are stored in `backend/.local/`.

The default models are `gemini-3.1-flash-lite` for text, `gemini-embedding-001` for embeddings, and `gemini-3.1-flash-image` for images. If your project uses different supported models, export `TEXT_MODEL`, `EMBEDDING_MODEL` or `IMAGE_MODEL` before starting. Without provider access, journal storage works but AI requests fail.

### 4. Run the iOS app

Open `ios/DreamLog.xcodeproj`, select the **DreamLog** scheme and boot an iPhone simulator. In a second terminal at the repository root, trust the backend certificate:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl keychain booted add-root-cert backend/.local/server.crt
```

Choose **Product → Run** in Xcode. Acknowledge the privacy notice, create an account or sign in, then create a sample dream. No third-party Swift packages need to be installed. Use invented sample data for the course build; test voice input on a supported device with microphone access enabled.

Both Debug and Release builds connect to `https://127.0.0.1:8443`. The course VM was retired on 6 December 2026. To run on a physical phone, configure a reachable HTTPS address and trusted certificate using the [device setup guide](https://github.com/ShuttleCode-DreamLog/ShuttleCode/blob/42da6a2/docs/LocalDevelopment.md).

### Dependencies

The launcher installs all backend packages from [pyproject.toml and the lockfile](https://github.com/ShuttleCode-DreamLog/ShuttleCode/tree/42da6a2/backend). Apple frameworks come with Xcode’s iOS SDK.

| Layer | Direct dependencies |
| --- | --- |
| iOS | SwiftUI, Observation, Foundation, UIKit, Security, CryptoKit, SQLite3, AVFoundation, Speech, PhotosUI, Network, UserNotifications |
| Backend | Starlette, Granian, uvloop, aiosqlite, sqliteai-vector, httpx with HTTP/2, msgspec, sse-starlette, tzdata |
| AI | Google Cloud CLI for local authentication; Vertex AI text, embedding and image APIs |
| Testing | Swift Testing, XCTest, pytest, pytest-asyncio |
| Tools | Xcode, Git, uv, Python 3.14, OpenSSL |

### Testing

See the [local development guide](https://github.com/ShuttleCode-DreamLog/ShuttleCode/blob/42da6a2/docs/LocalDevelopment.md) for test commands, certificate setup and troubleshooting.

## Project documentation

See the [project wiki](https://github.com/ShuttleCode-DreamLog/ShuttleCode/wiki) for [architecture](https://github.com/ShuttleCode-DreamLog/ShuttleCode/wiki/Project-Architecture-and-Features), [UI/UX flows](https://github.com/ShuttleCode-DreamLog/ShuttleCode/wiki/View-UI-UX), [team contributions](https://github.com/ShuttleCode-DreamLog/ShuttleCode/wiki/Team-Roster) and the full project exhibits.

For development, see [local setup and testing](docs/LocalDevelopment.md), [API contracts](docs/API.md), [architecture and file map](docs/Architecture.md), and the current [coding instructions](CLAUDE.md).
