import SwiftUI

/// Sin distracciones, gratis: la Concentración del iPhone con dos atajos, el aviso al salir, las
/// apps permitidas y, para los días difíciles, Acceso guiado.
struct DistractionSheet: View {
    @AppStorage(Preferences.focusIsolates) private var isolates = false
    @AppStorage(LeaveGuard.Keys.enabled) private var warnsOnLeave = true

    var body: some View {
        Form {
            Section {
                // shortcut: guía para crearlos a mano; con los enlaces de iCloud de los atajos, «Instalar» los abriría directamente.
                NavigationLink { GuideScreen(.isolation) } label: {
                    row("Atajos de Concentración", "Encender al empezar y apagar al terminar", symbol: "square.2.layers.3d", value: "Instalar")
                }
                NavigationLink { GuideScreen(.focusMode) } label: {
                    row("Concentración del iPhone", "Elige qué apps y personas te avisan", symbol: "moon.fill", value: "Abrir")
                }
            } header: {
                Text("Se prepara una vez")
            } footer: {
                Text("Planaby enciende tu Concentración al empezar y la apaga al terminar con estos dos atajos.")
            }

            Section("En cada sesión") {
                Toggle(isOn: $isolates) { Label("Silenciar el iPhone", systemImage: "bell.slash.fill") }
                Toggle(isOn: $warnsOnLeave) { Label("Avisarme si salgo", systemImage: "arrow.uturn.backward") }
                NavigationLink { AllowedAppsSettingsView() } label: {
                    Label("Apps permitidas", systemImage: "app.badge.checkmark")
                }
            }

            Section {
                NavigationLink { GuideScreen(.guidedAccess) } label: {
                    row("Quedarme en Planaby", "Cómo activarlo (1 paso)", symbol: "lock.fill", value: nil)
                }
            } header: {
                Text("Para los días difíciles")
            } footer: {
                Text("Con Acceso guiado el iPhone no sale de la app hasta que lo desbloqueas. Se activa una vez en Ajustes y luego basta con pulsar tres veces el botón lateral.")
            }
        }
        .navigationTitle("Sin distracciones")
    }

    private func row(_ title: String, _ detail: String, symbol: String, value: String?) -> some View {
        HStack(spacing: Space.m) {
            Image(systemName: symbol)
                .frame(width: 28)
                .foregroundStyle(Theme.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer(minLength: Space.s)
            if let value {
                Text(value)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.orange)
            }
        }
    }
}
