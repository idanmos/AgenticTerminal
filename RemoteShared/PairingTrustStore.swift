import Foundation
import CryptoKit
import Security

/// A stable identifier for this device/installation, generated once and persisted. Used so a Mac
/// can recognize a returning iPhone (and vice-versa) across reconnects and relaunches.
enum PairingIdentity {
    static func selfID(role: String) -> String {
        let key = "pairing.selfID.\(role)"
        let defaults = UserDefaults.standard
        if let existing = defaults.string(forKey: key) { return existing }
        let fresh = UUID().uuidString
        defaults.set(fresh, forKey: key)
        return fresh
    }
}

/// Remembers the symmetric keys established with already-paired devices so a trusted device can
/// reconnect silently - the Apple "trusted device" behavior - without showing a new code.
///
/// Key material lives in the Keychain (these are long-term shared secrets). Device display names,
/// which are not sensitive, stay in `UserDefaults` for the Settings list. If the Keychain is
/// unavailable (e.g. an unsigned build), storage simply no-ops: the device is not remembered and
/// will pair again with a fresh code - a safe degradation, never a downgrade to plaintext.
struct PairingTrustStore {
    private let service: String
    private let namesKey: String
    private let defaults = UserDefaults.standard

    /// `role` namespaces the store ("mac" vs "phone") so both peers can run in one process in tests.
    init(role: String) {
        self.service = "AgenticTerminal.pairing.\(role)"
        self.namesKey = "pairing.trusted.\(role).names"
    }

    private var nameMap: [String: String] {
        defaults.dictionary(forKey: namesKey) as? [String: String] ?? [:]
    }

    /// The remembered key for a device id, or nil if it has never paired (or can't be read).
    func key(for id: String) -> SymmetricKey? {
        guard let data = PairingKeychain.read(service: service, account: id) else { return nil }
        return SymmetricKey(data: data)
    }

    func remember(_ key: SymmetricKey, for id: String, name: String) {
        let data = key.withUnsafeBytes { Data($0) }
        guard PairingKeychain.write(data, service: service, account: id) else { return }
        var names = nameMap; names[id] = name
        defaults.set(names, forKey: namesKey)
    }

    func forget(_ id: String) {
        PairingKeychain.delete(service: service, account: id)
        var names = nameMap; names.removeValue(forKey: id)
        defaults.set(names, forKey: namesKey)
    }

    func forgetAll() {
        for device in trustedDevices {
            PairingKeychain.delete(service: service, account: device.id)
        }
        defaults.set([String: String](), forKey: namesKey)
    }

    /// Trusted devices as `(id, name)` pairs, sorted by name for stable display. The Keychain is
    /// the source of truth for which devices are trusted; names are joined in for display.
    var trustedDevices: [(id: String, name: String)] {
        let names = nameMap
        return PairingKeychain.accounts(service: service)
            .map { (id: $0, name: names[$0] ?? "Unknown device") }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

/// Minimal generic-password Keychain wrapper for the pairing secrets. One item per device id,
/// scoped by `service`. Uses the data-protection keychain for identical behavior on macOS and iOS.
private enum PairingKeychain {
    static func read(service: String, account: String) -> Data? {
        for useDataProtection in [true, false] {
            var query = baseQuery(service: service, account: account, useDataProtection: useDataProtection)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var item: CFTypeRef?
            if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data {
                return data
            }
        }
        return nil
    }

    /// Upserts the secret. Returns false if the Keychain rejected the write.
    @discardableResult
    static func write(_ data: Data, service: String, account: String) -> Bool {
        delete(service: service, account: account)

        for useDataProtection in [true, false] {
            var add = baseQuery(service: service, account: account, useDataProtection: useDataProtection)
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            if SecItemAdd(add as CFDictionary, nil) == errSecSuccess {
                return true
            }
        }

        return false
    }

    static func delete(service: String, account: String) {
        for useDataProtection in [true, false] {
            SecItemDelete(baseQuery(service: service, account: account, useDataProtection: useDataProtection) as CFDictionary)
        }
    }

    static func accounts(service: String) -> [String] {
        var accounts = Set<String>()
        for useDataProtection in [true, false] {
            var query = baseQuery(service: service, account: nil, useDataProtection: useDataProtection)
            query[kSecMatchLimit as String] = kSecMatchLimitAll
            query[kSecReturnAttributes as String] = true
            var result: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
                  let items = result as? [[String: Any]] else { continue }
            for item in items {
                if let account = item[kSecAttrAccount as String] as? String {
                    accounts.insert(account)
                }
            }
        }
        return accounts.sorted()
    }

    private static func baseQuery(service: String, account: String?, useDataProtection: Bool) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        if let account {
            query[kSecAttrAccount as String] = account
        }
        if useDataProtection {
            query[kSecUseDataProtectionKeychain as String] = true
        }
        return query
    }
}
