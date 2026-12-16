import AppKit
import Combine

enum Tab: String { case today, dev }

@MainActor
final class Model: ObservableObject {
    @Published var tab = Tab(rawValue: UserDefaults.standard.string(forKey: "tab") ?? "") ?? .today {
        didSet {
            UserDefaults.standard.set(tab.rawValue, forKey: "tab")
            refresh()
        }
    }
    @Published var topInset: CGFloat = 8
    @Published var draft = ""
    var draftInProgress: Bool { !draft.isEmpty }

    let agenda = Agenda()
    let focus = FocusTimer()
    let system = SystemStats()
    let notes = Notes()
    let terminals = Terminals()
    let hosts = Hosts()
    let limits = Limits()
    let vpn = VPN()
    let updater = Updater()

    private var timer: Timer?

    /// Data is refreshed only while the panel is on screen.
    func opened() {
        updater.dismissMessage()
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func closed() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        switch tab {
        case .today:
            agenda.refresh()
            system.refresh()
        case .dev:
            terminals.refresh()
            hosts.refresh()
            limits.refresh()
            vpn.refresh()
        }
    }

    func saveNote() {
        notes.add(draft)
        draft = ""
    }
}
