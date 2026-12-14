import SwiftUI

/// iPhone-style timer picker: hour / minute / second wheels, Cancel & Start buttons,
/// plus quick presets. The last duration is remembered.
struct TimerPicker: View {
    let fg: Color
    let onCancel: () -> Void
    let onStart: (TimeInterval) -> Void

    @AppStorage("timerLastSeconds") private var last = 300
    @State private var h = 0
    @State private var m = 5
    @State private var s = 0

    private let orange = Color(hex: "#FF9F0A")
    private var green: Color { IslandColors.green }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                Wheel(fg: fg, range: 0...23, label: "hr", value: $h)
                Wheel(fg: fg, range: 0...59, label: "min", value: $m)
                Wheel(fg: fg, range: 0...59, label: "sec", value: $s)
            }
            .padding(.horizontal, 6)

            HStack(spacing: 6) {
                ForEach([1, 5, 10, 15, 25, 45], id: \.self) { mins in
                    Button {
                        h = mins / 60; m = mins % 60; s = 0
                    } label: {
                        Text("\(mins)m").font(.system(size: 11, weight: .semibold))
                            .frame(maxWidth: .infinity).padding(.vertical, 5)
                            .background(Capsule().fill(fg.opacity(0.08)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack {
                circle("Cancel", fill: fg.opacity(0.12), text: fg, action: onCancel)
                Spacer()
                circle("Start", fill: green.opacity(0.22), text: green) {
                    let total = h * 3600 + m * 60 + s
                    guard total > 0 else { return }
                    last = total
                    onStart(TimeInterval(total))
                }
                .opacity(h + m + s == 0 ? 0.4 : 1)
            }
        }
        .foregroundStyle(fg)
        .onAppear { h = last / 3600; m = last / 60 % 60; s = last % 60 }
    }

    private func circle(_ title: String, fill: Color, text: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(text)
                .frame(width: 56, height: 56)
                .background(Circle().fill(fill))
                .overlay(Circle().strokeBorder(fill, lineWidth: 2).padding(-3))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

/// Number wheel: scroll (trackpad / wheel) or click a number to pick it.
private struct Wheel: View {
    let fg: Color
    let range: ClosedRange<Int>
    let label: String
    @Binding var value: Int
    @State private var pos: Int?

    private let row: CGFloat = 26

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(fg.opacity(0.09)).frame(height: row)
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(range), id: \.self) { n in
                        Text("\(n)")
                            .font(.system(size: 18, weight: n == value ? .semibold : .regular)).monospacedDigit()
                            .foregroundStyle(fg.opacity(n == value ? 1 : 0.3))
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .padding(.trailing, 38)
                            .frame(height: row)
                            .contentShape(Rectangle())
                            .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { pos = n } }
                            .id(n)
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.vertical, row, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $pos)
            .frame(height: row * 3)
            .mask(LinearGradient(colors: [.clear, .black, .black, .clear], startPoint: .top, endPoint: .bottom))

            HStack {
                Spacer()
                Text(label).font(.system(size: 11, weight: .semibold)).foregroundStyle(fg.opacity(0.7))
                    .padding(.trailing, 8)
            }
            .allowsHitTesting(false)
        }
        .onAppear { pos = value }
        .onChange(of: pos) { _, p in if let p { value = p } }
        .onChange(of: value) { _, v in if pos != v { withAnimation(.easeOut(duration: 0.2)) { pos = v } } }
    }
}
