// Copied from HostsSwap: one administrator process, password asked once.
import CryptoKit
import Darwin
import Foundation
import Security

/// Processo amministratore avviato una sola volta (password richiesta una volta)
/// che resta in vita finché l'app è aperta. Ci parla solo l'app, tramite una pipe privata:
/// quando l'app si chiude la pipe si chiude e il processo termina.
final class Privileged {
    enum Failure: LocalizedError {
        case cancelled
        case message(String)
        var errorDescription: String? {
            switch self {
            case .cancelled: return L("Autorizzazione annullata.", "Authorization cancelled.")
            case .message(let text): return text
            }
        }
    }

    // AuthorizationExecuteWithPrivileges è deprecata e non esposta a Swift: va cercata a runtime.
    private typealias Execute = @convention(c) (
        AuthorizationRef, UnsafePointer<CChar>, UInt32,
        UnsafePointer<UnsafeMutablePointer<CChar>?>,
        UnsafeMutablePointer<UnsafeMutablePointer<FILE>?>?
    ) -> OSStatus

    private var pipe: UnsafeMutablePointer<FILE>?
    var isRunning: Bool { pipe != nil }
    // Lo svuotamento gira in background: un solo dialogo alla volta sulla pipe.
    private let lock = NSLock()

    // Riceve righe "hash_attuale hash_nuovo contenuto_base64" oppure "FLUSH".
    private static let script = """
    [ "$EUID" = 0 ] || { echo NOROOT; exit 1; }
    echo READY
    plist=/Library/LaunchDaemons/local.hostsswap.cleanup.plist
    # Pulizia al prossimo avvio: toglie le righe temporanee e poi elimina se stessa.
    # Il file viene solo copiato, non caricato: launchd lo esegue al riavvio.
    install_cleanup() {
      /bin/cat > "$plist" <<'PLIST' && /bin/chmod 644 "$plist"
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0"><dict>
      <key>Label</key><string>local.hostsswap.cleanup</string>
      <key>RunAtLoad</key><true/>
      <key>ProgramArguments</key><array>
        <string>/bin/sh</string><string>-c</string>
        <string>/usr/bin/sed -i '' -e '/# HostsSwap-temp$/d' -e '/# HostsBar-temp$/d' /private/etc/hosts; /usr/bin/dscacheutil -flushcache; /bin/rm -f /Library/LaunchDaemons/local.hostsswap.cleanup.plist</string>
      </array>
    </dict></plist>
    PLIST
    }
    # Non usare killall: qui l'utente reale non è root e killall cercherebbe solo
    # tra i suoi processi, senza trovare mDNSResponder. kill con il PID funziona.
    flush_dns() {
      /usr/bin/dscacheutil -flushcache >/dev/null 2>&1 || { echo "ERR dscacheutil"; return 1; }
      pid=$(/usr/bin/pgrep -x mDNSResponder) && kill -HUP $pid 2>/dev/null \\
        || { echo "ERR mDNSResponder"; return 1; }
    }
    sum() { /usr/bin/shasum -a 256 < "$1" | /usr/bin/cut -c1-64; }
    while IFS=' ' read -r old new data; do
      if [ "$old" = FLUSH ]; then
        flush_dns && echo OK
        continue
      fi
      t=$(/usr/bin/mktemp /private/etc/hosts.hostsswap.XXXXXX) || { echo ERR; continue; }
      if printf %s "$data" | /usr/bin/base64 -D > "$t" \\
        && [ "$(sum "$t")" = "$new" ] \\
        && [ "$(sum /private/etc/hosts)" = "$old" ] \\
        && /bin/cp -p /private/etc/hosts /private/etc/hosts.hostsswap.bak \\
        && /usr/sbin/chown root:wheel "$t" \\
        && /bin/chmod 644 "$t" \\
        && /bin/mv -f "$t" /private/etc/hosts
      then
        flush_dns >/dev/null
        if /usr/bin/grep -q '# HostsSwap-temp$' /private/etc/hosts && ! install_cleanup; then
          echo NOCLEAN
        else
          echo OK
        fi
      else
        /bin/rm -f "$t"
        echo ERR
      fi
    done
    """

    /// Chiede la password e avvia il processo. Non fa nulla se è già attivo.
    func start() throws {
        if pipe != nil { return }
        signal(SIGPIPE, SIG_IGN)

        var reference: AuthorizationRef?
        guard AuthorizationCreate(nil, nil, [], &reference) == errAuthorizationSuccess,
              let auth = reference else {
            throw Failure.message(L("Impossibile creare l'autorizzazione.", "Could not create the authorization."))
        }
        defer { AuthorizationFree(auth, []) }

        let status: OSStatus = "system.privilege.admin".withCString { name in
            var item = AuthorizationItem(name: name, valueLength: 0, value: nil, flags: 0)
            return withUnsafeMutablePointer(to: &item) { items in
                var rights = AuthorizationRights(count: 1, items: items)
                return AuthorizationCopyRights(
                    auth, &rights, nil, [.interactionAllowed, .extendRights, .preAuthorize], nil)
            }
        }
        if status == errAuthorizationCanceled { throw Failure.cancelled }
        guard status == errAuthorizationSuccess else {
            throw Failure.message(L("Autorizzazione rifiutata (codice \(status)).", "Authorization denied (code \(status))."))
        }

        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2),
                                 "AuthorizationExecuteWithPrivileges") else {
            throw Failure.message(L("Questa versione di macOS non permette di avviare il processo amministratore.", "This version of macOS cannot start the administrator process."))
        }
        let execute = unsafeBitCast(symbol, to: Execute.self)

        // -p: senza, bash abbandona i privilegi di root.
        let arguments: [UnsafeMutablePointer<CChar>?] =
            [strdup("-p"), strdup("-c"), strdup(Self.script), nil]
        defer { arguments.forEach { free($0) } }
        var channel: UnsafeMutablePointer<FILE>?
        let result = arguments.withUnsafeBufferPointer {
            execute(auth, "/bin/bash", 0, $0.baseAddress!, &channel)
        }
        guard result == errAuthorizationSuccess, let channel else {
            throw Failure.message(L("Avvio del processo amministratore non riuscito (codice \(result)).", "Could not start the administrator process (code \(result))."))
        }
        pipe = channel
        guard readReply() == "READY" else {
            stop()
            throw Failure.message(L("Il processo amministratore non ha ottenuto i privilegi.", "The administrator process did not get privileges."))
        }
    }

    private func stop() {
        if let pipe { fclose(pipe) }
        pipe = nil
    }

    private func readReply() -> String? {
        guard let pipe else { return nil }
        var buffer = [CChar](repeating: 0, count: 64)
        guard fgets(&buffer, Int32(buffer.count), pipe) != nil else { return nil }
        return String(cString: buffer).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Svuota la cache DNS del Mac.
    func flushDNS() throws {
        lock.lock()
        defer { lock.unlock() }
        try start()
        guard let pipe else { throw Failure.message(L("Processo amministratore non attivo.", "The administrator process is not running.")) }
        fseek(pipe, 0, SEEK_CUR)
        guard fputs("FLUSH\n", pipe) >= 0, fflush(pipe) == 0 else {
            stop()
            throw Failure.message(L("Il processo amministratore si è chiuso: riprova.", "The administrator process quit: try again."))
        }
        fseek(pipe, 0, SEEK_CUR)
        let reply = readReply()
        switch reply {
        case "OK": return
        case let text? where text.hasPrefix("ERR"):
            throw Failure.message(L("Svuotamento della cache DNS non riuscito (\(text.dropFirst(4))).", "Could not flush the DNS cache (\(text.dropFirst(4)))."))
        default:
            stop()
            throw Failure.message(L("Il processo amministratore non risponde: riprova.", "The administrator process is not responding: try again."))
        }
    }

    /// - expected: contenuto di /etc/hosts su cui è stata calcolata la modifica.
    func writeHosts(_ content: String, expected: Data) throws {
        lock.lock()
        defer { lock.unlock() }
        try start()
        guard let pipe else { throw Failure.message(L("Processo amministratore non attivo.", "The administrator process is not running.")) }
        let data = Data(content.utf8)
        let line = "\(Self.sha256(expected)) \(Self.sha256(data)) \(data.base64EncodedString())\n"
        // fseek tra lettura e scrittura è richiesto da stdio; su una pipe è innocuo.
        fseek(pipe, 0, SEEK_CUR)
        guard fputs(line, pipe) >= 0, fflush(pipe) == 0 else {
            stop()
            throw Failure.message(L("Il processo amministratore si è chiuso: riprova.", "The administrator process quit: try again."))
        }
        fseek(pipe, 0, SEEK_CUR)
        switch readReply() {
        case "OK":
            return
        case "NOCLEAN":
            throw Failure.message(L("Host scritto, ma non è stato possibile programmare la rimozione al riavvio: toglilo a mano.", "Host written, but removal at restart could not be scheduled: remove it by hand."))
        case "ERR":
            throw Failure.message(L("Scrittura non riuscita: /etc/hosts potrebbe essere cambiato nel frattempo. Riprova.", "Write failed: /etc/hosts may have changed in the meantime. Try again."))
        default:
            stop()
            throw Failure.message(L("Il processo amministratore non risponde: riprova.", "The administrator process is not responding: try again."))
        }
    }
}
