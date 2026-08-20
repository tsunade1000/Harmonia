import Foundation

/// Mode de répétition du lecteur.
enum RepeatMode: String, Codable, CaseIterable, Sendable {
    case off, all, one

    var next: RepeatMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }

    var symbolName: String {
        switch self {
        case .off, .all: return "repeat"
        case .one:       return "repeat.1"
        }
    }

    var localizedName: String { "player.repeat.\(rawValue)".localized }
}

/// Origine d'une entrée de file d'attente — sert à afficher « Suivant » vs
/// « À la suite de : Album X » comme le font les lecteurs modernes.
enum QueueSource: Hashable, Codable, Sendable {
    case library
    case album(String)
    case artist(String)
    case playlist(UUID, String)
    case userQueued           // ajoutée manuellement via « Lire ensuite »
    case search

    var localizedDescription: String {
        switch self {
        case .library:              return "queue.source.library".localized
        case .album(let name):      return name
        case .artist(let name):     return name
        case .playlist(_, let name): return name
        case .userQueued:           return "queue.source.manual".localized
        case .search:               return "queue.source.search".localized
        }
    }
}

/// Un élément de la file d'attente. Deux entrées peuvent référencer la même
/// piste (répétitions volontaires), d'où un identifiant propre.
struct QueueItem: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    let trackID: UUID
    let source: QueueSource

    init(id: UUID = UUID(), trackID: UUID, source: QueueSource = .library) {
        self.id = id
        self.trackID = trackID
        self.source = source
    }
}

/// File d'attente du lecteur.
///
/// Type valeur pur, donc trivial à tester et à sérialiser pour restaurer la
/// session au lancement. L'aléatoire est matérialisé par un tableau d'ordre
/// (`shuffleOrder`) plutôt qu'en mélangeant les éléments : désactiver le mode
/// aléatoire retrouve ainsi l'ordre d'origine sans perdre la position courante.
struct PlayQueue: Codable, Sendable {

    private(set) var items: [QueueItem] = []
    /// Position dans `items` (ordre séquentiel), indépendamment du mélange.
    private(set) var currentIndex: Int?
    /// Permutation des indices de `items` quand le mode aléatoire est actif.
    private(set) var shuffleOrder: [Int] = []
    private(set) var isShuffled: Bool = false
    var repeatMode: RepeatMode = .off
    /// Éléments insérés via « Lire ensuite », toujours consommés en premier.
    private(set) var priorityItems: [QueueItem] = []

    var isEmpty: Bool { items.isEmpty && priorityItems.isEmpty }
    var count: Int { items.count }

    var currentItem: QueueItem? {
        guard let currentIndex, items.indices.contains(currentIndex) else { return nil }
        return items[currentIndex]
    }

    var currentTrackID: UUID? { currentItem?.trackID }

    // MARK: - Construction

    /// Remplace la file par une nouvelle sélection et démarre à `startAt`.
    mutating func replace(with trackIDs: [UUID], source: QueueSource, startAt index: Int = 0) {
        items = trackIDs.map { QueueItem(trackID: $0, source: source) }
        priorityItems.removeAll()
        currentIndex = items.isEmpty ? nil : min(max(0, index), items.count - 1)
        regenerateShuffleOrder(keepingCurrent: true)
    }

    mutating func append(trackIDs: [UUID], source: QueueSource) {
        let wasEmpty = items.isEmpty
        items.append(contentsOf: trackIDs.map { QueueItem(trackID: $0, source: source) })
        if wasEmpty { currentIndex = 0 }
        regenerateShuffleOrder(keepingCurrent: true)
    }

    /// Insère juste après la piste courante (« Lire ensuite »).
    mutating func playNext(trackIDs: [UUID]) {
        priorityItems.insert(contentsOf: trackIDs.map { QueueItem(trackID: $0, source: .userQueued) }, at: 0)
    }

    /// Ajoute à la fin de la file prioritaire (« Ajouter à la file d'attente »).
    mutating func enqueueLast(trackIDs: [UUID]) {
        priorityItems.append(contentsOf: trackIDs.map { QueueItem(trackID: $0, source: .userQueued) })
    }

    mutating func remove(itemID: UUID) {
        if let index = priorityItems.firstIndex(where: { $0.id == itemID }) {
            priorityItems.remove(at: index)
            return
        }
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        items.remove(at: index)
        if let current = currentIndex {
            if index < current { currentIndex = current - 1 }
            else if index == current { currentIndex = items.isEmpty ? nil : min(current, items.count - 1) }
        }
        regenerateShuffleOrder(keepingCurrent: true)
    }

    /// Déplacement par glisser-déposer dans la vue file d'attente.
    mutating func move(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        let currentID = currentItem?.id
        items.move(fromOffsets: offsets, toOffset: destination)
        if let currentID { currentIndex = items.firstIndex { $0.id == currentID } }
        regenerateShuffleOrder(keepingCurrent: true)
    }

    mutating func clear() {
        items.removeAll()
        priorityItems.removeAll()
        currentIndex = nil
        shuffleOrder.removeAll()
    }

    mutating func clearUpcoming() {
        priorityItems.removeAll()
        guard let currentIndex, currentIndex + 1 < items.count else { return }
        items.removeSubrange((currentIndex + 1)...)
        regenerateShuffleOrder(keepingCurrent: true)
    }

    // MARK: - Navigation

    /// Piste suivante sans modifier l'état — utilisé pour le préchargement
    /// et le fondu enchaîné.
    func peekNext() -> UUID? {
        if let first = priorityItems.first { return first.trackID }
        guard let currentIndex else { return items.first?.trackID }
        if repeatMode == .one { return items[currentIndex].trackID }

        if isShuffled {
            guard let position = shuffleOrder.firstIndex(of: currentIndex) else { return nil }
            if position + 1 < shuffleOrder.count { return items[shuffleOrder[position + 1]].trackID }
            return repeatMode == .all ? shuffleOrder.first.map { items[$0].trackID } : nil
        }
        if currentIndex + 1 < items.count { return items[currentIndex + 1].trackID }
        return repeatMode == .all ? items.first?.trackID : nil
    }

    /// Avance et renvoie la nouvelle piste courante.
    /// - Parameter userInitiated: un saut manuel ignore `repeat one`.
    mutating func advance(userInitiated: Bool = false) -> UUID? {
        if !priorityItems.isEmpty {
            let item = priorityItems.removeFirst()
            // On matérialise l'élément prioritaire dans la file principale
            // pour que « précédent » puisse y revenir.
            let insertion = (currentIndex.map { $0 + 1 }) ?? 0
            items.insert(item, at: min(insertion, items.count))
            currentIndex = min(insertion, items.count - 1)
            regenerateShuffleOrder(keepingCurrent: true)
            return item.trackID
        }

        guard !items.isEmpty else { return nil }
        guard let current = currentIndex else {
            currentIndex = isShuffled ? shuffleOrder.first : 0
            return currentTrackID
        }

        if repeatMode == .one && !userInitiated { return items[current].trackID }

        if isShuffled {
            guard let position = shuffleOrder.firstIndex(of: current) else {
                currentIndex = shuffleOrder.first
                return currentTrackID
            }
            if position + 1 < shuffleOrder.count {
                currentIndex = shuffleOrder[position + 1]
            } else if repeatMode == .all {
                regenerateShuffleOrder(keepingCurrent: false)
                currentIndex = shuffleOrder.first
            } else {
                return nil
            }
        } else {
            if current + 1 < items.count {
                currentIndex = current + 1
            } else if repeatMode == .all {
                currentIndex = 0
            } else {
                return nil
            }
        }
        return currentTrackID
    }

    mutating func rewind() -> UUID? {
        guard let current = currentIndex, !items.isEmpty else { return nil }

        if isShuffled {
            guard let position = shuffleOrder.firstIndex(of: current) else { return nil }
            if position > 0 {
                currentIndex = shuffleOrder[position - 1]
            } else if repeatMode == .all {
                currentIndex = shuffleOrder.last
            } else {
                return items[current].trackID
            }
        } else {
            if current > 0 {
                currentIndex = current - 1
            } else if repeatMode == .all {
                currentIndex = items.count - 1
            } else {
                return items[current].trackID
            }
        }
        return currentTrackID
    }

    /// Saute directement à un élément visible dans la vue file d'attente.
    mutating func jump(to itemID: UUID) -> UUID? {
        if let index = priorityItems.firstIndex(where: { $0.id == itemID }) {
            let item = priorityItems[index]
            priorityItems.removeSubrange(0...index)
            let insertion = (currentIndex.map { $0 + 1 }) ?? 0
            items.insert(item, at: min(insertion, items.count))
            currentIndex = min(insertion, items.count - 1)
            regenerateShuffleOrder(keepingCurrent: true)
            return item.trackID
        }
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return nil }
        currentIndex = index
        return items[index].trackID
    }

    // MARK: - Aléatoire

    mutating func setShuffled(_ shuffled: Bool) {
        guard shuffled != isShuffled else { return }
        isShuffled = shuffled
        regenerateShuffleOrder(keepingCurrent: true)
    }

    /// Reconstruit la permutation aléatoire.
    /// - Parameter keepingCurrent: place la piste en cours en tête pour que
    ///   l'activation du mode aléatoire n'interrompe pas la lecture.
    mutating func regenerateShuffleOrder(keepingCurrent: Bool) {
        guard isShuffled, !items.isEmpty else {
            shuffleOrder = Array(items.indices)
            return
        }
        var order = Array(items.indices).shuffled()
        if keepingCurrent, let current = currentIndex,
           let position = order.firstIndex(of: current), position != 0 {
            order.swapAt(0, position)
        }
        shuffleOrder = order
    }

    /// Vue ordonnée des prochaines pistes, pour l'interface « File d'attente ».
    func upcomingItems(limit: Int = 200) -> [QueueItem] {
        var result = priorityItems
        guard let current = currentIndex else { return Array(result.prefix(limit)) }

        if isShuffled {
            if let position = shuffleOrder.firstIndex(of: current) {
                result += shuffleOrder[(position + 1)...].map { items[$0] }
            }
        } else if current + 1 < items.count {
            result += items[(current + 1)...]
        }
        return Array(result.prefix(limit))
    }
}
