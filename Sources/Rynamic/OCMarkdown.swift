import AppKit
import SwiftUI

/// Small Markdown renderer for agent replies: headings, lists, tables, code blocks, quotes,
/// rules and paragraphs. Inline styles (bold, italic, `code`, links) use AttributedString.
struct OCMarkdownView: View {
    let text: String
    let fg: Color
    var big = false
    @AppStorage("codeTheme") private var codeTheme = "rynamic"

    private var base: CGFloat { big ? 14.5 : 12.5 }
    private var bodyFont: Font { big ? .system(size: base, design: .serif) : .system(size: base) }

    var body: some View {
        VStack(alignment: .leading, spacing: big ? 9 : 6) {
            ForEach(Array(MDBlock.parse(text).enumerated()), id: \.offset) { _, b in block(b) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    @ViewBuilder private func block(_ b: MDBlock) -> some View {
        switch b {
        case .heading(let level, let t):
            Text(inline(t))
                .font(.system(size: base + CGFloat(max(0, 4 - level)) * (big ? 2.5 : 1.5), weight: .bold))
                .foregroundStyle(fg)
                .padding(.top, big ? 4 : 2)
        case .paragraph(let t):
            Text(inline(t)).font(bodyFont).lineSpacing(big ? 4 : 1.5).foregroundStyle(fg.opacity(0.92))
                .fixedSize(horizontal: false, vertical: true)
        case .list(let items, let ordered):
            VStack(alignment: .leading, spacing: big ? 4 : 3) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(ordered ? "\(i + 1)." : "•").font(bodyFont.monospacedDigit())
                            .foregroundStyle(fg.opacity(0.55))
                            .frame(minWidth: ordered ? base * 1.2 : base * 0.6, alignment: .trailing)
                        Text(inline(item.text)).font(bodyFont).lineSpacing(big ? 3 : 1)
                            .foregroundStyle(fg.opacity(0.92))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, CGFloat(item.indent) * base)
                }
            }
        case .code(let lang, let code):
            VStack(alignment: .leading, spacing: 0) {
                let theme = CodeTheme.named(codeTheme)
                HStack {
                    Text(lang.isEmpty ? "code" : lang).font(.system(size: base - 2.5, weight: .semibold))
                        .foregroundStyle(theme.textColor(fg).opacity(0.9))
                    Spacer()
                    OCCopyButton(text: code, fg: theme.textColor(fg), size: base - 3)
                }
                .padding(.horizontal, 10).padding(.top, 6)
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(OCSyntax.highlight(code, lang: lang, theme: theme, fg: fg))
                        .font(.system(size: base - 1.5, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(CodeTheme.named(codeTheme).backgroundColor(fg)))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(fg.opacity(0.08), lineWidth: 1))
        case .table(let header, let rows):
            table(header, rows)
        case .quote(let t):
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 1).fill(fg).frame(width: 3)
                Text(inline(t)).font(bodyFont.italic()).foregroundStyle(fg.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .rule:
            Rectangle().fill(fg.opacity(0.15)).frame(height: 1).padding(.vertical, 2)
        }
    }

    private func table(_ header: [String], _ rows: [[String]]) -> some View {
        let cols = max(header.count, rows.map(\.count).max() ?? 0)
        let cellFont = Font.system(size: base - 1)
        return ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(0..<cols, id: \.self) { c in
                        Text(inline(c < header.count ? header[c] : "")).font(cellFont.weight(.semibold))
                            .foregroundStyle(fg)
                            .padding(.horizontal, 9).padding(.vertical, 6)
                            .frame(maxWidth: 320, alignment: .leading)
                    }
                }
                .background(fg.opacity(0.1))
                ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                    GridRow {
                        ForEach(0..<cols, id: \.self) { c in
                            Text(inline(c < row.count ? row[c] : "")).font(cellFont)
                                .foregroundStyle(fg.opacity(0.9))
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 9).padding(.vertical, 6)
                                .frame(maxWidth: 320, alignment: .leading)
                        }
                    }
                    .background(fg.opacity(i % 2 == 1 ? 0.04 : 0))
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(fg.opacity(0.15), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private func inline(_ s: String) -> AttributedString {
        var a = (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
        // Inline code: monospaced with a faint background.
        for run in a.runs where run.inlinePresentationIntent?.contains(.code) == true {
            a[run.range].font = .system(size: base - 1, design: .monospaced)
            a[run.range].backgroundColor = fg.opacity(0.12)
        }
        return a
    }
}

enum MDBlock {
    struct Item { let text: String; let indent: Int }
    case heading(Int, String)
    case paragraph(String)
    case list([Item], ordered: Bool)
    case code(String, String)
    case table([String], [[String]])
    case quote(String)
    case rule

    static func parse(_ text: String) -> [MDBlock] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var out: [MDBlock] = []
        var para: [String] = []
        var i = 0

        func flush() {
            if !para.isEmpty { out.append(.paragraph(para.joined(separator: "\n"))); para = [] }
        }
        func cells(_ l: String) -> [String] {
            var t = l.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("|") { t.removeFirst() }
            if t.hasSuffix("|") { t.removeLast() }
            return t.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        func isSeparator(_ l: String) -> Bool {
            let t = l.trimmingCharacters(in: .whitespaces)
            return t.contains("-") && t.allSatisfy { "|-: ".contains($0) }
        }
        func listMatch(_ l: String) -> (indent: Int, ordered: Bool, text: String)? {
            let indent = l.prefix { $0 == " " }.count / 2
            let t = l.trimmingCharacters(in: .whitespaces)
            for m in ["- ", "* ", "+ "] where t.hasPrefix(m) { return (indent, false, String(t.dropFirst(2))) }
            if let r = t.range(of: #"^\d+[.)] "#, options: .regularExpression) {
                return (indent, true, String(t[r.upperBound...]))
            }
            return nil
        }

        while i < lines.count {
            let line = lines[i]
            let t = line.trimmingCharacters(in: .whitespaces)

            if t.hasPrefix("```") {
                flush()
                let lang = String(t.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(lines[i]); i += 1
                }
                out.append(.code(lang, code.joined(separator: "\n")))
                i += 1
                continue
            }
            if t.isEmpty { flush(); i += 1; continue }
            if t.hasPrefix("#"), let sp = t.firstIndex(of: " "), t[..<sp].allSatisfy({ $0 == "#" }) {
                flush()
                out.append(.heading(t.distance(from: t.startIndex, to: sp), String(t[sp...]).trimmingCharacters(in: .whitespaces)))
                i += 1; continue
            }
            if t == "---" || t == "***" || t == "___" { flush(); out.append(.rule); i += 1; continue }
            if t.hasPrefix("|"), i + 1 < lines.count, isSeparator(lines[i + 1]) {
                flush()
                let header = cells(t)
                var rows: [[String]] = []
                i += 2
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    rows.append(cells(lines[i])); i += 1
                }
                out.append(.table(header, rows))
                continue
            }
            if t.hasPrefix(">") {
                flush()
                var q: [String] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    q.append(String(lines[i].trimmingCharacters(in: .whitespaces).dropFirst()).trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                out.append(.quote(q.joined(separator: "\n")))
                continue
            }
            if let first = listMatch(line) {
                flush()
                var items: [Item] = [Item(text: first.text, indent: first.indent)]
                i += 1
                while i < lines.count {
                    if let m = listMatch(lines[i]) {
                        items.append(Item(text: m.text, indent: m.indent)); i += 1
                    } else if !lines[i].trimmingCharacters(in: .whitespaces).isEmpty, lines[i].hasPrefix("  "), let last = items.popLast() {
                        // Continuation line of the previous item.
                        items.append(Item(text: last.text + " " + lines[i].trimmingCharacters(in: .whitespaces), indent: last.indent)); i += 1
                    } else { break }
                }
                out.append(.list(items, ordered: first.ordered))
                continue
            }
            para.append(line)
            i += 1
        }
        flush()
        return out
    }
}


/// "Copy" that turns into "Copied" for a moment.
struct OCCopyButton: View {
    let text: String
    let fg: Color
    var size: CGFloat = 10
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                Text(copied ? "Copied" : "Copy")
            }
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(fg.opacity(copied ? 0.9 : 0.55))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Copy to clipboard")
    }
}
