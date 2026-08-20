import Foundation

/// Champ d'une piste utilisable dans une règle de liste intelligente.
enum SmartField: String, Codable, CaseIterable, Sendable, Identifiable {
    case title, artist, albumArtist, album, genre, composer, comment
    case year, rating, playCount, skipCount, duration, bitRate, sampleRate
    case dateAdded, lastPlayed
    case format, isFavorite, isCompilation, isLossless

    var id: String { rawValue }

    var localizedName: String { "smart.field.\(rawValue)".localized }

    /// Nature de la valeur attendue : conditionne les comparateurs proposés
    /// et le contrôle affiché dans l'éditeur.
    var kind: Kind {
        switch self {
        case .title, .artist, .albumArtist, .album, .genre, .composer, .comment, .format:
            return .text
        case .year, .rating, .playCount, .skipCount, .duration, .bitRate, .sampleRate:
            return .number
        case .dateAdded, .lastPlayed:
            return .date
        case .isFavorite, .isCompilation, .isLossless:
            return .boolean
        }
    }

    enum Kind { case text, number, date, boolean }
}

/// Opérateur de comparaison d'une règle.
enum SmartComparator: String, Codable, CaseIterable, Sendable, Identifiable {
    case equals, notEquals
    case contains, notContains, beginsWith, endsWith
    case greaterThan, lessThan, between
    case inLastDays, notInLastDays
    case isTrue, isFalse

    var id: String { rawValue }
    var localizedName: String { "smart.comparator.\(rawValue)".localized }

    /// Comparateurs valides pour un type de champ donné.
    static func available(for kind: SmartField.Kind) -> [SmartComparator] {
        switch kind {
        case .text:    return [.equals, .notEquals, .contains, .notContains, .beginsWith, .endsWith]
        case .number:  return [.equals, .notEquals, .greaterThan, .lessThan, .between]
        case .date:    return [.inLastDays, .notInLastDays, .greaterThan, .lessThan]
        case .boolean: return [.isTrue, .isFalse]
        }
    }
}

/// Valeur d'une règle. L'enum garde le typage à travers l'encodage JSON.
enum SmartValue: Codable, Hashable, Sendable {
    case text(String)
    case number(Double)
    case range(Double, Double)
    case days(Int)
    case none

    var textValue: String {
        if case .text(let value) = self { return value }
        return ""
    }
    var numberValue: Double {
        switch self {
        case .number(let value): return value
        case .days(let value):   return Double(value)
        case .range(let low, _): return low
        default: return 0
        }
    }
    var upperBound: Double {
        if case .range(_, let high) = self { return high }
        return 0
    }
}

/// Une condition élémentaire, par exemple « genre contient Jazz ».
struct SmartRule: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var field: SmartField = .artist
    var comparator: SmartComparator = .contains
    var value: SmartValue = .text("")

    /// Évalue la règle sur une piste.
    ///
    /// Les comparaisons textuelles ignorent la casse **et** les diacritiques :
    /// chercher « bjork » doit trouver « Björk ».
    func matches(_ track: Track, now: Date = Date()) -> Bool {
        switch field.kind {
        case .text:    return matchText(track)
        case .number:  return matchNumber(track)
        case .date:    return matchDate(track, now: now)
        case .boolean: return matchBoolean(track)
        }
    }

    // MARK: Évaluation par type

    private func matchText(_ track: Track) -> Bool {
        let candidate = normalized(textField(of: track))
        let target = normalized(value.textValue)
        guard !target.isEmpty || comparator == .equals || comparator == .notEquals else { return true }

        switch comparator {
        case .equals:      return candidate == target
        case .notEquals:   return candidate != target
        case .contains:    return candidate.contains(target)
        case .notContains: return !candidate.contains(target)
        case .beginsWith:  return candidate.hasPrefix(target)
        case .endsWith:    return candidate.hasSuffix(target)
        default:           return false
        }
    }

    private func matchNumber(_ track: Track) -> Bool {
        guard let candidate = numberField(of: track) else { return false }
        switch comparator {
        case .equals:      return abs(candidate - value.numberValue) < 0.0001
        case .notEquals:   return abs(candidate - value.numberValue) >= 0.0001
        case .greaterThan: return candidate > value.numberValue
        case .lessThan:    return candidate < value.numberValue
        case .between:     return candidate >= value.numberValue && candidate <= value.upperBound
        default:           return false
        }
    }

    private func matchDate(_ track: Track, now: Date) -> Bool {
        let candidate: Date?
        switch field {
        case .dateAdded:  candidate = track.dateAdded
        case .lastPlayed: candidate = track.lastPlayed
        default:          candidate = nil
        }
        guard let candidate else {
            // Jamais lue : « pas dans les N derniers jours » est vrai.
            return comparator == .notInLastDays
        }
        let elapsedDays = now.timeIntervalSince(candidate) / 86_400

        switch comparator {
        case .inLastDays:    return elapsedDays <= value.numberValue
        case .notInLastDays: return elapsedDays > value.numberValue
        case .greaterThan:   return elapsedDays < value.numberValue   // « plus récent que »
        case .lessThan:      return elapsedDays > value.numberValue   // « plus ancien que »
        default:             return false
        }
    }

    private func matchBoolean(_ track: Track) -> Bool {
        let candidate: Bool
        switch field {
        case .isFavorite:     candidate = track.isFavorite
        case .isCompilation:  candidate = track.isCompilation
        case .isLossless:     candidate = track.format.isLossless
        default:              candidate = false
        }
        return comparator == .isTrue ? candidate : !candidate
    }

    // MARK: Extraction de champs

    private func textField(of track: Track) -> String {
        switch field {
        case .title:       return track.displayTitle
        case .artist:      return track.artist
        case .albumArtist: return track.albumArtist
        case .album:       return track.album
        case .genre:       return track.genre ?? ""
        case .composer:    return track.composer ?? ""
        case .comment:     return track.comment ?? ""
        case .format:      return track.format.displayName
        default:           return ""
        }
    }

    private func numberField(of track: Track) -> Double? {
        switch field {
        case .year:       return track.year.map(Double.init)
        case .rating:     return Double(track.rating)
        case .playCount:  return Double(track.playCount)
        case .skipCount:  return Double(track.skipCount)
        case .duration:   return track.duration
        case .bitRate:    return track.effectiveBitRate.map(Double.init)
        case .sampleRate: return track.sampleRate
        default:          return nil
        }
    }

    private func normalized(_ value: String) -> String {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
    }
}

/// Définition complète d'une liste intelligente : conditions, plafond, tri.
struct SmartPlaylistDefinition: Codable, Hashable, Sendable {
    /// `true` = toutes les règles doivent être vraies (ET), `false` = au moins une (OU).
    var matchAll: Bool = true
    var rules: [SmartRule] = [SmartRule()]
    /// Nombre maximal de pistes retenues ; `nil` = sans limite.
    var limit: Int?
    var limitField: SmartField = .dateAdded
    var limitAscending: Bool = false
    /// Recalcul automatique à chaque changement de bibliothèque.
    var isLive: Bool = true

    /// Applique la définition à une bibliothèque et renvoie les pistes retenues.
    ///
    /// - Complexité : O(n · règles) puis un tri O(k log k) seulement si une
    ///   limite est fixée — inutile de trier l'intégralité sinon.
    func evaluate(against tracks: [Track], now: Date = Date()) -> [Track] {
        let activeRules = rules.filter { rule in
            // Une règle textuelle vide ne doit pas tout exclure.
            !(rule.field.kind == .text && rule.value.textValue.isEmpty
              && [.contains, .beginsWith, .endsWith].contains(rule.comparator))
        }

        let matched: [Track]
        if activeRules.isEmpty {
            matched = tracks
        } else if matchAll {
            matched = tracks.filter { track in activeRules.allSatisfy { $0.matches(track, now: now) } }
        } else {
            matched = tracks.filter { track in activeRules.contains { $0.matches(track, now: now) } }
        }

        guard let limit, limit > 0, matched.count > limit else { return matched }
        let sorted = matched.sorted { lhs, rhs in
            let comparison = SmartPlaylistDefinition.compare(lhs, rhs, by: limitField)
            return limitAscending ? comparison : !comparison
        }
        return Array(sorted.prefix(limit))
    }

    private static func compare(_ lhs: Track, _ rhs: Track, by field: SmartField) -> Bool {
        switch field {
        case .dateAdded:  return lhs.dateAdded < rhs.dateAdded
        case .lastPlayed: return (lhs.lastPlayed ?? .distantPast) < (rhs.lastPlayed ?? .distantPast)
        case .playCount:  return lhs.playCount < rhs.playCount
        case .rating:     return lhs.rating < rhs.rating
        case .duration:   return lhs.duration < rhs.duration
        case .year:       return (lhs.year ?? 0) < (rhs.year ?? 0)
        case .title:      return lhs.sortableTitle.localizedStandardCompare(rhs.sortableTitle) == .orderedAscending
        case .artist:     return lhs.sortableArtist.localizedStandardCompare(rhs.sortableArtist) == .orderedAscending
        default:          return lhs.sortableTitle.localizedStandardCompare(rhs.sortableTitle) == .orderedAscending
        }
    }

    // MARK: Modèles prêts à l'emploi

    static var recentlyAdded: SmartPlaylistDefinition {
        SmartPlaylistDefinition(
            matchAll: true,
            rules: [SmartRule(field: .dateAdded, comparator: .inLastDays, value: .days(30))],
            limit: 100, limitField: .dateAdded, limitAscending: false)
    }

    static var mostPlayed: SmartPlaylistDefinition {
        SmartPlaylistDefinition(
            matchAll: true,
            rules: [SmartRule(field: .playCount, comparator: .greaterThan, value: .number(0))],
            limit: 50, limitField: .playCount, limitAscending: false)
    }

    static var topRated: SmartPlaylistDefinition {
        SmartPlaylistDefinition(
            matchAll: true,
            rules: [SmartRule(field: .rating, comparator: .greaterThan, value: .number(3))],
            limit: nil, limitField: .rating, limitAscending: false)
    }

    static var neverPlayed: SmartPlaylistDefinition {
        SmartPlaylistDefinition(
            matchAll: true,
            rules: [SmartRule(field: .playCount, comparator: .equals, value: .number(0))],
            limit: nil)
    }
}
