import SwiftUI

/// Guía para que Atajos pase a Planaby las notificaciones de una app.
/// iOS no deja que una app las lea ni cree la automatización: ese paso es a mano, una vez por app.
/// Los nombres de los botones de Atajos cambian entre versiones, así que se explica qué buscar.
struct NotificationSetupView: View {
    @Environment(\.scenePhase) private var scenePhase
    // Se va y se vuelve de Atajos varias veces: no se pierde el paso.
    @SceneStorage("notificationSetup.step") private var step = 0
    @SceneStorage("notificationSetup.app") private var appRaw = CommApp.whatsapp.rawValue
    @SceneStorage("notificationSetup.name") private var customName = ""
    @SceneStorage("notificationSetup.started") private var started: Double = 0
    @State private var comms = CommsCenter.shared
    @State private var signal: Date?
    @State private var last: IntentLog.Entry?

    private static let isSupported = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27

    private var app: CommApp { CommApp(rawValue: appRaw) ?? .whatsapp }
    private var name: String {
        app == .other ? customName.trimmingCharacters(in: .whitespacesAndNewlines) : app.title
    }
    /// Solo cuenta un aviso llegado desde que se empezó la guía con esta app.
    private var works: Bool { signal.map { $0.timeIntervalSince1970 >= started } ?? false }

    var body: some View {
        let pages = pages
        GuideView(
            title: "Recoger notificaciones", pages: pages, step: $step,
            canContinue: Self.isSupported && !name.isEmpty, finishTitle: "Preparar otra app",
            onFinish: { withAnimation(Motion.reduced) { step = 0 } },
            extra: { page in
                if page == 0 {
                    appChoice
                } else if page == pages.count - 1 {
                    result
                }
            }
        )
        .onAppear(perform: reload)
        .onChange(of: step) { old, new in
            if old == 0, new == 1 { started = Date.now.timeIntervalSince1970 }
            reload()
        }
        .onChange(of: scenePhase) { reload() }
        .onChange(of: comms.revision) { reload() }
    }

    private var pages: [GuidePage] {
        [
            GuidePage(
                symbol: "app.badge.fill", title: "Elige una app",
                warning: Self.isSupported ? nil : "Necesitas iOS 27 o posterior: antes, Atajos no tiene el disparador «Notificación».",
                note: """
                Empieza por una sola. Cuando funcione, repite la guía con las demás. Planaby no puede leer tus \
                notificaciones: se las pasa Atajos. La IA las ordena en el iPhone y nada sale de él. iOS puede no pasar \
                alguna, así que no lo uses para avisos críticos ni quites los originales.
                """
            ),
            GuidePage(
                symbol: "bolt.fill", title: "Crea la automatización",
                lines: [
                    "Abre Atajos y crea un atajo o una automatización nueva.",
                    "Elige «Notificación» (al recibir una notificación).",
                    "En la app, elige \(name). No añadas filtros: así llegan todas.",
                ],
                link: .shortcuts
            ),
            GuidePage(
                symbol: "plus.app.fill", title: "Añade Planaby",
                lines: [
                    "En ese mismo atajo, busca la acción «Filtrar notificación» y elige la de Planaby.",
                    "En su campo «App», pega este nombre.",
                ],
                copies: [GuidePage.Copy(title: "App", value: name)], link: .shortcuts
            ),
            GuidePage(
                symbol: "text.append", title: "Pasa el contenido",
                lines: [
                    "Despliega la acción de Planaby para ver todos sus campos.",
                    "Toca «Título», elige «Entrada del atajo» (la notificación) y, dentro de ella, su título.",
                    "Haz lo mismo con «Subtítulo» y su subtítulo, y con «Texto» y su mensaje o cuerpo.",
                    "Deja vacíos los demás campos y guarda.",
                ],
                link: .shortcuts
            ),
            GuidePage(
                symbol: "lock.open.fill", title: "Que funcione sola",
                lines: [
                    "Comprueba que la automatización está activada. Si puedes ejecutarla sin preguntar, actívalo.",
                    "Si ves una opción para ejecutarla con el iPhone bloqueado, actívala. Suele estar en la información del atajo.",
                    "Mantén activadas las notificaciones de \(name).",
                ],
                link: .shortcuts,
                note: "Si Planaby las recibe sin texto, revisa en Ajustes de iOS que se muestren las previsualizaciones."
            ),
            GuidePage(
                symbol: "checkmark.seal.fill", title: "Pruébalo",
                lines: [
                    "Espera un aviso de \(name) o pide que te escriban, sin tener \(name) abierta.",
                    "Vuelve aquí: se comprueba solo.",
                ],
                note: works
                    ? "Prueba también con el iPhone bloqueado y con la Concentración activada. Lo prioritario sale en Enfoque y todo está en la bandeja."
                    : nil,
                check: GuidePage.Check(
                    isDone: works, text: works ? "Funciona: ha llegado un aviso de \(name)" : "Esperando un aviso de \(name)…"
                )
            ),
        ]
    }

    private var appChoice: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            ChipGrid(
                // Mensajes tiene su propia automatización: con las dos, llegaría todo repetido.
                items: CommApp.allCases.filter { $0 != .messages }, title: \.title,
                isSelected: { $0 == app }, onTap: { appRaw = $0.rawValue }
            )
            if app == .other {
                TextField("Nombre de la app, p. ej. Telegram", text: $customName)
                    .padding(Space.m)
                    .background(Theme.surface, in: .rect(cornerRadius: Theme.cardRadius))
            }
            Text("Para Mensajes hay otra guía: «iMessage y SMS». Si ya conectaste un correo por IMAP, no añadas también su app: llegaría repetido.")
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private var result: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if let last {
                Text("Última recogida: \(last.date.formatted(.relative(presentation: .named))) · \(last.result)")
            }
            Text("Las ordena: \(AIProvider.isAvailable ? "Apple Intelligence" : "reglas sencillas")")
            if let reason = AIProvider.unavailableReason {
                Text(reason)
            }
            if !works {
                DisclosureGroup("No llega nada") {
                    VStack(alignment: .leading, spacing: Space.s) {
                        Text("La app del disparador debe ser \(name), y «App» en la acción debe decir exactamente «\(name)».")
                        Text("Si pone «Vacía» o «sin texto», repite «Pasa el contenido» y revisa las previsualizaciones.")
                        Text("Prueba con otro aviso: iOS no siempre ejecuta la automatización.")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, Space.s)
                }
                .tint(Theme.orange)
            }
        }
        .font(.footnote)
        .foregroundStyle(Theme.secondaryText)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func reload() {
        signal = AppSignals.last(.message, app: NotificationPayload(appName: name).normalized().signalKey)
        last = IntentLog.last(.filter)
    }
}
