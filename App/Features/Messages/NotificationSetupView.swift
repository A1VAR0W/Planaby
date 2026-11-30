import SwiftUI

/// Guía para que Atajos pase a Planaby las notificaciones de una app, con una cosa por pantalla.
/// iOS no deja que una app las lea ni cree la automatización: ese paso es a mano, una vez por app.
/// Los nombres de los botones de Atajos cambian entre versiones, así que se explica qué buscar.
struct NotificationSetupView: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    // Se va y se vuelve de Atajos varias veces: no se pierde el paso.
    @SceneStorage("notificationSetup.step") private var step = 0
    @SceneStorage("notificationSetup.app") private var appRaw = CommApp.whatsapp.rawValue
    @SceneStorage("notificationSetup.name") private var customName = ""
    @SceneStorage("notificationSetup.started") private var started: Double = 0
    @State private var comms = CommsCenter.shared
    @State private var signal: Date?
    @State private var last: IntentLog.Entry?
    @State private var copied = false

    private static let titles = [
        "Elige una app", "Crea la automatización", "Añade Planaby", "Pasa el contenido",
        "Deja que funcione sola", "Pruébalo",
    ]
    private static let isSupported = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27

    private var app: CommApp { CommApp(rawValue: appRaw) ?? .whatsapp }
    private var name: String {
        app == .other ? customName.trimmingCharacters(in: .whitespacesAndNewlines) : app.title
    }
    private var works: Bool { signal.map { $0.timeIntervalSince1970 >= started } ?? false }

    var body: some View {
        Form {
            if !Self.isSupported {
                Label("Necesitas iOS 27 o posterior: antes, Atajos no tiene el disparador «Notificación».", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.orange)
            }

            Section {
                ProgressView(value: Double(step + 1), total: Double(Self.titles.count)) {
                    Text("Paso \(step + 1) de \(Self.titles.count)")
                }
                .tint(Theme.orange)
            }

            Section(Self.titles[min(step, Self.titles.count - 1)]) {
                content
            }

            Section {
                if step < Self.titles.count - 1 {
                    Button("Siguiente") {
                        if step == 0 { started = Date.now.timeIntervalSince1970 }
                        go(to: step + 1)
                    }
                    .font(.headline)
                    .disabled(!Self.isSupported || name.isEmpty)
                } else {
                    Button("Preparar otra app") { go(to: 0) }
                        .font(.headline)
                }
                if step > 0 {
                    Button("Atrás") { go(to: step - 1) }
                }
            } footer: {
                if step == 0 {
                    Text("Planaby no puede leer tus notificaciones: se las pasa Atajos, app por app. La IA las ordena en el iPhone y nada sale de él. iOS puede no pasar alguna, así que no lo uses para avisos críticos ni quites los originales.")
                }
            }
        }
        .navigationTitle("Recoger notificaciones")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .onChange(of: scenePhase) { reload() }
        .onChange(of: comms.revision) { reload() }
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case 0:
            Picker("App", selection: $appRaw) {
                // Mensajes tiene su propia automatización: con las dos, llegaría todo repetido.
                ForEach(CommApp.allCases.filter { $0 != .messages }) { Text($0.title).tag($0.rawValue) }
            }
            if app == .other {
                TextField("Nombre de la app, p. ej. Telegram", text: $customName)
            }
            Text("Empieza por una sola. Cuando funcione, repites la guía con las demás. Para Mensajes, usa «iMessage y SMS» en el filtro de mensajes. Si ya conectaste un correo por IMAP, no añadas también su app: llegaría repetido.")
                .foregroundStyle(Theme.secondaryText)
        case 1:
            line("1.circle", "Abre Atajos y crea un atajo o una automatización nueva.")
            line("2.circle", "Como automatización, elige «Notificación» (al recibir una notificación).")
            line("3.circle", "En la app, elige \(name). No añadas ningún filtro: así llegan todas.")
            openShortcuts
        case 2:
            line("1.circle", "En ese mismo atajo, añade una acción y busca «Filtrar notificación». Elige la de Planaby.")
            line("2.circle", "En el campo «App» de la acción, pega este nombre:")
            LabeledContent(name) {
                Button(copied ? "Copiado" : "Copiar") {
                    UIPasteboard.general.string = name
                    copied = true
                }
            }
            openShortcuts
        case 3:
            line("1.circle", "Despliega la acción de Planaby para ver todos sus campos.")
            line("2.circle", "Toca «Título», elige la variable «Entrada del atajo» (la notificación) y, dentro de ella, su título.")
            line("3.circle", "Haz lo mismo con «Subtítulo» y su subtítulo, y con «Texto» y su mensaje o cuerpo.")
            line("4.circle", "Deja vacíos los demás campos y guarda.")
            openShortcuts
        case 4:
            line("1.circle", "Comprueba que la automatización está activada. Si ves una opción para ejecutarla sin preguntar, actívala.")
            line("2.circle", "Si ves una opción de privacidad para ejecutar el atajo con el iPhone bloqueado, actívala. Suele estar en la información del atajo.")
            line("3.circle", "Mantén activadas las notificaciones de \(name). Si Planaby las recibe sin texto, revisa en Ajustes de iOS que se muestren las previsualizaciones.")
            openShortcuts
        default:
            line("1.circle", "Pide a alguien que te mande un mensaje por \(name) o espera a su próximo aviso, sin tener \(name) abierta.")
            line("2.circle", "Vuelve aquí. Se comprueba solo.")
            Label(
                works ? "Funciona: Planaby ha recibido un aviso de \(name)" : "Esperando un aviso de \(name)…",
                systemImage: works ? "checkmark.circle.fill" : "hourglass"
            )
            .foregroundStyle(works ? Color.green : Theme.secondaryText)
            if let last {
                LabeledContent("Última recogida") {
                    Text("\(last.date.formatted(.relative(presentation: .named))) · \(last.result)")
                        .multilineTextAlignment(.trailing)
                }
            }
            LabeledContent("Clasifica", value: AIProvider.isAvailable ? "Apple Intelligence" : "Reglas sencillas")
            if let reason = AIProvider.unavailableReason {
                Text(reason)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
            if works {
                Text("Prueba también con el iPhone bloqueado y con la Concentración activada. Lo prioritario sale en Enfoque y todo está en la bandeja. Mientras te concentras, solo lo importante de las apps de Trabajo o Excepción de «Mis apps» y, si lo tienes activado, lo urgente de remitentes prioritarios.")
            } else {
                DisclosureGroup("No llega nada") {
                    line("app.badge", "La app del disparador debe ser \(name), y «App» en la acción debe decir exactamente «\(name)».")
                    line("text.alignleft", "Si pone «Vacía» o «sin texto», repite el paso 4 y revisa las previsualizaciones.")
                    line("arrow.clockwise", "Prueba con otro aviso: iOS no siempre ejecuta la automatización.")
                }
            }
        }
    }

    private var openShortcuts: some View {
        Button("Abrir Atajos", systemImage: "arrow.up.forward.app") {
            if let url = URL(string: "shortcuts://") { openURL(url) }
        }
        .disabled(IsolationController.shared.isDeep)
    }

    private func line(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func go(to new: Int) {
        step = new
        copied = false
        reload()
    }

    private func reload() {
        signal = AppSignals.last(.message, app: NotificationPayload(appName: name).normalized().signalKey)
        last = IntentLog.last(.filter)
    }
}
