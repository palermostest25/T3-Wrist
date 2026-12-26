import Foundation

/// A block of a message. Inline styling inside `text` is left to `AttributedString(markdown:)`.
public enum MarkdownBlock: Sendable, Hashable {
    case text(String)
    case heading(String)
    case listItem(marker: String, text: String, depth: Int)
    case quote(String)
    case code(language: String?, source: String)
    case table([[String]])
    case rule
}

/// Splits a message into blocks. It is lenient: a half-streamed code fence is still a code block.
public enum Markdown {
    public static func blocks(_ source: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var quote: [String] = []
        var table: [[String]] = []

        func flush() {
            if !paragraph.isEmpty { blocks.append(.text(paragraph.joined(separator: "\n"))) }
            if !quote.isEmpty { blocks.append(.quote(quote.joined(separator: "\n"))) }
            if !table.isEmpty { blocks.append(.table(table)) }
            paragraph = []
            quote = []
            table = []
        }

        var lines = source.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)[...]

        while let line = lines.popFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if let fence = fence(trimmed) {
                flush()
                var code: [String] = []
                while let next = lines.popFirst() {
                    let end = next.trimmingCharacters(in: .whitespaces)
                    if end.hasPrefix(fence.marks), end.allSatisfy({ $0 == fence.marks.first }) { break }
                    code.append(next)
                }
                blocks.append(.code(language: fence.language, source: code.joined(separator: "\n")))
            } else if trimmed.isEmpty {
                flush()
            } else if trimmed.hasPrefix("|") && trimmed.count > 1 {
                if table.isEmpty { flush() }
                let cells = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "|"))
                    .split(separator: "|", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                let isDivider = cells.allSatisfy { !$0.isEmpty && $0.allSatisfy { "-: ".contains($0) } }
                if !isDivider { table.append(cells) }
            } else if trimmed.count >= 3, ["-", "*", "_"].contains(where: { mark in trimmed.allSatisfy { String($0) == mark } }) {
                flush()
                blocks.append(.rule)
            } else if let heading = heading(trimmed) {
                flush()
                blocks.append(.heading(heading))
            } else if let item = listItem(line) {
                flush()
                blocks.append(item)
            } else if trimmed.hasPrefix(">") {
                if quote.isEmpty { flush() }
                quote.append(trimmed.dropFirst().trimmingCharacters(in: .whitespaces))
            } else if paragraph.isEmpty, quote.isEmpty, table.isEmpty, line.hasPrefix("  "),
                case .listItem(let marker, let text, let depth)? = blocks.last
            {
                blocks[blocks.count - 1] = .listItem(marker: marker, text: text + "\n" + trimmed, depth: depth)
            } else {
                if !quote.isEmpty || !table.isEmpty { flush() }
                paragraph.append(trimmed)
            }
        }
        flush()
        return blocks
    }

    /// One line of plain text, for list previews, notifications and accessibility.
    public static func plainText(_ source: String, limit: Int = 160) -> String {
        spoken(source).replacingOccurrences(of: "\n", with: " ").prefixAtWord(limit)
    }

    /// What to read aloud: prose only. Code and tables are named, not spelled out.
    public static func spoken(_ source: String) -> String {
        blocks(source).compactMap { block -> String? in
            switch block {
            case .text(let text), .heading(let text), .quote(let text), .listItem(_, let text, _): return stripInline(text)
            case .code: return "Code block."
            case .table: return "Table."
            case .rule: return nil
            }
        }
        .filter { !$0.isEmpty }
        .joined(separator: "\n")
    }

    static func stripInline(_ text: String) -> String {
        var result = text.replacing(/!?\[([^\]]*)\]\([^)]*\)/) { String($0.output.1) }
        result = result.replacing(/`+([^`]*)`+/) { String($0.output.1) }
        result = result.replacing(/\*\*|__|~~/, with: "")
        result = result.replacing(/(^|\s)[*_]([^*_\n]+)[*_]/) { "\($0.output.1)\($0.output.2)" }
        return result
    }

    private static func fence(_ line: String) -> (marks: String, language: String?)? {
        guard let first = line.first, first == "`" || first == "~" else { return nil }
        let marks = String(line.prefix { $0 == first })
        guard marks.count >= 3 else { return nil }
        let info = line.dropFirst(marks.count)
        // ```inline``` on one line is not a fence.
        guard !info.contains("`") else { return nil }
        let language = info.split(separator: " ").first.map(String.init)
        return (marks, language)
    }

    private static func heading(_ line: String) -> String? {
        let level = line.prefix { $0 == "#" }.count
        guard (1...6).contains(level), line.dropFirst(level).first == " " else { return nil }
        return line.dropFirst(level).trimmingCharacters(in: .whitespaces)
    }

    private static func listItem(_ line: String) -> MarkdownBlock? {
        let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let body = line.trimmingCharacters(in: .whitespaces)
        let depth = min(indent / 2, 3)
        for bullet in ["- [ ] ", "- [x] ", "- [X] "] where body.hasPrefix(bullet) {
            return .listItem(marker: bullet == "- [ ] " ? "☐" : "☑", text: String(body.dropFirst(6)), depth: depth)
        }
        for bullet in ["- ", "* ", "+ "] where body.hasPrefix(bullet) {
            return .listItem(marker: "•", text: String(body.dropFirst(2)), depth: depth)
        }
        let digits = body.prefix { $0.isASCII && $0.isNumber }
        let rest = body.dropFirst(digits.count)
        if !digits.isEmpty, digits.count <= 3, rest.hasPrefix(". ") || rest.hasPrefix(") ") {
            return .listItem(marker: "\(digits).", text: String(rest.dropFirst(2)), depth: depth)
        }
        return nil
    }
}

extension String {
    func prefixAtWord(_ limit: Int) -> String {
        guard count > limit else { return self }
        let cut = prefix(limit)
        let end = cut.lastIndex(of: " ") ?? cut.endIndex
        return cut[..<end].trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
}
