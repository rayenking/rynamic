import AppKit
import SwiftUI

/// A question from the agent ("question" tool) or another form: pick options, type an answer, submit.
struct OCFormCard: View {
    let form: OpenCodeClient.Form
    let fg: Color
    var big = false
    @ObservedObject private var oc = OpenCodeClient.shared
    @State private var picked: [String: [String]] = [:]
    @State private var text: [String: String] = [:]
    @State private var bools: [String: Bool] = [:]

    private var fields: [OpenCodeClient.Form.Field] { form.fields.filter { !$0.hidden } }
    /// The accent can match the island color, so the island uses its foreground instead.
    private var tint: Color { big ? OCStyle.accent : fg }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: form.isQuestion ? "questionmark.bubble.fill" : "list.bullet.rectangle.fill")
                    .foregroundStyle(tint)
                Text(form.isQuestion ? "OpenCode has a question" : form.title)
                    .font(.system(size: big ? 14 : 13, weight: .semibold))
                Spacer()
                if let s = oc.sessions.first(where: { $0.id == form.sessionID }) {
                    Text(s.title).font(.system(size: 10.5)).foregroundStyle(fg.opacity(0.5)).lineLimit(1)
                }
            }
            ForEach(fields) { f in field(f) }
            HStack(spacing: 7) {
                button("Dismiss", fill: fg.opacity(0.1), text: fg) { oc.dismiss(form) }
                button("Submit", fill: canSubmit ? fg : fg.opacity(0.3), text: IslandColors.foreground(for: fg)) {
                    if canSubmit { oc.answer(form, answer) }
                }
                .disabled(!canSubmit)
            }
        }
        .padding(11)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(fg.opacity(0.06)))
        .onAppear(perform: seedDefaults)
    }

    @ViewBuilder private func field(_ f: OpenCodeClient.Form.Field) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !f.title.isEmpty {
                Text(f.title.uppercased()).font(.system(size: 9.5, weight: .bold)).tracking(0.6)
                    .foregroundStyle(fg.opacity(0.45))
            }
            if !f.description.isEmpty {
                Text(f.description).font(.system(size: big ? 13.5 : 12.5, weight: .medium))
                    .foregroundStyle(fg.opacity(0.95)).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            switch f.type {
            case "boolean":
                Toggle(isOn: Binding(get: { bools[f.key] ?? false }, set: { bools[f.key] = $0 })) {
                    Text("Yes").font(.system(size: 12))
                }
                .toggleStyle(.switch).controlSize(.small)
            case "external":
                Button {
                    if let u = URL(string: f.url) { NSWorkspace.shared.open(u) }
                } label: {
                    Label("Open in browser", systemImage: "arrow.up.right.square")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.plain).foregroundStyle(tint)
            default:
                if !f.options.isEmpty {
                    VStack(spacing: 5) {
                        ForEach(Array(f.options.enumerated()), id: \.offset) { i, o in option(f, o, index: i) }
                    }
                }
                if f.options.isEmpty || f.custom {
                    TextField("", text: Binding(
                        get: { text[f.key] ?? "" },
                        set: { v in
                            text[f.key] = v
                            // Typing a custom answer replaces a single choice.
                            if f.type == "string", !v.isEmpty { picked[f.key] = [] }
                        }))
                    .textFieldStyle(.plain).font(.system(size: 12))
                    .islandPlaceholder(f.options.isEmpty ? "Type your answer…" : "Other…",
                                       show: (text[f.key] ?? "").isEmpty, fg: fg, size: 12)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8).fill(fg.opacity(0.08)))
                    .onSubmit { if canSubmit { oc.answer(form, answer) } }
                }
            }
        }
    }

    private func option(_ f: OpenCodeClient.Form.Field, _ o: OpenCodeClient.Form.Option, index: Int) -> some View {
        let multi = f.type == "multiselect"
        let on = picked[f.key]?.contains(o.value) ?? false
        return Button {
            var cur = picked[f.key] ?? []
            if multi {
                if on { cur.removeAll { $0 == o.value } } else { cur.append(o.value) }
            } else {
                cur = on ? [] : [o.value]
                text[f.key] = ""
            }
            picked[f.key] = cur
        } label: {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: multi ? (on ? "checkmark.square.fill" : "square")
                                        : (on ? "largecircle.fill.circle" : "circle"))
                    .font(.system(size: 13)).foregroundStyle(on ? tint : fg.opacity(0.45))
                VStack(alignment: .leading, spacing: 2) {
                    Text(o.label).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(fg)
                    if !o.description.isEmpty {
                        Text(o.description).font(.system(size: 11)).foregroundStyle(fg.opacity(0.6))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9).fill(on ? tint.opacity(0.18) : fg.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(on ? tint.opacity(0.7) : .clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func button(_ t: String, fill: Color, text: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(text)
                .frame(maxWidth: .infinity).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8).fill(fill))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func seedDefaults() {
        for f in fields {
            if let b = f.defaultValue as? Bool { bools[f.key] = b }
            if let a = f.defaultValue as? [String] { picked[f.key] = a }
            if let s = f.defaultValue as? String {
                if f.options.contains(where: { $0.value == s }) { picked[f.key] = [s] } else { text[f.key] = s }
            }
            if let n = f.defaultValue as? Double { text[f.key] = String(n) }
        }
    }

    private func value(_ f: OpenCodeClient.Form.Field) -> Any? {
        let typed = (text[f.key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch f.type {
        case "boolean": return bools[f.key] ?? false
        case "external": return nil
        case "multiselect":
            var v = picked[f.key] ?? []
            if !typed.isEmpty { v.append(typed) }
            return v.isEmpty ? nil : v
        case "number", "integer":
            guard let n = Double(typed) else { return nil }
            return f.type == "integer" ? Int(n) : n
        default:
            if let p = picked[f.key]?.first { return p }
            return typed.isEmpty ? nil : typed
        }
    }

    private var answer: [String: Any] {
        var out: [String: Any] = [:]
        for f in fields { if let v = value(f) { out[f.key] = v } }
        return out
    }

    /// Questions need an answer for every field; other forms only for required ones.
    private var canSubmit: Bool {
        fields.allSatisfy { f in
            guard f.type != "external", f.type != "boolean" else { return true }
            return (form.isQuestion || f.required) ? value(f) != nil : true
        }
    }
}
