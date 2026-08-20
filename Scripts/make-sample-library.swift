#!/usr/bin/env swift
import Foundation
import AVFoundation
import AppKit

// Génère une petite bibliothèque de démonstration.
//
// Permet d'essayer Harmonia — et de tester la chaîne d'import, les métadonnées
// et les pochettes — sans avoir à fournir sa propre musique. Les pistes sont
// des sinusoïdes courtes, encodées en AAC dans un conteneur MPEG-4, avec des
// tags complets et une pochette générée.
//
// Usage : swift Scripts/make-sample-library.swift [dossier de sortie]

let outputDirectory = URL(fileURLWithPath: CommandLine.arguments.count > 1
                          ? CommandLine.arguments[1]
                          : NSTemporaryDirectory() + "Harmonia-Demo")
try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

struct SampleTrack {
    let title: String
    let artist: String
    let album: String
    let genre: String
    let year: Int
    let number: Int
    let frequency: Double
    let duration: Double
}

let tracks: [SampleTrack] = [
    .init(title: "Prélude en ut", artist: "Ensemble Démonstration", album: "Esquisses",
          genre: "Classique", year: 2024, number: 1, frequency: 261.63, duration: 8),
    .init(title: "Interlude en ré", artist: "Ensemble Démonstration", album: "Esquisses",
          genre: "Classique", year: 2024, number: 2, frequency: 293.66, duration: 6),
    .init(title: "Nocturne en mi", artist: "Ensemble Démonstration", album: "Esquisses",
          genre: "Classique", year: 2024, number: 3, frequency: 329.63, duration: 10),
    .init(title: "Dérive", artist: "Atelier Synthétique", album: "Signaux",
          genre: "Électronique", year: 2023, number: 1, frequency: 220.00, duration: 7),
    .init(title: "Oscillation", artist: "Atelier Synthétique", album: "Signaux",
          genre: "Électronique", year: 2023, number: 2, frequency: 174.61, duration: 9),
]

/// Une piste supplémentaire en FLAC, pour couvrir le chemin sans perte :
/// analyse des Vorbis comments et du bloc STREAMINFO.
let losslessTrack = SampleTrack(title: "Résonance", artist: "Atelier Synthétique",
                                album: "Signaux", genre: "Électronique",
                                year: 2023, number: 3, frequency: 196.00, duration: 6)

/// Pochette générée : dégradé teinté par le nom de l'album.
func makeArtwork(for album: String, size: CGFloat = 600) -> Data? {
    let hue = CGFloat(abs(album.hashValue % 360)) / 360.0
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    NSGradient(starting: NSColor(hue: hue, saturation: 0.55, brightness: 0.75, alpha: 1),
               ending: NSColor(hue: hue, saturation: 0.70, brightness: 0.30, alpha: 1))?
        .draw(in: NSRect(x: 0, y: 0, width: size, height: size), angle: -55)

    let initial = String(album.prefix(1)).uppercased()
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size * 0.42, weight: .light),
        .foregroundColor: NSColor.white.withAlphaComponent(0.9)
    ]
    let text = NSAttributedString(string: initial, attributes: attributes)
    let bounds = text.size()
    text.draw(at: NSPoint(x: (size - bounds.width) / 2, y: (size - bounds.height) / 2))
    image.unlockFocus()

    guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
    return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85])
}

/// Écrit une sinusoïde en WAV, matière première de l'encodage AAC.
func writeTone(_ track: SampleTrack, to url: URL) throws {
    let sampleRate = 44_100.0
    guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else {
        throw NSError(domain: "sample", code: 1)
    }
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    let frameCount = AVAudioFrameCount(sampleRate * track.duration)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
        throw NSError(domain: "sample", code: 2)
    }
    buffer.frameLength = frameCount

    guard let channels = buffer.floatChannelData else { throw NSError(domain: "sample", code: 3) }
    let fadeFrames = Double(sampleRate) * 0.25
    for frame in 0..<Int(frameCount) {
        let t = Double(frame) / sampleRate
        // Fondu d'entrée et de sortie : évite les clics en début et fin de piste.
        let position = Double(frame)
        let fadeIn = min(1, position / fadeFrames)
        let fadeOut = min(1, (Double(frameCount) - position) / fadeFrames)
        let envelope = fadeIn * fadeOut * 0.28
        // Fondamentale plus une quinte discrète : plus agréable qu'une sinusoïde pure.
        let value = sin(2 * .pi * track.frequency * t) * 0.8
                  + sin(2 * .pi * track.frequency * 1.5 * t) * 0.2
        channels[0][frame] = Float(value * envelope)
        channels[1][frame] = Float(value * envelope)
    }
    try file.write(from: buffer)
}

/// Réencode en AAC et applique les tags.
func encode(_ track: SampleTrack, from source: URL, to destination: URL) throws {
    let asset = AVURLAsset(url: source)
    guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
        throw NSError(domain: "sample", code: 4)
    }

    func item(_ identifier: AVMetadataIdentifier, _ value: any NSCopying & NSObjectProtocol) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = identifier
        item.value = value
        item.extendedLanguageTag = "und"
        return item
    }

    var metadata: [AVMetadataItem] = [
        item(.iTunesMetadataSongName, track.title as NSString),
        item(.iTunesMetadataArtist, track.artist as NSString),
        item(.iTunesMetadataAlbumArtist, track.artist as NSString),
        item(.iTunesMetadataAlbum, track.album as NSString),
        item(.iTunesMetadataUserGenre, track.genre as NSString),
        item(.iTunesMetadataReleaseDate, String(track.year) as NSString),
        item(.iTunesMetadataTrackNumber, NSNumber(value: track.number))
    ]
    if let artwork = makeArtwork(for: track.album) {
        metadata.append(item(.iTunesMetadataCoverArt, artwork as NSData))
    }

    try? FileManager.default.removeItem(at: destination)
    export.outputURL = destination
    export.outputFileType = .m4a
    export.metadata = metadata

    let semaphore = DispatchSemaphore(value: 0)
    export.exportAsynchronously { semaphore.signal() }
    semaphore.wait()

    guard export.status == .completed else {
        throw export.error ?? NSError(domain: "sample", code: 5)
    }
}

var written = 0
for track in tracks {
    let albumDirectory = outputDirectory
        .appendingPathComponent(track.artist)
        .appendingPathComponent(track.album)
    try FileManager.default.createDirectory(at: albumDirectory, withIntermediateDirectories: true)

    let temporary = albumDirectory.appendingPathComponent("tmp-\(UUID().uuidString).wav")
    let final = albumDirectory
        .appendingPathComponent(String(format: "%02d %@", track.number, track.title))
        .appendingPathExtension("m4a")

    do {
        try writeTone(track, to: temporary)
        try encode(track, from: temporary, to: final)
        try? FileManager.default.removeItem(at: temporary)
        written += 1
        print("  ✓ \(track.artist)/\(track.album)/\(final.lastPathComponent)")
    } catch {
        try? FileManager.default.removeItem(at: temporary)
        print("  ✗ \(track.title) : \(error.localizedDescription)")
    }
}

// La piste FLAC : encodée par AVFoundation, taguée par swift-audio-tags si le
// paquet est disponible — sinon elle reste sans tags, ce qui suffit à exercer
// l'analyse du STREAMINFO.
do {
    let albumDirectory = outputDirectory
        .appendingPathComponent(losslessTrack.artist)
        .appendingPathComponent(losslessTrack.album)
    try FileManager.default.createDirectory(at: albumDirectory, withIntermediateDirectories: true)
    let destination = albumDirectory
        .appendingPathComponent(String(format: "%02d %@", losslessTrack.number, losslessTrack.title))
        .appendingPathExtension("flac")
    try? FileManager.default.removeItem(at: destination)

    let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatFLAC,
        AVSampleRateKey: 44100.0,
        AVNumberOfChannelsKey: 2,
        AVLinearPCMBitDepthKey: 24
    ]
    let file = try AVAudioFile(forWriting: destination, settings: settings)
    let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
    let frameCount = AVAudioFrameCount(44100 * losslessTrack.duration)
    if let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) {
        buffer.frameLength = frameCount
        let channels = buffer.floatChannelData!
        let fadeFrames = 44100.0 * 0.25
        for frame in 0..<Int(frameCount) {
            let t = Double(frame) / 44100.0
            let position = Double(frame)
            let envelope = min(1, position / fadeFrames)
                         * min(1, (Double(frameCount) - position) / fadeFrames) * 0.28
            let value = sin(2 * .pi * losslessTrack.frequency * t)
            channels[0][frame] = Float(value * envelope)
            channels[1][frame] = Float(value * envelope)
        }
        try file.write(from: buffer)
        written += 1
        print("  ✓ \(losslessTrack.artist)/\(losslessTrack.album)/\(destination.lastPathComponent)")
    }
} catch {
    print("  ✗ \(losslessTrack.title) : \(error.localizedDescription)")
}

print("\n\(written) piste(s) écrite(s) dans \(outputDirectory.path)")
