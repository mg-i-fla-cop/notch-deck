import CryptoKit
import Foundation

/// Time-based one-time codes (RFC 6238).
struct TOTP: Codable {
    var secret: Data
    var digits = 6
    var period = 30
    var algorithm = Algorithm.SHA1

    enum Algorithm: String, Codable { case SHA1, SHA256, SHA512 }

    /// Accepts an otpauth:// address or the bare base32 setup key.
    init?(_ text: String) {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var key = input
        if input.lowercased().hasPrefix("otpauth://") {
            guard let parts = URLComponents(string: input), parts.host?.lowercased() == "totp" else { return nil }
            var query: [String: String] = [:]
            for item in parts.queryItems ?? [] { query[item.name.lowercased()] = item.value }
            key = query["secret"] ?? ""
            digits = Int(query["digits"] ?? "") ?? 6
            period = Int(query["period"] ?? "") ?? 30
            guard let named = Algorithm(rawValue: (query["algorithm"] ?? "SHA1").uppercased()) else { return nil }
            algorithm = named
        }
        guard (6...8).contains(digits), period > 0, let data = TOTP.base32(key), data.count >= 10 else { return nil }
        secret = data
    }

    static func base32(_ text: String) -> Data? {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var bits = 0, value = 0
        var bytes: [UInt8] = []
        for character in text.uppercased() where !" -=".contains(character) {
            guard let index = alphabet.firstIndex(of: character) else { return nil }
            value = (value << 5 | index) & 0xFFFF
            bits += 5
            if bits >= 8 {
                bits -= 8
                bytes.append(UInt8((value >> bits) & 0xFF))
            }
        }
        return Data(bytes)
    }

    func code(at date: Date = Date()) -> String {
        var counter = UInt64(date.timeIntervalSince1970 / Double(period)).bigEndian
        let message = Data(bytes: &counter, count: 8)
        let key = SymmetricKey(data: secret)
        let mac: [UInt8]
        switch algorithm {
        case .SHA256: mac = Array(HMAC<SHA256>.authenticationCode(for: message, using: key))
        case .SHA512: mac = Array(HMAC<SHA512>.authenticationCode(for: message, using: key))
        case .SHA1: mac = Array(HMAC<Insecure.SHA1>.authenticationCode(for: message, using: key))
        }
        let offset = Int(mac[mac.count - 1] & 0x0F)
        let number = mac[offset..<offset + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) } & 0x7FFF_FFFF
        let text = String(number % UInt32(pow(10, Double(digits))))
        return String(repeating: "0", count: max(0, digits - text.count)) + text
    }

    /// Seconds left before the current code changes.
    func secondsLeft(at date: Date = Date()) -> Double {
        Double(period) - date.timeIntervalSince1970.truncatingRemainder(dividingBy: Double(period))
    }
}
