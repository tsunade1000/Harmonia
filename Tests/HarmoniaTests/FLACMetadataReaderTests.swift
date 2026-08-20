import XCTest
@testable import Harmonia

/// Vérifie l'analyseur FLAC sur des fichiers synthétiques : c'est du décodage
/// binaire au bit près, le domaine où une régression passe le plus facilement
/// inaperçue.
final class FLACMetadataReaderTests: XCTestCase {

    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("HarmoniaFLACTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryDirectory)
    }

    // MARK: Fabrique de fichiers

    /// Construit un bloc STREAMINFO conforme à la spécification.
    ///
    /// Les champs sont empaquetés au bit près :
    /// `fréquence(20) | canaux-1(3) | bits-1(5) | échantillons(36)`.
    private func makeStreamInfo(sampleRate: Int, channels: Int,
                                bitsPerSample: Int, totalSamples: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: 34)
        // Octets 0…9 : tailles de blocs et de trames — non lus par Harmonia.
        bytes[10] = UInt8((sampleRate >> 12) & 0xFF)
        bytes[11] = UInt8((sampleRate >> 4) & 0xFF)
        bytes[12] = UInt8(((sampleRate & 0x0F) << 4)
                          | ((channels - 1) << 1)
                          | (((bitsPerSample - 1) >> 4) & 0x01))
        bytes[13] = UInt8(((((bitsPerSample - 1) & 0x0F) << 4)
                           | ((totalSamples >> 32) & 0x0F)) & 0xFF)
        bytes[14] = UInt8((totalSamples >> 24) & 0xFF)
        bytes[15] = UInt8((totalSamples >> 16) & 0xFF)
        bytes[16] = UInt8((totalSamples >> 8) & 0xFF)
        bytes[17] = UInt8(totalSamples & 0xFF)
        return Data(bytes)
    }

    private func makeVorbisComment(_ comments: [String]) -> Data {
        var data = Data()
        let vendor = Data("Harmonia test".utf8)
        data.append(littleEndian: UInt32(vendor.count))
        data.append(vendor)
        data.append(littleEndian: UInt32(comments.count))
        for comment in comments {
            let encoded = Data(comment.utf8)
            data.append(littleEndian: UInt32(encoded.count))
            data.append(encoded)
        }
        return data
    }

    private func makePicture(imageData: Data, type: UInt32 = 3) -> Data {
        var data = Data()
        data.append(bigEndian: type)
        let mime = Data("image/jpeg".utf8)
        data.append(bigEndian: UInt32(mime.count))
        data.append(mime)
        data.append(bigEndian: UInt32(0))              // description vide
        data.append(bigEndian: UInt32(600))            // largeur
        data.append(bigEndian: UInt32(600))            // hauteur
        data.append(bigEndian: UInt32(24))             // profondeur
        data.append(bigEndian: UInt32(0))              // couleurs indexées
        data.append(bigEndian: UInt32(imageData.count))
        data.append(imageData)
        return data
    }

    private func block(type: UInt8, payload: Data, isLast: Bool) -> Data {
        var data = Data()
        data.append(isLast ? (type | 0x80) : type)
        let length = payload.count
        data.append(UInt8((length >> 16) & 0xFF))
        data.append(UInt8((length >> 8) & 0xFF))
        data.append(UInt8(length & 0xFF))
        data.append(payload)
        return data
    }

    private func writeFLAC(blocks: [Data], audioBytes: Int = 4_096) throws -> URL {
        var data = Data("fLaC".utf8)
        for block in blocks { data.append(block) }
        data.append(Data(repeating: 0xAA, count: audioBytes))
        let url = temporaryDirectory.appendingPathComponent("\(UUID().uuidString).flac")
        try data.write(to: url)
        return url
    }

    // MARK: Tests

    func testReadsStreamInfo() throws {
        let url = try writeFLAC(blocks: [
            block(type: 0,
                  payload: makeStreamInfo(sampleRate: 44_100, channels: 2,
                                          bitsPerSample: 16, totalSamples: 441_000),
                  isLast: true)
        ])

        let metadata = try XCTUnwrap(FLACMetadataReader.read(url: url))
        XCTAssertEqual(metadata.sampleRate, 44_100)
        XCTAssertEqual(metadata.channelCount, 2)
        XCTAssertEqual(metadata.duration, 10.0, accuracy: 0.001)
    }

    func testReadsHighResolutionStreamInfo() throws {
        let url = try writeFLAC(blocks: [
            block(type: 0,
                  payload: makeStreamInfo(sampleRate: 192_000, channels: 6,
                                          bitsPerSample: 24, totalSamples: 192_000 * 3),
                  isLast: true)
        ])

        let metadata = try XCTUnwrap(FLACMetadataReader.read(url: url))
        XCTAssertEqual(metadata.sampleRate, 192_000)
        XCTAssertEqual(metadata.channelCount, 6)
        XCTAssertEqual(metadata.duration, 3.0, accuracy: 0.001)
    }

    func testReadsVorbisComments() throws {
        let url = try writeFLAC(blocks: [
            block(type: 0,
                  payload: makeStreamInfo(sampleRate: 44_100, channels: 2,
                                          bitsPerSample: 16, totalSamples: 441_000),
                  isLast: false),
            block(type: 4, payload: makeVorbisComment([
                "TITLE=Nocturne op. 9 no 2",
                "ARTIST=Frédéric Chopin",
                "ALBUMARTIST=Frédéric Chopin",
                "ALBUM=Nocturnes",
                "GENRE=Classique",
                "DATE=1832",
                "TRACKNUMBER=2/21",
                "DISCNUMBER=1/2",
                "COMPILATION=0",
                "REPLAYGAIN_TRACK_GAIN=-6.42 dB",
                "REPLAYGAIN_TRACK_PEAK=0.98"
            ]), isLast: true)
        ])

        let metadata = try XCTUnwrap(FLACMetadataReader.read(url: url))
        XCTAssertEqual(metadata.title, "Nocturne op. 9 no 2")
        XCTAssertEqual(metadata.artist, "Frédéric Chopin")
        XCTAssertEqual(metadata.album, "Nocturnes")
        XCTAssertEqual(metadata.genre, "Classique")
        XCTAssertEqual(metadata.year, 1832)
        XCTAssertEqual(metadata.trackNumber, 2)
        XCTAssertEqual(metadata.trackTotal, 21)
        XCTAssertEqual(metadata.discNumber, 1)
        XCTAssertEqual(metadata.discTotal, 2)
        XCTAssertFalse(metadata.isCompilation)
        XCTAssertEqual(metadata.replayGain!, -6.42, accuracy: 0.001)
        XCTAssertEqual(metadata.replayGainPeak!, 0.98, accuracy: 0.001)
    }

    func testMergesRepeatedFields() throws {
        let url = try writeFLAC(blocks: [
            block(type: 0, payload: makeStreamInfo(sampleRate: 44_100, channels: 2,
                                                   bitsPerSample: 16, totalSamples: 44_100), isLast: false),
            block(type: 4, payload: makeVorbisComment([
                "ARTIST=Simon", "ARTIST=Garfunkel"
            ]), isLast: true)
        ])

        let metadata = try XCTUnwrap(FLACMetadataReader.read(url: url))
        XCTAssertEqual(metadata.artist, "Simon / Garfunkel",
                       "les champs multivalués doivent être concaténés, pas écrasés")
    }

    func testReadsEmbeddedPicture() throws {
        let fakeJPEG = Data([0xFF, 0xD8, 0xFF] + Array(repeating: UInt8(0x11), count: 512))
        let url = try writeFLAC(blocks: [
            block(type: 0, payload: makeStreamInfo(sampleRate: 44_100, channels: 2,
                                                   bitsPerSample: 16, totalSamples: 44_100), isLast: false),
            block(type: 6, payload: makePicture(imageData: fakeJPEG), isLast: true)
        ])

        let metadata = try XCTUnwrap(FLACMetadataReader.read(url: url))
        XCTAssertEqual(metadata.artworkData, fakeJPEG)
    }

    /// Une pochette « face avant » (type 3) doit primer sur une vignette
    /// rencontrée plus tôt dans le fichier.
    func testFrontCoverWinsOverOtherPictureTypes() throws {
        let thumbnail = Data([0xFF, 0xD8, 0xFF] + Array(repeating: UInt8(0x01), count: 64))
        let front = Data([0xFF, 0xD8, 0xFF] + Array(repeating: UInt8(0x02), count: 128))
        let url = try writeFLAC(blocks: [
            block(type: 0, payload: makeStreamInfo(sampleRate: 44_100, channels: 2,
                                                   bitsPerSample: 16, totalSamples: 44_100), isLast: false),
            block(type: 6, payload: makePicture(imageData: thumbnail, type: 1), isLast: false),
            block(type: 6, payload: makePicture(imageData: front, type: 3), isLast: true)
        ])

        let metadata = try XCTUnwrap(FLACMetadataReader.read(url: url))
        XCTAssertEqual(metadata.artworkData, front)
    }

    func testSkipsUnknownAndPaddingBlocks() throws {
        let url = try writeFLAC(blocks: [
            block(type: 0, payload: makeStreamInfo(sampleRate: 48_000, channels: 2,
                                                   bitsPerSample: 24, totalSamples: 96_000), isLast: false),
            block(type: 1, payload: Data(repeating: 0, count: 2_048), isLast: false),   // PADDING
            block(type: 3, payload: Data(repeating: 0x7F, count: 180), isLast: false),  // SEEKTABLE
            block(type: 4, payload: makeVorbisComment(["TITLE=Après le silence"]), isLast: true)
        ])

        let metadata = try XCTUnwrap(FLACMetadataReader.read(url: url))
        XCTAssertEqual(metadata.title, "Après le silence")
        XCTAssertEqual(metadata.sampleRate, 48_000)
    }

    func testEstimatesBitRateFromFileSize() throws {
        let url = try writeFLAC(blocks: [
            block(type: 0, payload: makeStreamInfo(sampleRate: 44_100, channels: 2,
                                                   bitsPerSample: 16, totalSamples: 441_000),
                  isLast: true)
        ], audioBytes: 1_000_000)

        let metadata = try XCTUnwrap(FLACMetadataReader.read(url: url))
        let expected = Int(Double(1_000_000) * 8 / 10.0)
        XCTAssertEqual(metadata.bitRate!, expected, accuracy: expected / 20)
    }

    func testRejectsNonFLACFile() throws {
        let url = temporaryDirectory.appendingPathComponent("fake.flac")
        try Data("ID3\u{4}\u{0}".utf8).write(to: url)
        try XCTAssertNil(FLACMetadataReader.read(url: url))
    }

    func testThrowsOnMissingFile() {
        let url = temporaryDirectory.appendingPathComponent("absent.flac")
        try XCTAssertThrowsError(FLACMetadataReader.read(url: url))
    }

    func testTruncatedFileDoesNotCrash() throws {
        var data = Data("fLaC".utf8)
        data.append(0x00)
        data.append(contentsOf: [0x00, 0x00, 0x22])   // annonce 34 octets absents
        let url = temporaryDirectory.appendingPathComponent("truncated.flac")
        try data.write(to: url)

        try XCTAssertNoThrow(FLACMetadataReader.read(url: url))
    }
}

private extension Data {
    mutating func append(littleEndian value: UInt32) {
        append(contentsOf: [UInt8(value & 0xFF),
                            UInt8((value >> 8) & 0xFF),
                            UInt8((value >> 16) & 0xFF),
                            UInt8((value >> 24) & 0xFF)])
    }

    mutating func append(bigEndian value: UInt32) {
        append(contentsOf: [UInt8((value >> 24) & 0xFF),
                            UInt8((value >> 16) & 0xFF),
                            UInt8((value >> 8) & 0xFF),
                            UInt8(value & 0xFF)])
    }
}
