import AuthenticationServices
import SwiftUI

/// Ajustes › Música › Spotify: crear la app gratuita de Spotify, pegar su Client ID y conectar.
struct SpotifySettingsView: View {
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @AppStorage(SpotifyController.Keys.clientID) private var clientID = ""
    @State private var connecting = false
    @State private var error: String?
    private let spotify = SpotifyController.shared

    var body: some View {
        Form {
            if spotify.isConnected {
                Section {
                    LabeledContent("Cuenta", value: spotify.accountName ?? (spotify.isWebLinked ? "Conectada" : "Solo con la app de Spotify"))
                    LabeledContent("App de Spotify", value: spotify.isRemoteConnected ? "Conectada" : "Sin conectar")
                    if !spotify.hasSession {
                        Button("Mantener conectado sin abrir Spotify") { spotify.connectWithApp() }
                    }
                    if spotify.needsReconnect {
                        Label("Desconecta y vuelve a conectar para controlar la app de Spotify con tu cuenta gratuita.", systemImage: "arrow.triangle.2.circlepath")
                            .foregroundStyle(Theme.orange)
                    }
                    if !spotify.isRemoteConnected {
                        Button("Conectar con la app de Spotify") { spotify.wakeSpotify() }
                    }
                    if let track = spotify.track {
                        LabeledContent("Suena", value: "\(track.title) · \(track.artists)")
                    }
                    if let error = spotify.lastError {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.orange)
                    }
                    Button("Desconectar", role: .destructive) { spotify.disconnect() }
                } footer: {
                    Text("En Enfoque verás lo que suena con su carátula, y en el modo escritorio el botón ♪ lo pone a pantalla completa. Planaby controla la app de Spotify del iPhone (también con cuenta gratuita); si Spotify estaba cerrado, se abre un instante para despertarlo y vuelve a Planaby." + (spotify.hasSession ? " Si Spotify está dormido (nada sonando un buen rato), al pulsar reproducir se abre un instante para despertarlo." : " Queda configurado aunque cierres Planaby. Sin sesión renovable, el acceso que da Spotify dura una hora: al caducar, el siguiente control abre Spotify un instante y sigue solo, sin volver a Ajustes. «Mantener conectado» lo evita."))
                }
                .task { await spotify.refresh() }
            } else {
                Section {
                    GuideLink(guide: .spotify)
                } footer: {
                    Text("Se hace una sola vez y es gratis. Al final tendrás el Client ID para pegarlo aquí debajo.")
                }

                Section {
                    TextField("Client ID", text: $clientID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.orange)
                    }
                    Button {
                        Task { await connect() }
                    } label: {
                        HStack(spacing: Space.s) {
                            if connecting { ProgressView() }
                            Text(connecting ? "Conectando…" : "Conectar con Spotify")
                        }
                    }
                    .disabled(connecting || clientID.trimmingCharacters(in: .whitespaces).count < 20)
                    Button {
                        spotify.connectWithApp()
                    } label: {
                        HStack(spacing: Space.s) {
                            if spotify.awaitingSession { ProgressView() }
                            Text(spotify.awaitingSession ? "Esperando a Spotify…" : "Conectar solo con la app de Spotify")
                        }
                    }
                    .disabled(connecting || clientID.trimmingCharacters(in: .whitespaces).count < 20)
                    if let message = spotify.lastError {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(Theme.orange)
                    }
                } footer: {
                    Text("«Conectar con Spotify» necesita «Web API»: inicias sesión una vez y Planaby reconecta solo, y ve lo que suena aunque Spotify esté cerrado o en otro dispositivo. «Solo con la app de Spotify» no la usa: Spotify se abre una vez para dar permiso y vuelve; después Planaby lo controla sin abrirlo (solo lo despierta si está dormido y pulsas reproducir).")
                }
            }
        }
        .navigationTitle("Spotify")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// El identificador real de la app instalada (SideStore añade el Team ID al final).
    static let bundleID = Bundle.main.bundleIdentifier ?? "com.alvaro.planaby"

    private func connect() async {
        guard let url = spotify.authorizationURL() else { return }
        connecting = true
        error = nil
        defer { connecting = false }
        do {
            let callback = try await webAuthenticationSession.authenticate(
                using: url, callbackURLScheme: SpotifyController.redirectScheme, preferredBrowserSession: .ephemeral
            )
            try await spotify.finishLogin(callback: callback)
        } catch let failure as ASWebAuthenticationSessionError where failure.code == .canceledLogin {
            return
        } catch {
            self.error = error.localizedDescription
        }
    }
}
