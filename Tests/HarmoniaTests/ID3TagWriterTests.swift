import XCTest
@testable import Harmonia

/// L'écriture ID3 reconstruit l'en-tête d'un fichier audio : une erreur y est
/// destructrice. Ces tests vérifient le format produit **et** l'intégrité des
/// données audio qui suivent le tag.
final class ID3TagWriterTests: XCTestCase {

    private var temporaryDirectory: URL!
    /// Charge utile jouant le rôle des trames MPEG : elle doit ressortir intacte.
    private let audioPayload = Data((0..<4_096).map { UInt8($0 % 251) })

    override func setUpWithError() throws {
        temporaryDirectory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("HarmoniaID3Tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryDirectory)
    }

    // MARK: Fabrique

    private func syncsafe(_ value: Int) -> [UInt8] {
        [UInt8((value >> 21) & 0x7F), UInt8((value >> 14) & 0x7F),
         UInt8((value >> 7) & 0x7F), UInt8(value & 0x7F)]
    }

    /// Trame texte ID3v2.4 (taille syncsafe).
    private func textFrame(_ identifier: String, _ text: String) -> Data {
        var payload = Data([0x03])
        payload.append(contentsOf: Array(text.utf8))
        var frame = Data(identifier.utf8)
        frame.append(contentsOf: syncsafe(payload.count))
        frame.append(contentsOf: [0x00, 0x00])
        frame.append(payload)
        return frame
    }

    /// Trame texte ID3v2.3 (taille sur 32 bits, non syncsafe).
    private func legacyTextFrame(_ identifier: String, _ text: String) -> Data {
        var payload = Data([0x00])
        payload.append(contentsOf: Array(text.unicodeScalars.map { UInt8($0.value & 0xFF) }))
        let size = payload.count
        var frame = Data(identifier.utf8)
        frame.append(contentsOf: [UInt8((size >> 24) & 0xFF), UInt8((size >> 16) & 0xFF),
                                  UInt8((size >> 8) & 0xFF), UInt8(size & 0xFF)])
        frame.append(contentsOf: [0x00, 0x00])
        frame.append(payload)
        return frame
    }

    private func writeMP3(tagFrames: Data?, majorVersion: UInt8 = 4, flags: UInt8 = 0) throws -> URL {
        var data = Data()
        if let tagFrames {
            data.append(contentsOf: Array("ID3".utf8))
            data.append(contentsOf: [majorVersion, 0x00])
            data.append(flags)
            data.append(contentsOf: syncsafe(tagFrames.count))
            data.append(tagFrames)
        }
        data.append(audioPayload)
        let url = temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp3")
        try data.write(to: url)
        return url
    }

    private func makeTrack(url: URL, title: String = "Titre", artist: String = "Artiste") -> Track {
        Track(url: url, title: title, artist: artist, albumArtist: artist,
              album: "Album", genre: "Rock", year: 1999, trackNumber: 3, trackTotal: 12,
              duration: 180, format: .mp3)
    }

    /// Relit les trames d'un fichier écrit.
    private func readFrames(at url: URL) throws -> [String: Data] {
        let data = try Data(contentsOf: url)
        let header = try ID3TagWriter.parseHeader(in: data)
        let frames = ID3TagWriter.parseFrames(in: data, header: header)
        return Dictionary(frames.map { ($0.identifier, $0.payload) },
                          uniquingKeysWith: { first, _ in first })
    }

    private func text(of payload: Data) -> String {
        // Le premier octet indique l'encodage ; le reste est le texte.
        String(data: payload.dropFirst(), encoding: .utf8) ?? ""
    }

    // MARK: Entiers syncsafe

    func testSyncsafeRoundTripThroughHeader() throws {
        for size in [0, 1, 127, 128, 1_000, 65_535, 1_000_000] {
            var data = Data("ID3".utf8)
            data.append(contentsOf: [0x04, 0x00, 0x00])
            data.append(contentsOf: syncsafe(size))
            data.append(Data(repeating: 0, count: max(0, min(size, 16))))

            let header = try ID3TagWriter.parseHeader(in: data)
            XCTAssertEqual(header.tagSize, size, "taille \(size)")
        }
    }

    func testHeaderAbsentWhenNoTag() throws {
        let url = try writeMP3(tagFrames: nil)
        let header = try ID3TagWriter.parseHeader(in: try Data(contentsOf: url))
        XCTAssertEqual(header.tagSize, 0)
        XCTAssertEqual(header.totalSize, 0)
    }

    func testFooterIsCountedInTotalSize() throws {
        var data = Data("ID3".utf8)
        data.append(contentsOf: [0x04, 0x00, 0x10])   // drapeau « pied de tag »
        data.append(contentsOf: syncsafe(100))
        data.append(Data(repeating: 0, count: 120))

        let header = try ID3TagWriter.parseHeader(in: data)
        XCTAssertEqual(header.totalSize, 10 + 100 + 10)
    }

    // MARK: Écriture

    func testWritesTagOnFileWithoutExistingTag() throws {
        let url = try writeMP3(tagFrames: nil)
        var edit = TagEdit()
        edit.title = "Nouveau titre"
        edit.artist = "Nouvel artiste"

        try ID3TagWriter.write(edit, to: url, existing: makeTrack(url: url))

        let frames = try readFrames(at: url)
        try XCTAssertEqual(text(of: XCTUnwrap(frames["TIT2"])), "Nouveau titre")
        try XCTAssertEqual(text(of: XCTUnwrap(frames["TPE1"])), "Nouvel artiste")
    }

    func testAudioDataIsPreservedByteForByte() throws {
        let url = try writeMP3(tagFrames: textFrame("TIT2", "Ancien"))
        var edit = TagEdit()
        edit.title = "Nouveau"

        try ID3TagWriter.write(edit, to: url, existing: makeTrack(url: url))

        let data = try Data(contentsOf: url)
        let header = try ID3TagWriter.parseHeader(in: data)
        let audio = data.dropFirst(header.totalSize)
        XCTAssertEqual(Data(audio), audioPayload,
                       "les trames audio ne doivent jamais être modifiées")
    }

    func testReplacesManagedFrameInsteadOfDuplicating() throws {
        let url = try writeMP3(tagFrames: textFrame("TIT2", "Ancien titre"))
        var edit = TagEdit()
        edit.title = "Titre corrigé"

        try ID3TagWriter.write(edit, to: url, existing: makeTrack(url: url))

        let data = try Data(contentsOf: url)
        let header = try ID3TagWriter.parseHeader(in: data)
        let titles = ID3TagWriter.parseFrames(in: data, header: header).filter { $0.identifier == "TIT2" }
        XCTAssertEqual(titles.count, 1, "une seule trame TIT2 doit subsister")
        XCTAssertEqual(text(of: titles[0].payload), "Titre corrigé")
    }

    /// Les trames que Harmonia ne gère pas (compteur de lecture, champs
    /// personnalisés…) doivent survivre à une réécriture.
    func testPreservesUnmanagedFrames() throws {
        var tag = textFrame("TIT2", "Titre")
        tag.append(textFrame("TXXX", "MonChampPersonnalisé"))
        tag.append(textFrame("TENC", "Encodeur maison"))
        let url = try writeMP3(tagFrames: tag)

        var edit = TagEdit()
        edit.title = "Autre titre"
        try ID3TagWriter.write(edit, to: url, existing: makeTrack(url: url))

        let frames = try readFrames(at: url)
        try XCTAssertEqual(text(of: XCTUnwrap(frames["TXXX"])), "MonChampPersonnalisé")
        try XCTAssertEqual(text(of: XCTUnwrap(frames["TENC"])), "Encodeur maison")
        try XCTAssertEqual(text(of: XCTUnwrap(frames["TIT2"])), "Autre titre")
    }

    func testWritesTrackAndDiscPairs() throws {
        let url = try writeMP3(tagFrames: nil)
        var edit = TagEdit()
        edit.trackNumber = 4
        edit.trackTotal = 15
        edit.discNumber = 2
        edit.discTotal = 3

        try ID3TagWriter.write(edit, to: url, existing: makeTrack(url: url))

        let frames = try readFrames(at: url)
        try XCTAssertEqual(text(of: XCTUnwrap(frames["TRCK"])), "4/15")
        try XCTAssertEqual(text(of: XCTUnwrap(frames["TPOS"])), "2/3")
    }

    func testWritesUnicodeCorrectly() throws {
        let url = try writeMP3(tagFrames: nil)
        var edit = TagEdit()
        edit.title = "Été — 夏 — Καλοκαίρι"
        edit.artist = "Björk"

        try ID3TagWriter.write(edit, to: url, existing: makeTrack(url: url))

        let frames = try readFrames(at: url)
        try XCTAssertEqual(text(of: XCTUnwrap(frames["TIT2"])), "Été — 夏 — Καλοκαίρι")
        try XCTAssertEqual(text(of: XCTUnwrap(frames["TPE1"])), "Björk")
    }

    func testWritesCommentAndLyricsFrames() throws {
        let url = try writeMP3(tagFrames: nil)
        var edit = TagEdit()
        edit.comment = "Enregistré en public"
        edit.lyrics = "[00:10.00]Première ligne"

        try ID3TagWriter.write(edit, to: url, existing: makeTrack(url: url))

        let frames = try readFrames(at: url)
        let comment = try XCTUnwrap(frames["COMM"])
        // encodage(1) + langue(3) + descripteur nul(1) = 5 octets d'en-tête
        XCTAssertEqual(String(data: comment.dropFirst(5), encoding: .utf8), "Enregistré en public")

        let lyrics = try XCTUnwrap(frames["USLT"])
        XCTAssertEqual(String(data: lyrics.dropFirst(5), encoding: .utf8), "[00:10.00]Première ligne")
    }

    func testWritesArtworkFrame() throws {
        let url = try writeMP3(tagFrames: nil)
        let png = Data([0x89, 0x50, 0x4E, 0x47] + Array(repeating: UInt8(0x33), count: 256))
        var edit = TagEdit()
        edit.artworkData = png

        try ID3TagWriter.write(edit, to: url, existing: makeTrack(url: url))

        let frames = try readFrames(at: url)
        let apic = try XCTUnwrap(frames["APIC"])
        XCTAssertTrue(apic.suffix(png.count) == png)
        XCTAssertTrue(String(data: apic.dropFirst().prefix(9), encoding: .utf8) == "image/png",
                      "le type MIME doit être déduit du nombre magique")
    }

    func testRemoveArtworkOmitsFrame() throws {
        let url = try writeMP3(tagFrames: nil)
        var edit = TagEdit()
        edit.artworkData = Data([0xFF, 0xD8, 0xFF] + Array(repeating: UInt8(0), count: 32))
        edit.removeArtwork = true

        try ID3TagWriter.write(edit, to: url, existing: makeTrack(url: url))
        try XCTAssertNil(readFrames(at: url)["APIC"])
    }

    // MARK: Compatibilité ID3v2.3

    /// En 2.3 les tailles de trame ne sont pas syncsafe : une lecture naïve
    /// décalerait tout le tag.
    func testReadsLegacyVersion23Frames() throws {
        var tag = legacyTextFrame("TIT2", "Titre 2.3")
        tag.append(legacyTextFrame("TENC", "Ancien encodeur"))
        let url = try writeMP3(tagFrames: tag, majorVersion: 3)

        let data = try Data(contentsOf: url)
        let header = try ID3TagWriter.parseHeader(in: data)
        XCTAssertEqual(header.majorVersion, 3)

        let frames = ID3TagWriter.parseFrames(in: data, header: header)
        XCTAssertEqual(frames.count, 2)
        XCTAssertEqual(frames.map(\.identifier), ["TIT2", "TENC"])
    }

    func testUpgradesLegacyTagToVersion24() throws {
        var tag = legacyTextFrame("TIT2", "Ancien")
        tag.append(legacyTextFrame("TENC", "A conserver"))
        let url = try writeMP3(tagFrames: tag, majorVersion: 3)

        var edit = TagEdit()
        edit.title = "Modernisé"
        try ID3TagWriter.write(edit, to: url, existing: makeTrack(url: url))

        let data = try Data(contentsOf: url)
        let header = try ID3TagWriter.parseHeader(in: data)
        XCTAssertEqual(header.majorVersion, 4, "la réécriture produit toujours du 2.4")

        let frames = try readFrames(at: url)
        try XCTAssertEqual(text(of: XCTUnwrap(frames["TIT2"])), "Modernisé")
        XCTAssertNotNil(frames["TENC"], "les trames héritées non gérées sont conservées")
    }

    func testRefusesUnsynchronisedTag() throws {
        let url = try writeMP3(tagFrames: textFrame("TIT2", "Titre"), flags: 0x80)
        var edit = TagEdit()
        edit.title = "Nouveau"

        try XCTAssertThrowsError(ID3TagWriter.write(edit, to: url, existing: makeTrack(url: url))) { error in
            guard case HarmoniaError.metadataWriteFailed = error else {
                return XCTFail("une erreur explicite était attendue, reçu \(error)")
            }
        }
    }

    func testRepeatedWritesRemainStable() throws {
        let url = try writeMP3(tagFrames: nil)
        for index in 1...5 {
            var edit = TagEdit()
            edit.title = "Passe \(index)"
            try ID3TagWriter.write(edit, to: url, existing: makeTrack(url: url))
        }

        let frames = try readFrames(at: url)
        try XCTAssertEqual(text(of: XCTUnwrap(frames["TIT2"])), "Passe 5")

        let data = try Data(contentsOf: url)
        let header = try ID3TagWriter.parseHeader(in: data)
        XCTAssertEqual(Data(data.dropFirst(header.totalSize)), audioPayload)
        XCTAssertLessThan(header.tagSize, 8_192, "le tag ne doit pas enfler à chaque écriture")
    }
}

final class TagEditTests: XCTestCase {

    func testAppliedOnlyChangesProvidedFields() {
        let track = Track.preview()
        var edit = TagEdit()
        edit.genre = "Nocturne"

        let updated = edit.applied(to: track)
        XCTAssertEqual(updated.genre, "Nocturne")
        XCTAssertEqual(updated.title, track.title, "les champs absents restent inchangés")
        XCTAssertEqual(updated.rating, track.rating)
    }

    func testEmptyStringClearsOptionalField() {
        var edit = TagEdit()
        edit.composer = ""
        let updated = edit.applied(to: Track.preview())
        XCTAssertNil(updated.composer)
    }

    func testInitFromTrackFillsEveryField() {
        let track = Track.preview()
        let edit = TagEdit(from: track)
        XCTAssertEqual(edit.title, track.title)
        XCTAssertEqual(edit.album, track.album)
        XCTAssertEqual(edit.year, track.year)
    }
}
