import AppKit
import Combine

/// Contrôles de lecture dans la Touch Bar des MacBook Pro équipés.
///
/// La Touch Bar n'existe plus sur les modèles récents : l'objet s'installe sans
/// bruit et reste totalement inerte sur les machines qui n'en ont pas.
@MainActor
final class TouchBarController: NSObject, NSTouchBarDelegate {

    private unowned let environment: AppEnvironment
    private var cancellables = Set<AnyCancellable>()
    private var playPauseItem: NSButton?

    private enum ItemIdentifier {
        static let previous = NSTouchBarItem.Identifier("com.harmonia.touchbar.previous")
        static let playPause = NSTouchBarItem.Identifier("com.harmonia.touchbar.playPause")
        static let next = NSTouchBarItem.Identifier("com.harmonia.touchbar.next")
        static let title = NSTouchBarItem.Identifier("com.harmonia.touchbar.title")
        static let favorite = NSTouchBarItem.Identifier("com.harmonia.touchbar.favorite")
    }

    private var titleField: NSTextField?
    private var favoriteButton: NSButton?

    init(environment: AppEnvironment) {
        self.environment = environment
        super.init()
        NSApp.touchBar = makeTouchBar()

        environment.player.$currentTrack
            .combineLatest(environment.player.$state)
            .sink { [weak self] track, state in
                self?.update(track: track, isPlaying: state == .playing)
            }
            .store(in: &cancellables)
    }

    private func makeTouchBar() -> NSTouchBar {
        let touchBar = NSTouchBar()
        touchBar.delegate = self
        touchBar.customizationIdentifier = NSTouchBar.CustomizationIdentifier("com.harmonia.touchbar")
        touchBar.defaultItemIdentifiers = [
            ItemIdentifier.previous,
            ItemIdentifier.playPause,
            ItemIdentifier.next,
            .fixedSpaceSmall,
            ItemIdentifier.title,
            ItemIdentifier.favorite
        ]
        return touchBar
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        switch identifier {
        case ItemIdentifier.previous:
            return button(identifier: identifier, symbol: "backward.fill", action: #selector(previous))
        case ItemIdentifier.playPause:
            let item = button(identifier: identifier, symbol: "play.fill", action: #selector(togglePlayPause))
            playPauseItem = (item as? NSCustomTouchBarItem)?.view as? NSButton
            return item
        case ItemIdentifier.next:
            return button(identifier: identifier, symbol: "forward.fill", action: #selector(next))
        case ItemIdentifier.favorite:
            let item = button(identifier: identifier, symbol: "heart", action: #selector(toggleFavorite))
            favoriteButton = (item as? NSCustomTouchBarItem)?.view as? NSButton
            return item
        case ItemIdentifier.title:
            let item = NSCustomTouchBarItem(identifier: identifier)
            let field = NSTextField(labelWithString: "Harmonia")
            field.lineBreakMode = .byTruncatingTail
            field.alignment = .center
            titleField = field
            item.view = field
            return item
        default:
            return nil
        }
    }

    private func button(identifier: NSTouchBarItem.Identifier,
                        symbol: String,
                        action: Selector) -> NSTouchBarItem {
        let item = NSCustomTouchBarItem(identifier: identifier)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        item.view = NSButton(image: image ?? NSImage(), target: self, action: action)
        return item
    }

    private func update(track: Track?, isPlaying: Bool) {
        playPauseItem?.image = NSImage(systemSymbolName: isPlaying ? "pause.fill" : "play.fill",
                                       accessibilityDescription: nil)
        titleField?.stringValue = track.map { "\($0.displayTitle) — \($0.displayArtist)" } ?? "Harmonia"
        favoriteButton?.image = NSImage(systemSymbolName: (track?.isFavorite ?? false) ? "heart.fill" : "heart",
                                        accessibilityDescription: nil)
    }

    @objc private func togglePlayPause() { environment.player.togglePlayPause() }
    @objc private func next() { environment.player.next() }
    @objc private func previous() { environment.player.previous() }
    @objc private func toggleFavorite() { environment.player.commandToggleFavorite() }
}
