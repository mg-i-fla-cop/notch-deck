import AppKit

// MARK: - Terminals

struct Session: Identifiable {
    let id: String        // tty
    let command: String
    let busy: Bool
}

/// The foreground command of every open terminal.
@MainActor
final class Terminals: ObservableObject {
    @Published private(set) var sessions: [Session] = []
    private var loading = false

    func refresh() {
        guard !loading else { return }
        loading = true
        Task { @MainActor in
            sessions = await Task.detached { Terminals.read() }.value
            loading = false
        }
    }

    nonisolated static func read() -> [Session] {
        let output = runTool("/bin/ps", ["-axo", "pid=,pgid=,tpgid=,tty=,command="]).output
        var found: [String: Session] = [:]
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true).map(String.init)
            guard parts.count == 5, parts[0] == parts[1], parts[1] == parts[2], parts[3].hasPrefix("ttys") else { continue }
            var words = parts[4].split(separator: " ").map(String.init)
            guard let first = words.first else { continue }
            let name = (first as NSString).lastPathComponent.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            words[0] = name
            let shell = ["zsh", "bash", "fish", "sh", "login"].contains(name) && words.count == 1
            found[parts[3]] = Session(id: parts[3], command: words.joined(separator: " "), busy: !shell)
        }
        return found.values.sorted { ($0.busy ? 0 : 1, $0.id) < ($1.busy ? 0 : 1, $1.id) }
    }
}

// MARK: - HostsSwap (read only: changing /etc/hosts stays in HostsSwap)

struct HostProfile: Identifiable {
    let id: String
    let name: String
    let active: Bool
}

@MainActor
final class Hosts: ObservableObject {
    @Published private(set) var profiles: [HostProfile] = []

    private struct Saved: Decodable { let id: String; let name: String }

    func refresh() {
        let file = supportFolder.appendingPathComponent("HostsSwap/profiles.json")
        guard let data = try? Data(contentsOf: file),
              let saved = try? JSONDecoder().decode([Saved].self, from: data) else {
            profiles = []
            return
        }
        let hosts = (try? String(contentsOfFile: "/etc/hosts", encoding: .utf8)) ?? ""
        let headers = Set(hosts.split(whereSeparator: \.isNewline).map(String.init))
        profiles = saved.map { HostProfile(id: $0.id, name: $0.name, active: headers.contains("# --- \($0.name) ---")) }
    }

    func openApp() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "local.hostsswap") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}

// MARK: - VPN (Tunnelblick)

struct Connection: Identifiable {
    var id: String { name }
    let name: String
    let state: String
    var connected: Bool { state == "CONNECTED" }
    var idle: Bool { state == "EXITING" }
}

@MainActor
final class VPN: ObservableObject {
    @Published private(set) var connections: [Connection] = []
    @Published private(set) var running = false
    private var loading = false

    func refresh() {
        // Never launch Tunnelblick just to look at it.
        running = !NSRunningApplication.runningApplications(withBundleIdentifier: "net.tunnelblick.tunnelblick").isEmpty
        guard running else { connections = []; return }
        guard !loading else { return }
        loading = true
        Task { @MainActor in
            connections = await Task.detached { VPN.read() }.value
            loading = false
        }
    }

    nonisolated static func read() -> [Connection] {
        let script = """
        tell application "Tunnelblick"
            set out to ""
            repeat with c in configurations
                set out to out & (name of c) & tab & (state of c) & linefeed
            end repeat
            return out
        end tell
        """
        return runTool("/usr/bin/osascript", ["-e", script]).output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t").map(String.init)
            return parts.count == 2 ? Connection(name: parts[0], state: parts[1]) : nil
        }
    }

    func toggle(_ connection: Connection) {
        let verb = connection.idle ? "connect" : "disconnect"
        // The name is passed as an argument, never pasted into the script.
        let script = ["-e", "on run argv", "-e", "tell application \"Tunnelblick\" to \(verb) (item 1 of argv)",
                      "-e", "end run", connection.name]
        Task.detached { _ = runTool("/usr/bin/osascript", script) }
    }

    func openApp() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "net.tunnelblick.tunnelblick") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}
