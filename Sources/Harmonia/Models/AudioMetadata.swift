import Foundation
import AppKit

/// Résultat brut de la lecture des tags d'un fichier.
///
/// Volontairement séparé de `Track` : la lecture est faite hors du thread
/// principal et ne connaît rien de l'identité en base ni de l'historique
/// d'écoute. `LibraryService` fusionne ensuite ce DTO avec la piste existante.
struct AudioMetadata: Sendable {
    var title: String?
    var artist: String?
    var albumArtist: String?
    var album: String?
    var composer: String?
    var genre: String?
    var year: Int?
    var trackNumber: Int?
    var trackTotal: Int?
    var discNumber: Int?
    var discTotal: Int?
    var comment: String?
    var lyrics: String?
    var isCompilation: Bool = false

    var duration: TimeInterval = 0
    var sampleRate: Double = 44_100
    var channelCount: Int = 2
    var bitRate: Int?

    var replayGain: Float?
    var replayGainPeak: Float?

    /// Données brutes de la pochette intégrée (JPEG/PNG), si présente.
    var artworkData: Data?

    /// Paroles synchronisées extraites d'un tag `SYLT`/`USLT` au format LRC.
    var synchronizedLyrics: [LyricLine]?

    var hasUsefulTags: Bool {
        title?.isEmpty == false || artist?.isEmpty == false || album?.isEmpty == false
    }

    /// Applique les tags lus à une piste existante en conservant les données
    /// d'usage (notes, compteurs) et les modifications manuelles.
    func merged(into track: Track, artworkKey: String?) -> Track {
        var updated = track
        if let title, !title.isEmpty { updated.title = title }
        if let artist, !artist.isEmpty { updated.artist = artist }
        if let albumArtist, !albumArtist.isEmpty { updated.albumArtist = albumArtist }
        else if updated.albumArtist.isEmpty { updated.albumArtist = updated.artist }
        if let album, !album.isEmpty { updated.album = album }
        if let composer { updated.composer = composer }
        if let genre { updated.genre = genre }
        if let year { updated.year = year }
        if let trackNumber { updated.trackNumber = trackNumber }
        if let trackTotal { updated.trackTotal = trackTotal }
        if let discNumber { updated.discNumber = discNumber }
        if let discTotal { updated.discTotal = discTotal }
        if let comment { updated.comment = comment }
        if let lyrics, !lyrics.isEmpty { updated.lyrics = lyrics }
        updated.isCompilation = isCompilation || updated.isCompilation
        if duration > 0 { updated.duration = duration }
        if sampleRate > 0 { updated.sampleRate = sampleRate }
        if channelCount > 0 { updated.channelCount = channelCount }
        if let bitRate { updated.bitRate = bitRate }
        updated.replayGain = replayGain ?? updated.replayGain
        updated.replayGainPeak = replayGainPeak ?? updated.replayGainPeak
        updated.hasEmbeddedArtwork = artworkData != nil
        if let artworkKey { updated.artworkKey = artworkKey }
        return updated
    }
}

/// Une ligne de paroles, éventuellement horodatée.
struct LyricLine: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    /// Instant de déclenchement en secondes ; `nil` pour des paroles non synchronisées.
    let time: TimeInterval?
    let text: String

    init(id: UUID = UUID(), time: TimeInterval?, text: String) {
        self.id = id
        self.time = time
        self.text = text
    }
}

/// Paroles d'une piste, synchronisées ou non.
struct Lyrics: Hashable, Sendable {
    var lines: [LyricLine]
    var isSynchronized: Bool
    /// Origine, affichée discrètement sous les paroles.
    var source: Source

    enum Source: String, Sendable {
        case embedded, sidecarFile, manual, none

        var localizedName: String { "lyrics.source.\(rawValue)".localized }
    }

    static let empty = Lyrics(lines: [], isSynchronized: false, source: .none)

    var isEmpty: Bool { lines.isEmpty }

    var plainText: String {
        lines.map(\.text).joined(separator: "\n")
    }

    /// Index de la ligne active à `time`, pour le surlignage karaoké.
    ///
    /// Recherche dichotomique : appelée à chaque rafraîchissement de la vue,
    /// une recherche linéaire deviendrait coûteuse sur de longs textes.
    func activeIndex(at time: TimeInterval) -> Int? {
        guard isSynchronized, !lines.isEmpty else { return nil }
        var low = 0
        var high = lines.count - 1
        var result: Int?
        while low <= high {
            let mid = (low + high) / 2
            guard let lineTime = lines[mid].time else { low = mid + 1; continue }
            if lineTime <= time {
                result = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return result
    }

    /// Analyse un fichier `.lrc` (ou un tag texte au même format).
    ///
    /// Gère les horodatages multiples sur une même ligne (`[00:12.00][01:30.00]Refrain`)
    /// et ignore les métadonnées `[ar:]`, `[ti:]`, `[offset:]` — sauf `offset`,
    /// appliqué globalement comme le veut la spécification.
    static func parseLRC(_ raw: String, source: Source = .sidecarFile) -> Lyrics {
        var parsed: [(TimeInterval, String)] = []
        var plain: [String] = []
        var offset: TimeInterval = 0

        let metadataTags = ["ar", "ti", "al", "by", "re", "ve", "length"]

        for rawLine in raw.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }

            if let range = line.range(of: #"^\[offset:\s*([+-]?\d+)\]"#, options: .regularExpression) {
                let digits = line[range].filter { $0.isNumber || $0 == "-" || $0 == "+" }
                offset = (Double(digits) ?? 0) / 1000.0
                continue
            }
            if metadataTags.contains(where: { line.hasPrefix("[\($0):") }) { continue }

            var timestamps: [TimeInterval] = []
            var remainder = Substring(line)
            while remainder.hasPrefix("["),
                  let close = remainder.firstIndex(of: "]") {
                let token = String(remainder[remainder.index(after: remainder.startIndex)..<close])
                guard let time = TimeUtilities.parseLRCTimestamp(token) else { break }
                timestamps.append(time)
                remainder = remainder[remainder.index(after: close)...]
            }

            let text = remainder.trimmingCharacters(in: .whitespaces)
            if timestamps.isEmpty {
                plain.append(line)
            } else {
                for time in timestamps { parsed.append((time - offset, text)) }
            }
        }

        if !parsed.isEmpty {
            let lines = parsed.sorted { $0.0 < $1.0 }.map { LyricLine(time: $0.0, text: $0.1) }
            return Lyrics(lines: lines, isSynchronized: true, source: source)
        }
        guard !plain.isEmpty else { return .empty }
        return Lyrics(lines: plain.map { LyricLine(time: nil, text: $0) },
                      isSynchronized: false, source: source)
    }
}
