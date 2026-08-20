import AppKit
import Combine
import SwiftUI

/// Élément de la barre des menus : contrôle rapide sans passer par la fenêtre.
///
/// Implémenté avec `NSStatusItem` plutôt qu'avec `MenuBarExtra` (macOS 13+),
/// afin de rester compatible avec la cible minimale macOS 12.
@MainActor
final class MenuBarController {

    private var statusItem: NSStatusItem?
    private weak var environment: AppEnvironment?
    private var cancellables = Set<AnyCancellable>()

    /// Rappel déclenché par « Afficher Harmonia ».
    var onActivate: (() -> Void)?
    /// Rappel déclenché par « Mini-lecteur ».
    var onToggleMiniPlayer: (() -> Void)?

    func attach(to environment: AppEnvironment) {
        self.environment = environment

        environment.preferences.$showMenuBarItem
            .sink { [weak self] visible in
                if visible { self?.install() } else { self?.remove() }
            }
            .store(in: &cancellables)

        // Le titre suit la piste et l'état de lecture.
        environment.player.$currentTrack
            .combineLatest(environment.player.$state)
            .sink { [weak self] _, _ in self?.refresh() }
            .store(in: &cancellables)
    }

    private func install() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: "Harmonia")
        item.button?.imagePosition = .imageLeading
        item.menu = buildMenu()
        statusItem = item
        refresh()
    }

    private func remove() {
        guard let statusItem else { return }
        NSStatusBar.system.removeStatusItem(statusItem)
        self.statusItem = nil
    }

    /// Reconstruit le menu à chaque ouverture : les intitulés dépendent de
    /// l'état courant (Lire / Suspendre, piste affichée).
    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = MenuRefresher.shared
        MenuRefresher.shared.builder = { [weak self] in self?.populate($0) }
        populate(menu)
        return menu
    }

    private func populate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let environment else { return }

        if let track = environment.player.currentTrack {
            let title = NSMenuItem(title: track.displayTitle, action: nil, keyEquivalent: "")
            title.isEnabled = false
            menu.addItem(title)

            let subtitle = NSMenuItem(title: "\(track.displayArtist) — \(track.displayAlbum)",
                                      action: nil, keyEquivalent: "")
            subtitle.isEnabled = false
            menu.addItem(subtitle)
            menu.addItem(.separator())
        }

        let isPlaying = environment.player.isPlaying
        menu.addItem(makeItem(isPlaying ? "player.pause".localized : "player.play".localized,
                              symbol: isPlaying ? "pause.fill" : "play.fill") { [weak self] in
            self?.environment?.player.togglePlayPause()
        })
        menu.addItem(makeItem("player.previous".localized, symbol: "backward.fill") { [weak self] in
            self?.environment?.player.previous()
        })
        menu.addItem(makeItem("player.next".localized, symbol: "forward.fill") { [weak self] in
            self?.environment?.player.next()
        })
        menu.addItem(.separator())

        if environment.player.currentTrack != nil {
            let isFavorite = environment.player.currentTrack?.isFavorite ?? false
            menu.addItem(makeItem(isFavorite ? "track.unfavorite".localized : "track.favorite".localized,
                                  symbol: isFavorite ? "heart.slash" : "heart") { [weak self] in
                self?.environment?.player.commandToggleFavorite()
            })
            menu.addItem(.separator())
        }

        menu.addItem(makeItem("menubar.showWindow".localized, symbol: "macwindow") { [weak self] in
            self?.onActivate?()
        })
        menu.addItem(makeItem("menubar.miniPlayer".localized, symbol: "rectangle.on.rectangle") { [weak self] in
            self?.onToggleMiniPlayer?()
        })
        menu.addItem(.separator())
        menu.addItem(makeItem("menubar.quit".localized, symbol: "power") {
            NSApp.terminate(nil)
        })
    }

    private func makeItem(_ title: String, symbol: String, action: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(BlockTarget.invoke), keyEquivalent: "")
        let target = BlockTarget(action: action)
        item.target = target
        item.representedObject = target      // conserve la cible en vie
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return item
    }

    private func refresh() {
        guard let environment, let button = statusItem?.button else { return }
        let symbol = environment.player.isPlaying ? "music.note" : "music.note.list"
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Harmonia")

        // Titre abrégé : au-delà, la barre des menus devient illisible.
        if let track = environment.player.currentTrack, environment.player.isPlaying {
            let text = track.displayTitle
            button.title = " " + (text.count > 28 ? String(text.prefix(27)) + "…" : text)
        } else {
            button.title = ""
        }
        button.toolTip = environment.player.currentTrack.map {
            "\($0.displayTitle) — \($0.displayArtist)"
        } ?? "Harmonia"
    }
}

/// Cible Objective-C conservant une fermeture Swift.
private final class BlockTarget: NSObject {
    private let action: () -> Void
    init(action: @escaping () -> Void) { self.action = action }
    @objc func invoke() { action() }
}

/// Reconstruit le menu juste avant son ouverture.
private final class MenuRefresher: NSObject, NSMenuDelegate {
    static let shared = MenuRefresher()
    var builder: ((NSMenu) -> Void)?
    func menuWillOpen(_ menu: NSMenu) { builder?(menu) }
}
