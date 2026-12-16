import SwiftUI

/// Today's events and reminders on one timeline.
struct DayProgressView: View {
    @ObservedObject var agenda: Agenda
    @ObservedObject var tasks: Tasks
    @ObservedObject var settings: Settings

    var body: some View {
        let items = today
        let finished = items.filter { $0.kind == .reminder ? $0.done : ($0.end ?? Date()) <= Date() }.count
        VStack(alignment: .leading, spacing: 10) {
            ModuleHeader(title: Module.day.title, detail: L("\(items.count) elementi oggi", "\(items.count) items today")) { EmptyView() }
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide))).font(.system(size: 13, weight: .semibold))
                    Muted(L("Completamento", "Completion"))
                    Bar(label: L("\(finished) di \(items.count)", "\(finished) of \(items.count)"),
                        detail: "\(items.isEmpty ? 0 : finished * 100 / items.count)%",
                        percent: items.isEmpty ? 0 : Double(finished * 100 / items.count), color: .blue)
                    if settings.dayEvents { count("calendar", L("Eventi", "Events"), items.filter { $0.kind == .event }.count) }
                    if settings.dayReminders { count("checklist", L("Promemoria", "Reminders"), items.filter { $0.kind == .reminder }.count) }
                    if let bedtime { count("moon", L("A dormire alle", "Bedtime at"), nil, timeText(bedtime)) }
                }
                .frame(width: 190)
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    ScrollView {
                        LeadingStack(spacing: 8) {
                            if items.isEmpty { Muted(L("Niente in programma oggi", "Nothing planned today")) }
                            ForEach(items) { item in row(item, now: context.date) }
                            if let bedtime {
                                HStack(spacing: 10) {
                                    Text(timeText(bedtime)).font(.system(size: 12, design: .monospaced)).frame(width: 52, alignment: .trailing)
                                    Image(systemName: "moon.fill").foregroundStyle(.indigo)
                                    Text(L("Ora di dormire", "Bedtime")).font(.system(size: 13, weight: .semibold))
                                    Spacer()
                                    if bedtime > context.date { Muted(countdown(to: bedtime)) }
                                }
                            }
                        }
                    }
                }
            }
        }
        .frame(height: 300, alignment: .top)
    }

    private var bedtime: Date? {
        guard settings.bedtimeOn else { return nil }
        return Calendar.current.date(bySettingHour: settings.bedtimeHour, minute: 0, second: 0, of: Date())
    }

    private var today: [Item] {
        let calendar = Calendar.current
        let events = settings.dayEvents ? agenda.events.filter { $0.start.map(calendar.isDateInToday) ?? false } : []
        let reminders = settings.dayReminders
            ? agenda.reminders.filter { item in item.start.map(calendar.isDateInToday) ?? false } : []
        return (events + reminders).sorted { ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture) }
    }

    private func count(_ icon: String, _ title: String, _ value: Int?, _ text: String? = nil) -> some View {
        HStack {
            Label(title, systemImage: icon).font(.system(size: 12))
            Spacer()
            Muted(text ?? "\(value ?? 0)")
        }
    }

    private func row(_ item: Item, now: Date) -> some View {
        let past = item.kind == .reminder ? item.done : (item.end ?? now) <= now
        let current = item.kind == .event && (item.start ?? now) <= now && (item.end ?? now) > now
        return HStack(alignment: .top, spacing: 10) {
            Text(item.allDay ? L("giorno", "all day") : item.start.map(timeText) ?? "")
                .font(.system(size: 12, design: .monospaced)).frame(width: 52, alignment: .trailing)
            Capsule().fill(current ? Color.blue : item.color.opacity(past ? 0.35 : 0.9))
                .frame(width: 6, height: item.kind == .event ? 34 : 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).strikethrough(item.done)
                if item.kind == .event, let start = item.start, let end = item.end, !item.allDay {
                    Muted("\(timeText(start)) – \(timeText(end))" + (current ? " · " + L("adesso", "now") : ""))
                }
            }
            Spacer()
            if item.kind == .reminder {
                Button { tasks.toggle(item) } label: {
                    Image(systemName: item.done ? "checkmark.circle.fill" : "circle").font(.system(size: 16))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Completa", "Complete"))
            }
        }
        .opacity(past ? 0.55 : 1)
    }
}
