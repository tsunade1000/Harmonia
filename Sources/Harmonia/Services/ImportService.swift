import Foundation
import AppKit

/// Avancement d'un import, publié vers l'interface.
struct ImportProgress: Sendable, Equatable {
    var processed: Int = 0
    var total: Int = 0
    var currentFile: String = ""
    var addedCount: Int = 0
    var skippedCount: Int = 0

    var fraction: Double {
        total > 0 ? Double(processed) / Double(total) : 0
    }
    var isFinished: Bool { total > 0 && processed >= total }
}

/// Import de fichiers dans la bibliothèque.
///
/// L'analyse des métadonnées est le poste de coût dominant : chaque fichier
/// demande une ouverture, une lecture d'en-tête et parfois un décodage
/// d'image. Le travail est donc réparti sur un groupe de tâches borné à
/// `activeProcessorCount` — au-delà, on sature les entrées/sorties sans
/// gagner de temps.
actor ImportService {

    static let shared = ImportService()

    private let metadata = MetadataService.shared
    /// Drapeau partagé avec l'énumérateur synchrone de découverte, qui
    /// s'exécute hors de l'isolement de l'acteur.
    private let cancellation = CancellationFlag()

    private init() {}

    func cancel() { cancellation.cancel() }

    private var isCancelled: Bool { cancellation.isCancelled }

    /// Analyse et convertit une liste d'URL en pistes prêtes à être persistées.
    ///
    /// - Parameters:
    ///   - urls: fichiers ou dossiers. Les dossiers sont explorés récursivement.
    ///   - existingPaths: chemins déjà présents, ignorés silencieusement.
    ///   - securityScopeRoot: racine autorisée dont dépendra l'accès sandbox.
    ///   - onProgress: rappelé sur le thread principal.
    func importItems(urls: [URL],
                     existingPaths: Set<String>,
                     securityScopeRoot: String?,
                     onProgress: @escaping @Sendable (ImportProgress) -> Void) async -> [Track] {
        cancellation.reset()

        // 1. Découverte — rapide, purement disque.
        let flag = cancellation
        var candidates: [URL] = []
        for url in urls {
            if isCancelled { break }
            candidates.append(contentsOf: FileUtilities.discoverAudioFiles(at: url) { flag.isCancelled })
        }

        // Déduplication intra-lot puis contre la bibliothèque existante.
        var seen = Set<String>()
        let pending = candidates.filter { url in
            let path = url.standardizedFileURL.path
            guard !existingPaths.contains(path), seen.insert(path).inserted else { return false }
            return true
        }

        var progress = ImportProgress(total: pending.count)
        progress.skippedCount = candidates.count - pending.count
        let initial = progress
        await MainActor.run { onProgress(initial) }
        guard !pending.isEmpty else { return [] }

        // 2. Analyse parallèle bornée.
        let concurrency = max(2, min(ProcessInfo.processInfo.activeProcessorCount, 8))
        var results: [Track] = []
        results.reserveCapacity(pending.count)

        var cursor = 0
        while cursor < pending.count, !isCancelled {
            let upper = min(cursor + concurrency, pending.count)
            let batch = Array(pending[cursor..<upper])
            cursor = upper

            let tracks = await withTaskGroup(of: Track?.self, returning: [Track].self) { group in
                for url in batch {
                    group.addTask { [weak self] in
                        await self?.makeTrack(from: url, securityScopeRoot: securityScopeRoot)
                    }
                }
                var collected: [Track] = []
                for await track in group {
                    if let track { collected.append(track) }
                }
                return collected
            }

            results.append(contentsOf: tracks)
            progress.processed = min(cursor, pending.count)
            progress.addedCount = results.count
            progress.currentFile = batch.last?.lastPathComponent ?? ""
            let snapshot = progress
            await MainActor.run { onProgress(snapshot) }
        }

        Log.library.info("Import terminé : \(results.count) piste(s) ajoutée(s)")
        return results
    }

    /// Construit une piste complète à partir d'un fichier.
    private func makeTrack(from url: URL, securityScopeRoot: String?) async -> Track? {
        let info = await metadata.read(url: url)
        guard info.duration > 0 || info.hasUsefulTags else {
            Log.library.notice("Ignoré (illisible) : \(url.lastPathComponent, privacy: .public)")
            return nil
        }

        var artworkKey: String?
        if let data = info.artworkData, let image = NSImage(data: data) {
            let key = ArtworkCache.key(artist: info.albumArtist ?? info.artist, album: info.album)
            ArtworkCache.shared.store(image, forKey: key)
            artworkKey = key
        } else if let image = MetadataService.sidecarArtwork(near: url) {
            let key = ArtworkCache.key(artist: info.albumArtist ?? info.artist, album: info.album)
            ArtworkCache.shared.store(image, forKey: key)
            artworkKey = key
        }

        let base = Track(url: url.standardizedFileURL,
                         securityScopeRoot: securityScopeRoot,
                         title: info.title ?? url.deletingPathExtension().lastPathComponent,
                         format: AudioFormat(fileExtension: url.pathExtension),
                         fileSize: FileUtilities.fileSize(of: url),
                         dateAdded: Date(),
                         dateModified: FileUtilities.modificationDate(of: url))

        var track = info.merged(into: base, artworkKey: artworkKey)
        track.fingerprint = FileUtilities.quickFingerprint(of: url)
        return track
    }
}


/// Drapeau d'annulation partageable entre contextes d'exécution.
final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
    }

    func reset() {
        lock.lock(); cancelled = false; lock.unlock()
    }
}
