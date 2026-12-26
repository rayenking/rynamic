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
    /// Longest line of text: wide islands keep paragraphs readable (code and tables use the full width).
    private var measure: CGFloat { big ? .infinity : 562 }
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
                .frame(maxWidth: measure, alignment: .leading)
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
            .frame(maxWidth: measure, alignment: .leading)
        case .code(let lang, let code):
            OCCodeBlock(code: code, lang: lang, theme: CodeTheme.named(codeTheme), fg: fg, size: base - 1.5)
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
    var icon = true
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
        } label: {
            HStack(spacing: 4) {
                if icon || copied { Image(systemName: copied ? "checkmark" : "doc.on.doc") }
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

/// A fenced code block: line numbers, a hairline border, a Copy chip in the corner,
/// and green / red rows for added / removed lines in diffs.
struct OCCodeBlock: View {
    let code: String
    let lang: String
    let theme: CodeTheme
    let fg: Color
    var size: CGFloat = 11
    /// Diffs only: the language of the changed file, for syntax colors inside each line.
    var syntax: String = ""
    /// false: the gutter shows only +/- markers (tool diffs carry no real line numbers).
    var numbered = true
    /// Inside another card (tool rows): no border, corners or Copy chip of its own.
    var embedded = false

    private enum Kind { case plain, added, removed }
    private struct Row { let number: String; let kind: Kind; let text: AttributedString }

    private var isDiff: Bool { ["diff", "patch"].contains(lang.lowercased()) }
    private var rowHeight: CGFloat { (size * 1.75).rounded() }

    private var rows: [Row] {
        var src = code
        while src.hasSuffix("\n") { src.removeLast() }
        let lines = src.components(separatedBy: "\n")
        if isDiff {
            // The +/- marker moves into the gutter; added and context lines are numbered.
            var n = 0
            return lines.map { line in
                let kind: Kind = line.hasPrefix("+") && !line.hasPrefix("+++") ? .added
                    : line.hasPrefix("-") && !line.hasPrefix("---") ? .removed : .plain
                var body = kind == .plain ? line : String(line.dropFirst())
                if !numbered, kind != .plain, body.hasPrefix(" ") { body.removeFirst() }
                if kind != .removed { n += 1 }
                var a: AttributedString
                if syntax.isEmpty {
                    a = AttributedString(body.isEmpty ? " " : body)
                    a.foregroundColor = theme.textColor(fg)
                } else {
                    a = body.isEmpty ? AttributedString(" ") : OCSyntax.highlight(body, lang: syntax, theme: theme, fg: fg)
                }
                let num = kind == .added ? "+" : kind == .removed ? "\u{2212}" : numbered ? "\(n)" : ""
                return Row(number: num, kind: kind, text: a)
            }
        }
        // Highlight the whole block once (so multi-line comments and strings stay colored), then split.
        let full = OCSyntax.highlight(src, lang: lang, theme: theme, fg: fg)
        var out: [Row] = [], start = full.startIndex, i = 1
        var idx = full.startIndex
        while idx < full.endIndex {
            if full.characters[idx] == "\n" {
                out.append(Row(number: "\(i)", kind: .plain, text: line(full[start..<idx]))); i += 1
                start = full.characters.index(after: idx)
            }
            idx = full.characters.index(after: idx)
        }
        out.append(Row(number: "\(i)", kind: .plain, text: line(full[start..<full.endIndex])))
        return out
    }

    private func line(_ s: AttributedSubstring) -> AttributedString {
        s.characters.isEmpty ? AttributedString(" ") : AttributedString(s)
    }

    private func tint(_ k: Kind) -> Color {
        switch k {
        case .added:
            if let t = theme.additionTint { return t }
            return IslandColors.green.opacity(theme.isLight ? 0.2 : 0.22)
        case .removed:
            if let t = theme.removalTint { return t }
            return Color(red: 0.88, green: 0.36, blue: 0.36).opacity(theme.isLight ? 0.16 : 0.2)
        case .plain: return .clear
        }
    }

    var body: some View {
        let rows = rows
        let text = theme.textColor(fg)
        let gutter = numbered ? max(2, rows.last?.number.count ?? 2) : 1
        let font = Font.system(size: size, design: .monospaced)
        HStack(alignment: .top, spacing: 0) {
            // Gutter
            VStack(alignment: .trailing, spacing: 0) {
                ForEach(rows.indices, id: \.self) { i in
                    Text(rows[i].number).font(font).foregroundStyle(text.opacity(0.45))
                        .frame(height: rowHeight)
                }
            }
            .frame(width: CGFloat(gutter) * size * 0.62 + 6, alignment: .trailing)
            .padding(.leading, 12).padding(.trailing, 14)
            // Code scrolls sideways; the gutter stays.
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(rows.indices, id: \.self) { i in
                        Text(rows[i].text).font(font).fixedSize().frame(height: rowHeight, alignment: .leading)
                    }
                }
                .padding(.trailing, 56)
                .textSelection(.enabled)
            }
        }
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .top) {
            // Full-width row tints, behind both the gutter and the code.
            VStack(spacing: 0) {
                ForEach(rows.indices, id: \.self) { i in tint(rows[i].kind).frame(height: rowHeight) }
            }
            .padding(.vertical, 9)
        }
        .overlay(alignment: .topTrailing) {
            if !embedded {
            OCCopyButton(text: code, fg: text, size: size - 2.5, icon: false)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(text.opacity(0.08)))
                .padding(6)
                .help(lang.isEmpty ? "Copy" : "Copy \(lang)")
            }
        }
        .background(theme.backgroundColor(fg))
        .clipShape(RoundedRectangle(cornerRadius: embedded ? 0 : 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(text.opacity(embedded ? 0 : 0.14), lineWidth: 1))
    }
}
