import XCTest
@testable import Harmonia

/// `TagEdit` est propre à l'application : il distingue « champ inchangé »
/// (`nil`) de « champ vidé » (`""`), ce qui rend l'édition par lot possible.
/// Les analyseurs FLAC et ID3, eux, sont testés dans swift-audio-tags.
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
