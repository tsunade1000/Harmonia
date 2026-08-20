import Foundation

/// Conserve l'accès aux dossiers choisis par l'utilisateur entre deux lancements.
///
/// En mode sandbox, une URL obtenue via `NSOpenPanel` n'est valable que pour la
/// session courante. Un *security-scoped bookmark* la rend persistante ; il faut
/// ensuite encadrer chaque accès par `startAccessingSecurityScopedResource()` /
/// `stopAccessing…`. Cette classe compte les accès afin qu'un dossier ouvert par
/// plusieurs services ne soit relâché qu'une seule fois, au dernier `stop`.
final class BookmarkStore: @unchecked Sendable {
    static let shared = BookmarkStore()

    private let lock = NSLock()
    private var bookmarks: [String: Data] = [:]
    private var activeAccess: [String: (url: URL, count: Int)] = [:]

    private init() {
        bookmarks = UserDefaultsManager.codable([String: Data].self,
                                                forKey: DefaultsKey.folderBookmarks) ?? [:]
    }

    /// Enregistre un dossier autorisé par l'utilisateur.
    func register(url: URL) {
        do {
            let data = try url.bookmarkData(options: .withSecurityScope,
                                            includingResourceValuesForKeys: nil,
                                            relativeTo: nil)
            lock.lock()
            bookmarks[url.standardizedFileURL.path] = data
            let snapshot = bookmarks
            lock.unlock()
            UserDefaultsManager.setCodable(snapshot, forKey: DefaultsKey.folderBookmarks)
            Log.general.info("Signet enregistré pour \(url.path, privacy: .public)")
        } catch {
            // Hors sandbox, `withSecurityScope` échoue : ce n'est pas bloquant.
            Log.general.notice("Signet non créé pour \(url.path, privacy: .public) — accès direct utilisé")
        }
    }

    func forget(url: URL) {
        lock.lock()
        bookmarks.removeValue(forKey: url.standardizedFileURL.path)
        let snapshot = bookmarks
        lock.unlock()
        UserDefaultsManager.setCodable(snapshot, forKey: DefaultsKey.folderBookmarks)
    }

    /// Résout le signet et ouvre l'accès. À équilibrer avec `endAccess(to:)`.
    /// - Returns: l'URL réellement accessible (elle peut différer si le dossier a été déplacé).
    @discardableResult
    func beginAccess(to url: URL) -> URL {
        let path = url.standardizedFileURL.path

        lock.lock()
        if var existing = activeAccess[path] {
            existing.count += 1
            activeAccess[path] = existing
            lock.unlock()
            return existing.url
        }
        let data = bookmarks[path]
        lock.unlock()

        guard let data else { return url }

        var isStale = false
        guard let resolved = try? URL(resolvingBookmarkData: data,
                                      options: .withSecurityScope,
                                      relativeTo: nil,
                                      bookmarkDataIsStale: &isStale) else {
            return url
        }
        if isStale { register(url: resolved) }
        guard resolved.startAccessingSecurityScopedResource() else { return url }

        lock.lock()
        activeAccess[path] = (resolved, 1)
        lock.unlock()
        return resolved
    }

    func endAccess(to url: URL) {
        let path = url.standardizedFileURL.path
        lock.lock()
        guard var entry = activeAccess[path] else { lock.unlock(); return }
        entry.count -= 1
        if entry.count <= 0 {
            activeAccess.removeValue(forKey: path)
            lock.unlock()
            entry.url.stopAccessingSecurityScopedResource()
        } else {
            activeAccess[path] = entry
            lock.unlock()
        }
    }

    /// Exécute `body` avec l'accès ouvert, puis le referme quoi qu'il arrive.
    func withAccess<T>(to url: URL, _ body: (URL) throws -> T) rethrows -> T {
        let resolved = beginAccess(to: url)
        defer { endAccess(to: url) }
        return try body(resolved)
    }

    /// Dossiers pour lesquels un signet valide existe.
    var registeredPaths: [String] {
        lock.lock(); defer { lock.unlock() }
        return Array(bookmarks.keys).sorted()
    }

    /// Ouvre l'accès à tous les dossiers surveillés (au démarrage).
    func restoreAllAccess() {
        for path in registeredPaths {
            _ = beginAccess(to: URL(fileURLWithPath: path))
        }
    }
}
