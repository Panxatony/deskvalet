import ButlerKit
import Foundation
import Security

struct KeychainError: JobFailure, LocalizedError {
    let status: OSStatus
    /// Hat der Nutzer den Zugriff abgelehnt, soll macOS nicht gleich wieder danach fragen.
    var needsUserAction: Bool { status == errSecUserCanceled || status == errSecAuthFailed }
    var errorDescription: String? {
        tr("Schlüsselbund", "Keychain") + ": \(SecCopyErrorMessageString(status, nil) as String? ?? "\(status)")"
    }
}

enum Keychain {
    /// Der Dienst trägt noch den früheren Namen „Mr Butler“, sonst wären gespeicherte Passwörter nicht mehr auffindbar.
    private static func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "Mr Butler SMB", kSecAttrAccount: account]
    }

    static func password(_ account: String) throws -> String? {
        var q = query(account)
        q[kSecReturnData] = true
        var out: CFTypeRef?
        let s = SecItemCopyMatching(q as CFDictionary, &out)
        if s == errSecItemNotFound { return nil }
        guard s == errSecSuccess, let d = out as? Data else { throw KeychainError(status: s) }
        return String(decoding: d, as: UTF8.self)
    }

    static func set(_ password: String, account: String, label: String) throws {
        let values: [CFString: Any] = [kSecValueData: Data(password.utf8), kSecAttrLabel: "Deskvalet: \(label)"]
        var s = SecItemUpdate(query(account) as CFDictionary, values as CFDictionary)
        if s == errSecItemNotFound {
            s = SecItemAdd(query(account).merging(values) { $1 } as CFDictionary, nil)
        }
        guard s == errSecSuccess else { throw KeychainError(status: s) }
    }

    static func delete(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}
