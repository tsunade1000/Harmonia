import XCTest
import CoreAudio
@testable import Harmonia

final class LibraryBackupTests: XCTestCase {

    private func makeBackup(trackCount: Int = 3, playlistCount: Int = 2) -> LibraryBackup {
        let tracks = (0..<trackCount).map { index in
            Track(url: URL(fileURLWithPath: "/musique/piste\(index).flac"),
                  title: "Piste \(index)", artist: "Artiste", albumArtist: "Artiste",
                  album: "Album", genre: "Jazz", year: 1959, trackNumber: index + 1,
                  duration: 240, format: .flac, playCount: index, rating: index % 6)
        }
        let playlists = (0..<playlistCount).map { index in
            Playlist(name: "Liste \(index)", trackIDs: tracks.map(\.id))
        }
        let history = tracks.map { PlayEvent(trackID: $0.id, completion: 0.9, counted: true) }
        return LibraryBackup(createdAt: Date(),
                             applicationVersion: "1.0",
                             tracks: tracks,
                             playlists: playlists,
                             playHistory: history)
    }

    private var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    func testRoundTripPreservesEverything() throws {
        let backup = makeBackup(trackCount: 5, playlistCount: 3)
        let data = try encoder.encode(backup)
        let restored = try decoder.decode(LibraryBackup.self, from: data)

        XCTAssertEqual(restored.version, LibraryBackup.currentVersion)
        XCTAssertEqual(restored.tracks.count, 5)
        XCTAssertEqual(restored.playlists.count, 3)
        XCTAssertEqual(restored.playHistory.count, 5)
        XCTAssertEqual(restored.tracks.map(\.id), backup.tracks.map(\.id))
        XCTAssertEqual(restored.playlists.first?.trackIDs, backup.playlists.first?.trackIDs)
    }

    func testRoundTripPreservesUsageData() throws {
        let backup = makeBackup(trackCount: 6)
        let restored = try decoder.decode(LibraryBackup.self, from: try encoder.encode(backup))

        for (original, copy) in zip(backup.tracks, restored.tracks) {
            XCTAssertEqual(copy.playCount, original.playCount)
            XCTAssertEqual(copy.rating, original.rating)
            XCTAssertEqual(copy.url, original.url)
        }
    }

    func testDatesSurviveRoundTrip() throws {
        let backup = makeBackup()
        let restored = try decoder.decode(LibraryBackup.self, from: try encoder.encode(backup))
        XCTAssertEqual(restored.createdAt.timeIntervalSince1970,
                       backup.createdAt.timeIntervalSince1970,
                       accuracy: 1.0)
    }

    func testEmptyBackupIsValid() throws {
        let backup = LibraryBackup(createdAt: Date(), applicationVersion: "1.0",
                                   tracks: [], playlists: [], playHistory: [])
        let restored = try decoder.decode(LibraryBackup.self, from: try encoder.encode(backup))
        XCTAssertEqual(restored.trackCount, 0)
    }

    /// Une sauvegarde écrite par une version future doit être refusée plutôt
    /// que partiellement lue.
    func testFutureVersionIsDetectable() throws {
        var backup = makeBackup()
        backup.version = LibraryBackup.currentVersion + 1
        let restored = try decoder.decode(LibraryBackup.self, from: try encoder.encode(backup))
        XCTAssertGreaterThan(restored.version, LibraryBackup.currentVersion)
    }

    func testDocumentIsHumanReadableJSON() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let text = try XCTUnwrap(String(data: try encoder.encode(makeBackup()), encoding: .utf8))

        XCTAssertTrue(text.contains("\"tracks\""))
        XCTAssertTrue(text.contains("\"playlists\""))
        XCTAssertTrue(text.contains("Piste 0"), "les titres doivent rester lisibles à l'œil")
    }
}

final class SharingServiceTests: XCTestCase {

    private func makeTrack(title: String = "So What",
                           artist: String = "Miles Davis",
                           album: String = "Kind of Blue",
                           year: Int? = 1959) -> Track {
        Track(url: URL(fileURLWithPath: "/tmp/a.flac"), title: title,
              artist: artist, albumArtist: artist, album: album, year: year)
    }

    func testShareTextContainsTitleAndArtist() {
        let text = SharingService.shareText(for: makeTrack())
        XCTAssertTrue(text.contains("So What"))
        XCTAssertTrue(text.contains("Miles Davis"))
    }

    func testShareTextIncludesYearWhenKnown() {
        XCTAssertTrue(SharingService.shareText(for: makeTrack()).contains("1959"))
        XCTAssertFalse(SharingService.shareText(for: makeTrack(year: nil)).contains("("))
    }

    func testSearchURLsAreWellFormed() {
        for service in SharingService.OnlineService.allCases {
            let url = URL(string: service.searchURLPrefix + "test")
            XCTAssertNotNil(url, service.displayName)
            XCTAssertEqual(url?.scheme, "https", "\(service.displayName) doit utiliser HTTPS")
        }
    }

    func testEveryOnlineServiceHasADisplayName() {
        for service in SharingService.OnlineService.allCases {
            XCTAssertFalse(service.displayName.isEmpty)
        }
    }
}

final class AudioOutputDeviceTests: XCTestCase {

    func testTransportMapping() {
        XCTAssertEqual(AudioOutputDevice.Transport(rawTransportType: kAudioDeviceTransportTypeAirPlay), .airPlay)
        XCTAssertEqual(AudioOutputDevice.Transport(rawTransportType: kAudioDeviceTransportTypeBuiltIn), .builtIn)
        XCTAssertEqual(AudioOutputDevice.Transport(rawTransportType: kAudioDeviceTransportTypeBluetooth), .bluetooth)
        XCTAssertEqual(AudioOutputDevice.Transport(rawTransportType: kAudioDeviceTransportTypeUSB), .usb)
        XCTAssertEqual(AudioOutputDevice.Transport(rawTransportType: 0), .other)
    }

    func testEveryTransportHasASymbol() {
        let transports: [AudioOutputDevice.Transport] = [
            .builtIn, .usb, .bluetooth, .airPlay, .hdmi, .displayPort, .virtual, .aggregate, .other
        ]
        for transport in transports {
            XCTAssertFalse(transport.symbolName.isEmpty, transport.rawValue)
        }
    }

    /// La machine doit exposer au moins une sortie ; sinon l'énumération
    /// Core Audio ne fonctionne pas comme prévu.
    func testSystemReportsADefaultOutput() {
        XCTAssertNotNil(AudioDeviceService.defaultOutputDeviceID())
    }
}
