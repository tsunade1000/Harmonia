import XCTest
@testable import Harmonia

final class TrackTests: XCTestCase {

    func testDisplayTitleFallsBackToFileName() {
        let track = Track(url: URL(fileURLWithPath: "/musique/01 - Intro.mp3"), title: "")
        XCTAssertEqual(track.displayTitle, "01 - Intro")
    }

    func testAlbumArtistDefaultsToArtist() {
        let track = Track(url: URL(fileURLWithPath: "/a.mp3"), title: "T", artist: "Radiohead")
        XCTAssertEqual(track.albumArtist, "Radiohead")
    }

    func testAlbumKeyGroupsSameAlbumAcrossFolders() {
        let first = Track(url: URL(fileURLWithPath: "/cd1/a.flac"), title: "A",
                          artist: "Miles Davis", album: "Kind of Blue")
        let second = Track(url: URL(fileURLWithPath: "/cd2/b.flac"), title: "B",
                           artist: "Miles Davis", album: "KIND OF BLUE")
        XCTAssertEqual(first.albumKey, second.albumKey)
    }

    func testCompilationsGroupUnderSingleKey() {
        var first = Track(url: URL(fileURLWithPath: "/a.mp3"), title: "A",
                          artist: "Artiste 1", album: "Compil")
        var second = first
        first.isCompilation = true
        second = Track(url: URL(fileURLWithPath: "/b.mp3"), title: "B",
                       artist: "Artiste 2", album: "Compil")
        second.isCompilation = true
        XCTAssertEqual(first.albumKey, second.albumKey,
                       "une compilation ne doit pas se scinder par artiste")
    }

    func testStripLeadingArticle() {
        XCTAssertEqual(Track.stripLeadingArticle("The Beatles"), "Beatles")
        XCTAssertEqual(Track.stripLeadingArticle("Les Rita Mitsouko"), "Rita Mitsouko")
        XCTAssertEqual(Track.stripLeadingArticle("Los Lobos"), "Lobos")
        XCTAssertEqual(Track.stripLeadingArticle("Theatre of Tragedy"), "Theatre of Tragedy",
                       "« Theatre » ne commence pas par l'article « The »")
    }

    func testEffectiveBitRateComputedFromFileSize() {
        let track = Track(url: URL(fileURLWithPath: "/a.mp3"), title: "T",
                          duration: 300, fileSize: 300 * 320_000 / 8)
        XCTAssertEqual(track.effectiveBitRate!, 320, accuracy: 2)
    }

    func testEffectiveBitRatePrefersDeclaredValue() {
        let track = Track(url: URL(fileURLWithPath: "/a.mp3"), title: "T",
                          duration: 300, bitRate: 256_000, fileSize: 1)
        XCTAssertEqual(track.effectiveBitRate, 256)
    }

    func testSearchCorpusIsDiacriticFolded() {
        let track = Track(url: URL(fileURLWithPath: "/a.mp3"), title: "Été", artist: "Björk")
        XCTAssertTrue(track.searchCorpus.contains("Ete") || track.searchCorpus.contains("ete"))
        XCTAssertFalse(track.searchCorpus.contains("Björk"))
    }

    func testLosslessFormats() {
        XCTAssertTrue(AudioFormat.flac.isLossless)
        XCTAssertTrue(AudioFormat.alac.isLossless)
        XCTAssertFalse(AudioFormat.mp3.isLossless)
        XCTAssertFalse(AudioFormat.aac.isLossless)
    }

    func testFormatDetectionFromExtension() {
        XCTAssertEqual(AudioFormat(fileExtension: "MP3"), .mp3)
        XCTAssertEqual(AudioFormat(fileExtension: "m4a"), .aac)
        XCTAssertEqual(AudioFormat(fileExtension: "aiff"), .aiff)
        XCTAssertEqual(AudioFormat(fileExtension: "ogg"), .unknown)
    }

    func testTagWritingSupportMatchesImplementation() {
        XCTAssertTrue(AudioFormat.mp3.supportsTagWriting)
        XCTAssertTrue(AudioFormat.aac.supportsTagWriting)
        XCTAssertFalse(AudioFormat.flac.supportsTagWriting,
                       "l'écriture FLAC n'est pas implémentée : le format ne doit pas la revendiquer")
        XCTAssertFalse(AudioFormat.wav.supportsTagWriting)
    }

    func testEqualityUsesIdentityOnly() {
        var track = Track.preview()
        let original = track
        track.title = "Autre titre"
        XCTAssertEqual(track, original, "modifier un champ ne change pas l'identité")
    }

    func testCodableRoundTrip() throws {
        let track = Track.preview()
        let data = try JSONEncoder().encode(track)
        let restored = try JSONDecoder().decode(Track.self, from: data)
        XCTAssertEqual(restored.id, track.id)
        XCTAssertEqual(restored.title, track.title)
        XCTAssertEqual(restored.duration, track.duration)
    }
}

final class AlbumArtistGroupingTests: XCTestCase {

    private func track(_ title: String, _ artist: String, _ album: String,
                       track number: Int? = nil, disc: Int? = nil,
                       duration: TimeInterval = 200, year: Int? = 1970) -> Track {
        Track(url: URL(fileURLWithPath: "/tmp/\(UUID().uuidString).mp3"),
              title: title, artist: artist, albumArtist: artist, album: album,
              genre: "Rock", year: year, trackNumber: number, discNumber: disc,
              duration: duration, format: .mp3)
    }

    func testAlbumBuildGroupsAndOrders() {
        let tracks = [
            track("C", "Pink Floyd", "The Wall", track: 3),
            track("A", "Pink Floyd", "The Wall", track: 1),
            track("B", "Pink Floyd", "The Wall", track: 2),
            track("X", "Queen", "Jazz", track: 1)
        ]
        let albums = Album.build(from: tracks)
        XCTAssertEqual(albums.count, 2)

        let wall = try? XCTUnwrap(albums.first { $0.title == "The Wall" })
        XCTAssertEqual(wall?.trackCount, 3)
        XCTAssertEqual(wall?.totalDuration, 600)
    }

    func testAlbumTracksAreOrderedByDiscThenTrack() {
        let tracks = [
            track("D2-1", "A", "Album", track: 1, disc: 2),
            track("D1-2", "A", "Album", track: 2, disc: 1),
            track("D1-1", "A", "Album", track: 1, disc: 1)
        ]
        let album = Album.build(from: tracks)[0]
        let ordered = album.trackIDs.compactMap { id in tracks.first { $0.id == id }?.title }
        XCTAssertEqual(ordered, ["D1-1", "D1-2", "D2-1"])
        XCTAssertEqual(album.discCount, 2)
    }

    func testAlbumsAreSortedByArtistIgnoringArticles() {
        let tracks = [track("t", "The Zombies", "Odessey"), track("t", "ABBA", "Arrival")]
        let albums = Album.build(from: tracks)
        XCTAssertEqual(albums.map(\.artist), ["ABBA", "The Zombies"])
    }

    func testArtistBuildCountsAlbums() {
        let tracks = [
            track("a", "Björk", "Debut"),
            track("b", "Björk", "Homogenic"),
            track("c", "Björk", "Homogenic")
        ]
        let artists = Artist.build(from: tracks)
        XCTAssertEqual(artists.count, 1)
        XCTAssertEqual(artists[0].albumCount, 2)
        XCTAssertEqual(artists[0].trackCount, 3)
    }

    func testGenreBuildIgnoresEmptyGenres() {
        var withoutGenre = track("x", "A", "B")
        withoutGenre.genre = nil
        let genres = Genre.build(from: [track("y", "A", "B"), withoutGenre])
        XCTAssertEqual(genres.count, 1)
        XCTAssertEqual(genres[0].trackCount, 1)
    }
}

final class SortDescriptorTests: XCTestCase {

    private func track(_ title: String, artist: String = "Z", album: String = "Z",
                       year: Int? = 2000, duration: TimeInterval = 100,
                       rating: Int = 0, trackNumber: Int? = nil) -> Track {
        Track(url: URL(fileURLWithPath: "/tmp/\(UUID().uuidString).mp3"),
              title: title, artist: artist, albumArtist: artist, album: album,
              year: year, trackNumber: trackNumber, duration: duration,
              format: .mp3, rating: rating)
    }

    func testSortByTitleIgnoresArticles() {
        let tracks = [track("The Wall"), track("Animals")]
        let sorted = tracks.sorted(by: SortDescriptor(field: .title, ascending: true).comparator())
        XCTAssertEqual(sorted.map(\.title), ["Animals", "The Wall"])
    }

    func testSortIsCaseAndNumberAware() {
        let tracks = [track("Piste 10"), track("Piste 2"), track("piste 1")]
        let sorted = tracks.sorted(by: SortDescriptor(field: .title, ascending: true).comparator())
        XCTAssertEqual(sorted.map(\.title), ["piste 1", "Piste 2", "Piste 10"],
                       "le tri doit être naturel, pas lexicographique")
    }

    func testDescendingReversesOrder() {
        let tracks = [track("A", duration: 100), track("B", duration: 300)]
        let sorted = tracks.sorted(by: SortDescriptor(field: .duration, ascending: false).comparator())
        XCTAssertEqual(sorted.map(\.title), ["B", "A"])
    }

    /// À valeur de tri égale, l'ordre doit rester identique d'un appel à
    /// l'autre, sans quoi la liste « saute » à chaque rafraîchissement.
    func testSortIsStableForEqualKeys() {
        let tracks = (0..<50).map { index in
            track("Titre", artist: "Même", album: "Album \(index % 3)",
                  year: 2000, trackNumber: index)
        }
        let descriptor = SortDescriptor(field: .artist, ascending: true)
        let first = tracks.sorted(by: descriptor.comparator()).map(\.id)
        let second = tracks.shuffled().sorted(by: descriptor.comparator()).map(\.id)
        XCTAssertEqual(first, second)
    }

    func testSortByRatingThenAlbum() {
        let tracks = [track("A", album: "B", rating: 5), track("B", album: "A", rating: 5)]
        let sorted = tracks.sorted(by: SortDescriptor(field: .rating, ascending: true).comparator())
        XCTAssertEqual(sorted.map(\.album), ["A", "B"], "le départage se fait sur l'album")
    }
}

final class LibraryFilterTests: XCTestCase {

    private func track(rating: Int = 0, favorite: Bool = false,
                       genre: String? = "Jazz", format: AudioFormat = .mp3,
                       year: Int? = 1990, missing: Bool = false) -> Track {
        var value = Track(url: URL(fileURLWithPath: "/tmp/\(UUID().uuidString).mp3"),
                          title: "T", artist: "A", album: "B",
                          genre: genre, year: year, format: format, rating: rating,
                          isFavorite: favorite)
        value.isMissing = missing
        return value
    }

    func testInactiveFilterAcceptsEverything() {
        let filter = LibraryFilter()
        XCTAssertFalse(filter.isActive)
        XCTAssertTrue(filter.matchesFacets(track()))
    }

    func testFavoritesOnly() {
        var filter = LibraryFilter()
        filter.favoritesOnly = true
        XCTAssertTrue(filter.matchesFacets(track(favorite: true)))
        XCTAssertFalse(filter.matchesFacets(track(favorite: false)))
    }

    func testMinimumRating() {
        var filter = LibraryFilter()
        filter.minimumRating = 4
        XCTAssertTrue(filter.matchesFacets(track(rating: 5)))
        XCTAssertFalse(filter.matchesFacets(track(rating: 3)))
    }

    func testFormatFilter() {
        var filter = LibraryFilter()
        filter.formats = [.flac, .alac]
        XCTAssertTrue(filter.matchesFacets(track(format: .flac)))
        XCTAssertFalse(filter.matchesFacets(track(format: .mp3)))
    }

    func testGenreFilterIsCaseInsensitive() {
        var filter = LibraryFilter()
        filter.genres = ["jazz"]
        XCTAssertTrue(filter.matchesFacets(track(genre: "Jazz")))
        XCTAssertFalse(filter.matchesFacets(track(genre: "Rock")))
    }

    func testYearRange() {
        var filter = LibraryFilter()
        filter.yearRange = 1980...1989
        XCTAssertTrue(filter.matchesFacets(track(year: 1985)))
        XCTAssertFalse(filter.matchesFacets(track(year: 1990)))
    }

    func testMissingFilesHiddenByDefault() {
        let filter = LibraryFilter()
        XCTAssertFalse(filter.matchesFacets(track(missing: true)))
    }

    func testActiveCriteriaCount() {
        var filter = LibraryFilter()
        filter.favoritesOnly = true
        filter.minimumRating = 3
        filter.formats = [.flac]
        XCTAssertEqual(filter.activeCriteriaCount, 3)
    }

    func testResetKeepsSearchText() {
        var filter = LibraryFilter()
        filter.searchText = "chopin"
        filter.favoritesOnly = true
        filter.reset()
        XCTAssertEqual(filter.searchText, "chopin")
        XCTAssertFalse(filter.favoritesOnly)
    }
}
