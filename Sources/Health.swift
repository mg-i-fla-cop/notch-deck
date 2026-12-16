import AppKit
import EventKit
import SwiftUI

/// Seconds since the last key press, click or mouse move.
func idleSeconds() -> Double {
    CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
}

func dayKey(_ date: Date = Date()) -> String {
    let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
}

struct HealthDay: Codable {
    var breaks = 0
    var water = 0
    var mindful = 0
}

enum Activity: String {
    case move, breathe, stretch
    var title: String {
        switch self {
        case .move: return L("Muoviti", "Move")
        case .breathe: return L("Respira", "Breathe")
        case .stretch: return L("Allungamento", "Stretch")
        }
    }
    var icon: String {
        switch self {
        case .move: return "figure.walk"
        case .breathe: return "wind"
        case .stretch: return "figure.flexibility"
        }
    }
    var seconds: Double {
        switch self {
        case .move: return 180
        case .breathe: return 60
        case .stretch: return 120
        }
    }
}

/// Desk wellbeing: breaks, water, mindful minutes and 20-20-20 eye breaks. Everything stays on this Mac.
@MainActor
final class Health: ObservableObject {
    @Published private(set) var history: [String: HealthDay] = [:]
    @Published private(set) var lastBreak = Date()
    @Published private(set) var activity: (kind: Activity, end: Date)?
    private let settings: Settings
    private let agenda: Agenda
    private let file = supportFolder.appendingPathComponent("NotchDeck/health.json")
    private var timer: Timer?
    private var wasIdle = false
    private var lastEye = Date()

    init(settings: Settings, agenda: Agenda) {
        self.settings = settings
        self.agenda = agenda
        history = (try? JSONDecoder().decode([String: HealthDay].self, from: Data(contentsOf: file))) ?? [:]
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    var today: HealthDay { history[dayKey()] ?? HealthDay() }

    /// Days in a row, up to today, with the break goal met.
    var streak: Int {
        var count = 0
        var date = Date()
        if (history[dayKey(date)]?.breaks ?? 0) < settings.breakGoal {
            date = Calendar.current.date(byAdding: .day, value: -1, to: date)!
        }
        while (history[dayKey(date)]?.breaks ?? 0) >= settings.breakGoal {
            count += 1
            date = Calendar.current.date(byAdding: .day, value: -1, to: date)!
        }
        return count
    }

    func water(_ change: Int) { edit { $0.water = max(0, $0.water + change) } }

    func start(_ kind: Activity) { activity = (kind, Date().addingTimeInterval(kind.seconds)) }

    func stop() { activity = nil }

    func eyeBreak() {
        lastEye = Date()
        EyeOverlay.show(seconds: 20)
    }

    private func finish(_ kind: Activity) {
        activity = nil
        NSSound(named: "Glass")?.play()
        if kind == .breathe { edit { $0.mindful += Int(kind.seconds / 60) } } else { tookBreak() }
    }

    private func tookBreak() {
        lastBreak = Date()
        edit { $0.breaks += 1 }
    }

    private func tick() {
        guard settings.isOn(.health) else { return }
        if let activity, activity.end <= Date() { finish(activity.kind) }
        // Five minutes away from the keyboard count as a break.
        let idle = idleSeconds()
        if idle >= 300, !wasIdle {
            wasIdle = true
            tookBreak()
        } else if idle < 300, wasIdle {
            wasIdle = false
            lastBreak = Date()
            lastEye = Date()
        }
        guard settings.eyeMinutes > 0, idle < 60, Date().timeIntervalSince(lastEye) >= Double(settings.eyeMinutes) * 60 else { return }
        // Reminders wait while a meeting from the calendar is in progress.
        if EKEventStore.authorizationStatus(for: .event) == .fullAccess { agenda.refresh(ask: false, reminders: false) }
        if agenda.inMeeting { return }
        eyeBreak()
    }

    private func edit(_ change: (inout HealthDay) -> Void) {
        var day = today
        change(&day)
        history[dayKey()] = day
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(history).write(to: file, options: .atomic)
    }
}

/// Covers every screen for an eye break; Skip closes it at any time.
@MainActor
enum EyeOverlay {
    private static var windows: [NSWindow] = []

    static func show(seconds: Int) {
        guard windows.isEmpty else { return }
        for screen in NSScreen.screens {
            let window = NotchPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.level = .screenSaver
            window.isOpaque = false
            window.backgroundColor = .clear
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.contentView = FirstClickHostingView(rootView: EyeBreakView(end: Date().addingTimeInterval(Double(seconds))) { hide() })
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            if windows.isEmpty { window.makeKey() }
            windows.append(window)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds)) { MainActor.assumeIsolated { hide() } }
    }

    static func hide() {
        windows.forEach { $0.orderOut(nil) }
        windows = []
    }
}

private struct EyeBreakView: View {
    let end: Date
    let skip: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.85)
            VStack(spacing: 16) {
                Image(systemName: "eye").font(.system(size: 48))
                Text(L("Pausa per gli occhi", "Eye break")).font(.system(size: 28, weight: .bold))
                Text(L("Guarda qualcosa a 6 metri per 20 secondi", "Look at something 20 feet away for 20 seconds"))
                    .font(.system(size: 16)).foregroundStyle(.secondary)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text("\(max(0, Int(end.timeIntervalSince(context.date).rounded(.up))))")
                        .font(.system(size: 40, weight: .semibold)).monospacedDigit()
                }
                Button(L("Salta", "Skip"), action: skip).keyboardShortcut(.cancelAction).controlSize(.large)
            }
            .foregroundStyle(.white)
        }
        .environment(\.colorScheme, .dark)
    }
}

struct HealthView: View {
    @ObservedObject var health: Health
    @ObservedObject var settings: Settings

    var body: some View {
        let day = health.today
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 10) {
                ModuleHeader(title: Module.health.title,
                             detail: L("Seduto da \(minutes(since: health.lastBreak, now: context.date))",
                                       "Sitting for \(minutes(since: health.lastBreak, now: context.date))")) {
                    Label(L("Serie \(health.streak)", "Streak \(health.streak)"), systemImage: "flame")
                        .font(.system(size: 12)).foregroundStyle(.orange)
                }
                HStack(alignment: .top, spacing: 16) {
                    ZStack {
                        ring(Double(day.breaks) / Double(settings.breakGoal), .green, 104)
                        ring(Double(day.water) / Double(settings.waterGoal), .blue, 78)
                        ring(Double(day.mindful) / Double(settings.mindfulGoal), .purple, 52)
                    }
                    .frame(width: 110, height: 110)
                    .accessibilityElement()
                    .accessibilityLabel(L("Pause \(day.breaks) di \(settings.breakGoal), acqua \(day.water) di \(settings.waterGoal), calma \(day.mindful) di \(settings.mindfulGoal) minuti",
                                          "Breaks \(day.breaks) of \(settings.breakGoal), water \(day.water) of \(settings.waterGoal), mindful \(day.mindful) of \(settings.mindfulGoal) minutes"))
                    VStack(alignment: .leading, spacing: 8) {
                        stat("figure.walk", L("Pause", "Breaks"), "\(day.breaks)/\(settings.breakGoal)", .green)
                        stat("drop", L("Acqua", "Water"), "\(day.water)/\(settings.waterGoal)", .blue)
                        stat("wind", L("Calma", "Mindful"), "\(day.mindful)/\(settings.mindfulGoal) min", .purple)
                        HStack(spacing: 8) {
                            IconButton(symbol: "minus", help: L("Togli un bicchiere", "Remove a glass")) { health.water(-1) }
                            IconButton(symbol: "plus", help: L("Aggiungi un bicchiere", "Add a glass")) { health.water(1) }
                        }
                        week
                    }
                    .frame(width: 170, alignment: .leading)
                    VStack(alignment: .leading, spacing: 6) {
                        if let activity = health.activity {
                            ActivityView(kind: activity.kind, end: activity.end, now: context.date) { health.stop() }
                        } else {
                            Muted(L("FAI UNA PAUSA", "TAKE A BREAK"))
                            ForEach([Activity.move, .breathe, .stretch], id: \.self) { kind in
                                action(kind.icon, kind.title, "\(Int(kind.seconds / 60)) min") { health.start(kind) }
                            }
                            action("eye", L("Riposa gli occhi", "Eye rest"), "20 s") { health.eyeBreak() }
                        }
                    }
                }
            }
        }
        .frame(height: 300, alignment: .top)
    }

    private func minutes(since date: Date, now: Date) -> String {
        let total = max(0, Int(now.timeIntervalSince(date) / 60))
        return total < 60 ? "\(total) min" : "\(total / 60) h \(total % 60) min"
    }

    private func ring(_ value: Double, _ color: Color, _ size: CGFloat) -> some View {
        ZStack {
            Circle().stroke(color.opacity(0.2), lineWidth: 10)
            Circle().trim(from: 0, to: min(value, 1)).stroke(color, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
    }

    private func stat(_ icon: String, _ title: String, _ value: String, _ color: Color) -> some View {
        HStack {
            Label(title, systemImage: icon).foregroundStyle(color)
            Spacer()
            Text(value).monospacedDigit()
        }
        .font(.system(size: 12))
    }

    /// Break goal met or not, for the last seven days.
    private var week: some View {
        HStack(spacing: 6) {
            ForEach((0..<7).reversed(), id: \.self) { back in
                let date = Calendar.current.date(byAdding: .day, value: -back, to: Date())!
                let met = (health.history[dayKey(date)]?.breaks ?? 0) >= settings.breakGoal
                VStack(spacing: 3) {
                    Text(date.formatted(.dateTime.weekday(.narrow))).font(.system(size: 9)).foregroundStyle(.secondary)
                    Circle().fill(met ? Color.green : Color.white.opacity(0.2)).frame(width: 8, height: 8)
                }
            }
        }
    }

    private func action(_ icon: String, _ title: String, _ detail: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack {
                Image(systemName: icon).frame(width: 18)
                Text(title).font(.system(size: 13, weight: .semibold))
                Spacer()
                Muted(detail)
                Image(systemName: "play.fill").font(.system(size: 9))
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Guidance while a break is running.
private struct ActivityView: View {
    let kind: Activity
    let end: Date
    let now: Date
    let stop: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let left = max(0, end.timeIntervalSince(context.date))
            let elapsed = kind.seconds - left
            VStack(alignment: .leading, spacing: 8) {
                Label(kind.title, systemImage: kind.icon).font(.system(size: 14, weight: .bold))
                Text(guidance(elapsed)).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                if kind == .breathe {
                    // Box breathing: 4 s in, hold, out, hold.
                    let phase = Int(elapsed) / 4 % 4
                    Circle().fill(Color.purple.opacity(0.5))
                        .frame(width: phase == 0 || phase == 1 ? 60 : 28, height: phase == 0 || phase == 1 ? 60 : 28)
                        .animation(.easeInOut(duration: 4), value: phase)
                        .frame(width: 64, height: 64)
                }
                HStack {
                    Text(String(format: "%d:%02d", Int(left) / 60, Int(left) % 60)).monospacedDigit()
                        .font(.system(size: 18, weight: .semibold))
                    Spacer()
                    Chip(title: L("Ferma", "Stop"), action: stop)
                }
            }
        }
    }

    private func guidance(_ elapsed: Double) -> String {
        switch kind {
        case .move:
            return L("Alzati e cammina un po', lontano dallo schermo.", "Stand up and walk around, away from the screen.")
        case .breathe:
            let steps = [L("Inspira", "Breathe in"), L("Trattieni", "Hold"), L("Espira", "Breathe out"), L("Trattieni", "Hold")]
            return steps[Int(elapsed) / 4 % 4]
        case .stretch:
            let steps = [L("Ruota lentamente il collo", "Roll your neck slowly"),
                         L("Alza e abbassa le spalle", "Raise and drop your shoulders"),
                         L("Allunga polsi e dita", "Stretch your wrists and fingers"),
                         L("In piedi, piegati in avanti", "Stand and bend forward"),
                         L("Ruota il busto a destra e a sinistra", "Twist your torso left and right"),
                         L("Allunga le braccia sopra la testa", "Reach your arms overhead")]
            return steps[min(Int(elapsed) / 20, steps.count - 1)]
        }
    }
}
