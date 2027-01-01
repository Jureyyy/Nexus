import SwiftUI

extension VerticalAlignment {
    private enum AnswerLine: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat {
            // The waiting indicator and the logo both occupy a 24 pt box.
            min(12, context.height / 2)
        }
    }
    static let answerLine = VerticalAlignment(AnswerLine.self)
}

/// Local-only rendering: keep the original source for copy, sharing and history.
/// Foundation resolves inline emphasis, links and code. SwiftUI lays out blocks.
struct MarkdownAnswer: View {
    private enum Block {
        case heading(Int, String)
        case text(String)
        case item(String, String, Int)
        case quote(String)
        case code(String, String)
        case table([[String]])
        case rule

        var startsWithText: Bool {
            switch self {
            case .heading, .text, .item, .quote: return true
            case .code, .table, .rule: return false
            }
        }
    }

    private let blocks: [Block]

    init(_ source: String) {
        blocks = Self.parse(source)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(blocks.indices, id: \.self) { index in
                if index == 0 && blocks[index].startsWithText {
                    render(blocks[index])
                        .alignmentGuide(.answerLine) { size in
                            // Subtract the baseline span to isolate one line, even as text streams in.
                            let span = size[.lastTextBaseline] - size[.firstTextBaseline]
                            return (size.height - span) / 2
                        }
                } else {
                    render(blocks[index])
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
        .environment(\.openURL, OpenURLAction { url in
            switch url.scheme?.lowercased() {
            case "https", "http", "mailto": return .systemAction
            default: return .discarded
            }
        })
    }

    private func inline(_ source: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard let value = try? AttributedString(markdown: source, options: options) else {
            return Text(verbatim: source)
        }
        return Text(value)
    }

    @ViewBuilder
    private func render(_ block: Block) -> some View {
        switch block {
        case let .heading(level, title):
            inline(title).font(level == 1 ? .title2 : level == 2 ? .title3 : .headline)
                .bold().accessibilityAddTraits(.isHeader)
        case let .text(value):
            inline(value).lineSpacing(3)
        case let .item(marker, value, indent):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(verbatim: marker).foregroundStyle(.secondary).fixedSize()
                inline(value).lineSpacing(2)
            }.padding(.leading, CGFloat(indent) * 10)
        case let .quote(value):
            inline(value).foregroundStyle(.secondary).padding(.leading, 12)
                .overlay(alignment: .leading) {
                    Capsule().fill(.secondary.opacity(0.45)).frame(width: 3)
                }
        case let .code(language, code):
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(verbatim: language).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button { UIPasteboard.general.string = code } label: {
                        Image(systemName: "doc.on.doc").frame(width: 32,height: 28)
                    }.accessibilityLabel("复制代码")
                }
                ScrollView(.horizontal) {
                    Text(verbatim: code).font(.system(.footnote, design: .monospaced)).fixedSize()
                }
            }.padding(12).background(.primary.opacity(0.055), in: .rect(cornerRadius: 12))
        case let .table(rows):
            AnswerTable(rows: rows, cell: inline)
        case .rule:
            Divider()
        }
    }

    private static func cells(_ line: String) -> [String] {
        var value = line.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("|") { value.removeFirst() }
        if value.hasSuffix("|") { value.removeLast() }
        return value.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func tableDivider(_ line: String) -> Bool {
        guard line.contains("|") else { return false }
        let row = cells(line)
        return row.count >= 2 && row.allSatisfy { cell in
            let dashes = cell.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            return dashes.count >= 3 && dashes.allSatisfy { $0 == "-" }
        }
    }

    private static func parse(_ source: String) -> [Block] {
        let lines = source.replacingOccurrences(of: "\r\n",with: "\n").components(separatedBy: "\n")
        var blocks: [Block] = []
        var paragraph: [String] = []
        var i = 0
        func flush() {
            if !paragraph.isEmpty {
                blocks.append(.text(paragraph.joined(separator: "\n")))
                paragraph.removeAll(keepingCapacity: true)
            }
        }
        while i < lines.count {
            let raw = lines[i]
            let line = raw.trimmingCharacters(in: .whitespaces)
            i += 1
            if line.isEmpty { flush(); continue }
            let fence = String(line.prefix { $0 == line.first })
            if fence.count >= 3 && (fence.first == "~" || fence.first == "\u{60}") {
                flush()
                let language = String(line.dropFirst(fence.count)).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                while i < lines.count {
                    let value = lines[i]
                    i += 1
                    if value.trimmingCharacters(in: .whitespaces).hasPrefix(fence) { break }
                    code.append(value)
                }
                blocks.append(.code(language,code.joined(separator: "\n")))
            } else if line.contains("|"), i < lines.count, tableDivider(lines[i]) {
                flush()
                var rows = [cells(line)]
                i += 1
                while i < lines.count, lines[i].contains("|") {
                    rows.append(cells(lines[i]))
                    i += 1
                }
                blocks.append(.table(rows))
            } else if fence.count >= 3, fence.count == line.count,
                      let first = line.first, "-*_".contains(first) {
                flush()
                blocks.append(.rule)
            } else if line.hasPrefix(">") {
                flush()
                blocks.append(.quote(String(line.dropFirst()).trimmingCharacters(in: .whitespaces)))
            } else if let space = line.firstIndex(where: { $0.isWhitespace }) {
                let prefix = String(line[..<space])
                let body = String(line[space...]).trimmingCharacters(in: .whitespaces)
                if prefix.count <= 6 && prefix.allSatisfy({ $0 == "#" }) {
                    flush()
                    blocks.append(.heading(prefix.count,body))
                } else if ["-","*","+"].contains(prefix) ||
                            ((prefix.last == "." || prefix.last == ")") && Int(prefix.dropLast()) != nil) {
                    flush()
                    let marker = prefix.count == 1 ? "•" : prefix
                    let indent = min(3,raw.prefix(while: { $0.isWhitespace }).count / 2)
                    blocks.append(.item(marker,body,indent))
                } else { paragraph.append(line) }
            } else { paragraph.append(line) }
        }
        flush()
        return blocks
    }
}

/// Resolve column widths before measuring text so each row grows with its tallest cell.
private struct AnswerTable: View {
    let rows: [[String]]
    let cell: (String) -> Text
    @State private var viewport: CGFloat = 300
    @ScaledMetric(relativeTo: .subheadline) private var labelWidth: CGFloat = 100
    @ScaledMetric(relativeTo: .subheadline) private var bodyWidth: CGFloat = 180

    private var widths: [CGFloat] {
        let count = rows.map(\.count).max() ?? 0
        guard count > 1 else { return [viewport] }
        if count == 2 {
            let first = max(labelWidth, floor(viewport * 0.34))
            return [first, max(bodyWidth, viewport - first)]
        }
        return (0..<count).map { col in
            let length = rows.map { col < $0.count ? $0[col].count : 0 }.max() ?? 0
            return max(viewport / CGFloat(count), length > 8 ? bodyWidth : labelWidth)
        }
    }

    var body: some View {
        let columns = widths
        ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows.indices, id: \.self) { row in
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(columns.indices, id: \.self) { col in
                            cell(col < rows[row].count ? rows[row][col] : "")
                                .fontWeight(row == 0 ? .semibold : .regular)
                                .lineLimit(nil).lineSpacing(4)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 10)
                                .frame(width: columns[col], alignment: .leading)
                        }
                    }
                    .padding(.vertical, 11)
                    .background(.primary.opacity(row == 0 ? 0.08 : row.isMultiple(of: 2) ? 0.04 : 0))
                }
            }
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            if width > 0 { viewport = width }
        }
    }
}
