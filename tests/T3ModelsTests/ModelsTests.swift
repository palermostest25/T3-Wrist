import Foundation
import Testing

@testable import T3Models

@Suite struct ContractTests {
    /// Captured from a 0.1.16 server, with ids and titles replaced.
    @Test func decodesThreadList() throws {
        let json = """
            {"projectId":null,"currentThreadId":null,"threads":[{"threadId":"t1","projectId":"p1","title":"Fix login",
            "link":"https://app.t3.codes/threads/e/t1","createdBy":"user","creationSource":"mobile","status":"running",
            "latestRunId":"run:1","providerInstanceId":"claudeAgent","model":"m","runtimeMode":"full-access",
            "interactionMode":"default","linkedPullRequest":null,"pullRequests":[],"settled":false,"settledAt":null,
            "snoozed":false,"snoozedUntil":null,"pinned":true,"waitingForInput":false,"parentThreadId":null,
            "itemCount":52,"createdAt":"2026-12-26T02:52:48.653Z","updatedAt":"2026-12-26T02:56:52.908Z"}],
            "nextCursor":2,"total":18}
            """
        let page = try T3JSON.decoder().decode(ThreadListPage.self, from: Data(json.utf8))
        #expect(page.threads.first?.status == .running)
        #expect(page.threads.first?.runtimeMode == .fullAccess)
        #expect(page.nextCursor == 2)
    }

    @Test func survivesUnknownStatusAndMissingFields() throws {
        let json = #"{"threads":[{"threadId":"t","title":"x","status":"meditating","updatedAt":"2026-12-26T02:56:52Z"}],"nextCursor":null}"#
        let thread = try #require(T3JSON.decoder().decode(ThreadListPage.self, from: Data(json.utf8)).threads.first)
        #expect(thread.status == .unknown)
        #expect(AgentState(status: thread.status, waitingForInput: false) == .idle)
    }

    @Test func datesRoundTrip() throws {
        let date = try #require(T3JSON.date(from: "2026-12-26T02:56:52.908Z"))
        let data = try T3JSON.encoder().encode([date])
        #expect(try T3JSON.decoder().decode([Date].self, from: data)[0].timeIntervalSince(date).magnitude < 0.002)
    }

    @Test func separatesQuestionsFromApprovals() {
        let question = ThreadDetail(threadId: "t", title: "", status: .waiting, pendingRequestCount: 1, pendingQuestionRequestIds: ["r"])
        let approval = ThreadDetail(threadId: "t", title: "", status: .waiting, pendingRequestCount: 1)
        #expect(AgentState(detail: question) == .needsInput)
        #expect(AgentState(detail: approval) == .needsApproval)
    }

    @Test func conversationLinksRoundTrip() throws {
        let id = ConversationID(environment: EnvironmentRef(connectionID: UUID(), linkedEnvironmentId: "a b&c", label: ""), threadId: "t/1?x=2")
        #expect(ConversationID(url: id.url) == id)
        #expect(ConversationID(url: URL(string: "https://evil.example/thread?env=a&id=b")!) == nil)
    }
}

@Suite struct MarkdownTests {
    @Test func splitsBlocks() {
        let blocks = Markdown.blocks("""
            # Done
            I changed **two** files.

            - one
            - [x] two
              more of two
            1. first
            > careful

            ```swift
            let a = 1

            - not a list
            ```
            | File | Lines |
            |---|---|
            | a.swift | 3 |
            ---
            """)
        #expect(blocks == [
            .heading("Done"), .text("I changed **two** files."), .listItem(marker: "•", text: "one", depth: 0),
            .listItem(marker: "☑", text: "two\nmore of two", depth: 0), .listItem(marker: "1.", text: "first", depth: 0),
            .quote("careful"), .code(language: "swift", source: "let a = 1\n\n- not a list"),
            .table([["File", "Lines"], ["a.swift", "3"]]), .rule,
        ])
    }

    @Test func keepsAnUnfinishedFenceAsCode() {
        #expect(Markdown.blocks("```\nhalf") == [.code(language: nil, source: "half")])
    }

    @Test func speaksProseOnly() {
        let spoken = Markdown.spoken("See [the docs](https://x.y) and `main.swift`.\n```\nrm -rf /\n```\n**Done**")
        #expect(spoken == "See the docs and main.swift.\nCode block.\nDone")
    }

    @Test func keepsSnakeCase() { #expect(Markdown.stripInline("call my_long_name now") == "call my_long_name now") }

    @Test func shortensAtAWord() { #expect(Markdown.plainText("one two three", limit: 9) == "one two…") }
}
