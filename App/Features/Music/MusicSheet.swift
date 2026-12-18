import SwiftUI

/// Dónde suena la música de Enfoque y qué lista se pone al concentrarte y al descansar.
struct MusicSheet: View {
    @AppStorage(AudioHub.key) private var providerRaw = ""
    @AppStorage(MusicLinks.Keys.focus) private var focusLink = ""
    @AppStorage(MusicLinks.Keys.rest) private var restLink = ""
    @AppStorage(MusicLinks.Keys.autoOpen) private var autoOpen = false
    @AppStorage(AppleMusicController.Keys.focus) private var appleFocus = ""
    @AppStorage(AppleMusicController.Keys.rest) private var appleRest = ""
    @State private var apple = AppleMusicController.shared
    @State private var playlists: [AppleMusicController.Playlist] = []

    var body: some View {
        let provider = AudioHub.provider(providerRaw)
        Form {
            Section("Dónde suena") {
                ForEach(AudioProvider.allCases, id: \.self) { option in
                    Button { providerRaw = option.rawValue } label: {
                        HStack(spacing: Space.m) {
                            Image(systemName: Self.symbol(option))
                                .frame(width: 28)
                                .foregroundStyle(Theme.orange)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.title)
                                if let detail = detail(option) {
                                    Text(detail)
                                        .font(.footnote)
                                        .foregroundStyle(Theme.secondaryText)
                                }
                            }
                            Spacer()
                            if option == provider {
                                Image(systemName: "checkmark")
                                    .fontWeight(.semibold)
                                    .foregroundStyle(Theme.orange)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(option == provider ? .isSelected : [])
                }
            }

            if provider != .none {
                Section {
                    if provider == .appleMusic {
                        appleLists
                    } else {
                        linkField("Al concentrarte", text: $focusLink, provider: provider)
                        linkField("En el descanso", text: $restLink, provider: provider)
                    }
                    Toggle("Ponerla al empezar", isOn: $autoOpen)
                } header: {
                    Text("Qué suena")
                } footer: {
                    Text(provider == .appleMusic
                         ? "Elige entre tus listas. Si ya suena algo, Planaby no lo corta."
                         : "Pega el enlace de la lista (Compartir › Copiar enlace). Si ya suena algo, Planaby no lo corta.")
                }
            }

            if provider == .spotify {
                Section {
                    NavigationLink { SpotifySettingsView() } label: {
                        LabeledContent("Cuenta de Spotify", value: SpotifyController.shared.isConnected
                                       ? (SpotifyController.shared.accountName ?? "Conectada") : "Sin conectar")
                    }
                } footer: {
                    Text("Conectada, Planaby enseña lo que suena y lo controla. Sin conectar, abre la lista en Spotify.")
                }
            }
        }
        .navigationTitle("Música")
        .sensoryFeedback(.selection, trigger: providerRaw)
        .task(id: provider) {
            guard provider == .appleMusic else { return }
            apple.watch()
            playlists = apple.playlists()
        }
    }

    @ViewBuilder
    private var appleLists: some View {
        if apple.isAuthorized {
            Picker("Al concentrarte", selection: $appleFocus) { playlistOptions }
            Picker("En el descanso", selection: $appleRest) { playlistOptions }
        } else {
            Button("Permitir el acceso a tu música") {
                Task {
                    await apple.requestAccess()
                    playlists = apple.playlists()
                }
            }
        }
    }

    @ViewBuilder
    private var playlistOptions: some View {
        Text("Ninguna").tag("")
        ForEach(playlists) { list in
            Text(list.name).tag(list.id)
        }
    }

    private func linkField(_ title: String, text: Binding<String>, provider: AudioProvider) -> some View {
        LabeledContent(title) {
            TextField("Enlace de \(provider.title)", text: text)
                .textContentType(.URL)
                .keyboardType(.URL)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .multilineTextAlignment(.trailing)
        }
    }

    private func detail(_ provider: AudioProvider) -> String? {
        switch provider {
        case .spotify: SpotifyController.shared.isConnected ? "Conectado · se controla desde Planaby" : "Se abre su app · conéctalo para controlarlo"
        case .appleMusic: "Tus listas · se controla desde Planaby"
        case .youtubeMusic, .youtube, .soundcloud: "Se abre su app · volumen desde Planaby"
        case .none: nil
        }
    }

    private static func symbol(_ provider: AudioProvider) -> String {
        switch provider {
        case .spotify: "dot.radiowaves.left.and.right"
        case .appleMusic: "music.note"
        case .youtubeMusic: "play.circle"
        case .youtube: "play.rectangle"
        case .soundcloud: "cloud"
        case .none: "speaker.slash"
        }
    }
}
