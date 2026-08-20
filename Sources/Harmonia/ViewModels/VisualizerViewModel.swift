import Foundation
import Combine
import SwiftUI

/// Alimente les visualisations temps réel.
///
/// Le moteur publie le spectre à la cadence du rendu audio (~40 fois par
/// seconde à 2048 échantillons). Ré-afficher SwiftUI à cette fréquence est
/// inutile et coûteux : les valeurs sont donc ré-échantillonnées en un nombre
/// fixe de bandes et publiées au plus 30 fois par seconde.
@MainActor
final class VisualizerViewModel: ObservableObject {

    /// Amplitudes normalisées (0…1), une par barre affichée.
    @Published private(set) var bands: [Float] = []
    /// Niveau global, pour les effets de pulsation.
    @Published private(set) var level: Float = 0
    @Published private(set) var peakLevel: Float = 0
    @Published var style: VisualizerStyle {
        didSet {
            preferences.visualizerStyle = style
            engine.setAnalysisEnabled(style != .off && isVisible)
        }
    }

    /// Le visualiseur est-il réellement à l'écran ? Sinon, la prise d'analyse
    /// est retirée du graphe audio pour rendre le CPU.
    @Published var isVisible = false {
        didSet { engine.setAnalysisEnabled(style != .off && isVisible) }
    }

    let bandCount: Int
    private let engine: AudioEngineService
    private let preferences: UserPreferences
    private var cancellables = Set<AnyCancellable>()
    private var sampleRate: Float = 44_100
    private var bandRanges: [Range<Int>] = []
    private var lastBinCount = 0

    init(engine: AudioEngineService, preferences: UserPreferences, bandCount: Int = 48) {
        self.engine = engine
        self.preferences = preferences
        self.bandCount = bandCount
        self.style = preferences.visualizerStyle
        self.bands = Array(repeating: 0, count: bandCount)

        engine.spectrum
            .throttle(for: .milliseconds(33), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] bins in self?.consume(bins) }
            .store(in: &cancellables)

        engine.levels
            .throttle(for: .milliseconds(50), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] values in
                guard let self else { return }
                // Conversion dBFS → 0…1 sur une plage utile de 60 dB.
                self.level = max(0, min(1, (values.rms + 60) / 60))
                self.peakLevel = max(0, min(1, values.peak))
            }
            .store(in: &cancellables)
    }

    /// Regroupe les bins FFT en bandes logarithmiques.
    private func consume(_ bins: [Float]) {
        guard !bins.isEmpty else {
            if bands.contains(where: { $0 > 0.001 }) {
                bands = Array(repeating: 0, count: bandCount)
            }
            return
        }

        if bins.count != lastBinCount {
            lastBinCount = bins.count
            bandRanges = AudioUtilities.logarithmicBandRanges(binCount: bins.count,
                                                              sampleRate: sampleRate,
                                                              bandCount: bandCount)
        }
        guard !bandRanges.isEmpty else { return }

        var result = [Float](repeating: 0, count: bandCount)
        for (index, range) in bandRanges.enumerated() where index < bandCount {
            let clamped = range.clamped(to: 0..<bins.count)
            guard !clamped.isEmpty else { continue }
            // Maximum plutôt que moyenne : une bande large diluerait les pics
            // et le spectre paraîtrait plat dans les aigus.
            var peak: Float = 0
            for bin in clamped { peak = max(peak, bins[bin]) }
            result[index] = peak
        }
        bands = result
    }

    /// Hauteur d'une barre, avec une légère accentuation des extrêmes pour
    /// compenser la perte d'énergie naturelle dans les hautes fréquences.
    func normalizedHeight(at index: Int) -> CGFloat {
        guard bands.indices.contains(index) else { return 0 }
        let tilt = 1.0 + Float(index) / Float(max(1, bandCount)) * 0.35
        return CGFloat(min(1, bands[index] * tilt))
    }

    /// Couleur d'une barre : dégradé de l'accent vers une teinte chaude.
    func color(at index: Int, accent: Color) -> Color {
        let fraction = Double(index) / Double(max(1, bandCount - 1))
        return accent.opacity(0.55 + 0.45 * (1 - fraction))
    }
}
