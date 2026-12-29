import Foundation
import Testing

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

private func detect(_ text: String) -> SecretaryQuestion? {
    SecretaryQuestion.detect(text, now: now, calendar: calendar)
}

private func agenda(_ start: Date, _ end: Date, _ label: String) -> SecretaryQuestion {
    .agenda(DateInterval(start: start, end: end), label: label)
}

private func item(_ title: String, _ start: Date, _ end: Date, kind: EventKind = .event, allDay: Bool = false) -> AgendaItem {
    AgendaItem(title: title, start: start, end: end, modeRaw: "work", kindRaw: kind.rawValue, isAllDay: allDay)
}

@Suite("Preguntas a la secretaria")
struct SecretaryQuestionTests {
    @Test(arguments: ["qué tengo hoy", "Oye Planaby, ¿qué tengo hoy?", "dime qué me toca hoy por favor", "¿Cuál es mi agenda?", "estoy libre hoy"])
    func todayIsRecognizedWithoutQuestionMarks(_ text: String) {
        #expect(detect(text) == agenda(at(2), at(3), "Hoy"))
    }

    /// «¿Tengo algo hoy?» «¿Y mañana?»: la 2.0.87 contestaba que no había nada que planificar.
    @Test func andTomorrowFollowsThePreviousQuestion() {
        let today = agenda(at(2), at(3), "Hoy")
        #expect(SecretaryQuestion.detect("Y mañana?", after: today, now: now, calendar: calendar) == agenda(at(3), at(4), "Mañana"))
        #expect(detect("Oye secretario, ¿qué tengo mañana?") == agenda(at(3), at(4), "Mañana"))
        #expect(SecretaryQuestion.detect("y el viernes", after: today, now: now, calendar: calendar) == agenda(at(4), at(5), "El viernes 4 de diciembre"))
        #expect(SecretaryQuestion.detect("¿Y mañana?", after: .tasks(nil, label: ""), now: now, calendar: calendar)
            == .tasks(DateInterval(start: at(3), end: at(4)), label: "Mañana"))
        // Sin pregunta antes, o sin «y», «mañana» sigue siendo una respuesta al asistente.
        #expect(SecretaryQuestion.detect("Y mañana?", after: nil, now: now, calendar: calendar) == nil)
        #expect(SecretaryQuestion.detect("mañana", after: today, now: now, calendar: calendar) == nil)
    }

    @Test func daysPartsAndWeeks() {
        #expect(detect("Qué tengo mañana por la tarde") == agenda(at(3, 14), at(3, 21), "Mañana por la tarde"))
        #expect(detect("qué tengo mañana por la mañana") == agenda(at(3, 6), at(3, 14), "Mañana por la mañana"))
        #expect(detect("léeme la agenda de mañana") == agenda(at(3), at(4), "Mañana"))
        #expect(detect("qué tengo esta mañana") == agenda(at(2, 6), at(2, 14), "Hoy por la mañana"))
        #expect(detect("tengo algo esta noche") == agenda(at(2, 20), at(3), "Hoy por la noche"))
        #expect(detect("qué reuniones tengo el viernes") == agenda(at(4), at(5), "El viernes 4 de diciembre"))
        #expect(detect("¿Qué tengo el 25 de diciembre?") == agenda(at(25), at(26), "El viernes 25 de diciembre"))
        #expect(detect("qué tengo esta semana") == agenda(at(0), at(7), "Esta semana"))
        #expect(detect("qué tengo la semana que viene") == agenda(at(7), at(14), "La semana que viene"))
        #expect(detect("qué tengo el fin de semana") == agenda(at(5), at(7), "El fin de semana"))
    }

    /// Frase real: el dictado perdió el «Qué».
    @Test func questionsWithoutTheirFirstWord() {
        #expect(detect("Eventos, tengo esta semana") == agenda(at(0), at(7), "Esta semana"))
        #expect(detect("reuniones hay mañana") == agenda(at(3), at(4), "Mañana"))
        #expect(detect("Citas tengo el viernes") == agenda(at(4), at(5), "El viernes 4 de diciembre"))
    }

    @Test func nextTasksMessagesAndBriefing() {
        #expect(detect("cuál es mi próxima reunión") == .next([], eventsOnly: true))
        #expect(detect("qué tengo ahora") == .next([], eventsOnly: false))
        #expect(detect("qué tengo más tarde") == .next([], eventsOnly: false))
        #expect(detect("cuándo es la reunión con Marta") == .next(["marta"], eventsOnly: false))
        #expect(detect("a qué hora es el dentista mañana") == .next(["dentista"], eventsOnly: false))
        #expect(detect("qué tareas tengo pendientes") == .tasks(nil, label: ""))
        #expect(detect("qué tengo que entregar el viernes") == .tasks(DateInterval(start: at(4), end: at(5)), label: "El viernes 4 de diciembre"))
        #expect(detect("¿Tengo mensajes importantes?") == .messages)
        #expect(detect("qué mensajes nuevos hay") == .messages)
        #expect(detect("Buenos días, Planaby") == .briefing)
        #expect(detect("ponme al día") == .briefing)
    }

    @Test(arguments: [
        "Tengo que entregar el informe el viernes", "Tengo dentista mañana a las 10", "Oye, que tengo una reunión mañana a las 10",
        "Que tengo reunión mañana a las 10 con Marta", "Que sea el jueves", "Que termine a las 17", "mañana", "a las 5", "el jueves por la tarde", "Reorganiza mi semana",
        "¿Qué tengo mañana? Muévelo al viernes", "Tengo algo que comprar mañana", "Deja libre la tarde", "Agenda una reunión el lunes",
        "Cuando acabe el informe añade una reunión", "¿Cuál es la capital de Francia?",
        "Reuniones tengo dos con Marta", "Citas tengo que pedir el lunes", "Eventos hay que preparar mañana",
    ])
    func requestsAndAnswersAreNotQuestions(_ text: String) {
        #expect(detect(text) == nil)
    }

    @Test(arguments: [
        "qué tengo este mes", "qué tengo el lunes y el martes", "qué tengo el viernes de la semana que viene",
        "qué tengo mañana a primera hora",
    ])
    func whatItCannotAnswerIsSaidInsteadOfGuessed(_ text: String) {
        #expect(detect(text) == .unsupported)
    }

    /// La IA del iPhone, con gimnasio de 21:00 a 23:00, decía que solo quedaba libre desde las 23:00.
    @Test func freeTimeIsCountedWithoutAI() {
        let friday = SecretaryQuestion.free(DateInterval(start: at(4), end: at(5)), label: "El viernes 4 de diciembre")
        for text in ["¿Cuánto tiempo libre tengo el viernes?", "cuántas horas libres tengo el viernes", "qué huecos tengo el viernes",
                     "cuándo estoy libre el viernes", "tengo un hueco el viernes"] {
            #expect(detect(text) == friday, "\(text)")
        }
        #expect(SecretaryQuestion.detect("¿y el viernes?", after: detect("cuánto tiempo libre tengo hoy"), now: now, calendar: calendar) == friday)
        #expect(detect("cuánto tiempo libre tengo") == .free(DateInterval(start: at(2), end: at(3)), label: "Hoy"))
        #expect(detect("cuánto tiempo libre tengo mañana por la tarde")
            == .free(DateInterval(start: at(3, 14), end: at(3, 21)), label: "Mañana por la tarde"))
        for text in ["cuándo tengo un hueco para el dentista", "cuánto tiempo libre tengo el lunes y el martes", "cuánto cuesta un libro"] {
            if case .free = detect(text) { Issue.record("\(text)") }
        }
    }

    @Test func farewellAndModeAreWholeAnswers() {
        #expect(SecretaryQuestion.isFarewell("Gracias, Planaby."))
        #expect(SecretaryQuestion.isFarewell("Eso es todo, gracias"))
        #expect(!SecretaryQuestion.isFarewell("Gracias, y añade una reunión mañana"))
        #expect(SecretaryQuestion.modeAnswer("En el de trabajo") == .work)
        #expect(SecretaryQuestion.modeAnswer("Al plan normal.") == .personal)
        #expect(SecretaryQuestion.modeAnswer("Cena con Ana en normal") == nil)
    }
}

@Suite("Respuestas de la secretaria")
struct SecretaryReplyTests {
    private let items = [
        item("Repaso", at(2, 8), at(2, 9)),
        item("Informe", at(2, 9, 30), at(2, 11), kind: .workBlock),
        item("Reunión con Marta", at(2, 16), at(2, 17)),
        item("Dentista", at(3, 9), at(3, 10)),
        item("Festivo", at(8), at(9), allDay: true),
    ]

    private func free(_ start: Date, _ end: Date, _ label: String) -> String {
        SecretaryReply.free(items, in: DateInterval(start: start, end: end), label: label, now: now, calendar: calendar)
    }

    @Test func freeTimeSkipsWhatIsBusyAndWhatHasPassed() {
        #expect(free(at(3), at(4), "Mañana") == "Mañana tienes 15 h de tiempo libre:\n• de 08:00 a 09:00\n• de 10:00 a 24:00")
        // Son las 10:00, y el informe acaba a las 11:00.
        #expect(free(at(2), at(3), "Hoy") == "Hoy tienes 12 h de tiempo libre:\n• de 11:00 a 16:00\n• de 17:00 a 24:00")
        #expect(free(at(4), at(5), "El viernes") == "El viernes lo tienes todo libre.")
        #expect(free(at(3, 9), at(3, 10), "Entonces") == "Entonces no tienes ningún hueco.")
        #expect(free(at(8), at(9), "El martes") == "El martes lo tienes todo libre.\nTodo el día: Festivo.")
        #expect(free(at(1), at(5), "Estos días") == """
            Estos días tienes libre, contando desde las 08:00:
            • hoy, 12 h
            • mañana, 15 h
            • el viernes 4 de diciembre, todo el día
            """)
    }

    @Test func farDatesInAnotherYearSayTheYear() {
        let far = calendar.date(from: DateComponents(year: 2027, month: 8, day: 2))!
        #expect(SecretaryReply.day(far, now: now, calendar: calendar) == "el lunes 2 de agosto de 2027")
        let near = calendar.date(from: DateComponents(year: 2027, month: 1, day: 3))!
        #expect(SecretaryReply.day(near, now: now, calendar: calendar) == "el domingo 3 de enero")
    }

    private func say(_ day: Int, _ label: String) -> String {
        SecretaryReply.agenda(items, in: DateInterval(start: at(day), end: at(day + 1)), label: label, now: now, calendar: calendar)
    }

    @Test func todayOnlyCountsWhatIsLeft() {
        #expect(say(2, "Hoy") == "Hoy te quedan dos cosas:\n• Informe, hasta las 11:00\n• Reunión con Marta, de 16:00 a 17:00")
        #expect(say(3, "Mañana") == "Mañana tienes una cosa:\n• Dentista, de 09:00 a 10:00")
        #expect(say(8, "El martes") == "El martes tienes una cosa:\n• Festivo, todo el día")
        #expect(say(4, "El viernes") == "El viernes no tienes nada en la agenda.")
    }

    @Test func ongoingItemsThisWeekStartToday() {
        let week = DateInterval(start: at(0), end: at(7))
        let text = SecretaryReply.agenda(
            [item("Vacaciones", at(0), at(5), allDay: true)], in: week, label: "Esta semana", now: now, calendar: calendar
        )
        #expect(text == "Esta semana te queda una cosa:\n• hoy, Vacaciones, todo el día")
    }

    @Test func nextAndSearch() {
        func next(_ words: [String], eventsOnly: Bool = false) -> String {
            SecretaryReply.next(
                words, items: items, tasks: [.init(title: "Presupuesto", deadline: at(4, 23, 59))],
                eventsOnly: eventsOnly, now: now, calendar: calendar
            )
        }
        #expect(next([]) == "Ahora tienes «Informe», hasta las 11:00. Después es «Reunión con Marta», hoy, de 16:00 a 17:00.")
        #expect(next([], eventsOnly: true) == "Lo próximo es «Reunión con Marta», hoy, de 16:00 a 17:00.")
        #expect(next(["dentista"]) == "«Dentista» es mañana, de 09:00 a 10:00.")
        #expect(next(["presupuesto"]) == "La tarea «Presupuesto» vence el viernes 4 de diciembre.")
        #expect(next(["fontanero"]).hasPrefix("No encuentro «fontanero»"))
    }

    /// Sin permiso para ver el Calendario del iPhone, «no tienes nada» tiene que decir dónde ha mirado.
    @Test func onlyEmptyAnswersSayThatNoCalendarWasRead() {
        let note = SecretaryReply.onlyPlanaby
        func week(_ items: [AgendaItem]) -> String {
            SecretaryReply.agenda(
                items, in: DateInterval(start: at(0), end: at(7)), label: "Esta semana", emptyNote: note, now: now, calendar: calendar
            )
        }
        func next(_ words: [String], _ items: [AgendaItem]) -> String {
            SecretaryReply.next(words, items: items, tasks: [], eventsOnly: false, emptyNote: note, now: now, calendar: calendar)
        }
        #expect(week([]) == "Esta semana ya no tienes nada en la agenda. " + note)
        #expect(next([], []).hasSuffix(note))
        #expect(next(["fontanero"], items).hasSuffix(note + " Si es algo general, dime «busca fontanero»."))
        #expect(!week(items).contains(note))
        #expect(!next([], items).contains(note))
        #expect(note.contains("no tengo permiso"))
        #expect(SecretaryReply.spoken(note) == note)
    }

    @Test func tasksAndMessages() {
        let tasks = [SecretaryReply.Task(title: "B", deadline: at(3, 12)), .init(title: "A", deadline: at(1, 12))]
        #expect(SecretaryReply.tasks(tasks, in: nil, label: "", now: now, calendar: calendar)
            == "Tienes dos tareas pendientes:\n• A, venció el martes 1 de diciembre\n• B, vence mañana")
        #expect(SecretaryReply.tasks(tasks, in: DateInterval(start: at(4), end: at(5)), label: "El viernes", now: now, calendar: calendar)
            == "El viernes no vence ninguna tarea.")
        #expect(SecretaryReply.messages([], focusing: false) == "No tienes mensajes importantes pendientes.")
        // Concentrándote no dice que no haya nada: puede haber mensajes guardados.
        #expect(SecretaryReply.messages([], focusing: true).contains("en el descanso"))
    }

    @Test func spokenTextHasNoSymbolsAndShortLists() {
        let reply = "Hoy te quedan cinco cosas:\n• A, de 09:00 a 10:00\n• B\n• C\n• D\n• E\nNada más"
        #expect(SecretaryReply.spoken(reply)
            == "Hoy te quedan cinco cosas: A, de 09:00 a 10:00. B. C. Y dos más. Nada más.")
        #expect(SecretaryReply.spoken("• «Informe» — miércoles 25 nov · 10:00–11:30, 1 h 30 min")
            == "Informe, miércoles 25 de noviembre, 10:00 a 11:30, 1 hora 30 minutos.")
        #expect(SecretaryReply.spoken("") == "")
    }
}
