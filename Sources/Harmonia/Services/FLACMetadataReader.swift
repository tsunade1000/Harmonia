import Foundation

/// Lecteur des blocs de métadonnées FLAC.
///
/// `AVFoundation` sait décoder l'audio FLAC depuis macOS 11, mais n'expose pas
/// les *Vorbis comments* ni les blocs `PICTURE`. Ce lecteur comble le manque en
/// analysant directement la structure du fichier, décrite par la spécification
/// FLAC :
///
/// ```
/// "fLaC" | bloc(0..n)
/// bloc  = [dernier:1 bits][type:7 bits][taille:24 bits gros-boutiste] + charge
/// ```
///
/// Seul l'en-tête du fichier est lu (quelques kilo-octets), jamais l'audio.
enum FLACMetadataReader {

    private enum BlockType: UInt8 {
        case streamInfo = 0
        case padding = 1
        case application = 2
        case seekTable = 3
        case vorbisComment = 4
        case cueSheet = 5
        case picture = 6
    }

    /// Taille maximale d'en-tête analysée : au-delà, on considère le fichier
    /// malformé plutôt que de charger un fichier entier en mémoire.
    private static let maximumHeaderBytes = 16 * 1024 * 1024

    /// Analyse un fichier FLAC et renvoie ses métadonnées.
    /// - Returns: `nil` si le fichier n'est pas un FLAC valide.
    static func read(url: URL) throws -> AudioMetadata? {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            throw HarmoniaError.fileNotFound(url)
        }
        defer { try? handle.close() }

        guard let magic = try handle.read(upToCount: 4), magic == Data("fLaC".utf8) else {
            return nil
        }

        var metadata = AudioMetadata()
        var isLast = false
        var consumed = 4

        while !isLast, consumed < maximumHeaderBytes {
            guard let header = try handle.read(upToCount: 4), header.count == 4 else { break }
            consumed += 4

            let bytes = [UInt8](header)
            isLast = (bytes[0] & 0x80) != 0
            let rawType = bytes[0] & 0x7F
            let length = Int(bytes[1]) << 16 | Int(bytes[2]) << 8 | Int(bytes[3])
            guard length >= 0, consumed + length <= maximumHeaderBytes else { break }

            guard let type = BlockType(rawValue: rawType) else {
                _ = try handle.read(upToCount: length)   // bloc inconnu : ignoré
                consumed += length
                continue
            }

            switch type {
            case .streamInfo:
                if let payload = try handle.read(upToCount: length), payload.count >= 34 {
                    applyStreamInfo(payload, to: &metadata)
                }
            case .vorbisComment:
                if let payload = try handle.read(upToCount: length) {
                    applyVorbisComment(payload, to: &metadata)
                }
            case .picture:
                if let payload = try handle.read(upToCount: length) {
                    applyPicture(payload, to: &metadata)
                }
            default:
                _ = try handle.read(upToCount: length)
            }
            consumed += length
        }

        // Le débit moyen n'est pas stocké : on le déduit de la taille utile.
        if metadata.duration > 0 {
            let audioBytes = max(0, FileUtilities.fileSize(of: url) - Int64(consumed))
            metadata.bitRate = Int(Double(audioBytes) * 8 / metadata.duration)
        }
        return metadata
    }

    // MARK: - STREAMINFO

    /// Les champs sont empaquetés au bit près à partir de l'octet 10 :
    /// `fréquence(20) | canaux-1(3) | bits-1(5) | total d'échantillons(36)`.
    private static func applyStreamInfo(_ payload: Data, to metadata: inout AudioMetadata) {
        let bytes = [UInt8](payload)
        let sampleRate = (Int(bytes[10]) << 12) | (Int(bytes[11]) << 4) | (Int(bytes[12]) >> 4)
        let channels = ((Int(bytes[12]) >> 1) & 0x07) + 1

        var totalSamples = UInt64(bytes[13] & 0x0F) << 32
        totalSamples |= UInt64(bytes[14]) << 24
        totalSamples |= UInt64(bytes[15]) << 16
        totalSamples |= UInt64(bytes[16]) << 8
        totalSamples |= UInt64(bytes[17])

        metadata.sampleRate = Double(max(1, sampleRate))
        metadata.channelCount = channels
        metadata.duration = sampleRate > 0 ? Double(totalSamples) / Double(sampleRate) : 0
    }

    // MARK: - VORBIS_COMMENT

    /// Format : `taille éditeur(4 LE) | éditeur | nombre(4 LE) | (taille(4 LE) | "CLÉ=valeur")*`
    private static func applyVorbisComment(_ payload: Data, to metadata: inout AudioMetadata) {
        var cursor = ByteCursor(payload)
        guard let vendorLength = cursor.readUInt32LE() else { return }
        cursor.skip(Int(vendorLength))
        guard let count = cursor.readUInt32LE() else { return }

        var comments: [String: String] = [:]
        for _ in 0..<min(count, 4096) {
            guard let length = cursor.readUInt32LE(),
                  let raw = cursor.readString(Int(length)) else { break }
            guard let separator = raw.firstIndex(of: "=") else { continue }
            let key = String(raw[raw.startIndex..<separator]).uppercased()
            let value = String(raw[raw.index(after: separator)...])
            // Les champs multivalués (ARTIST répété) sont concaténés.
            if let existing = comments[key] {
                comments[key] = existing + " / " + value
            } else {
                comments[key] = value
            }
        }

        metadata.title       = comments["TITLE"]
        metadata.artist      = comments["ARTIST"]
        metadata.albumArtist = comments["ALBUMARTIST"] ?? comments["ALBUM ARTIST"]
        metadata.album       = comments["ALBUM"]
        metadata.composer    = comments["COMPOSER"]
        metadata.genre       = comments["GENRE"]
        metadata.comment     = comments["COMMENT"] ?? comments["DESCRIPTION"]
        metadata.lyrics      = comments["LYRICS"] ?? comments["UNSYNCEDLYRICS"]

        if let date = comments["DATE"] ?? comments["YEAR"] {
            metadata.year = Int(date.prefix(4))
        }
        // « 3/12 » ou « 3 » selon les encodeurs.
        if let track = comments["TRACKNUMBER"] {
            let parts = track.split(separator: "/")
            metadata.trackNumber = Int(parts.first ?? "")
            metadata.trackTotal = parts.count > 1 ? Int(parts[1]) : Int(comments["TRACKTOTAL"] ?? "")
        }
        if let disc = comments["DISCNUMBER"] {
            let parts = disc.split(separator: "/")
            metadata.discNumber = Int(parts.first ?? "")
            metadata.discTotal = parts.count > 1 ? Int(parts[1]) : Int(comments["DISCTOTAL"] ?? "")
        }
        if let compilation = comments["COMPILATION"] {
            metadata.isCompilation = compilation == "1" || compilation.lowercased() == "true"
        }
        if let gain = comments["REPLAYGAIN_TRACK_GAIN"] {
            metadata.replayGain = Float(gain.replacingOccurrences(of: " dB", with: "")
                                            .trimmingCharacters(in: .whitespaces))
        }
        if let peak = comments["REPLAYGAIN_TRACK_PEAK"] {
            metadata.replayGainPeak = Float(peak)
        }
        if let lyrics = metadata.lyrics, lyrics.contains("[") {
            let parsed = Lyrics.parseLRC(lyrics, source: .embedded)
            if parsed.isSynchronized { metadata.synchronizedLyrics = parsed.lines }
        }
    }

    // MARK: - PICTURE

    /// Format : `type(4) | tailleMime(4) | mime | tailleDesc(4) | desc | l(4) | h(4) | prof(4) | couleurs(4) | tailleDonnées(4) | données`
    /// Toutes les longueurs sont gros-boutistes.
    private static func applyPicture(_ payload: Data, to metadata: inout AudioMetadata) {
        var cursor = ByteCursor(payload)
        guard let pictureType = cursor.readUInt32BE(),
              let mimeLength = cursor.readUInt32BE(),
              cursor.readString(Int(mimeLength)) != nil,
              let descriptionLength = cursor.readUInt32BE() else { return }
        cursor.skip(Int(descriptionLength))
        cursor.skip(16)   // largeur, hauteur, profondeur, couleurs indexées
        guard let dataLength = cursor.readUInt32BE(),
              let imageData = cursor.readData(Int(dataLength)) else { return }

        // Type 3 = pochette avant ; on ne remplace une image déjà trouvée que
        // si la nouvelle est effectivement la face avant.
        if metadata.artworkData == nil || pictureType == 3 {
            metadata.artworkData = imageData
        }
    }
}

/// Lecteur séquentiel sur un `Data`, avec bornes vérifiées.
private struct ByteCursor {
    private let data: Data
    private var offset: Int

    init(_ data: Data) {
        self.data = data
        self.offset = data.startIndex
    }

    private var remaining: Int { data.endIndex - offset }

    mutating func skip(_ count: Int) {
        offset = min(data.endIndex, offset + max(0, count))
    }

    mutating func readData(_ count: Int) -> Data? {
        guard count >= 0, remaining >= count else { return nil }
        let slice = data[offset..<(offset + count)]
        offset += count
        return Data(slice)
    }

    mutating func readString(_ count: Int) -> String? {
        guard let slice = readData(count) else { return nil }
        return String(data: slice, encoding: .utf8) ?? String(data: slice, encoding: .isoLatin1)
    }

    mutating func readUInt32LE() -> UInt32? {
        guard let slice = readData(4) else { return nil }
        let bytes = [UInt8](slice)
        var value = UInt32(bytes[3])
        value = (value << 8) | UInt32(bytes[2])
        value = (value << 8) | UInt32(bytes[1])
        value = (value << 8) | UInt32(bytes[0])
        return value
    }

    mutating func readUInt32BE() -> UInt32? {
        guard let slice = readData(4) else { return nil }
        let bytes = [UInt8](slice)
        var value = UInt32(bytes[0])
        value = (value << 8) | UInt32(bytes[1])
        value = (value << 8) | UInt32(bytes[2])
        value = (value << 8) | UInt32(bytes[3])
        return value
    }
}
