import Foundation
import Security

/// The secret a hosted flight server asks for with every request. It lives in the Keychain,
/// not in UserDefaults, and is readable after first unlock so background refresh can use it.
///
/// The item sits in a Keychain access group that the app and its widget extension both
/// belong to, so the widget can sign its own requests. Both targets compile this file.
enum AccessToken {
    private static let service = "dev.wildfare.app.server"
    private static let account = "accessToken"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: String??

    /// The shared access group, "<team prefix>.dev.wildfare.app.shared". The prefix differs per
    /// Apple team, so each target's Info.plist carries the full name, filled in at build time
    /// (see `WildFareKeychainGroup` there and `keychain-access-groups` in the entitlements).
    static let sharedGroup: String? = {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "WildFareKeychainGroup") as? String,
              !group.isEmpty, !group.contains("$(") else { return nil }
        return group
    }()

    /// The widget runs in its own short-lived process and must notice a token the app saved since.
    private static let isExtension = Bundle.main.bundlePath.hasSuffix(".appex")

    private static func query(group: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if let group { query[kSecAttrAccessGroup as String] = group }
        return query
    }

    /// The stored token and the access group it sits in. With no group named, every group this
    /// target belongs to is searched.
    private static func read(group: String?) -> (token: String, group: String?)? {
        var query = query(group: group)
        query[kSecReturnData as String] = true
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let found = item as? [String: Any],
              let data = found[kSecValueData as String] as? Data,
              let token = String(data: data, encoding: .utf8) else { return nil }
        return (token, found[kSecAttrAccessGroup as String] as? String)
    }

    private static func add(_ token: String, group: String?) -> Bool {
        var attributes = query(group: group)
        attributes[kSecValueData as String] = Data(token.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    /// The saved token, or nil when none is set.
    static var current: String? {
        lock.lock()
        defer { lock.unlock() }
        if !isExtension, let cached { return cached }
        let value = load()
        // Only a token found is kept: a read can fail while the phone is still locked after a
        // restart, and "none" kept then would leave every request without one until relaunch.
        if value != nil { cached = .some(value) }
        return value
    }

    private static func load() -> String? {
        if let sharedGroup, let found = read(group: sharedGroup) { return found.token }
        guard let found = read(group: nil) else { return nil }
        // A token saved before the widget existed sits in the app's own group, where the widget
        // cannot see it. The app moves it to the shared group the first time it is read.
        if !isExtension, let sharedGroup, let oldGroup = found.group, oldGroup != sharedGroup,
           add(found.token, group: sharedGroup) {
            SecItemDelete(query(group: oldGroup) as CFDictionary)
        }
        return found.token
    }

    /// Saves the token, or removes it when the text is empty. Returns false if the Keychain refused.
    @discardableResult
    static func save(_ text: String) -> Bool {
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock()
        defer { lock.unlock() }
        // With no group named this removes the item from every group, old and shared.
        SecItemDelete(query(group: nil) as CFDictionary)
        guard !token.isEmpty else {
            cached = .some(nil)
            return true
        }
        // If the shared group is refused (a build signed without it), keep the app itself working.
        let saved = (sharedGroup != nil && add(token, group: sharedGroup)) || add(token, group: nil)
        cached = .some(saved ? token : nil)
        return saved
    }
}
