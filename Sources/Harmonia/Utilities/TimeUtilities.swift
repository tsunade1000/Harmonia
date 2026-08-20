import Foundation

/// Formatage des durées et des dates de la bibliothèque.
enum TimeUtilities {

    /// Formate une durée en `m:ss` (ou `h:mm:ss` au-delà d'une heure).
    /// Les valeurs non finies ou négatives renvoient `--:--`.
    static func formatDuration(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "--:--" }
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }

    /// Durée longue et lisible : « 3 h 24 min », utilisée pour les totaux d'album.
    static func formatLongDuration(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else { return "—" }
        let fmt = DateComponentsFormatter()
        fmt.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute, .second]
        fmt.unitsStyle = .abbreviated
        fmt.maximumUnitCount = 2
        return fmt.string(from: seconds) ?? "—"
    }

    /// Date relative (« il y a 3 jours »), repli sur une date courte au-delà d'un an.
    static func relativeDate(_ date: Date, reference: Date = Date()) -> String {
        let interval = reference.timeIntervalSince(date)
        if interval > 365 * 24 * 3600 {
            return shortDateFormatter.string(from: date)
        }
        return relativeFormatter.localizedString(for: date, relativeTo: reference)
    }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        return f
    }()

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        return f
    }()

    /// Analyse un horodatage LRC (`[mm:ss.cc]` ou `[mm:ss:cc]`) en secondes.
    static func parseLRCTimestamp(_ raw: String) -> TimeInterval? {
        let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let parts = cleaned.split(whereSeparator: { $0 == ":" || $0 == "." })
        guard parts.count >= 2,
              let minutes = Double(parts[0]),
              let seconds = Double(parts[1]) else { return nil }
        var total = minutes * 60 + seconds
        if parts.count >= 3, let fraction = Double(parts[2]) {
            // Deux chiffres => centièmes, trois => millièmes.
            total += fraction / (parts[2].count >= 3 ? 1000 : 100)
        }
        return total
    }
}
