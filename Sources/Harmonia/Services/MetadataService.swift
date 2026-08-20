import Foundation
import AVFoundation
import AppKit
import AudioTags

/// Lecture et écriture des métadonnées audio.
///
/// Trois sources sont combinées, par ordre de priorité décroissante :
///  1. les tags intégrés (ID3, atomes iTunes, Vorbis comments) ;
///  2. les fichiers annexes du dossier (`cover.jpg`, `titre.lrc`) ;
///  3. le nom du fichier, en dernier recours.
///
/// Toutes les méthodes sont sûres hors du thread principal.
final class MetadataService: @unchecked Sendable {

    static let shared = MetadataService()

    /// Sérialise les lectures lourdes pour ne pas saturer le disque pendant un
    /// import massif ; la parallélisation est gérée plus haut, par lots.
    private let parseQueue = DispatchQueue(label: "com.harmonia.metadata", qos: .utility, attributes: .concurrent)

    private init() {}

    // MARK: - Lecture

    /// Lit toutes les métadonnées d'un fichier.
    func read(url: URL) async -> AudioMetadata {
        var metadata = AudioMetadata()

        // 1. Caractéristiques techniques — toujours fiables, lues à la source.
        if let technical = Self.readTechnicalInfo(url: url) {
            metadata.duration = technical.duration
            metadata.sampleRate = technical.sampleRate
            metadata.channelCount = technical.channelCount
        }

        // 2. Tags.
        let format = AudioFormat(fileExtension: url.pathExtension)
        if format == .flac {
            if let result = try? FLACTagReader.read(contentsOf: url) {
                let technicalDuration = metadata.duration
                metadata = Self.convert(result.tags, streamInfo: result.streamInfo)
                if metadata.duration <= 0 { metadata.duration = technicalDuration }
            }
        } else {
            let items = await Self.loadMetadataItems(url: url)
            Self.apply(items, to: &metadata)
        }

        // 3. Repli sur le nom de fichier.
        if metadata.title?.isEmpty ?? true {
            metadata.title = url.deletingPathExtension().lastPathComponent
        }
        if metadata.bitRate == nil, metadata.duration > 0 {
            let size = FileUtilities.fileSize(of: url)
            metadata.bitRate = Int(Double(size) * 8 / metadata.duration)
        }
        return metadata
    }

    /// Durée, fréquence d'échantillonnage et canaux, lus via `AVAudioFile`.
    ///
    /// Plus fiable et bien plus rapide que `AVAsset.duration` : seul l'en-tête
    /// du fichier est consulté.
    static func readTechnicalInfo(url: URL) -> (duration: TimeInterval, sampleRate: Double, channelCount: Int)? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        guard format.sampleRate > 0 else { return nil }
        return (Double(file.length) / format.sampleRate, format.sampleRate, Int(format.channelCount))
    }

    /// Représentation neutre d'un élément de métadonnée, indépendante de la
    /// version d'API utilisée pour le charger.
    struct RawItem: Sendable {
        var identifier: String?
        var commonKey: String?
        var key: String?
        var string: String?
        var number: Double?
        var data: Data?
    }

    /// Charge les éléments de métadonnées d'un fichier.
    ///
    /// macOS 13 a introduit l'API asynchrone `load(_:)` ; la variante
    /// synchrone reste nécessaire pour macOS 12, cible minimale du projet.
    private static func loadMetadataItems(url: URL) async -> [RawItem] {
        let asset = AVURLAsset(url: url)
        if #available(macOS 13.0, *) {
            guard let items = try? await asset.load(.metadata) else { return [] }
            var result: [RawItem] = []
            result.reserveCapacity(items.count)
            for item in items {
                let values = try? await item.load(.stringValue, .numberValue, .dataValue)
                result.append(RawItem(identifier: item.identifier?.rawValue,
                                      commonKey: item.commonKey?.rawValue,
                                      key: item.key?.description,
                                      string: values?.0,
                                      number: values?.1?.doubleValue,
                                      data: values?.2))
            }
            return result
        } else {
            return legacyItems(of: asset)
        }
    }

    @available(macOS, introduced: 12.0, deprecated: 13.0,
               message: "Chemin de compatibilité macOS 12 ; supprimer lorsque la cible passera à macOS 13.")
    private static func legacyItems(of asset: AVURLAsset) -> [RawItem] {
        asset.metadata.map { item in
            RawItem(identifier: item.identifier?.rawValue,
                    commonKey: item.commonKey?.rawValue,
                    key: item.key?.description,
                    string: item.stringValue,
                    number: item.numberValue?.doubleValue,
                    data: item.dataValue)
        }
    }

    /// Projette les éléments bruts sur `AudioMetadata`.
    ///
    /// Le même champ logique porte des identifiants différents selon le
    /// conteneur (`TPE2` en ID3, `aART` en MP4) : on accepte les deux, la
    /// première valeur non vide gagne.
    static func apply(_ items: [RawItem], to metadata: inout AudioMetadata) {
        func assign(_ current: inout String?, _ value: String?) {
            guard current?.isEmpty ?? true, let value, !value.isEmpty else { return }
            current = value.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        for item in items {
            let identifier = item.identifier ?? ""
            let common = item.commonKey ?? ""
            let key = (item.key ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))

            switch true {
            case common == "title", identifier.hasSuffix("TIT2"), key == "©nam":
                assign(&metadata.title, item.string)

            case common == "artist", identifier.hasSuffix("TPE1"), key == "©ART":
                assign(&metadata.artist, item.string)

            case identifier.hasSuffix("TPE2"), key == "aART":
                assign(&metadata.albumArtist, item.string)

            case common == "albumName", identifier.hasSuffix("TALB"), key == "©alb":
                assign(&metadata.album, item.string)

            case identifier.hasSuffix("TCOM"), key == "©wrt":
                assign(&metadata.composer, item.string)

            case identifier.hasSuffix("TCON"), key == "©gen", key == "gnre", common == "type":
                assign(&metadata.genre, Self.normalizeGenre(item.string))

            case identifier.hasSuffix("COMM"), key == "©cmt":
                assign(&metadata.comment, item.string)

            case identifier.hasSuffix("USLT"), key == "©lyr":
                assign(&metadata.lyrics, item.string)

            case common == "artwork", identifier.hasSuffix("APIC"), key == "covr":
                if metadata.artworkData == nil { metadata.artworkData = item.data }

            case identifier.hasSuffix("TRCK"), key == "trkn":
                Self.applyPair(item, number: &metadata.trackNumber, total: &metadata.trackTotal)

            case identifier.hasSuffix("TPOS"), key == "disk":
                Self.applyPair(item, number: &metadata.discNumber, total: &metadata.discTotal)

            case identifier.hasSuffix("TDRC"), identifier.hasSuffix("TYER"),
                 key == "©day", common == "creationDate":
                if metadata.year == nil {
                    if let text = item.string { metadata.year = Int(text.prefix(4)) }
                    else if let number = item.number { metadata.year = Int(number) }
                }

            case identifier.hasSuffix("TCMP"), key == "cpil":
                if let number = item.number { metadata.isCompilation = number != 0 }
                else if let text = item.string { metadata.isCompilation = text == "1" }

            default:
                // Les gains ReplayGain sont stockés en trames TXXX libres.
                if let text = item.string, identifier.hasSuffix("TXXX") || key.hasPrefix("----") {
                    Self.applyReplayGain(text, to: &metadata)
                }
            }
        }

        if metadata.albumArtist?.isEmpty ?? true { metadata.albumArtist = metadata.artist }
        if let lyrics = metadata.lyrics, lyrics.contains("[") {
            let parsed = Lyrics.parseLRC(lyrics, source: .embedded)
            if parsed.isSynchronized { metadata.synchronizedLyrics = parsed.lines }
        }
    }

    /// `TRCK` vaut « 4/12 » ; les atomes MP4 `trkn` livrent un nombre seul.
    private static func applyPair(_ item: RawItem, number: inout Int?, total: inout Int?) {
        if let text = item.string, text.contains("/") {
            let parts = text.split(separator: "/")
            number = number ?? Int(parts[0].trimmingCharacters(in: .whitespaces))
            if parts.count > 1 { total = total ?? Int(parts[1].trimmingCharacters(in: .whitespaces)) }
        } else if let text = item.string, let value = Int(text) {
            number = number ?? value
        } else if let value = item.number {
            number = number ?? Int(value)
        }
    }

    private static func applyReplayGain(_ text: String, to metadata: inout AudioMetadata) {
        let lower = text.lowercased()
        guard lower.contains("db") || lower.contains("replaygain") else { return }
        let cleaned = text.replacingOccurrences(of: "dB", with: "", options: .caseInsensitive)
                          .trimmingCharacters(in: .whitespaces)
        if let value = Float(cleaned), metadata.replayGain == nil, abs(value) < 30 {
            metadata.replayGain = value
        }
    }

    /// Les genres ID3v1 apparaissent parfois sous la forme « (17) » ou « (17)Rock ».
    private static func normalizeGenre(_ raw: String?) -> String? {
        guard var value = raw?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
        if value.hasPrefix("("), let close = value.firstIndex(of: ")") {
            let numeric = String(value[value.index(after: value.startIndex)..<close])
            let remainder = String(value[value.index(after: close)...]).trimmingCharacters(in: .whitespaces)
            if !remainder.isEmpty { return remainder }
            if let index = Int(numeric), let name = id3v1Genres[safe: index] { return name }
            value = numeric
        }
        return value
    }

    /// Table ID3v1 (les 80 premiers genres, largement suffisants en pratique).
    private static let id3v1Genres: [String] = [
        "Blues", "Classic Rock", "Country", "Dance", "Disco", "Funk", "Grunge", "Hip-Hop",
        "Jazz", "Metal", "New Age", "Oldies", "Other", "Pop", "R&B", "Rap", "Reggae", "Rock",
        "Techno", "Industrial", "Alternative", "Ska", "Death Metal", "Pranks", "Soundtrack",
        "Euro-Techno", "Ambient", "Trip-Hop", "Vocal", "Jazz+Funk", "Fusion", "Trance",
        "Classical", "Instrumental", "Acid", "House", "Game", "Sound Clip", "Gospel", "Noise",
        "Alt. Rock", "Bass", "Soul", "Punk", "Space", "Meditative", "Instrumental Pop",
        "Instrumental Rock", "Ethnic", "Gothic", "Darkwave", "Techno-Industrial", "Electronic",
        "Pop-Folk", "Eurodance", "Dream", "Southern Rock", "Comedy", "Cult", "Gangsta Rap",
        "Top 40", "Christian Rap", "Pop/Funk", "Jungle", "Native American", "Cabaret",
        "New Wave", "Psychedelic", "Rave", "Showtunes", "Trailer", "Lo-Fi", "Tribal",
        "Acid Punk", "Acid Jazz", "Polka", "Retro", "Musical", "Rock & Roll", "Hard Rock"
    ]

    // MARK: - Pochettes

    /// Pochette d'une piste, avec cache et repli sur les fichiers du dossier.
    func artwork(for track: Track) async -> NSImage? {
        let key = track.artworkKey ?? ArtworkCache.key(artist: track.displayAlbumArtist, album: track.album)
        if let cached = ArtworkCache.shared.image(forKey: key) { return cached }

        if track.hasEmbeddedArtwork, let image = await embeddedArtwork(url: track.url) {
            ArtworkCache.shared.store(image, forKey: key)
            return image
        }
        if let image = Self.sidecarArtwork(near: track.url) {
            ArtworkCache.shared.store(image, forKey: key)
            return image
        }
        // Dernière chance : relire le fichier même si le drapeau était faux
        // (une piste importée avant l'extraction de pochette, par exemple).
        if let image = await embeddedArtwork(url: track.url) {
            ArtworkCache.shared.store(image, forKey: key)
            return image
        }
        return nil
    }

    private func embeddedArtwork(url: URL) async -> NSImage? {
        if AudioFormat(fileExtension: url.pathExtension) == .flac {
            guard let tags = try? FLACTagReader.read(contentsOf: url).tags,
                  let data = tags.frontCover?.data else { return nil }
            return NSImage(data: data)
        }
        let items = await Self.loadMetadataItems(url: url)
        for item in items {
            let identifier = item.identifier ?? ""
            let key = (item.key ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            if item.commonKey == "artwork" || identifier.hasSuffix("APIC") || key == "covr",
               let data = item.data, let image = NSImage(data: data) {
                return image
            }
        }
        return nil
    }

    /// Cherche `cover.jpg`, `folder.png`… à côté du fichier audio.
    static func sidecarArtwork(near url: URL) -> NSImage? {
        let directory = url.deletingLastPathComponent()
        let names = ["cover", "folder", "front", "album", "albumart", url.deletingPathExtension().lastPathComponent]
        let extensions = ["jpg", "jpeg", "png", "webp"]

        for name in names {
            for ext in extensions {
                let candidate = directory.appendingPathComponent(name).appendingPathExtension(ext)
                if FileManager.default.fileExists(atPath: candidate.path),
                   let image = NSImage(contentsOf: candidate) {
                    return image
                }
            }
        }
        return nil
    }

    // MARK: - Paroles

    /// Paroles d'une piste : tag intégré, puis fichier `.lrc`/`.txt` voisin.
    func lyrics(for track: Track) async -> Lyrics {
        if let embedded = track.lyrics, !embedded.isEmpty {
            return Lyrics.parseLRC(embedded, source: .embedded)
        }
        if let sidecar = Self.sidecarLyrics(near: track.url) { return sidecar }

        // La piste peut avoir été importée sans lecture des paroles.
        let metadata = await read(url: track.url)
        if let lyrics = metadata.lyrics, !lyrics.isEmpty {
            return Lyrics.parseLRC(lyrics, source: .embedded)
        }
        return .empty
    }

    static func sidecarLyrics(near url: URL) -> Lyrics? {
        for ext in ["lrc", "txt"] {
            let candidate = url.deletingPathExtension().appendingPathExtension(ext)
            guard FileManager.default.fileExists(atPath: candidate.path),
                  let raw = try? String(contentsOf: candidate, encoding: .utf8) else { continue }
            let parsed = Lyrics.parseLRC(raw, source: .sidecarFile)
            if !parsed.isEmpty { return parsed }
        }
        return nil
    }

    // MARK: - Écriture

    /// Écrit les tags dans le fichier.
    ///
    /// - MP3 : réécriture directe du bloc ID3v2.4.
    /// - FLAC : réécriture des Vorbis comments et des blocs `PICTURE`.
    /// - M4A/AAC/ALAC : réexport en copie de flux (`passthrough`) avec les
    ///   nouveaux atomes — l'audio n'est jamais réencodé.
    /// - WAV/AIFF : non pris en charge en écriture ; les modifications restent
    ///   enregistrées dans la bibliothèque Harmonia.
    func write(_ edit: TagEdit, to track: Track) async throws {
        guard FileManager.default.fileExists(atPath: track.url.path) else {
            throw HarmoniaError.fileNotFound(track.url)
        }
        guard FileManager.default.isWritableFile(atPath: track.url.path) else {
            throw HarmoniaError.permissionDenied(track.url)
        }

        switch track.format {
        case .mp3, .flac:
            try Self.writeWithAudioTags(edit, to: track)
        case .aac, .alac:
            try await writeMPEG4(edit, to: track)
        default:
            throw HarmoniaError.unsupportedFormat(track.format.displayName)
        }
    }

    /// Projette les tags du paquet `AudioTags` sur le modèle de l'application.
    static func convert(_ tags: AudioTags, streamInfo: StreamInfo?) -> AudioMetadata {
        var metadata = AudioMetadata()
        metadata.title = tags.title
        metadata.artist = tags.artist
        metadata.albumArtist = tags.albumArtist ?? tags.artist
        metadata.album = tags.album
        metadata.composer = tags.composer
        metadata.genre = tags.genre
        metadata.comment = tags.comment
        metadata.lyrics = tags.lyrics
        metadata.year = tags.year
        metadata.trackNumber = tags.trackNumber
        metadata.trackTotal = tags.trackTotal
        metadata.discNumber = tags.discNumber
        metadata.discTotal = tags.discTotal
        metadata.isCompilation = tags.isCompilation
        metadata.replayGain = tags.replayGain?.trackGain
        metadata.replayGainPeak = tags.replayGain?.trackPeak
        metadata.artworkData = tags.frontCover?.data

        if let streamInfo {
            metadata.sampleRate = Double(streamInfo.sampleRate)
            metadata.channelCount = streamInfo.channelCount
            metadata.bitRate = streamInfo.bitRate
            if let duration = streamInfo.duration { metadata.duration = duration }
        }

        if let lyrics = metadata.lyrics, lyrics.contains("[") {
            let parsed = Lyrics.parseLRC(lyrics, source: .embedded)
            if parsed.isSynchronized { metadata.synchronizedLyrics = parsed.lines }
        }
        return metadata
    }

    /// Écrit les tags FLAC ou ID3 via le paquet `AudioTags`.
    ///
    /// L'édition est appliquée par-dessus les tags déjà présents : les champs
    /// que l'utilisateur n'a pas touchés — et les trames que le paquet ne gère
    /// pas — restent en place.
    static func writeWithAudioTags(_ edit: TagEdit, to track: Track) throws {
        var tags = (try? TagFile.read(contentsOf: track.url).tags) ?? AudioTags()

        func assign(_ field: inout String?, _ value: String?) {
            guard let value else { return }
            field = value.isEmpty ? nil : value
        }
        assign(&tags.title, edit.title ?? track.title)
        assign(&tags.artist, edit.artist ?? track.artist)
        assign(&tags.albumArtist, edit.albumArtist ?? track.albumArtist)
        assign(&tags.album, edit.album ?? track.album)
        assign(&tags.composer, edit.composer ?? track.composer)
        assign(&tags.genre, edit.genre ?? track.genre)
        assign(&tags.comment, edit.comment ?? track.comment)
        assign(&tags.lyrics, edit.lyrics ?? track.lyrics)

        tags.year = edit.year ?? track.year
        tags.trackNumber = edit.trackNumber ?? track.trackNumber
        tags.trackTotal = edit.trackTotal ?? track.trackTotal
        tags.discNumber = edit.discNumber ?? track.discNumber
        tags.discTotal = edit.discTotal ?? track.discTotal
        tags.isCompilation = edit.isCompilation ?? track.isCompilation

        if edit.removeArtwork {
            tags.pictures = []
        } else if let artwork = edit.artworkData {
            tags.pictures = [AttachedPicture(kind: .frontCover, data: artwork)]
        }

        do {
            try TagFile.write(tags, to: track.url)
        } catch {
            throw HarmoniaError.metadataWriteFailed(track.url, String(describing: error))
        }
    }

    /// Réécrit un conteneur MPEG-4 en conservant le flux audio d'origine.
    private func writeMPEG4(_ edit: TagEdit, to track: Track) async throws {
        let asset = AVURLAsset(url: track.url)
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw HarmoniaError.metadataWriteFailed(track.url, "export impossible")
        }

        let temporary = FileUtilities.cachesDirectory
            .appendingPathComponent("tagwrite-\(UUID().uuidString)")
            .appendingPathExtension(track.url.pathExtension)

        export.outputURL = temporary
        export.outputFileType = .m4a
        export.metadata = Self.mpeg4Metadata(edit, existing: track)

        await export.export()
        guard export.status == .completed else {
            try? FileManager.default.removeItem(at: temporary)
            throw HarmoniaError.metadataWriteFailed(track.url,
                                                    export.error?.localizedDescription ?? "export interrompu")
        }

        do {
            let data = try Data(contentsOf: temporary)
            try FileUtilities.atomicallyReplace(url: track.url, with: data)
            try? FileManager.default.removeItem(at: temporary)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw HarmoniaError.metadataWriteFailed(track.url, error.localizedDescription)
        }
        Log.metadata.info("Atomes MPEG-4 écrits : \(track.url.lastPathComponent, privacy: .public)")
    }

    private static func mpeg4Metadata(_ edit: TagEdit, existing: Track) -> [AVMetadataItem] {
        var items: [AVMetadataItem] = []

        func add(_ identifier: AVMetadataIdentifier, _ value: (any NSCopying & NSObjectProtocol)?) {
            guard let value else { return }
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = value
            item.extendedLanguageTag = "und"
            items.append(item)
        }

        add(.iTunesMetadataSongName, (edit.title ?? existing.title) as NSString)
        add(.iTunesMetadataArtist, (edit.artist ?? existing.artist) as NSString)
        add(.iTunesMetadataAlbumArtist, (edit.albumArtist ?? existing.albumArtist) as NSString)
        add(.iTunesMetadataAlbum, (edit.album ?? existing.album) as NSString)
        if let composer = edit.composer ?? existing.composer { add(.iTunesMetadataComposer, composer as NSString) }
        if let genre = edit.genre ?? existing.genre { add(.iTunesMetadataUserGenre, genre as NSString) }
        if let comment = edit.comment ?? existing.comment { add(.iTunesMetadataUserComment, comment as NSString) }
        if let lyrics = edit.lyrics ?? existing.lyrics { add(.iTunesMetadataLyrics, lyrics as NSString) }
        if let year = edit.year ?? existing.year, year > 0 {
            add(.iTunesMetadataReleaseDate, String(year) as NSString)
        }
        if let artwork = edit.artworkData, !edit.removeArtwork {
            add(.iTunesMetadataCoverArt, artwork as NSData)
        }
        return items
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
