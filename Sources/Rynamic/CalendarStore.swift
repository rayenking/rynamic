import EventKit
import SwiftUI

/// Calendar events (EventKit) for the Calendar tab.
final class CalendarStore: ObservableObject {
    static let shared = CalendarStore()

    struct Item: Identifiable {
        let id: String
        let title: String
        let start: Date
        let end: Date
        let allDay: Bool
        let color: Color
    }

    @Published private(set) var access: Bool?
    @Published var selected = Calendar.current.startOfDay(for: Date())
    @Published private(set) var items: [Item] = []

    private let store = EKEventStore()

    private init() {
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            self?.reload()
        }
    }

    func requestIfNeeded() {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess:
            access = true; reload()
        case .notDetermined:
            store.requestFullAccessToEvents { [weak self] ok, _ in
                DispatchQueue.main.async { self?.access = ok; self?.reload() }
            }
        default:
            access = false
        }
    }

    func select(_ day: Date) {
        selected = Calendar.current.startOfDay(for: day)
        reload()
    }

    /// What's on next today; only read when Calendar access was already given (never asks).
    @Published private(set) var next: Item?

    func refreshNext() {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return }
        let now = Date(), end = Calendar.current.startOfDay(for: now).addingTimeInterval(86_400)
        next = store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil))
            .filter { !$0.isAllDay && $0.endDate > now }
            .min { $0.startDate < $1.startDate }
            .map(Self.item)
    }

    private static func item(_ e: EKEvent) -> Item {
        Item(id: e.eventIdentifier ?? UUID().uuidString, title: e.title ?? "(untitled)", start: e.startDate, end: e.endDate,
             allDay: e.isAllDay, color: Color(nsColor: e.calendar.color ?? .systemBlue))
    }

    func reload() {
        guard access == true else { return }
        let end = Calendar.current.date(byAdding: .day, value: 1, to: selected)!
        let pred = store.predicateForEvents(withStart: selected, end: end, calendars: nil)
        items = store.events(matching: pred)
            .sorted { ($0.isAllDay ? 0 : 1, $0.startDate) < ($1.isAllDay ? 0 : 1, $1.startDate) }
            .map(Self.item)
    }

    /// 7 days centered on today.
    var week: [Date] {
        let today = Calendar.current.startOfDay(for: Date())
        return (-5...1).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
    }
}

struct CalendarCard: View {
    let fg: Color
    @ObservedObject var cal = CalendarStore.shared
    private let id = Locale.current

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(cal.selected, format: .dateTime.month(.abbreviated).locale(id)).font(.system(size: 15, weight: .bold))
                Text(cal.selected, format: .dateTime.year()).font(.system(size: 15)).foregroundStyle(fg.opacity(0.5))
            }
            HStack(spacing: 0) {
                ForEach(cal.week, id: \.self) { d in
                    let isSel = Calendar.current.isDate(d, inSameDayAs: cal.selected)
                    let isToday = Calendar.current.isDateInToday(d)
                    VStack(spacing: 3) {
                        Text(d, format: .dateTime.weekday(.narrow).locale(id))
                            .font(.system(size: 9, weight: .medium)).foregroundStyle(fg.opacity(0.5))
                        Text(d, format: .dateTime.day())
                            .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(isSel ? Color.white : fg)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(isSel ? Color(hex: "#0A84FF") : (isToday ? fg.opacity(0.12) : .clear)))
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { cal.select(d) }
                }
            }
            switch cal.access {
            case false?:
                Button("Allow Calendar access") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
                }
                .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(fg.opacity(0.6))
            case nil:
                EmptyView()
            default:
                if cal.items.isEmpty {
                    Text("No events").font(.system(size: 11)).foregroundStyle(fg.opacity(0.5))
                } else {
                    ForEach(cal.items.prefix(2)) { e in
                        HStack(spacing: 7) {
                            Capsule().fill(e.color).frame(width: 3, height: 26)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(e.title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                                Text(e.allDay ? "All day"
                                     : "\(e.start.formatted(date: .omitted, time: .shortened)) – \(e.end.formatted(date: .omitted, time: .shortened))")
                                    .font(.system(size: 10)).foregroundStyle(fg.opacity(0.55))
                            }
                        }
                    }
                }
            }
        }
        .onAppear { cal.requestIfNeeded(); cal.reload() }
    }
}
