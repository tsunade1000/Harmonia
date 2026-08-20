import Foundation
import Combine

/// Pilotage de l'égaliseur 10 bandes et de ses préréglages.
///
/// Les gains sont appliqués au moteur en continu pendant le glissement des
/// curseurs (l'`AVAudioUnitEQ` interpole en interne, il n'y a pas de clic),
/// mais l'enregistrement dans les préférences est amorti.
@MainActor
final class EqualizerViewModel: ObservableObject {

    @Published var isEnabled: Bool {
        didSet {
            engine.setEqualizerEnabled(isEnabled)
            UserDefaults.standard.set(isEnabled, forKey: DefaultsKey.equalizerEnabled)
        }
    }

    @Published var gains: [Float] {
        didSet { applyToEngine() }
    }

    @Published var preamp: Float {
        didSet { applyToEngine() }
    }

    @Published private(set) var presets: [EqualizerPreset]
    @Published private(set) var currentPresetName: String

    let frequencies = AudioUtilities.equalizerFrequencies
    private let engine: AudioEngineService
    private var persistTask: Task<Void, Never>?

    init(engine: AudioEngineService) {
        self.engine = engine
        let defaults = UserDefaults.standard

        let storedGains = (defaults.array(forKey: DefaultsKey.equalizerGains) as? [Double])?
            .map(Float.init)
        self.gains = storedGains?.count == EqualizerPreset.bandCount
            ? storedGains!
            : Array(repeating: 0, count: EqualizerPreset.bandCount)
        self.preamp = defaults.object(forKey: DefaultsKey.equalizerPreamp) as? Float ?? 0
        self.isEnabled = defaults.bool(forKey: DefaultsKey.equalizerEnabled)
        self.currentPresetName = defaults.string(forKey: DefaultsKey.equalizerPresetName) ?? "Flat"

        let custom = UserDefaultsManager.codable([EqualizerPreset].self,
                                                 forKey: DefaultsKey.equalizerCustomPresets) ?? []
        self.presets = EqualizerPreset.builtIns + custom

        engine.setEqualizerEnabled(isEnabled)
        engine.setEqualizerGains(gains, preamp: preamp)
    }

    // MARK: - Application

    private func applyToEngine() {
        engine.setEqualizerGains(gains, preamp: preamp)
        schedulePersist()
    }

    /// Enregistre au plus une fois toutes les 400 ms.
    private func schedulePersist() {
        persistTask?.cancel()
        persistTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard let self, !Task.isCancelled else { return }
            UserDefaults.standard.set(self.gains.map(Double.init), forKey: DefaultsKey.equalizerGains)
            UserDefaults.standard.set(self.preamp, forKey: DefaultsKey.equalizerPreamp)
        }
    }

    // MARK: - Bandes

    func setGain(_ value: Float, at index: Int) {
        guard gains.indices.contains(index) else { return }
        gains[index] = min(max(value, EqualizerPreset.gainRange.lowerBound),
                           EqualizerPreset.gainRange.upperBound)
        markAsCustomIfNeeded()
    }

    func reset() {
        apply(preset: .flat)
    }

    /// Toute modification manuelle bascule le nom affiché sur « Personnalisé ».
    private func markAsCustomIfNeeded() {
        guard let preset = presets.first(where: { $0.name == currentPresetName }) else { return }
        if preset.gains != gains || preset.preamp != preamp {
            currentPresetName = "Custom"
            UserDefaults.standard.set(currentPresetName, forKey: DefaultsKey.equalizerPresetName)
        }
    }

    // MARK: - Préréglages

    func apply(preset: EqualizerPreset) {
        gains = preset.gains
        preamp = preset.preamp
        currentPresetName = preset.name
        UserDefaults.standard.set(preset.name, forKey: DefaultsKey.equalizerPresetName)
        if !isEnabled { isEnabled = true }
    }

    /// Enregistre les réglages courants comme nouveau préréglage utilisateur.
    @discardableResult
    func saveCurrentAsPreset(named name: String) -> EqualizerPreset {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "eq.preset.untitled".localized : trimmed
        let preset = EqualizerPreset(name: finalName, gains: gains, preamp: preamp, isBuiltIn: false)

        // Remplace un préréglage utilisateur de même nom plutôt que d'empiler.
        presets.removeAll { !$0.isBuiltIn && $0.name == finalName }
        presets.append(preset)
        currentPresetName = finalName
        persistCustomPresets()
        return preset
    }

    func delete(preset: EqualizerPreset) {
        guard !preset.isBuiltIn else { return }
        presets.removeAll { $0.id == preset.id }
        if currentPresetName == preset.name { apply(preset: .flat) }
        persistCustomPresets()
    }

    private func persistCustomPresets() {
        let custom = presets.filter { !$0.isBuiltIn }
        UserDefaultsManager.setCodable(custom, forKey: DefaultsKey.equalizerCustomPresets)
        UserDefaults.standard.set(currentPresetName, forKey: DefaultsKey.equalizerPresetName)
    }

    // MARK: - Affichage

    /// Étiquette courte d'une fréquence : « 32 », « 1 k », « 16 k ».
    func label(for frequency: Float) -> String {
        frequency >= 1000
            ? "\(Int(frequency / 1000)) k"
            : "\(Int(frequency))"
    }

    /// Points de la courbe de réponse, interpolés pour l'affichage.
    ///
    /// Interpolation de Catmull-Rom : elle passe exactement par chaque point de
    /// contrôle (contrairement à une Bézier) tout en restant lisse, ce qui est
    /// indispensable pour que la courbe corresponde visuellement aux curseurs.
    func responseCurve(sampleCount: Int = 120) -> [Float] {
        guard gains.count >= 2, sampleCount > 1 else { return gains }
        var curve: [Float] = []
        curve.reserveCapacity(sampleCount)

        for step in 0..<sampleCount {
            let position = Float(step) / Float(sampleCount - 1) * Float(gains.count - 1)
            let index = Int(position)
            let t = position - Float(index)

            let p0 = gains[max(0, index - 1)]
            let p1 = gains[index]
            let p2 = gains[min(gains.count - 1, index + 1)]
            let p3 = gains[min(gains.count - 1, index + 2)]

            let value = 0.5 * ((2 * p1)
                + (-p0 + p2) * t
                + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t * t
                + (-p0 + 3 * p1 - 3 * p2 + p3) * t * t * t)
            curve.append(value + preamp * 0.25)
        }
        return curve
    }
}
