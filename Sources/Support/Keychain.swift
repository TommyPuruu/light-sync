import Foundation
import Security

/// Minimal generic-password Keychain wrapper. Secrets never touch UserDefaults or logs.
enum Keychain {
    private static let service = "app.tapotune.TapoTune"

    struct Account: Sendable {
        let rawValue: String
        static let spotifyTokens = Account(rawValue: "spotify.tokens")
        static let tapoPassword = Account(rawValue: "tapo.password")
        /// Password of the Tapo account a single bulb uses, when it differs from the main one.
        static func tapoPassword(bulb id: String) -> Account { Account(rawValue: "tapo.password.\(id)") }
    }

    static func data(for account: Account) -> Data? {
        #if DEBUG
        if CommandLine.arguments.contains("--snapshot") { return nil }   // never read secrets for previews
        #endif
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account.rawValue,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    @discardableResult
    static func set(_ data: Data?, for account: Account) -> Bool {
        let base: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account.rawValue,
        ]
        guard let data else {
            let status = SecItemDelete(base as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let attrs: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(base as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(base.merging(attrs) { $1 } as CFDictionary, nil)
        }
        return status == errSecSuccess
    }

    static func string(for account: Account) -> String? {
        data(for: account).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func setString(_ value: String?, for account: Account) {
        set(value.flatMap { $0.isEmpty ? nil : Data($0.utf8) }, for: account)
    }
}
