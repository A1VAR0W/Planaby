import SwiftUI
import UserNotifications

/// Ajustes › Aislamiento y avisos: preparar el iPhone, las apps y qué pasa al salir de Planaby.
/// «Comprobado» solo aparece cuando ha llegado una señal de verdad.
struct IsolationSettingsView: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(LeaveGuard.Keys.enabled) private var leaveGuard = true
    @AppStorage(LeaveGuard.Keys.grace) private var leaveGrace = LeaveGuard.defaultGrace
    @AppStorage(LeaveGuard.Keys.strict) private var leaveStrict = false
    @AppStorage(FrictionGuard.Keys.lastTrigger) private var lastTrigger: Double = 0
    @AppStorage(FrictionGuard.Keys.apps) private var avoided = ""
    @State private var comms = CommsCenter.shared
    @State private var notifications: UNAuthorizationStatus?

    private var isolation: IsolationController { .shared }

    var body: some View {
        Form {
            Section {
                TimelineView(.periodic(from: .now, by: 20)) { _ in
                    let status = isolation.status()
                    Label(status.title, systemImage: status.symbol)
                }
            } header: {
                Text("Ahora")
            } footer: {
                Text("Es lo último que ha contado iOS. Si quitas el filtro de Planaby con la Concentración encendida, puede quedar anticuado. Se enciende y se apaga con tus dos atajos o en el Centro de Control.")
            }

            prepareSection

            Section {
                NavigationLink {
                    MyAppsView()
                } label: {
                    Label("Mis apps", systemImage: "square.grid.2x2")
                }
                NavigationLink {
                    MessageSettingsView()
                } label: {
                    Label("Filtro de mensajes", systemImage: "tray.full")
                }
            } footer: {
                Text(missingText)
            }

            leaveSection
            deepSection
        }
        .navigationTitle("Aislamiento y avisos")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: scenePhase) {
            if scenePhase == .active { notifications = await NotificationAccess.status() }
        }
    }

    // MARK: - Secciones

    private var prepareSection: some View {
        Section {
            NavigationLink {
                FocusModeGuideView()
            } label: {
                step("Concentración y filtro", "moon.fill", checked("Pruébalo", IntentLog.last(.focusFilter)?.date))
            }
            DisclosureGroup {
                VStack(alignment: .leading, spacing: Space.s) {
                    Text("En Atajos, crea dos atajos con estos nombres exactos:")
                    Text("«\(IsolationShortcut.enter.rawValue)»: acción «Definir modo de concentración», activar Trabajo hasta que se desactive.")
                    Text("«\(IsolationShortcut.exit.rawValue)»: la misma acción, desactivar Trabajo.")
                    Text("«Aislarme» abre el primero. Al terminar en la app, el segundo se abre solo si la Concentración la encendió «Aislarme». Si cambias el nombre de un atajo, Planaby no podrá abrirlo.")
                }
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
                .padding(.vertical, Space.xs)
            } label: {
                step("Dos atajos", "square.2.layers.3d", "Hazlo tú")
            }
            NavigationLink {
                FocusModeGuideView()
            } label: {
                step("Apps y personas que pueden sonar", "person.2", "Hazlo tú")
            }
            if notifications == .notDetermined {
                Button {
                    Task {
                        await NotificationAccess.request()
                        notifications = await NotificationAccess.status()
                    }
                } label: {
                    step("Avisos de Planaby", "bell", "Permitir")
                }
            } else {
                step("Avisos de Planaby", "bell", notificationText)
            }
            NavigationLink {
                NotificationSetupView()
            } label: {
                step("Recoger notificaciones (opcional, iOS 27)", "bell.badge", checked("Pruébalo", IntentLog.last(.filter)?.date))
            }
            NavigationLink {
                BlockSetupView()
            } label: {
                step(
                    "Frenar las apps que evito (opcional)", "wand.and.stars",
                    checked("Pruébalo", lastTrigger > 0 ? Date(timeIntervalSince1970: lastTrigger) : nil)
                )
            }
        } header: {
            Text("Preparar mi iPhone")
        } footer: {
            Text("«Comprobado» significa que ha llegado una señal real, no que siga puesto hoy. «Hazlo tú»: iOS no deja comprobarlo.")
        }
    }

    private var leaveSection: some View {
        Section {
            Toggle(isOn: $leaveGuard) {
                Label("Avisar si salgo de Planaby", systemImage: "hand.raised.fill")
            }
            Picker(selection: $leaveGrace) {
                ForEach(LeaveGuard.graceOptions, id: \.self) { Text(LeaveGuard.minutes(TimeInterval($0))).tag($0) }
            } label: {
                Label("Margen", systemImage: "hourglass")
            }
            .disabled(!leaveGuard)
            Toggle(isOn: $leaveStrict) {
                Label("No contar el rato fuera", systemImage: "lock.fill")
            }
            .disabled(!leaveGuard)
        } header: {
            Text("Control de distracciones")
        } footer: {
            Text(leaveGuard
                ? "Planaby no bloquea apps. Si sales más de \(LeaveGuard.minutes(TimeInterval(leaveGrace))) mientras te concentras, te avisa para volver"
                    + (leaveStrict ? " y ese rato no cuenta." : ".") + " Las apps permitidas se abren desde Enfoque y no cuentan."
                : "Los avisos al salir de Planaby están apagados.")
        }
    }

    private var deepSection: some View {
        Section {
            Label {
                Text("Antes de usarlo: según Apple, con Acceso Guiado no están disponibles Detección de Accidentes ni los servicios de emergencia.")
                    .font(.subheadline.weight(.semibold))
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.orange)
            }
            Text("Acceso Guiado deja el iPhone solo en Planaby. Se activa siempre a mano: Planaby no puede hacerlo.")
                .font(.subheadline)
            DisclosureGroup("Cómo entrar y salir") {
                VStack(alignment: .leading, spacing: Space.s) {
                    Text("Prepararlo: Ajustes de iOS › Accesibilidad › Acceso Guiado. Actívalo y pon un código que recuerdes en «Ajustes de código».")
                    Text("Entrar: abre Planaby, pulsa tres veces el botón lateral y toca «Iniciar». Si aparece una lista, elige «Acceso Guiado».")
                    Text("Salir: pulsa tres veces el botón lateral, escribe el código y toca «Finalizar».")
                }
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
                .padding(.vertical, Space.xs)
            }
        } header: {
            Text("Aislamiento profundo (opcional)")
        } footer: {
            Text("Mientras está activo, Planaby no ofrece abrir otras apps.")
        }
    }

    // MARK: - Ayudas

    private func step(_ title: String, _ symbol: String, _ status: String) -> some View {
        LabeledContent {
            Text(status)
                .multilineTextAlignment(.trailing)
        } label: {
            Label(title, systemImage: symbol)
        }
    }

    private func checked(_ pending: String, _ date: Date?) -> String {
        date.map { "Comprobado · \($0.formatted(.relative(presentation: .named)))" } ?? pending
    }

    private var notificationText: String {
        switch notifications {
        case nil: "…"
        case .denied: "Desactivados en iOS"
        default: "Comprobado"
        }
    }

    private var missingText: String {
        let count = AppChoices.missingAutomations(
            settings: comms.settings, avoided: avoided,
            hasMessageSignal: { AppSignals.last(.message, app: $0.rawValue) != nil }, hasOpenSignal: lastTrigger > 0
        )
        let pending = switch count {
        case 0: "No falta la señal de ninguna automatización."
        case 1: "Queda como mucho 1 automatización de Atajos por crear o probar."
        default: "Quedan como mucho \(count) automatizaciones de Atajos por crear o probar (menos si una incluye varias apps)."
        }
        return pending + " Cuenta las apps con mensajes de Trabajo o Excepción y las que evitas. El correo por IMAP no necesita Atajos."
    }
}
