import AppIntents
import SwiftUI
import UserNotifications

/// Ajustes, en cuatro grupos según lo que se busca: tu tiempo, concentración, avisos y atajos, y tus
/// datos. Lo largo (música, modo escritorio, notificaciones) va en su propia pantalla.
struct SettingsView: View {
    @Environment(FocusTimer.self) private var timer
    @Environment(MethodLibrary.self) private var library
    @Environment(ModeController.self) private var modes
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    @AppStorage(Preferences.dailyGoalMinutes, store: AppGroup.defaults) private var goalMinutes = Preferences.defaultDailyGoal
    @AppStorage(Preferences.phaseAlerts, store: AppGroup.defaults) private var phaseAlerts = true
    @AppStorage(Preferences.askAfterFocus, store: AppGroup.defaults) private var askAfterFocus = false
    @AppStorage(Preferences.deskKeepAwake) private var keepAwake = true
    @AppStorage(Preferences.deskDimmed) private var dimmed = false
    @AppStorage(Preferences.deskAutoMusic) private var deskAutoMusic = true
    @AppStorage(Preferences.deskNightMode) private var nightMode = true
    @AppStorage(Preferences.deskNightStart) private var nightStart = 22
    @AppStorage(Preferences.deskNightEnd) private var nightEnd = 7
    @AppStorage(MusicLinks.Keys.focus) private var focusMusic = ""
    @AppStorage(MusicLinks.Keys.rest) private var restMusic = ""
    @AppStorage(MusicLinks.Keys.autoOpen) private var musicAutoOpen = false

    @State private var notificationStatus: UNAuthorizationStatus?
    @State private var query = ""

    private static let updatesURL = URL(string: "https://chat-ink.tail552c89.ts.net/planaby/")!

    var body: some View {
        Form {
            if query.isEmpty {
                timeSection
                focusSection
                alertsSection
                dataSection
                aboutSection
            } else {
                results
            }
        }
        .searchable(text: $query, prompt: "Buscar en Ajustes")
        .navigationTitle("Ajustes")
        .task { await refreshNotificationStatus() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refreshNotificationStatus() } }
        }
        .onChange(of: phaseAlerts) {
            // Reprograma (o quita) los avisos de la sesión en marcha.
            timer.sync()
        }
    }

    // MARK: - Secciones

    private var focusSection: some View {
        Section {
            NavigationLink {
                MethodPickerView(dismissesOnSelect: false)
            } label: {
                LabeledContent {
                    Text(library.selected.name)
                } label: {
                    Label("Método", systemImage: "timer")
                }
            }
            Stepper(value: $goalMinutes, in: 15...600, step: 15) {
                LabeledContent {
                    Text(FocusStats.format(TimeInterval(goalMinutes * 60)))
                        .monospacedDigit()
                } label: {
                    Label("Objetivo diario", systemImage: "target")
                }
            }
            Picker(selection: $askAfterFocus) {
                Text("Empezar el descanso").tag(false)
                Text("Preguntar qué hacer").tag(true)
            } label: {
                Label("Al terminar", systemImage: "flag.checkered")
            }
            .onChange(of: askAfterFocus) { _, asks in timer.setAsksAfterFocus(asks) }
            NavigationLink {
                IsolationSettingsView()
            } label: {
                Label("Distracciones y apps", systemImage: "moon.fill")
            }
            NavigationLink {
                Form { musicSection }.navigationTitle("Música")
            } label: {
                LabeledContent {
                    Text(SpotifyController.shared.isConnected ? "Spotify" : "")
                } label: {
                    Label("Música", systemImage: "music.note")
                }
            }
            NavigationLink {
                Form { deskSection }.navigationTitle("Modo escritorio")
            } label: {
                Label("Modo escritorio", systemImage: "platter.filled.bottom.iphone")
            }
        } header: {
            Text("Concentración")
        } footer: {
            Text("El objetivo marca el anillo de Enfoque y la línea de referencia en Progreso. " + (askAfterFocus
                ? "Al terminar la concentración, el descanso espera a que elijas: descansar, seguir o finalizar."
                : "Al terminar la concentración, el descanso empieza solo; durante 30 s puedes elegir seguir o finalizar."))
        }
    }

    private var dataSection: some View {
        let mirror = CalendarMirror.shared
        return Section {
            NavigationLink {
                BackupsView()
            } label: {
                LabeledContent {
                    Text(BackupService.lastAutomaticBackup?.formatted(.relative(presentation: .named)) ?? "Ninguna")
                } label: {
                    Label("Copias, importar y exportar", systemImage: "externaldrive.badge.checkmark")
                }
            }
            NavigationLink {
                LegacyMigrationView()
            } label: {
                Label("Pasar a la 2.0", systemImage: "arrow.right.circle")
            }
            // De la 1.2: solo se ve mientras siga activo, para poder quitarlo.
            if mirror.isEnabled {
                Button(role: .destructive) { mirror.disable() } label: {
                    Label("Quitar el calendario «Planaby» de la 1.2", systemImage: "calendar.badge.minus")
                }
            }
            NavigationLink {
                GuidesView()
            } label: {
                Label("Guías paso a paso", systemImage: "list.number")
            }
        } header: {
            Text("Tus datos")
        } footer: {
            if let error = mirror.lastError {
                Text(error).foregroundStyle(Theme.orange)
            } else if let note = PlanabyStore.recoveryNote {
                Text(note).foregroundStyle(Theme.orange)
            } else {
                Text("Planaby guarda todo al cerrarse y hace una copia de seguridad cada día. Las guías explican lo que se prepara fuera de Planaby.")
            }
        }
    }

    /// Lo que decide cuándo haces cada cosa: espacios, horarios, días libres y lo que Planaby sabe de ti.
    private var timeSection: some View {
        Section {
            NavigationLink {
                SpacesView()
            } label: {
                LabeledContent {
                    Text(CalendarSpaces.shared.spaceSet.spaces.map(\.name).joined(separator: ", "))
                } label: {
                    Label("Espacios y calendarios", systemImage: "square.grid.2x2")
                }
            }
            ForEach(PlanMode.allCases) { mode in
                NavigationLink {
                    ModeScheduleView(mode: mode)
                } label: {
                    LabeledContent {
                        Text(modes.availability(for: mode).summary()).lineLimit(1)
                    } label: {
                        Label(Self.scheduleTitle(mode), systemImage: "clock")
                    }
                }
            }
            NavigationLink {
                DaysOffView(mode: .work)
            } label: {
                LabeledContent {
                    Text(vacationSummary)
                } label: {
                    Label("Vacaciones y festivos", systemImage: "sun.max")
                }
            }
            NavigationLink {
                ExternalCalendarsView()
            } label: {
                LabeledContent {
                    Text(externalSummary)
                } label: {
                    Label("Calendarios externos", systemImage: "calendar.badge.clock")
                }
            }
            NavigationLink {
                PersonalProfileView()
            } label: {
                LabeledContent {
                    Text(PersonalProfile.shared.profile.interviewVersion == nil ? "Sin terminar" : PersonalProfile.shared.bestHoursText)
                } label: {
                    Label("Sobre ti", systemImage: "person.text.rectangle")
                }
            }
            NavigationLink {
                LocalModelView()
            } label: {
                LabeledContent {
                    Text(LocalModel.shared.isActive ? LocalModel.shared.choice.title : "Apple Intelligence")
                } label: {
                    Label("IA de planificación", systemImage: "sparkles")
                }
            }
            Picker(selection: Binding(get: { modes.mode }, set: { modes.set($0) })) {
                ForEach(PlanMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            } label: {
                Label("Modo ahora", systemImage: modes.mode.symbol)
            }
        } header: {
            Text("Tu tiempo")
        } footer: {
            Text("«Vacaciones y festivos» y «Otro horario» también se abren desde el Calendario: botón + o mantén pulsado un día. En modo Normal se silencian los avisos de Trabajo.")
        }
    }

    private var alertsSection: some View {
        Section("Avisos y atajos") {
            NavigationLink {
                Form { notificationsSection }.navigationTitle("Notificaciones")
            } label: {
                LabeledContent {
                    Text(notificationStatus == .denied ? "Desactivadas" : "")
                } label: {
                    Label("Notificaciones", systemImage: "bell")
                }
            }
            NavigationLink {
                Form { shortcutsSection }.navigationTitle("Atajos y Siri")
            } label: {
                Label("Atajos y Siri", systemImage: "command")
            }
        }
    }

    /// Lo que se busca: cada pantalla con palabras con las que la gente la llama.
    private struct Entry: Identifiable {
        let title: String
        let words: String
        let symbol: String
        let view: AnyView
        var id: String { title }
    }

    private var entries: [Entry] {
        [
            Entry(title: "Espacios y calendarios", words: "personal trabajo estudios iphone outlook color", symbol: "square.grid.2x2", view: AnyView(SpacesView())),
            Entry(title: Self.scheduleTitle(.work), words: "horas oficina trayecto días semana bloques", symbol: "clock", view: AnyView(ModeScheduleView(mode: .work))),
            Entry(title: Self.scheduleTitle(.personal), words: "horas días semana bloques", symbol: "clock", view: AnyView(ModeScheduleView(mode: .personal))),
            Entry(title: "Vacaciones y festivos", words: "días libres descanso saldo importar foto calendario laboral escolar", symbol: "sun.max", view: AnyView(DaysOffView(mode: .work))),
            Entry(title: "Calendarios externos", words: "ics suscripción google icloud outlook", symbol: "calendar.badge.clock", view: AnyView(ExternalCalendarsView())),
            Entry(title: "Sobre ti", words: "perfil horas buenas entrevista", symbol: "person.text.rectangle", view: AnyView(PersonalProfileView())),
            Entry(title: "IA de planificación", words: "modelo qwen apple intelligence", symbol: "sparkles", view: AnyView(LocalModelView())),
            Entry(title: "Método de concentración", words: "pomodoro tiempo descanso enfoque", symbol: "timer", view: AnyView(MethodPickerView(dismissesOnSelect: false))),
            Entry(title: "Distracciones y apps", words: "aislamiento bloquear apps concentración salir", symbol: "moon.fill", view: AnyView(IsolationSettingsView())),
            Entry(title: "Música", words: "spotify apple music youtube lista", symbol: "music.note", view: AnyView(Form { musicSection }.navigationTitle("Música"))),
            Entry(title: "Modo escritorio", words: "standby cargar pantalla noche", symbol: "platter.filled.bottom.iphone", view: AnyView(Form { deskSection }.navigationTitle("Modo escritorio"))),
            Entry(title: "Notificaciones", words: "avisos sonido fase permiso", symbol: "bell", view: AnyView(Form { notificationsSection }.navigationTitle("Notificaciones"))),
            Entry(title: "Atajos y Siri", words: "shortcuts voz control", symbol: "command", view: AnyView(Form { shortcutsSection }.navigationTitle("Atajos y Siri"))),
            Entry(title: "Copias, importar y exportar", words: "copia seguridad backup restaurar datos exportar importar markdown json icloud plan estudios ics 1.2", symbol: "externaldrive.badge.checkmark", view: AnyView(BackupsView())),
            Entry(title: "Pasar a la 2.0", words: "migrar 1.2 eventos antiguos", symbol: "arrow.right.circle", view: AnyView(LegacyMigrationView())),
            Entry(title: "Guías paso a paso", words: "ayuda configurar", symbol: "list.number", view: AnyView(GuidesView())),
        ]
    }

    @ViewBuilder
    private var results: some View {
        let found = entries.filter { "\($0.title) \($0.words)".localizedStandardContains(query) }
        Section {
            if found.isEmpty {
                Text("No hay nada con «\(query)».").foregroundStyle(Theme.secondaryText)
            }
            ForEach(found) { entry in
                NavigationLink {
                    entry.view
                } label: {
                    Label(entry.title, systemImage: entry.symbol)
                }
            }
        }
    }

    private var notificationsSection: some View {
        Section {
            switch notificationStatus {
            case .denied:
                Button {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                } label: {
                    Label("Activar en Ajustes de iOS", systemImage: "bell.slash")
                }
                .disabled(IsolationController.shared.isDeep)
            case .notDetermined:
                Button {
                    Task {
                        await NotificationAccess.request()
                        await refreshNotificationStatus()
                    }
                } label: {
                    Label("Permitir notificaciones", systemImage: "bell")
                }
            case nil:
                Label("Comprobando permiso…", systemImage: "bell")
                    .foregroundStyle(Theme.secondaryText)
            default:
                LabeledContent {
                    Text("Permitidas")
                } label: {
                    Label("Permiso", systemImage: "bell.fill")
                }
            }
            Toggle(isOn: $phaseAlerts) {
                Label("Avisar al cambiar de fase", systemImage: "bell.badge")
            }
            .disabled(notificationStatus == .denied)
            NavigationLink {
                AlertSettingsView()
            } label: {
                Label("Avisos de concentración", systemImage: "speaker.wave.2")
            }
            .disabled(!phaseAlerts)
        } header: {
            Text("Notificaciones")
        } footer: {
            Text(notificationStatus == .denied
                 ? "Las notificaciones están desactivadas para Planaby en iOS."
                 : "Te avisa cuando termina un bloque o un descanso, aunque la app esté cerrada.")
        }
    }

    private var deskSection: some View {
        Section {
            NavigationLink {
                StandBySetupView()
            } label: {
                Label("Configurar StandBy", systemImage: "platter.filled.bottom.iphone")
            }
            Toggle(isOn: $keepAwake) {
                Label("Pantalla encendida al cargar", systemImage: "bolt.fill")
            }
            Toggle(isOn: $dimmed) {
                Label("Atenuar", systemImage: "sun.min")
            }
            Toggle(isOn: $nightMode) {
                Label("Tono rojo por la noche", systemImage: "moon.stars")
            }
            Toggle(isOn: $deskAutoMusic) {
                Label("Carátula al sonar música", systemImage: "music.note")
            }
            if nightMode {
                Picker("Desde", selection: $nightStart) {
                    ForEach(0..<24, id: \.self) { Text(Self.hourLabel($0)).tag($0) }
                }
                Picker("Hasta", selection: $nightEnd) {
                    ForEach(0..<24, id: \.self) { Text(Self.hourLabel($0)).tag($0) }
                }
            }
        } header: {
            Text("Modo escritorio")
        } footer: {
            Text("Gira el iPhone en horizontal en la pestaña Enfoque. Con el iPhone cargando, la pantalla no se apaga. «Configurar StandBy» explica cómo abrirlo solo al cargar con la Concentración Trabajo.")
        }
    }

    private var shortcutsSection: some View {
        Section {
            ShortcutsLink()
                .shortcutsLinkStyle(.automaticOutline)
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)

            GuideLink(guide: .charger)
            GuideLink(guide: .controls)
        } header: {
            Text("Atajos y Siri")
        } footer: {
            Text("Di «Concentración en Planaby» para empezar, o «Planifica con Planaby» para dictar algo a tu plan.")
        }
    }

    private var musicSection: some View {
        Section {
            NavigationLink {
                SpotifySettingsView()
            } label: {
                LabeledContent {
                    Text(SpotifyController.shared.isConnected ? (SpotifyController.shared.accountName ?? "Conectado") : "Sin conectar")
                } label: {
                    Label("Spotify", systemImage: "dot.radiowaves.left.and.right")
                }
            }
            LabeledContent {
                TextField("Enlace de la lista", text: $focusMusic)
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .multilineTextAlignment(.trailing)
            } label: {
                Label("Concentración", systemImage: "headphones")
            }
            LabeledContent {
                TextField("Enlace de la lista", text: $restMusic)
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .multilineTextAlignment(.trailing)
            } label: {
                Label("Descanso", systemImage: "cup.and.saucer")
            }
            Toggle(isOn: $musicAutoOpen) {
                Label("Reproducir al empezar cada fase", systemImage: "play.circle")
            }
            .disabled(!SpotifyController.shared.isConnected && MusicLinks.url(from: focusMusic) == nil && MusicLinks.url(from: restMusic) == nil)
        } header: {
            Text("Música")
        } footer: {
            Text("Con Spotify conectado, Planaby muestra lo que suena con su carátula (Enfoque y modo escritorio) y lo controla. Las listas: pega el enlace de una lista de Spotify (Compartir › Copiar enlace), Apple Music o YouTube Music. Con «Reproducir al empezar cada fase», al empezar una sesión o un descanso con Planaby abierta suena su lista; con Spotify conectado y sin lista, al concentrarte reanuda lo que tenías y al terminar la sesión lo pausa. En el modo escritorio, la carátula aparece sola cuando empieza a sonar (se cambia en Modo escritorio).")
        }
    }

    private var aboutSection: some View {
        Section("Acerca de") {
            LabeledContent("Versión", value: Self.version)
            Link(destination: Self.updatesURL) {
                Label("Página de actualizaciones", systemImage: "arrow.down.circle")
            }
            .disabled(IsolationController.shared.isDeep)
        }
    }

    // MARK: - Ayudas

    private func refreshNotificationStatus() async {
        notificationStatus = await NotificationAccess.status()
    }

    private var externalSummary: String {
        let external = ExternalCalendars.shared
        let count = external.subscriptions.count + external.chosenCalendars.count
        return count == 0 ? "Ninguno" : (count == 1 ? "1 en uso" : "\(count) en uso")
    }

    private static func scheduleTitle(_ mode: PlanMode) -> String {
        mode == .work ? "Horario de trabajo y estudios" : "Horario personal"
    }

    private var vacationSummary: String {
        let year = Calendar.current.component(.year, from: .now)
        guard let left = modes.availability(for: .work).vacationBalance(year: year, today: .now).left else { return "" }
        return left >= 0 ? "Te quedan \(left)" : "Te pasas \(-left)"
    }

    private static func hourLabel(_ hour: Int) -> String {
        let date = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: .now) ?? .now
        return date.formatted(date: .omitted, time: .shortened)
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "\(short) (\(build))"
    }
}
