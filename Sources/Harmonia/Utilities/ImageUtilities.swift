import Foundation
import AppKit
import CryptoKit

/// Traitement et mise en cache des pochettes d'album.
///
/// Le cache est à deux niveaux : `NSCache` en mémoire (coût = octets décodés)
/// et fichiers JPEG sur disque dans `~/Library/Caches/Harmonia/Artwork`.
final class ArtworkCache: @unchecked Sendable {
    static let shared = ArtworkCache()

    private let memory = NSCache<NSString, NSImage>()
    private let diskDirectory: URL
    private let ioQueue = DispatchQueue(label: "com.harmonia.artwork-cache", qos: .utility)

    private init() {
        diskDirectory = FileUtilities.cachesDirectory.appendingPathComponent("Artwork", isDirectory: true)
        FileUtilities.ensureDirectory(diskDirectory)
        memory.totalCostLimit = 96 * 1024 * 1024   // ~96 Mio de pixels décodés
        memory.countLimit = 400
    }

    /// Clé stable dérivée de l'identité artiste/album, insensible à la casse.
    static func key(artist: String?, album: String?) -> String {
        let raw = "\((artist ?? "?").lowercased())|\((album ?? "?").lowercased())"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func image(forKey key: String) -> NSImage? {
        if let cached = memory.object(forKey: key as NSString) { return cached }
        let url = diskDirectory.appendingPathComponent(key).appendingPathExtension("jpg")
        guard let data = try? Data(contentsOf: url), let image = NSImage(data: data) else { return nil }
        memory.setObject(image, forKey: key as NSString, cost: Self.cost(of: image))
        return image
    }

    func store(_ image: NSImage, forKey key: String) {
        memory.setObject(image, forKey: key as NSString, cost: Self.cost(of: image))
        ioQueue.async { [diskDirectory] in
            guard let data = ImageUtilities.jpegData(from: image, maxDimension: 600, quality: 0.82) else { return }
            let url = diskDirectory.appendingPathComponent(key).appendingPathExtension("jpg")
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Retire tout, mémoire et disque. Exposé dans les réglages.
    func purge() {
        memory.removeAllObjects()
        ioQueue.async { [diskDirectory] in
            guard let items = try? FileManager.default.contentsOfDirectory(at: diskDirectory,
                                                                          includingPropertiesForKeys: nil) else { return }
            for item in items { try? FileManager.default.removeItem(at: item) }
        }
    }

    /// Taille approximative du cache disque, en octets.
    func diskUsage() -> Int64 {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: diskDirectory, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        return items.reduce(0) { $0 + FileUtilities.fileSize(of: $1) }
    }

    private static func cost(of image: NSImage) -> Int {
        Int(image.size.width * image.size.height * 4)
    }
}

/// Redimensionnement, compression et couleurs dominantes.
enum ImageUtilities {

    /// Réduit une image pour que son plus grand côté n'excède pas `maxDimension`.
    /// Les images déjà plus petites sont renvoyées telles quelles.
    static func downscale(_ image: NSImage, maxDimension: CGFloat) -> NSImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxDimension, longest > 0 else { return image }

        let scale = maxDimension / longest
        let target = NSSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())

        let result = NSImage(size: target)
        result.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: NSRect(origin: .zero, size: target),
                   from: NSRect(origin: .zero, size: size),
                   operation: .copy,
                   fraction: 1.0)
        result.unlockFocus()
        return result
    }

    /// Encode en JPEG après réduction ; `nil` si l'image n'est pas rasterisable.
    static func jpegData(from image: NSImage, maxDimension: CGFloat = 1200, quality: CGFloat = 0.85) -> Data? {
        let scaled = downscale(image, maxDimension: maxDimension)
        guard let tiff = scaled.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: quality])
    }

    static func pngData(from image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    /// Couleur dominante approximative, obtenue en réduisant l'image à 1 pixel.
    /// Sert à teinter le fond de la vue « Lecture en cours ».
    static func dominantColor(of image: NSImage) -> NSColor? {
        guard let tiff = image.tiffRepresentation,
              let source = NSBitmapImageRep(data: tiff),
              let cgImage = source.cgImage else { return nil }

        var pixel = [UInt8](repeating: 0, count: 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8,
                                      bytesPerRow: 4, space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))

        // Sature légèrement : la moyenne brute est souvent terne.
        let base = NSColor(srgbRed: CGFloat(pixel[0]) / 255.0,
                           green: CGFloat(pixel[1]) / 255.0,
                           blue: CGFloat(pixel[2]) / 255.0,
                           alpha: 1.0)
        guard let hsb = base.usingColorSpace(.sRGB) else { return base }
        return NSColor(hue: hsb.hueComponent,
                       saturation: min(1.0, hsb.saturationComponent * 1.35),
                       brightness: max(0.22, min(0.68, hsb.brightnessComponent)),
                       alpha: 1.0)
    }

    /// Pochette de repli dessinée à la volée (dégradé + note de musique).
    static func placeholder(size: CGFloat = 256, seed: String = "") -> NSImage {
        let hue = CGFloat(abs(seed.hashValue % 360)) / 360.0
        let image = NSImage(size: NSSize(width: size, height: size))
        image.lockFocus()
        let gradient = NSGradient(
            starting: NSColor(hue: hue, saturation: 0.35, brightness: 0.55, alpha: 1),
            ending: NSColor(hue: hue, saturation: 0.45, brightness: 0.28, alpha: 1))
        gradient?.draw(in: NSRect(x: 0, y: 0, width: size, height: size), angle: -60)
        image.unlockFocus()
        return image
    }
}
