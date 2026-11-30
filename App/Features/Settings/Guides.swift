import SwiftUI

/// Todo lo que hay que hacer a mano fuera de Planaby, paso a paso. Las de notificaciones y StandBy
/// tienen su propia pantalla porque comprueban más cosas.
enum Guide: String {
    case focusMode, isolation, block, messages, mailPassword, mailCheck, outlook, spotify, charger, controls, guidedAccess

    var title: String {
        switch self {
        case .focusMode: "Concentración y filtro"
        case .isolation: "Los dos atajos de «Aislarme»"
        case .block: "Frenar las apps que evito"
        case .messages: "iMessage y SMS"
        case .mailPassword: "Contraseña para el correo"
        case .mailCheck: "Correo con Planaby cerrada"
        case .outlook: "Calendario de Outlook y Teams"
        case .spotify: "Spotify"
        case .charger: "Abrir al conectar el cargador"
        case .controls: "Centro de Control y botón de Acción"
        case .guidedAccess: "Aislamiento profundo"
        }
    }

    var symbol: String {
        switch self {
        case .focusMode: "moon.fill"
        case .isolation: "square.2.layers.3d"
        case .block: "wand.and.stars"
        case .messages: "message.fill"
        case .mailPassword: "key.fill"
        case .mailCheck: "envelope.badge.fill"
        case .outlook: "calendar.badge.plus"
        case .spotify: "music.note"
        case .charger: "powerplug.fill"
        case .controls: "switch.2"
        case .guidedAccess: "lock.fill"
        }
    }

    /// La última señal real. nil si no ha llegado o si iOS no deja comprobarlo.
    var lastSignal: Date? {
        switch self {
        case .focusMode: return IntentLog.last(.focusFilter)?.date
        case .messages: return AppSignals.last(.message, app: CommApp.messages.rawValue)
        case .block:
            let last = UserDefaults.standard.double(forKey: FrictionGuard.Keys.lastTrigger)
            return last > 0 ? Date(timeIntervalSince1970: last) : nil
        default: return nil
        }
    }

    private func check(waiting: String) -> GuidePage.Check {
        guard let date = lastSignal else { return GuidePage.Check(isDone: false, text: waiting) }
        return GuidePage.Check(isDone: true, text: "Ha llegado una señal · \(date.formatted(.relative(presentation: .named)))")
    }

    @MainActor
    var pages: [GuidePage] {
        switch self {
        case .focusMode: focusModePages
        case .isolation: isolationPages
        case .block: blockPages
        case .messages: messagesPages
        case .mailPassword: mailPasswordPages
        case .mailCheck: mailCheckPages
        case .outlook: outlookPages
        case .spotify: spotifyPages
        case .charger: chargerPages
        case .controls: controlsPages
        case .guidedAccess: guidedAccessPages
        }
    }

    // MARK: - Aislamiento

    private var focusModePages: [GuidePage] {
        [
            GuidePage(
                symbol: "iphone", title: "Cada uno hace su parte",
                lines: [
                    "La Concentración de iOS es la que silencia apps y personas. Planaby no puede callar las de otras apps.",
                    "Planaby ordena lo que tú le pasas (Atajos y correo) y, mientras te concentras, solo enseña lo importante de trabajo.",
                    "Todo se clasifica en el iPhone. En la pantalla bloqueada solo sale cuántos hay, nunca quién escribe.",
                ],
                isInfo: true
            ),
            GuidePage(
                symbol: "moon.fill", title: "Abre tu Concentración",
                lines: [
                    "Abre Ajustes del iPhone › Concentración.",
                    "Entra en Trabajo. Si no existe, créala con «+».",
                ],
                link: .settings,
                note: "El botón abre los ajustes de Planaby: vuelve atrás hasta «Concentración». iOS no deja abrirla directamente."
            ),
            GuidePage(
                symbol: "person.2.fill", title: "Elige quién puede sonar",
                lines: [
                    "En «Apps», elige permitir notificaciones de Planaby y de tus apps de trabajo, como Teams u Outlook.",
                    "En «Personas», deja solo a quien de verdad pueda interrumpirte (o a nadie).",
                    "No añadas las personales: quedan silenciadas y las verás al salir.",
                ]
            ),
            GuidePage(
                symbol: "line.3.horizontal.decrease.circle.fill", title: "Conecta Planaby",
                lines: [
                    "En esa Concentración, ve a los filtros › «Añadir filtro» › Planaby.",
                    "Elige el plan Trabajo y guarda.",
                    "Enciéndela y apágala una vez. Después vuelve aquí.",
                ],
                note: "Así Planaby cambia de plan con ella. Si la enciendes en los 2 minutos siguientes a tocar «Aislarme», se queda el plan con el que empezaste.",
                check: check(waiting: "Esperando la primera señal…")
            ),
        ]
    }

    private var isolationPages: [GuidePage] {
        let enter = IsolationShortcut.enter, exit = IsolationShortcut.exit
        var test = GuidePage(
            symbol: "checkmark.seal.fill", title: "Pruébalo",
            lines: [
                "Toca el botón: se abre Atajos, se enciende la Concentración y vuelves a Planaby. La primera vez iOS puede pedir permiso.",
                "Para apagarla, abre «\(exit.rawValue)» en Atajos o usa el Centro de Control.",
            ],
            note: "«Aislarme» abre el primero. Al terminar en Planaby, el segundo se abre solo si la Concentración la encendió «Aislarme».",
            check: SystemFocusState.isOn()
                ? GuidePage.Check(isDone: true, text: "Concentración encendida")
                : GuidePage.Check(isDone: false, text: "Para comprobarlo aquí hace falta el filtro de «Concentración y filtro»")
        )
        if let url = enter.url { test.link = .url("Probar «\(enter.rawValue)»", url) }
        return [
            GuidePage(
                symbol: "moon.fill", title: "El atajo para entrar",
                lines: [
                    "Copia el nombre y toca «Crear el atajo».",
                    "Añade la acción «Definir modo de concentración» y déjala en: activar Trabajo hasta que se desactive.",
                    "Ponle al atajo el nombre copiado, tal cual, y guarda.",
                ],
                copies: [GuidePage.Copy(title: "Nombre exacto", value: enter.rawValue)], link: .newShortcut
            ),
            GuidePage(
                symbol: "sun.max.fill", title: "El atajo para salir",
                lines: [
                    "Copia este otro nombre y crea otro atajo.",
                    "Añade la misma acción, ahora en: desactivar Trabajo.",
                    "Ponle el nombre copiado y guarda.",
                ],
                copies: [GuidePage.Copy(title: "Nombre exacto", value: exit.rawValue)], link: .newShortcut,
                note: "Si cambias el nombre de uno, Planaby no podrá abrirlo."
            ),
            test,
        ]
    }

    private var guidedAccessPages: [GuidePage] {
        [
            GuidePage(
                symbol: "lock.fill", title: "El iPhone, solo con Planaby",
                lines: [
                    "Se llama Acceso Guiado, es de iOS y se enciende siempre a mano: Planaby no puede hacerlo.",
                    "Mientras está activo, Planaby no ofrece abrir otras apps.",
                ],
                isInfo: true,
                warning: "Según Apple, con Acceso Guiado no están disponibles Detección de Accidentes ni los servicios de emergencia."
            ),
            GuidePage(
                symbol: "gearshape.fill", title: "Prepáralo una vez",
                lines: [
                    "Abre Ajustes del iPhone › Accesibilidad › Acceso Guiado y actívalo.",
                    "En «Ajustes de código», pon un código que recuerdes: lo necesitas para salir.",
                ],
                link: .settings
            ),
            GuidePage(
                symbol: "arrow.right.circle.fill", title: "Entrar",
                lines: [
                    "Con Planaby abierta, pulsa tres veces el botón lateral.",
                    "Si aparece una lista, elige «Acceso Guiado».",
                    "Toca «Iniciar».",
                ],
                note: "Antes de entrar, mira cómo se sale en la pantalla siguiente."
            ),
            GuidePage(
                symbol: "arrow.uturn.left.circle.fill", title: "Salir",
                lines: [
                    "Pulsa tres veces el botón lateral.",
                    "Escribe el código.",
                    "Toca «Finalizar».",
                ]
            ),
        ]
    }

    @MainActor
    private var blockPages: [GuidePage] {
        let chosen = (UserDefaults.standard.string(forKey: FrictionGuard.Keys.apps) ?? "")
            .split(separator: ",").compactMap { BlockableApp(rawValue: String($0)) }
        let names = Self.joined(chosen.map(\.name))
        let action = chosen.count == 1 ? "Bloquear \(chosen[0].name)" : "Bloquear la app que se abre"
        var test = GuidePage(
            symbol: "checkmark.seal.fill", title: "Pruébalo",
            lines: ["Abre una de esas apps.", "Vuelve aquí: se comprueba solo."],
            note: "Planaby solo te frena cuando toca según «Cuándo» (por ejemplo, solo concentrándote).",
            check: check(waiting: "Esperando la primera señal…")
        )
        if let app = chosen.first, let url = FrictionGuard.url(for: app.name) { test.link = .url("Abrir \(app.name)", url) }
        return [
            GuidePage(
                symbol: "hand.raised.fill", title: "Una pausa antes de abrirlas",
                lines: [
                    "Es opcional: Planaby ya te avisa si sales mientras te concentras. Esto añade una pausa para respirar al abrir las apps que elijas.",
                    chosen.isEmpty
                        ? "Antes, elige alguna en «Mis apps» con «Evitar». Si la tuya no está, elige cualquiera y en Atajos marca la tuya."
                        : "Has elegido \(names). Se cambian en «Mis apps», con «Evitar».",
                ],
                isInfo: true
            ),
            GuidePage(
                symbol: "bolt.fill", title: "Crea la automatización",
                lines: [
                    "Abre Atajos, ve a «Automatización» y toca «+».",
                    "Elige «App», marca \(names) y deja «Se abre».",
                    "Elige «Ejecutar inmediatamente» y toca «Siguiente».",
                ],
                link: .shortcuts
            ),
            GuidePage(
                symbol: "wand.and.stars", title: "Añade Planaby",
                lines: [
                    "Toca «Nueva automatización en blanco».",
                    "Busca «Bloquear» y elige «\(action)», de Planaby.",
                    "Guarda. No hay que escribir nada más.",
                ],
                link: .shortcuts,
                note: "Se hace una sola vez. Después se enciende y se apaga en Planaby con «Frenar al abrirlas»."
            ),
            test,
        ]
    }

    private static func joined(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "las apps que te distraen" }
        return names.dropLast().joined(separator: ", ") + " y " + (names.last ?? "")
    }

    // MARK: - Mensajes y correo

    private var messagesPages: [GuidePage] {
        [
            GuidePage(
                symbol: "message.fill", title: "Crea la automatización",
                lines: [
                    "Abre Atajos, ve a «Automatización», crea una nueva y elige «Mensaje».",
                    "Elige de quién, o cualquiera.",
                    "Elige «Ejecutar inmediatamente».",
                ],
                link: .shortcuts,
                note: "iOS no deja a otras apps leer tus mensajes: esta automatización los pasa uno a uno y nada sale del iPhone."
            ),
            GuidePage(
                symbol: "tray.and.arrow.down.fill", title: "Añade Planaby",
                lines: [
                    "Añade la acción «Filtrar mensaje», de Planaby.",
                    "En «Mensaje», pon la Entrada del atajo.",
                    "En «Remitente», el remitente del mensaje. Guarda.",
                ],
                link: .shortcuts
            ),
            GuidePage(
                symbol: "checkmark.seal.fill", title: "Pruébalo",
                lines: ["Pide a alguien que te mande un mensaje.", "Vuelve aquí: se comprueba solo."],
                check: check(waiting: "Esperando el primer mensaje…")
            ),
        ]
    }

    private var mailPasswordPages: [GuidePage] {
        [
            GuidePage(
                symbol: "key.fill", title: "Una contraseña solo para Planaby",
                lines: [
                    "Gmail e iCloud piden una «contraseña de aplicación» en lugar de la normal. Puedes anularla cuando quieras.",
                    "Planaby la guarda en el Llavero del iPhone.",
                    "Las cuentas de Microsoft 365 del trabajo suelen tener IMAP bloqueado.",
                ],
                isInfo: true
            ),
            GuidePage(
                symbol: "lock.rotation", title: "Créala",
                lines: [
                    "Gmail: Cuenta de Google › Seguridad › Contraseñas de aplicaciones.",
                    "iCloud: entra en account.apple.com y busca «Contraseñas específicas de apps».",
                    "Crea una, llámala Planaby y cópiala.",
                ],
                note: "Haz solo la de tu proveedor. Suele hacer falta tener activada la verificación en dos pasos."
            ),
            GuidePage(
                symbol: "envelope.fill", title: "Pégala en Planaby",
                lines: [
                    "Vuelve a «Filtro de mensajes» › Correo.",
                    "Elige tu proveedor, escribe tu correo y pega la contraseña.",
                    "Toca «Conectar»: Planaby comprueba en ese momento que funciona.",
                ]
            ),
        ]
    }

    private var mailCheckPages: [GuidePage] {
        [
            GuidePage(
                symbol: "envelope.badge.fill", title: "Que mire el correo solo",
                lines: [
                    "Abre Atajos, ve a «Automatización», crea una nueva y elige «Hora del día».",
                    "Elige la hora y «Ejecutar inmediatamente».",
                    "Añade la acción «Comprobar correo», de Planaby.",
                ],
                link: .shortcuts,
                note: "Crea una por cada hora a la que quieras mirarlo. Sin ellas, Planaby lo mira al abrirse. Nunca marca los correos como leídos."
            ),
        ]
    }

    // MARK: - Calendario y música

    private var outlookPages: [GuidePage] {
        var start = GuidePage(
            symbol: "globe", title: "Abre Outlook en el navegador",
            lines: [
                "Entra con tu cuenta. También puedes hacerlo en el ordenador.",
                "Abre Configuración (⚙) › Calendario › Calendarios compartidos.",
            ]
        )
        if let url = URL(string: "https://outlook.office.com") { start.link = .url("Abrir Outlook", url) }
        return [
            start,
            GuidePage(
                symbol: "calendar.badge.plus", title: "Publica tu calendario",
                lines: [
                    "En «Publicar un calendario», elige Calendario.",
                    "Elige «Puede ver todos los detalles» o, si prefieres no compartir los títulos, «Puede ver cuándo estoy ocupado».",
                    "Toca Publicar.",
                ],
                note: "Si no aparece «Publicar un calendario», tu empresa lo tiene desactivado."
            ),
            GuidePage(
                symbol: "link", title: "Pega el enlace",
                lines: [
                    "Copia el enlace ICS.",
                    "Vuelve a «Calendarios externos» y toca «Añadir calendario de Outlook».",
                    "Pégalo y toca «Añadir»: Planaby lo comprueba al momento.",
                ],
                warning: "Trata el enlace como una contraseña: quien lo tenga puede ver tu calendario. Puedes dejar de publicarlo en Outlook cuando quieras.",
                note: "Las reuniones de Teams están en ese calendario, así que llegan solas."
            ),
        ]
    }

    @MainActor
    private var spotifyPages: [GuidePage] {
        var start = GuidePage(
            symbol: "music.note", title: "Crea tu app de Spotify",
            lines: [
                "Abre el panel de Spotify y entra con tu cuenta.",
                "Pulsa «Create app» y ponle de nombre Planaby.",
            ],
            note: "Es gratis, se hace una sola vez y no usa ningún App ID de tu cuenta de Apple."
        )
        if let url = URL(string: "https://developer.spotify.com/dashboard") { start.link = .url("Abrir el panel de Spotify", url) }
        return [
            start,
            GuidePage(
                symbol: "doc.on.clipboard", title: "Pega estos dos datos",
                lines: [
                    "En «Redirect URIs», pega el primero y añádelo.",
                    "Marca «iOS» y, en Bundle ID, pega el segundo.",
                    "Acepta y guarda.",
                ],
                copies: [
                    GuidePage.Copy(title: "Redirect URI", value: SpotifyController.redirectURI),
                    GuidePage.Copy(title: "Bundle ID", value: SpotifySettingsView.bundleID),
                ],
                note: "El Bundle ID es el de este iPhone (SideStore le añade tu Team ID). «Web API» es opcional: con ella, Planaby también ve lo que suena con Spotify cerrado o en otro dispositivo."
            ),
            GuidePage(
                symbol: "link", title: "Conecta Planaby",
                lines: [
                    "En la app que has creado, abre Settings y copia el «Client ID».",
                    "Vuelve a Ajustes › Spotify y pégalo.",
                    "Con «Web API», toca «Conectar con Spotify». Sin ella, «Conectar solo con la app de Spotify».",
                ],
                note: "El Client ID no es secreto; la sesión se guarda en el Llavero del iPhone."
            ),
        ]
    }

    // MARK: - Accesos rápidos

    private var chargerPages: [GuidePage] {
        [
            GuidePage(
                symbol: "powerplug.fill", title: "El escritorio, al cargar",
                lines: [
                    "Abre Atajos, ve a «Automatización», crea una nueva y elige «Cargador».",
                    "Elige «Está conectado» y «Ejecutar inmediatamente».",
                    "Añade la acción «Abrir modo escritorio», de Planaby.",
                ],
                link: .shortcuts,
                note: "Se abre cada vez que cargues el iPhone. Para que solo lo haga con tu Concentración y en horizontal, usa «StandBy» en su lugar, no las dos."
            ),
        ]
    }

    private var controlsPages: [GuidePage] {
        [
            GuidePage(
                symbol: "switch.2", title: "En el Centro de Control",
                lines: [
                    "Abre el Centro de Control y entra en la edición.",
                    "Toca «Añadir un control» y busca Planaby.",
                    "Elige «Concentración».",
                ]
            ),
            GuidePage(
                symbol: "button.programmable", title: "En el botón de Acción",
                lines: [
                    "Abre Ajustes del iPhone › Botón de Acción.",
                    "Desliza hasta los controles y elige «Concentración», de Planaby.",
                ],
                link: .settings,
                note: "Solo en los iPhone que tienen botón de Acción."
            ),
        ]
    }
}

struct GuideScreen: View {
    let guide: Guide
    @Environment(\.dismiss) private var dismiss
    /// Al volver de Atajos o de Ajustes se releen las señales.
    @Environment(\.scenePhase) private var scenePhase
    @State private var comms = CommsCenter.shared
    @SceneStorage private var step: Int

    init(_ guide: Guide) {
        self.guide = guide
        // Si iOS cierra Planaby mientras se está en Atajos, se sigue por la misma pantalla.
        _step = SceneStorage(wrappedValue: 0, "guide." + guide.rawValue)
    }

    var body: some View {
        _ = (scenePhase, comms.revision)
        return GuideView(title: guide.title, pages: guide.pages, step: $step, onFinish: finish) { _ in
            EmptyView()
        }
    }

    private func finish() {
        step = 0
        dismiss()
    }
}

/// Una fila que abre una guía, con la última señal real si la hay.
struct GuideLink: View {
    let guide: Guide

    var body: some View {
        NavigationLink {
            GuideScreen(guide)
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(guide.title)
                    if let date = guide.lastSignal {
                        Text("Última señal \(date.formatted(.relative(presentation: .named)))")
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            } icon: {
                Image(systemName: guide.symbol)
            }
        }
    }
}

/// Ajustes › Guías paso a paso: todo lo que se hace fuera de Planaby, en un solo sitio.
struct GuidesView: View {
    var body: some View {
        Form {
            Section {
                GuideLink(guide: .focusMode)
                GuideLink(guide: .isolation)
                GuideLink(guide: .block)
                GuideLink(guide: .guidedAccess)
            } header: {
                Text("Concentrarte sin ruido")
            } footer: {
                Text("Para empezar bastan las dos primeras: unos cinco minutos. Todo lo demás es opcional.")
            }
            Section("Mensajes y correo") {
                NavigationLink {
                    NotificationSetupView()
                } label: {
                    Label("Recoger notificaciones (iOS 27)", systemImage: "bell.badge")
                }
                GuideLink(guide: .messages)
                GuideLink(guide: .mailPassword)
                GuideLink(guide: .mailCheck)
            }
            Section("Calendario y música") {
                GuideLink(guide: .outlook)
                GuideLink(guide: .spotify)
            }
            Section("Accesos rápidos") {
                NavigationLink {
                    StandBySetupView()
                } label: {
                    Label("StandBy al cargar", systemImage: "platter.filled.bottom.iphone")
                }
                GuideLink(guide: .charger)
                GuideLink(guide: .controls)
            }
        }
        .navigationTitle("Guías paso a paso")
        .navigationBarTitleDisplayMode(.inline)
    }
}
