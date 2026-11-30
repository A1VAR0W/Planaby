import Charts
import SwiftUI

/// «Sobre ti»: quién es la persona, cómo trabaja y cómo es su día. Una pregunta por pantalla, casi
/// todas de tocar, y todas se pueden saltar. Con las respuestas, Planaby decide sin preguntar y
/// la IA entiende sus palabras.
///
/// Solo cambia lo que se contesta: pasar por una pantalla no toca horarios, bloques ni método.
struct AboutYouView: View {
    private let isFirstRun: Bool
    /// Edita solo esta respuesta (Ajustes › Sobre ti).
    private let only: InterviewPage?
    private let includesRhythm: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(ModeController.self) private var modes
    @Environment(MethodLibrary.self) private var library

    @State private var page: InterviewPage
    @State private var goesBack = false
    @State private var profile: FocusProfile
    // El ritmo empieza sin marcar si no se ha contestado, aunque el perfil traiga un valor.
    @State private var peaks: Set<DayPeriod>
    @State private var lows: Set<DayPeriod>
    @State private var block: Int?
    @State private var savedBlock: Int?
    @State private var hardFirst: Bool?
    @State private var work = ModeController.shared.availability(for: .work)
    @State private var personal = ModeController.shared.availability(for: .personal)
    @State private var workDraft = ""
    @State private var personalDraft = ""
    /// Las barras del resultado crecen una vez.
    @State private var showsEnergy = false

    /// Opciones de duración: minutos de bloque, método que se elige con ellas y su descanso.
    private static let blockOptions: [(minutes: Int, title: String, detail: String, method: String, rest: Int)] = [
        (25, "Unos 25 minutos", "Me disperso pronto, mejor ratos cortos. Pomodoro 25/5.", "pomodoro", 5),
        (50, "Unos 50 minutos", "Aguanto bien una hora con un descanso. Hora redonda 50/10.", "50-10", 10),
        (90, "Hora y media o más", "Cuando entro en faena, me cuesta parar. Ultradiano 90/20.", "ultradian", 20),
        (60, "Depende del día", "Prefiero parar cuando lo note. Flowtime.", "flowtime", 15),
    ]
    private static let personalWords = ["gimnasio", "médico", "compra", "familia", "amigos", "casa"]
    private static let durations = [15, 30, 45, 60, 90, 120]
    private static let reminders = [5, 10, 15, 30, 60]

    init(isFirstRun: Bool = false, repeats: Bool = false, only: InterviewPage? = nil) {
        let saved = PersonalProfile.shared.profile
        let rhythm = repeats || !saved.isCompleted
        let answeredBlock = saved.hasAnswered(.block) ? saved.blockMinutes : nil
        self.isFirstRun = isFirstRun
        self.only = only
        includesRhythm = rhythm
        _page = State(initialValue: only ?? InterviewPage.start(for: saved, includesRhythm: rhythm))
        _profile = State(initialValue: saved)
        _peaks = State(initialValue: saved.hasAnswered(.peaks) ? saved.peaks : [])
        _lows = State(initialValue: saved.hasAnswered(.lows) ? saved.lows : [])
        _block = State(initialValue: answeredBlock)
        _savedBlock = State(initialValue: answeredBlock)
        _hardFirst = State(initialValue: saved.hasAnswered(.order) ? saved.hardFirst : nil)
    }

    private var pages: [InterviewPage] {
        InterviewPage.pages(for: profile, includesRhythm: includesRhythm)
    }

    private var index: Int { pages.firstIndex(of: page) ?? 0 }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    if only == nil, page != .welcome {
                        Text(page.group.uppercased())
                            .font(Theme.eyebrow)
                            .foregroundStyle(Theme.orange)
                            .padding(.top, Space.s)
                    }
                    content
                }
                .padding(Space.m)
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            // Con su propio id, cada pregunta empieza arriba.
            .id(page)
            .transition(slide)
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            footer
        }
        .background(Color.black)
        .preferredColorScheme(.dark)
        .sensoryFeedback(.selection, trigger: page)
        .interactiveDismissDisabled()
        .onChange(of: page) {
            AccessibilityNotification.ScreenChanged().post()
        }
    }

    private var slide: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .move(edge: goesBack ? .leading : .trailing).combined(with: .opacity), removal: .opacity
        )
    }

    // MARK: - Estructura

    private var header: some View {
        HStack(spacing: Space.m) {
            if only == nil, index > 0 {
                Button {
                    commit(confirmed: false)
                    go(to: pages[max(0, index - 1)], back: true)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Atrás")
            } else {
                Color.clear.frame(width: 44, height: 44)
            }
            if only == nil {
                ProgressView(value: Double(index), total: Double(max(1, pages.count - 1)))
                    .tint(Theme.orange)
                    .accessibilityLabel("Pregunta \(index + 1) de \(pages.count)")
            } else {
                Spacer()
            }
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(only == nil ? "Cerrar y seguir más tarde" : "Cancelar")
        }
        .foregroundStyle(Theme.secondaryText)
        .padding(.horizontal, Space.s)
        .padding(.top, Space.s)
    }

    private var footer: some View {
        VStack(spacing: Space.s) {
            Button(action: next) {
                Text(primaryTitle)
                    .font(.headline)
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .contentTransition(.opacity)
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.orange)
            .controlSize(.large)
            .disabled(!canContinue)
            .animation(Motion.adaptive(Motion.quick, reduceMotion: reduceMotion), value: primaryTitle)

            if page == .welcome, only == nil, isFirstRun {
                Button("Ahora no", action: close)
                    .foregroundStyle(Theme.secondaryText)
                    .frame(minHeight: 44)
            }
        }
        .padding(.horizontal, Space.m)
        .padding(.bottom, Space.s)
    }

    private var primaryTitle: String {
        if only != nil { return "Guardar" }
        switch page {
        case .welcome: return "Empezar"
        case .lows where lows.isEmpty: return "Ninguna"
        case .result: return "Terminar"
        default: return hasAnswer ? "Siguiente" : "Omitir"
        }
    }

    /// Si hay algo contestado en esta pantalla.
    private var hasAnswer: Bool {
        switch page {
        case .peaks: !peaks.isEmpty
        case .block: block != nil
        case .order: hardFirst != nil
        case .words: profile.answer(to: .words) != nil || !workDraft.isEmpty || !personalDraft.isEmpty
        case .lows, .schedule, .welcome, .result: true
        default: profile.answer(to: page) != nil
        }
    }

    private var scheduleIsValid: Bool {
        !work.weekdays.isEmpty && work.endMinute > work.startMinute && personal.endMinute > personal.startMinute
    }

    private var canContinue: Bool {
        switch page {
        case .schedule: scheduleIsValid
        case .breaks: (profile.breaks ?? []).allSatisfy { $0.isValid && FocusProfile.clean($0.name) != nil }
        case .peaks: only == nil || !peaks.isEmpty
        default: true
        }
    }

    private func go(to newPage: InterviewPage, back: Bool) {
        goesBack = back
        withAnimation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion)) { page = newPage }
    }

    private func next() {
        commit(confirmed: true)
        guard only == nil else {
            PersonalProfile.shared.save(profile)
            dismiss()
            return
        }
        if page == .result {
            profile.interviewVersion = FocusProfile.currentInterview
            profile.offeredVersion = FocusProfile.currentInterview
            profile.resumePage = nil
            PersonalProfile.shared.save(profile)
            dismiss()
            return
        }
        let following = pages[min(index + 1, pages.count - 1)]
        // Cada paso se guarda: si se cierra la app, se sigue por aquí.
        profile.resumePage = following.rawValue
        PersonalProfile.shared.save(profile)
        go(to: following, back: false)
    }

    /// Cerrar a medias guarda lo contestado y no vuelve a salir solo. Al editar una respuesta,
    /// cancela.
    private func close() {
        if only == nil {
            commit(confirmed: false)
            profile.resumePage = page == .welcome ? nil : page.rawValue
            PersonalProfile.shared.save(profile)
            PersonalProfile.shared.markOffered()
        }
        dismiss()
    }

    /// Pasa la pantalla actual al perfil (y a los horarios y el método, si toca y ha cambiado).
    private func commit(confirmed: Bool) {
        switch page {
        case .words:
            profile.addWord(workDraft, to: .work)
            profile.addWord(personalDraft, to: .personal)
            workDraft = ""
            personalDraft = ""
        case .peaks where !peaks.isEmpty:
            profile.peaks = peaks
            // Una franja no puede ser a la vez la mejor y la peor.
            lows.subtract(peaks)
            profile.lows.subtract(peaks)
            profile.markAnswered(.peaks)
        case .lows where confirmed || !lows.isEmpty:
            profile.lows = lows
            profile.markAnswered(.lows)
        case .block:
            applyBlock()
        case .order:
            if let hardFirst {
                profile.hardFirst = hardFirst
                profile.markAnswered(.order)
            }
        case .schedule where confirmed && scheduleIsValid:
            var newWork = modes.availability(for: .work)
            newWork.weekdays = work.weekdays
            newWork.startMinute = work.startMinute
            newWork.endMinute = work.endMinute
            modes.setAvailability(newWork, for: .work)
            var newPersonal = modes.availability(for: .personal)
            newPersonal.startMinute = personal.startMinute
            newPersonal.endMinute = personal.endMinute
            modes.setAvailability(newPersonal, for: .personal)
        case .breaks:
            profile.breaks = (profile.breaks ?? []).filter { $0.isValid && FocusProfile.clean($0.name) != nil }
        default:
            break
        }
    }

    /// Solo si la duración cambia: quien ya tenga su método y sus descansos los conserva.
    private func applyBlock() {
        guard let block, block != savedBlock, let option = Self.blockOptions.first(where: { $0.minutes == block }) else { return }
        profile.blockMinutes = block
        profile.markAnswered(.block)
        savedBlock = block
        for mode in PlanMode.allCases {
            var availability = modes.availability(for: mode)
            availability.maxBlockMinutes = block
            availability.minBlockMinutes = min(availability.minBlockMinutes, block)
            availability.breakMinutes = option.rest
            modes.setAvailability(availability, for: mode)
        }
        if library.all.contains(where: { $0.id == option.method }) { library.selectedID = option.method }
    }

    @ViewBuilder
    private var content: some View {
        switch page {
        case .welcome: welcome
        case .occupation: occupationPage
        case .job: jobPage
        case .studies: studiesPage
        case .words: wordsPage
        case .peaks: periodsPage(
            title: "¿Cuándo te concentras mejor?",
            detail: "Elige todas las que quieras. Ahí pondré lo que más cabeza pide.",
            selection: $peaks, disabled: [])
        case .lows: periodsPage(
            title: "¿Y cuándo te cuesta más?",
            detail: "Ahí pondré lo mecánico o lo dejaré libre.",
            selection: $lows, disabled: peaks)
        case .block: blockPage
        case .order: orderPage
        case .schedule: schedulePage
        case .breaks: breaksPage
        case .appointments: appointmentsPage
        case .load: loadPage
        case .note: notePage
        case .result: resultPage
        }
    }

    // MARK: - Tú

    private var welcome: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if only == nil {
                Image(systemName: "hand.wave.fill")
                    .font(.largeTitle)
                    .imageScale(.large)
                    .foregroundStyle(Theme.orange)
                    .padding(.top, Space.l)
                    .accessibilityHidden(true)
                Heading(
                    title: "Quiero adaptarme a ti",
                    detail: "Unas preguntas rápidas, casi todas de tocar. Puedes saltarte cualquiera, dejarlo a medias y cambiar las respuestas en Ajustes › Sobre ti."
                )
            }
            Text("¿Cómo te llamo?")
                .font(.headline)
                .padding(.top, Space.s)
            AnswerField(prompt: "Tu nombre (opcional)", text: text(\.name))
                .textContentType(.givenName)
            if only == nil {
                Label("Tus respuestas no salen del iPhone, salvo en las copias que tú exportes.", systemImage: "lock.fill")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }

    private var occupationPage: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Heading(title: "¿A qué te dedicas?", detail: "Elige todo lo que encaje. Así solo te pregunto lo que te toca.")
            ForEach(Array(Occupation.allCases.enumerated()), id: \.element) { position, occupation in
                let isOn = profile.occupations?.contains(occupation) ?? false
                ChoiceCard(symbol: occupation.symbol, title: occupation.title, detail: nil, isSelected: isOn, multiple: true) {
                    var chosen = profile.occupations ?? []
                    if isOn { chosen.remove(occupation) } else { chosen.insert(occupation) }
                    profile.occupations = chosen
                }
                .staggeredAppear(position)
            }
        }
    }

    private var jobPage: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Heading(title: "¿En qué trabajas?", detail: "Así la IA entiende tus palabras: no es lo mismo una «guardia» en un hospital que en una oficina.")
            ChipGrid(items: JobField.allCases, title: \.title, isSelected: { profile.jobField == $0 }) { field in
                profile.jobField = profile.jobField == field ? nil : field
            }
            AnswerField(prompt: "Tu puesto (opcional), p. ej. enfermera", text: text(\.jobTitle))
        }
    }

    private var studiesPage: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Heading(title: "¿Qué estudias?", detail: "Los estudios van en el plan de Trabajo.")
            ChipGrid(items: StudyKind.allCases, title: \.title, isSelected: { profile.studies == $0 }) { kind in
                profile.studies = profile.studies == kind ? nil : kind
            }
            AnswerField(prompt: "Carrera o tema (opcional), p. ej. Derecho", text: text(\.studySubject))
        }
    }

    private var wordsPage: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Heading(
                title: "¿Qué va en cada plan?",
                detail: "Si una petición lleva una de estas palabras, ya sé en qué plan va y no te lo pregunto."
            )
            wordsCard(.work, suggestions: profile.suggestedWorkWords, draft: $workDraft)
            wordsCard(.personal, suggestions: Self.personalWords, draft: $personalDraft)
        }
    }

    private func wordsCard(_ mode: PlanMode, suggestions: [String], draft: Binding<String>) -> some View {
        let chosen = (mode == .work ? profile.workWords : profile.personalWords) ?? []
        let words = chosen + suggestions.filter { !chosen.contains($0) }
        return VStack(alignment: .leading, spacing: Space.m) {
            Label(mode == .work ? "Trabajo o estudios" : "Normal", systemImage: mode.symbol)
                .font(.headline)
                .foregroundStyle(mode.tint)
            ChipGrid(items: words, title: { $0 }, isSelected: { chosen.contains($0) }) { word in
                if chosen.contains(word) { profile.removeWord(word) } else { profile.addWord(word, to: mode) }
            }
            HStack(spacing: Space.s) {
                TextField("Añadir una palabra", text: draft)
                    .submitLabel(.done)
                    .onSubmit { addDraft(draft, to: mode) }
                    .frame(minHeight: 44)
                Button {
                    addDraft(draft, to: mode)
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title2)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.pressable)
                .foregroundStyle(Theme.orange)
                .disabled(FocusProfile.clean(draft.wrappedValue) == nil)
                .accessibilityLabel("Añadir a \(mode.title)")
            }
        }
        .card()
    }

    private func addDraft(_ draft: Binding<String>, to mode: PlanMode) {
        profile.addWord(draft.wrappedValue, to: mode)
        draft.wrappedValue = ""
    }

    // MARK: - Tu ritmo

    private func periodsPage(title: String, detail: String, selection: Binding<Set<DayPeriod>>, disabled: Set<DayPeriod>) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Heading(title: title, detail: detail)
            ForEach(Array(DayPeriod.allCases.enumerated()), id: \.element) { position, period in
                let isOn = selection.wrappedValue.contains(period)
                let isDisabled = disabled.contains(period)
                ChoiceCard(
                    symbol: period.symbol, title: period.title, detail: period.rangeText,
                    isSelected: isOn && !isDisabled, multiple: true
                ) {
                    if isOn { selection.wrappedValue.remove(period) } else { selection.wrappedValue.insert(period) }
                }
                .disabled(isDisabled)
                .opacity(isDisabled ? 0.4 : 1)
                .staggeredAppear(position)
            }
        }
    }

    private var blockPage: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Heading(title: "¿Cuánto aguantas de un tirón?", detail: "Será la duración máxima de tus bloques y tu método de Enfoque.")
            ForEach(Self.blockOptions, id: \.method) { option in
                ChoiceCard(
                    symbol: "timer", title: option.title, detail: option.detail,
                    isSelected: block == option.minutes, multiple: false
                ) {
                    block = option.minutes
                }
            }
        }
    }

    private var orderPage: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Heading(title: "¿Cómo prefieres empezar?", detail: "Así reparto lo ligero alrededor de lo difícil.")
            ChoiceCard(
                symbol: "mountain.2.fill", title: "Por lo difícil",
                detail: "Me quito lo gordo con la cabeza fresca y lo fácil va después.",
                isSelected: hardFirst == true, multiple: false
            ) { hardFirst = true }
            ChoiceCard(
                symbol: "figure.walk", title: "Calentando con algo fácil",
                detail: "Me cuesta arrancar; prefiero coger ritmo con tareas sencillas.",
                isSelected: hardFirst == false, multiple: false
            ) { hardFirst = false }
        }
    }

    private var schedulePage: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Heading(title: "¿Cuál es tu horario?", detail: "Solo pondré bloques dentro de estas franjas. Puedes afinarlo en Ajustes.")

            VStack(alignment: .leading, spacing: Space.m) {
                Label("Trabajo o estudios", systemImage: PlanMode.work.symbol)
                    .font(.headline)
                WeekdayPicker(weekdays: $work.weekdays)
                HourRange(start: $work.startMinute, end: $work.endMinute)
            }
            .card()

            VStack(alignment: .leading, spacing: Space.m) {
                Label("Tiempo personal", systemImage: PlanMode.personal.symbol)
                    .font(.headline)
                HourRange(start: $personal.startMinute, end: $personal.endMinute)
            }
            .card()
        }
    }

    // MARK: - Tu día

    private var breaksPage: some View {
        let breaks = profile.breaks ?? []
        let presets = ProtectedBreak.presets.filter { preset in !breaks.contains { $0.name == preset.name } }
        return VStack(alignment: .leading, spacing: Space.m) {
            Heading(title: "¿Qué pausas no se tocan?", detail: "Nunca pondré bloques de trabajo ahí. Una cita a esa hora sí la puedes añadir.")
            ForEach(breaks) { item in
                breakCard(item.id)
                    .transition(.rise(reduceMotion: reduceMotion))
            }
            ChipGrid(items: presets.map(\.name) + ["Otra"], title: { "+ \($0)" }, isSelected: { _ in false }) { name in
                var added = ProtectedBreak.presets.first { $0.name == name }
                    ?? ProtectedBreak(name: "Pausa", startMinute: 17 * 60, endMinute: 17 * 60 + 30)
                added.id = UUID()
                withAnimation(Motion.adaptive(Motion.emphasized, reduceMotion: reduceMotion)) {
                    profile.breaks = breaks + [added]
                }
            }
        }
    }

    @ViewBuilder
    private func breakCard(_ id: UUID) -> some View {
        if let binding = breakBinding(id) {
            VStack(alignment: .leading, spacing: Space.m) {
                HStack(spacing: Space.s) {
                    TextField("Nombre de la pausa", text: binding.name)
                        .font(.headline)
                        .frame(minHeight: 44)
                    Button {
                        withAnimation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion)) {
                            profile.breaks?.removeAll { $0.id == id }
                        }
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .font(.title3)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.pressable)
                    .foregroundStyle(Theme.secondaryText)
                    .accessibilityLabel("Quitar \(binding.wrappedValue.name)")
                }
                WeekdayPicker(weekdays: binding.weekdays)
                HourRange(start: binding.startMinute, end: binding.endMinute)
            }
            .card()
        }
    }

    /// Por identificador: al quitar una pausa, las demás no se mezclan.
    private func breakBinding(_ id: UUID) -> Binding<ProtectedBreak>? {
        guard let current = profile.breaks?.first(where: { $0.id == id }) else { return nil }
        return Binding(
            get: { profile.breaks?.first { $0.id == id } ?? current },
            set: { newValue in
                guard let position = profile.breaks?.firstIndex(where: { $0.id == id }) else { return }
                profile.breaks?[position] = newValue
            }
        )
    }

    private var appointmentsPage: some View {
        let categories = EventCategory.allCases.filter { $0 != .lesson || profile.isStudent || profile.jobField == .education }
        return VStack(alignment: .leading, spacing: Space.m) {
            Heading(title: "¿Cuánto duran tus citas?", detail: "Lo usaré solo si no dices cuánto duran. Verás la duración antes de aceptar.")
            VStack(spacing: Space.s) {
                ForEach(categories) { category in
                    optionRow(category.title, symbol: category.symbol, none: "Pregúntame", options: Self.durations, selection: usual(category))
                }
            }
            .card()
            Text("¿Cuándo te aviso?")
                .font(.headline)
                .padding(.top, Space.s)
            optionRow("Antes de una cita", symbol: "bell.fill", none: "Lo normal (15 min)", options: Self.reminders, selection: $profile.reminderMinutes)
                .card()
        }
    }

    private func optionRow(_ title: String, symbol: String, none: String, options: [Int], selection: Binding<Int?>) -> some View {
        // Un valor aprendido que no está en la lista también se ve.
        let current = selection.wrappedValue.map { [$0] } ?? []
        let all = Set(options + current).sorted()
        return HStack(spacing: Space.s) {
            Label(title, systemImage: symbol)
            Spacer(minLength: Space.s)
            Picker(title, selection: selection) {
                Text(none).tag(Int?.none)
                ForEach(all, id: \.self) { minutes in
                    Text(ProposalFormat.minutes(minutes)).tag(Int?.some(minutes))
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .tint(Theme.orange)
        }
        .frame(minHeight: 44)
    }

    private func usual(_ category: EventCategory) -> Binding<Int?> {
        Binding(
            get: { profile.usualMinutes?[category.rawValue] },
            set: { minutes in
                var all = profile.usualMinutes ?? [:]
                all[category.rawValue] = minutes
                profile.usualMinutes = all
            }
        )
    }

    private var loadPage: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Heading(title: "¿Cómo quieres tus días?", detail: "Cuánto trabajo pongo como mucho en cada uno.")
            ForEach(PlanLoad.allCases) { load in
                ChoiceCard(
                    symbol: load.symbol, title: load.title, detail: load.detail,
                    isSelected: profile.load == load, multiple: false
                ) {
                    profile.load = profile.load == load ? nil : load
                }
            }
            Text("¿Y las entregas?")
                .font(.headline)
                .padding(.top, Space.s)
            ChoiceCard(
                symbol: "calendar.day.timeline.left", title: "Un poco cada día",
                detail: "Reparto el trabajo hasta la entrega.",
                isSelected: profile.finishesEarly == false, multiple: false
            ) { profile.finishesEarly = profile.finishesEarly == false ? nil : false }
            ChoiceCard(
                symbol: "flag.checkered", title: "Cuanto antes",
                detail: "Lo termino pronto y me quedo tranquilo.",
                isSelected: profile.finishesEarly == true, multiple: false
            ) { profile.finishesEarly = profile.finishesEarly == true ? nil : true }
        }
    }

    private var notePage: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Heading(title: "¿Algo más que deba saber?", detail: "Cuéntalo con tus palabras. La IA lo tendrá en cuenta al entender lo que pides.")
            AnswerField(
                prompt: "P. ej. «Laura es mi jefa y Bruno, mi hijo. Cuando digo el cole, es para recogerlo.»",
                text: text(\.note), lines: 4...8
            )
            Text("Hasta \(Self.noteLimit) letras. No hace falta que escribas nada delicado.")
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private var resultPage: some View {
        let energy = profile.energyByHour
        let answered = pages.filter { $0 != .welcome && profile.answer(to: $0) != nil }
        let name = FocusProfile.clean(profile.name)
        return VStack(alignment: .leading, spacing: Space.m) {
            Heading(
                title: name.map { "Listo, \($0)" } ?? "Todo listo",
                detail: "Así voy a organizarte. Si algo cambia, dímelo en Ajustes › Sobre ti. Y cuando aprenda algo nuevo, te preguntaré antes de recordarlo."
            )
            Chart(6..<24, id: \.self) { hour in
                BarMark(x: .value("Hora", hour), y: .value("Energía", showsEnergy ? energy[hour] : 0))
                    .foregroundStyle(Theme.orange.opacity(0.25 + 0.75 * energy[hour]))
                    .cornerRadius(3)
            }
            .chartYScale(domain: 0...1)
            .chartYAxis(.hidden)
            .chartXAxis {
                AxisMarks(values: [6, 9, 12, 15, 18, 21]) { value in
                    AxisValueLabel { Text("\(value.as(Int.self) ?? 0) h") }
                }
            }
            .frame(height: 140)
            .card()
            .accessibilityLabel("Tu energía por hora")
            .accessibilityValue("Mejores franjas: \(DayPeriod.allCases.filter { profile.peaks.contains($0) }.map(\.title).joined(separator: ", "))")
            .onAppear {
                withAnimation(Motion.adaptive(Motion.emphasized, reduceMotion: reduceMotion)) { showsEnergy = true }
            }
            ForEach(Array(answered.enumerated()), id: \.element) { position, page in
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(page.title).font(.subheadline.weight(.semibold))
                        Text(profile.answer(to: page) ?? "")
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryText)
                    }
                } icon: {
                    Image(systemName: page.symbol).foregroundStyle(Theme.orange)
                }
                .accessibilityElement(children: .combine)
                .staggeredAppear(position)
            }
        }
    }

    private static let noteLimit = 300

    /// Un texto opcional del perfil: vacío es sin contestar, y con un tope de longitud.
    private func text(_ path: WritableKeyPath<FocusProfile, String?> & Sendable) -> Binding<String> {
        Binding(
            get: { profile[keyPath: path] ?? "" },
            set: { profile[keyPath: path] = $0.isEmpty ? nil : String($0.prefix(Self.noteLimit)) }
        )
    }
}

// MARK: - Piezas

private struct Heading: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(title)
                .font(.title2.weight(.bold))
                .padding(.top, Space.xs)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct ChoiceCard: View {
    let symbol: String
    let title: String
    let detail: String?
    let isSelected: Bool
    let multiple: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.m) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(isSelected ? Theme.orange : Theme.secondaryText)
                    .frame(width: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold))
                    if let detail {
                        Text(detail)
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: isSelected ? (multiple ? "checkmark.square.fill" : "checkmark.circle.fill") : (multiple ? "square" : "circle"))
                    .font(.title3)
                    .foregroundStyle(isSelected ? Theme.orange : Theme.secondaryText)
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
            }
            .padding(Space.m)
            .frame(minHeight: 64)
            .background(Theme.surface, in: .rect(cornerRadius: Theme.cardRadius))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.cardRadius)
                    .strokeBorder(isSelected ? Theme.orange.opacity(0.7) : Color.clear, lineWidth: 1.5)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: isSelected)
    }
}

/// Opciones cortas, una al lado de otra. La marca acompaña al color.
private struct ChipGrid<Item: Hashable>: View {
    let items: [Item]
    let title: (Item) -> String
    let isSelected: (Item) -> Bool
    let onTap: (Item) -> Void
    @ScaledMetric private var minimum: CGFloat = 140

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: min(minimum, 280)), spacing: Space.s)], spacing: Space.s) {
            ForEach(items, id: \.self) { item in
                let isOn = isSelected(item)
                Button {
                    onTap(item)
                } label: {
                    HStack(spacing: Space.xs) {
                        if isOn {
                            Image(systemName: "checkmark").accessibilityHidden(true)
                        }
                        Text(title(item))
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(isOn ? Color.black : Color.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, Space.s)
                    .padding(.vertical, Space.xs)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(isOn ? Theme.orange : Theme.surface, in: .rect(cornerRadius: 22))
                    .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .accessibilityAddTraits(isOn ? .isSelected : [])
                .sensoryFeedback(.selection, trigger: isOn)
            }
        }
    }
}

/// Campo de una línea con el estilo de las tarjetas.
private struct AnswerField: View {
    let prompt: String
    @Binding var text: String
    var lines = 1...1

    var body: some View {
        TextField(prompt, text: $text, axis: lines.upperBound > 1 ? .vertical : .horizontal)
            .lineLimit(lines)
            .padding(Space.m)
            .frame(minHeight: 52)
            .background(Theme.surface, in: .rect(cornerRadius: 18))
    }
}

/// Días de la semana de lunes a domingo (valores de `Calendar`: 1 = domingo).
struct WeekdayPicker: View {
    @Binding var weekdays: Set<Int>
    private static let order = [2, 3, 4, 5, 6, 7, 1]

    var body: some View {
        let symbols = Calendar.current.veryShortStandaloneWeekdaySymbols
        let names = Calendar.current.standaloneWeekdaySymbols
        HStack(spacing: Space.xs) {
            ForEach(Self.order, id: \.self) { day in
                let isOn = weekdays.contains(day)
                Button {
                    if isOn { weekdays.remove(day) } else { weekdays.insert(day) }
                } label: {
                    Text(symbols[day - 1].uppercased())
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isOn ? Color.black : Color.white)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(isOn ? Theme.orange : Theme.surface, in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(names[day - 1])
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}

/// Franja horaria en minutos desde medianoche.
struct HourRange: View {
    @Binding var start: Int
    @Binding var end: Int

    var body: some View {
        VStack(spacing: Space.s) {
            DatePicker("Desde", selection: binding($start), displayedComponents: .hourAndMinute)
            DatePicker("Hasta", selection: binding($end), displayedComponents: .hourAndMinute)
            if end <= start {
                Text("La hora de fin debe ser posterior a la de inicio.")
                    .font(.footnote)
                    .foregroundStyle(Theme.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func binding(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60, second: 0, of: .now) ?? .now
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }
        )
    }
}
