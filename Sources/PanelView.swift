import SwiftUI

private let cardColor = Color(red: 0.09, green: 0.09, blue: 0.10)
private let chipColor = Color(red: 0.18, green: 0.18, blue: 0.21)

private struct HeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct Card<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(title, systemImage: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            content
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(cardColor, in: RoundedRectangle(cornerRadius: 18))
    }
}

struct Chip: View {
    let title: String
    var color = chipColor
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(color, in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
    }
}

struct Bar: View {
    let label: String
    let detail: String
    let percent: Double
    let color: Color

    var body: some View {
        VStack(spacing: 5) {
            HStack { Text(label); Spacer(); Text(detail).foregroundStyle(.secondary) }.font(.system(size: 12))
            GeometryReader { space in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.16))
                    Capsule().fill(color).frame(width: space.size.width * min(max(percent, 0), 100) / 100)
                }
            }
            .frame(height: 6)
        }
    }
}

struct Muted: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 12)).foregroundStyle(.secondary) }
}

struct PanelView: View {
    @ObservedObject var model: Model
    let onHeight: (CGFloat) -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                tabButton(L("Oggi", "Today"), .today)
                tabButton(L("Sviluppo", "Develop"), .dev)
            }
            .padding(4).background(cardColor, in: RoundedRectangle(cornerRadius: 12))
            if model.tab == .today {
                TodayView(model: model, agenda: model.agenda, focus: model.focus,
                          system: model.system, notes: model.notes)
            } else {
                DevView(terminals: model.terminals, hosts: model.hosts, limits: model.limits, vpn: model.vpn)
            }
            UpdateRow(updater: model.updater)
        }
        .padding(16)
        .frame(width: PanelController.width)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color.black, in: RoundedRectangle(cornerRadius: 28))
        .background(GeometryReader { Color.clear.preference(key: HeightKey.self, value: $0.size.height) })
        .onPreferenceChange(HeightKey.self, perform: onHeight)
        .frame(maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private func tabButton(_ title: String, _ tab: Tab) -> some View {
        Button { model.tab = tab } label: {
            Text(title).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(model.tab == tab ? Color.white : Color.secondary)
                .frame(maxWidth: .infinity).padding(.vertical, 7)
                .background(model.tab == tab ? chipColor : .clear, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct TodayView: View {
    @ObservedObject var model: Model
    @ObservedObject var agenda: Agenda
    @ObservedObject var focus: FocusTimer
    @ObservedObject var system: SystemStats
    @ObservedObject var notes: Notes

    var body: some View {
        VStack(spacing: 10) {
            Card(title: L("Prossima riunione", "Next meeting"), icon: "calendar") {
                if agenda.denied {
                    Muted(L("Consenti l'accesso in Impostazioni > Privacy > Calendari",
                            "Allow access in Settings > Privacy > Calendars"))
                } else if let next = agenda.meetings.first {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(next.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            Muted("\(time(next.start)) · \(countdown(next))")
                        }
                        Spacer()
                        if let link = next.link {
                            Chip(title: L("Entra", "Join"), color: .blue) { NSWorkspace.shared.open(link) }
                        }
                    }
                } else {
                    Muted(L("Nient'altro per oggi", "Nothing else today"))
                }
            }
            if agenda.meetings.count > 1 {
                Card(title: L("Più tardi", "Later"), icon: "clock") {
                    ForEach(agenda.meetings.dropFirst()) { meeting in
                        HStack(spacing: 12) {
                            Muted(time(meeting.start))
                            Text(meeting.title).font(.system(size: 12)).lineLimit(1)
                        }
                    }
                }
            }
            HStack(alignment: .top, spacing: 10) {
                Card(title: "Focus", icon: "timer") {
                    HStack {
                        Text(focus.text).font(.system(size: 22, weight: .bold)).monospacedDigit()
                        Spacer()
                        Chip(title: focus.running ? L("Pausa", "Pause") : L("Avvia", "Start")) { focus.toggle() }
                        Chip(title: L("Azzera", "Reset")) { focus.reset() }
                    }
                }
                Card(title: L("Sistema", "System"), icon: "cpu") {
                    Bar(label: "CPU", detail: "\(Int(system.cpu))%", percent: system.cpu, color: .blue)
                    Bar(label: "RAM", detail: "\(Int(system.ram))%", percent: system.ram, color: .purple)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Card(title: L("Nota rapida", "Quick note"), icon: "note.text") {
                TextField(L("Scrivi e premi Invio", "Type and press Return"), text: $model.draft)
                    .textFieldStyle(.plain).font(.system(size: 13))
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(chipColor, in: RoundedRectangle(cornerRadius: 9))
                    .onSubmit { model.saveNote() }
                    .onExitCommand { model.draft = "" }
                ForEach(Array(notes.latest.enumerated()), id: \.offset) { _, note in
                    Button { notes.openFile() } label: { Muted(note).lineLimit(1) }.buttonStyle(.plain)
                }
            }
        }
    }

    private func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    private func countdown(_ meeting: Meeting) -> String {
        let minutes = Int((meeting.start.timeIntervalSinceNow / 60).rounded(.up))
        if minutes <= 0 { return L("in corso", "now") }
        if minutes < 60 { return L("tra \(minutes) min", "in \(minutes) min") }
        return L("tra \(minutes / 60) h \(minutes % 60) min", "in \(minutes / 60) h \(minutes % 60) min")
    }
}

struct UpdateRow: View {
    @ObservedObject var updater: Updater

    var body: some View {
        HStack(spacing: 10) {
            switch updater.status {
            case .checking: Muted(L("Controllo aggiornamenti…", "Checking for updates…"))
            case .installing: Muted(L("Installazione dell'aggiornamento…", "Installing the update…"))
            case .upToDate: Muted(L("Sei aggiornato", "You are up to date"))
            case .failed(let text): Muted(text)
            case .idle:
                if let release = updater.available {
                    Muted(L("Disponibile la versione \(release.version)", "Version \(release.version) is available"))
                    Chip(title: L("Aggiorna e riavvia", "Update and restart"), color: .blue) { updater.install() }
                }
            }
            Spacer()
            Button { updater.check(manual: true) } label: { Muted("v" + updater.current) }
                .buttonStyle(.plain)
                .help(L("Controlla aggiornamenti", "Check for updates"))
        }
        .padding(.horizontal, 4)
    }
}

struct DevView: View {
    @ObservedObject var terminals: Terminals
    @ObservedObject var hosts: Hosts
    @ObservedObject var limits: Limits
    @ObservedObject var vpn: VPN

    var body: some View {
        VStack(spacing: 10) {
            Card(title: L("Terminali", "Terminals"), icon: "terminal") {
                if terminals.sessions.isEmpty { Muted(L("Nessun terminale aperto", "No open terminal")) }
                ForEach(terminals.sessions.prefix(5)) { session in
                    Button { terminals.focus(session) } label: {
                        HStack(spacing: 10) {
                            Circle().fill(session.busy ? Color.green : Color.gray).frame(width: 8, height: 8)
                            Text(session.command).font(.system(size: 12, design: .monospaced))
                                .lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Muted(session.busy ? L("in esecuzione", "running") : L("pronto", "idle"))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L("Porta in primo piano", "Bring to front"))
                }
                Chip(title: L("Nuovo terminale", "New terminal")) { terminals.openNew() }
            }
            HStack(alignment: .top, spacing: 10) {
                Card(title: "HostsSwap", icon: "server.rack") {
                    if hosts.profiles.isEmpty { Muted(L("Nessun profilo", "No profile")) }
                    ForEach(hosts.profiles.prefix(8)) { profile in
                        HStack {
                            Text(profile.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            Spacer()
                            Toggle("", isOn: Binding(get: { profile.active }, set: { _ in hosts.toggle(profile) }))
                                .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                        }
                    }
                    if let problem = hosts.problem { Muted(problem) }
                    Chip(title: L("Apri HostsSwap", "Open HostsSwap")) { hosts.openApp() }
                }
                Card(title: L("Limiti AI", "AI limits"), icon: "gauge.medium") {
                    provider("Claude", limits.claude, .orange)
                    provider("Codex", limits.codex, .blue)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Card(title: "VPN", icon: "lock.shield") {
                if vpn.connections.isEmpty { Muted(L("Nessuna VPN trovata", "No VPN found")) }
                ForEach(vpn.connections.prefix(8)) { connection in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(connection.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            Muted("\(connection.detail) · \(status(connection.state))")
                        }
                        Spacer()
                        if connection.kind == .tunnelblick {
                            Button { LoginWindow.show(connection.target) } label: {
                                Image(systemName: Login.configured.contains(connection.target) ? "key.fill" : "key")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help(L("Accesso automatico", "Automatic login"))
                        }
                        Chip(title: connection.state == .off ? L("Connetti", "Connect") : L("Disconnetti", "Disconnect"),
                             color: connection.state == .off ? .blue : chipColor) { vpn.toggle(connection) }
                    }
                }
                if let problem = vpn.problem { Muted(problem) }
                if vpn.needsPermission {
                    HStack {
                        Muted(L("Tunnelblick: manca il permesso di Automazione", "Tunnelblick: Automation permission missing"))
                        Spacer()
                        Chip(title: L("Consenti", "Allow")) { vpn.openAutomationSettings() }
                    }
                }
                if vpn.wireGuardEmpty {
                    HStack {
                        Muted(L("WireGuard: macOS non elenca nessun tunnel", "WireGuard: macOS lists no tunnel"))
                        Spacer()
                        Chip(title: L("Apri WireGuard", "Open WireGuard")) { vpn.openWireGuard() }
                    }
                }
                Muted(vpn.summary).opacity(0.6)
            }
        }
    }

    private func status(_ state: VPNState) -> String {
        switch state {
        case .on: return L("connessa", "connected")
        case .off: return L("disconnessa", "disconnected")
        case .changing: return L("in corso…", "working…")
        }
    }

    @ViewBuilder
    private func provider(_ name: String, _ outcome: Outcome, _ color: Color) -> some View {
        if let problem = outcome.problem {
            Muted("\(name): \(problem)")
        }
        ForEach(outcome.limits.prefix(3)) { limit in
            Bar(label: "\(name) · \(limit.name)", detail: "\(Int(limit.percent.rounded()))%",
                percent: limit.percent, color: color)
        }
    }
}
