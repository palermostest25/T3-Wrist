import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif
import SharedStorage
import T3Authentication
import T3Client
import T3Models
import WristCore

// Runs the app's own networking, sign-in and send logic against a real T3 Code server, from a
// terminal. See docs/testing.md.
//
//   wrist-probe https://<environment>/mcp                      sign in with a browser, then read
//   wrist-probe <url> --send <threadId> "message"              message a thread and wait for the reply
//   wrist-probe <url> --launch <projectId> "message"           start a thread and wait for the reply
//   ... --model <instance> <model>                             the new thread's model
//   ... --answer                                               answer a question with its first option
//   ... --environment <id>                                     work in a linked environment
//   wrist-probe <url> --pairing-code <code> --access <level>   sign in without a browser (tests only)
//
// It revokes its own access when it ends.

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func option(_ name: String, count: Int = 1) -> [String]? {
    let arguments = CommandLine.arguments
    guard let index = arguments.firstIndex(of: name), arguments.count > index + count else { return nil }
    return Array(arguments[(index + 1)...(index + count)])
}

guard CommandLine.arguments.count > 1 else { fail("usage: wrist-probe <mcp-url> [--send|--launch id message]") }

@MainActor func run() async throws {
    let endpoint = try Endpoint.normalize(CommandLine.arguments[1])
    let oauth = OAuthClient(endpoint: endpoint)
    let descriptor = try await oauth.descriptor()
    print("server     \(descriptor.serverVersion), hosted approval: \(descriptor.supports("mcpHostedApproval"))")

    let port: UInt16 = 8976
    let pending = try await oauth.begin(clientName: "Wrist probe", redirectPort: port)
    let callback: URL
    if let code = option("--pairing-code")?.first {
        callback = try await approve(pending, code: code, access: option("--access")?.first ?? "read-only")
    } else {
        print("Open this page and approve, then paste the address the browser ends on:\n\(pending.authorizationURL)")
        guard let line = readLine(), let url = URL(string: line) else { fail("no address given") }
        callback = url
    }
    let grant = try await oauth.complete(pending, callback: callback)
    print("sign-in    ok, can send: \(grant.canOperate), expires \(grant.expiresAt.formatted(Date.ISO8601FormatStyle()))")

    let directory = FileManager.default.temporaryDirectory.appending(path: "wrist-probe-\(UUID().uuidString)")
    let cache = FileCache(directory: directory)
    let store = ConnectionStore(cache: cache, secrets: InMemorySecretStore(), clientName: "Wrist probe", clientVersion: "1")
    let connection = try store.save(
        Connection(
            endpoint: endpoint, environmentId: descriptor.environmentId, serverLabel: descriptor.label,
            serverVersion: descriptor.serverVersion, expiresAt: grant.expiresAt), token: grant.token)

    do {
        try await exercise(store, connection, cache)
    } catch {
        try? await oauth.revoke(token: grant.token)
        try? FileManager.default.removeItem(at: directory)
        throw error
    }
    try await oauth.revoke(token: grant.token)
    do {
        _ = try await store.perform(on: connection.id) { try await $0.capabilities(nil) }
        fail("revoked token still works")
    } catch T3Error.signInRequired {
        print("revoke     ok, the token is refused")
    }
    try? FileManager.default.removeItem(at: directory)
}

@MainActor func exercise(_ store: ConnectionStore, _ connection: Connection, _ cache: FileCache) async throws {
    let inbox = InboxStore(connections: store, cache: cache)
    let outbox = Outbox(connections: store, cache: cache)
    let monitor = AttentionMonitor(connections: store, inbox: inbox, cache: cache)
    _ = await monitor.check(.init())

    await inbox.refresh()
    print("inbox      \(inbox.statuses.map { "\($0.state)" }), \(inbox.conversations.count) threads, \(inbox.projects.values.joined().count) projects, \(inbox.conversations.count { $0.preview != nil }) previews")
    let capabilities = try await store.perform(on: connection.id) { try await $0.capabilities(nil) }
    print("providers  \(capabilities.providers.count), ceiling: \(capabilities.runtimeMode?.label ?? "?")")

    print("reaches    \(inbox.environments.map(\.label))")
    guard let environment = inbox.environments.first(where: { $0.linkedEnvironmentId == option("--environment")?.first }) else {
        fail("that linked environment is not reachable")
    }
    var threadId: String?
    if let arguments = option("--launch", count: 2) {
        let model = option("--model", count: 2).map { ModelSelection(instanceId: $0[0], model: $0[1]) }
        let delivery = try await outbox.startThread(arguments[1], project: arguments[0], model: model, in: environment)
        print("launch     ok, \(delivery.threadId)")
        threadId = delivery.threadId
    } else if let arguments = option("--send", count: 2) {
        let delivery = try await outbox.send(arguments[1], to: arguments[0], in: environment)
        print("send       ok, run \(delivery.runId ?? "?")")
        threadId = delivery.threadId
    }
    guard let threadId else { return }

    let conversation = ConversationStore(
        conversation: nil, id: ConversationID(environment: environment, threadId: threadId), environment: environment,
        connections: store, inbox: inbox, outbox: outbox, cache: cache)
    let deadline = Date().addingTimeInterval(180)
    var lastLine = ""
    repeat {
        await conversation.refresh()
        let line = "\(conversation.state.label): \(conversation.activity?.activityLabel ?? "-")"
        if line != lastLine { print("status     \(line)") }
        lastLine = line
        if let request = conversation.question, CommandLine.arguments.contains("--answer") {
            var draft = AnswerDraft()
            for question in request.questions { if let first = question.options.first { draft.toggle(first, in: question) } }
            guard let answers = draft.answers(to: request.questions) else { fail("the first options are not a full answer") }
            print("question   \(request.questions.map(\.question)) -> \(answers), \(try await conversation.answer(request, answers))")
        }
        try await Task.sleep(for: .seconds(2))
    } while (conversation.state.isBusy || conversation.items.count < 2) && Date() < deadline && !conversation.state.needsAttention
    for item in conversation.items.suffix(4) {
        print("\(item.isUserMessage ? "you       " : "agent     ") \(Markdown.plainText(item.text ?? "", limit: 200))")
    }
    let alerts = await monitor.check(.init())
    print("alerts     \(alerts.filter { $0.conversation.threadId == threadId }.map { "\($0.kind.rawValue): \($0.body)" })")
}

/// Approves the way T3 Code's own approval page does with a one-time code. The app never does this.
func approve(_ pending: PendingAuthorization, code: String, access: String) async throws -> URL {
    let query = URLComponents(url: pending.authorizationURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
    let authorization = Dictionary(uniqueKeysWithValues: query.map { ($0.name, JSONValue.string($0.value ?? "")) })
    var request = URLRequest(url: URL(string: Endpoint.origin(of: pending.authorizationURL) + "/oauth/mcp/decision")!)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONEncoder().encode(
        JSONValue.object([
            "authorization": .object(authorization),
            "decision": ["_tag": "pairing-code", "access": .string(access), "code": .string(code)],
        ]))
    let (data, _) = try await OAuthClient.urlSession(request)
    guard let redirect = try JSONDecoder().decode(JSONValue.self, from: data)["redirectTo"]?.stringValue, let url = URL(string: redirect)
    else { fail("the pairing code was not accepted") }
    return url
}

do { try await run() } catch { fail("failed: \(error.localizedDescription) (\(error))") }
