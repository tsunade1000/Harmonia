import Foundation

/// Réglage d'égaliseur : préamplification + 10 gains de bande, en dB.
struct EqualizerPreset: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var name: String
    /// Un gain par bande, dans l'ordre de `AudioUtilities.equalizerFrequencies`.
    var gains: [Float]
    /// Préamplification globale, en dB (-12…+12).
    var preamp: Float
    /// Les préréglages fournis ne sont pas modifiables ni supprimables.
    var isBuiltIn: Bool

    static let bandCount = 10
    static let gainRange: ClosedRange<Float> = -12...12
    static let preampRange: ClosedRange<Float> = -12...12

    init(id: UUID = UUID(), name: String, gains: [Float], preamp: Float = 0, isBuiltIn: Bool = false) {
        self.id = id
        self.name = name
        // Normalise systématiquement à 10 bandes : un préréglage importé
        // incomplet ne doit pas faire planter le moteur.
        var normalized = gains
        if normalized.count < Self.bandCount {
            normalized += Array(repeating: 0, count: Self.bandCount - normalized.count)
        }
        self.gains = Array(normalized.prefix(Self.bandCount)).map {
            min(max($0, Self.gainRange.lowerBound), Self.gainRange.upperBound)
        }
        self.preamp = min(max(preamp, Self.preampRange.lowerBound), Self.preampRange.upperBound)
        self.isBuiltIn = isBuiltIn
    }

    var localizedName: String {
        isBuiltIn ? "eq.preset.\(name.lowercased())".localized : name
    }

    // MARK: - Préréglages fournis
    //
    // Les courbes suivent les conventions habituelles (creux médiums pour le
    // « Rock », bosse 60-250 Hz pour le « Bass Boost »…), bornées à ±8 dB pour
    // éviter l'écrêtage une fois cumulées avec la préamplification.

    static let flat        = EqualizerPreset(name: "Flat", gains: Array(repeating: 0, count: 10), isBuiltIn: true)
    static let rock        = EqualizerPreset(name: "Rock", gains: [5, 4, 2.5, 0, -1.5, -1, 1.5, 3.5, 4.5, 5], preamp: -2, isBuiltIn: true)
    static let pop         = EqualizerPreset(name: "Pop", gains: [-1.5, -1, 0, 2, 4, 4, 2, 0, -1, -1.5], preamp: -1, isBuiltIn: true)
    static let jazz        = EqualizerPreset(name: "Jazz", gains: [3.5, 2.5, 1, 1.5, -1, -1, 0, 1.5, 3, 4], preamp: -1, isBuiltIn: true)
    static let classical   = EqualizerPreset(name: "Classical", gains: [4, 3, 2, 0, -1, -1, 0, 2, 3.5, 4.5], preamp: -1, isBuiltIn: true)
    static let electronic  = EqualizerPreset(name: "Electronic", gains: [5.5, 4.5, 1.5, 0, -2, 2, 1, 1.5, 4.5, 5.5], preamp: -3, isBuiltIn: true)
    static let vocal       = EqualizerPreset(name: "Vocal", gains: [-2, -3, -2, 1.5, 4.5, 5, 4, 2, 0, -1], preamp: -1, isBuiltIn: true)
    static let bassBoost   = EqualizerPreset(name: "BassBoost", gains: [7, 6, 4.5, 2.5, 0, 0, 0, 0, 0, 0], preamp: -4, isBuiltIn: true)
    static let trebleBoost = EqualizerPreset(name: "TrebleBoost", gains: [0, 0, 0, 0, 0, 1.5, 3, 4.5, 6, 7], preamp: -3, isBuiltIn: true)
    static let loudness    = EqualizerPreset(name: "Loudness", gains: [6, 4.5, 1.5, 0, -1.5, 0, 1, 2.5, 5, 6.5], preamp: -4, isBuiltIn: true)
    static let podcast     = EqualizerPreset(name: "Podcast", gains: [-4, -3, 0, 3, 4.5, 4, 2.5, 1, -1, -3], preamp: 0, isBuiltIn: true)

    static let builtIns: [EqualizerPreset] = [
        .flat, .rock, .pop, .jazz, .classical, .electronic,
        .vocal, .bassBoost, .trebleBoost, .loudness, .podcast
    ]
}
