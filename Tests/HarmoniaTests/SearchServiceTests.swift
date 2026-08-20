import XCTest
@testable import Harmonia

final class SearchServiceTests: XCTestCase {

    private var service: SearchService!
    private var library: [Track]!

    override func setUp() {
        super.setUp()
        library = [
            makeTrack(title: "So What", artist: "Miles Davis", album: "Kind of Blue", genre: "Jazz", year: 1959),
            makeTrack(title: "Blue in Green", artist: "Miles Davis", album: "Kind of Blue", genre: "Jazz", year: 1959),
            makeTrack(title: "Été", artist: "Étienne Daho", album: "Éden", genre: "Pop", year: 1996),
            makeTrack(title: "Kind of Magic", artist: "Queen", album: "A Kind of Magic", genre: "Rock", year: 1986),
            makeTrack(title: "Nocturne", artist: "Chopin", album: "Nocturnes", genre: "Classique", year: 1832)
        ]
        service = SearchService()
        service.rebuild(with: library)
    }

    private func makeTrack(title: String, artist: String, album: String,
                           genre: String, year: Int) -> Track {
        Track(url: URL(fileURLWithPath: "/tmp/\(UUID().uuidString).flac"),
              title: title, artist: artist, albumArtist: artist, album: album,
              genre: genre, year: year, duration: 200, format: .flac)
    }

    func testExactTokenMatch() {
        let results = service.search("nocturne", in: library)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.title, "Nocturne")
    }

    func testPrefixMatchOnLastTerm() {
        // Recherche « au fil de la frappe » : « noct » doit déjà trouver.
        XCTAssertEqual(service.search("noct", in: library).first?.title, "Nocturne")
    }

    func testDiacriticInsensitiveSearch() {
        XCTAssertEqual(service.search("etienne", in: library).first?.artist, "Étienne Daho")
        XCTAssertEqual(service.search("ete", in: library).first?.title, "Été")
    }

    func testMultipleTermsAreCombinedWithAnd() {
        let results = service.search("miles blue", in: library)
        XCTAssertEqual(results.count, 2, "les deux pistes de Kind of Blue")
        XCTAssertTrue(results.allSatisfy { $0.artist == "Miles Davis" })
    }

    func testUnmatchedTermReturnsNothing() {
        XCTAssertTrue(service.search("miles zeppelin", in: library).isEmpty)
    }

    func testQualifiedSearchByArtist() {
        let results = service.search("artiste:queen", in: library)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.artist, "Queen")
    }

    func testQualifiedSearchInEnglish() {
        XCTAssertEqual(service.search("artist:chopin", in: library).count, 1)
    }

    func testQualifiedSearchByYear() {
        XCTAssertEqual(service.search("annee:1959", in: library).count, 2)
    }

    func testQualifiedSearchByGenre() {
        XCTAssertEqual(service.search("genre:jazz", in: library).count, 2)
    }

    /// Une piste dont le titre correspond doit passer devant une piste dont
    /// seul l'album correspond.
    func testTitleMatchesRankAboveAlbumMatches() {
        let results = service.search("kind of magic", in: library)
        XCTAssertEqual(results.first?.title, "Kind of Magic")
    }

    func testEmptyQueryReturnsEverything() {
        XCTAssertEqual(service.search("", in: library).count, library.count)
        XCTAssertNil(service.matchingIDs(for: "  "))
    }

    func testQuotedPhraseIsSingleTerm() {
        let terms = SearchService.splitTerms("\"kind of blue\" miles")
        XCTAssertEqual(terms.count, 2)
        XCTAssertEqual(terms[0], "kind of blue")
    }

    func testTokenizeSplitsOnPunctuation() {
        let tokens = SearchService.tokenize("Rock & Roll, Part 2!")
        XCTAssertTrue(tokens.contains("rock"))
        XCTAssertTrue(tokens.contains("roll"))
        XCTAssertTrue(tokens.contains("2"))
    }

    func testParseQualifiedRecognizesPrefixes() {
        XCTAssertEqual(SearchService.parseQualified("album:eden")?.0, .album)
        XCTAssertNil(SearchService.parseQualified("album:"), "un préfixe sans valeur n'est pas une requête qualifiée")
        XCTAssertNil(SearchService.parseQualified("miles"))
    }

    func testRebuildReflectsRemovedTracks() {
        service.rebuild(with: Array(library.dropLast()))
        XCTAssertTrue(service.search("nocturne", in: Array(library.dropLast())).isEmpty)
    }

    func testSearchScalesToLargeLibrary() {
        let many = (0..<5_000).map { index in
            makeTrack(title: "Titre \(index)", artist: "Artiste \(index % 100)",
                      album: "Album \(index % 500)", genre: "Genre \(index % 12)", year: 2000)
        }
        let large = SearchService()
        large.rebuild(with: many)

        let start = Date()
        let results = large.search("artiste 42", in: many)
        let elapsed = Date().timeIntervalSince(start)

        XCTAssertFalse(results.isEmpty)
        XCTAssertLessThan(elapsed, 0.5, "l'index doit garder la recherche interactive")
    }
}
