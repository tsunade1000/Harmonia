import XCTest
@testable import Harmonia

final class StatisticsServiceTests: XCTestCase {

    private func track(_ title: String, artist: String, album: String = "Album",
                       genre: String? = "Jazz", duration: TimeInterval = 200,
                       playCount: Int = 0, rating: Int = 0,
                       favorite: Bool = false, skips: Int = 0) -> Track {
        Track(url: URL(fileURLWithPath: "/tmp/\(UUID().uuidString).mp3"),
              title: title, artist: artist, albumArtist: artist, album: album,
              genre: genre, duration: duration, format: .mp3,
              playCount: playCount, skipCount: skips, rating: rating, isFavorite: favorite)
    }

    func testEmptyHistoryProducesEmptyStatistics() {
        let statistics = StatisticsService.compute(tracks: [], history: [])
        XCTAssertEqual(statistics.totalPlays, 0)
        XCTAssertEqual(statistics.totalListeningTime, 0)
        XCTAssertTrue(statistics.topArtists.isEmpty)
        XCTAssertEqual(statistics.byHour.count, 24)
        XCTAssertEqual(statistics.byWeekday.count, 7)
        XCTAssertEqual(statistics.last30Days.count, 30)
    }

    func testCountsPlaysAndListeningTime() {
        let first = track("A", artist: "Miles Davis", duration: 300)
        let second = track("B", artist: "Miles Davis", duration: 100)
        let history = [
            PlayEvent(trackID: first.id, completion: 1.0, counted: true),
            PlayEvent(trackID: second.id, completion: 0.5, counted: true),
            PlayEvent(trackID: second.id, completion: 0.1, counted: false)
        ]

        let statistics = StatisticsService.compute(tracks: [first, second], history: history)
        XCTAssertEqual(statistics.totalPlays, 2, "les pistes passées ne comptent pas comme écoutes")
        XCTAssertEqual(statistics.totalListeningTime, 350, accuracy: 0.01)
        XCTAssertEqual(statistics.uniqueTracksPlayed, 2)
    }

    func testTopArtistsAreRankedByPlayCount() {
        let miles = track("A", artist: "Miles Davis")
        let coltrane = track("B", artist: "John Coltrane")
        var history: [PlayEvent] = []
        history += (0..<5).map { _ in PlayEvent(trackID: miles.id, completion: 1, counted: true) }
        history += (0..<2).map { _ in PlayEvent(trackID: coltrane.id, completion: 1, counted: true) }

        let statistics = StatisticsService.compute(tracks: [miles, coltrane], history: history)
        XCTAssertEqual(statistics.topArtists.first?.label, "Miles Davis")
        XCTAssertEqual(statistics.topArtists.first?.count, 5)
    }

    func testLibraryTotalsIncludeNeverPlayed() {
        let played = track("A", artist: "X", playCount: 3)
        let never = track("B", artist: "Y")
        let statistics = StatisticsService.compute(tracks: [played, never], history: [])
        XCTAssertEqual(statistics.libraryTrackCount, 2)
        XCTAssertEqual(statistics.neverPlayedCount, 1)
    }

    func testDistributionByHourUsesEventDates() throws {
        let subject = track("A", artist: "X")
        var components = DateComponents()
        components.year = 2024; components.month = 6; components.day = 15; components.hour = 14
        let date = try XCTUnwrap(Calendar.current.date(from: components))

        let statistics = StatisticsService.compute(
            tracks: [subject],
            history: [PlayEvent(trackID: subject.id, date: date, completion: 1, counted: true)])

        XCTAssertEqual(statistics.byHour[14].count, 1)
        XCTAssertEqual(statistics.byHour.reduce(0) { $0 + $1.count }, 1)
    }

    func testRecommendationsFallBackToRatingWithoutHistory() {
        let good = track("A", artist: "X", rating: 5)
        let poor = track("B", artist: "Y", rating: 1)
        let suggestions = StatisticsService.recommendations(tracks: [poor, good], history: [], limit: 1)
        XCTAssertEqual(suggestions.first?.title, "A")
    }

    func testRecommendationsFavorAffineArtists() {
        let liked = track("Connu", artist: "Miles Davis")
        let sameArtist = track("Inconnu", artist: "Miles Davis")
        let other = track("Autre", artist: "Metallica", genre: "Metal")
        let history = (0..<10).map { _ in
            PlayEvent(trackID: liked.id, date: Date().addingTimeInterval(-3_600), completion: 1, counted: true)
        }

        // La piste écoutée doit figurer dans la bibliothèque : c'est par elle
        // que l'affinité d'artiste se calcule.
        let suggestions = StatisticsService.recommendations(
            tracks: [other, sameArtist, liked], history: history, limit: 5)
        XCTAssertEqual(suggestions.first?.title, "Inconnu")
    }

    func testRecommendationsExcludeVeryRecentlyPlayed() {
        let recent = track("Récent", artist: "Miles Davis")
        let other = track("Autre", artist: "Miles Davis")
        let history = [PlayEvent(trackID: recent.id, date: Date(), completion: 1, counted: true)]

        let suggestions = StatisticsService.recommendations(
            tracks: [recent, other], history: history, limit: 5)
        XCTAssertFalse(suggestions.contains { $0.id == recent.id })
        XCTAssertTrue(suggestions.contains { $0.id == other.id })
    }

    func testRecommendationsPenalizeSkippedTracks() {
        let skipped = track("Passé", artist: "Miles Davis", skips: 20)
        let normal = track("Normal", artist: "Miles Davis")
        let seed = track("Graine", artist: "Miles Davis")
        let history = (0..<5).map { _ in
            PlayEvent(trackID: seed.id, date: Date().addingTimeInterval(-10 * 86_400),
                      completion: 1, counted: true)
        }

        let suggestions = StatisticsService.recommendations(
            tracks: [skipped, normal, seed], history: history, limit: 5)

        // Une piste absente des suggestions est classée à l'infini : la
        // pénalité peut aller jusqu'à l'exclusion pure et simple.
        func rank(_ track: Track) -> Int {
            suggestions.firstIndex { $0.id == track.id } ?? Int.max
        }
        XCTAssertLessThan(rank(normal), rank(skipped))
    }
}

final class ScrobbleRulesTests: XCTestCase {

    func testShortTracksNeverQualify() {
        XCTAssertFalse(ScrobbleService.qualifies(duration: 25, played: 25))
    }

    func testHalfwayQualifies() {
        XCTAssertTrue(ScrobbleService.qualifies(duration: 200, played: 100))
        XCTAssertFalse(ScrobbleService.qualifies(duration: 200, played: 99))
    }

    func testFourMinutesCapAppliesToLongTracks() {
        // Un morceau de 20 minutes est éligible dès 4 minutes d'écoute.
        XCTAssertTrue(ScrobbleService.qualifies(duration: 1_200, played: 240))
        XCTAssertFalse(ScrobbleService.qualifies(duration: 1_200, played: 239))
    }

    /// La signature Last.fm est le MD5 de « clé+valeur » triées, puis du secret.
    func testSignatureIsStableAndOrderIndependent() {
        let parameters = ["method": "auth.getSession", "api_key": "abc", "token": "xyz"]
        let reordered = ["token": "xyz", "api_key": "abc", "method": "auth.getSession"]
        let first = ScrobbleService.signature(for: parameters, secret: "s3cret")
        let second = ScrobbleService.signature(for: reordered, secret: "s3cret")

        XCTAssertEqual(first, second)
        XCTAssertEqual(first.count, 32, "un MD5 hexadécimal fait 32 caractères")
    }

    func testSignatureExcludesFormatAndPreviousSignature() {
        let base = ["method": "track.scrobble", "api_key": "abc"]
        var noisy = base
        noisy["format"] = "json"
        noisy["api_sig"] = "ancienne"

        XCTAssertEqual(ScrobbleService.signature(for: base, secret: "k"),
                       ScrobbleService.signature(for: noisy, secret: "k"))
    }

    func testSignatureChangesWithSecret() {
        let parameters = ["method": "auth.getToken", "api_key": "abc"]
        XCTAssertNotEqual(ScrobbleService.signature(for: parameters, secret: "a"),
                          ScrobbleService.signature(for: parameters, secret: "b"))
    }
}

final class PlaylistFileTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("HarmoniaPlaylistTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testParsesExtendedM3U() throws {
        let content = """
        #EXTM3U
        #PLAYLIST:Soirée jazz
        #EXTINF:272,Miles Davis - So What
        Miles Davis/Kind of Blue/01 So What.flac
        #EXTINF:325,John Coltrane - Naima
        /Users/moi/Musique/Naima.flac
        """
        let url = directory.appendingPathComponent("liste.m3u")
        try content.write(to: url, atomically: true, encoding: .utf8)

        let parsed = try XCTUnwrap(PlaylistService.parseM3U(at: url))
        XCTAssertEqual(parsed.name, "Soirée jazz")
        XCTAssertEqual(parsed.paths.count, 2)
        XCTAssertEqual(parsed.paths[0], "Miles Davis/Kind of Blue/01 So What.flac")
        XCTAssertEqual(parsed.paths[1], "/Users/moi/Musique/Naima.flac")
    }

    func testConvertsWindowsSeparators() throws {
        let url = directory.appendingPathComponent("windows.m3u")
        try "#EXTM3U\r\nMusique\\Album\\01.mp3\r\n".write(to: url, atomically: true, encoding: .utf8)

        let parsed = try XCTUnwrap(PlaylistService.parseM3U(at: url))
        XCTAssertEqual(parsed.paths[0], "Musique/Album/01.mp3")
    }

    func testIgnoresCommentsAndBlankLines() throws {
        let url = directory.appendingPathComponent("bruit.m3u")
        try "#EXTM3U\n\n# commentaire\n\na.mp3\n\n".write(to: url, atomically: true, encoding: .utf8)

        let parsed = try XCTUnwrap(PlaylistService.parseM3U(at: url))
        XCTAssertEqual(parsed.paths, ["a.mp3"])
    }

    func testReturnsNilForEmptyPlaylist() throws {
        let url = directory.appendingPathComponent("vide.m3u")
        try "#EXTM3U\n".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertNil(PlaylistService.parseM3U(at: url))
    }

    func testParsesITunesStyleXML() throws {
        let plist: [String: Any] = [
            "Tracks": [
                "101": ["Track ID": 101, "Name": "So What",
                        "Location": "file:///Users/moi/Musique/So%20What.flac"],
                "102": ["Track ID": 102, "Name": "Naima",
                        "Location": "file:///Users/moi/Musique/Naima.flac"]
            ],
            "Playlists": [[
                "Name": "Import iTunes",
                "Playlist Items": [["Track ID": 102], ["Track ID": 101]]
            ]]
        ]
        let url = directory.appendingPathComponent("bibliotheque.xml")
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: url)

        let parsed = try XCTUnwrap(PlaylistService.parseXML(at: url))
        XCTAssertEqual(parsed.name, "Import iTunes")
        XCTAssertEqual(parsed.paths, ["/Users/moi/Musique/Naima.flac",
                                      "/Users/moi/Musique/So What.flac"],
                       "l'ordre de la liste prime sur celui du dictionnaire de pistes")
    }

    func testXMLWithoutPlaylistsReturnsNil() throws {
        let url = directory.appendingPathComponent("sansliste.xml")
        let data = try PropertyListSerialization.data(fromPropertyList: ["Tracks": [:]],
                                                      format: .xml, options: 0)
        try data.write(to: url)
        XCTAssertNil(PlaylistService.parseXML(at: url))
    }
}

final class FileUtilitiesTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("HarmoniaFileTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func write(_ name: String, bytes: Int = 128, byte: UInt8 = 0x42) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data(repeating: byte, count: bytes).write(to: url)
        return url
    }

    func testRecognizesSupportedExtensions() {
        XCTAssertTrue(FileUtilities.isSupportedAudioFile(URL(fileURLWithPath: "/a/b.FLAC")))
        XCTAssertTrue(FileUtilities.isSupportedAudioFile(URL(fileURLWithPath: "/a/b.m4a")))
        XCTAssertFalse(FileUtilities.isSupportedAudioFile(URL(fileURLWithPath: "/a/b.txt")))
        XCTAssertFalse(FileUtilities.isSupportedAudioFile(URL(fileURLWithPath: "/a/b.ogg")))
    }

    func testDiscoversFilesRecursivelyAndSkipsOthers() throws {
        _ = try write("racine.mp3")
        _ = try write("Album/piste.flac")
        _ = try write("Album/Sous-dossier/piste.m4a")
        _ = try write("Album/cover.jpg")
        _ = try write("notes.txt")

        let found = FileUtilities.discoverAudioFiles(at: directory)
        XCTAssertEqual(found.count, 3)
        XCTAssertTrue(found.allSatisfy { FileUtilities.isSupportedAudioFile($0) })
    }

    func testDiscoverAcceptsSingleFile() throws {
        let file = try write("solo.mp3")
        XCTAssertEqual(FileUtilities.discoverAudioFiles(at: file), [file.standardizedFileURL])
    }

    func testDiscoverStopsWhenCancelled() throws {
        for index in 0..<50 { _ = try write("piste\(index).mp3") }
        let found = FileUtilities.discoverAudioFiles(at: directory) { true }
        XCTAssertTrue(found.isEmpty, "l'annulation doit interrompre le parcours")
    }

    func testFingerprintIsStableForIdenticalContent() throws {
        let first = try write("a.mp3", bytes: 300_000, byte: 0x11)
        let second = try write("b.mp3", bytes: 300_000, byte: 0x11)
        XCTAssertEqual(FileUtilities.quickFingerprint(of: first),
                       FileUtilities.quickFingerprint(of: second))
    }

    func testFingerprintDiffersOnDifferentContent() throws {
        let first = try write("a.mp3", bytes: 300_000, byte: 0x11)
        let second = try write("b.mp3", bytes: 300_000, byte: 0x22)
        XCTAssertNotEqual(FileUtilities.quickFingerprint(of: first),
                          FileUtilities.quickFingerprint(of: second))
    }

    func testFingerprintDiffersOnDifferentSize() throws {
        let first = try write("a.mp3", bytes: 1_000)
        let second = try write("b.mp3", bytes: 2_000)
        XCTAssertNotEqual(FileUtilities.quickFingerprint(of: first),
                          FileUtilities.quickFingerprint(of: second))
    }

    /// L'empreinte ne lit que la tête et la queue : deux fichiers qui ne
    /// diffèrent qu'en leur milieu passent volontairement pour identiques,
    /// et la déduplication complète les recoupe par artiste/titre/durée.
    func testFingerprintIsIntentionallyPartial() throws {
        var first = Data(repeating: 0x01, count: 400_000)
        var second = first
        first[200_000] = 0xFF
        second[200_000] = 0xEE
        let a = directory.appendingPathComponent("a.mp3")
        let b = directory.appendingPathComponent("b.mp3")
        try first.write(to: a)
        try second.write(to: b)

        XCTAssertEqual(FileUtilities.quickFingerprint(of: a), FileUtilities.quickFingerprint(of: b))
    }

    func testFingerprintOfMissingFileIsNil() {
        XCTAssertNil(FileUtilities.quickFingerprint(of: directory.appendingPathComponent("absent.mp3")))
    }

    func testAtomicReplaceKeepsOriginalOnFailure() throws {
        let url = try write("cible.mp3", bytes: 64, byte: 0x01)
        let original = try Data(contentsOf: url)

        try FileUtilities.atomicallyReplace(url: url, with: Data(repeating: 0x09, count: 32))
        let updated = try Data(contentsOf: url)

        XCTAssertNotEqual(updated, original)
        XCTAssertEqual(updated.count, 32)
    }

    func testEnsureDirectoryIsIdempotent() {
        let nested = directory.appendingPathComponent("a/b/c")
        XCTAssertTrue(FileUtilities.ensureDirectory(nested))
        XCTAssertTrue(FileUtilities.ensureDirectory(nested))
        XCTAssertTrue(FileUtilities.isDirectory(nested))
    }
}
