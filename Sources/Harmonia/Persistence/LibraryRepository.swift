import Foundation
import CoreData

/// Traduction entre les modèles valeur (`Track`, `Playlist`) et Core Data.
///
/// Aucun `NSManagedObject` ne sort de ce fichier : les couches supérieures ne
/// manipulent que des structures immuables, ce qui supprime toute question de
/// thread-safety dans les vues et les vues-modèles.
struct LibraryRepository {

    let stack: CoreDataStack

    init(stack: CoreDataStack = .shared) {
        self.stack = stack
    }

    // MARK: - Pistes

    /// Charge toute la bibliothèque.
    ///
    /// `fetchBatchSize` évite de matérialiser 50 000 objets d'un coup ; les
    /// valeurs sont converties en `Track` au fil de l'énumération, puis les
    /// objets gérés sont libérés.
    func loadAllTracks() async throws -> [Track] {
        try await stack.performRead { context in
            let request = CDTrack.fetchRequest()
            request.fetchBatchSize = 500
            request.returnsObjectsAsFaults = false
            request.sortDescriptors = [NSSortDescriptor(key: "dateAdded", ascending: true)]
            let objects = try context.fetch(request)
            var tracks: [Track] = []
            tracks.reserveCapacity(objects.count)
            for object in objects {
                tracks.append(Self.makeTrack(from: object))
                context.refresh(object, mergeChanges: false)
            }
            return tracks
        }
    }

    /// Insère ou met à jour un lot de pistes.
    ///
    /// Les pistes existantes sont retrouvées par identifiant en une seule
    /// requête (`IN`), au lieu d'un aller-retour SQL par piste.
    func upsert(_ tracks: [Track]) async throws {
        guard !tracks.isEmpty else { return }
        try await stack.performWrite { context in
            let ids = tracks.map(\.id)
            let request = CDTrack.fetchRequest()
            request.predicate = NSPredicate(format: "id IN %@", ids)
            let existing = try context.fetch(request)
            var index = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })

            for track in tracks {
                let object = index[track.id] ?? {
                    let new = CDTrack(context: context)
                    index[track.id] = new
                    return new
                }()
                Self.apply(track, to: object)
            }
        }
    }

    /// Met à jour une seule piste (note, favori, tags édités…).
    func update(_ track: Track) async throws {
        try await upsert([track])
    }

    func deleteTracks(ids: [UUID]) async throws {
        guard !ids.isEmpty else { return }
        try await stack.performWrite { context in
            let request = CDTrack.fetchRequest()
            request.predicate = NSPredicate(format: "id IN %@", ids)
            for object in try context.fetch(request) {
                context.delete(object)   // cascade vers items de liste et historique
            }
        }
    }

    /// Recherche une piste par chemin ; sert à éviter les doublons à l'import.
    func existingPaths() async throws -> Set<String> {
        try await stack.performRead { context in
            let request = NSFetchRequest<NSDictionary>(entityName: "CDTrack")
            request.resultType = .dictionaryResultType
            request.propertiesToFetch = ["path"]
            let rows = try context.fetch(request)
            return Set(rows.compactMap { $0["path"] as? String })
        }
    }

    /// Marque comme manquantes les pistes dont le fichier a disparu.
    @discardableResult
    func markMissing(ids: [UUID], missing: Bool) async throws -> Int {
        guard !ids.isEmpty else { return 0 }
        return try await stack.performWrite { context in
            let request = CDTrack.fetchRequest()
            request.predicate = NSPredicate(format: "id IN %@", ids)
            let objects = try context.fetch(request)
            for object in objects { object.isMissing = missing }
            return objects.count
        }
    }

    // MARK: - Compteurs d'écoute

    /// Incrémente le compteur de lecture et enregistre l'événement.
    /// Opération volontairement atomique : les statistiques et le compteur ne
    /// doivent jamais diverger.
    func registerPlay(trackID: UUID, completion: Double, counted: Bool, date: Date = Date()) async throws {
        try await stack.performWrite { context in
            let request = CDTrack.fetchRequest()
            request.predicate = NSPredicate(format: "id == %@", trackID as CVarArg)
            request.fetchLimit = 1
            guard let object = try context.fetch(request).first else { return }

            if counted {
                object.playCount += 1
                object.lastPlayed = date
            } else {
                object.skipCount += 1
            }

            let event = CDPlayEvent(context: context)
            event.id = UUID()
            event.date = date
            event.completion = completion
            event.counted = counted
            event.track = object
        }
    }

    /// Historique le plus récent d'abord.
    func loadPlayEvents(limit: Int = 1000) async throws -> [PlayEvent] {
        try await stack.performRead { context in
            let request = CDPlayEvent.fetchRequest()
            request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
            request.fetchLimit = limit
            request.relationshipKeyPathsForPrefetching = ["track"]
            return try context.fetch(request).compactMap { object in
                guard let trackID = object.track?.id else { return nil }
                return PlayEvent(id: object.id, trackID: trackID, date: object.date,
                                 completion: object.completion, counted: object.counted)
            }
        }
    }

    /// Supprime les événements au-delà de `limit`, pour borner la base.
    func trimPlayHistory(to limit: Int) async throws {
        try await stack.performWrite { context in
            let request = CDPlayEvent.fetchRequest()
            request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
            let all = try context.fetch(request)
            guard all.count > limit else { return }
            for object in all[limit...] { context.delete(object) }
        }
    }

    // MARK: - Listes de lecture

    func loadPlaylists() async throws -> [Playlist] {
        try await stack.performRead { context in
            let request = CDPlaylist.fetchRequest()
            request.sortDescriptors = [NSSortDescriptor(key: "dateCreated", ascending: true)]
            request.relationshipKeyPathsForPrefetching = ["items", "items.track"]
            return try context.fetch(request).map { Self.makePlaylist(from: $0) }
        }
    }

    /// Crée ou met à jour une liste, y compris l'ordre de ses pistes.
    func save(_ playlist: Playlist) async throws {
        try await stack.performWrite { context in
            let request = CDPlaylist.fetchRequest()
            request.predicate = NSPredicate(format: "id == %@", playlist.id as CVarArg)
            request.fetchLimit = 1
            let object = try context.fetch(request).first ?? CDPlaylist(context: context)

            object.id = playlist.id
            object.name = playlist.name
            object.kindRaw = playlist.kind.rawValue
            object.dateCreated = playlist.dateCreated
            object.dateModified = playlist.dateModified
            object.isPinned = playlist.isPinned
            object.symbolName = playlist.symbolName
            object.descriptionText = playlist.descriptionText
            object.smartDefinition = playlist.smartDefinition.flatMap { try? JSONEncoder().encode($0) }

            if playlist.kind == .manual {
                try Self.replaceItems(of: object, with: playlist.trackIDs, in: context)
            }
        }
    }

    func deletePlaylist(id: UUID) async throws {
        try await stack.performWrite { context in
            let request = CDPlaylist.fetchRequest()
            request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
            for object in try context.fetch(request) { context.delete(object) }
        }
    }

    /// Remplace le contenu d'une liste manuelle.
    func setTracks(_ trackIDs: [UUID], forPlaylist id: UUID) async throws {
        try await stack.performWrite { context in
            let request = CDPlaylist.fetchRequest()
            request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
            request.fetchLimit = 1
            guard let object = try context.fetch(request).first else { return }
            try Self.replaceItems(of: object, with: trackIDs, in: context)
            object.dateModified = Date()
        }
    }

    // MARK: - Conversions

    private static func replaceItems(of playlist: CDPlaylist,
                                     with trackIDs: [UUID],
                                     in context: NSManagedObjectContext) throws {
        for case let item as CDPlaylistItem in (playlist.items ?? []) {
            context.delete(item)
        }
        guard !trackIDs.isEmpty else { return }

        let request = CDTrack.fetchRequest()
        request.predicate = NSPredicate(format: "id IN %@", trackIDs)
        let tracks = try context.fetch(request)
        let index = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })

        for (position, trackID) in trackIDs.enumerated() {
            guard let track = index[trackID] else { continue }
            let item = CDPlaylistItem(context: context)
            item.id = UUID()
            item.position = Int64(position)
            item.track = track
            item.playlist = playlist
        }
    }

    private static func makePlaylist(from object: CDPlaylist) -> Playlist {
        let items = (object.items as? Set<CDPlaylistItem>) ?? []
        let ordered = items.sorted { $0.position < $1.position }.compactMap { $0.track?.id }

        var definition: SmartPlaylistDefinition?
        if let data = object.smartDefinition {
            definition = try? JSONDecoder().decode(SmartPlaylistDefinition.self, from: data)
        }

        return Playlist(id: object.id,
                        name: object.name,
                        kind: Playlist.Kind(rawValue: object.kindRaw) ?? .manual,
                        trackIDs: ordered,
                        smartDefinition: definition,
                        dateCreated: object.dateCreated,
                        dateModified: object.dateModified,
                        isPinned: object.isPinned,
                        symbolName: object.symbolName,
                        descriptionText: object.descriptionText)
    }

    static func makeTrack(from object: CDTrack) -> Track {
        Track(id: object.id,
              url: URL(fileURLWithPath: object.path),
              securityScopeRoot: object.securityScopeRoot,
              title: object.title,
              artist: object.artist,
              albumArtist: object.albumArtist,
              album: object.album,
              composer: object.composer,
              genre: object.genre,
              year: object.year > 0 ? Int(object.year) : nil,
              trackNumber: object.trackNumber > 0 ? Int(object.trackNumber) : nil,
              trackTotal: object.trackTotal > 0 ? Int(object.trackTotal) : nil,
              discNumber: object.discNumber > 0 ? Int(object.discNumber) : nil,
              discTotal: object.discTotal > 0 ? Int(object.discTotal) : nil,
              comment: object.comment,
              lyrics: object.lyrics,
              isCompilation: object.isCompilation,
              duration: object.duration,
              sampleRate: object.sampleRate,
              channelCount: Int(object.channelCount),
              bitRate: object.bitRate > 0 ? Int(object.bitRate) : nil,
              format: AudioFormat(rawValue: object.formatRaw) ?? .unknown,
              fileSize: object.fileSize,
              dateAdded: object.dateAdded,
              dateModified: object.dateModified,
              lastPlayed: object.lastPlayed,
              playCount: Int(object.playCount),
              skipCount: Int(object.skipCount),
              rating: Int(object.rating),
              isFavorite: object.isFavorite,
              replayGain: object.replayGain == 0 ? nil : object.replayGain,
              replayGainPeak: object.replayGainPeak == 0 ? nil : object.replayGainPeak,
              fingerprint: object.fingerprint,
              artworkKey: object.artworkKey,
              hasEmbeddedArtwork: object.hasEmbeddedArtwork,
              isMissing: object.isMissing)
    }

    static func apply(_ track: Track, to object: CDTrack) {
        object.id = track.id
        object.path = track.url.path
        object.securityScopeRoot = track.securityScopeRoot
        object.title = track.title
        object.artist = track.artist
        object.albumArtist = track.albumArtist
        object.album = track.album
        object.composer = track.composer
        object.genre = track.genre
        object.comment = track.comment
        object.lyrics = track.lyrics
        object.year = Int64(track.year ?? 0)
        object.trackNumber = Int64(track.trackNumber ?? 0)
        object.trackTotal = Int64(track.trackTotal ?? 0)
        object.discNumber = Int64(track.discNumber ?? 0)
        object.discTotal = Int64(track.discTotal ?? 0)
        object.isCompilation = track.isCompilation
        object.duration = track.duration
        object.sampleRate = track.sampleRate
        object.channelCount = Int64(track.channelCount)
        object.bitRate = Int64(track.bitRate ?? 0)
        object.formatRaw = track.format.rawValue
        object.fileSize = track.fileSize
        object.dateAdded = track.dateAdded
        object.dateModified = track.dateModified
        object.lastPlayed = track.lastPlayed
        object.playCount = Int64(track.playCount)
        object.skipCount = Int64(track.skipCount)
        object.rating = Int64(track.rating)
        object.isFavorite = track.isFavorite
        object.replayGain = track.replayGain ?? 0
        object.replayGainPeak = track.replayGainPeak ?? 0
        object.fingerprint = track.fingerprint
        object.artworkKey = track.artworkKey
        object.hasEmbeddedArtwork = track.hasEmbeddedArtwork
        object.isMissing = track.isMissing
    }
}
