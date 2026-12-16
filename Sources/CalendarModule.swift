import SwiftUI

enum CalendarFilter: String, CaseIterable {
    case all, events, reminders, overdue
    var title: String {
        switch self {
        case .all: return L("Tutto", "All")
        case .events: return L("Eventi", "Events")
        case .reminders: return L("Promemoria", "Reminders")
        case .overdue: return L("Scaduti", "Overdue")
        }
    }
}

struct CalendarModuleView: View {
    @ObservedObject var agenda: Agenda
    @State private var query = ""
    @State private var searching = false
    @State private var expanded = false
    @State private var filter = CalendarFilter.all
    @State private var day: Date?
    @State private var month = Date()
    @State private var opened: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModuleHeader(title: Module.calendar.title, detail: month.formatted(.dateTime.month(.wide).year())) {
                Chip(title: L("Oggi", "Today")) { day = nil; month = Date() }
                IconButton(symbol: "magnifyingglass", help: L("Cerca", "Search"), active: searching) {
                    searching.toggle()
                    if !searching { query = "" }
                }
                if expanded {
                    ForEach(CalendarFilter.allCases, id: \.self) { item in
                        Chip(title: item.title, color: filter == item ? .blue : Color.white.opacity(0.1)) { filter = item }
                    }
                    IconButton(symbol: "macwindow", help: L("Apri la finestra Calendario", "Open the Calendar window")) {
                        Windows.toggle("calendar", Module.calendar.title, size: NSSize(width: 820, height: 560)) {
                            CalendarWindow(agenda: agenda)
                        }
                    }
                }
                IconButton(symbol: "ellipsis", help: L("Altri pulsanti", "More buttons"), active: expanded) { expanded.toggle() }
            }
            if searching {
                TextField(L("Titolo, luogo, note o calendario", "Title, place, notes or calendar"), text: $query)
                    .textFieldStyle(.roundedBorder)
            }
            if agenda.eventsDenied {
                Muted(L("Consenti l'accesso in Impostazioni di Sistema > Privacy > Calendari",
                        "Allow access in System Settings > Privacy > Calendars"))
            }
            HStack(alignment: .top, spacing: 14) {
                MonthGrid(month: $month, selected: $day, compact: true, marks: marks)
                    .frame(width: 250)
                ScrollView {
                    LeadingStack(spacing: 8) {
                        if let next = agenda.meetings.first, day == nil, query.isEmpty {
                            HStack {
                                Image(systemName: "bell.badge").foregroundStyle(.orange)
                                Text("\(next.title) · \(countdown(to: next.start ?? Date()))")
                                    .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                Spacer()
                                if let link = next.link { Chip(title: L("Entra", "Join"), color: .blue) { NSWorkspace.shared.open(link) } }
                            }
                            .padding(8).background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 9))
                        }
                        if visible.isEmpty { Muted(L("Niente da mostrare", "Nothing to show")) }
                        ForEach(visible) { item in
                            ItemRow(item: item, expanded: opened == item.id)
                                .onTapGesture { opened = opened == item.id ? nil : item.id }
                        }
                    }
                }
            }
        }
        .frame(height: 300, alignment: .top)
    }

    /// Days that have something, for the dots in the month grid.
    private var marks: Set<DateComponents> {
        Set((agenda.events + agenda.reminders.filter { !$0.done }).compactMap { $0.start }
            .map { Calendar.current.dateComponents([.year, .month, .day], from: $0) })
    }

    private var visible: [Item] {
        let now = Date()
        var items: [Item]
        switch filter {
        case .all: items = agenda.events + agenda.reminders.filter { !$0.done && $0.start != nil }
        case .events: items = agenda.events
        case .reminders: items = agenda.reminders.filter { !$0.done }
        case .overdue: items = agenda.reminders.filter(\.overdue)
        }
        if let day {
            items = items.filter { $0.start.map { Calendar.current.isDate($0, inSameDayAs: day) } ?? false }
        } else if filter != .overdue {
            // Upcoming only: drop finished events, keep overdue reminders.
            items = items.filter { $0.kind == .reminder || ($0.end ?? now) > now }
        }
        return items.filter { $0.matches(query) }
            .sorted { ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture) }
            .prefix(40).map { $0 }
    }
}

/// One event or reminder; tapping it shows the details.
struct ItemRow: View {
    let item: Item
    var expanded = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .trailing, spacing: 2) {
                if let start = item.start {
                    Text(item.allDay ? dayText(start) : timeText(start))
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(item.overdue ? .red : .blue)
                    if !item.allDay, let end = item.end { Muted(timeText(end)) }
                    if !item.allDay, !Calendar.current.isDateInToday(start) { Muted(dayText(start)) }
                } else {
                    Muted(L("Senza data", "No date"))
                }
            }
            .frame(width: 64, alignment: .trailing)
            RoundedRectangle(cornerRadius: 2).fill(item.color).frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if item.kind == .reminder { Image(systemName: item.done ? "checkmark.circle.fill" : "circle").font(.system(size: 11)) }
                    Text(item.title).font(.system(size: 13, weight: .semibold)).lineLimit(expanded ? 3 : 1)
                }
                Muted([item.location, item.calendar].filter { !$0.isEmpty }.joined(separator: " · ")).lineLimit(1)
                if expanded {
                    if let start = item.start, item.kind == .event, start > Date() { Muted(countdown(to: start)) }
                    if !item.notes.isEmpty { Muted(item.notes).lineLimit(6) }
                    if let link = item.link { Chip(title: L("Entra nella riunione", "Join meeting"), color: .blue) { NSWorkspace.shared.open(link) } }
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A month of days with dots where something is planned.
struct MonthGrid: View {
    @Binding var month: Date
    @Binding var selected: Date?
    var compact = false
    let marks: Set<DateComponents>

    private let calendar = Calendar.current

    var body: some View {
        VStack(spacing: compact ? 4 : 8) {
            HStack {
                Button { shift(-1) } label: { Image(systemName: "chevron.left") }.buttonStyle(.plain)
                    .accessibilityLabel(L("Mese precedente", "Previous month"))
                Spacer()
                Text(month.formatted(.dateTime.month(.wide).year())).font(.system(size: 12, weight: .semibold))
                Spacer()
                Button { shift(1) } label: { Image(systemName: "chevron.right") }.buttonStyle(.plain)
                    .accessibilityLabel(L("Mese successivo", "Next month"))
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: compact ? 2 : 6) {
                ForEach(Array(weekdays.enumerated()), id: \.offset) { Text($0.element).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary) }
                ForEach(Array(days.enumerated()), id: \.offset) { _, date in
                    if let date { cell(date) } else { Color.clear.frame(height: compact ? 26 : 44) }
                }
            }
        }
    }

    private func cell(_ date: Date) -> some View {
        let isSelected = selected.map { calendar.isDate($0, inSameDayAs: date) } ?? false
        let today = calendar.isDateInToday(date)
        let marked = marks.contains(calendar.dateComponents([.year, .month, .day], from: date))
        return Button { selected = isSelected ? nil : date } label: {
            VStack(spacing: 1) {
                Text("\(calendar.component(.day, from: date))")
                    .font(.system(size: compact ? 12 : 14, weight: today ? .bold : .regular))
                    .foregroundStyle(isSelected ? .black : (today ? .blue : .white))
                Circle().fill(marked ? Color.blue : .clear).frame(width: 4, height: 4)
            }
            .frame(maxWidth: .infinity).frame(height: compact ? 26 : 44)
            .background(isSelected ? Color.white : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
    }

    private var weekdays: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }

    private var days: [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: month),
              let count = calendar.range(of: .day, in: .month, for: month)?.count else { return [] }
        let lead = (calendar.component(.weekday, from: interval.start) - calendar.firstWeekday + 7) % 7
        return Array(repeating: nil, count: lead) + (0..<count).map { calendar.date(byAdding: .day, value: $0, to: interval.start) }
    }

    private func shift(_ months: Int) {
        month = calendar.date(byAdding: .month, value: months, to: month) ?? month
    }
}

/// The whole month, with the events and reminders of the chosen day.
struct CalendarWindow: View {
    @ObservedObject var agenda: Agenda
    @State private var month = Date()
    @State private var selected: Date? = Date()
    @State private var opened: String?

    var body: some View {
        let monthItems = items(for: month)
        HStack(alignment: .top, spacing: 20) {
            MonthGrid(month: $month, selected: $selected,
                      marks: Set(monthItems.compactMap { $0.start }.map { Calendar.current.dateComponents([.year, .month, .day], from: $0) }))
                .frame(minWidth: 420)
            VStack(alignment: .leading, spacing: 10) {
                Text(selected.map { $0.formatted(date: .complete, time: .omitted) } ?? L("Tutto il mese", "Whole month"))
                    .font(.system(size: 15, weight: .bold))
                ScrollView {
                    LeadingStack(spacing: 10) {
                        let shown = monthItems.filter { item in
                            guard let selected else { return true }
                            return item.start.map { Calendar.current.isDate($0, inSameDayAs: selected) } ?? false
                        }
                        if shown.isEmpty { Muted(L("Niente in programma", "Nothing planned")) }
                        ForEach(shown) { item in
                            ItemRow(item: item, expanded: opened == item.id)
                                .onTapGesture { opened = opened == item.id ? nil : item.id }
                        }
                    }
                }
            }
            .frame(minWidth: 300)
        }
        .frame(minWidth: 760, minHeight: 480)
        .onAppear { agenda.refresh() }
    }

    private func items(for month: Date) -> [Item] {
        guard let start = Calendar.current.dateInterval(of: .month, for: month)?.start else { return [] }
        let reminders = agenda.reminders.filter { item in
            item.start.map { Calendar.current.isDate($0, equalTo: month, toGranularity: .month) } ?? false
        }
        return (agenda.events(from: start, days: 31) + reminders)
            .sorted { ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture) }
    }
}
