import Foundation
import AVFoundation
import CoreAudio
import Combine
import Accelerate

/// État de lecture exposé à l'interface.
enum PlaybackState: String, Sendable {
    case idle, loading, playing, paused, stopped

    var isActive: Bool { self == .playing || self == .paused }
}

/// Moteur de lecture audio.
///
/// ## Pourquoi `AVAudioEngine` plutôt qu'`AVPlayer`
/// `AVPlayer` ne donne accès ni au flux PCM (donc ni égaliseur, ni analyse
/// spectrale) ni à un contrôle d'échéancier assez fin pour un enchaînement
/// sans blanc. `AVAudioEngine` fournit les deux, au prix d'une gestion
/// explicite du graphe.
///
/// ## Graphe
/// ```
///   playerA ─► gainA ─┐
///                     ├─► preMixer ─► égaliseur ─► mixer principal ─► sortie
///   playerB ─► gainB ─┘                    │
///                                          └─► prise d'analyse (spectre / niveaux)
/// ```
/// Deux nœuds de lecture permettent le fondu enchaîné : pendant que A s'éteint,
/// B monte. Hors fondu, un seul nœud est actif et le second reste silencieux.
///
/// ## Concurrence
/// Toutes les mutations du graphe passent par `engineQueue` (file série). Les
/// valeurs publiées sont republiées sur la file principale par `PlayerViewModel`.
final class AudioEngineService: @unchecked Sendable {

    // MARK: - Publications

    /// La piste courante est arrivée à son terme naturellement.
    let didFinishTrack = PassthroughSubject<Void, Never>()
    /// Le moteur entre dans la fenêtre de fondu / de préchargement : il faut
    /// lui fournir la piste suivante.
    let needsNextTrack = PassthroughSubject<Void, Never>()
    /// Spectre normalisé (0…1), publié à la cadence du rendu audio.
    let spectrum = PassthroughSubject<[Float], Never>()
    /// Niveaux (RMS, crête) en dBFS et linéaire.
    let levels = PassthroughSubject<(rms: Float, peak: Float), Never>()
    /// Changements d'état.
    let stateChanged = CurrentValueSubject<PlaybackState, Never>(.idle)

    // MARK: - Réglages

    /// Volume perceptuel 0…1 appliqué au mixer principal.
    var volume: Float = 0.7 {
        didSet { engineQueue.async { self.applyMasterVolume() } }
    }
    var isMuted: Bool = false {
        didSet { engineQueue.async { self.applyMasterVolume() } }
    }
    /// Enchaînement sans blanc lorsque les formats sont compatibles.
    var gaplessEnabled: Bool = true
    /// Fondu enchaîné ; incompatible avec le gapless, qui a la priorité si les
    /// deux sont actifs et que les pistes s'enchaînent dans le même album.
    var crossfadeEnabled: Bool = false
    var crossfadeDuration: TimeInterval = 4.0
    /// Normalisation du volume à partir des tags ReplayGain.
    var normalizationEnabled: Bool = false
    /// Niveau cible de la normalisation, en LUFS approximés (dB).
    var normalizationTarget: Float = -14

    // MARK: - État

    private(set) var state: PlaybackState = .idle {
        didSet { if oldValue != state { stateChanged.send(state) } }
    }
    /// Durée de la piste courante, en secondes.
    private(set) var duration: TimeInterval = 0
    private(set) var currentURL: URL?

    // MARK: - Graphe

    private let engine = AVAudioEngine()
    private let preMixer = AVAudioMixerNode()
    private let equalizer = AVAudioUnitEQ(numberOfBands: EqualizerPreset.bandCount)
    private var slots: [PlayerSlot] = []
    /// Index du nœud qui joue actuellement.
    private var activeSlot = 0

    private let engineQueue = DispatchQueue(label: "com.harmonia.audio-engine", qos: .userInitiated)
    private let analyzer = SpectrumAnalyzer(fftSize: 2048)
    private var crossfadeTimer: DispatchSourceTimer?
    private var progressTimer: DispatchSourceTimer?
    private var didRequestNext = false
    private var isTapInstalled = false
    /// Sérialise l'accès à l'horloge de lecture depuis le thread principal.
    private let clockLock = NSLock()
    private var clockSnapshot: (elapsed: TimeInterval, sampleRate: Double) = (0, 44_100)

    // MARK: - Cycle de vie

    init() {
        configureGraph()
        observeConfigurationChanges()
    }

    deinit {
        progressTimer?.cancel()
        crossfadeTimer?.cancel()
        if isTapInstalled { engine.mainMixerNode.removeTap(onBus: 0) }
        engine.stop()
    }

    private func configureGraph() {
        engine.attach(preMixer)
        engine.attach(equalizer)

        for _ in 0..<2 {
            let slot = PlayerSlot()
            engine.attach(slot.player)
            engine.attach(slot.gain)
            engine.connect(slot.player, to: slot.gain, format: nil)
            engine.connect(slot.gain, to: preMixer, format: nil)
            slots.append(slot)
        }

        engine.connect(preMixer, to: equalizer, format: nil)
        engine.connect(equalizer, to: engine.mainMixerNode, format: nil)

        configureEqualizerBands()
        applyMasterVolume()
        installAnalysisTap()
        engine.prepare()
    }

    /// Assigne les fréquences centrales et la forme de filtre de chaque bande.
    ///
    /// Les bandes extrêmes utilisent un filtre en plateau (*shelf*) : un filtre
    /// paramétrique à 32 Hz ou 16 kHz laisserait respectivement le grave
    /// profond et l'extrême aigu inchangés, ce qui ne correspond pas à ce que
    /// l'utilisateur attend des curseurs d'extrémité.
    private func configureEqualizerBands() {
        let frequencies = AudioUtilities.equalizerFrequencies
        for (index, band) in equalizer.bands.enumerated() where index < frequencies.count {
            band.frequency = frequencies[index]
            band.bypass = false
            band.gain = 0
            switch index {
            case 0:
                band.filterType = .lowShelf
            case frequencies.count - 1:
                band.filterType = .highShelf
            default:
                band.filterType = .parametric
                band.bandwidth = 0.9      // ≈ 1 octave
            }
        }
        equalizer.globalGain = 0
        equalizer.bypass = true
    }

    /// Redémarre le graphe quand la sortie audio change (casque branché,
    /// bascule AirPlay, changement de fréquence d'échantillonnage).
    private func observeConfigurationChanges() {
        NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.engineQueue.async {
                Log.audio.notice("Configuration audio modifiée — redémarrage du graphe")
                let wasPlaying = self.state == .playing
                let position = self.currentElapsed
                self.reinstallTapIfNeeded()
                try? self.startEngineIfNeeded()
                if wasPlaying, let url = self.currentURL {
                    try? self.loadInternal(url: url, replayGain: self.slots[self.activeSlot].replayGainDB, startAt: position)
                    self.playInternal()
                }
            }
        }
    }

    // MARK: - Chargement et lecture

    /// Charge un fichier et le prépare à la lecture.
    ///
    /// - Parameters:
    ///   - url: fichier audio. L'accès sécurisé doit déjà être ouvert par l'appelant.
    ///   - replayGain: gain ReplayGain de la piste, en dB (`nil` si inconnu).
    ///   - startAt: position de départ, en secondes.
    ///   - autoplay: démarre immédiatement.
    func load(url: URL, replayGain: Float?, startAt: TimeInterval = 0, autoplay: Bool = true) {
        engineQueue.async {
            do {
                try self.loadInternal(url: url, replayGain: replayGain, startAt: startAt)
                if autoplay { self.playInternal() } else { self.state = .paused }
            } catch {
                self.state = .idle
                ErrorHandler.shared.report(error, context: "AudioEngineService.load")
            }
        }
    }

    private func loadInternal(url: URL, replayGain: Float?, startAt: TimeInterval) throws {
        stopAllSlots()
        crossfadeTimer?.cancel(); crossfadeTimer = nil
        didRequestNext = false
        state = .loading

        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            throw HarmoniaError.decodingFailed("\(url.lastPathComponent) — \(error.localizedDescription)")
        }

        let slot = slots[activeSlot]
        try reconnect(slot: slot, to: file.processingFormat)
        slot.replayGainDB = replayGain
        slot.crossfadeGain = 1.0
        applyGain(to: slot)

        duration = Double(file.length) / file.processingFormat.sampleRate
        currentURL = url

        try startEngineIfNeeded()
        let slotIndex = activeSlot
        try slot.schedule(file: file, from: startAt) { [weak self] token in
            self?.engineQueue.async { self?.handleSegmentCompletion(slotIndex: slotIndex, token: token) }
        }
        updateClock()
        startProgressTimer()
        Log.audio.info("Chargé \(url.lastPathComponent, privacy: .public) — \(self.duration, format: .fixed(precision: 1)) s")
    }

    /// Reconnecte un nœud de lecture au format du fichier.
    ///
    /// Nécessaire à chaque changement de fréquence d'échantillonnage : un nœud
    /// connecté en 44,1 kHz ne peut pas jouer un fichier 96 kHz sans passer par
    /// une reconnexion (le mixer se charge ensuite de la conversion).
    private func reconnect(slot: PlayerSlot, to format: AVAudioFormat) throws {
        guard slot.currentFormat != format else { return }
        engine.disconnectNodeOutput(slot.player)
        engine.connect(slot.player, to: slot.gain, format: format)
        slot.currentFormat = format
    }

    private func startEngineIfNeeded() throws {
        guard !engine.isRunning else { return }
        do {
            try engine.start()
        } catch {
            throw HarmoniaError.audioEngineFailure(error.localizedDescription)
        }
    }

    func play() { engineQueue.async { self.playInternal() } }

    private func playInternal() {
        guard currentURL != nil else { return }
        do {
            try startEngineIfNeeded()
            slots[activeSlot].player.play()
            state = .playing
            startProgressTimer()
        } catch {
            ErrorHandler.shared.report(error, context: "AudioEngineService.play")
        }
    }

    func pause() {
        engineQueue.async {
            guard self.state == .playing else { return }
            self.slots[self.activeSlot].player.pause()
            self.state = .paused
            self.progressTimer?.cancel(); self.progressTimer = nil
        }
    }

    func togglePlayPause() {
        engineQueue.async {
            if self.state == .playing { self.slots[self.activeSlot].player.pause(); self.state = .paused }
            else if self.state == .paused { self.playInternal() }
        }
    }

    func stop() {
        engineQueue.async {
            self.stopAllSlots()
            self.crossfadeTimer?.cancel(); self.crossfadeTimer = nil
            self.progressTimer?.cancel(); self.progressTimer = nil
            self.currentURL = nil
            self.duration = 0
            self.setClock(elapsed: 0, sampleRate: 44_100)
            self.state = .stopped
            self.analyzer?.reset()
            self.spectrum.send([])
        }
    }

    /// Repositionne la lecture. Réordonnance le fichier depuis la nouvelle image.
    func seek(to seconds: TimeInterval) {
        engineQueue.async {
            guard let url = self.currentURL else { return }
            let wasPlaying = self.state == .playing
            let target = max(0, min(seconds, self.duration - 0.05))
            do {
                try self.loadInternal(url: url, replayGain: self.slots[self.activeSlot].replayGainDB, startAt: target)
                if wasPlaying { self.playInternal() } else { self.state = .paused }
            } catch {
                ErrorHandler.shared.report(error, context: "AudioEngineService.seek")
            }
        }
    }

    // MARK: - Enchaînement

    /// Fournit la piste suivante en réponse à `needsNextTrack`.
    ///
    /// - Si le gapless est possible (même format, pas de fondu demandé), le
    ///   fichier est mis en file sur le **même** nœud : le matériel enchaîne
    ///   sans la moindre discontinuité.
    /// - Sinon, le fichier est préparé sur le nœud libre et un fondu enchaîné
    ///   à puissance constante est armé.
    func prepareNext(url: URL, replayGain: Float?) {
        engineQueue.async {
            do {
                let file = try AVAudioFile(forReading: url)
                let activeFormat = self.slots[self.activeSlot].currentFormat

                if self.gaplessEnabled && !self.crossfadeEnabled && file.processingFormat == activeFormat {
                    try self.scheduleGapless(file: file, url: url, replayGain: replayGain)
                } else if self.crossfadeEnabled {
                    try self.beginCrossfade(file: file, url: url, replayGain: replayGain)
                } else {
                    // Ni gapless possible ni fondu : la piste suivante sera
                    // chargée normalement à la fin de la piste courante.
                    self.pendingNext = (url, replayGain)
                }
            } catch {
                ErrorHandler.shared.report(error, context: "AudioEngineService.prepareNext")
            }
        }
    }

    private var pendingNext: (url: URL, replayGain: Float?)?

    private func scheduleGapless(file: AVAudioFile, url: URL, replayGain: Float?) throws {
        let slot = slots[activeSlot]
        slot.queuedURL = url
        slot.queuedReplayGainDB = replayGain
        let slotIndex = activeSlot
        try slot.schedule(file: file, from: 0) { [weak self] token in
            self?.engineQueue.async { self?.handleSegmentCompletion(slotIndex: slotIndex, token: token) }
        }
        Log.audio.debug("Enchaînement sans blanc programmé : \(url.lastPathComponent, privacy: .public)")
    }

    private func beginCrossfade(file: AVAudioFile, url: URL, replayGain: Float?) throws {
        let incomingIndex = (activeSlot + 1) % slots.count
        let incoming = slots[incomingIndex]
        let outgoing = slots[activeSlot]

        incoming.reset()
        try reconnect(slot: incoming, to: file.processingFormat)
        incoming.replayGainDB = replayGain
        incoming.crossfadeGain = 0
        applyGain(to: incoming)
        try incoming.schedule(file: file, from: 0) { [weak self] token in
            self?.engineQueue.async { self?.handleSegmentCompletion(slotIndex: incomingIndex, token: token) }
        }
        incoming.player.play()

        let newDuration = Double(file.length) / file.processingFormat.sampleRate
        runCrossfade(from: outgoing, to: incoming, incomingIndex: incomingIndex,
                     url: url, newDuration: newDuration)
    }

    /// Rampe de fondu à ~60 Hz sur `crossfadeDuration`.
    private func runCrossfade(from outgoing: PlayerSlot,
                              to incoming: PlayerSlot,
                              incomingIndex: Int,
                              url: URL,
                              newDuration: TimeInterval) {
        crossfadeTimer?.cancel()
        let tick: TimeInterval = 1.0 / 60.0
        let steps = max(1, Int(crossfadeDuration / tick))
        var step = 0

        let timer = DispatchSource.makeTimerSource(queue: engineQueue)
        timer.schedule(deadline: .now(), repeating: tick)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            step += 1
            let progress = Float(step) / Float(steps)
            let gains = AudioUtilities.equalPowerCrossfade(progress: progress)
            outgoing.crossfadeGain = gains.out
            incoming.crossfadeGain = gains.in
            self.applyGain(to: outgoing)
            self.applyGain(to: incoming)

            guard step >= steps else { return }
            self.crossfadeTimer?.cancel()
            self.crossfadeTimer = nil
            outgoing.reset()
            self.applyGain(to: outgoing)      // le nœud repart à gain plein
            self.activeSlot = incomingIndex
            self.currentURL = url
            self.duration = newDuration
            self.didRequestNext = false
            self.didFinishTrack.send()
        }
        crossfadeTimer = timer
        timer.resume()
    }

    /// Appelé quand un segment programmé a fini d'être **restitué**
    /// (`.dataPlayedBack`), c'est-à-dire réellement sorti par le matériel.
    private func handleSegmentCompletion(slotIndex: Int, token: Int) {
        guard slotIndex == activeSlot, state == .playing || state == .paused else { return }
        let slot = slots[activeSlot]
        // Rappel issu d'une programmation antérieure à un arrêt : sans effet.
        guard token == slot.generation else { return }
        slot.pendingSegments = max(0, slot.pendingSegments - 1)

        if let queuedURL = slot.queuedURL, slot.pendingSegments > 0 {
            // Cas gapless : le nœud enchaîne déjà sur le segment suivant.
            currentURL = queuedURL
            slot.replayGainDB = slot.queuedReplayGainDB
            applyGain(to: slot)
            slot.queuedURL = nil
            slot.queuedReplayGainDB = nil
            if let file = try? AVAudioFile(forReading: queuedURL) {
                duration = Double(file.length) / file.processingFormat.sampleRate
            }
            slot.resetClockBase()
            didRequestNext = false
            didFinishTrack.send()
            return
        }

        guard slot.pendingSegments == 0 else { return }

        if let pending = pendingNext {
            pendingNext = nil
            do {
                try loadInternal(url: pending.url, replayGain: pending.replayGain, startAt: 0)
                playInternal()
                didFinishTrack.send()
            } catch {
                ErrorHandler.shared.report(error, context: "AudioEngineService.next")
            }
            return
        }

        state = .stopped
        progressTimer?.cancel(); progressTimer = nil
        didFinishTrack.send()
    }

    // MARK: - Horloge

    /// Position de lecture courante, en secondes. Lecture sans verrou coûteux
    /// depuis le thread principal grâce à l'instantané protégé.
    var currentElapsed: TimeInterval {
        clockLock.lock(); defer { clockLock.unlock() }
        return clockSnapshot.elapsed
    }

    private func setClock(elapsed: TimeInterval, sampleRate: Double) {
        clockLock.lock()
        clockSnapshot = (elapsed, sampleRate)
        clockLock.unlock()
    }

    private func updateClock() {
        let slot = slots[activeSlot]
        let sampleRate = slot.currentFormat?.sampleRate ?? 44_100
        setClock(elapsed: slot.elapsed(sampleRate: sampleRate), sampleRate: sampleRate)
    }

    /// Timer de progression : met à jour l'horloge et déclenche la demande de
    /// piste suivante au bon moment (fenêtre de fondu ou pré-chargement gapless).
    private func startProgressTimer() {
        progressTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: engineQueue)
        timer.schedule(deadline: .now(), repeating: 0.05)
        timer.setEventHandler { [weak self] in
            guard let self, self.state == .playing else { return }
            self.updateClock()

            let remaining = self.duration - self.currentElapsed
            let lead = self.crossfadeEnabled ? self.crossfadeDuration : 2.0
            if !self.didRequestNext, remaining > 0, remaining <= lead {
                self.didRequestNext = true
                self.needsNextTrack.send()
            }
        }
        progressTimer = timer
        timer.resume()
    }

    // MARK: - Gain

    private func applyMasterVolume() {
        engine.mainMixerNode.outputVolume = isMuted ? 0 : AudioUtilities.perceptualVolume(fromSlider: volume)
    }

    /// Gain d'un nœud = fondu × ReplayGain (si la normalisation est active).
    private func applyGain(to slot: PlayerSlot) {
        var factor = slot.crossfadeGain
        if normalizationEnabled, let gainDB = slot.replayGainDB {
            // On borne à +6 dB : un ReplayGain aberrant ne doit pas saturer.
            let clamped = min(max(gainDB + (normalizationTarget + 14), -12), 6)
            factor *= AudioUtilities.decibelsToLinear(clamped)
        }
        slot.gain.outputVolume = min(factor, 4.0)
    }

    /// Réapplique la normalisation après un changement de réglage.
    func refreshNormalization() {
        engineQueue.async { self.slots.forEach(self.applyGain) }
    }

    // MARK: - Égaliseur

    func setEqualizerEnabled(_ enabled: Bool) {
        engineQueue.async { self.equalizer.bypass = !enabled }
    }

    func setEqualizerGains(_ gains: [Float], preamp: Float) {
        engineQueue.async {
            for (index, band) in self.equalizer.bands.enumerated() where index < gains.count {
                band.gain = min(max(gains[index], EqualizerPreset.gainRange.lowerBound),
                                EqualizerPreset.gainRange.upperBound)
            }
            self.equalizer.globalGain = min(max(preamp, EqualizerPreset.preampRange.lowerBound),
                                            EqualizerPreset.preampRange.upperBound)
        }
    }

    func setBandGain(_ gain: Float, at index: Int) {
        engineQueue.async {
            guard self.equalizer.bands.indices.contains(index) else { return }
            self.equalizer.bands[index].gain = min(max(gain, EqualizerPreset.gainRange.lowerBound),
                                                   EqualizerPreset.gainRange.upperBound)
        }
    }

    // MARK: - Sortie audio

    /// Dirige la lecture vers un périphérique de sortie donné.
    ///
    /// `AVAudioEngine` n'expose pas de sélecteur AirPlay ; on agit sur l'unité
    /// audio du nœud de sortie, ce qui couvre indifféremment AirPlay, le
    /// Bluetooth et les interfaces externes. Le changement exige un arrêt du
    /// graphe : la position de lecture est donc mémorisée puis restaurée.
    ///
    /// - Parameter deviceID: `nil` rend la main à la sortie système par défaut.
    func setOutputDevice(_ deviceID: AudioDeviceID?) {
        engineQueue.async {
            let wasPlaying = self.state == .playing
            let position = self.currentElapsed
            let url = self.currentURL
            let replayGain = self.slots[self.activeSlot].replayGainDB

            self.stopAllSlots()
            if self.engine.isRunning { self.engine.stop() }

            do {
                let unit = self.engine.outputNode.auAudioUnit
                if let deviceID {
                    try unit.setDeviceID(deviceID)
                } else if let defaultID = AudioDeviceService.defaultOutputDeviceID() {
                    try unit.setDeviceID(defaultID)
                }
            } catch {
                ErrorHandler.shared.report(
                    HarmoniaError.audioEngineFailure(error.localizedDescription),
                    context: "AudioEngineService.setOutputDevice")
            }

            // Le format de sortie change avec le périphérique : la prise
            // d'analyse doit être réinstallée sur le nouveau format.
            self.reinstallTapIfNeeded()
            self.engine.prepare()

            guard let url else {
                try? self.startEngineIfNeeded()
                return
            }
            do {
                try self.loadInternal(url: url, replayGain: replayGain, startAt: position)
                if wasPlaying { self.playInternal() } else { self.state = .paused }
            } catch {
                ErrorHandler.shared.report(error, context: "AudioEngineService.setOutputDevice")
            }
        }
    }

    // MARK: - Analyse temps réel

    private func installAnalysisTap() {
        guard !isTapInstalled else { return }
        let mixer = engine.mainMixerNode
        let format = mixer.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { return }

        mixer.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            // Exécuté sur le thread de rendu : aucune allocation, aucun verrou
            // bloquant, aucune remontée synchrone vers l'interface.
            let rms = AudioUtilities.rmsLevel(of: buffer)
            let peak = AudioUtilities.peakLevel(of: buffer)
            self.levels.send((rms, peak))
            if let bins = self.analyzer?.process(buffer: buffer) {
                self.spectrum.send(bins)
            }
        }
        isTapInstalled = true
    }

    private func reinstallTapIfNeeded() {
        if isTapInstalled {
            engine.mainMixerNode.removeTap(onBus: 0)
            isTapInstalled = false
        }
        installAnalysisTap()
    }

    /// Désactive l'analyse quand aucun visualiseur n'est affiché : la prise
    /// coûte quelques pourcents de CPU inutiles sinon.
    func setAnalysisEnabled(_ enabled: Bool) {
        engineQueue.async {
            if enabled { self.installAnalysisTap() }
            else if self.isTapInstalled {
                self.engine.mainMixerNode.removeTap(onBus: 0)
                self.isTapInstalled = false
                self.spectrum.send([])
            }
        }
    }

    private func stopAllSlots() {
        slots.forEach { $0.reset() }
    }
}

// MARK: - Nœud de lecture

/// Un « emplacement » de lecture : nœud, gain associé et comptabilité des
/// segments programmés.
private final class PlayerSlot {
    let player = AVAudioPlayerNode()
    let gain = AVAudioMixerNode()

    var currentFormat: AVAudioFormat?
    var replayGainDB: Float?
    var queuedURL: URL?
    var queuedReplayGainDB: Float?
    var crossfadeGain: Float = 1
    /// Nombre de segments programmés et non encore restitués.
    var pendingSegments: Int = 0
    /// Incrémentée à chaque arrêt du nœud.
    ///
    /// `AVAudioPlayerNode.stop()` déclenche les rappels d'achèvement des
    /// segments jamais restitués. Sans ce jeton, un rappel tardif issu de la
    /// piste précédente décrémenterait le compteur de la piste suivante et
    /// provoquerait un saut de piste apparemment aléatoire.
    private(set) var generation: Int = 0
    /// Décalage, en images, correspondant au point de départ demandé.
    private var startFrameOffset: AVAudioFramePosition = 0
    /// Base de l'horloge du nœud au moment de la programmation.
    private var clockBase: AVAudioFramePosition?

    /// Arrête le nœud et invalide les rappels encore en vol.
    func reset() {
        player.stop()
        pendingSegments = 0
        queuedURL = nil
        queuedReplayGainDB = nil
        crossfadeGain = 1
        clockBase = nil
        startFrameOffset = 0
        generation &+= 1
    }

    /// Programme un fichier à partir de `startTime`.
    ///
    /// `scheduleSegment` est préféré à `scheduleFile` car il accepte un point
    /// de départ — indispensable pour le déplacement dans la piste.
    ///
    /// - Parameter completion: reçoit la génération en vigueur au moment de la
    ///   programmation, afin que l'appelant écarte les rappels périmés.
    func schedule(file: AVAudioFile, from startTime: TimeInterval,
                  completion: @escaping (Int) -> Void) throws {
        let sampleRate = file.processingFormat.sampleRate
        let startFrame = AVAudioFramePosition(max(0, startTime) * sampleRate)
        let remaining = AVAudioFrameCount(max(0, file.length - startFrame))
        guard remaining > 0 else { throw HarmoniaError.decodingFailed(file.url.lastPathComponent) }

        if pendingSegments == 0 {
            startFrameOffset = startFrame
            clockBase = nil
        }
        pendingSegments += 1

        let token = generation
        player.scheduleSegment(file,
                               startingFrame: startFrame,
                               frameCount: remaining,
                               at: nil,
                               completionCallbackType: .dataPlayedBack) { _ in
            completion(token)
        }
    }

    /// Position écoulée, en secondes, dans le segment courant.
    func elapsed(sampleRate: Double) -> TimeInterval {
        guard let nodeTime = player.lastRenderTime,
              let playerTime = player.playerTime(forNodeTime: nodeTime) else {
            return Double(startFrameOffset) / sampleRate
        }
        if clockBase == nil { clockBase = 0 }
        let base = clockBase ?? 0
        let frames = max(0, playerTime.sampleTime - base)
        return Double(startFrameOffset + frames) / playerTime.sampleRate
    }

    /// Réinitialise la base après un enchaînement gapless : le nœud continue
    /// de tourner, mais la nouvelle piste repart de zéro.
    func resetClockBase() {
        if let nodeTime = player.lastRenderTime,
           let playerTime = player.playerTime(forNodeTime: nodeTime) {
            clockBase = playerTime.sampleTime
        } else {
            clockBase = nil
        }
        startFrameOffset = 0
    }
}
