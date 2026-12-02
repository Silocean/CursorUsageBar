import Foundation

enum SessionStore {
    private static var fileURL: URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = root.appendingPathComponent("CursorUsageBar", isDirectory: true)
        return dir.appendingPathComponent("session-cookies.json")
    }

    static func saveCookies(_ cookies: [PersistedCookie]) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(cookies)
        try data.write(to: fileURL, options: [.atomic])
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: fileURL.path
        )

        // Best-effort mirror into Keychain; file store is the source of truth.
        try? KeychainStore.saveCookies(cookies)
    }

    static func loadCookies() -> [PersistedCookie] {
        if let data = try? Data(contentsOf: fileURL),
           let cookies = try? JSONDecoder().decode([PersistedCookie].self, from: data),
           !cookies.isEmpty {
            return cookies
        }
        return KeychainStore.loadCookies()
    }

    static func clear() {
        try? FileManager.default.removeItem(at: fileURL)
        KeychainStore.clear()
    }
}
