import Foundation
import Security
import VoltaISmart

/// Small wrapper over the iOS Keychain. Items are this-device-only and never backed up.
enum Keychain {
    private static let service = "org.volta.secure"

    enum Key: String, CaseIterable {
        case phone = "mg.phone"
        case password = "mg.password"
        case uid = "mg.uid"
        case token = "mg.token"
        case pinHash = "mg.pin_hash"
        case pinSkipped = "mg.pin_skipped"
        case mapsKey = "google.maps_key"

        static let mgLogin: [Key] = [.phone, .password, .uid, .token, .pinHash, .pinSkipped]
    }

    private static func query(_ key: Key) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue,
        ]
    }

    static func get(_ key: Key) -> String? {
        var q = query(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Saves (or, with nil, deletes) a value. Returns the Keychain status: errSecSuccess when it worked.
    @discardableResult
    static func set(_ key: Key, _ value: String?) -> OSStatus {
        guard let value else {
            delete(key)
            return errSecSuccess
        }
        let data = Data(value.utf8)
        let update: [String: Any] = [kSecValueData as String: data]
        var status = SecItemUpdate(query(key) as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = query(key)
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(add as CFDictionary, nil)
        }
        return status
    }

    static func delete(_ key: Key) {
        SecItemDelete(query(key) as CFDictionary)
    }

    static func clearMgLogin() {
        Key.mgLogin.forEach(delete)
    }

    static func clearAll() {
        Key.allCases.forEach(delete)
    }

    /// Keychain items survive deleting the app on iOS. Volta promises that uninstalling deletes everything, so a
    /// fresh install wipes whatever an earlier install left behind.
    static func wipeIfFreshInstall() {
        let marker = "setup.install_marker"
        if !UserDefaults.standard.bool(forKey: marker) {
            clearAll()
            UserDefaults.standard.set(true, forKey: marker)
        }
    }

    static var credentials: Credentials? {
        guard let phone = get(.phone), let password = get(.password) else { return nil }
        return Credentials(phone: phone, password: password)
    }
}

final class KeychainSessionStore: SessionStore {
    func load() -> Session? {
        guard let uid = Keychain.get(.uid), let token = Keychain.get(.token) else { return nil }
        return Session(uid: uid, token: token)
    }

    func save(_ session: Session?) {
        Keychain.set(.uid, session?.uid)
        Keychain.set(.token, session?.token)
    }
}

/// The 3-logins-per-hour guard, kept across launches.
final class DefaultsLoginHistory: LoginHistoryStore {
    private let key = "ismart.recent_logins"

    func load() -> [Date] {
        (UserDefaults.standard.array(forKey: key) as? [Double] ?? []).map { Date(timeIntervalSince1970: $0) }
    }

    func save(_ logins: [Date]) {
        UserDefaults.standard.set(logins.map(\.timeIntervalSince1970), forKey: key)
    }
}

/// The last reading and the car's identity, so the dashboard shows something instantly on launch.
struct CachedState: Codable {
    var vehicle: Vehicle?
    var reading: Reading?
    var readAt: Date?
}

enum StateCache {
    private static var url: URL? {
        guard let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var excluded = URLResourceValues()
        excluded.isExcludedFromBackup = true
        var mutableDir = dir
        try? mutableDir.setResourceValues(excluded)
        return dir.appendingPathComponent("last_status.json")
    }

    static func load() -> CachedState? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(CachedState.self, from: data)
    }

    static func save(_ state: CachedState) {
        guard let url, let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func clear() {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
