import AppKit
import SwiftUI

/// One history row: click = open, x button (on hover) = remove,
/// swipe left (two fingers on the trackpad, or click-drag) = remove.
struct HistoryRow: View {
    let item: NotifItem
    let fg: Color
    let icon: AnyView
    /// More than 1: this row is the top of a stack (same app + sender); tap opens the stack.
    var stackCount = 1
    let onOpen: () -> Void
    let onRemove: () -> Void

    @State private var offset: CGFloat = 0
    @State private var hover = false
    @State private var monitor: Any?
    private let threshold: CGFloat = 70

    var body: some View {
        ZStack(alignment: .trailing) {
            Image(systemName: "trash.fill")
                .font(.system(size: 13))
                .foregroundStyle(Color.red.opacity(Double(min(1, -offset / threshold))))
                .padding(.trailing, 14)

            HStack(spacing: 10) {
                icon
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(item.title.isEmpty ? item.appName : item.title)
                            .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        if stackCount > 1 {
                            Text("\(stackCount)").font(.system(size: 9.5, weight: .bold)).monospacedDigit()
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(fg.opacity(0.16)))
                        }
                    }
                    Text(item.body).font(.system(size: 11)).foregroundStyle(fg.opacity(0.7)).lineLimit(1)
                }
                Spacer()
                if hover && offset == 0 {
                    Button(action: onRemove) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(fg.opacity(0.55))
                    }
                    .buttonStyle(.plain)
                    .help("Remove from history")
                } else {
                    Text(item.date, style: .time).font(.system(size: 10)).foregroundStyle(fg.opacity(0.5))
                }
            }
            .padding(.vertical, 4).padding(.horizontal, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(fg.opacity(hover ? 0.1 : 0.06)))
            .background(alignment: .bottom) { if stackCount > 1 { stackCards } }
            .offset(x: offset)
        }
        .padding(.bottom, stackCount > 1 ? (stackCount > 2 ? 9 : 5) : 0)
        .contentShape(Rectangle())
        .onHover { h in
            hover = h
            h ? installScrollMonitor() : removeScrollMonitor()
        }
        .onTapGesture { if offset == 0 { onOpen() } }
        .gesture(
            DragGesture(minimumDistance: 8)
                .onChanged { offset = min(0, $0.translation.width) }
                .onEnded { _ in finishSwipe() }
        )
        .onDisappear { removeScrollMonitor() }
    }

    /// Cards peeking out under the top row, like a stack on iOS.
    private var stackCards: some View {
        // Only the strips below the row (the row itself is translucent).
        ZStack(alignment: .bottom) {
            if stackCount > 2 {
                UnevenRoundedRectangle(bottomLeadingRadius: 6, bottomTrailingRadius: 6).fill(fg.opacity(0.07))
                    .frame(height: 5).padding(.horizontal, 16).offset(y: 9)
            }
            UnevenRoundedRectangle(bottomLeadingRadius: 7, bottomTrailingRadius: 7).fill(fg.opacity(0.11))
                .frame(height: 5).padding(.horizontal, 8).offset(y: 5)
        }
    }

    private func finishSwipe() {
        if offset < -threshold {
            withAnimation(.easeOut(duration: 0.15)) { offset = -400 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { onRemove() }
        } else {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { offset = 0 }
        }
    }

    /// Two-finger swipe on the trackpad: capture horizontal scrolling while the cursor is over this row.
    private func installScrollMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
            // Ignore momentum after the fingers lift, and mostly vertical scrolls.
            if e.momentumPhase != [] { return nil }
            if e.phase == .ended || e.phase == .cancelled {
                if offset != 0 { finishSwipe() }
                return e
            }
            guard abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) || offset != 0 else { return e }
            let finger = e.scrollingDeltaX * (e.isDirectionInvertedFromDevice ? 1 : -1)
            offset = min(0, offset + finger)
            return nil
        }
    }

    private func removeScrollMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
