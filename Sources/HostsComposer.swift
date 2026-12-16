// Copied from HostsSwap (Sources/HostsCore), so both apps write the same block.
import Foundation

/// Logica pura (senza UI) per comporre /etc/hosts.
/// HostsSwap gestisce solo il blocco tra i due marcatori: tutto il resto è la "base".
public enum HostsComposer {
    public static let begin = "# >>> HostsSwap >>> "
        + L("blocco gestito, non modificare a mano", "managed block, do not edit by hand")
    public static let end = "# <<< HostsSwap <<<"
    // Si riconoscono anche i marcatori del vecchio nome (HostsBar), per non perdere nulla.
    private static let beginPrefixes = ["# >>> HostsSwap >>>", "# >>> HostsBar >>>"]
    private static let endPrefixes = ["# <<< HostsSwap <<<", "# <<< HostsBar <<<"]

    private static func isBegin(_ line: String) -> Bool { beginPrefixes.contains { line.hasPrefix($0) } }
    private static func isEnd(_ line: String) -> Bool { endPrefixes.contains { line.hasPrefix($0) } }

    public static func containsMarkers(_ text: String) -> Bool {
        lines(text).contains { isBegin($0) || isEnd($0) }
    }

    public static func hasLegacyMarkers(_ text: String) -> Bool {
        lines(text).contains { $0.hasPrefix(beginPrefixes[1]) }
    }

    /// Per i confronti: ignora la lingua del commento sulla riga di inizio blocco.
    public static func normalized(_ text: String) -> String {
        trimmed(lines(text).map { isBegin($0) ? begin : $0 })
    }

    /// Le righe che finiscono così vengono tolte al riavvio successivo.
    public static let temporaryTag = "# HostsSwap-temp"

    public static func isTemporary(_ line: String) -> Bool {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.hasSuffix(temporaryTag) || text.hasSuffix("# HostsBar-temp")
    }

    public static func temporaryCount(in text: String) -> Int {
        lines(text).filter(isTemporary).count
    }

    public static func removingTemporary(from text: String) -> String {
        trimmed(lines(text).filter { !isTemporary($0) }) + "\n"
    }

    public struct Section {
        public let name: String
        public let content: String
        public init(name: String, content: String) {
            self.name = name
            self.content = content
        }
    }

    private static func lines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
    }

    private static func trimmed(_ all: [String]) -> String {
        var result = all
        while let last = result.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            result.removeLast()
        }
        return result.joined(separator: "\n")
    }

    /// Restituisce la parte esterna al blocco gestito, oppure nil se i marcatori sono corrotti.
    public static func base(of text: String) -> String? {
        var base: [String] = []
        var inside = false
        for line in lines(text) {
            if isBegin(line) {
                if inside { return nil }
                inside = true
            } else if isEnd(line) {
                if !inside { return nil }
                inside = false
            } else if !inside {
                base.append(line)
            }
        }
        return inside ? nil : trimmed(base)
    }

    /// Nomi dei profili presenti nel blocco gestito, cioè davvero applicati.
    public static func appliedNames(in text: String) -> Set<String> {
        var names: Set<String> = []
        var inside = false
        for line in lines(text) {
            if isBegin(line) {
                inside = true
            } else if isEnd(line) {
                inside = false
            } else if inside, line.hasPrefix("# --- "), line.hasSuffix(" ---"), line.count > 10 {
                names.insert(String(line.dropFirst(6).dropLast(4)))
            }
        }
        return names
    }

    public static func headerName(_ name: String) -> String {
        name.components(separatedBy: .newlines).joined(separator: " ")
    }

    public static func compose(base: String, sections: [Section]) -> String {
        var out = trimmed(lines(base)) + "\n"
        guard !sections.isEmpty else { return out }
        out += "\n" + begin + "\n"
        for section in sections {
            let name = headerName(section.name)
            out += "# --- \(name) ---\n"
            let body = lines(section.content).filter {
                !isBegin($0) && !isEnd($0)
            }
            let text = trimmed(body)
            if !text.isEmpty { out += text + "\n" }
        }
        out += end + "\n"
        return out
    }

    private static func fields(_ line: String) -> [String] {
        let code = line.prefix { $0 != "#" }
        return code.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
    }

    /// "v4", "v6" oppure nil se non è un indirizzo IP.
    static func family(_ address: String) -> String? {
        var v4 = in_addr()
        if inet_pton(AF_INET, address, &v4) == 1 { return "v4" }
        let noZone = String(address.prefix { $0 != "%" })
        var v6 = in6_addr()
        if inet_pton(AF_INET6, noZone, &v6) == 1 { return "v6" }
        return nil
    }

    public struct Issue {
        public let line: Int       // da 1
        public let text: String
        public let reason: String
    }

    /// Righe non valide, con testo e motivo.
    public static func issues(in text: String) -> [Issue] {
        text.components(separatedBy: "\n").enumerated().compactMap { index, raw in
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = fields(line)
            guard let first = parts.first else { return nil }
            let reason: String
            if family(first) == nil {
                reason = L("\"\(first)\" non è un indirizzo IP", "\"\(first)\" is not an IP address")
            } else if parts.count < 2 {
                reason = L("manca il nome host", "missing host name")
            } else {
                return nil
            }
            return Issue(line: index + 1, text: line, reason: reason)
        }
    }

    /// Hostname associati a IP diversi (stessa famiglia): su macOS non è ovvio quale vinca.
    public static func conflicts(in text: String) -> [String] {
        var seen: [String: Set<String>] = [:]
        for line in lines(text) {
            let parts = fields(line)
            guard parts.count >= 2, !parts[0].hasPrefix("fe80"), let fam = family(parts[0]) else { continue }
            for host in parts.dropFirst() {
                seen["\(host.lowercased()) (IP\(fam))", default: []].insert(parts[0])
            }
        }
        return seen.filter { $0.value.count > 1 }.keys.sorted()
    }
}
