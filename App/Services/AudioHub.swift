import MediaPlayer
import Observation
import UIKit

/// El proveedor de música elegido y lo que suena en él. Spotify y Apple Music se controlan desde
/// Planaby; el resto se abre con su enlace (`MusicLinks`) y solo se maneja el volumen del sistema.
@MainActor
enum AudioHub {
    nonisolated static let key = "audioProvider"

    /// Sin elegir: Spotify si está conectado; si no, el de la lista de concentración pegada.
    static func provider(_ raw: String? = nil) -> AudioProvider {
        if let chosen = AudioProvider(rawValue: raw ?? UserDefaults.standard.string(forKey: key) ?? "") { return chosen }
        if SpotifyController.shared.isConnected { return .spotify }
        return AudioProvider.detect(MusicLinks.link(for: .focus)) ?? .off
    }

    struct NowPlaying {
        let title: String
        let artist: String
        let artwork: UIImage?
        let artworkURL: URL?
        let isPlaying: Bool
    }

    static func nowPlaying(_ provider: AudioProvider) -> NowPlaying? {
        switch provider {
        case .spotify:
            let spotify = SpotifyController.shared
            guard spotify.isConnected, let track = spotify.track else { return nil }
            return NowPlaying(title: track.title, artist: track.artists, artwork: spotify.artwork,
                              artworkURL: track.artworkURL, isPlaying: spotify.isPlaying)
        case .appleMusic:
            let music = AppleMusicController.shared
            guard let title = music.title else { return nil }
            return NowPlaying(title: title, artist: music.artist ?? "", artwork: music.artwork,
                              artworkURL: nil, isPlaying: music.isPlaying)
        case .youtubeMusic, .youtube, .soundcloud, .off:
            return nil
        }
    }

    static func togglePlay(_ provider: AudioProvider) async {
        switch provider {
        case .spotify: await SpotifyController.shared.togglePlay()
        case .appleMusic: AppleMusicController.shared.togglePlay()
        default: break
        }
    }

    static func next(_ provider: AudioProvider) async {
        switch provider {
        case .spotify: await SpotifyController.shared.next()
        case .appleMusic: AppleMusicController.shared.player.skipToNextItem()
        default: break
        }
    }

    static func previous(_ provider: AudioProvider) async {
        switch provider {
        case .spotify: await SpotifyController.shared.previous()
        case .appleMusic: AppleMusicController.shared.player.skipToPreviousItem()
        default: break
        }
    }
}

/// Apple Music con tu biblioteca y el reproductor de la app Música (sigue sonando al salir).
/// shortcut: solo listas de la biblioteca; buscar en el catálogo exige MusicKit, que es de pago.
@Observable
@MainActor
final class AppleMusicController {
    static let shared = AppleMusicController()

    struct Playlist: Identifiable, Hashable {
        let id: String
        let name: String
    }

    enum Keys {
        static let focus = "appleMusicFocusPlaylist"
        static let rest = "appleMusicBreakPlaylist"
    }

    private(set) var isAuthorized = MPMediaLibrary.authorizationStatus() == .authorized
    private(set) var title: String?
    private(set) var artist: String?
    private(set) var artwork: UIImage?
    private(set) var isPlaying = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    var player: MPMusicPlayerController { MPMusicPlayerController.systemMusicPlayer }

    private init() {}

    func requestAccess() async {
        // La versión async: el aviso de iOS llega en otro hilo y un cierre normal heredaría el principal.
        let status = await MPMediaLibrary.requestAuthorization()
        isAuthorized = status == .authorized
        if isAuthorized { watch() }
    }

    func playlists() -> [Playlist] {
        guard isAuthorized else { return [] }
        return (MPMediaQuery.playlists().collections ?? []).compactMap { collection in
            guard let list = collection as? MPMediaPlaylist else { return nil }
            return Playlist(id: String(list.persistentID), name: list.name ?? "Lista sin nombre")
        }
    }

    static func hasPlaylist(for phase: PhaseKind) -> Bool { playlistID(for: phase) != nil }

    private static func playlistID(for phase: PhaseKind) -> UInt64? {
        UInt64(UserDefaults.standard.string(forKey: phase.isBreak ? Keys.rest : Keys.focus) ?? "")
    }

    /// Pone la lista de la fase. false si no hay permiso o la lista ya no existe.
    func play(for phase: PhaseKind) -> Bool {
        guard isAuthorized, let id = Self.playlistID(for: phase) else { return false }
        let query = MPMediaQuery.playlists()
        query.addFilterPredicate(MPMediaPropertyPredicate(value: NSNumber(value: id), forProperty: MPMediaPlaylistPropertyPersistentID))
        guard query.collections?.isEmpty == false else { return false }
        player.setQueue(with: query)
        player.play()
        watch()
        return true
    }

    func togglePlay() {
        if player.playbackState == .playing { player.pause() } else { player.play() }
    }

    func pause() {
        if player.playbackState == .playing { player.pause() }
    }

    /// Escucha la canción y el estado de la app Música. Se puede llamar las veces que haga falta.
    func watch() {
        guard isAuthorized else { return }
        update()
        guard observers.isEmpty else { return }
        player.beginGeneratingPlaybackNotifications()
        let center = NotificationCenter.default
        for name in [Notification.Name.MPMusicPlayerControllerNowPlayingItemDidChange, .MPMusicPlayerControllerPlaybackStateDidChange] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in AppleMusicController.shared.update() }
            })
        }
    }

    private func update() {
        let item = player.nowPlayingItem
        title = item?.title
        artist = item?.artist
        artwork = item?.artwork?.image(at: CGSize(width: 300, height: 300))
        isPlaying = player.playbackState == .playing
    }
}
