import EventKit
import AppKit

struct Meeting: Identifiable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let link: URL?
}

/// Today's events from the macOS Calendar accounts.
@MainActor
final class Agenda: ObservableObject {
    @Published private(set) var meetings: [Meeting] = []
    @Published private(set) var denied = false
    private var store = EKEventStore()
    private var asked = false
    private var lastRead = Date.distantPast

    func refresh() {
        guard Date().timeIntervalSince(lastRead) > 30 else { return }
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess:
            denied = false
            read()
        case .notDetermined:
            guard !asked else { return }
            asked = true
            store.requestFullAccessToEvents { [weak self] _, _ in
                Task { @MainActor in
                    self?.store = EKEventStore()
                    self?.refresh()
                }
            }
        default:
            denied = true
        }
    }

    private func read() {
        lastRead = Date()
        let now = Date()
        let end = Calendar.current.date(bySettingHour: 23, minute: 59, second: 59, of: now) ?? now
        let predicate = store.predicateForEvents(withStart: now, end: end, calendars: nil)
        meetings = store.events(matching: predicate)
            .filter { !$0.isAllDay && $0.endDate > now && $0.status != .canceled }
            .sorted { $0.startDate < $1.startDate }
            .prefix(4)
            .map { event in
                Meeting(id: "\(event.calendarItemIdentifier)-\(event.startDate.timeIntervalSince1970)",
                        title: event.title ?? L("Senza titolo", "Untitled"),
                        start: event.startDate, end: event.endDate, link: Self.link(of: event))
            }
    }

    /// First video call address found in the event.
    private static func link(of event: EKEvent) -> URL? {
        let text = [event.url?.absoluteString, event.location, event.notes].compactMap { $0 }.joined(separator: "\n")
        let pattern = "https://(teams\\.microsoft\\.com|teams\\.live\\.com|[a-z0-9.-]*zoom\\.us|meet\\.google\\.com)/[^\\s<>\"]+"
        guard let range = text.range(of: pattern, options: .regularExpression) else { return nil }
        return URL(string: String(text[range]))
    }
}
