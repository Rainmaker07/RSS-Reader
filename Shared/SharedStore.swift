import Foundation
import Security

/// Small notes passed between the app, its widget and its share button.
/// They live in a keychain group, which all three may read.
enum SharedStore {
    enum Key: String { case widget, inbox }

    static func read<Value: Decodable>(_ type: Value.Type, _ key: Key) -> Value? {
        var query = item(key)
        query[kSecReturnData as String] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    @discardableResult
    static func write<Value: Encodable>(_ value: Value, _ key: Key) -> Bool {
        guard let data = try? JSONEncoder().encode(value) else { return false }
        let content: [String: Any] = [
            kSecValueData as String: data,
            // Widgets also update while the iPhone is locked.
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        let status = SecItemUpdate(item(key) as CFDictionary, content as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        return SecItemAdd(item(key).merging(content) { $1 } as CFDictionary, nil) == errSecSuccess
    }

    static func remove(_ key: Key) { SecItemDelete(item(key) as CFDictionary) }

    private static func item(_ key: Key) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "Horizon",
         kSecAttrAccount as String: key.rawValue]
    }
}

/// What the widget shows.
struct WidgetContent: Codable, Equatable {
    struct Story: Codable, Equatable, Identifiable {
        var id: String
        var title: String
        var feedTitle: String
        var feedURL: String
        var picture: Data?
        var icon: Data?
    }
    var stories: [Story]
}

/// A feed chosen from another app's share button, waiting for Horizon to open.
struct SharedFeed: Codable, Equatable {
    var title: String
    var url: String
    var siteURL: String?

    static func add(_ feed: SharedFeed) -> Bool {
        let waiting = (SharedStore.read([SharedFeed].self, .inbox) ?? []).filter { $0.url != feed.url }
        return SharedStore.write(waiting + [feed], .inbox)
    }

    static func takeAll() -> [SharedFeed] {
        guard let waiting = SharedStore.read([SharedFeed].self, .inbox) else { return [] }
        SharedStore.remove(.inbox)
        return waiting
    }
}

/// Addresses that open a story in Horizon.
enum StoryAddress {
    static func url(uid: String) -> URL {
        var parts = URLComponents()
        parts.scheme = "horizon"
        parts.host = "story"
        parts.queryItems = [URLQueryItem(name: "uid", value: uid)]
        return parts.url ?? URL(string: "horizon://story")!
    }

    static func uid(in url: URL) -> String? {
        guard url.scheme == "horizon", url.host() == "story" else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "uid" }?.value
    }
}
