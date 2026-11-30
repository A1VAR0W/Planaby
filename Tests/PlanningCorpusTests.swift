import Foundation
import Testing

// Frases reales, de principio a fin y sin modelo. Lo que se entiende con reglas tiene que salir
// exacto; ante la duda, la regla no actúa y la frase sigue a la IA.

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.locale = Locale(identifier: "es_ES")
    calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
    calendar.firstWeekday = 2
    return calendar
}()

private func at(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

/// Miércoles 2 de diciembre de 2026, a las 10:00.
private let now = at(2, 10)

private func read(_ text: String, _ profile: FocusProfile = FocusProfile()) -> SimpleRequest {
    SimpleRequest.read(text, profile: profile, now: now, calendar: calendar)
}

/// Lo que tiene que salir de una frase. `minutes` es lo que dura; nil: no se dijo y se pregunta.
struct Phrase: Sendable, CustomTestStringConvertible {
    let text: String
    let title: String
    let start: Date
    let minutes: Int?
    let mode: PlanMode?

    init(_ text: String, _ title: String, _ start: Date, _ minutes: Int?, _ mode: PlanMode?) {
        self.text = text
        self.title = title
        self.start = start
        self.minutes = minutes
        self.mode = mode
    }

    var testDescription: String { text }
}

private let understood: [Phrase] = [
    Phrase("Dentista el jueves a las 17:00, 45 min", "Dentista", at(3, 17), 45, .personal),
    Phrase("dentista el jueves a las 17:00, 1 h", "Dentista", at(3, 17), 60, .personal),
    Phrase("Reunión con el equipo mañana a las 10", "Reunión con el equipo", at(3, 10), nil, .work),
    Phrase("Reunión con el equipo mañana a las 10:30", "Reunión con el equipo", at(3, 10, 30), nil, .work),
    Phrase("Cena con Ana y Luis el sábado a las 21:00, 2 horas", "Cena con Ana y Luis", at(5, 21), 120, .personal),
    Phrase("Apúntame gimnasio hoy de 18:00 a 19:30", "Gimnasio", at(2, 18), 90, .personal),
    Phrase("Reunión el 25 de diciembre de 10 a 12", "Reunión", at(25, 10), 120, .work),
    Phrase("Comida con mi madre el domingo a las 14:30 durante dos horas", "Comida con mi madre", at(6, 14, 30), 120, nil),
    Phrase("Yoga el lunes a las 7 de la mañana, 1 h", "Yoga", at(7, 7), 60, .personal),
    Phrase("Llamada con Marta mañana a las 9:30, media hora", "Llamada con Marta", at(3, 9, 30), 30, nil),
    Phrase("Añade un evento dentista el viernes a las 16:00 1h", "Dentista", at(4, 16), 60, .personal),
    Phrase("Examen de matemáticas el 14 de diciembre a las 9:00, 3 horas", "Examen de matemáticas", at(14, 9), 180, .work),
    Phrase("Reunión en normal mañana de 16:00 a 17:00", "Reunión", at(3, 16), 60, .personal),
    Phrase("Cumpleaños de Leo el 12/12 a las 17:30, 3 h", "Cumpleaños de Leo", at(12, 17, 30), 180, .personal),
    Phrase("Fisio pasado mañana a las 18:15 45 minutos", "Fisio", at(4, 18, 15), 45, .personal),
    Phrase("Taller de cerámica este viernes de 17:00 a 19:00", "Taller de cerámica", at(4, 17), 120, nil),
    Phrase("Partido con los niños el sábado por la mañana a las 11, 2 h", "Partido con los niños", at(5, 11), 120, nil),
    Phrase("Peluquería el 10 a las 12:00, 1 hora", "Peluquería", at(10, 12), 60, .personal),
    Phrase("Comité mañana a las 9:00 en trabajo, 1 h", "Comité", at(3, 9), 60, .work),
    Phrase("Entrevista el miércoles 9 a las 11:30, 1 hora", "Entrevista", at(9, 11, 30), 60, nil),
    Phrase("Concierto el viernes de 21:00 a 23:30", "Concierto", at(4, 21), 150, .personal),
    Phrase("Paseo con el perro hoy a las 20:00 30 min", "Paseo con el perro", at(2, 20), 30, nil),
    Phrase("Vuelo el 20 de diciembre a las 06:30, 3 h", "Vuelo", at(20, 6, 30), 180, nil),
    Phrase("Médico mañana a las 8 de la mañana, 20 min", "Médico", at(3, 8), 20, .personal),
    Phrase("Clase de inglés el martes de 19 a 20", "Clase de inglés", at(8, 19), 60, nil),
    Phrase("Fiesta el sábado de 22:00 a 02:00 del día siguiente", "Fiesta", at(5, 22), 240, .personal),
    Phrase("Taller el sábado de 17:00 a 7:00", "Taller", at(5, 17), 120, nil),
    // Las 24:00 se guardan como las 23:59, para no pasar al día siguiente.
    Phrase("Guardia el sábado de 17:00 a 24:00", "Guardia", at(5, 17), 419, nil),
    Phrase("Café con Pablo mañana a las 5 de la tarde, una hora y media", "Café con Pablo", at(3, 17), 90, nil),
    Phrase("Tengo pádel esta tarde a las 7, 1 h", "Pádel", at(2, 19), 60, .personal),
    Phrase("Visita del fontanero el martes a las 12:30, tres cuartos de hora", "Visita del fontanero", at(8, 12, 30), 45, nil),
    Phrase("Reunión de vecinos el jueves a las 20:00, 1 h", "Reunión de vecinos", at(3, 20), 60, .personal),
    Phrase("Daily mañana a las 9:15, 15 min", "Daily", at(3, 9, 15), 15, .work),
    Phrase("Curso de cocina el 19 de diciembre de 10:00 a 14:00", "Curso de cocina", at(19, 10), 240, nil),
    Phrase("Agenda revisión del coche el lunes a las 9:00, 2 h", "Revisión del coche", at(7, 9), 120, nil),
]

/// Nada de esto es un evento nuevo y completo: lo atiende la secretaria o la IA, o se pregunta.
private let rejected: [String] = [
    "", "Hola", "deshaz", "¿Qué tengo mañana?", "Qué tengo el viernes",
    // Cambios de algo que ya existe.
    "Mueve el dentista al jueves a las 17:00", "Cancela la cena del sábado", "no, mejor a las 18:00",
    "Cambia la reunión de mañana a las 12:00", "La reunión con Marta mañana a las 10, 1 h",
    // Falta el día o la hora.
    "Reunión mañana", "Dentista a las 17:00", "Reunión mañana por la tarde", "a las 17:00 el jueves",
    // Tareas, repeticiones, avisos, condiciones y días enteros.
    "Entregar el informe el viernes, unas 6 horas", "Estudiar mañana de 10 a 12", "Tarea de mates mañana a las 17:00, 1 h",
    "Gimnasio todos los lunes a las 18:00, 1 h", "Recuérdame llamar a Ana mañana a las 10",
    "Cena con Ana si no llueve el sábado a las 21:00", "Vacaciones mañana todo el día",
    "Presentación para el viernes a las 10, 1 h", "Prioriza el informe", "Hazme hueco el jueves por la tarde",
    "Quiero aprender alemán en 3 meses",
    // Varias cosas.
    "Reunión mañana a las 10 y comida el jueves a las 14", "Dentista y gimnasio mañana a las 17:00, 1 h",
    "Dos reuniones mañana a las 10, 1 h", "Cena con Ana y gimnasio el sábado a las 20:00, 1 h",
    // Horas o fechas dudosas, imposibles o pasadas.
    "Cena el sábado a las 9, 2 h", "Vuelo el lunes a las 6, 2 h", "Reunión ayer a las 10, 1 h",
    "Dentista el martes 9 a las 17:00, 1 h", "Dentista hoy a las 9:00, 1 h", "Reunión dentro de dos horas",
    "Reunión el 31 de febrero a las 10:00, 1 h", "Reunión el jueves a las 25:00, 1 h",
    "Reunión el jueves de 12:00 a 10:00", "Reunión el día siguiente a las 10:00, 1 h",
    "Cena del día siguiente a las 21:00, 1 h", "Reunión sobre las 10 mañana, 1 h",
]

@Suite("Frases de planificación")
struct PlanningCorpusTests {
    @Test(arguments: understood)
    func simplePhrasesAreExact(_ phrase: Phrase) throws {
        let request = read(phrase.text)
        #expect(request.isCertain)
        #expect(request.title == phrase.title)
        #expect(request.mode == phrase.mode)
        #expect(request.knowsLength == (phrase.minutes != nil))
        let times = try #require(request.times(calendar: calendar))
        #expect(times.start == phrase.start)
        if let minutes = phrase.minutes { #expect(times.minutes == minutes) }
    }

    @Test(arguments: rejected)
    func doubtfulPhrasesAreLeftForTheAI(_ text: String) {
        #expect(!read(text).isCertain)
    }

    /// Una pregunta a la secretaria nunca crea nada, y un evento nuevo nunca es una pregunta.
    @Test(arguments: [
        "qué tengo hoy", "¿Cuál es mi próxima reunión?", "¿estoy libre el jueves?", "qué tareas tengo pendientes",
        "tengo algo mañana por la tarde", "resumen del día", "léeme la agenda de mañana",
    ])
    func questionsAreNeverEvents(_ text: String) {
        #expect(SecretaryQuestion.detect(text, now: now, calendar: calendar) != nil)
        #expect(!read(text).isCertain)
    }

    @Test(arguments: understood)
    func eventsAreNeverQuestions(_ phrase: Phrase) {
        #expect(SecretaryQuestion.detect(phrase.text, now: now, calendar: calendar) == nil)
    }

    /// Lo entendido a medias sirve para rellenar «Añadir».
    @Test func partialPhrasesKeepWhatWasSaid() {
        let noDay = read("Dentista a las 17:00")
        #expect(noDay.title == "Dentista" && noDay.startMinute == 17 * 60 && noDay.day == nil)
        let noHour = read("Comprar pan mañana")
        #expect(noHour.title == "Comprar pan" && noHour.day == at(3) && noHour.startMinute == nil)
        #expect(read("Llamar a Ana").title == "Llamar a Ana")
        #expect(noDay.times(calendar: calendar) == nil && noHour.times(calendar: calendar) == nil)
    }

    /// Lo dicho → el perfil → lo evidente. El día y la hora nunca salen del perfil.
    @Test func profileFillsOnlyWhatWasNotSaid() throws {
        var profile = FocusProfile()
        profile.workWords = ["guardia", "reunión de vecinos"]
        profile.personalWords = ["coro"]
        profile.usualMinutes = [EventCategory.appointment.rawValue: 40]

        let usual = read("Dentista el jueves a las 17:00", profile)
        #expect(usual.isCertain && usual.usesUsual && usual.minutes == 40)
        let said = read("Dentista el jueves a las 17:00, 1 h", profile)
        #expect(said.minutes == 60 && !said.usesUsual)
        let ended = read("Dentista el jueves de 17:00 a 17:20", profile)
        #expect(!ended.usesUsual && ended.times(calendar: calendar)?.minutes == 20)

        #expect(read("Guardia mañana a las 15:00, 2 h", profile).mode == .work)
        #expect(read("Coro mañana a las 20:00, 1 h", profile).mode == .personal)
        // Sus palabras mandan sobre lo evidente, y lo que dice ahora, sobre todo.
        #expect(read("Reunión de vecinos mañana a las 20:00, 1 h", profile).mode == .work)
        #expect(read("Guardia en normal mañana a las 15:00, 2 h", profile).mode == .personal)

        let incomplete = read("Dentista", profile)
        #expect(incomplete.day == nil && incomplete.startMinute == nil && !incomplete.isCertain)
    }

    // MARK: Respuestas equivocadas del modelo

    private func clean(_ reading: PlanReading, _ request: String) -> PlanReading {
        PlanReadingCheck.clean(reading, request: request, sources: [request], known: .init(), now: now, calendar: calendar)
    }

    /// El modelo crea también una cosa del perfil («gimnasio», «guardia»): solo queda lo pedido.
    @Test func eventsCopiedFromTheProfileAreDropped() {
        let request = "Comida con Ana el sábado a las 14:30"
        var reading = PlanReading()
        reading.requestedCount = 2
        reading.events = [
            ReadEvent(title: "Comida con Ana", day: "2026-12-05", time: "14:30", mode: "personal"),
            ReadEvent(title: "Guardia", day: "2026-12-05", time: "08:00", mode: "work"),
        ]
        let titles = clean(reading, request).events.map(\.title)
        let expected = RequestCheck.expectedNewItems(in: request)
        let kept = RequestGrounding.keep(titles: titles, sources: [request], agenda: [], expected: expected ?? 1)
        let left = zip(titles, kept).filter(\.1).map(\.0)
        #expect(left == ["Comida con Ana"])
    }

    /// El modelo se equivoca de plan: las palabras de la persona mandan; lo que dice ahora, más.
    @Test func wrongPlanIsCorrectedByTheProfile() {
        var profile = FocusProfile()
        profile.workWords = ["guardia"]
        #expect(ProfileDefaults.mode(title: "Guardia del sábado", stated: nil, inferred: .personal, profile: profile) == .work)
        #expect(ProfileDefaults.mode(title: "Guardia", stated: .personal, inferred: .work, profile: profile) == .personal)
        #expect(ProfileDefaults.mode(title: "Cena", stated: nil, inferred: .personal, profile: profile) == .personal)
        #expect(ProfileDefaults.mode(title: "Cosas", stated: nil, inferred: nil, profile: profile) == nil)
    }

    /// El modelo cambia las horas escritas: valen las escritas.
    @Test func wrongHoursAreCorrectedByTheRequest() {
        let request = "Cita con el banco el jueves, empieza a las 12 y termina a las 13"
        let times = EventGrounding.times(start: 9 * 60, end: 18 * 60, request: request)
        #expect(times.start == 12 * 60 && times.end == 13 * 60)
    }

    // MARK: Horas con cero delante

    @Test func paddedHoursAreMorning() {
        #expect(AnswerParsing.time("a las 06:30") == 6 * 60 + 30)
        #expect(AnswerParsing.time("a las 6:30") == 18 * 60 + 30)
        #expect(AnswerParsing.time("a las 06:30 de la tarde") == 18 * 60 + 30)
        let early = AnswerParsing.range("de 06:00 a 07:30")
        #expect(early?.start == 6 * 60 && early?.end == 7 * 60 + 30)
        let late = AnswerParsing.range("de 3 a 5")
        #expect(late?.start == 15 * 60 && late?.end == 17 * 60)
    }
}
