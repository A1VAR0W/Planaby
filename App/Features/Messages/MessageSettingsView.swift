import SwiftUI

/// Ajustes › Aislamiento y avisos › Filtro de mensajes: avisos, la automatización de Mensajes y la cuenta de correo.
struct MessageSettingsView: View {
    @Environment(\.openURL) private var openURL
    @AppStorage(MessageTriage.Keys.notifyLevel) private var notifyLevel = 1
    @State private var comms = CommsCenter.shared
    @State private var host = MailAccount.presets[0].host
    @State private var username = ""
    @State private var password = ""
    @State private var connecting = false
    @State private var connectError: String?
    @State private var confirmingDisconnect = false
    private let mail = MailInbox.shared

    var body: some View {
        Form {
            Section {
                Picker(selection: $notifyLevel) {
                    Text("Solo lo urgente").tag(0)
                    Text("Urgente e importante").tag(1)
                } label: {
                    Label("Avisarme de", systemImage: "bell.badge")
                }
                NavigationLink {
                    SenderRulesView()
                } label: {
                    Label("Remitentes prioritarios", systemImage: "person.crop.circle.badge.checkmark")
                }
                Toggle(isOn: $comms.settings.priorityUrgentBypass) {
                    Label("Dejar pasar lo urgente de prioritarios", systemImage: "person.crop.circle.badge.exclamationmark")
                }
                NavigationLink {
                    FocusModeGuideView()
                } label: {
                    Label("Configurar la Concentración Trabajo", systemImage: "moon.fill")
                }
            } footer: {
                Text("Qué apps son de trabajo o excepción se elige en «Mis apps». Concentrándote solo ves lo importante de ellas; lo personal espera al descanso. Lo que puede esperar y lo irrelevante nunca avisan. Planaby no puede silenciar las notificaciones de otras apps: eso lo hace la Concentración Trabajo del iPhone; la guía de arriba explica cómo dejar pasar Teams y Outlook y callar lo personal.")
            }

            Section {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: Space.s) {
                        Step(number: 1, text: "Atajos › Automatización › Nueva › Notificación. Elige la app (WhatsApp, Teams, Outlook, Gmail, Instagram…) y «Ejecutar inmediatamente». Crea una automatización por app.")
                        Step(number: 2, text: "Añade «Filtrar notificación» de Planaby. En App escribe su nombre; en Título, Subtítulo, Texto y Fecha elige los datos de la notificación que ofrezca Atajos.")
                        Step(number: 3, text: "Si una app no rellena algún dato, déjalo vacío: Planaby clasifica con lo que llegue.")
                    }
                    .padding(.vertical, Space.xs)
                    if let last = IntentLog.last(.filter) {
                        LabeledContent("Última ejecución") {
                            Text("\(last.date.formatted(.relative(presentation: .named))) · \(last.result)")
                                .multilineTextAlignment(.trailing)
                        }
                        .font(.footnote)
                    } else {
                        Text("Aún no se ha ejecutado ninguna vez.")
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    Button("Abrir Atajos") {
                        if let url = URL(string: "shortcuts://") { openURL(url) }
                    }
                    .disabled(IsolationController.shared.isDeep)
                } label: {
                    Label("Notificaciones de otras apps (iOS 27)", systemImage: "bell.badge")
                }
            } footer: {
                Text("Requiere iOS 27 con el disparador «Notificación» en Atajos. No todas las notificaciones llegan ni traen el mensaje completo (depende de cada app y de la vista previa), y Planaby no puede abrir un mensaje concreto: solo la app.")
            }

            Section {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: Space.s) {
                        Step(number: 1, text: "Atajos › Automatización › Nueva › Mensaje. Elige remitentes (o cualquiera) y «Ejecutar inmediatamente».")
                        Step(number: 2, text: "Añade la acción de Planaby «Filtrar mensaje»: en Mensaje pon la Entrada del atajo y en Remitente, el remitente del mensaje.")
                        Step(number: 3, text: "Listo: Apple Intelligence lo clasifica en el iPhone y Planaby solo te avisa si importa.")
                    }
                    .padding(.vertical, Space.xs)
                    Button("Abrir Atajos") {
                        if let url = URL(string: "shortcuts://") { openURL(url) }
                    }
                    .disabled(IsolationController.shared.isDeep)
                } label: {
                    Label("iMessage y SMS", systemImage: "message")
                }
            } footer: {
                Text("iOS no deja a otras apps leer tus mensajes: los pasa la automatización, uno a uno, y nada sale del iPhone.")
            }

            if let account = mail.account {
                Section {
                    LabeledContent("Cuenta", value: account.username)
                    LabeledContent("Servidor", value: account.host)
                    LabeledContent("Última comprobación", value: mail.lastCheck?.formatted(.relative(presentation: .named)) ?? "Todavía no")
                    if let error = mail.lastError {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.orange)
                    }
                    Button("Desconectar", role: .destructive) { confirmingDisconnect = true }
                } header: {
                    Text("Correo")
                } footer: {
                    Text("Planaby mira los correos sin leer al abrirse (como mucho cada 10 minutos) y al deslizar en la bandeja, sin marcarlos como leídos. Para comprobar también con la app cerrada: Atajos › Automatización › Hora del día › cada hora › «Comprobar correo».")
                }
            } else {
                Section {
                    Picker("Proveedor", selection: $host) {
                        ForEach(MailAccount.presets, id: \.host) { preset in
                            Text(preset.name).tag(preset.host)
                        }
                        Text("Otro").tag("")
                    }
                    if !MailAccount.presets.contains(where: { $0.host == host }) {
                        TextField("Servidor IMAP (p. ej. imap.ejemplo.com)", text: $host)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                    }
                    TextField("Correo", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.emailAddress)
                    SecureField("Contraseña de aplicación", text: $password)
                        .textContentType(.password)
                    if let connectError {
                        Label(connectError, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.orange)
                    }
                    Button {
                        Task { await connect() }
                    } label: {
                        HStack(spacing: Space.s) {
                            if connecting { ProgressView() }
                            Text(connecting ? "Conectando…" : "Conectar")
                        }
                    }
                    .disabled(connecting || host.isEmpty || username.isEmpty || password.isEmpty)
                } header: {
                    Text("Correo (IMAP)")
                } footer: {
                    Text("Usa una contraseña de aplicación, no la normal: en Gmail, Cuenta de Google › Seguridad › Contraseñas de aplicaciones; en iCloud, account.apple.com › Contraseñas específicas de apps. Se guarda en el Llavero del iPhone. Las cuentas de Microsoft 365 del trabajo suelen tener IMAP bloqueado.")
                }
            }
        }
        .navigationTitle("Filtro de mensajes")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("¿Desconectar el correo?", isPresented: $confirmingDisconnect, titleVisibility: .visible) {
            Button("Desconectar", role: .destructive) { mail.disconnect() }
        } message: {
            Text("Se borra la contraseña del Llavero. Los correos ya filtrados siguen en la bandeja.")
        }
    }

    private func connect() async {
        connecting = true
        connectError = nil
        defer { connecting = false }
        do {
            try await mail.connect(host: host, username: username, password: password)
            password = ""
            await NotificationAccess.requestIfNeeded()
        } catch {
            connectError = error.localizedDescription
        }
    }
}

private struct Step: View {
    let number: Int
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Text("\(number)")
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(.black)
                .frame(width: 20, height: 20)
                .background(Theme.orange, in: .circle)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
        }
        .accessibilityElement(children: .combine)
    }
}
