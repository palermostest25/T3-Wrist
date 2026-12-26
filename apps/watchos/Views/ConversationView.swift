import DesignSystem
import SwiftUI
import T3Client
import T3Models
import WatchKit
import WristCore

struct ConversationView: View {
    @Environment(WatchModel.self) private var model
    @State var store: ConversationStore
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var isAtBottom = true
    @State private var hasOpened = false
    @State private var isShowingActivity = false
    @State private var isSpeaking = false
    @State private var isConfirmingStop = false
    @State private var problem: String?

    var body: some View {
        // The reader does the jumps to an item: `position` lines them up with the default bottom anchor.
        ScrollViewReader { reader in conversation(reader) }
    }

    private func conversation(_ reader: ScrollViewProxy) -> some View {
        ScrollView {
            // Not lazy: a lazy stack guesses heights, and scrolling to a message or card then misses it.
            VStack(alignment: .leading, spacing: 10) {
                if store.hasEarlier { earlierButton(reader) }
                if store.isCached || store.isOffline { cacheNotice }
                ForEach(Array(store.items.enumerated()), id: \.element.id) { index, item in
                    if showsTime(at: index) { TimeDivider(date: item.updatedAt) }
                    MessageRow(item: item) { await store.loadRest(of: item) }
                }
                ForEach(store.pending) { PendingRow(entry: $0) }
                if let question = store.question { QuestionCard(store: store, request: question).id(Self.request) }
                if store.state == .needsApproval {
                    ApprovalCard(approval: store.approval, provider: store.detail?.providerInstanceId).id(Self.request)
                }
                StateLine(store: store) { isShowingActivity = true }
                if store.question != nil {
                    // T3 Code refuses messages until the question is answered.
                } else if store.canSend {
                    Composer(draftKey: store.id.url.absoluteString, onVoice: { isSpeaking = true }, onSend: send)
                } else {
                    Text("Read only. Message its parent thread instead.").font(.footnote).foregroundStyle(Color(Tokens.foregroundMuted))
                }
            }
            .padding(.horizontal, 5)
            .padding(.bottom, 18)
        }
        .ignoresSafeArea(edges: .bottom)
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .scrollPosition($position)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.containerSize.height >= geometry.contentSize.height - 60
        } action: { _, atBottom in
            isAtBottom = atBottom
        }
        .onChange(of: tail) {
            // Follow new messages only for someone already reading the end.
            if isAtBottom, !waitsOnPerson { withAnimation { position.scrollTo(edge: .bottom) } }
        }
        .task(id: [store.items.isEmpty, waitsOnPerson]) {
            // Opens at the newest message, or at the start of what waits for an answer. New content needs a
            // moment to get its size, and scrolling before that lands in the wrong place.
            guard !store.items.isEmpty || waitsOnPerson, (try? await Task.sleep(for: .milliseconds(150))) != nil else { return }
            if waitsOnPerson { reader.scrollTo(Self.request, anchor: .top) } else if isAtBottom || !hasOpened { position.scrollTo(edge: .bottom) }
            hasOpened = true
        }
        .onChange(of: store.state) { old, new in feedback(from: old, to: new) }
        .navigationTitle(store.title)
        .toolbar {
            if store.state.isBusy {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Stop", systemImage: "stop.fill") { isConfirmingStop = true }
                        .tint(Color(Tokens.dangerForeground))
                        .disabled(store.isStopping)
                }
            }
        }
        .confirmationDialog("Stop the agent?", isPresented: $isConfirmingStop) {
            Button("Stop", role: .destructive) { Task { await stop() } }
        }
        .alert("Couldn’t do that", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
        } message: {
            Text(problem ?? "")
        }
        .sheet(isPresented: $isShowingActivity) { ActivityView(store: store) }
        .fullScreenCover(isPresented: $isSpeaking) { VoiceView(store: store, speech: model.speechOutput()) }
        .task { await store.follow() }
    }

    private static let request = "request"
    private var waitsOnPerson: Bool { store.question != nil || store.state == .needsApproval }

    /// Changes when something is added at the end, not when older messages load.
    private var tail: String {
        "\(store.items.last?.id ?? "")\(store.items.last?.text?.count ?? 0)\(store.pending.count)\(store.question?.id ?? "")\(store.state.rawValue)"
    }

    private func showsTime(at index: Int) -> Bool {
        index == 0 || store.items[index].updatedAt.timeIntervalSince(store.items[index - 1].updatedAt) > 3600
    }

    private func earlierButton(_ reader: ScrollViewProxy) -> some View {
        Button {
            let anchor = store.items.first?.id
            Task {
                await store.loadEarlier()
                if let anchor { reader.scrollTo(anchor, anchor: .top) }
            }
        } label: {
            if store.isLoadingEarlier { ProgressView() } else { Text("Earlier messages").font(.footnote) }
        }
        .buttonStyle(.borderless)
        .frame(maxWidth: .infinity, minHeight: 32)
        .disabled(store.isLoadingEarlier)
    }

    private var cacheNotice: some View {
        Label(store.isOffline ? "Offline. Saved messages." : "Updating…", systemImage: store.isOffline ? "wifi.slash" : "arrow.clockwise")
            .font(.caption2)
            .foregroundStyle(Color(store.isOffline ? Tokens.warningForeground : Tokens.foregroundMuted))
    }

    private func send(_ text: String) {
        WKInterfaceDevice.current().play(.click)
        isAtBottom = true
        // A failed send stays in the outbox and shows there, so nothing else reports it.
        Task { _ = try? await store.send(text) }
    }

    private func stop() async {
        do {
            try await store.stop()
            WKInterfaceDevice.current().play(.stop)
        } catch { problem = error.localizedDescription }
    }

    private func feedback(from old: AgentState, to new: AgentState) {
        guard old.isBusy, !new.isBusy, !isSpeaking else { return }
        WKInterfaceDevice.current().play(new == .failed ? .failure : new.needsAttention ? .notification : .success)
    }
}

struct TimeDivider: View {
    let date: Date
    var body: some View {
        Text(date, format: Calendar.current.isDateInToday(date) ? .dateTime.hour().minute() : .dateTime.weekday(.abbreviated).hour().minute())
            .font(.caption2)
            .foregroundStyle(Color(Tokens.foregroundMuted))
            .frame(maxWidth: .infinity)
    }
}

struct UserBubble<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        content()
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color(Tokens.groupedCard), in: .rect(cornerRadius: 14))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 22)
    }
}

struct MessageRow: View {
    let item: TimelineItem
    let loadRest: () async -> Void
    @State private var isLoading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if item.isUserMessage {
                UserBubble { Text(item.text ?? "") }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("You said: \(item.text ?? "")")
            } else {
                MarkdownText(item.text ?? "")
            }
            if item.nextTextOffset != nil {
                Button(isLoading ? "Loading…" : "Show more") {
                    isLoading = true
                    Task {
                        await loadRest()
                        isLoading = false
                    }
                }
                .font(.footnote)
                .buttonStyle(.borderless)
                .disabled(isLoading)
            }
        }
    }
}

struct PendingRow: View {
    let entry: OutboxEntry
    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            UserBubble { Text(entry.text) }.opacity(entry.state == .sending ? 0.6 : 1)
            OutboxStatus(entry: entry) { _ in }
        }
    }
}

/// What happened to a message that T3 Code has not confirmed, and what can be done about it.
struct OutboxStatus: View {
    @Environment(WatchModel.self) private var model
    let entry: OutboxEntry
    let onDelivered: (Delivery) -> Void

    var body: some View {
        switch entry.state {
        case .sending: Text("Sending…").font(.caption2).foregroundStyle(Color(Tokens.foregroundMuted))
        case .waiting: actions("Waiting for a connection", retry: "Try now")
        case .failed(let reason): actions(reason, retry: "Send")
        case .uncertain: actions("This may already have arrived. Check the thread before you send it again.", retry: "Send again")
        }
    }

    private func actions(_ text: String, retry: String) -> some View {
        VStack(alignment: .trailing, spacing: 4) {
            Text(text).font(.caption2).foregroundStyle(Color(Tokens.warningForeground)).multilineTextAlignment(.trailing)
            HStack {
                Button("Delete", role: .destructive) { model.outbox.discard(entry.id) }
                Button(retry) { Task { if let delivery = try? await model.outbox.retry(entry.id) { onDelivered(delivery) } } }
            }
            .font(.footnote)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

struct StateLine: View {
    let store: ConversationStore
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 6) {
                StatusDot(store.state)
                Text(text).lineLimit(1)
                Spacer(minLength: 2)
                Image(systemName: "chevron.right").imageScale(.small)
            }
            .font(.footnote)
            .foregroundStyle(Color(Tokens.foregroundMuted))
            .frame(minHeight: 30)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(store.state.label). \(store.activity?.activityLabel ?? "")")
        .accessibilityHint("Shows activity")
    }

    private var text: String {
        guard store.state.isBusy, let activity = store.activity else { return store.state.label }
        return activity.activityLabel
    }
}

struct Composer: View {
    @Environment(WatchModel.self) private var model
    let draftKey: String
    let onVoice: () -> Void
    let onSend: (String) -> Void
    @State private var draft = ""
    @State private var isPickingReply = false

    var body: some View {
        HStack(spacing: 6) {
            // The system decides between keyboard, dictation, Scribble and the iPhone's keyboard.
            TextField("Reply", text: $draft)
            if draft.isEmpty {
                round("Quick replies", "text.bubble", Color(Tokens.foreground), Color(Tokens.groupedCard)) { isPickingReply = true }
                round("Voice", "waveform", Color(Tokens.foreground), Color(Tokens.groupedCard), action: onVoice)
            } else {
                round("Send", "arrow.up", Color(Tokens.primaryForeground), Color(Tokens.primary)) {
                    let text = draft
                    draft = ""
                    onSend(text)
                }
            }
        }
        .onAppear { draft = model.draft(for: draftKey) }
        .onChange(of: draft) { model.setDraft(draft, for: draftKey) }
        .sheet(isPresented: $isPickingReply) {
            QuickReplies(replies: model.preferences.quickReplies) { reply in
                isPickingReply = false
                onSend(reply)
            }
        }
    }

    private func round(_ title: String, _ symbol: String, _ foreground: Color, _ background: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(foreground)
                .frame(width: 38, height: 38)
                .background(background, in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

struct QuickReplies: View {
    let replies: [String]
    let onPick: (String) -> Void
    var body: some View {
        List(replies, id: \.self) { reply in Button(reply) { onPick(reply) } }
            .navigationTitle("Quick replies")
    }
}

struct ActivityView: View {
    let store: ConversationStore
    @State private var items: [TimelineItem]?
    @State private var problem: String?

    var body: some View {
        List {
            Section {
                if let detail = store.detail {
                    LabeledContent("Status", value: store.state.label)
                    if let provider = detail.providerInstanceId { LabeledContent("Provider", value: ProviderBadge.name(for: provider)) }
                    if let model = detail.model { LabeledContent("Model", value: model) }
                    if let mode = detail.runtimeMode { LabeledContent("Mode", value: mode.label) }
                    if let branch = detail.branch { LabeledContent("Branch", value: branch) }
                    LabeledContent("Environment", value: store.environment.label)
                }
            }
            .font(.footnote)
            Section("Activity") {
                if let items {
                    if items.isEmpty { Text("Nothing yet").foregroundStyle(Color(Tokens.foregroundMuted)) }
                    ForEach(items.reversed()) { ActivityRow(item: $0) }
                } else if let problem {
                    Text(problem).foregroundStyle(Color(Tokens.dangerForeground))
                } else {
                    ProgressView()
                }
            }
        }
        .navigationTitle("Activity")
        .task {
            do { items = try await store.recentActivity() } catch { problem = error.localizedDescription }
        }
    }
}

struct ActivityRow: View {
    let item: TimelineItem
    @State private var isOpen = false

    var body: some View {
        Button { isOpen.toggle() } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if item.status == "running" { StatusDot(.working) } else if item.status == "failed" { StatusDot(.failed) }
                    Text(item.activityLabel).font(.footnote).lineLimit(isOpen ? nil : 2)
                }
                if isOpen, let text = item.text, !text.isEmpty {
                    Text(text)
                        .font(.system(.caption2, design: item.type == "reasoning" ? .default : .monospaced))
                        .foregroundStyle(Color(Tokens.foregroundMuted))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
    }
}
