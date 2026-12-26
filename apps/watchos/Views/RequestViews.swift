import DesignSystem
import SwiftUI
import T3Models
import WatchKit
import WristCore

struct QuestionCard: View {
    let store: ConversationStore
    let request: PendingRequest
    @State private var draft = AnswerDraft()
    @State private var isSending = false
    @State private var notice: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(request.questions) { question in
                VStack(alignment: .leading, spacing: 5) {
                    if !question.header.isEmpty { Text(question.header).font(.caption).foregroundStyle(Color(Tokens.warningForeground)) }
                    Text(question.question).fontWeight(.medium)
                    ForEach(question.options) { option(for: $0, in: question) }
                    if question.allowCustomAnswer != false {
                        TextField(question.options.isEmpty ? "Answer" : "Other", text: customAnswer(for: question))
                    }
                }
            }
            if let notice { Text(notice).font(.footnote).foregroundStyle(Color(Tokens.warningForeground)) }
            Button(isSending ? "Sending…" : "Answer") { Task { await send() } }
                .buttonStyle(.borderedProminent)
                .tint(Color(Tokens.primary))
                .disabled(isSending || draft.answers(to: request.questions) == nil)
        }
        .padding(10)
        .background(Color(Tokens.card), in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color(Tokens.warningForeground).opacity(0.32)) }
    }

    private func option(for option: PendingQuestion.Option, in question: PendingQuestion) -> some View {
        let isSelected = draft.isSelected(option, in: question)
        let symbol =
            question.multiSelect == true
            ? (isSelected ? "checkmark.square.fill" : "square") : (isSelected ? "largecircle.fill.circle" : "circle")
        return Button {
            draft.toggle(option, in: question)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: symbol).foregroundStyle(Color(isSelected ? Tokens.primaryText : Tokens.foregroundMuted))
                VStack(alignment: .leading, spacing: 1) {
                    Text(option.label)
                    if !option.description.isEmpty {
                        Text(option.description).font(.caption2).foregroundStyle(Color(Tokens.foregroundMuted))
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 36)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func customAnswer(for question: PendingQuestion) -> Binding<String> {
        Binding(get: { draft.custom[question.id] ?? "" }, set: { draft.custom[question.id] = $0 })
    }

    private func send() async {
        guard let answers = draft.answers(to: request.questions) else { return }
        isSending = true
        defer { isSending = false }
        do {
            switch try await store.answer(request, answers) {
            case .answered: WKInterfaceDevice.current().play(.success)
            case .alreadyResolved: WKInterfaceDevice.current().play(.retry)
            }
        } catch {
            notice = "Not answered. \(error.localizedDescription)"
            WKInterfaceDevice.current().play(.failure)
        }
    }
}

/// T3 Code does not let outside apps answer approvals, so this explains one and says where to go.
struct ApprovalCard: View {
    let approval: TimelineItem?
    let provider: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("\(provider.map(ProviderBadge.name(for:)) ?? "The agent") needs approval", systemImage: "hand.raised.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color(Tokens.warningForeground))
            if let title = approval?.title, !title.isEmpty { Text(title) }
            if let text = approval?.text, !text.isEmpty, text != approval?.title {
                Text(text).font(.system(.caption, design: .monospaced)).lineLimit(8)
            }
            Text("Allow or deny it in T3 Code on your phone or computer.").font(.footnote).foregroundStyle(Color(Tokens.foregroundMuted))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(Tokens.card), in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color(Tokens.warningForeground).opacity(0.32)) }
        .accessibilityElement(children: .combine)
    }
}
