import XCTest
@testable import Harmonia

final class LyricsTests: XCTestCase {

    private let sample = """
    [ar:Édith Piaf]
    [ti:Non, je ne regrette rien]
    [00:12.00]Non, rien de rien
    [00:15.50]Non, je ne regrette rien
    [00:19.20]Ni le bien qu'on m'a fait
    """

    func testParsesSynchronizedLines() {
        let lyrics = Lyrics.parseLRC(sample)
        XCTAssertTrue(lyrics.isSynchronized)
        XCTAssertEqual(lyrics.lines.count, 3, "les balises de métadonnées doivent être ignorées")
        XCTAssertEqual(lyrics.lines[0].time!, 12.0, accuracy: 0.001)
        XCTAssertEqual(lyrics.lines[1].text, "Non, je ne regrette rien")
    }

    func testParsesPlainTextWhenNoTimestamps() {
        let lyrics = Lyrics.parseLRC("Première ligne\nDeuxième ligne")
        XCTAssertFalse(lyrics.isSynchronized)
        XCTAssertEqual(lyrics.lines.count, 2)
        XCTAssertNil(lyrics.lines[0].time)
    }

    func testHandlesRepeatedTimestampsOnOneLine() {
        let lyrics = Lyrics.parseLRC("[00:10.00][01:20.00]Refrain")
        XCTAssertEqual(lyrics.lines.count, 2, "un refrain répété produit deux entrées")
        XCTAssertEqual(lyrics.lines.map(\.text), ["Refrain", "Refrain"])
        XCTAssertEqual(lyrics.lines[0].time!, 10, accuracy: 0.001)
        XCTAssertEqual(lyrics.lines[1].time!, 80, accuracy: 0.001)
    }

    func testAppliesGlobalOffset() {
        let lyrics = Lyrics.parseLRC("[offset:-500]\n[00:10.00]Texte")
        XCTAssertEqual(lyrics.lines[0].time!, 10.5, accuracy: 0.001,
                       "un décalage négatif avance les paroles")
    }

    func testLinesAreSortedByTime() {
        let lyrics = Lyrics.parseLRC("[00:30.00]C\n[00:10.00]A\n[00:20.00]B")
        XCTAssertEqual(lyrics.lines.map(\.text), ["A", "B", "C"])
    }

    func testActiveIndexBeforeFirstLine() {
        let lyrics = Lyrics.parseLRC(sample)
        XCTAssertNil(lyrics.activeIndex(at: 5))
    }

    func testActiveIndexTracksPlayback() {
        let lyrics = Lyrics.parseLRC(sample)
        XCTAssertEqual(lyrics.activeIndex(at: 12.0), 0)
        XCTAssertEqual(lyrics.activeIndex(at: 14.9), 0)
        XCTAssertEqual(lyrics.activeIndex(at: 15.5), 1)
        XCTAssertEqual(lyrics.activeIndex(at: 999), 2, "après la dernière ligne, elle reste active")
    }

    /// La recherche est dichotomique : on vérifie qu'elle reste correcte sur
    /// un texte long, là où une erreur d'index passerait inaperçue.
    func testActiveIndexOnLongLyrics() {
        let lines = (0..<500).map { "[\(String(format: "%02d:%02d.00", $0 / 60, $0 % 60))]Ligne \($0)" }
        let lyrics = Lyrics.parseLRC(lines.joined(separator: "\n"))
        XCTAssertEqual(lyrics.lines.count, 500)
        for probe in [0, 1, 42, 199, 499] {
            XCTAssertEqual(lyrics.activeIndex(at: Double(probe) + 0.4), probe)
        }
    }

    func testUnsynchronizedLyricsHaveNoActiveIndex() {
        let lyrics = Lyrics.parseLRC("Une ligne")
        XCTAssertNil(lyrics.activeIndex(at: 10))
    }

    func testEmptyInputProducesEmptyLyrics() {
        XCTAssertTrue(Lyrics.parseLRC("").isEmpty)
        XCTAssertTrue(Lyrics.parseLRC("   \n  \n").isEmpty)
    }

    func testPlainTextJoinsLines() {
        let lyrics = Lyrics.parseLRC("[00:01.00]A\n[00:02.00]B")
        XCTAssertEqual(lyrics.plainText, "A\nB")
    }
}
