import Foundation
import Testing

@Suite("Sobre ti")
struct FocusProfileTests {
    // MARK: Guardado

    /// Lo que guardaban las versiones anteriores, tal cual: no se puede perder al actualizar.
    @Test func profilesFromOlderVersionsStillLoad() throws {
        let json = """
        {"peaks":["afternoon","evening"],"lows":["midday"],"blockMinutes":90,"hardFirst":false,"isCompleted":true,"wasOffered":true}
        """
        let profile = try JSONDecoder().decode(FocusProfile.self, from: Data(json.utf8))
        #expect(profile.peaks == [.afternoon, .evening] && profile.lows == [.midday])
        #expect(profile.blockMinutes == 90 && !profile.hardFirst && profile.isCompleted)
        #expect(profile.interviewVersion == nil && profile.workWords == nil && profile.breaks == nil)
        // Ya hizo el test de ritmo, pero las preguntas nuevas se le ofrecen una vez.
        #expect(profile.shouldOfferInterview)
    }

    @Test func newAnswersSurviveSaving() throws {
        var profile = FocusProfile()
        profile.name = "Ana"
        profile.occupations = [.employee, .student]
        profile.jobField = .health
        profile.jobTitle = "enfermera"
        profile.studies = .publicExam
        profile.breaks = ProtectedBreak.presets
        profile.usualMinutes = [EventCategory.call.rawValue: 20]
        profile.load = .light
        profile.finishesEarly = true
        profile.workWords = ["guardia"]
        profile.reminderMinutes = 30
        profile.note = "Laura es mi jefa"
        profile.declined = ["word.coro"]
        profile.markAnswered(.peaks)
        let data = try JSONEncoder().encode(profile)
        #expect(try JSONDecoder().decode(FocusProfile.self, from: data) == profile)
    }

    // MARK: Preguntas

    @Test func interviewIsOfferedOnce() {
        var profile = FocusProfile()
        #expect(profile.shouldOfferInterview)
        profile.offeredVersion = FocusProfile.currentInterview
        #expect(!profile.shouldOfferInterview)
        profile.offeredVersion = nil
        profile.interviewVersion = FocusProfile.currentInterview
        #expect(!profile.shouldOfferInterview)
    }

    @Test func onlyRelevantQuestionsAreAsked() {
        var profile = FocusProfile()
        #expect(!InterviewPage.pages(for: profile, includesRhythm: true).contains(.job))
        profile.occupations = [.employee]
        let worker = InterviewPage.pages(for: profile, includesRhythm: false)
        #expect(worker.contains(.job) && !worker.contains(.studies))
        // A quien ya hizo el test de ritmo no se le repite.
        #expect(!worker.contains { $0.isRhythm })
        profile.occupations = [.student]
        let student = InterviewPage.pages(for: profile, includesRhythm: true)
        #expect(student.contains(.studies) && !student.contains(.job) && student.contains(.peaks))
        #expect(student.first == .welcome && student.last == .result)
    }

    @Test func interviewResumesWhereItWasLeft() {
        var profile = FocusProfile()
        #expect(InterviewPage.start(for: profile, includesRhythm: true) == .welcome)
        profile.resumePage = "breaks"
        #expect(InterviewPage.start(for: profile, includesRhythm: false) == .breaks)
        // Una pregunta que ya no toca (o que ya no existe) vuelve al principio.
        profile.resumePage = "job"
        #expect(InterviewPage.start(for: profile, includesRhythm: true) == .welcome)
        profile.resumePage = "algo"
        #expect(InterviewPage.start(for: profile, includesRhythm: true) == .welcome)
    }

    /// Los valores por defecto no cuentan como contestados.
    @Test func rhythmCountsOnlyWhenAnswered() {
        var profile = FocusProfile()
        #expect(profile.answer(to: .peaks) == nil && profile.answer(to: .block) == nil && profile.answer(to: .order) == nil)
        profile.markAnswered(.peaks)
        #expect(profile.answer(to: .peaks) == "Mañana" && !profile.isCompleted)
        profile.markAnswered(.block)
        profile.markAnswered(.order)
        #expect(profile.isCompleted)
    }

    @Test func answersAreSummarized() {
        var profile = FocusProfile()
        for page in InterviewPage.allCases { #expect(profile.answer(to: page) == nil) }
        profile.name = "  "
        #expect(profile.answer(to: .welcome) == nil)
        profile.workWords = ["guardia"]
        profile.personalWords = ["coro"]
        #expect(profile.answer(to: .words) == "Trabajo: guardia. Normal: coro")
        profile.breaks = [ProtectedBreak(name: "Comida", startMinute: 14 * 60, endMinute: 15 * 60)]
        #expect(profile.answer(to: .breaks) == "Comida 14:00–15:00")
        profile.reminderMinutes = 30
        profile.usualMinutes = [EventCategory.meeting.rawValue: 45]
        #expect(profile.answer(to: .appointments) == "Reuniones 45 min, aviso 30 min antes")
        profile.finishesEarly = false
        #expect(profile.answer(to: .load) == "repartido hasta la entrega")
    }

    // MARK: Lo que se le cuenta a la IA

    @Test func promptIsShortAndOnlyUseful() throws {
        #expect(FocusProfile().promptText(limit: 400) == nil)
        var profile = FocusProfile()
        profile.name = "Ana"
        profile.occupations = [.employee]
        profile.jobTitle = "enfermera"
        profile.jobField = .health
        profile.studySubject = "Derecho"
        profile.breaks = ProtectedBreak.presets
        profile.usualMinutes = [EventCategory.call.rawValue: 20]
        profile.note = String(repeating: "Trabajo por turnos. ", count: 60)
        let text = try #require(profile.promptText(limit: 400))
        #expect(text.count <= 400 && text.hasPrefix("Trabaja: enfermera, Salud."))
        // Ni el nombre, ni lo que ya no toca, ni pausas y duraciones (las crearía como eventos).
        #expect(!text.contains("Ana") && !text.contains("Derecho") && !text.contains("Comida") && !text.contains("20"))
        #expect(try #require(profile.promptText(limit: 160)).count <= 160)
    }

    // MARK: Palabras y duraciones

    @Test func longestWordWinsAndTiesAreAsked() {
        var profile = FocusProfile()
        profile.workWords = ["clase", "sesión"]
        profile.personalWords = ["clase de baile", "Sesion"]
        #expect(profile.mode(for: "Clase de mates") == .work)
        #expect(profile.mode(for: "CLASE de baile") == .personal)
        #expect(profile.mode(for: "Sesión de fotos") == nil)
        // Palabras enteras: «clases» no es «clase».
        #expect(profile.mode(for: "Clases") == nil)
        #expect(profile.mode(for: "") == nil)
    }

    @Test func aWordBelongsToOnePlan() {
        var profile = FocusProfile()
        profile.addWord(" Guardia ", to: .work)
        profile.addWord("guardia", to: .personal)
        profile.addWord("  ", to: .work)
        profile.addWord("!!", to: .work)
        #expect(profile.workWords == [] && profile.personalWords == ["guardia"])
        profile.removeWord("GUARDIA")
        #expect(profile.personalWords == [])
    }

    @Test func categoriesAndUsualMinutes() {
        #expect(EventCategory.detect("Reunión con Marta") == .meeting)
        #expect(EventCategory.detect("Videollamada") == .call)
        #expect(EventCategory.detect("Cita con el médico") == .appointment)
        #expect(EventCategory.detect("Clase de inglés") == .lesson)
        #expect(EventCategory.detect("Cena") == nil)
        var profile = FocusProfile()
        #expect(profile.minutes(for: "Reunión") == nil)
        profile.usualMinutes = [EventCategory.meeting.rawValue: 45]
        #expect(profile.minutes(for: "Reunión con Marta") == 45 && profile.minutes(for: "Cena") == nil)
    }

    @Test func reminderUsesTheProfileUnlessSaid() {
        var profile = FocusProfile()
        #expect(ProfileDefaults.reminder(request: "Dentista mañana", inferred: 15, profile: profile) == 15)
        profile.reminderMinutes = 60
        #expect(ProfileDefaults.reminder(request: "Dentista mañana", inferred: 15, profile: profile) == 60)
        #expect(ProfileDefaults.reminder(request: "Dentista mañana, avísame 5 min antes", inferred: 5, profile: profile) == 5)
    }

    @Test func obviousPlans() {
        #expect(ProfileDefaults.obviousMode("Dentista") == .personal)
        #expect(ProfileDefaults.obviousMode("Comité") == .work)
        #expect(ProfileDefaults.obviousMode("Reunión de padres") == .personal)
        #expect(ProfileDefaults.obviousMode("Cena con clientes") == nil)
        #expect(ProfileDefaults.obviousMode("Paseo") == nil)
    }

    // MARK: «¿Lo recuerdo?»

    @Test func suggestionsAreNewAndNeverRepeated() throws {
        var profile = FocusProfile()
        let word = try #require(ProfileSuggestion.learnWord("Coro", mode: .personal, profile: profile))
        #expect(word.accepted(in: profile).mode(for: "coro") == .personal)
        #expect(ProfileSuggestion.learnWord("Coro", mode: .personal, profile: word.accepted(in: profile)) == nil)
        profile = word.declined(in: profile)
        #expect(ProfileSuggestion.learnWord("coro", mode: .work, profile: profile) == nil)

        let duration = try #require(ProfileSuggestion.learnDuration(title: "Reunión con Ana", minutes: 25, profile: profile))
        #expect(duration.accepted(in: profile).minutes(for: "Reunión") == 25)
        #expect(ProfileSuggestion.learnDuration(title: "Reunión", minutes: 40, profile: duration.accepted(in: profile)) == nil)
        #expect(ProfileSuggestion.learnDuration(title: "Cena", minutes: 60, profile: profile) == nil)
        #expect(ProfileSuggestion.learnDuration(title: "Reunión", minutes: 600, profile: profile) == nil)
    }
}

@Suite("Pausas, carga y entregas")
struct ProfilePlannerTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return calendar
    }()

    /// Lunes 2 de noviembre de 2026.
    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    private func item(_ minutes: Int, until deadline: Date) -> WorkItem {
        WorkItem(id: UUID(), deadline: deadline, minutes: minutes, priority: 1, availability: .work, capGroup: "work")
    }

    private func minutesPerDay(_ blocks: [DateInterval]) -> [Int] {
        let days = Dictionary(grouping: blocks) { calendar.startOfDay(for: $0.start) }
        return days.sorted { $0.key < $1.key }.map { day in
            day.value.reduce(0) { $0 + Int($1.duration / 60) }
        }
    }

    private func plan(_ planner: WorkloadPlanner, _ item: WorkItem, from start: Date) -> [DateInterval] {
        planner.plan([item], busy: [], from: start).blocks.map { DateInterval(start: $0.start, end: $0.end) }
    }

    /// Nada encima de la pausa, pero sin margen: se puede trabajar justo hasta que empieza.
    @Test func breaksAreKeptWithoutExtraMargin() {
        var planner = WorkloadPlanner(calendar: calendar)
        let lunch = ProtectedBreak(name: "Comida", startMinute: 10 * 60 + 30, endMinute: 12 * 60)
        planner.protectedBreaks = [lunch]
        let blocks = plan(planner, item(360, until: date(2, 18)), from: date(2, 9))
        let pause = DateInterval(start: date(2, 10, 30), end: date(2, 12))
        #expect(!blocks.isEmpty)
        #expect(blocks.allSatisfy { $0.end <= pause.start || $0.start >= pause.end })
        #expect(blocks.contains { $0.end == pause.start })
        #expect(blocks.contains { $0.start == pause.end })
    }

    @Test func breaksApplyOnlyOnTheirDays() {
        // Lunes (2) sí; martes, no.
        let pause = ProtectedBreak(name: "Deporte", startMinute: 9 * 60, endMinute: 18 * 60, weekdays: [2])
        var planner = WorkloadPlanner(calendar: calendar)
        planner.protectedBreaks = [pause]
        let blocks = plan(planner, item(120, until: date(3, 18)), from: date(2, 8))
        #expect(!blocks.isEmpty)
        #expect(blocks.allSatisfy { calendar.isDate($0.start, inSameDayAs: date(3, 0)) })
        // Una pausa sin terminar de rellenar no bloquea nada.
        #expect(ProtectedBreak(name: "", startMinute: 600, endMinute: 600).interval(on: date(2, 0), calendar: calendar) == nil)
        #expect(ProtectedBreak(name: "", startMinute: 600, endMinute: 660, weekdays: []).interval(on: date(2, 0), calendar: calendar) == nil)
    }

    /// Hora de reloj también los días de 25 y de 23 horas.
    @Test func breaksKeepTheirHoursWhenTheClockChanges() throws {
        let pause = ProtectedBreak(name: "Comida", startMinute: 14 * 60, endMinute: 15 * 60)
        for (year, month, day) in [(2026, 10, 25), (2027, 3, 28)] {
            let noon = try #require(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)))
            let interval = try #require(pause.interval(on: noon, calendar: calendar))
            #expect(calendar.component(.hour, from: interval.start) == 14)
            #expect(calendar.component(.hour, from: interval.end) == 15)
        }
    }

    /// La carga se aplica al planificar: hacerlo otra vez no la acumula.
    @Test func loadChangesTheDailyCapOnce() {
        let week = item(3000, until: date(6, 18))
        for (load, cap) in [(PlanLoad.light, 270), (.balanced, 360), (.intense, 450)] {
            var planner = WorkloadPlanner(calendar: calendar)
            planner.loadFactor = load.factor
            let first = minutesPerDay(plan(planner, week, from: date(2, 8)))
            let again = minutesPerDay(plan(planner, week, from: date(2, 8)))
            #expect(first == again)
            #expect(first.allSatisfy { $0 <= cap })
        }
        #expect(Availability.work.dailyCapMinutes == 360)
    }

    @Test func spreadOrFinishEarly() {
        let task = item(300, until: date(6, 18))
        var planner = WorkloadPlanner(calendar: calendar)
        let spread = minutesPerDay(plan(planner, task, from: date(2, 8)))
        planner.finishesEarly = true
        let early = minutesPerDay(plan(planner, task, from: date(2, 8)))
        #expect(spread.reduce(0, +) == 300 && early.reduce(0, +) == 300)
        #expect(spread.count > early.count)
        #expect(early.count == 1)
    }
}
