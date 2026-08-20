import XCTest
@testable import Harmonia

final class SmartPlaylistTests: XCTestCase {

    private func makeTrack(title: String = "Titre",
                           artist: String = "Artiste",
                           album: String = "Album",
                           genre: String? = "Jazz",
                           year: Int? = 2000,
                           rating: Int = 0,
                           playCount: Int = 0,
                           duration: TimeInterval = 200,
                           favorite: Bool = false,
                           format: AudioFormat = .mp3,
                           dateAdded: Date = Date(),
                           lastPlayed: Date? = nil) -> Track {
        Track(url: URL(fileURLWithPath: "/tmp/\(UUID().uuidString).mp3"),
              title: title, artist: artist, albumArtist: artist, album: album,
              genre: genre, year: year, duration: duration, format: format,
              dateAdded: dateAdded, lastPlayed: lastPlayed,
              playCount: playCount, rating: rating, isFavorite: favorite)
    }

    // MARK: Comparateurs textuels

    func testContainsIgnoresCaseAndDiacritics() {
        let rule = SmartRule(field: .artist, comparator: .contains, value: .text("bjork"))
        XCTAssertTrue(rule.matches(makeTrack(artist: "Björk")))
    }

    func testEqualsIsExact() {
        let rule = SmartRule(field: .album, comparator: .equals, value: .text("Debut"))
        XCTAssertTrue(rule.matches(makeTrack(album: "Debut")))
        XCTAssertFalse(rule.matches(makeTrack(album: "Debut Live")))
    }

    func testNotContainsExcludesMatches() {
        let rule = SmartRule(field: .genre, comparator: .notContains, value: .text("jazz"))
        XCTAssertFalse(rule.matches(makeTrack(genre: "Jazz fusion")))
        XCTAssertTrue(rule.matches(makeTrack(genre: "Rock")))
    }

    func testBeginsWithAndEndsWith() {
        let prefix = SmartRule(field: .title, comparator: .beginsWith, value: .text("noc"))
        let suffix = SmartRule(field: .title, comparator: .endsWith, value: .text("no 2"))
        let track = makeTrack(title: "Nocturne op. 9 no 2")
        XCTAssertTrue(prefix.matches(track))
        XCTAssertTrue(suffix.matches(track))
    }

    // MARK: Comparateurs numériques

    func testGreaterThanOnRating() {
        let rule = SmartRule(field: .rating, comparator: .greaterThan, value: .number(3))
        XCTAssertTrue(rule.matches(makeTrack(rating: 4)))
        XCTAssertFalse(rule.matches(makeTrack(rating: 3)))
    }

    func testBetweenOnYear() {
        let rule = SmartRule(field: .year, comparator: .between, value: .range(1990, 1999))
        XCTAssertTrue(rule.matches(makeTrack(year: 1995)))
        XCTAssertFalse(rule.matches(makeTrack(year: 2001)))
    }

    // MARK: Comparateurs de date

    func testInLastDays() {
        let now = Date()
        let recent = makeTrack(dateAdded: now.addingTimeInterval(-3 * 86_400))
        let old = makeTrack(dateAdded: now.addingTimeInterval(-90 * 86_400))
        let rule = SmartRule(field: .dateAdded, comparator: .inLastDays, value: .days(30))

        XCTAssertTrue(rule.matches(recent, now: now))
        XCTAssertFalse(rule.matches(old, now: now))
    }

    func testNeverPlayedMatchesNotInLastDays() {
        let rule = SmartRule(field: .lastPlayed, comparator: .notInLastDays, value: .days(30))
        XCTAssertTrue(rule.matches(makeTrack(lastPlayed: nil)),
                      "une piste jamais écoutée n'a pas été écoutée dans les 30 derniers jours")
    }

    // MARK: Booléens

    func testBooleanFields() {
        let favorite = SmartRule(field: .isFavorite, comparator: .isTrue, value: .none)
        XCTAssertTrue(favorite.matches(makeTrack(favorite: true)))
        XCTAssertFalse(favorite.matches(makeTrack(favorite: false)))

        let lossless = SmartRule(field: .isLossless, comparator: .isTrue, value: .none)
        XCTAssertTrue(lossless.matches(makeTrack(format: .flac)))
        XCTAssertFalse(lossless.matches(makeTrack(format: .mp3)))
    }

    // MARK: Définition complète

    func testMatchAllRequiresEveryRule() {
        let definition = SmartPlaylistDefinition(
            matchAll: true,
            rules: [
                SmartRule(field: .genre, comparator: .contains, value: .text("jazz")),
                SmartRule(field: .rating, comparator: .greaterThan, value: .number(3))
            ])
        let library = [
            makeTrack(genre: "Jazz", rating: 5),
            makeTrack(genre: "Jazz", rating: 2),
            makeTrack(genre: "Rock", rating: 5)
        ]
        XCTAssertEqual(definition.evaluate(against: library).count, 1)
    }

    func testMatchAnyAcceptsSingleRule() {
        let definition = SmartPlaylistDefinition(
            matchAll: false,
            rules: [
                SmartRule(field: .genre, comparator: .contains, value: .text("jazz")),
                SmartRule(field: .rating, comparator: .greaterThan, value: .number(3))
            ])
        let library = [
            makeTrack(genre: "Jazz", rating: 1),
            makeTrack(genre: "Rock", rating: 5),
            makeTrack(genre: "Pop", rating: 1)
        ]
        XCTAssertEqual(definition.evaluate(against: library).count, 2)
    }

    func testEmptyTextRuleDoesNotExcludeEverything() {
        let definition = SmartPlaylistDefinition(
            matchAll: true,
            rules: [SmartRule(field: .artist, comparator: .contains, value: .text(""))])
        let library = [makeTrack(), makeTrack()]
        XCTAssertEqual(definition.evaluate(against: library).count, 2,
                       "une règle vide en cours de saisie ne doit pas vider la liste")
    }

    func testLimitKeepsHighestPlayCounts() {
        var definition = SmartPlaylistDefinition.mostPlayed
        definition.limit = 2
        let library = [
            makeTrack(title: "A", playCount: 10),
            makeTrack(title: "B", playCount: 30),
            makeTrack(title: "C", playCount: 20),
            makeTrack(title: "D", playCount: 1)
        ]
        let result = definition.evaluate(against: library)
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result.map(\.title), ["B", "C"])
    }

    func testLimitAscendingReversesSelection() {
        var definition = SmartPlaylistDefinition(
            matchAll: true,
            rules: [SmartRule(field: .playCount, comparator: .greaterThan, value: .number(-1))])
        definition.limit = 1
        definition.limitField = .playCount
        definition.limitAscending = true

        let library = [makeTrack(title: "A", playCount: 10), makeTrack(title: "B", playCount: 2)]
        XCTAssertEqual(definition.evaluate(against: library).map(\.title), ["B"])
    }

    func testBuiltInTemplatesAreCoherent() {
        let recent = makeTrack(dateAdded: Date())
        XCTAssertEqual(SmartPlaylistDefinition.recentlyAdded.evaluate(against: [recent]).count, 1)
        XCTAssertEqual(SmartPlaylistDefinition.neverPlayed.evaluate(against: [recent]).count, 1)
        XCTAssertEqual(SmartPlaylistDefinition.topRated.evaluate(against: [recent]).count, 0)
    }

    func testDefinitionSurvivesEncodingRoundTrip() throws {
        let definition = SmartPlaylistDefinition.recentlyAdded
        let data = try JSONEncoder().encode(definition)
        let restored = try JSONDecoder().decode(SmartPlaylistDefinition.self, from: data)
        XCTAssertEqual(restored, definition)
    }

    func testAvailableComparatorsMatchFieldKind() {
        XCTAssertTrue(SmartComparator.available(for: .text).contains(.contains))
        XCTAssertFalse(SmartComparator.available(for: .text).contains(.greaterThan))
        XCTAssertTrue(SmartComparator.available(for: .boolean).contains(.isTrue))
        XCTAssertTrue(SmartComparator.available(for: .date).contains(.inLastDays))
    }
}
