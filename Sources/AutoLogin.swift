import LocalAuthentication
import Security
import SwiftUI

/// What is needed to log in to one Tunnelblick configuration. Kept in the Keychain.
struct Login: Codable {
    var username: String
    var fixed: String
    var totp: TOTP
    var codeFirst = false

    func password(at date: Date = Date()) -> String {
        codeFirst ? totp.code(at: date) + fixed : fixed + totp.code(at: date)
    }

    private static let service = "it.rocco.notchdeck.vpn"
    private static let listKey = "autoLogin"

    /// Names only, so the panel never has to open the Keychain to draw itself.
    static var configured: [String] { UserDefaults.standard.stringArray(forKey: listKey) ?? [] }

    private static func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: name]
    }

    static func load(_ name: String) -> Login? {
        var request = query(name)
        request[kSecReturnData as String] = true
        var result: AnyObject?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Login.self, from: data)
    }

    func save(_ name: String) -> Bool {
        guard let data = try? JSONEncoder().encode(self) else { return false }
        // Update in place, so a failed write never loses the login already stored.
        var status = SecItemUpdate(Login.query(name) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = Login.query(name)
            item[kSecValueData as String] = data
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { return false }
        if !Login.configured.contains(name) {
            UserDefaults.standard.set(Login.configured + [name], forKey: Login.listKey)
        }
        return true
    }

    static func remove(_ name: String) {
        SecItemDelete(query(name) as CFDictionary)
        UserDefaults.standard.set(configured.filter { $0 != name }, forKey: listKey)
    }

    /// Touch ID, Apple Watch or the Mac password.
    static func confirm(_ reason: String) async -> Bool {
        (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}

private struct LoginForm: View {
    let name: String
    let close: () -> Void
    @State private var username = ""
    @State private var fixed = ""
    @State private var key = ""
    @State private var codeFirst = false
    @State private var failed = false
    private let exists: Bool

    init(name: String, close: @escaping () -> Void) {
        self.name = name
        self.close = close
        exists = Login.configured.contains(name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(name).font(.headline)
            TextField(L("Nome utente", "Username"), text: $username)
            SecureField(L("Parte fissa del codice", "Fixed part of the code"), text: $fixed)
            SecureField(L("Chiave TOTP o indirizzo otpauth://", "TOTP setup key or otpauth:// address"), text: $key)
            Toggle(L("Il codice TOTP va prima della parte fissa", "The TOTP code goes before the fixed part"), isOn: $codeFirst)
            if let totp = TOTP(key) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(L("Codice ora: \(totp.code(at: context.date)). Deve coincidere con quello di Password.",
                           "Code now: \(totp.code(at: context.date)). It must match the one in Passwords."))
                        .font(.callout).monospacedDigit()
                }
            } else if !key.isEmpty {
                Text(L("Chiave non valida", "Invalid key")).font(.callout).foregroundStyle(.red)
            }
            if failed { Text(L("Salvataggio non riuscito", "Could not save")).foregroundStyle(.red) }
            HStack {
                if exists {
                    Button(L("Rimuovi", "Remove"), role: .destructive) { Login.remove(name); close() }
                }
                Spacer()
                Button(L("Annulla", "Cancel"), action: close).keyboardShortcut(.cancelAction)
                Button(L("Salva", "Save")) {
                    guard let totp = TOTP(key) else { return }
                    let login = Login(username: username, fixed: fixed, totp: totp, codeFirst: codeFirst)
                    if login.save(name) { close() } else { failed = true }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(username.isEmpty || fixed.isEmpty || TOTP(key) == nil)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(20)
        .frame(width: 420)
    }
}

/// The panel closes on its own, so the form lives in an ordinary window.
@MainActor
enum LoginWindow {
    private static var window: NSWindow?

    static func show(_ name: String) {
        window?.close()
        let new = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        new.title = L("Accesso automatico VPN", "Automatic VPN login")
        new.isReleasedWhenClosed = false
        new.level = .floating
        new.contentViewController = NSHostingController(rootView: LoginForm(name: name) { [weak new] in new?.close() })
        new.center()
        window = new
        NSApp.activate(ignoringOtherApps: true)
        new.makeKeyAndOrderFront(nil)
    }
}
