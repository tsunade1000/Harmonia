import Foundation
import Combine
import AppKit
import SwiftUI

/// Horloge de lecture, publiée à part.
///
/// La position avance dix fois par seconde. La publier sur `PlayerViewModel`
/// invaliderait, à cette cadence, toutes les vues qui observent le lecteur —
/// y compris la liste des pistes. Isolée ici, seules la barre de progression
/// et les minuteurs s'y abonnent.
@MainActor
final class PlaybackClock: ObservableObject {
    @Published fileprivate(set) var elapsed: TimeInterval = 0
    @Published fileprivate(set) var duration: TimeInterval = 0

    var progress: Double {
        duration > 0 ? min(1, max(0, elapsed / duration)) : 0
    }

    var remaining: TimeInterval { max(0, duration - elapsed) }
}

/// Chef d'orchestre de la lecture.
///
/// Fait le lien entre le moteur audio (bas niveau, sans notion de
/// bibliothèque), la file d'attente (type valeur), la persistance des
/// compteurs d'écoute et les intégrations système. C'est le seul objet qui
/// connaisse tous ces acteurs à la fois ; les vues n'en observent qu'un.
@MainActor
final class PlayerViewModel: ObservableObject, PlaybackCommandTarget {

    // MARK: - État publié

    @Published private(set) var currentTrack: Track?
    @Published private(set) var state: PlaybackState = .idle
    @Published private(set) var artwork: NSImage?
    /// Position et durée, observables séparément (voir `PlaybackClock`).
    let clock = PlaybackClock()
    @Published private(set) var queue = PlayQueue()
    @Published private(set) var lyrics: Lyrics = .empty
    /// Ligne de paroles active, pour le mode karaoké.
    @Published private(set) var activeLyricIndex: Int?

    @Published var volume: Float {
        didSet {
            engine.volume = volume
            preferences.volume = volume
        }
    }
    @Published var isMuted: Bool {
        didSet {
            engine.isMuted = isMuted
            preferences.isMuted = isMuted
        }
    }
    /// Position en cours de manipulation par l'utilisateur ; suspend la mise à
    /// jour automatique du curseur le temps du glissement.
    @Published var isScrubbing = false

    var isPlaying: Bool { state == .playing }

    /// Raccourcis non publiés : les vues qui ont besoin d'un rafraîchissement
    /// continu observent `clock`, pas le lecteur.
    var elapsed: TimeInterval { clock.elapsed }
    var duration: TimeInterval { clock.duration }
    var progress: Double { clock.progress }
    var remaining: TimeInterval { clock.remaining }

    // MARK: - Dépendances

    let engine: AudioEngineService
    private let library: LibraryService
    private let preferences: UserPreferences
    private let scrobbler: ScrobbleService
    private let nowPlaying: NowPlayingService
    private let theme: ThemeService
    private let metadata = MetadataService.shared

    private var cancellables = Set<AnyCancellable>()
    private var tickTimer: AnyCancellable?
    /// Début de l'écoute courante, pour l'horodatage du scrobble.
    private var playbackStartedAt: Date?
    /// Cumul réellement écouté, robuste aux déplacements dans la piste.
    private var accumulatedListening: TimeInterval = 0
    private var lastTickElapsed: TimeInterval = 0
    private var hasCountedCurrentPlay = false
    /// Racines dont l'accès sécurisé est ouvert pour la piste courante.
    private var openedScope: URL?
    private var artworkTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    /// Publication de l'écoute en cours pour la continuité entre appareils.
    private let handoff = HandoffPublisher()

    init(library: LibraryService,
         preferences: UserPreferences,
         scrobbler: ScrobbleService,
         nowPlaying: NowPlayingService,
         theme: ThemeService,
         engine: AudioEngineService = AudioEngineService()) {
        self.library = library
        self.preferences = preferences
        self.scrobbler = scrobbler
        self.nowPlaying = nowPlaying
        self.theme = theme
        self.engine = engine
        self.volume = preferences.volume
        self.isMuted = preferences.isMuted

        applyPreferences()
        bindEngine()
        bindPreferences()
        nowPlaying.target = self
        restoreQueueState()
    }

    private func applyPreferences() {
        engine.volume = preferences.volume
        engine.isMuted = preferences.isMuted
        engine.gaplessEnabled = preferences.gaplessEnabled
        engine.crossfadeEnabled = preferences.crossfadeEnabled
        engine.crossfadeDuration = preferences.crossfadeDuration
        engine.normalizationEnabled = preferences.volumeNormalization
        engine.normalizationTarget = Float(preferences.normalizationTarget)
    }

    // MARK: - Liaisons

    private func bindEngine() {
        engine.stateChanged
            .receive(on: RunLoop.main)
            .sink { [weak self] state in
                guard let self else { return }
                self.state = state
                self.clock.duration = self.engine.duration
                self.updateTicker()
                self.publishNowPlaying()
            }
            .store(in: &cancellables)

        engine.didFinishTrack
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.handleTrackFinished() }
            .store(in: &cancellables)

        engine.needsNextTrack
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.supplyNextTrack() }
            .store(in: &cancellables)
    }

    private func bindPreferences() {
        preferences.$gaplessEnabled.sink { [weak self] in self?.engine.gaplessEnabled = $0 }.store(in: &cancellables)
        preferences.$crossfadeEnabled.sink { [weak self] in self?.engine.crossfadeEnabled = $0 }.store(in: &cancellables)
        preferences.$crossfadeDuration.sink { [weak self] in self?.engine.crossfadeDuration = $0 }.store(in: &cancellables)
        preferences.$volumeNormalization
            .sink { [weak self] enabled in
                self?.engine.normalizationEnabled = enabled
                self?.engine.refreshNormalization()
            }
            .store(in: &cancellables)
        preferences.$normalizationTarget
            .sink { [weak self] target in
                self?.engine.normalizationTarget = Float(target)
                self?.engine.refreshNormalization()
            }
            .store(in: &cancellables)
    }

    /// Le tic d'interface ne tourne que pendant la lecture : inutile de
    /// réveiller le processeur 10 fois par seconde en pause.
    private func updateTicker() {
        if state == .playing {
            guard tickTimer == nil else { return }
            tickTimer = Timer.publish(every: 0.1, on: .main, in: .common)
                .autoconnect()
                .sink { [weak self] _ in self?.tick() }
        } else {
            tickTimer?.cancel()
            tickTimer = nil
        }
    }

    private func tick() {
        guard !isScrubbing else { return }
        let position = engine.currentElapsed
        // Un saut en arrière signale un déplacement : on ne cumule que les
        // progressions continues, sinon un aller-retour gonflerait le total.
        let delta = position - lastTickElapsed
        if delta > 0, delta < 1 { accumulatedListening += delta }
        lastTickElapsed = position
        clock.elapsed = position

        updateActiveLyric(at: position)

        // Une écoute est comptabilisée au-delà de 50 % (ou 4 minutes).
        if !hasCountedCurrentPlay, let track = currentTrack,
           ScrobbleService.qualifies(duration: track.duration, played: accumulatedListening) {
            hasCountedCurrentPlay = true
            Task { await library.registerPlay(trackID: track.id, completion: accumulatedListening / max(1, track.duration), counted: true) }
        }
    }

    // MARK: - Commandes de lecture

    /// Démarre la lecture d'une sélection.
    /// - Parameters:
    ///   - tracks: pistes à mettre en file, dans l'ordre affiché.
    ///   - index: piste de départ dans `tracks`.
    ///   - source: origine, affichée dans la vue file d'attente.
    func play(tracks: [Track], startingAt index: Int = 0, source: QueueSource = .library) {
        guard !tracks.isEmpty else { return }
        queue.replace(with: tracks.map(\.id), source: source, startAt: index)
        queue.setShuffled(queue.isShuffled)
        loadCurrentQueueItem(autoplay: true)
    }

    func play(track: Track, source: QueueSource = .library) {
        play(tracks: [track], startingAt: 0, source: source)
    }

    func playAlbum(_ album: Album, startingAt trackID: UUID? = nil) {
        let tracks = library.tracks(ids: album.trackIDs)
        let index = trackID.flatMap { id in tracks.firstIndex { $0.id == id } } ?? 0
        play(tracks: tracks, startingAt: index, source: .album(album.title))
    }

    func togglePlayPause() {
        switch state {
        case .playing: engine.pause()
        case .paused:  engine.play()
        default:
            if currentTrack != nil { engine.play() }
            else if !queue.isEmpty { loadCurrentQueueItem(autoplay: true) }
        }
    }

    func next() {
        finishCurrentPlay(skipped: true)
        guard queue.advance(userInitiated: true) != nil else {
            engine.stop()
            currentTrack = nil
            return
        }
        loadCurrentQueueItem(autoplay: state != .paused)
    }

    /// Revient au début de la piste si l'on a dépassé 3 secondes, sinon passe
    /// à la piste précédente — convention établie des lecteurs audio.
    func previous() {
        if elapsed > 3 {
            seek(to: 0)
            return
        }
        finishCurrentPlay(skipped: true)
        guard queue.rewind() != nil else { return }
        loadCurrentQueueItem(autoplay: state != .paused)
    }

    func seek(to seconds: TimeInterval) {
        engine.seek(to: seconds)
        clock.elapsed = seconds
        lastTickElapsed = seconds
        updateActiveLyric(at: seconds)
        publishNowPlaying()
    }

    func seek(toProgress progress: Double) {
        seek(to: duration * min(1, max(0, progress)))
    }

    /// Avance ou recule de `offset` secondes.
    func skip(by offset: TimeInterval) {
        seek(to: min(max(0, elapsed + offset), max(0, duration - 0.2)))
    }

    func stop() {
        finishCurrentPlay(skipped: true)
        handoff.invalidate()
        engine.stop()
        currentTrack = nil
        clock.elapsed = 0
        clock.duration = 0
        lastTickElapsed = 0
        artwork = nil
        lyrics = .empty
        activeLyricIndex = nil
        releaseScope()
        nowPlaying.clear()
    }

    // MARK: - File d'attente

    func toggleShuffle() {
        queue.setShuffled(!queue.isShuffled)
        preferences.objectWillChange.send()
        UserDefaults.standard.set(queue.isShuffled, forKey: DefaultsKey.shuffleEnabled)
    }

    func cycleRepeatMode() {
        queue.repeatMode = queue.repeatMode.next
        UserDefaults.standard.set(queue.repeatMode.rawValue, forKey: DefaultsKey.repeatMode)
    }

    func playNext(trackIDs: [UUID]) {
        queue.playNext(trackIDs: trackIDs)
        objectWillChange.send()
    }

    func enqueue(trackIDs: [UUID]) {
        if queue.isEmpty {
            let tracks = library.tracks(ids: trackIDs)
            play(tracks: tracks, startingAt: 0, source: .userQueued)
        } else {
            queue.enqueueLast(trackIDs: trackIDs)
            objectWillChange.send()
        }
    }

    func removeFromQueue(itemID: UUID) {
        queue.remove(itemID: itemID)
        objectWillChange.send()
    }

    func moveInQueue(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        queue.move(fromOffsets: offsets, toOffset: destination)
        objectWillChange.send()
    }

    func jumpInQueue(to itemID: UUID) {
        finishCurrentPlay(skipped: true)
        guard queue.jump(to: itemID) != nil else { return }
        loadCurrentQueueItem(autoplay: true)
    }

    func clearQueue() {
        queue.clearUpcoming()
        objectWillChange.send()
    }

    /// Pistes à venir, résolues pour l'affichage.
    func upcomingTracks(limit: Int = 100) -> [(item: QueueItem, track: Track)] {
        queue.upcomingItems(limit: limit).compactMap { item in
            library.track(id: item.trackID).map { (item, $0) }
        }
    }

    // MARK: - Chargement d'une piste

    private func loadCurrentQueueItem(autoplay: Bool) {
        guard let trackID = queue.currentTrackID, let track = library.track(id: trackID) else {
            engine.stop()
            currentTrack = nil
            return
        }
        loadTrack(track, autoplay: autoplay)
    }

    private func loadTrack(_ track: Track, autoplay: Bool) {
        finishCurrentPlay(skipped: !hasCountedCurrentPlay)
        releaseScope()

        guard FileManager.default.fileExists(atPath: track.url.path) else {
            ErrorHandler.shared.report(HarmoniaError.fileNotFound(track.url), context: "PlayerViewModel")
            Task { await library.verifyFileAvailability() }
            next()
            return
        }

        // Ouvre l'accès sandbox à la racine surveillée, si nécessaire.
        if let root = track.securityScopeRoot {
            let url = URL(fileURLWithPath: root)
            BookmarkStore.shared.beginAccess(to: url)
            openedScope = url
        }

        currentTrack = track
        clock.duration = track.duration
        clock.elapsed = 0
        lastTickElapsed = 0
        accumulatedListening = 0
        hasCountedCurrentPlay = false
        playbackStartedAt = Date()

        engine.load(url: track.url,
                    replayGain: preferences.volumeNormalization ? track.replayGain : nil,
                    startAt: 0,
                    autoplay: autoplay)

        loadArtwork(for: track)
        loadLyrics(for: track)
        saveQueueState()

        if autoplay {
            Task { await scrobbler.updateNowPlaying(track: track) }
        }
    }

    /// Fournit au moteur la piste suivante pour l'enchaînement.
    private func supplyNextTrack() {
        guard let nextID = queue.peekNext(), let track = library.track(id: nextID) else { return }
        guard FileManager.default.fileExists(atPath: track.url.path) else { return }
        engine.prepareNext(url: track.url,
                           replayGain: preferences.volumeNormalization ? track.replayGain : nil)
    }

    /// Le moteur a terminé une piste : on met la file à jour sans recharger
    /// (le moteur joue déjà la suivante dans les cas gapless / fondu).
    private func handleTrackFinished() {
        finishCurrentPlay(skipped: false)

        guard let nextID = queue.advance() else {
            if queue.repeatMode == .off {
                currentTrack = nil
                artwork = nil
                lyrics = .empty
                activeLyricIndex = nil
                // Sans cette remise à zéro, la barre resterait pleine sur
                // « -0:00 » alors que plus rien n'est en lecture.
                clock.elapsed = 0
                clock.duration = 0
                lastTickElapsed = 0
                releaseScope()
                nowPlaying.clear()
            }
            return
        }

        guard let track = library.track(id: nextID) else { next(); return }

        if engine.state == .playing, engine.currentURL == track.url {
            // Enchaînement déjà assuré par le moteur : on se contente de
            // resynchroniser l'état affiché.
            currentTrack = track
            clock.duration = engine.duration
            clock.elapsed = 0
            lastTickElapsed = 0
            accumulatedListening = 0
            hasCountedCurrentPlay = false
            playbackStartedAt = Date()
            loadArtwork(for: track)
            loadLyrics(for: track)
            publishNowPlaying()
            saveQueueState()
            Task { await scrobbler.updateNowPlaying(track: track) }
        } else {
            loadTrack(track, autoplay: true)
        }
    }

    /// Clôt l'écoute courante : compteurs, scrobble, historique.
    private func finishCurrentPlay(skipped: Bool) {
        guard let track = currentTrack, let startedAt = playbackStartedAt else { return }
        let played = accumulatedListening
        playbackStartedAt = nil

        if !hasCountedCurrentPlay {
            let counted = ScrobbleService.qualifies(duration: track.duration, played: played)
            let completion = track.duration > 0 ? played / track.duration : 0
            if counted || skipped {
                Task { await library.registerPlay(trackID: track.id, completion: completion, counted: counted) }
            }
            hasCountedCurrentPlay = counted
        }
        Task { await scrobbler.scrobble(track: track, startedAt: startedAt, played: played) }
        accumulatedListening = 0
    }

    private func releaseScope() {
        if let openedScope {
            BookmarkStore.shared.endAccess(to: openedScope)
            self.openedScope = nil
        }
    }

    // MARK: - Pochette et paroles

    private func loadArtwork(for track: Track) {
        artworkTask?.cancel()
        artwork = nil
        artworkTask = Task { [weak self] in
            guard let self else { return }
            var image = await self.metadata.artwork(for: track)
            if image == nil, self.preferences.autoDownloadArtwork {
                image = await ArtworkService.shared.fetchArtwork(artist: track.displayAlbumArtist,
                                                                 album: track.album)
            }
            guard !Task.isCancelled, self.currentTrack?.id == track.id else { return }
            self.artwork = image
            self.theme.updateTint(from: image)
            self.publishNowPlaying()
            self.nowPlaying.notifyTrackChange(track, artwork: image)
        }
    }

    private func loadLyrics(for track: Track) {
        lyricsTask?.cancel()
        lyrics = .empty
        activeLyricIndex = nil
        lyricsTask = Task { [weak self] in
            guard let self else { return }
            let result = await self.metadata.lyrics(for: track)
            guard !Task.isCancelled, self.currentTrack?.id == track.id else { return }
            self.lyrics = result
        }
    }

    private func updateActiveLyric(at time: TimeInterval) {
        guard lyrics.isSynchronized else { return }
        let index = lyrics.activeIndex(at: time)
        if index != activeLyricIndex { activeLyricIndex = index }
    }

    private func publishNowPlaying() {
        nowPlaying.update(track: currentTrack, elapsed: elapsed, isPlaying: isPlaying, artwork: artwork)
        handoff.publish(track: isPlaying ? currentTrack : nil, elapsed: elapsed)
    }

    /// Reprend une lecture transmise par un autre appareil (Handoff).
    /// - Returns: `true` si la piste existe dans cette bibliothèque.
    @discardableResult
    func resume(from activity: NSUserActivity) -> Bool {
        guard let payload = HandoffPublisher.decode(activity),
              let track = library.track(id: payload.trackID) else { return false }
        play(track: track)
        if payload.elapsed > 1 { seek(to: payload.elapsed) }
        return true
    }

    // MARK: - Persistance de session

    private func saveQueueState() {
        UserDefaultsManager.setCodable(queue, forKey: "player.queueState")
    }

    /// Restaure la file de la session précédente, sans relancer la lecture.
    private func restoreQueueState() {
        if let restored = UserDefaultsManager.codable(PlayQueue.self, forKey: "player.queueState") {
            queue = restored
        }
        queue.repeatMode = RepeatMode(rawValue: UserDefaults.standard.string(forKey: DefaultsKey.repeatMode) ?? "off") ?? .off
        queue.setShuffled(UserDefaults.standard.bool(forKey: DefaultsKey.shuffleEnabled))
    }

    /// Recharge la piste courante après le chargement de la bibliothèque.
    func restoreCurrentTrackIfPossible() {
        guard currentTrack == nil,
              let trackID = queue.currentTrackID,
              let track = library.track(id: trackID) else { return }
        currentTrack = track
        clock.duration = track.duration
        loadArtwork(for: track)
        loadLyrics(for: track)
    }

    // MARK: - PlaybackCommandTarget

    var commandIsPlaying: Bool { isPlaying }
    func commandPlay() { if state != .playing { togglePlayPause() } }
    func commandPause() { if state == .playing { engine.pause() } }
    func commandTogglePlayPause() { togglePlayPause() }
    func commandNext() { next() }
    func commandPrevious() { previous() }
    func commandSeek(to seconds: TimeInterval) { seek(to: seconds) }
    func commandToggleFavorite() {
        guard let track = currentTrack else { return }
        Task {
            await library.toggleFavorite(track.id)
            if let updated = library.track(id: track.id) { currentTrack = updated }
        }
    }
}
