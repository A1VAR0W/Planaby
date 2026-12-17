import Foundation

/// Dónde suena la música de Enfoque. Spotify y Apple Music se controlan desde Planaby; el resto
/// se abre con su enlace y Planaby solo maneja el volumen del sistema.
enum AudioProvider: String, CaseIterable, Codable, Sendable {
    case spotify, appleMusic, youtubeMusic, youtube, soundcloud, none

    var title: String {
        switch self {
        case .spotify: "Spotify"
        case .appleMusic: "Apple Music"
        case .youtubeMusic: "YouTube Music"
        case .youtube: "YouTube"
        case .soundcloud: "SoundCloud"
        case .none: "Sin música"
        }
    }

    /// Planaby pone, pausa y salta canciones sin salir de la app.
    var isControlled: Bool { self == .spotify || self == .appleMusic }

    /// El proveedor de un enlace pegado; nil si no es de ninguno conocido.
    static func detect(_ text: String) -> AudioProvider? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else { return nil }
        if scheme == "spotify" { return .spotify }
        guard scheme == "https", let host = url.host()?.lowercased() else { return nil }
        if host.hasSuffix("spotify.com") { return .spotify }
        if host == "music.apple.com" { return .appleMusic }
        if host == "music.youtube.com" { return .youtubeMusic }
        if host.hasSuffix("youtube.com") || host == "youtu.be" { return .youtube }
        if host.hasSuffix("soundcloud.com") { return .soundcloud }
        return nil
    }
}

/// Enfoque empieza en horizontal en el iPhone; si ya lo está (o es un iPad), no se pide nada.
enum FocusOrientation {
    static func requestsLandscape(isPhone: Bool, isLandscape: Bool) -> Bool {
        isPhone && !isLandscape
    }
}
