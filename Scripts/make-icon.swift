#!/usr/bin/env swift
import Foundation
import AppKit
import CoreGraphics

// Génère l'icône de l'application (AppIcon.appiconset + Harmonia.icns).
//
// L'icône est dessinée par le code plutôt que fournie en binaire : elle reste
// modifiable, versionnable et regénérable à n'importe quelle résolution.
//
// Usage : swift Scripts/make-icon.swift <dossier Assets.xcassets>

let arguments = CommandLine.arguments
guard arguments.count > 1 else {
    FileHandle.standardError.write(Data("Usage: make-icon.swift <Assets.xcassets>\n".utf8))
    exit(1)
}
let catalogURL = URL(fileURLWithPath: arguments[1])
let iconSetURL = catalogURL.appendingPathComponent("AppIcon.appiconset")
try? FileManager.default.createDirectory(at: iconSetURL, withIntermediateDirectories: true)

/// Dessine l'icône à la taille demandée.
func drawIcon(size: CGFloat) -> Data? {
    let scale = size / 1024.0
    guard let context = CGContext(
        data: nil,
        width: Int(size), height: Int(size),
        bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    context.setShouldAntialias(true)
    context.interpolationQuality = .high

    // Silhouette : carré à coins très arrondis, comme les icônes système,
    // avec une marge pour la grille d'icônes macOS.
    let inset = 92.0 * scale
    let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let corner = rect.width * 0.2237      // ratio du « squircle » Apple
    let shape = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)

    context.saveGState()
    context.addPath(shape)
    context.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let gradient = CGGradient(colorsSpace: colorSpace,
                              colors: [
                                CGColor(red: 0.42, green: 0.36, blue: 0.98, alpha: 1),
                                CGColor(red: 0.28, green: 0.30, blue: 0.86, alpha: 1),
                                CGColor(red: 0.15, green: 0.18, blue: 0.52, alpha: 1)
                              ] as CFArray,
                              locations: [0, 0.55, 1])!
    context.drawLinearGradient(gradient,
                               start: CGPoint(x: rect.minX, y: rect.maxY),
                               end: CGPoint(x: rect.maxX, y: rect.minY),
                               options: [])

    // Voile lumineux en haut, qui donne du relief sans ombre portée.
    let sheen = CGGradient(colorsSpace: colorSpace,
                           colors: [CGColor(red: 1, green: 1, blue: 1, alpha: 0.22),
                                    CGColor(red: 1, green: 1, blue: 1, alpha: 0)] as CFArray,
                           locations: [0, 1])!
    context.drawLinearGradient(sheen,
                               start: CGPoint(x: rect.midX, y: rect.maxY),
                               end: CGPoint(x: rect.midX, y: rect.midY),
                               options: [])

    // Motif : cinq barres d'égaliseur de hauteurs variées, arrondies.
    let barCount = 5
    let barWidth = rect.width * 0.088
    let spacing = rect.width * 0.055
    let totalWidth = CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * spacing
    let startX = rect.midX - totalWidth / 2
    let heights: [CGFloat] = [0.30, 0.56, 0.82, 0.46, 0.66]
    let baseY = rect.midY - rect.height * 0.30

    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.95))
    for index in 0..<barCount {
        let barHeight = rect.height * heights[index]
        let barRect = CGRect(x: startX + CGFloat(index) * (barWidth + spacing),
                             y: baseY,
                             width: barWidth,
                             height: barHeight)
        context.addPath(CGPath(roundedRect: barRect,
                               cornerWidth: barWidth / 2,
                               cornerHeight: barWidth / 2,
                               transform: nil))
    }
    context.fillPath()
    context.restoreGState()

    // Liseré interne discret : détache l'icône des fonds clairs.
    context.addPath(shape)
    context.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.18))
    context.setLineWidth(max(1, 3 * scale))
    context.strokePath()

    guard let image = context.makeImage() else { return nil }
    let rep = NSBitmapImageRep(cgImage: image)
    rep.size = NSSize(width: size, height: size)
    return rep.representation(using: .png, properties: [:])
}

struct IconEntry {
    let size: Int
    let scale: Int
    var pixels: Int { size * scale }
    var fileName: String { "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png" }
}

let entries = [
    IconEntry(size: 16, scale: 1), IconEntry(size: 16, scale: 2),
    IconEntry(size: 32, scale: 1), IconEntry(size: 32, scale: 2),
    IconEntry(size: 128, scale: 1), IconEntry(size: 128, scale: 2),
    IconEntry(size: 256, scale: 1), IconEntry(size: 256, scale: 2),
    IconEntry(size: 512, scale: 1), IconEntry(size: 512, scale: 2)
]

var images: [[String: String]] = []
for entry in entries {
    guard let data = drawIcon(size: CGFloat(entry.pixels)) else {
        FileHandle.standardError.write(Data("Rendu impossible en \(entry.pixels) px\n".utf8))
        exit(2)
    }
    try data.write(to: iconSetURL.appendingPathComponent(entry.fileName))
    images.append([
        "idiom": "mac",
        "size": "\(entry.size)x\(entry.size)",
        "scale": "\(entry.scale)x",
        "filename": entry.fileName
    ])
}

let contents: [String: Any] = [
    "images": images,
    "info": ["version": 1, "author": "harmonia-make-icon"]
]
let data = try JSONSerialization.data(withJSONObject: contents,
                                      options: [.prettyPrinted, .sortedKeys])
try data.write(to: iconSetURL.appendingPathComponent("Contents.json"))

print("Icône générée : \(entries.count) tailles dans \(iconSetURL.path)")
