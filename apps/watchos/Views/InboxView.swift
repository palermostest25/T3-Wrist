import DesignSystem
import SwiftUI
import T3Models
import WristCore

struct InboxFilter: Equatable {
    var environment: String?
    var project: String?
    var isActive: Bool { environment != nil || project != nil }

    func matches(_ conversation: Conversation) -> Bool {
        (environment == nil || conversation.environment.id == environment) && (project == nil || conversation.thread.projectId == project)
    }
}

struct InboxView: View {
    @Environment(WatchModel.self) private var model
    @State private var filter = InboxFilter()
    @State private var isFiltering = false
    @State private var isComposing = false

    var body: some View {
        let inbox = model.inbox
        let rows = inbox.conversations.filter(filter.matches)
        List {
            ForEach(problems) { StatusBanner(status: $0) }
            ForEach(unsentThreads) { UnsentRow(entry: $0) }
            ForEach(rows) { conversation in
                NavigationLink(value: conversation.id) {
                    ConversationRow(
                        conversation: conversation, isUnread: inbox.isUnread(conversation), showsEnvironment: inbox.environments.count > 1)
                }
            }
            if rows.isEmpty, !inbox.isRefreshing {
                ContentUnavailableView {
                    Label(filter.isActive ? "No matching threads" : "No threads", systemImage: "text.bubble")
                } actions: {
                    Button("New thread") { isComposing = true }
                }
                .listRowBackground(Color.clear)
            }
            Section {
                NavigationLink("Settings") { SettingsView() }.foregroundStyle(Color(Tokens.foregroundMuted))
            }
        }
        .overlay { if rows.isEmpty, inbox.isRefreshing { ProgressView() } }
        .navigationTitle("Threads")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Filter", systemImage: filter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease") {
                    isFiltering = true
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("New thread", systemImage: "square.and.pencil") { isComposing = true }
            }
        }
        .refreshable { await model.refresh() }
        .task {
            // The list is only polled while it is on screen.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(inbox.conversations.contains { $0.state.isBusy } ? 20 : 60))
                if !Task.isCancelled { await model.refresh() }
            }
        }
        .sheet(isPresented: $isFiltering) { FilterView(filter: $filter) }
        .sheet(isPresented: $isComposing) {
            NewThreadView { id in
                isComposing = false
                model.path = [id]
            }
        }
    }

    private var problems: [EnvironmentStatus] {
        model.inbox.statuses.filter { $0.state != .live && $0.state != .loading }
    }

    private var unsentThreads: [OutboxEntry] { model.outbox.entries.filter { $0.threadId == nil } }
}

struct ConversationRow: View {
    let conversation: Conversation
    let isUnread: Bool
    let showsEnvironment: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                if conversation.state.isBusy || conversation.state.needsAttention || conversation.state == .failed {
                    StatusDot(conversation.state)
                } else if isUnread {
                    Circle().fill(Color(Tokens.primary)).frame(width: 7, height: 7)
                }
                Text(conversation.thread.title)
                    .fontWeight(isUnread || conversation.state.needsAttention ? .semibold : .regular)
                    .lineLimit(1)
            }
            Text(summary)
                .font(.footnote)
                .foregroundStyle(conversation.state.needsAttention ? conversation.state.color : Color(Tokens.foregroundMuted))
                .lineLimit(2)
            HStack(spacing: 4) {
                if let provider = conversation.thread.providerInstanceId { ProviderBadge(provider) }
                Text(place).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Text(conversation.thread.updatedAt, format: .compactAge).layoutPriority(1)
            }
            .font(.caption2)
            .foregroundStyle(Color(Tokens.foregroundMuted))
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(conversation.thread.title), \(isUnread ? "unread, " : "")\(conversation.state.label)")
        .accessibilityValue("\(summary), \(place), \(conversation.thread.updatedAt.formatted(.relative(presentation: .named)))")
    }

    private var summary: String {
        // A list row cannot tell a question from an approval. The conversation can.
        if conversation.state.needsAttention { return "Waiting for you" }
        if conversation.state.isBusy { return conversation.state.label }
        guard let preview = conversation.preview, !preview.isEmpty else { return conversation.state.label }
        return conversation.previewIsFromUser == true ? "You: \(preview)" : preview
    }

    private var place: String {
        [conversation.projectTitle ?? "Scratch", showsEnvironment ? conversation.environment.label : nil].compactMap(\.self).joined(separator: " · ")
    }
}

/// "now", "5m", "3h", "2d", then a date.
struct CompactAge: FormatStyle {
    func format(_ date: Date) -> String {
        let seconds = max(0, -date.timeIntervalSinceNow)
        switch seconds {
        case ..<60: return "now"
        case ..<3600: return "\(Int(seconds / 60))m"
        case ..<86_400: return "\(Int(seconds / 3600))h"
        case ..<604_800: return "\(Int(seconds / 86_400))d"
        default: return date.formatted(.dateTime.day().month(.abbreviated))
        }
    }
}

extension FormatStyle where Self == CompactAge { static var compactAge: CompactAge { CompactAge() } }

struct StatusBanner: View {
    let status: EnvironmentStatus

    var body: some View {
        Label {
            VStack(alignment: .leading) {
                Text(title).font(.footnote)
                if let updatedAt = status.updatedAt {
                    Text("Updated \(updatedAt, format: .relative(presentation: .named))")
                        .font(.caption2)
                        .foregroundStyle(Color(Tokens.foregroundMuted))
                }
            }
        } icon: {
            Image(systemName: symbol).foregroundStyle(Color(Tokens.warningForeground))
        }
        .listRowBackground(RoundedRectangle(cornerRadius: 9).fill(Color(Tokens.warning).opacity(0.6)))
    }

    private var title: String {
        switch status.state {
        case .needsSignIn: "\(status.environment.label): sign in again on iPhone"
        case .failed(let reason): "\(status.environment.label): \(reason)"
        default: "\(status.environment.label) is offline"
        }
    }

    private var symbol: String { status.state == .needsSignIn ? "person.crop.circle.badge.exclamationmark" : "wifi.slash" }
}

struct UnsentRow: View {
    @Environment(WatchModel.self) private var model
    let entry: OutboxEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(entry.text).lineLimit(2)
            OutboxStatus(entry: entry) { model.path = [ConversationID(environment: entry.environment, threadId: $0.threadId)] }
        }
    }
}

struct FilterView: View {
    @Environment(WatchModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Binding var filter: InboxFilter

    var body: some View {
        @Bindable var inbox = model.inbox
        List {
            choice("All threads", isOn: !filter.isActive) { filter = InboxFilter() }
            ForEach(inbox.environments) { environment in
                Section(environment.label) {
                    if inbox.environments.count > 1 {
                        choice("Everything here", isOn: filter == InboxFilter(environment: environment.id)) {
                            filter = InboxFilter(environment: environment.id)
                        }
                    }
                    ForEach(projects(in: environment)) { project in
                        let target = InboxFilter(environment: environment.id, project: project.id)
                        choice(project.title, isOn: filter == target) { filter = target }
                    }
                }
            }
            Section {
                Toggle("Show settled", isOn: $inbox.includesSettled)
                    .onChange(of: inbox.includesSettled) { Task { await model.refresh() } }
            }
        }
        .navigationTitle("Filter")
    }

    /// Only projects that have a thread in the list.
    private func projects(in environment: EnvironmentRef) -> [Project] {
        let used = Set(model.inbox.conversations.filter { $0.environment.id == environment.id }.compactMap(\.thread.projectId))
        return (model.inbox.projects[environment.id] ?? []).filter { used.contains($0.id) }
    }

    private func choice(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            dismiss()
        } label: {
            HStack {
                Text(title).lineLimit(2)
                Spacer()
                if isOn { Image(systemName: "checkmark").foregroundStyle(Color(Tokens.primaryText)) }
            }
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
