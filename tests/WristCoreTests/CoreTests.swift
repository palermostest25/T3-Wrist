import Foundation
import SharedStorage
import T3Client
import T3Models
import Testing

@testable import WristCore

@MainActor @Suite struct OutboxTests {
    @Test func retriesALostReplyWithTheSameKey() async throws {
        let harness = try Harness()
        let outbox = harness.outbox()
        harness.service.fail(.interrupted, .interrupted)
        try await outbox.send("run the tests", to: "t", in: harness.environment)
        #expect(harness.service.attempts.count == 3)
        #expect(Set(harness.service.attempts).count == 1)
        #expect(harness.service.delivered == ["run the tests"])
        #expect(outbox.entries.isEmpty)
    }

    @Test func aLaunchIsNeverDuplicated() async throws {
        let harness = try Harness()
        harness.service.fail(.interrupted, .server(status: 502))
        let delivery = try await harness.outbox().startThread("build it", project: "p", model: nil, in: harness.environment)
        #expect(delivery.threadId == "new")
        #expect(harness.service.delivered == ["build it"])
    }

    @Test func survivesARelaunchAndSendsLater() async throws {
        let harness = try Harness()
        harness.service.fail(.offline, .offline, .offline)
        await #expect(throws: T3Error.offline) { try await harness.outbox().send("hi", to: "t", in: harness.environment) }
        #expect(harness.service.delivered.isEmpty)

        let relaunched = harness.outbox()
        #expect(relaunched.entries.map(\.state) == [.waiting])
        await relaunched.flush()
        #expect(harness.service.delivered == ["hi"])
        #expect(Set(harness.service.attempts).count == 1)
    }

    @Test func asksBeforeSendingSomethingOld() async throws {
        let harness = try Harness()
        harness.service.fail(.offline, .offline, .offline)
        _ = try? await harness.outbox().send("hi", to: "t", in: harness.environment)
        let later = harness.outbox(now: { Date().addingTimeInterval(3600) })
        await later.flush()
        #expect(harness.service.delivered.isEmpty)
        guard case .failed = later.entries[0].state else { Issue.record("should ask"); return }
        try await later.retry(later.entries[0].id)
        #expect(harness.service.delivered == ["hi"])
    }

    /// T3 Code scopes request ids to a sign-in, so the old key protects nothing after a new one.
    @Test func doesNotRetryAcrossSignIns() async throws {
        let harness = try Harness()
        let outbox = harness.outbox()
        harness.service.fail(.interrupted, .interrupted, .interrupted)
        _ = try? await outbox.send("deploy", to: "t", in: harness.environment)
        var renewed = harness.connection
        renewed.grantID = UUID()
        try harness.connections.save(renewed, token: "new")
        await outbox.flush()
        #expect(outbox.entries.map(\.state) == [.uncertain])
        #expect(harness.service.attempts.count == 3)
        try await outbox.retry(outbox.entries[0].id)
        #expect(outbox.entries.isEmpty)
    }

    @Test func doesNotRetryARefusal() async throws {
        let harness = try Harness()
        let outbox = harness.outbox()
        harness.service.fail(.refused(code: "invalid_request", message: "no"))
        await #expect(throws: T3Error.self) { try await outbox.send("hi", to: "t", in: harness.environment) }
        #expect(harness.service.attempts.count == 1)
        #expect(outbox.entries.map(\.state) == [.failed("no")])
    }
}

@MainActor @Suite struct ConversationTests {
    func page(_ range: ClosedRange<Int>, earlier: Int? = nil) -> ThreadPage {
        ThreadPage(thread: ThreadDetail(threadId: "t", title: "T"), items: range.map { item($0) }, earlierPosition: earlier)
    }

    @Test func mergesAnOverlappingTail() {
        let merged = ConversationStore.merge((1...10).map { item($0) }, latest: page(8...12, earlier: 8))
        #expect(merged.items.map(\.position) == Array(1...12))
        #expect(!merged.replacedAll)
    }

    @Test func dropsHistoryAcrossAGap() {
        let merged = ConversationStore.merge((1...5).map { item($0) }, latest: page(30...35, earlier: 30))
        #expect(merged.items.map(\.position) == Array(30...35))
        #expect(merged.replacedAll)
    }

    @Test func showsCachedMessagesUntilRefreshed() async throws {
        let harness = try Harness()
        harness.service.page = page(1...3)
        await harness.conversation().refresh()
        let reopened = harness.conversation()
        #expect(reopened.isCached)
        #expect(reopened.items.count == 3)
        await reopened.refresh()
        #expect(!reopened.isCached)
    }

    @Test func doesNotAnswerAResolvedQuestion() async throws {
        let harness = try Harness()
        let conversation = harness.conversation()
        harness.service.page.thread.pendingQuestionRequestIds = ["q2"]
        let request = PendingRequest(requestId: "q1", questions: [])
        #expect(try await conversation.answer(request, ["a": "b"]) == .alreadyResolved)
        #expect(harness.service.answers.isEmpty)
    }

    @Test func pollsSlowerWhenNothingChanges() {
        #expect(ConversationStore.interval(state: .working, quietRounds: 0, isOffline: false) == .seconds(3))
        #expect(ConversationStore.interval(state: .working, quietRounds: 50, isOffline: false) == .seconds(8))
        #expect(ConversationStore.interval(state: .completed, quietRounds: 50, isOffline: false) == .seconds(30))
    }

    @Test func buildsAnswersLikeTheOfficialClients() {
        let one = PendingQuestion(id: "a", header: "", question: "", options: [.init(label: "Yes", description: "", value: "y"), .init(label: "No", description: "")])
        let many = PendingQuestion(id: "b", header: "", question: "", options: [.init(label: "1", description: ""), .init(label: "2", description: "")], multiSelect: true)
        let optional = PendingQuestion(id: "c", header: "", question: "", options: [], required: false)
        var draft = AnswerDraft()
        #expect(draft.answers(to: [one, many, optional]) == nil)
        draft.toggle(one.options[0], in: one)
        draft.toggle(many.options[1], in: many)
        draft.toggle(many.options[0], in: many)
        #expect(draft.answers(to: [one, many, optional]) == ["a": "y", "b": ["1", "2"]])
        draft.custom["a"] = " Maybe "
        #expect(draft.answers(to: [one]) == ["a": "Maybe"])
    }
}

@MainActor @Suite struct InboxTests {
    func thread(_ id: String, _ time: Double, _ status: RunStatus = .completed, waiting: Bool = false) -> ThreadSummary {
        ThreadSummary(threadId: id, projectId: "p", title: id, status: status, waitingForInput: waiting, updatedAt: Date().addingTimeInterval(time))
    }

    @Test func putsAttentionFirst() async throws {
        let harness = try Harness()
        let inbox = InboxStore(connections: harness.connections, cache: harness.cache)
        harness.service.threadList = [thread("new", 10), thread("asks", -500, .waiting, waiting: true), thread("old", -900)]
        await inbox.refresh()
        #expect(inbox.conversations.map(\.thread.threadId) == ["asks", "new", "old"])
        #expect(inbox.attentionCount == 1)
        #expect(inbox.conversations[0].projectTitle == "Project")
        #expect(inbox.isUnread(inbox.conversations[1]))
        #expect(!inbox.isUnread(inbox.conversations[2]))
        inbox.markRead(inbox.conversations[1].id, at: Date().addingTimeInterval(20))
        #expect(!inbox.isUnread(inbox.conversations[1]))
    }

    @Test func keepsRowsWhenOffline() async throws {
        let harness = try Harness()
        harness.service.threadList = [thread("a", 0)]
        await InboxStore(connections: harness.connections, cache: harness.cache).refresh()
        let relaunched = InboxStore(connections: harness.connections, cache: harness.cache)
        #expect(relaunched.isShowingCache)
        harness.service.fail(.offline)
        await relaunched.refresh()
        #expect(relaunched.conversations.count == 1)
        #expect(relaunched.statuses.map(\.state) == [.offline])
    }

    @Test func marksARevokedSignIn() async throws {
        let harness = try Harness()
        harness.service.fail(.signInRequired)
        let inbox = InboxStore(connections: harness.connections, cache: harness.cache)
        await inbox.refresh()
        #expect(inbox.statuses.map(\.state) == [.needsSignIn])
        #expect(harness.connections.requiresSignIn(harness.connection))
    }
}

@MainActor @Suite struct AttentionTests {
    @Test func alertsOnceAfterABaseline() async throws {
        let harness = try Harness()
        let inbox = InboxStore(connections: harness.connections, cache: harness.cache)
        let monitor = AttentionMonitor(connections: harness.connections, inbox: inbox, cache: harness.cache)
        let event = Milestone(id: "1", type: "thread.run_settled", occurredAt: Date(), threadId: "t", outcome: "failed")
        harness.service.setMilestones([event])
        #expect(await monitor.check(.init()).isEmpty)
        #expect(await monitor.check(.init()).map(\.kind) == [.failed])
        // The server restarted: the old event comes back with a truncated page.
        harness.service.setMilestones([event], truncated: true)
        #expect(await monitor.check(.init(), now: Date().addingTimeInterval(5)).isEmpty)
        var muted = Preferences.Notifications()
        muted.failed = false
        harness.service.setMilestones([event])
        #expect(await monitor.check(muted).isEmpty)
    }
}

@MainActor @Suite struct VoiceTests {
    final class Recorder: SpeechOutput {
        var spoken: [String] = []
        func speak(_ text: String) async { spoken.append(text) }
        func stop() {}
    }

    @Test func readsOnlyTheNewReply() async throws {
        let harness = try Harness()
        let recorder = Recorder()
        harness.service.page.items = [item(1, "old", user: false)]
        let conversation = harness.conversation()
        await conversation.refresh()
        harness.service.onSend = { $0.page.items = [item(1, "old"), item(2, "go", user: true), item(3, "All **done**.")] }
        let voice = VoiceSession(conversation: conversation, speech: recorder, poll: .milliseconds(1))
        voice.say("go")
        await voice.finish()
        #expect(recorder.spoken == ["All done."])
        #expect(voice.phase == .ready)
    }

    @Test func keepsTheMessageWhenOffline() async throws {
        let harness = try Harness()
        let conversation = harness.conversation()
        harness.service.fail(.offline, .offline, .offline)
        let voice = VoiceSession(conversation: conversation, speech: Recorder(), poll: .milliseconds(1))
        voice.say("go")
        await voice.finish()
        guard case .failed = voice.phase else { Issue.record("should report the failure"); return }
        #expect(conversation.pending.map(\.text) == ["go"])
    }
}

@Suite struct DiagnosticsTests {
    @Test func redacts() {
        let text = DiagnosticReport.redact("GET https://prod-abc.t3coderelay.com/mcp from host.example.com 192.168.1.4 token eyJhbGciOiJIUzI1NiIsInR5cCI6.abc.def version 0.1.18")
        for secret in ["prod-abc", "host.example", "192.168", "eyJ", ".abc.def"] { #expect(!text.contains(secret)) }
        #expect(text.contains("version 0.1.18"))
    }
}

@Suite struct AppGroupTests {
    @Test(arguments: ["com.example.wrist", "com.example.wrist.TEAM123456"], ["", ".watchkitapp", ".watchkitapp.widgets"])
    func followsTheInstalledIdentifier(main: String, suffix: String) {
        #expect(FileCache.appGroup(bundleIdentifier: main + suffix) == "group." + main)
    }
}
