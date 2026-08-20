import Foundation

/// Champs modifiables par l'éditeur de tags.
///
/// Un champ à `nil` est laissé inchangé ; un champ à `""` efface la valeur.
/// Cette distinction est nécessaire pour l'édition par lot, où l'on ne veut
/// modifier que les champs saisis.
struct TagEdit: Sendable, Equatable {
    var title: String?
    var artist: String?
    var albumArtist: String?
    var album: String?
    var composer: String?
    var genre: String?
    var comment: String?
    var lyrics: String?
    var year: Int?
    var trackNumber: Int?
    var trackTotal: Int?
    var discNumber: Int?
    var discTotal: Int?
    var isCompilation: Bool?
    /// Nouvelle pochette (JPEG ou PNG). `nil` = inchangée.
    var artworkData: Data?
    /// Retire la pochette existante.
    var removeArtwork: Bool = false

    var isEmpty: Bool { self == TagEdit() }

    /// Construit une édition à partir d'une piste, tous champs renseignés.
    init(from track: Track? = nil) {
        guard let track else { return }
        title = track.title
        artist = track.artist
        albumArtist = track.albumArtist
        album = track.album
        composer = track.composer
        genre = track.genre
        comment = track.comment
        lyrics = track.lyrics
        year = track.year
        trackNumber = track.trackNumber
        trackTotal = track.trackTotal
        discNumber = track.discNumber
        discTotal = track.discTotal
        isCompilation = track.isCompilation
    }

    /// Applique l'édition à une piste en mémoire.
    func applied(to track: Track) -> Track {
        var updated = track
        if let title { updated.title = title }
        if let artist { updated.artist = artist }
        if let albumArtist { updated.albumArtist = albumArtist }
        if let album { updated.album = album }
        if let composer { updated.composer = composer.isEmpty ? nil : composer }
        if let genre { updated.genre = genre.isEmpty ? nil : genre }
        if let comment { updated.comment = comment.isEmpty ? nil : comment }
        if let lyrics { updated.lyrics = lyrics.isEmpty ? nil : lyrics }
        if let year { updated.year = year == 0 ? nil : year }
        if let trackNumber { updated.trackNumber = trackNumber == 0 ? nil : trackNumber }
        if let trackTotal { updated.trackTotal = trackTotal == 0 ? nil : trackTotal }
        if let discNumber { updated.discNumber = discNumber == 0 ? nil : discNumber }
        if let discTotal { updated.discTotal = discTotal == 0 ? nil : discTotal }
        if let isCompilation { updated.isCompilation = isCompilation }
        if artworkData != nil { updated.hasEmbeddedArtwork = true }
        if removeArtwork { updated.hasEmbeddedArtwork = false }
        return updated
    }
}

/// Écriture de tags ID3v2.4 dans un fichier MP3.
///
/// ## Approche
/// Le bloc ID3 se trouve en tête de fichier. Écrire un tag revient donc à
/// reconstruire ce bloc et à le préfixer aux données audio inchangées. Les
/// trames que Harmonia ne gère pas (POPM, TXXX personnalisées, chapitres…)
/// sont **relues et réinjectées** afin de ne rien perdre.
///
/// ## Sécurité
/// L'écriture passe par un fichier temporaire puis un remplacement atomique :
/// une interruption laisse le fichier d'origine intact.
enum ID3TagWriter {

    /// Trames prises en charge et donc régénérées à chaque écriture.
    private static let managedFrames: Set<String> = [
        "TIT2", "TPE1", "TPE2", "TALB", "TCOM", "TCON", "TRCK", "TPOS",
        "TDRC", "TYER", "TDAT", "COMM", "USLT", "APIC", "TCMP"
    ]

    /// Réécrit les tags du fichier MP3 situé à `url`.
    static func write(_ edit: TagEdit, to url: URL, existing: Track) throws {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw HarmoniaError.metadataWriteFailed(url, error.localizedDescription)
        }

        let header = try parseHeader(in: data)
        if header.usesUnsynchronisation {
            // Réécrire un tag « désynchronisé » demanderait de ré-encoder
            // toutes les trames conservées : on refuse plutôt que de risquer
            // une corruption silencieuse.
            throw HarmoniaError.metadataWriteFailed(url, "tag ID3 désynchronisé non pris en charge")
        }

        let preserved = header.tagSize > 0
            ? parseFrames(in: data, header: header).filter { !managedFrames.contains($0.identifier) }
            : []

        var body = Data()
        for frame in preserved {
            body.append(encodeFrame(identifier: frame.identifier, payload: frame.payload))
        }
        body.append(buildManagedFrames(edit, existing: existing))

        // Rembourrage : une prochaine édition qui n'agrandit pas le tag pourra
        // réutiliser cet espace sans réécrire tout le fichier.
        let padding = Data(repeating: 0, count: 1024)
        body.append(padding)

        var output = Data()
        output.append(contentsOf: Array("ID3".utf8))
        output.append(contentsOf: [0x04, 0x00])          // version 2.4.0
        output.append(0x00)                              // aucun drapeau
        output.append(contentsOf: syncsafe(UInt32(body.count)))
        output.append(body)
        output.append(data[(data.startIndex + header.totalSize)...])

        do {
            try FileUtilities.atomicallyReplace(url: url, with: output)
        } catch {
            throw HarmoniaError.metadataWriteFailed(url, error.localizedDescription)
        }
        Log.metadata.info("Tags ID3 écrits : \(url.lastPathComponent, privacy: .public)")
    }

    // MARK: - Construction des trames

    private static func buildManagedFrames(_ edit: TagEdit, existing: Track) -> Data {
        var data = Data()

        func text(_ identifier: String, _ value: String?) {
            guard let value, !value.isEmpty else { return }
            var payload = Data([0x03])                    // UTF-8
            payload.append(contentsOf: Array(value.utf8))
            data.append(encodeFrame(identifier: identifier, payload: payload))
        }

        text("TIT2", edit.title ?? existing.title)
        text("TPE1", edit.artist ?? existing.artist)
        text("TPE2", edit.albumArtist ?? existing.albumArtist)
        text("TALB", edit.album ?? existing.album)
        text("TCOM", edit.composer ?? existing.composer)
        text("TCON", edit.genre ?? existing.genre)

        if let year = edit.year ?? existing.year, year > 0 {
            text("TDRC", String(year))
        }

        let trackNumber = edit.trackNumber ?? existing.trackNumber
        let trackTotal = edit.trackTotal ?? existing.trackTotal
        if let trackNumber, trackNumber > 0 {
            text("TRCK", trackTotal.map { "\(trackNumber)/\($0)" } ?? "\(trackNumber)")
        }
        let discNumber = edit.discNumber ?? existing.discNumber
        let discTotal = edit.discTotal ?? existing.discTotal
        if let discNumber, discNumber > 0 {
            text("TPOS", discTotal.map { "\(discNumber)/\($0)" } ?? "\(discNumber)")
        }

        if edit.isCompilation ?? existing.isCompilation {
            text("TCMP", "1")
        }

        if let comment = edit.comment ?? existing.comment, !comment.isEmpty {
            var payload = Data([0x03])
            payload.append(contentsOf: Array("fra".utf8))  // langue
            payload.append(0x00)                           // descripteur vide
            payload.append(contentsOf: Array(comment.utf8))
            data.append(encodeFrame(identifier: "COMM", payload: payload))
        }

        if let lyrics = edit.lyrics ?? existing.lyrics, !lyrics.isEmpty {
            var payload = Data([0x03])
            payload.append(contentsOf: Array("fra".utf8))
            payload.append(0x00)
            payload.append(contentsOf: Array(lyrics.utf8))
            data.append(encodeFrame(identifier: "USLT", payload: payload))
        }

        if !edit.removeArtwork, let artwork = edit.artworkData {
            var payload = Data([0x03])
            let mime = artwork.isPNG ? "image/png" : "image/jpeg"
            payload.append(contentsOf: Array(mime.utf8))
            payload.append(0x00)
            payload.append(0x03)                           // type 3 : pochette avant
            payload.append(0x00)                           // description vide
            payload.append(artwork)
            data.append(encodeFrame(identifier: "APIC", payload: payload))
        }

        return data
    }

    private static func encodeFrame(identifier: String, payload: Data) -> Data {
        var frame = Data()
        frame.append(contentsOf: Array(identifier.utf8.prefix(4)))
        frame.append(contentsOf: syncsafe(UInt32(payload.count)))
        frame.append(contentsOf: [0x00, 0x00])             // drapeaux de trame
        frame.append(payload)
        return frame
    }

    // MARK: - Analyse de l'existant

    struct TagHeader {
        var majorVersion: UInt8
        /// Taille des trames, hors en-tête de 10 octets.
        var tagSize: Int
        /// Taille totale à sauter dans le fichier d'origine.
        var totalSize: Int
        var usesUnsynchronisation: Bool
        var hasExtendedHeader: Bool
    }

    /// Lit l'en-tête ID3 en tête de fichier ; renvoie un en-tête vide si absent.
    static func parseHeader(in data: Data) throws -> TagHeader {
        guard data.count >= 10 else {
            throw HarmoniaError.metadataWriteFailed(URL(fileURLWithPath: "/"), "fichier trop court")
        }
        let bytes = [UInt8](data.prefix(10))
        guard bytes[0] == 0x49, bytes[1] == 0x44, bytes[2] == 0x33 else {
            return TagHeader(majorVersion: 0, tagSize: 0, totalSize: 0,
                             usesUnsynchronisation: false, hasExtendedHeader: false)
        }
        let flags = bytes[5]
        let size = Int(desyncsafe(Array(bytes[6...9])))
        let hasFooter = (flags & 0x10) != 0
        return TagHeader(majorVersion: bytes[3],
                         tagSize: size,
                         totalSize: 10 + size + (hasFooter ? 10 : 0),
                         usesUnsynchronisation: (flags & 0x80) != 0,
                         hasExtendedHeader: (flags & 0x40) != 0)
    }

    struct Frame {
        let identifier: String
        let payload: Data
    }

    /// Énumère les trames d'un tag existant.
    ///
    /// Attention : en ID3v2.3 la taille de trame est un entier 32 bits normal,
    /// alors qu'en 2.4 elle est *syncsafe*. Confondre les deux décale toute la
    /// lecture ; d'où la lecture conditionnelle sur la version.
    static func parseFrames(in data: Data, header: TagHeader) -> [Frame] {
        guard header.tagSize > 0 else { return [] }
        var frames: [Frame] = []
        var offset = data.startIndex + 10
        let end = min(data.endIndex, data.startIndex + 10 + header.tagSize)

        if header.hasExtendedHeader, offset + 4 <= end {
            let extendedSize = Int(desyncsafe(Array(data[offset..<(offset + 4)])))
            offset += max(4, extendedSize)
        }

        while offset + 10 <= end {
            let idBytes = [UInt8](data[offset..<(offset + 4)])
            // Une suite de zéros marque le début du rembourrage.
            guard idBytes[0] != 0 else { break }
            guard let identifier = String(bytes: idBytes, encoding: .isoLatin1) else { break }

            let sizeBytes = Array(data[(offset + 4)..<(offset + 8)])
            let size = header.majorVersion >= 4
                ? Int(desyncsafe(sizeBytes))
                : Int(bigEndian(sizeBytes))
            guard size > 0, offset + 10 + size <= end else { break }

            let payload = Data(data[(offset + 10)..<(offset + 10 + size)])
            frames.append(Frame(identifier: identifier, payload: payload))
            offset += 10 + size
        }
        return frames
    }

    // MARK: - Entiers

    /// Encode un entier « syncsafe » : 7 bits utiles par octet, bit de poids
    /// fort toujours nul, pour ne jamais imiter un motif de synchronisation MPEG.
    private static func syncsafe(_ value: UInt32) -> [UInt8] {
        let capped = min(value, 0x0FFF_FFFF)
        return [
            UInt8((capped >> 21) & 0x7F),
            UInt8((capped >> 14) & 0x7F),
            UInt8((capped >> 7) & 0x7F),
            UInt8(capped & 0x7F)
        ]
    }

    private static func desyncsafe(_ bytes: [UInt8]) -> UInt32 {
        guard bytes.count == 4 else { return 0 }
        var value = UInt32(bytes[0] & 0x7F)
        value = (value << 7) | UInt32(bytes[1] & 0x7F)
        value = (value << 7) | UInt32(bytes[2] & 0x7F)
        value = (value << 7) | UInt32(bytes[3] & 0x7F)
        return value
    }

    private static func bigEndian(_ bytes: [UInt8]) -> UInt32 {
        guard bytes.count == 4 else { return 0 }
        var value = UInt32(bytes[0])
        value = (value << 8) | UInt32(bytes[1])
        value = (value << 8) | UInt32(bytes[2])
        value = (value << 8) | UInt32(bytes[3])
        return value
    }
}

extension Data {
    /// Détection du format d'image par nombre magique.
    var isPNG: Bool {
        count >= 8 && self[startIndex] == 0x89
            && self[startIndex + 1] == 0x50
            && self[startIndex + 2] == 0x4E
            && self[startIndex + 3] == 0x47
    }

    var isJPEG: Bool {
        count >= 3 && self[startIndex] == 0xFF
            && self[startIndex + 1] == 0xD8
            && self[startIndex + 2] == 0xFF
    }
}
