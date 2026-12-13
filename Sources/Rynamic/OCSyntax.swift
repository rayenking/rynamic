import SwiftUI

/// Color themes for code blocks in the Code tab ("codeTheme" setting).
struct CodeTheme: Identifiable, Equatable {
    let id: String
    let name: String
    /// nil: follow the island (translucent foreground on the island color).
    let background: UInt32?
    let text: UInt32?
    let keyword: UInt32
    let string: UInt32
    let comment: UInt32
    let number: UInt32
    let type: UInt32
    let function: UInt32

    static let all: [CodeTheme] = [
        .init(id: "rynamic", name: "Rynamic", background: nil, text: nil,
              keyword: 0xFF7AB6, string: 0x8CF0A8, comment: 0x000000, number: 0xFFC56B, type: 0x7FD8FF, function: 0xC6A8FF),
        // Santoryu: lilac types and keywords, sky-blue names, terracotta strings and numbers.
        .init(id: "santoryu", name: "Santoryu", background: 0x1A241D, text: 0xF2F0E8,
              keyword: 0xBBA1D8, string: 0xE5AD91, comment: 0x99A99A, number: 0xE5AD91, type: 0xBBA1D8, function: 0x97C7E0),
        .init(id: "santoryu-light", name: "Santoryu Light", background: 0xF0F2E9, text: 0x202D23,
              keyword: 0x714796, string: 0x965024, comment: 0x5D6D59, number: 0x965024, type: 0x714796, function: 0x285F8A),
        .init(id: "monokai", name: "Monokai", background: 0x272822, text: 0xF8F8F2,
              keyword: 0xF92672, string: 0xE6DB74, comment: 0x75715E, number: 0xAE81FF, type: 0x66D9EF, function: 0xA6E22E),
        .init(id: "dracula", name: "Dracula", background: 0x282A36, text: 0xF8F8F2,
              keyword: 0xFF79C6, string: 0xF1FA8C, comment: 0x6272A4, number: 0xBD93F9, type: 0x8BE9FD, function: 0x50FA7B),
        .init(id: "onedark", name: "One Dark", background: 0x282C34, text: 0xABB2BF,
              keyword: 0xC678DD, string: 0x98C379, comment: 0x5C6370, number: 0xD19A66, type: 0xE5C07B, function: 0x61AFEF),
        .init(id: "github", name: "GitHub Dark", background: 0x0D1117, text: 0xE6EDF3,
              keyword: 0xFF7B72, string: 0xA5D6FF, comment: 0x8B949E, number: 0x79C0FF, type: 0xFFA657, function: 0xD2A8FF),
        .init(id: "nord", name: "Nord", background: 0x2E3440, text: 0xD8DEE9,
              keyword: 0x81A1C1, string: 0xA3BE8C, comment: 0x616E88, number: 0xB48EAD, type: 0x8FBCBB, function: 0x88C0D0),
        .init(id: "tokyonight", name: "Tokyo Night", background: 0x1A1B26, text: 0xC0CAF5,
              keyword: 0xBB9AF7, string: 0x9ECE6A, comment: 0x565F89, number: 0xFF9E64, type: 0x2AC3DE, function: 0x7AA2F7),
        .init(id: "solarized", name: "Solarized Dark", background: 0x002B36, text: 0x93A1A1,
              keyword: 0x859900, string: 0x2AA198, comment: 0x586E75, number: 0xD33682, type: 0xB58900, function: 0x268BD2),
        .init(id: "catppuccin", name: "Catppuccin", background: 0x1E1E2E, text: 0xCDD6F4,
              keyword: 0xCBA6F7, string: 0xA6E3A1, comment: 0x6C7086, number: 0xFAB387, type: 0xF9E2AF, function: 0x89B4FA),
    ]

    static func named(_ id: String) -> CodeTheme { all.first { $0.id == id } ?? all[0] }

    static func color(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }

    /// Row tints for added / removed diff lines: the theme's own when it has them.
    var additionTint: Color? {
        switch id {
        case "santoryu": return Self.color(0x30482C)
        case "santoryu-light": return Self.color(0xDCEBCF)
        default: return nil
        }
    }

    var removalTint: Color? {
        switch id {
        case "santoryu": return Self.color(0x4A2C2F)
        case "santoryu-light": return Self.color(0xF1DCD8)
        default: return nil
        }
    }

    /// Light background: decides how strong diff tints are.
    var isLight: Bool {
        guard let b = background else { return false }
        let r = Double((b >> 16) & 255), g = Double((b >> 8) & 255), bl = Double(b & 255)
        return (0.2126 * r + 0.7152 * g + 0.0722 * bl) / 255 > 0.6
    }

    func textColor(_ fg: Color) -> Color { text.map(Self.color) ?? fg.opacity(0.9) }
    func backgroundColor(_ fg: Color) -> Color { background.map(Self.color) ?? fg.opacity(0.07) }
    func commentColor(_ fg: Color) -> Color { id == "rynamic" ? fg.opacity(0.45) : Self.color(comment) }
}

/// A small language-agnostic highlighter: comments, strings, numbers, keywords, types, calls.
enum OCSyntax {
    private static let keywords: Set<String> = [
        // C family, Swift, Rust, Go, JS/TS, Java, Kotlin
        "if", "else", "for", "while", "do", "switch", "case", "default", "break", "continue", "return", "func",
        "function", "fn", "def", "class", "struct", "enum", "interface", "protocol", "extension", "impl", "trait",
        "let", "var", "const", "static", "final", "public", "private", "protected", "internal", "fileprivate", "open",
        "import", "from", "export", "package", "use", "mod", "crate", "pub", "mut", "ref", "async", "await", "try",
        "catch", "throw", "throws", "finally", "guard", "defer", "in", "is", "as", "new", "delete", "typeof",
        "instanceof", "void", "null", "nil", "none", "true", "false", "self", "this", "super", "init", "override",
        "where", "match", "loop", "yield", "lambda", "with", "pass", "raise", "except", "and", "or", "not", "elif",
        "then", "fi", "done", "esac", "local", "echo", "export", "type", "go", "chan", "select", "map", "range",
        "unsafe", "extern", "dyn", "move", "some", "any", "inout", "mutating", "weak", "unowned", "lazy",
        "end", "begin", "module", "require", "nonlocal", "global", "assert", "union", "typedef", "sizeof", "goto",
        "True", "False", "None", "undefined", "readonly", "abstract", "implements", "extends", "val", "object",
        "when", "fun", "data", "sealed", "companion", "suspend",
    ]

    enum Kind { case plain, keyword, string, comment, number, type, function }

    static func highlight(_ code: String, lang: String, theme: CodeTheme, fg: Color) -> AttributedString {
        let hashComments: Set<String> = ["", "sh", "bash", "zsh", "shell", "console", "python", "py", "ruby", "rb",
                                         "yaml", "yml", "toml", "perl", "r", "make", "makefile", "dockerfile", "conf", "ini"]
        let dashComments: Set<String> = ["lua", "sql", "haskell", "hs"]
        let l = lang.lowercased()
        let useHash = hashComments.contains(l)
        let useDash = dashComments.contains(l)
        let chars = Array(code)
        var out = AttributedString()
        var i = 0
        var buf = ""
        var bufKind = Kind.plain

        let adaptive = theme.id == "rynamic"
        func color(_ k: Kind) -> Color {
            if adaptive {
                // Follows the island: one color, contrast from weight and opacity.
                switch k {
                case .comment: return fg.opacity(0.45)
                case .string: return fg.opacity(0.72)
                case .plain: return fg.opacity(0.88)
                default: return fg
                }
            }
            switch k {
            case .plain: return theme.textColor(fg)
            case .keyword: return CodeTheme.color(theme.keyword)
            case .string: return CodeTheme.color(theme.string)
            case .comment: return theme.commentColor(fg)
            case .number: return CodeTheme.color(theme.number)
            case .type: return CodeTheme.color(theme.type)
            case .function: return CodeTheme.color(theme.function)
            }
        }
        func flush() {
            guard !buf.isEmpty else { return }
            var a = AttributedString(buf)
            a.foregroundColor = color(bufKind)
            if bufKind == .comment { a.inlinePresentationIntent = .emphasized }
            if adaptive, bufKind == .keyword || bufKind == .function { a.inlinePresentationIntent = .stronglyEmphasized }
            out += a
            buf = ""
        }
        func emit(_ s: String, _ k: Kind) {
            if k != bufKind { flush(); bufKind = k }
            buf += s
        }
        func peek(_ o: Int) -> Character? { i + o < chars.count ? chars[i + o] : nil }

        while i < chars.count {
            let c = chars[i]
            // Comments
            if (c == "/" && peek(1) == "/") || (useHash && c == "#") || (useDash && c == "-" && peek(1) == "-") {
                var s = ""
                while i < chars.count, chars[i] != "\n" { s.append(chars[i]); i += 1 }
                emit(s, .comment); continue
            }
            if c == "/" && peek(1) == "*" {
                var s = "/*"; i += 2
                while i < chars.count, !(chars[i] == "*" && peek(1) == "/") { s.append(chars[i]); i += 1 }
                if i < chars.count { s += "*/"; i += 2 }
                emit(s, .comment); continue
            }
            // Strings
            if c == "\"" || c == "'" || c == "`" {
                var s = String(c); i += 1
                while i < chars.count, chars[i] != c, !(chars[i] == "\n" && c != "`") {
                    if chars[i] == "\\", i + 1 < chars.count { s.append(chars[i]); i += 1 }
                    s.append(chars[i]); i += 1
                }
                if i < chars.count, chars[i] == c { s.append(c); i += 1 }
                emit(s, .string); continue
            }
            // Numbers
            if c.isNumber {
                var s = ""
                while i < chars.count, chars[i].isHexDigit || chars[i] == "." || chars[i] == "_" || chars[i] == "x" {
                    s.append(chars[i]); i += 1
                }
                emit(s, .number); continue
            }
            // Words
            if c.isLetter || c == "_" || c == "$" || c == "@" {
                var s = ""
                while i < chars.count, chars[i].isLetter || chars[i].isNumber || chars[i] == "_" || chars[i] == "$" || chars[i] == "@" {
                    s.append(chars[i]); i += 1
                }
                var j = i
                while j < chars.count, chars[j] == " " { j += 1 }
                let kind: Kind
                if keywords.contains(s) { kind = .keyword }
                else if j < chars.count, chars[j] == "(" { kind = .function }
                else if s.first?.isUppercase == true, s.count > 1 { kind = .type }
                else { kind = .plain }
                emit(s, kind); continue
            }
            emit(String(c), .plain)
            i += 1
        }
        flush()
        return out
    }
}

/// Searchable theme list (island picker and /theme), each row with a color swatch.
struct OCThemePicker: View {
    let fg: Color
    let close: () -> Void
    @AppStorage("codeTheme") private var codeTheme = "rynamic"

    var body: some View {
        OCSearchList(fg: fg, placeholder: "Search themes…",
                     rows: CodeTheme.all.map { .init(id: $0.id, title: $0.name, subtitle: "", selected: $0.id == codeTheme) },
                     loading: false,
                     pick: { codeTheme = $0 },
                     close: close)
    }
}

/// Little preview of a theme's colors.
struct CodeThemeSwatch: View {
    let theme: CodeTheme
    let fg: Color
    var body: some View {
        HStack(spacing: 2) {
            ForEach([theme.keyword, theme.string, theme.function, theme.type], id: \.self) { c in
                Circle().fill(CodeTheme.color(c)).frame(width: 6, height: 6)
            }
        }
        .padding(.horizontal, 5).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 5).fill(theme.backgroundColor(fg)))
    }
}
