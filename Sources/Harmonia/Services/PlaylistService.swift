import Foundation

/// Gestion des listes de lecture : CRUD, règles intelligentes, import/export.
@MainActor
final class PlaylistService: ObservableObject {

    @Published private(set) var playlists: [Playlist] = []

    private let repository: LibraryRepository
    private unowned let library: LibraryService

    init(library: LibraryService, repository: LibraryRepository = LibraryRepository()) {
        self.library = library
        self.repository = repository
    }

    // MARK: - Chargement

    func load() async {
        do {
            let loaded = try await repository.loadPlaylists()
            playlists = loaded.isEmpty ? [] : loaded
            if loaded.isEmpty { await installDefaultSmartPlaylists() }
        } catch {
            ErrorHandler.shared.report(error, context: "PlaylistService.load")
        }
    }

    /// Crée les listes intelligentes fournies au premier lancement.
    private func installDefaultSmartPlaylists() async {
        let defaults: [Playlist] = [
            .smart(named: "playlist.default.recentlyAdded".localized,
                   definition: .recentlyAdded, symbol: "sparkles"),
            .smart(named: "playlist.default.mostPlayed".localized,
                   definition: .mostPlayed, symbol: "flame"),
            .smart(named: "playlist.default.topRated".localized,
                   definition: .topRated, symbol: "star"),
            .smart(named: "playlist.default.neverPlayed".localized,
                   definition: .neverPlayed, symbol: "moon.zzz")
        ]
        for playlist in defaults { await save(playlist) }
    }

    // MARK: - CRUD

    @discardableResult
    func create(name: String, trackIDs: [UUID] = []) async -> Playlist {
        let playlist = Playlist(name: name, kind: .manual, trackIDs: trackIDs)
        await save(playlist)
        return playlist
    }

    @discardableResult
    func createSmart(name: String, definition: SmartPlaylistDefinition) async -> Playlist {
        let playlist = Playlist.smart(named: name, definition: definition)
        await save(playlist)
        return playlist
    }

    func save(_ playlist: Playlist) async {
        var updated = playlist
        updated.dateModified = Date()
        if let position = playlists.firstIndex(where: { $0.id == playlist.id }) {
            playlists[position] = updated
        } else {
            playlists.append(updated)
        }
        do { try await repository.save(updated) }
        catch { ErrorHandler.shared.report(error, context: "PlaylistService.save") }
    }

    func delete(id: UUID) async {
        playlists.removeAll { $0.id == id }
        do { try await repository.deletePlaylist(id: id) }
        catch { ErrorHandler.shared.report(error, context: "PlaylistService.delete") }
    }

    func rename(id: UUID, to name: String) async {
        guard var playlist = playlists.first(where: { $0.id == id }) else { return }
        playlist.name = name
        await save(playlist)
    }

    func togglePin(id: UUID) async {
        guard var playlist = playlists.first(where: { $0.id == id }) else { return }
        playlist.isPinned.toggle()
        await save(playlist)
    }

    func playlist(id: UUID) -> Playlist? {
        playlists.first { $0.id == id }
    }

    // MARK: - Contenu

    /// Ajoute des pistes en fin de liste, sans créer de doublon consécutif.
    func addTracks(_ trackIDs: [UUID], to playlistID: UUID) async {
        guard var playlist = playlists.first(where: { $0.id == playlistID }), !playlist.isSmart else { return }
        let existing = Set(playlist.trackIDs)
        let additions = trackIDs.filter { !existing.contains($0) }
        guard !additions.isEmpty else { return }
        playlist.trackIDs.append(contentsOf: additions)
        await save(playlist)
    }

    func removeTracks(at offsets: IndexSet, from playlistID: UUID) async {
        guard var playlist = playlists.first(where: { $0.id == playlistID }), !playlist.isSmart else { return }
        playlist.trackIDs.remove(atOffsets: offsets)
        await save(playlist)
    }

    func removeTracks(ids: [UUID], from playlistID: UUID) async {
        guard var playlist = playlists.first(where: { $0.id == playlistID }), !playlist.isSmart else { return }
        let removal = Set(ids)
        playlist.trackIDs.removeAll { removal.contains($0) }
        await save(playlist)
    }

    /// Réordonne par glisser-déposer.
    func move(from offsets: IndexSet, to destination: Int, in playlistID: UUID) async {
        guard var playlist = playlists.first(where: { $0.id == playlistID }), !playlist.isSmart else { return }
        playlist.trackIDs.move(fromOffsets: offsets, toOffset: destination)
        await save(playlist)
    }

    /// Contenu effectif d'une liste : ordre manuel, ou évaluation des règles.
    func tracks(in playlist: Playlist) -> [Track] {
        if playlist.isSmart, let definition = playlist.smartDefinition {
            return definition.evaluate(against: library.tracks)
        }
        return library.tracks(ids: playlist.trackIDs)
    }

    func trackCount(of playlist: Playlist) -> Int {
        playlist.isSmart ? tracks(in: playlist).count : playlist.trackIDs.count
    }

    /// Purge les identifiants dont la piste n'existe plus.
    func pruneDeletedTracks() async {
        for var playlist in playlists where !playlist.isSmart {
            let valid = playlist.trackIDs.filter { library.track(id: $0) != nil }
            guard valid.count != playlist.trackIDs.count else { continue }
            playlist.trackIDs = valid
            await save(playlist)
        }
    }

    // MARK: - Export

    /// Écrit une liste au format M3U étendu.
    ///
    /// Les chemins sont relatifs au fichier destination lorsque c'est possible,
    /// afin que la liste reste valide si le dossier est déplacé en bloc.
    func exportM3U(_ playlist: Playlist, to url: URL) throws {
        let items = tracks(in: playlist)
        var lines = ["#EXTM3U", "#PLAYLIST:\(playlist.name)"]

        let base = url.deletingLastPathComponent().standardizedFileURL.path
        for track in items {
            let duration = Int(track.duration.rounded())
            lines.append("#EXTINF:\(duration),\(track.displayArtist) - \(track.displayTitle)")
            let path = track.url.standardizedFileURL.path
            lines.append(path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : path)
        }

        let content = lines.joined(separator: "\n") + "\n"
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            throw HarmoniaError.invalidPlaylistFile(error.localizedDescription)
        }
        Log.library.info("Liste exportée : \(url.lastPathComponent, privacy: .public)")
    }

    /// Écrit une liste au format XML (plist), compatible avec les outils qui
    /// consomment les exports iTunes.
    func exportXML(_ playlist: Playlist, to url: URL) throws {
        let items = tracks(in: playlist)

        var trackDictionaries: [String: Any] = [:]
        var playlistItems: [[String: Any]] = []

        for (offset, track) in items.enumerated() {
            let key = String(offset + 1)
            trackDictionaries[key] = [
                "Track ID": offset + 1,
                "Name": track.displayTitle,
                "Artist": track.displayArtist,
                "Album Artist": track.displayAlbumArtist,
                "Album": track.displayAlbum,
                "Genre": track.genre ?? "",
                "Total Time": Int(track.duration * 1000),
                "Year": track.year ?? 0,
                "Track Number": track.trackNumber ?? 0,
                "Play Count": track.playCount,
                "Rating": track.rating * 20,
                "Location": track.url.absoluteString,
                "Kind": track.format.displayName
            ]
            playlistItems.append(["Track ID": offset + 1])
        }

        let root: [String: Any] = [
            "Major Version": 1,
            "Minor Version": 1,
            "Application Version": "Harmonia 1.0",
            "Date": Date(),
            "Tracks": trackDictionaries,
            "Playlists": [[
                "Name": playlist.name,
                "Playlist ID": abs(playlist.id.hashValue % 100_000),
                "All Items": true,
                "Playlist Items": playlistItems
            ]]
        ]

        do {
            let data = try PropertyListSerialization.data(fromPropertyList: root, format: .xml, options: 0)
            try data.write(to: url, options: .atomic)
        } catch {
            throw HarmoniaError.invalidPlaylistFile(error.localizedDescription)
        }
    }

    // MARK: - Import

    /// Importe un fichier `.m3u`, `.m3u8` ou `.xml`.
    ///
    /// Les pistes déjà présentes dans la bibliothèque sont réutilisées ; les
    /// autres sont importées au passage. Les entrées introuvables sont
    /// ignorées et comptabilisées dans le résultat.
    @discardableResult
    func importPlaylist(from url: URL) async -> (playlist: Playlist?, missing: Int) {
        let ext = url.pathExtension.lowercased()
        let paths: [String]
        let suggestedName: String

        switch ext {
        case "m3u", "m3u8":
            guard let parsed = Self.parseM3U(at: url) else { return (nil, 0) }
            paths = parsed.paths
            suggestedName = parsed.name ?? url.deletingPathExtension().lastPathComponent
        case "xml", "plist":
            guard let parsed = Self.parseXML(at: url) else { return (nil, 0) }
            paths = parsed.paths
            suggestedName = parsed.name ?? url.deletingPathExtension().lastPathComponent
        default:
            ErrorHandler.shared.report(HarmoniaError.unsupportedFormat(ext), context: "importPlaylist")
            return (nil, 0)
        }

        let base = url.deletingLastPathComponent()
        let resolved = paths.map { path -> URL in
            path.hasPrefix("/") ? URL(fileURLWithPath: path)
                                : base.appendingPathComponent(path).standardizedFileURL
        }

        // Importe ce qui manque, puis fait correspondre par chemin.
        let known = Set(library.tracks.map(\.url.standardizedFileURL.path))
        let unknown = resolved.filter { !known.contains($0.path) && FileManager.default.fileExists(atPath: $0.path) }
        if !unknown.isEmpty {
            await library.importItems(at: unknown)
        }

        var byPath: [String: UUID] = [:]
        for track in library.tracks { byPath[track.url.standardizedFileURL.path] = track.id }

        var trackIDs: [UUID] = []
        var missing = 0
        for candidate in resolved {
            if let id = byPath[candidate.path] { trackIDs.append(id) } else { missing += 1 }
        }

        let playlist = await create(name: suggestedName, trackIDs: trackIDs)
        Log.library.info("Liste importée : \(playlist.name, privacy: .public) — \(trackIDs.count) piste(s), \(missing) manquante(s)")
        return (playlist, missing)
    }

    /// Analyse un fichier M3U/M3U8. Fonction pure : volontairement hors de
    /// l'isolement `@MainActor`, pour être appelable depuis n'importe quelle file.
    nonisolated static func parseM3U(at url: URL) -> (name: String?, paths: [String])? {
        guard let raw = (try? String(contentsOf: url, encoding: .utf8))
                ?? (try? String(contentsOf: url, encoding: .isoLatin1)) else { return nil }

        var name: String?
        var paths: [String] = []

        for rawLine in raw.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("#") {
                if line.hasPrefix("#PLAYLIST:") {
                    name = String(line.dropFirst("#PLAYLIST:".count)).trimmingCharacters(in: .whitespaces)
                }
                continue          // #EXTINF et autres directives : ignorées ici
            }
            // Les listes exportées sous Windows utilisent des antislashs.
            paths.append(line.replacingOccurrences(of: "\\", with: "/"))
        }
        return paths.isEmpty ? nil : (name, paths)
    }

    /// Analyse un export XML de type iTunes. Pure et non isolée, comme `parseM3U`.
    nonisolated static func parseXML(at url: URL) -> (name: String?, paths: [String])? {
        guard let data = try? Data(contentsOf: url),
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let tracks = root["Tracks"] as? [String: Any] else { return nil }

        var locationsByID: [Int: String] = [:]
        for (_, value) in tracks {
            guard let entry = value as? [String: Any],
                  let id = entry["Track ID"] as? Int,
                  let location = entry["Location"] as? String,
                  let fileURL = URL(string: location) else { continue }
            locationsByID[id] = fileURL.isFileURL ? fileURL.path : location
        }

        guard let playlists = root["Playlists"] as? [[String: Any]],
              let first = playlists.first else { return nil }

        let name = first["Name"] as? String
        let items = first["Playlist Items"] as? [[String: Any]] ?? []
        let paths = items.compactMap { item -> String? in
            guard let id = item["Track ID"] as? Int else { return nil }
            return locationsByID[id]
        }
        return paths.isEmpty ? nil : (name, paths)
    }
}
