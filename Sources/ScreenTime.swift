import AppKit
import Charts
import SwiftUI

struct Usage: Codable {
    /// Seconds in the foreground, by bundle identifier.
    var apps: [String: Double] = [:]
    var switches = 0
}

enum AppCategory: String, CaseIterable {
    case development, productivity, communication, browsing, other
    var title: String {
        switch self {
        case .development: return L("Sviluppo", "Development")
        case .productivity: return L("Produttività", "Productivity")
        case .communication: return L("Comunicazione", "Communication")
        case .browsing: return L("Navigazione", "Browsing")
        case .other: return L("Altro", "Other")
        }
    }
    var color: Color {
        switch self {
        case .development: return .orange
        case .productivity: return .cyan
        case .communication: return .green
        case .browsing: return .blue
        case .other: return .purple
        }
    }
}

/// Time spent in the foreground app. Counts only while someone is at the keyboard, and stays on this Mac.
@MainActor
final class ScreenTime: ObservableObject {
    @Published private(set) var usage = Usage()
    @Published private(set) var current: String?
    @Published private(set) var currentSince = Date()
    private var day = dayKey()
    private var lastTick = Date()
    private var timer: Timer?
    private var categories: [String: AppCategory] = [:]
    private var names: [String: String] = [:]
    private let folder = supportFolder.appendingPathComponent("NotchDeck/ScreenTime")

    private let settings: Settings

    init(settings: Settings) {
        self.settings = settings
        usage = load(day)
        current = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.activated(app?.bundleIdentifier) }
        }
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.account() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    var total: Double { usage.apps.values.reduce(0, +) }

    var byCategory: [(category: AppCategory, seconds: Double)] {
        var sums: [AppCategory: Double] = [:]
        for (bundle, seconds) in usage.apps { sums[category(bundle), default: 0] += seconds }
        return sums.map { (category: $0.key, seconds: $0.value) }.sorted { $0.seconds > $1.seconds }
    }

    var topApps: [(bundle: String, seconds: Double)] {
        usage.apps.map { (bundle: $0.key, seconds: $0.value) }.sorted { $0.seconds > $1.seconds }.prefix(5).map { $0 }
    }

    func name(_ bundle: String) -> String {
        if let name = names[bundle] { return name }
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
        let name = url.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? bundle
        names[bundle] = name
        return name
    }

    func icon(_ bundle: String) -> NSImage? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle).map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    func category(_ bundle: String) -> AppCategory {
        if let known = categories[bundle] { return known }
        let browsers = ["com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox", "company.thebrowser.Browser",
                        "com.microsoft.edgemac", "com.brave.Browser", "com.operasoftware.Opera", "com.vivaldi.Vivaldi"]
        let talk = ["com.microsoft.teams2", "com.microsoft.teams", "com.tinyspeck.slackmacgap", "com.apple.mail",
                    "com.apple.MobileSMS", "us.zoom.xos", "com.microsoft.Outlook", "net.whatsapp.WhatsApp",
                    "ru.keepcoder.Telegram", "com.hnc.Discord", "com.apple.FaceTime"]
        let type = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
            .flatMap { Bundle(url: $0)?.infoDictionary?["LSApplicationCategoryType"] as? String } ?? ""
        let result: AppCategory
        if browsers.contains(bundle) { result = .browsing }
        else if talk.contains(bundle) || type.hasSuffix("social-networking") { result = .communication }
        else if type.hasSuffix("developer-tools") || bundle == "com.apple.Terminal" || bundle == "com.googlecode.iterm2" { result = .development }
        else if type.hasSuffix("productivity") || type.hasSuffix("business") { result = .productivity }
        else { result = .other }
        categories[bundle] = result
        return result
    }

    private func activated(_ bundle: String?) {
        guard settings.isOn(.screenTime) else { return }
        account()
        guard bundle != current else { return }
        current = bundle
        currentSince = Date()
        usage.switches += 1
    }

    /// Adds the time since the last call to the foreground app, unless the Mac was idle.
    private func account() {
        let now = Date()
        let elapsed = now.timeIntervalSince(lastTick)
        lastTick = now
        if dayKey(now) != day {
            save()
            day = dayKey(now)
            usage = Usage()
        }
        guard settings.isOn(.screenTime), let current, idleSeconds() < 120, elapsed < 120 else { return }
        usage.apps[current, default: 0] += elapsed
        save()
    }

    private func load(_ day: String) -> Usage {
        (try? JSONDecoder().decode(Usage.self, from: Data(contentsOf: folder.appendingPathComponent("\(day).json")))) ?? Usage()
    }

    private func save() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(usage).write(to: folder.appendingPathComponent("\(day).json"), options: .atomic)
    }
}

func durationText(_ seconds: Double) -> String {
    let minutes = Int(seconds / 60)
    if minutes < 1 { return "\(Int(seconds)) s" }
    return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
}

struct ScreenTimeView: View {
    @ObservedObject var screenTime: ScreenTime

    var body: some View {
        let categories = screenTime.byCategory
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 10) {
                ModuleHeader(title: Module.screenTime.title, detail: Date().formatted(.dateTime.weekday(.wide).day().month())) {
                    Label(durationText(screenTime.total), systemImage: "clock").font(.system(size: 12))
                    Label("\(screenTime.usage.switches)", systemImage: "arrow.left.arrow.right").font(.system(size: 12))
                        .help(L("Cambi di app", "App switches"))
                }
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Muted(L("CATEGORIE", "CATEGORIES"))
                        if categories.isEmpty { Muted(L("Ancora nessun dato", "No data yet")) }
                        ForEach(categories, id: \.category) { item in
                            HStack {
                                Circle().fill(item.category.color).frame(width: 7, height: 7)
                                Text(item.category.title).font(.system(size: 12))
                                Spacer()
                                Muted(durationText(item.seconds))
                            }
                        }
                    }
                    .frame(width: 170, alignment: .leading)
                    ZStack {
                        Chart(categories, id: \.category) { item in
                            SectorMark(angle: .value("Time", item.seconds), innerRadius: .ratio(0.68), angularInset: 1.5)
                                .foregroundStyle(item.category.color)
                        }
                        VStack(spacing: 0) {
                            Text(durationText(screenTime.total)).font(.system(size: 14, weight: .bold))
                            Muted(L("oggi", "today"))
                        }
                    }
                    .frame(width: 130, height: 130)
                    .accessibilityElement()
                    .accessibilityLabel(L("Totale di oggi \(durationText(screenTime.total))", "Today's total \(durationText(screenTime.total))"))
                    VStack(alignment: .leading, spacing: 6) {
                        if let current = screenTime.current {
                            HStack(spacing: 8) {
                                appIcon(current)
                                VStack(alignment: .leading, spacing: 0) {
                                    Muted(L("Adesso", "Now"))
                                    Text(screenTime.name(current)).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                }
                                Spacer()
                                Muted(durationText(context.date.timeIntervalSince(screenTime.currentSince)))
                            }
                            .padding(8).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                        }
                        Muted(L("APP PIÙ USATE", "TOP APPS"))
                        ForEach(screenTime.topApps, id: \.bundle) { app in
                            HStack(spacing: 8) {
                                appIcon(app.bundle)
                                Text(screenTime.name(app.bundle)).font(.system(size: 12)).lineLimit(1)
                                Spacer()
                                Muted(durationText(app.seconds))
                            }
                        }
                    }
                }
            }
        }
        .frame(height: 300, alignment: .top)
    }

    private func appIcon(_ bundle: String) -> some View {
        Group {
            if let image = screenTime.icon(bundle) { Image(nsImage: image).resizable() } else { Image(systemName: "app") }
        }
        .frame(width: 20, height: 20)
    }
}
