import SwiftUI
import CryptoKit

let noticeVersion = 6
let noticeKey = "notice-version"
let noticeContentKey = "notice-content-fingerprint"
let noticeIntroduction = "Development build: summaries, tags, analyses, patterns and requested images are made by an AI service on the server; voice input is turned into text on this phone. Read how this project handles your data."
let deletionKey = "deletion-started"
let reminderKey = "reminder-weekday"
let answeredOffersKey = "answered-offers"

struct PrivacyPart: Identifiable {
    let title: String
    let text: String
    var id: String { title }
}

let privacyParts: [PrivacyPart] = [
    .init(title: "AI", text: "A dream's text, date and mood are sent to Google's Gemini models on Vertex AI for a summary, tags, an analysis and comparisons with your other dreams. Life notes and earlier dreams you allow are sent as analysis context, notes you allow and your search wording are sent to search them by meaning, a note you allow and leave untitled is sent to give it a title, a discussion message offered as a life note is sent with its reply and up to five notes you allow to write the sentence you can keep, and corrections you type are sent too. A scene you submit for an image is sent to a Google image model on Vertex AI; the saved image is a creative interpretation, not a photograph of reality. The server sends them through the team's Google Cloud project, whose terms do not let Google train its models on them. While DreamLog is a course project, enter only invented sample dreams."),
    .init(title: "Deletion", text: "Deleting a record removes our stored copy, not data the AI provider keeps under its own terms."),
    .init(title: "Storage", text: "Your email, journals, notes and profile fields are stored on the project server; its operators can read them. Your password is stored only as a one-way hash."),
    .init(title: "Permissions", text: "The history switch is in Settings and on Life Notes. Each dream has six AI switches and Keep out of AI processing; each note has Allow AI use. Microphone access is managed in iOS Settings."),
    .init(title: "Recordings", text: "Voice input turns speech into text on this phone with Apple's on-device speech recognition. The audio is neither kept nor sent, so there is no recording to delete. The text it writes joins your dream and is sent and deleted like typed text."),
    .init(title: "Project", text: "Delete my journal removes your account, its entire server journal and this phone’s local data. Sign out removes only this phone’s copy. The project plan is to delete remaining server journals at course end; the date and cleanup must be confirmed before public release.")
]

// Content changes require consent even when a version bump is accidentally omitted.
let noticeFingerprint = SHA256.hash(data: Data(([noticeIntroduction] + privacyParts.flatMap { [$0.title, $0.text] }).joined(separator: "\u{0}").utf8))
    .map { String(format: "%02x", $0) }.joined()

struct PrivacyText: View {
    var body: some View {
        ForEach(privacyParts) { part in
            VStack(alignment: .leading, spacing: 4) {
                Text(part.title).font(.callout.weight(.semibold))
                Text(part.text).font(.callout)
            }
        }
    }
}

struct PrivacyNoticeView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                Eyebrow("Before you begin")
                Text(noticeIntroduction).font(.callout)
                PrivacyText()
                Button("I acknowledge this notice") { Task { await model.acknowledgeNotice() } }.buttonStyle(.primaryWide).padding(.top, 8)
                if model.hasPriorAcknowledgment && model.signedIn { DeleteJournalButton() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .dreamPage()
        .page(Header("Privacy notice"), aboveBar: false)
    }
}
