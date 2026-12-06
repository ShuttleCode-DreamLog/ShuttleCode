import Foundation
import Testing
@testable import DreamLog

extension FoundationTests {
    func visualPage(_ id: String, ready: Bool = false) -> Data {
        Data("""
        {"visuals":[{"id":"\(id)","scene":"A paper boat.","source_revision":1,"model":"test-image","created_at":0,"ready":\(ready),"creative_interpretation":true,
        "task":{"id":"task","type":"generate_image","status":"\(ready ? "completed" : "waiting")","updated_at":0}}],"favorite_visual_id":null}
        """.utf8)
    }
    @Test func visualRequestsUsePrivacyGateAndBearer() async throws {
        let identity = newID()
        let client = APIClient(baseURL: URL(string: "https://localhost:8443")!, identity: identity, configuration: configuration())
        let value = VisualRequest(requestId: newID(), scene: "A paper boat.", baseRevision: 1)
        _ = await client.generateVisual("dream", value)
        _ = await client.loadVisual("dream", visualID: value.requestId)
        #expect(BackendProtocol.state.withLock { $0.requests.isEmpty })
        client.noticeAcknowledged = true
        enqueue([(202, visualPage(value.requestId)), (200, Data([1, 2, 3])), (204, Data())])
        let result = await client.generateVisual("dream", value)
        guard case let .success(page) = result else { Issue.record("Could not decode generated image task"); return }
        #expect(page.visuals[0].creativeInterpretation && page.visuals[0].task?.inProgress == true)
        let request = try #require(lastRequest())
        #expect(sentBody(request)?["request_id"] as? String == value.requestId)
        #expect(sentBody(request)?["base_revision"] as? Int == 1)
        _ = await client.loadVisual("dream", visualID: value.requestId)
        _ = await client.deleteVisual("dream", visualID: value.requestId)
        let requests = BackendProtocol.state.withLock { $0.requests }
        #expect(requests.map(\.httpMethod) == ["POST", "GET", "DELETE"])
        #expect(requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer \(identity)" })
        await client.cancelAndWait()
    }
    @Test func visualModelLoadsProgressResultAndDeletesOnlyImage() async throws {
        let (app, identity, defaults, namespace) = try await journalApp()
        defer { _ = identity.delete(); defaults.removePersistentDomain(forName: namespace) }
        let model = VisualModel(dreamId: newID())
        let id = newID()
        enqueue([(200, visualPage(id))])
        await model.load(app)
        #expect(model.working && model.items.count == 1)
        enqueue([(200, visualPage(id, ready: true))])
        await model.load(app)
        #expect(!model.working && model.items[0].ready)
        enqueue([(204, Data())])
        await model.delete(app, visual: model.items[0])
        #expect(model.items.isEmpty)
        #expect(lastRequest()?.url?.path() == "/v1/dreams/\(model.dreamId)/visuals/\(id)")
        await closeJournalApp(app)
    }
    @Test func unknownVisualSubmissionReusesRequestAndReconcilesOnLoad() async throws {
        let (app, identity, defaults, namespace) = try await journalApp()
        defer { _ = identity.delete(); defaults.removePersistentDomain(forName: namespace) }
        let model = VisualModel(dreamId: newID())
        model.scene = "A paper boat."
        let pending = VisualRequest(requestId: newID(), scene: model.scene, baseRevision: 1)
        model.pending = pending
        enqueue([(200, visualPage(pending.requestId))])
        await model.generate(app, revision: 2)
        let request = try #require(lastRequest())
        #expect(sentBody(request)?["request_id"] as? String == pending.requestId)
        #expect(sentBody(request)?["base_revision"] as? Int == 1)
        #expect(model.pending == nil && model.scene.isEmpty && model.working)
        model.pending = pending
        enqueue([(200, visualPage(pending.requestId, ready: true))])
        await model.load(app)
        #expect(model.pending == nil && model.items[0].ready)
        await closeJournalApp(app)
    }
    @Test func setDreamPreviewUsesSavedImageAndDoesNotGenerate() async throws {
        let (app, identity, defaults, namespace) = try await journalApp()
        defer { _ = identity.delete(); defaults.removePersistentDomain(forName: namespace) }
        let model = VisualModel(dreamId: newID())
        let id = newID()
        enqueue([(200, visualPage(id, ready: true))])
        await model.load(app)
        let dream = Data("""
        {"dream": {"id": "\(model.dreamId)", "text": "By the lake.", "revision": 1, "dream_date": "2026-12-02", "title": null, "mood": null, "source": "text",
          "audio_status": "none", "audio_ms": null, "heard_text": null,
          "permissions": {"transcription": true, "analysis": true, "discussion": true, "history": true, "patterns": true, "visuals": true},
          "tasks": [], "organization": null, "favorite_visual_id": "\(id)",
          "created_at": 0, "updated_at": 0}}
        """.utf8)
        enqueue([(200, dream)])
        await model.saveFavorite(app, visual: model.items[0])
        #expect(model.favoriteVisualId == id)
        let request = try #require(lastRequest())
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.path() == "/v1/dreams/\(model.dreamId)/visuals/favorite")
        #expect(sentBody(request)?["visual_id"] as? String == id)
        #expect(BackendProtocol.state.withLock { $0.requests.map(\.httpMethod) } == ["GET", "PUT"])
        await closeJournalApp(app)
    }
}
