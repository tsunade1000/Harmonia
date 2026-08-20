import Foundation
import AVFoundation
import Accelerate

/// Conversions et analyse DSP partagées par le moteur audio et le visualiseur.
enum AudioUtilities {

    // MARK: - Décibels

    /// Convertit un gain linéaire (0…1+) en décibels, plancher à -80 dB.
    static func linearToDecibels(_ linear: Float) -> Float {
        linear <= 0.00001 ? -80 : 20 * log10f(linear)
    }

    static func decibelsToLinear(_ db: Float) -> Float {
        db <= -80 ? 0 : powf(10, db / 20)
    }

    /// Courbe de volume perceptuelle : un curseur linéaire sonne « logarithmique ».
    /// Exposant 3 ≈ perception de l'oreille sur la plage utile.
    static func perceptualVolume(fromSlider value: Float) -> Float {
        powf(max(0, min(1, value)), 3)
    }

    static func sliderValue(fromPerceptualVolume volume: Float) -> Float {
        powf(max(0, min(1, volume)), 1.0 / 3.0)
    }

    // MARK: - Fondu enchaîné

    /// Courbe de fondu à puissance constante (equal-power).
    ///
    /// Un fondu linéaire creuse le volume au milieu du croisement parce que
    /// deux signaux décorrélés s'additionnent en puissance, pas en amplitude.
    /// - Parameter progress: 0 = début du fondu, 1 = fin.
    /// - Returns: (gain sortant, gain entrant).
    static func equalPowerCrossfade(progress: Float) -> (out: Float, in: Float) {
        let t = max(0, min(1, progress))
        let angle = t * Float.pi / 2
        return (cosf(angle), sinf(angle))
    }

    // MARK: - Mesure de niveau

    /// Niveau RMS d'un buffer, tous canaux confondus, en dBFS.
    static func rmsLevel(of buffer: AVAudioPCMBuffer) -> Float {
        guard let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return -80 }
        let frames = vDSP_Length(buffer.frameLength)
        var sumOfSquares: Float = 0

        for channel in 0..<Int(buffer.format.channelCount) {
            var channelPower: Float = 0
            vDSP_measqv(channels[channel], 1, &channelPower, frames)
            sumOfSquares += channelPower
        }
        let mean = sumOfSquares / Float(max(1, buffer.format.channelCount))
        return linearToDecibels(sqrtf(mean))
    }

    /// Crête absolue du buffer, en linéaire (0…1).
    static func peakLevel(of buffer: AVAudioPCMBuffer) -> Float {
        guard let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return 0 }
        let frames = vDSP_Length(buffer.frameLength)
        var peak: Float = 0
        for channel in 0..<Int(buffer.format.channelCount) {
            var channelPeak: Float = 0
            vDSP_maxmgv(channels[channel], 1, &channelPeak, frames)
            peak = max(peak, channelPeak)
        }
        return peak
    }

    // MARK: - Bandes de fréquence

    /// Fréquences centrales des 10 bandes de l'égaliseur (norme ISO octave).
    static let equalizerFrequencies: [Float] = [32, 64, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]

    /// Répartition logarithmique des bins FFT en `bandCount` bandes d'affichage.
    ///
    /// Les basses occupent très peu de bins et les aigus énormément ; sans
    /// regroupement logarithmique, un spectre linéaire paraît vide à droite.
    static func logarithmicBandRanges(binCount: Int,
                                      sampleRate: Float,
                                      bandCount: Int,
                                      minFrequency: Float = 30,
                                      maxFrequency: Float = 16_000) -> [Range<Int>] {
        guard binCount > 1, bandCount > 0 else { return [] }
        let nyquist = sampleRate / 2
        let binWidth = nyquist / Float(binCount)
        let logMin = log10(minFrequency)
        let logMax = log10(min(maxFrequency, nyquist))

        var ranges: [Range<Int>] = []
        ranges.reserveCapacity(bandCount)
        var previousBin = max(1, Int(minFrequency / binWidth))

        for band in 1...bandCount {
            let fraction = Float(band) / Float(bandCount)
            let frequency = pow(10, logMin + (logMax - logMin) * fraction)
            let upperBin = min(binCount, max(previousBin + 1, Int(frequency / binWidth)))
            ranges.append(previousBin..<upperBin)
            previousBin = upperBin
        }
        return ranges
    }
}

/// Analyseur FFT réutilisable pour la visualisation temps réel.
///
/// Une instance encapsule un plan DFT vDSP et ses tampons ; elle n'est **pas**
/// thread-safe et doit rester confinée au thread de rendu audio (le tap).
final class SpectrumAnalyzer {
    let fftSize: Int
    private let log2n: vDSP_Length
    private let fftSetup: FFTSetup?
    private var window: [Float]
    private var realParts: [Float]
    private var imaginaryParts: [Float]
    private var magnitudes: [Float]
    /// Lissage temporel : sans lui le spectre scintille de façon illisible.
    private var smoothed: [Float]

    init?(fftSize: Int = 2048) {
        guard fftSize > 0, (fftSize & (fftSize - 1)) == 0 else { return nil }
        self.fftSize = fftSize
        self.log2n = vDSP_Length(log2(Double(fftSize)))
        self.fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))
        guard fftSetup != nil else { return nil }

        let half = fftSize / 2
        self.window = [Float](repeating: 0, count: fftSize)
        self.realParts = [Float](repeating: 0, count: half)
        self.imaginaryParts = [Float](repeating: 0, count: half)
        self.magnitudes = [Float](repeating: 0, count: half)
        self.smoothed = [Float](repeating: 0, count: half)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
    }

    deinit {
        if let fftSetup { vDSP_destroy_fftsetup(fftSetup) }
    }

    /// Calcule le spectre normalisé (0…1) d'un buffer mono-mixé.
    ///
    /// - Parameter attack: vitesse de montée (0…1). Une montée rapide et une
    ///   descente lente donnent l'aspect « VU-mètre » attendu.
    func process(buffer: AVAudioPCMBuffer, attack: Float = 0.65, release: Float = 0.12) -> [Float]? {
        guard let fftSetup,
              let channels = buffer.floatChannelData,
              buffer.frameLength >= AVAudioFrameCount(fftSize) else { return nil }

        let channelCount = Int(buffer.format.channelCount)
        var mono = [Float](repeating: 0, count: fftSize)

        // Mixage mono : moyenne des canaux.
        for channel in 0..<channelCount {
            vDSP_vadd(mono, 1, channels[channel], 1, &mono, 1, vDSP_Length(fftSize))
        }
        if channelCount > 1 {
            var divisor = Float(channelCount)
            vDSP_vsdiv(mono, 1, &divisor, &mono, 1, vDSP_Length(fftSize))
        }

        vDSP_vmul(mono, 1, window, 1, &mono, 1, vDSP_Length(fftSize))

        let half = fftSize / 2
        realParts.withUnsafeMutableBufferPointer { realPtr in
            imaginaryParts.withUnsafeMutableBufferPointer { imagPtr in
                var split = DSPSplitComplex(realp: realPtr.baseAddress!, imagp: imagPtr.baseAddress!)
                mono.withUnsafeBufferPointer { monoPtr in
                    monoPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { complexPtr in
                        vDSP_ctoz(complexPtr, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                magnitudes.withUnsafeMutableBufferPointer { magPtr in
                    vDSP_zvabs(&split, 1, magPtr.baseAddress!, 1, vDSP_Length(half))
                }
            }
        }

        // Échelle dB puis normalisation sur une plage de 70 dB.
        var scale = 2.0 / Float(fftSize)
        vDSP_vsmul(magnitudes, 1, &scale, &magnitudes, 1, vDSP_Length(half))

        for index in 0..<half {
            let db = AudioUtilities.linearToDecibels(magnitudes[index])
            let normalized = max(0, min(1, (db + 70) / 70))
            let coefficient = normalized > smoothed[index] ? attack : release
            smoothed[index] += (normalized - smoothed[index]) * coefficient
        }
        return smoothed
    }

    func reset() {
        for index in smoothed.indices { smoothed[index] = 0 }
    }
}
