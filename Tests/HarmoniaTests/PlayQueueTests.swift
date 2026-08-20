import XCTest
@testable import Harmonia

/// La file d'attente concentre l'essentiel de la logique de navigation ;
/// c'est un type valeur pur, donc entièrement testable sans moteur audio.
final class PlayQueueTests: XCTestCase {

    private func ids(_ count: Int) -> [UUID] {
        (0..<count).map { _ in UUID() }
    }

    func testReplaceSetsCurrentTrack() {
        var queue = PlayQueue()
        let tracks = ids(3)
        queue.replace(with: tracks, source: .library, startAt: 1)

        XCTAssertEqual(queue.count, 3)
        XCTAssertEqual(queue.currentTrackID, tracks[1])
    }

    func testReplaceClampsOutOfRangeStartIndex() {
        var queue = PlayQueue()
        let tracks = ids(3)
        queue.replace(with: tracks, source: .library, startAt: 99)
        XCTAssertEqual(queue.currentTrackID, tracks[2])
    }

    func testAdvanceStopsAtEndWhenRepeatOff() {
        var queue = PlayQueue()
        let tracks = ids(2)
        queue.replace(with: tracks, source: .library)

        XCTAssertEqual(queue.advance(), tracks[1])
        XCTAssertNil(queue.advance(), "sans répétition, la file doit s'arrêter")
    }

    func testAdvanceWrapsWhenRepeatAll() {
        var queue = PlayQueue()
        let tracks = ids(2)
        queue.replace(with: tracks, source: .library)
        queue.repeatMode = .all

        XCTAssertEqual(queue.advance(), tracks[1])
        XCTAssertEqual(queue.advance(), tracks[0])
    }

    func testRepeatOneStaysOnTrackButUserSkipMovesOn() {
        var queue = PlayQueue()
        let tracks = ids(3)
        queue.replace(with: tracks, source: .library)
        queue.repeatMode = .one

        XCTAssertEqual(queue.advance(), tracks[0], "la fin naturelle rejoue la même piste")
        XCTAssertEqual(queue.advance(userInitiated: true), tracks[1],
                       "un saut manuel doit ignorer la répétition d'une piste")
    }

    func testPeekNextMatchesAdvance() {
        var queue = PlayQueue()
        let tracks = ids(4)
        queue.replace(with: tracks, source: .library)

        let peeked = queue.peekNext()
        XCTAssertEqual(peeked, queue.advance(),
                       "le préchargement doit viser exactement la piste suivante")
    }

    func testPriorityItemsPlayBeforeQueue() {
        var queue = PlayQueue()
        let tracks = ids(3)
        let inserted = UUID()
        queue.replace(with: tracks, source: .library)
        queue.playNext(trackIDs: [inserted])

        XCTAssertEqual(queue.peekNext(), inserted)
        XCTAssertEqual(queue.advance(), inserted)
        XCTAssertEqual(queue.advance(), tracks[1],
                       "après l'insertion, la file principale reprend son cours")
    }

    func testEnqueueLastAppendsAfterPriorityItems() {
        var queue = PlayQueue()
        let tracks = ids(2)
        let first = UUID(), second = UUID()
        queue.replace(with: tracks, source: .library)
        queue.playNext(trackIDs: [first])
        queue.enqueueLast(trackIDs: [second])

        XCTAssertEqual(queue.advance(), first)
        XCTAssertEqual(queue.advance(), second)
    }

    func testRewindReturnsToPreviousTrack() {
        var queue = PlayQueue()
        let tracks = ids(3)
        queue.replace(with: tracks, source: .library, startAt: 2)
        XCTAssertEqual(queue.rewind(), tracks[1])
        XCTAssertEqual(queue.rewind(), tracks[0])
    }

    func testRewindAtStartStaysWhenRepeatOff() {
        var queue = PlayQueue()
        let tracks = ids(3)
        queue.replace(with: tracks, source: .library, startAt: 0)
        XCTAssertEqual(queue.rewind(), tracks[0])
    }

    func testShuffleKeepsCurrentTrackFirst() {
        var queue = PlayQueue()
        let tracks = ids(30)
        queue.replace(with: tracks, source: .library, startAt: 12)
        queue.setShuffled(true)

        XCTAssertEqual(queue.currentTrackID, tracks[12],
                       "activer l'aléatoire ne doit pas interrompre la piste en cours")
    }

    func testShuffleVisitsEveryTrackExactlyOnce() {
        var queue = PlayQueue()
        let tracks = ids(20)
        queue.replace(with: tracks, source: .library, startAt: 0)
        queue.setShuffled(true)

        var visited: Set<UUID> = [queue.currentTrackID!]
        while let next = queue.advance() {
            XCTAssertTrue(visited.insert(next).inserted, "aucune piste ne doit revenir deux fois")
        }
        XCTAssertEqual(visited.count, tracks.count)
    }

    func testDisablingShuffleRestoresSequentialOrder() {
        var queue = PlayQueue()
        let tracks = ids(5)
        queue.replace(with: tracks, source: .library, startAt: 0)
        queue.setShuffled(true)
        queue.setShuffled(false)

        XCTAssertEqual(queue.currentTrackID, tracks[0])
        XCTAssertEqual(queue.advance(), tracks[1])
    }

    func testRemoveBeforeCurrentKeepsCurrentTrack() {
        var queue = PlayQueue()
        let tracks = ids(4)
        queue.replace(with: tracks, source: .library, startAt: 2)
        let current = queue.currentTrackID

        let firstItem = queue.upcomingItems(limit: 100)   // force le calcul
        _ = firstItem
        queue.remove(itemID: queue.items[0].id)

        XCTAssertEqual(queue.currentTrackID, current,
                       "supprimer une piste déjà jouée ne doit pas déplacer la lecture")
        XCTAssertEqual(queue.count, 3)
    }

    func testClearUpcomingKeepsCurrentTrack() {
        var queue = PlayQueue()
        let tracks = ids(5)
        queue.replace(with: tracks, source: .library, startAt: 1)
        queue.clearUpcoming()

        XCTAssertEqual(queue.currentTrackID, tracks[1])
        XCTAssertTrue(queue.upcomingItems().isEmpty)
    }

    func testUpcomingItemsListsPriorityThenRest() {
        var queue = PlayQueue()
        let tracks = ids(3)
        let inserted = UUID()
        queue.replace(with: tracks, source: .library, startAt: 0)
        queue.playNext(trackIDs: [inserted])

        let upcoming = queue.upcomingItems()
        XCTAssertEqual(upcoming.first?.trackID, inserted)
        XCTAssertEqual(upcoming.count, 3)
    }

    func testQueueSurvivesEncodingRoundTrip() throws {
        var queue = PlayQueue()
        queue.replace(with: ids(6), source: .album("Kind of Blue"), startAt: 3)
        queue.repeatMode = .all
        queue.setShuffled(true)

        let data = try JSONEncoder().encode(queue)
        let restored = try JSONDecoder().decode(PlayQueue.self, from: data)

        XCTAssertEqual(restored.currentTrackID, queue.currentTrackID)
        XCTAssertEqual(restored.repeatMode, .all)
        XCTAssertTrue(restored.isShuffled)
        XCTAssertEqual(restored.count, 6)
    }

    func testEmptyQueueOperationsAreSafe() {
        var queue = PlayQueue()
        XCTAssertNil(queue.advance())
        XCTAssertNil(queue.rewind())
        XCTAssertNil(queue.peekNext())
        XCTAssertTrue(queue.isEmpty)
        queue.clearUpcoming()
        queue.clear()
    }
}
