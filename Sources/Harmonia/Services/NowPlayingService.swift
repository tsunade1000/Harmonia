import Foundation
import MediaPlayer
import AppKit
import UserNotifications

/// Actions que les intégrations système peuvent déclencher.
///
/// Le protocole évite une dépendance circulaire : le service n'a pas besoin de
/// connaître `PlayerViewModel`, seulement ce qu'il sait faire.
@MainActor
protocol PlaybackCommandTarget: AnyObject {
    func commandPlay()
    func commandPause()
    func commandTogglePlayPause()
    func commandNext()
    func commandPrevious()
    func commandSeek(to seconds: TimeInterval)
    func commandToggleFavorite()
    var commandIsPlaying: Bool { get }
}

/// Intégration au système : centre « En cours de lecture », touches média,
/// et notifications de changement de piste.
///
/// `MPRemoteCommandCenter` couvre les touches média du clavier, les commandes
/// des casques Bluetooth et le widget du Centre de contrôle : une seule
/// implémentation suffit, sans capture d'événements de bas niveau (qui
/// exigerait par ailleurs l'autorisation « Accessibilité »).
@MainActor
final class NowPlayingService {

    weak var target: PlaybackCommandTarget?

    private let infoCenter = MPNowPlayingInfoCenter.default()
    private let commandCenter = MPRemoteCommandCenter.shared()
    private var notificationsAuthorized = false
    private var lastNotifiedTrackID: UUID?

    init() {
        configureCommands()
    }

    // MARK: - Touches média

    private func configureCommands() {
        commandCenter.playCommand.addTarget { [weak self] _ in
            self?.target?.commandPlay()
            return .success
        }
        commandCenter.pauseCommand.addTarget { [weak self] _ in
            self?.target?.commandPause()
            return .success
        }
        commandCenter.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.target?.commandTogglePlayPause()
            return .success
        }
        commandCenter.nextTrackCommand.addTarget { [weak self] _ in
            self?.target?.commandNext()
            return .success
        }
        commandCenter.previousTrackCommand.addTarget { [weak self] _ in
            self?.target?.commandPrevious()
            return .success
        }
        commandCenter.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.target?.commandSeek(to: positionEvent.positionTime)
            return .success
        }
        // Le geste « J'aime » du Centre de contrôle bascule le favori.
        commandCenter.likeCommand.isEnabled = true
        commandCenter.likeCommand.addTarget { [weak self] _ in
            self?.target?.commandToggleFavorite()
            return .success
        }

        for command in [commandCenter.playCommand, commandCenter.pauseCommand,
                        commandCenter.togglePlayPauseCommand, commandCenter.nextTrackCommand,
                        commandCenter.previousTrackCommand, commandCenter.changePlaybackPositionCommand] {
            command.isEnabled = true
        }
        // Sans intérêt pour un lecteur de fichiers locaux.
        commandCenter.skipForwardCommand.isEnabled = false
        commandCenter.skipBackwardCommand.isEnabled = false
    }

    // MARK: - Centre « En cours de lecture »

    /// Publie la piste courante auprès du système.
    ///
    /// `MPNowPlayingInfoPropertyElapsedPlaybackTime` n'a pas besoin d'être
    /// rafraîchi en continu : le système extrapole à partir du taux de lecture.
    /// On ne le met à jour que lors des changements d'état et des déplacements.
    func update(track: Track?, elapsed: TimeInterval, isPlaying: Bool, artwork: NSImage?) {
        guard let track else {
            infoCenter.nowPlayingInfo = nil
            infoCenter.playbackState = .stopped
            return
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.displayTitle,
            MPMediaItemPropertyArtist: track.displayArtist,
            MPMediaItemPropertyAlbumTitle: track.displayAlbum,
            MPMediaItemPropertyAlbumArtist: track.displayAlbumArtist,
            MPMediaItemPropertyPlaybackDuration: track.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue
        ]
        if let genre = track.genre { info[MPMediaItemPropertyGenre] = genre }
        if track.rating > 0 { info[MPMediaItemPropertyRating] = NSNumber(value: track.rating) }
        if let artwork {
            let size = artwork.size
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: size) { _ in artwork }
        }

        infoCenter.nowPlayingInfo = info
        infoCenter.playbackState = isPlaying ? .playing : .paused
    }

    func clear() {
        infoCenter.nowPlayingInfo = nil
        infoCenter.playbackState = .stopped
    }

    // MARK: - Notifications

    /// Demande l'autorisation d'afficher des notifications.
    ///
    /// Silencieux en cas de refus : la notification de changement de piste est
    /// un agrément, pas une fonctionnalité critique.
    func requestNotificationAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { [weak self] granted, error in
            if let error {
                Log.general.notice("Notifications indisponibles : \(error.localizedDescription, privacy: .public)")
            }
            Task { @MainActor in self?.notificationsAuthorized = granted }
        }
    }

    /// Affiche une notification de changement de piste, si l'application est
    /// en arrière-plan (inutile de notifier ce que l'utilisateur voit déjà).
    func notifyTrackChange(_ track: Track, artwork: NSImage?) {
        guard notificationsAuthorized,
              !NSApp.isActive,
              lastNotifiedTrackID != track.id else { return }
        lastNotifiedTrackID = track.id

        let content = UNMutableNotificationContent()
        content.title = track.displayTitle
        content.subtitle = track.displayArtist
        content.body = track.displayAlbum
        content.sound = nil

        if let artwork, let data = ImageUtilities.jpegData(from: artwork, maxDimension: 256) {
            let url = FileUtilities.cachesDirectory.appendingPathComponent("notification-artwork.jpg")
            if (try? data.write(to: url)) != nil,
               let attachment = try? UNNotificationAttachment(identifier: "artwork", url: url) {
                content.attachments = [attachment]
            }
        }

        let request = UNNotificationRequest(identifier: "track-\(track.id.uuidString)",
                                            content: content,
                                            trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                Log.general.debug("Notification non envoyée : \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
