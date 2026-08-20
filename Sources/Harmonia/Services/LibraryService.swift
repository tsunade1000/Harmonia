import Foundation
import Combine
import AppKit

/// Source de vérité de la bibliothèque en mémoire.
///
/// Les pistes sont conservées dans un tableau (ordre stable) doublé d'un
/// dictionnaire d'accès direct : l'interface a besoin des deux, l'un pour
/// l'affichage, l'autre pour résoudre les identifiants d'une file d'attente ou
/// d'une liste de lecture en temps constant.
///
/// Les collections dérivées (albums, artistes, genres) sont recalculées après
/// chaque mutation, jamais persistées : impossible qu'elles divergent.
@MainActor
final class LibraryService: ObservableObject {

    @Published private(set) var tracks: [Track] = []
    @Published private(set) var albums: [Album] = []
    @Published private(set) var artists: [Artist] = []
    @Published private(set) var genres: [Genre] = []
    @Published private(set) var isLoading = false
    @Published private(set) var importProgress: ImportProgress?
    @Published private(set) var playHistory: [PlayEvent] = []

    let searchService = SearchService()

    private var index: [UUID: Track] = [:]
    private let repository: LibraryRepository
    private let preferences: UserPreferences
    /// Recalcul différé des collections dérivées : un import de 5 000 pistes
    /// ne doit pas reconstruire les albums 5 000 fois.
    private var derivedRebuildTask: Task<Void, Never>?

    /// - Parameter preferences: injectable pour les tests ; `nil` utilise
    ///   l'instance partagée (une valeur par défaut ne peut pas référencer un
    ///   singleton isolé sur `@MainActor`).
    init(repository: LibraryRepository = LibraryRepository(),
         preferences: UserPreferences? = nil) {
        self.repository = repository
        self.preferences = preferences ?? .shared
    }

    // MARK: - Chargement

    /// Charge la bibliothèque persistée puis vérifie les fichiers en tâche de fond.
    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let loaded = try await repository.loadAllTracks()
            apply(tracks: loaded)
            playHistory = try await repository.loadPlayEvents(limit: 2000)
            Log.library.info("Bibliothèque chargée : \(loaded.count) piste(s)")
            Task.detached(priority: .background) { [weak self] in
                await self?.verifyFileAvailability()
            }
        } catch {
            ErrorHandler.shared.report(error, context: "LibraryService.load")
        }
    }

    private func apply(tracks newTracks: [Track]) {
        tracks = newTracks
        index = Dictionary(uniqueKeysWithValues: newTracks.map { ($0.id, $0) })
        scheduleDerivedRebuild()
    }

    /// Regroupe les recalculs dans une même boucle d'exécution.
    private func scheduleDerivedRebuild() {
        derivedRebuildTask?.cancel()
        derivedRebuildTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000)   // 60 ms
            guard let self, !Task.isCancelled else { return }
            let snapshot = self.tracks
            let computed = await Task.detached(priority: .userInitiated) { () -> ([Album], [Artist], [Genre]) in
                (Album.build(from: snapshot), Artist.build(from: snapshot), Genre.build(from: snapshot))
            }.value
            guard !Task.isCancelled else { return }
            self.albums = computed.0
            self.artists = computed.1
            self.genres = computed.2
            self.searchService.rebuild(with: snapshot)
        }
    }

    // MARK: - Accès

    func track(id: UUID) -> Track? { index[id] }

    /// Résout une liste d'identifiants en conservant l'ordre demandé.
    func tracks(ids: [UUID]) -> [Track] {
        ids.compactMap { index[$0] }
    }

    func tracks(inAlbum album: Album) -> [Track] {
        tracks(ids: album.trackIDs)
    }

    func tracks(byArtist artist: Artist) -> [Track] {
        tracks(ids: artist.trackIDs)
    }

    var totalDuration: TimeInterval {
        tracks.reduce(0) { $0 + $1.duration }
    }

    var totalFileSize: Int64 {
        tracks.reduce(0) { $0 + $1.fileSize }
    }

    // MARK: - Import

    /// Importe des fichiers ou dossiers choisis par l'utilisateur.
    /// - Parameter watch: ajoute la racine à la liste des dossiers surveillés.
    func importItems(at urls: [URL], watch: Bool = false) async {
        guard !urls.isEmpty else { return }

        for url in urls where FileUtilities.isDirectory(url) {
            BookmarkStore.shared.register(url: url)
            if watch, !preferences.watchedFolders.contains(url.path) {
                preferences.watchedFolders.append(url.path)
            }
        }

        let existing = Set(tracks.map(\.url.path))
        importProgress = ImportProgress()

        let root = urls.first(where: { FileUtilities.isDirectory($0) })?.path
        let imported = await ImportService.shared.importItems(
            urls: urls,
            existingPaths: existing,
            securityScopeRoot: root
        ) { [weak self] progress in
            Task { @MainActor in self?.importProgress = progress }
        }

        guard !imported.isEmpty else {
            importProgress = nil
            return
        }

        do {
            try await repository.upsert(imported)
            var merged = tracks
            merged.append(contentsOf: imported)
            apply(tracks: merged)
        } catch {
            ErrorHandler.shared.report(error, context: "LibraryService.import")
        }
        importProgress = nil
    }

    /// Réanalyse tous les dossiers surveillés : ajoute les nouveautés, marque
    /// les fichiers disparus.
    func rescanWatchedFolders() async {
        let folders = preferences.watchedFolders.map { URL(fileURLWithPath: $0) }
        guard !folders.isEmpty else { return }
        await importItems(at: folders, watch: false)
        await verifyFileAvailability()
    }

    /// Propose les emplacements musicaux habituels au premier lancement.
    func suggestedFolders() -> [URL] {
        var suggestions: [URL] = []
        let music = FileUtilities.defaultMusicDirectory
        if FileManager.default.fileExists(atPath: music.path) { suggestions.append(music) }
        if let iTunes = FileUtilities.iTunesMediaDirectory { suggestions.append(iTunes) }
        return suggestions
    }

    func cancelImport() {
        Task { await ImportService.shared.cancel() }
    }

    // MARK: - Mutations

    func update(_ track: Track) async {
        index[track.id] = track
        if let position = tracks.firstIndex(where: { $0.id == track.id }) {
            tracks[position] = track
        }
        scheduleDerivedRebuild()
        do { try await repository.update(track) }
        catch { ErrorHandler.shared.report(error, context: "LibraryService.update") }
    }

    func update(_ updated: [Track]) async {
        guard !updated.isEmpty else { return }
        var positions: [UUID: Int] = [:]
        for (offset, track) in tracks.enumerated() { positions[track.id] = offset }
        for track in updated {
            index[track.id] = track
            if let position = positions[track.id] { tracks[position] = track }
        }
        scheduleDerivedRebuild()
        do { try await repository.upsert(updated) }
        catch { ErrorHandler.shared.report(error, context: "LibraryService.updateBatch") }
    }

    func toggleFavorite(_ trackID: UUID) async {
        guard var track = index[trackID] else { return }
        track.isFavorite.toggle()
        await update(track)
    }

    func setRating(_ rating: Int, for trackID: UUID) async {
        guard var track = index[trackID] else { return }
        track.rating = min(max(0, rating), 5)
        await update(track)
    }

    /// Retire des pistes de la bibliothèque (les fichiers ne sont pas touchés).
    func removeTracks(ids: [UUID]) async {
        guard !ids.isEmpty else { return }
        let removal = Set(ids)
        apply(tracks: tracks.filter { !removal.contains($0.id) })
        do { try await repository.deleteTracks(ids: ids) }
        catch { ErrorHandler.shared.report(error, context: "LibraryService.remove") }
    }

    /// Déplace les fichiers vers la corbeille **et** retire les pistes.
    func moveToTrash(ids: [UUID]) async {
        let targets = tracks(ids: ids)
        for track in targets {
            do {
                try FileManager.default.trashItem(at: track.url, resultingItemURL: nil)
            } catch {
                ErrorHandler.shared.report(error, context: "LibraryService.trash")
            }
        }
        await removeTracks(ids: ids)
    }

    // MARK: - Historique de lecture

    /// Enregistre une écoute et met à jour les compteurs en mémoire.
    func registerPlay(trackID: UUID, completion: Double, counted: Bool) async {
        guard var track = index[trackID] else { return }
        if counted {
            track.playCount += 1
            track.lastPlayed = Date()
        } else {
            track.skipCount += 1
        }
        index[trackID] = track
        if let position = tracks.firstIndex(where: { $0.id == trackID }) { tracks[position] = track }

        let event = PlayEvent(trackID: trackID, completion: completion, counted: counted)
        playHistory.insert(event, at: 0)
        if playHistory.count > 2000 { playHistory.removeLast() }

        do {
            try await repository.registerPlay(trackID: trackID, completion: completion, counted: counted)
        } catch {
            ErrorHandler.shared.report(error, context: "LibraryService.registerPlay")
        }
    }

    /// Pistes récemment jouées, dédoublonnées, les plus récentes d'abord.
    func recentlyPlayedTracks(limit: Int = 100) -> [Track] {
        var seen = Set<UUID>()
        var result: [Track] = []
        for event in playHistory where event.counted {
            guard seen.insert(event.trackID).inserted, let track = index[event.trackID] else { continue }
            result.append(track)
            if result.count >= limit { break }
        }
        return result
    }

    func recentlyAddedTracks(limit: Int = 200) -> [Track] {
        tracks.sorted { $0.dateAdded > $1.dateAdded }.prefix(limit).map { $0 }
    }

    var favoriteTracks: [Track] {
        tracks.filter(\.isFavorite)
    }

    // MARK: - Maintenance

    /// Vérifie l'existence des fichiers et met à jour le drapeau `isMissing`.
    func verifyFileAvailability() async {
        let snapshot = tracks
        let missing = await Task.detached(priority: .background) { () -> (missing: [UUID], restored: [UUID]) in
            var missing: [UUID] = []
            var restored: [UUID] = []
            for track in snapshot {
                let exists = FileManager.default.fileExists(atPath: track.url.path)
                if !exists && !track.isMissing { missing.append(track.id) }
                if exists && track.isMissing { restored.append(track.id) }
            }
            return (missing, restored)
        }.value

        guard !missing.missing.isEmpty || !missing.restored.isEmpty else { return }

        var updated = tracks
        for position in updated.indices {
            if missing.missing.contains(updated[position].id) { updated[position].isMissing = true }
            if missing.restored.contains(updated[position].id) { updated[position].isMissing = false }
        }
        apply(tracks: updated)

        do {
            try await repository.markMissing(ids: missing.missing, missing: true)
            try await repository.markMissing(ids: missing.restored, missing: false)
        } catch {
            ErrorHandler.shared.report(error, context: "LibraryService.verify")
        }
        if !missing.missing.isEmpty {
            Log.library.notice("\(missing.missing.count) fichier(s) introuvable(s)")
        }
    }

    /// Regroupe les doublons probables.
    ///
    /// Deux passes : empreinte binaire (doublon certain), puis
    /// artiste + titre + durée arrondie (même morceau ré-encodé).
    func findDuplicateGroups() -> [[Track]] {
        var byFingerprint: [String: [Track]] = [:]
        var bySignature: [String: [Track]] = [:]

        for track in tracks {
            if let fingerprint = track.fingerprint {
                byFingerprint[fingerprint, default: []].append(track)
            }
            let signature = "\(track.displayArtist.lowercased())|\(track.displayTitle.lowercased())|\(Int(track.duration.rounded()))"
            bySignature[signature, default: []].append(track)
        }

        var groups: [[Track]] = byFingerprint.values.filter { $0.count > 1 }
        let alreadyGrouped = Set(groups.flatMap { $0 }.map(\.id))
        groups += bySignature.values
            .filter { $0.count > 1 }
            .map { $0.filter { !alreadyGrouped.contains($0.id) } }
            .filter { $0.count > 1 }

        return groups.sorted { $0.count > $1.count }
    }

    /// Supprime toutes les pistes marquées comme manquantes.
    func removeMissingTracks() async {
        let ids = tracks.filter(\.isMissing).map(\.id)
        await removeTracks(ids: ids)
    }

    func resetLibrary() async {
        do {
            try await CoreDataStack.shared.wipeAllData()
            apply(tracks: [])
            playHistory = []
            ArtworkCache.shared.purge()
        } catch {
            ErrorHandler.shared.report(error, context: "LibraryService.reset")
        }
    }
}
