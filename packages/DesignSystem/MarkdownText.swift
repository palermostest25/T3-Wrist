#if canImport(SwiftUI) && !os(macOS)
    import SwiftUI
    import T3Models

    /// Renders a message. Code stays folded until it is tapped, so prose keeps the screen.
    ///
    /// Message text is untrusted. Links are shown but never opened from the watch.
    public struct MarkdownText: View {
        private let blocks: [MarkdownBlock]

        public init(_ source: String) { blocks = Markdown.blocks(source) }

        public var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in view(for: block) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            #if os(watchOS)
                .environment(\.openURL, OpenURLAction { _ in .discarded })
            #endif
        }

        @ViewBuilder private func view(for block: MarkdownBlock) -> some View {
            switch block {
            case .text(let text): Text(Self.inline(text))
            case .heading(let text): Text(Self.inline(text)).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
            case .listItem(let marker, let text, let depth):
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(marker).foregroundStyle(Color(Tokens.foregroundMuted)).monospacedDigit()
                    Text(Self.inline(text))
                }
                .padding(.leading, CGFloat(depth) * 8)
                .accessibilityElement(children: .combine)
            case .quote(let text):
                Text(Self.inline(text))
                    .foregroundStyle(Color(Tokens.foregroundMuted))
                    .padding(.leading, 8)
                    .overlay(alignment: .leading) { Capsule().fill(Color(Tokens.groupedCard)).frame(width: 2.5) }
            case .code(let language, let source): CodeBlock(language: language, source: source)
            case .table(let rows): TableBlock(rows: rows)
            case .rule: Divider()
            }
        }

        static func inline(_ text: String) -> AttributedString {
            let options = AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
            return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        }
    }

    struct Disclosure<Content: View>: View {
        let title: String
        let symbol: String
        @ViewBuilder let content: () -> Content
        @State private var isOpen = false

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    withAnimation(.snappy(duration: 0.2)) { isOpen.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: symbol).imageScale(.small)
                        Text(title).lineLimit(1)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").imageScale(.small).rotationEffect(.degrees(isOpen ? 90 : 0))
                    }
                    .font(.caption)
                    .foregroundStyle(Color(Tokens.foregroundMuted))
                    .frame(minHeight: 28)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
                if isOpen { content() }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(Color(Tokens.card), in: .rect(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Color(Tokens.groupedCard)) }
        }
    }

    struct CodeBlock: View {
        let language: String?
        let source: String

        var body: some View {
            let count = source.split(separator: "\n", omittingEmptySubsequences: false).count
            if count <= 3, source.count <= 160 {
                code.padding(8).background(Color(Tokens.card), in: .rect(cornerRadius: 9))
            } else {
                Disclosure(title: "\(language ?? "Code") · \(count) lines", symbol: "chevron.left.forwardslash.chevron.right") {
                    code.padding(.bottom, 6)
                }
            }
        }

        private var code: some View {
            Text(source.count > 4_000 ? String(source.prefix(4_000)) + "\n…" : source)
                .font(.system(.caption2, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// A phone table does not fit a watch, so each row reads as "header: value" lines.
    struct TableBlock: View {
        let rows: [[String]]

        var body: some View {
            Disclosure(title: "Table · \(max(rows.count - 1, 0)) \(rows.count == 2 ? "row" : "rows")", symbol: "tablecells") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(rows.dropFirst().enumerated()), id: \.offset) { _, row in
                        VStack(alignment: .leading, spacing: 1) {
                            ForEach(Array(row.enumerated()), id: \.offset) { column, value in
                                let header = rows.first.flatMap { column < $0.count ? $0[column] : nil } ?? ""
                                Text("\(Text(MarkdownText.inline(header)).foregroundStyle(Color(Tokens.foregroundMuted))) \(Text(MarkdownText.inline(value)))")
                            }
                        }
                    }
                }
                .font(.caption)
                .padding(.bottom, 6)
            }
        }
    }
#endif
