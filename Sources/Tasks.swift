import EventKit
import SwiftUI

/// A deleted reminder, kept so it can be restored. Reminders itself has no trash.
struct TrashEntry: Codable, Identifiable {
    var id = UUID()
    let title: String
    let notes: String
    let due: DateComponents?
    let calendarID: String?
    let deletedAt: Date
}

/// Changes to Reminders, plus the local trash.
@MainActor
final class Tasks: ObservableObject {
    let agenda: Agenda
    let settings: Settings
    @Published private(set) var trash: [TrashEntry] = []
    @Published var problem: String?
    private let file = supportFolder.appendingPathComponent("NotchDeck/trash.json")

    init(agenda: Agenda, settings: Settings) {
        self.agenda = agenda
        self.settings = settings
        trash = (try? JSONDecoder().decode([TrashEntry].self, from: Data(contentsOf: file))) ?? []
        expire()
    }

    private var store: EKEventStore { agenda.store }

    func add(_ title: String, due: Date?) {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard let list = store.defaultCalendarForNewReminders() else {
            problem = L("Nessuna lista in Promemoria", "No list in Reminders")
            return
        }
        let reminder = EKReminder(eventStore: store)
        reminder.title = text
        reminder.calendar = list
        if let due { reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due) }
        save(reminder)
    }

    func toggle(_ item: Item) {
        guard let reminder = reminder(item) else { return }
        reminder.isCompleted.toggle()
        save(reminder)
    }

    func update(_ item: Item, title: String, due: Date?, allDay: Bool, notes: String) {
        guard let reminder = reminder(item) else { return }
        reminder.title = title
        reminder.notes = notes.isEmpty ? nil : notes
        let parts: Set<Calendar.Component> = allDay ? [.year, .month, .day] : [.year, .month, .day, .hour, .minute]
        reminder.dueDateComponents = due.map { Calendar.current.dateComponents(parts, from: $0) }
        save(reminder)
    }

    func delete(_ item: Item) {
        guard let reminder = reminder(item) else { return }
        let entry = TrashEntry(title: reminder.title ?? "", notes: reminder.notes ?? "",
                               due: reminder.dueDateComponents, calendarID: reminder.calendar?.calendarIdentifier,
                               deletedAt: Date())
        do {
            try store.remove(reminder, commit: true)
            trash.insert(entry, at: 0)
            persist()
            agenda.reload()
        } catch {
            problem = error.localizedDescription
        }
    }

    func restore(_ entry: TrashEntry) {
        let reminder = EKReminder(eventStore: store)
        reminder.title = entry.title
        reminder.notes = entry.notes.isEmpty ? nil : entry.notes
        reminder.dueDateComponents = entry.due
        reminder.calendar = entry.calendarID.flatMap { store.calendar(withIdentifier: $0) } ?? store.defaultCalendarForNewReminders()
        if save(reminder) {
            trash.removeAll { $0.id == entry.id }
            persist()
        }
    }

    func erase(_ entry: TrashEntry) {
        trash.removeAll { $0.id == entry.id }
        persist()
    }

    /// Drops trash entries older than the retention set in Settings.
    func expire() {
        let limit = Date().addingTimeInterval(-Double(settings.trashDays) * 86400)
        let kept = trash.filter { $0.deletedAt > limit }
        if kept.count != trash.count {
            trash = kept
            persist()
        }
    }

    private func reminder(_ item: Item) -> EKReminder? {
        store.calendarItem(withIdentifier: item.itemID) as? EKReminder
    }

    @discardableResult
    private func save(_ reminder: EKReminder) -> Bool {
        do {
            try store.save(reminder, commit: true)
            problem = nil
            agenda.reload()
            return true
        } catch {
            problem = error.localizedDescription
            return false
        }
    }

    private func persist() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(trash).write(to: file, options: .atomic)
    }
}

enum TaskList: String, CaseIterable {
    case active, done, trash
    var title: String {
        switch self {
        case .active: return L("Attive", "Active")
        case .done: return L("Fatte", "Done")
        case .trash: return L("Cestino", "Trash")
        }
    }
    var icon: String {
        switch self {
        case .active: return "circle"
        case .done: return "checkmark.circle"
        case .trash: return "trash"
        }
    }
}

enum TaskFilter: String, CaseIterable {
    case day, overdue, upcoming, noDate, all
    var title: String {
        switch self {
        case .day: return L("Oggi", "Day")
        case .overdue: return L("Scadute", "Overdue")
        case .upcoming: return L("Prossime", "Upcoming")
        case .noDate: return L("Senza data", "No date")
        case .all: return L("Tutte", "All")
        }
    }

    func keeps(_ item: Item) -> Bool {
        let calendar = Calendar.current
        switch self {
        case .all: return true
        case .noDate: return item.start == nil
        case .overdue: return item.overdue
        case .day: return item.start.map { calendar.isDateInToday($0) } ?? false
        case .upcoming: return item.start.map { $0 > calendar.startOfDay(for: Date()) && !calendar.isDateInToday($0) } ?? false
        }
    }
}

enum DueChoice: String, CaseIterable {
    case none, today, tomorrow
    var title: String {
        switch self {
        case .none: return L("Senza data", "No date")
        case .today: return L("Oggi 18:00", "Today 6 PM")
        case .tomorrow: return L("Domani 9:00", "Tomorrow 9 AM")
        }
    }
    var date: Date? {
        let calendar = Calendar.current
        switch self {
        case .none: return nil
        case .today: return calendar.date(bySettingHour: 18, minute: 0, second: 0, of: Date())
        case .tomorrow: return calendar.date(byAdding: .day, value: 1, to: calendar.date(bySettingHour: 9, minute: 0, second: 0, of: Date())!)
        }
    }
}

/// The to-do list, in the panel and in its own window.
struct TodoView: View {
    @ObservedObject var tasks: Tasks
    @ObservedObject var agenda: Agenda
    var inWindow = false
    @State private var list = TaskList.active
    @State private var filter = TaskFilter.all
    @State private var draft = ""
    @State private var due = DueChoice.none
    @State private var query = ""
    @State private var searching = false
    @State private var editing: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModuleHeader(title: Module.todo.title, detail: L("\(active.count) attive", "\(active.count) active")) {
                IconButton(symbol: "magnifyingglass", help: L("Cerca", "Search"), active: searching) {
                    searching.toggle()
                    if !searching { query = "" }
                }
                if !inWindow {
                    IconButton(symbol: "macwindow", help: L("Apri la finestra Attività", "Open the Tasks window")) {
                        Windows.toggle("tasks", Module.todo.title, size: NSSize(width: 760, height: 560)) {
                            TodoView(tasks: tasks, agenda: agenda, inWindow: true)
                        }
                    }
                }
            }
            if agenda.remindersDenied {
                Muted(L("Consenti l'accesso in Impostazioni di Sistema > Privacy > Promemoria",
                        "Allow access in System Settings > Privacy > Reminders"))
            }
            if let problem = tasks.problem { Muted(problem).foregroundStyle(.red) }
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(TaskList.allCases, id: \.self) { item in
                        Button { list = item } label: {
                            HStack {
                                Image(systemName: item.icon).frame(width: 16)
                                Text(item.title).font(.system(size: 13, weight: .semibold))
                                Spacer()
                                Muted("\(count(item))")
                            }
                            .padding(.horizontal, 8).padding(.vertical, 6)
                            .background(list == item ? Color.white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(width: 140)
                VStack(alignment: .leading, spacing: 8) {
                    if searching {
                        TextField(L("Cerca nelle attività", "Search tasks"), text: $query).textFieldStyle(.roundedBorder)
                    }
                    if list == .active {
                        HStack(spacing: 6) {
                            TextField(L("Nuova attività, poi Invio", "New task, then Return"), text: $draft)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit { tasks.add(draft, due: due.date); draft = "" }
                            Picker("", selection: $due) {
                                ForEach(DueChoice.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                            .labelsHidden().frame(width: 120)
                            .accessibilityLabel(L("Scadenza", "Due"))
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(TaskFilter.allCases, id: \.self) { item in
                                    Chip(title: "\(item.title) \(active.filter(item.keeps).count)",
                                         color: filter == item ? .blue : Color.white.opacity(0.1)) { filter = item }
                                }
                            }
                        }
                    }
                    ScrollView {
                        LeadingStack(spacing: 6) {
                            if list == .trash { trashRows } else { taskRows }
                        }
                    }
                }
            }
        }
        .frame(height: inWindow ? nil : 300, alignment: .top)
        .frame(minHeight: inWindow ? 480 : nil)
    }

    private var active: [Item] { agenda.reminders.filter { !$0.done } }

    private func count(_ list: TaskList) -> Int {
        switch list {
        case .active: return active.count
        case .done: return agenda.reminders.filter(\.done).count
        case .trash: return tasks.trash.count
        }
    }

    private var shown: [Item] {
        let base = list == .done ? agenda.reminders.filter(\.done) : active.filter(filter.keeps)
        return base.filter { $0.matches(query) }
    }

    @ViewBuilder private var taskRows: some View {
        if shown.isEmpty { Muted(L("Nessuna attività", "No tasks")) }
        ForEach(shown) { item in
            if editing == item.id {
                TaskEditor(item: item, tasks: tasks) { editing = nil }
            } else {
                HStack(spacing: 10) {
                    Button { tasks.toggle(item) } label: {
                        Image(systemName: item.done ? "checkmark.circle.fill" : "circle").font(.system(size: 16))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.done ? L("Segna da fare", "Mark as not done") : L("Completa", "Complete"))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            .strikethrough(item.done)
                        if let start = item.start {
                            Text(L("Scadenza ", "Due ") + (item.allDay ? dayText(start) : "\(dayText(start)) \(timeText(start))"))
                                .font(.system(size: 11)).foregroundStyle(item.overdue ? .red : .secondary)
                        }
                    }
                    Spacer()
                    IconButton(symbol: "pencil", help: L("Modifica", "Edit")) { editing = item.id }
                    IconButton(symbol: "trash", help: L("Sposta nel cestino", "Move to trash")) { tasks.delete(item) }
                }
            }
        }
    }

    @ViewBuilder private var trashRows: some View {
        if tasks.trash.isEmpty {
            Muted(L("Il cestino è vuoto. Le attività restano qui \(tasks.settings.trashDays) giorni.",
                    "The trash is empty. Tasks stay here for \(tasks.settings.trashDays) days."))
        }
        ForEach(tasks.trash) { entry in
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Muted(L("Eliminata \(dayText(entry.deletedAt))", "Deleted \(dayText(entry.deletedAt))"))
                }
                Spacer()
                Chip(title: L("Ripristina", "Restore"), color: .blue) { tasks.restore(entry) }
                IconButton(symbol: "xmark", help: L("Elimina definitivamente", "Delete forever")) { tasks.erase(entry) }
            }
        }
    }
}

/// Title, due date and notes of one reminder.
struct TaskEditor: View {
    let item: Item
    let tasks: Tasks
    let done: () -> Void
    @State private var title: String
    @State private var notes: String
    @State private var hasDue: Bool
    @State private var allDay: Bool
    @State private var due: Date

    init(item: Item, tasks: Tasks, done: @escaping () -> Void) {
        self.item = item
        self.tasks = tasks
        self.done = done
        _title = State(initialValue: item.title)
        _notes = State(initialValue: item.notes)
        _hasDue = State(initialValue: item.start != nil)
        _allDay = State(initialValue: item.allDay)
        _due = State(initialValue: item.start ?? Date())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(L("Titolo", "Title"), text: $title).textFieldStyle(.roundedBorder)
            HStack {
                Toggle(L("Scadenza", "Due"), isOn: $hasDue)
                if hasDue {
                    Toggle(L("Tutto il giorno", "All day"), isOn: $allDay)
                    DatePicker("", selection: $due, displayedComponents: allDay ? [.date] : [.date, .hourAndMinute])
                        .labelsHidden()
                }
            }
            .font(.system(size: 12)).toggleStyle(.checkbox)
            TextEditor(text: $notes).font(.system(size: 12)).frame(height: 60)
                .scrollContentBackground(.hidden).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                .accessibilityLabel(L("Note", "Notes"))
            HStack {
                Spacer()
                Chip(title: L("Annulla", "Cancel"), action: done)
                Chip(title: L("Salva", "Save"), color: .blue) {
                    tasks.update(item, title: title, due: hasDue ? due : nil, allDay: allDay, notes: notes)
                    done()
                }
            }
        }
        .padding(10).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }
}
