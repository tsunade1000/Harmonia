import XCTest
import AVFoundation
@testable import Harmonia

final class TimeUtilitiesTests: XCTestCase {

    func testFormatDurationUnderOneHour() {
        XCTAssertEqual(TimeUtilities.formatDuration(0), "0:00")
        XCTAssertEqual(TimeUtilities.formatDuration(65), "1:05")
        XCTAssertEqual(TimeUtilities.formatDuration(599), "9:59")
    }

    func testFormatDurationOverOneHour() {
        XCTAssertEqual(TimeUtilities.formatDuration(3_661), "1:01:01")
    }

    func testFormatDurationRejectsInvalidValues() {
        XCTAssertEqual(TimeUtilities.formatDuration(-5), "--:--")
        XCTAssertEqual(TimeUtilities.formatDuration(.infinity), "--:--")
        XCTAssertEqual(TimeUtilities.formatDuration(.nan), "--:--")
    }

    func testParseLRCTimestampCentiseconds() {
        let time = TimeUtilities.parseLRCTimestamp("[01:23.45]")
        XCTAssertNotNil(time)
        XCTAssertEqual(time!, 83.45, accuracy: 0.001)
    }

    func testParseLRCTimestampMilliseconds() {
        let time = TimeUtilities.parseLRCTimestamp("[00:10.500]")
        XCTAssertEqual(time!, 10.5, accuracy: 0.001)
    }

    func testParseLRCTimestampWithColonSeparator() {
        let time = TimeUtilities.parseLRCTimestamp("[02:05:20]")
        XCTAssertEqual(time!, 125.20, accuracy: 0.001)
    }

    func testParseLRCTimestampRejectsGarbage() {
        XCTAssertNil(TimeUtilities.parseLRCTimestamp("[ar:Chopin]"))
    }
}

final class AudioUtilitiesTests: XCTestCase {

    func testDecibelConversionsRoundTrip() {
        for db in [Float(-40), -12, -6, 0] {
            let linear = AudioUtilities.decibelsToLinear(db)
            XCTAssertEqual(AudioUtilities.linearToDecibels(linear), db, accuracy: 0.01)
        }
    }

    func testDecibelFloor() {
        XCTAssertEqual(AudioUtilities.linearToDecibels(0), -80)
        XCTAssertEqual(AudioUtilities.decibelsToLinear(-80), 0)
    }

    func testPerceptualVolumeIsMonotonicAndBounded() {
        XCTAssertEqual(AudioUtilities.perceptualVolume(fromSlider: 0), 0, accuracy: 0.0001)
        XCTAssertEqual(AudioUtilities.perceptualVolume(fromSlider: 1), 1, accuracy: 0.0001)
        XCTAssertLessThan(AudioUtilities.perceptualVolume(fromSlider: 0.5),
                          AudioUtilities.perceptualVolume(fromSlider: 0.6))
        XCTAssertEqual(AudioUtilities.perceptualVolume(fromSlider: 2), 1, accuracy: 0.0001,
                       "les valeurs hors plage doivent être bornées")
    }

    func testSliderVolumeRoundTrip() {
        let slider: Float = 0.42
        let volume = AudioUtilities.perceptualVolume(fromSlider: slider)
        XCTAssertEqual(AudioUtilities.sliderValue(fromPerceptualVolume: volume), slider, accuracy: 0.001)
    }

    /// La propriété fondamentale d'un fondu à puissance constante : la somme
    /// des carrés des deux gains vaut 1 en tout point du croisement.
    func testCrossfadeIsConstantPower() {
        for step in 0...20 {
            let progress = Float(step) / 20
            let gains = AudioUtilities.equalPowerCrossfade(progress: progress)
            let power = gains.out * gains.out + gains.in * gains.in
            XCTAssertEqual(power, 1.0, accuracy: 0.0001, "à t = \(progress)")
        }
    }

    func testCrossfadeEndpoints() {
        let start = AudioUtilities.equalPowerCrossfade(progress: 0)
        XCTAssertEqual(start.out, 1, accuracy: 0.0001)
        XCTAssertEqual(start.in, 0, accuracy: 0.0001)

        let end = AudioUtilities.equalPowerCrossfade(progress: 1)
        XCTAssertEqual(end.out, 0, accuracy: 0.0001)
        XCTAssertEqual(end.in, 1, accuracy: 0.0001)
    }

    func testLogarithmicBandRangesCoverSpectrumWithoutOverlap() {
        let ranges = AudioUtilities.logarithmicBandRanges(binCount: 1024,
                                                          sampleRate: 44_100,
                                                          bandCount: 32)
        XCTAssertEqual(ranges.count, 32)
        for index in 1..<ranges.count {
            XCTAssertEqual(ranges[index].lowerBound, ranges[index - 1].upperBound,
                           "les bandes doivent être contiguës")
        }
        XCTAssertTrue(ranges.allSatisfy { !$0.isEmpty }, "aucune bande ne doit être vide")
    }

    func testEqualizerHasTenBands() {
        XCTAssertEqual(AudioUtilities.equalizerFrequencies.count, EqualizerPreset.bandCount)
        XCTAssertEqual(AudioUtilities.equalizerFrequencies.first, 32)
        XCTAssertEqual(AudioUtilities.equalizerFrequencies.last, 16_000)
    }

    func testRMSOfSilentBufferIsFloor() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512))
        buffer.frameLength = 512
        XCTAssertEqual(AudioUtilities.rmsLevel(of: buffer), -80)
        XCTAssertEqual(AudioUtilities.peakLevel(of: buffer), 0)
    }

    func testRMSOfFullScaleSineIsAboutMinusThreeDB() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let frames: AVAudioFrameCount = 4_410
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames

        let channel = try XCTUnwrap(buffer.floatChannelData)
        for frame in 0..<Int(frames) {
            channel[0][frame] = sin(2 * .pi * 441 * Float(frame) / 44_100)
        }
        // Une sinusoïde de crête 1 a une valeur efficace de 1/√2, soit -3,01 dB.
        XCTAssertEqual(AudioUtilities.rmsLevel(of: buffer), -3.01, accuracy: 0.15)
        XCTAssertEqual(AudioUtilities.peakLevel(of: buffer), 1.0, accuracy: 0.01)
    }
}

final class EqualizerPresetTests: XCTestCase {

    func testPresetNormalizesBandCount() {
        let short = EqualizerPreset(name: "Court", gains: [1, 2, 3])
        XCTAssertEqual(short.gains.count, EqualizerPreset.bandCount)
        XCTAssertEqual(short.gains.suffix(7), Array(repeating: 0, count: 7))

        let long = EqualizerPreset(name: "Long", gains: Array(repeating: 1, count: 20))
        XCTAssertEqual(long.gains.count, EqualizerPreset.bandCount)
    }

    func testPresetClampsOutOfRangeGains() {
        let preset = EqualizerPreset(name: "Extrême",
                                     gains: Array(repeating: 99, count: 10),
                                     preamp: -99)
        XCTAssertTrue(preset.gains.allSatisfy { $0 <= EqualizerPreset.gainRange.upperBound })
        XCTAssertEqual(preset.preamp, EqualizerPreset.preampRange.lowerBound)
    }

    func testBuiltInPresetsAreAllValid() {
        for preset in EqualizerPreset.builtIns {
            XCTAssertEqual(preset.gains.count, EqualizerPreset.bandCount, preset.name)
            XCTAssertTrue(preset.isBuiltIn, preset.name)
            XCTAssertTrue(preset.gains.allSatisfy { EqualizerPreset.gainRange.contains($0) }, preset.name)
        }
        XCTAssertTrue(EqualizerPreset.flat.gains.allSatisfy { $0 == 0 })
    }

    /// Un préréglage qui amplifie fortement doit compenser par une
    /// préamplification négative, sinon la somme sature.
    func testBoostingPresetsUseNegativePreamp() {
        for preset in EqualizerPreset.builtIns where (preset.gains.max() ?? 0) >= 5 {
            XCTAssertLessThan(preset.preamp, 0, "\(preset.name) devrait réduire le préampli")
        }
    }
}
