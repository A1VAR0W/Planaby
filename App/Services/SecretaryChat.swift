import EventKit
import Foundation
import FoundationModels
import Observation
import SwiftData

/// El secretario: contesta sobre tu agenda y tus tareas y hace cambios. Lo que se sabe seguro se
/// contesta sin IA; lo demás lo entiende la IA de Apple, que solo puede pedir cambios. Planaby los
/// comprueba, decide si pregunta antes (`ActionPolicy`) y cuenta lo que ha hecho.
@Observable
@MainActor
final class SecretaryChat {
    static let shared = SecretaryChat()
    /// shortcut: el mismo nombre para todos, hasta que esté la pantalla «Tu asistente».
    static let name = "Secretario"

    typealias Undo = @MainActor () throws -> Void

    struct Line: Identifiable {
        let id = UUID()
        let isUser: Bool
        let text: String
        var undo: Undo?
    }

    var isOpen = false {
        didSet { if !isOpen { talk.stop() } }
    }
    private(set) var lines: [Line] = []
    private(set) var isThinking = false
    /// Espera un toque: «Hacerlo» o «No».
    private(set) var waiting: [SecretaryAction] = []
    let talk = SecretaryVoice()

    @ObservationIgnored private var proposed: [SecretaryAction] = []
    /// Ha leído Wikipedia en esta conversación: desde entonces, los cambios se preguntan.
    @ObservationIgnored private var usedWeb = false
    /// Lo consultado en internet para esta respuesta.
    @ObservationIgnored private var readsWikipedia = false
    @ObservationIgnored private var weather: String?
    @ObservationIgnored private var lastQuestion: SecretaryQuestion?
    @ObservationIgnored private var session: LanguageModelSession?
    @ObservationIgnored private var sessionDay: Date?
    /// Lo último que se ha dicho sin pasar por la IA: se le cuenta, para que entienda «muévela».
    @ObservationIgnored private var unseen = ""
    /// Los identificadores cortos que ve la IA.
    @ObservationIgnored private var events: [String: CalendarItem] = [:]
    @ObservationIgnored private var tasks: [String: (id: UUID, title: String)] = [:]

    private var context: ModelContext { PlanabyStore.container.mainContext }

    private init() {}

    // MARK: - Conversación

    /// Contesta y devuelve lo dicho, para leerlo en voz alta. Vacío si se ha cancelado.
    @discardableResult
    func send(_ text: String, isSpoken: Bool = false) async -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isThinking else { return "" }
        lines.append(Line(isUser: true, text: text))
        isThinking = true
        defer { isThinking = false }

        if !waiting.isEmpty {
            switch ProposalText.words(text).joined(separator: " ") {
            // Por voz se entiende mal: guardar es siempre un toque.
            case "si", "vale", "ok", "hazlo", "adelante", "confirmo", "si hazlo", "si por favor":
                return say("Toca «Hacerlo» y lo hago.")
            case "no", "no gracias", "cancela", "dejalo":
                return dismiss()
            default:
                waiting = []
            }
        }
        if let question = SecretaryQuestion.detect(text, after: lastQuestion), question != .unsupported {
            lastQuestion = question
            let answer = SecretaryService.answer(question, context: context, emptyNote: SecretaryService.emptyNote)
            unseen = "Antes ha preguntado «\(text)» y se le ha contestado:\n\(AIProvider.wrap(answer))\n"
            return say(answer)
        }
        lastQuestion = nil
        guard AIProvider.isAvailable else {
            return say("Para eso necesito Apple Intelligence, y ahora no está disponible en este iPhone. Sí puedo decirte tu agenda y tus tareas.")
        }

        proposed = []
        readsWikipedia = false
        weather = nil
        let answer = await ask(text)
        guard !Task.isCancelled else { return "" }
        guard proposed.isEmpty else { return settle(proposed, isSpoken: isSpoken) }
        if let weather {
            say(weather + "\nFuente: Open-Meteo")
            return weather
        }
        guard let answer, !answer.isEmpty else { return say("No he podido contestarte. Prueba a decírmelo de otra forma.") }
        guard !SecretaryAction.claimsChange(answer) else {
            return say("No he cambiado nada. Dime qué, qué día y a qué hora, y lo hago.")
        }
        // La fuente se enseña, pero no se lee en voz alta.
        say(readsWikipedia ? answer + "\nFuente: Wikipedia" : answer)
        return answer
    }

    /// «Hacerlo».
    func confirm() -> String {
        let actions = waiting
        waiting = []
        return perform(actions)
    }

    @discardableResult
    func dismiss() -> String {
        waiting = []
        return say("Vale, no cambio nada.")
    }

    func undo(_ line: Line) {
        guard let index = lines.firstIndex(where: { $0.id == line.id }), let undo = lines[index].undo else { return }
        lines[index].undo = nil
        do {
            try undo()
            say("Deshecho.")
        } catch {
            say("No he podido deshacerlo: \(error.localizedDescription)")
        }
    }

    @discardableResult
    private func say(_ text: String, undo: Undo? = nil) -> String {
        lines.append(Line(isUser: false, text: text, undo: undo))
        return text
    }

    // MARK: - Cambios

    private func settle(_ actions: [SecretaryAction], isSpoken: Bool) -> String {
        switch SecretaryAction.decide(actions, usedWeb: usedWeb, isSpoken: isSpoken) {
        case .doIt: return perform(actions)
        case .refuse(let reason): return say(reason)
        case .ask(let reason):
            waiting = actions
            return say(reason + "\n" + actions.map { "• " + $0.text(done: false, now: .now) }.joined(separator: "\n"))
        }
    }

    private func perform(_ actions: [SecretaryAction]) -> String {
        var undos: [Undo] = []
        var report: [String] = []
        for action in actions {
            do {
                undos.append(try apply(action))
                report.append(action.text(done: true, now: .now) + ".")
            } catch {
                report.append("No he podido: \(action.text(done: false, now: .now)). \(error.localizedDescription)")
            }
        }
        let text = report.joined(separator: "\n")
        unseen = "Lo último que ha hecho Planaby:\n\(AIProvider.wrap(text))\n"
        guard !undos.isEmpty else { return say(text) }
        return say(text) { [undos] in
            for undo in undos.reversed() { try undo() }
        }
    }

    /// Lo hace y devuelve cómo deshacerlo.
    private func apply(_ action: SecretaryAction) throws -> Undo {
        switch action {
        case .createEvent(let title, let start, let end, let spaceID):
            guard let calendarID = CalendarSpaces.shared.blockCalendarID(spaceID: spaceID, mode: .personal) else {
                throw EventStoreWriter.WriteError.readOnly
            }
            try EventStoreWriter.create(.init(title: title, start: start, end: end, calendarID: calendarID))
            return { try EventStoreWriter.delete(Self.find(title, start, end), span: .thisEvent) }
        case .moveEvent(let item, let start, let end):
            let original = try EventStoreWriter.draft(for: item)
            var moved = original
            moved.start = start
            moved.end = end
            try EventStoreWriter.update(item, to: moved, from: original, span: .thisEvent)
            return {
                let now = try Self.find(item.title, start, end)
                let current = try EventStoreWriter.draft(for: now)
                var back = current
                back.start = item.start
                back.end = item.end
                try EventStoreWriter.update(now, to: back, from: current, span: .thisEvent)
            }
        case .deleteEvent(let item):
            var copy = try EventStoreWriter.draft(for: item)
            // De una rutina se borra solo ese día: vuelve como un evento suelto.
            copy.rule = nil
            try EventStoreWriter.delete(item, span: .thisEvent)
            return { [copy] in try EventStoreWriter.create(copy) }
        case .createTask(let title, let deadline):
            let task = PlanTask(title: title, mode: .personal, deadline: deadline, estimatedMinutes: 60, priority: 1)
            task.updatedAt = .now
            context.insert(task)
            try context.save()
            ReminderScheduler.shared.reschedule()
            let id = task.stableID
            return { TaskActions.delete(try Self.task(id), context: PlanabyStore.container.mainContext) }
        case .completeTask(let id, _):
            TaskActions.complete(try Self.task(id), context: context)
            return { TaskActions.reopen(try Self.task(id), context: PlanabyStore.container.mainContext) }
        }
    }

    private static func find(_ title: String, _ start: Date, _ end: Date) throws -> CalendarItem {
        let around = SecretaryService.items(in: DateInterval(start: start, end: end), context: PlanabyStore.container.mainContext)
        guard let item = CalendarMerge.twin(title: title, start: start, end: end, isAllDay: false, in: around.filter(\.isEditable)) else {
            throw EventStoreWriter.WriteError.missing
        }
        return item
    }

    private static func task(_ id: UUID) throws -> PlanTask {
        let found = try PlanabyStore.container.mainContext.fetch(FetchDescriptor<PlanTask>(predicate: #Predicate { $0.uid == id }))
        guard let task = found.first else { throw Missing.task }
        return task
    }

    private enum Missing: LocalizedError {
        case task
        var errorDescription: String? { "Esa tarea ya no está." }
    }

    // MARK: - La IA de Apple

    private func ask(_ text: String, isRetry: Bool = false) async -> String? {
        let prompt = unseen + text
        do {
            let answer = try await currentSession().respond(to: prompt, options: GenerationOptions(temperature: 0.2)).content
            unseen = ""
            return answer.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            // Conversación demasiado larga o sesión estropeada: una vez más, desde cero.
            session = nil
            proposed = []
            guard !isRetry, !Task.isCancelled else { return nil }
            return await ask(text, isRetry: true)
        }
    }

    private func currentSession() -> LanguageModelSession {
        let today = Calendar.current.startOfDay(for: .now)
        if let session, sessionDay == today { return session }
        events = [:]
        tasks = [:]
        usedWeb = false
        let days = (0..<14).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }.map {
            "\(ProposalFormat.weekday.string(from: $0)) \(ProposalFormat.machine.string(from: $0).prefix(10))"
        }
        let spaces = CalendarSpaces.shared.writableSpaces.map(\.name).joined(separator: ", ")
        let new = LanguageModelSession(tools: tools(), instructions: """
            Eres el secretario de una agenda. Contestas en español, de tú, en una o dos frases.
            Para saber qué hay, usa ver_agenda. Para cambiar algo, usa la herramienta que toque: Planaby lo comprueba, \
            lo hace y se lo cuenta a la persona. Nunca digas que has cambiado algo.
            Para mover, borrar o completar algo, mira antes su identificador con ver_agenda.
            No inventes eventos, días, horas ni identificadores. Si falta el día o la hora, pregúntalo.
            Para datos generales (personas, lugares, historia, ciencia) usa buscar_wikipedia y contesta solo con lo que \
            diga; si no lo dice, dilo. No busques nombres ni datos de la agenda. Para el tiempo, usa ver_tiempo.
            No puedes saber noticias, precios ni horarios de tiendas.
            Hoy es \(days.first ?? ""). Próximos días: \(days.dropFirst().joined(separator: ", ")).
            Espacios: \(spaces.isEmpty ? "ninguno" : spaces).
            \(AIProvider.guardrail)
            """)
        session = new
        sessionDay = today
        return new
    }

    private func tools() -> [any Tool] {
        [
            SecretaryTool<DaysArguments>(name: "ver_agenda", description: "Los eventos entre dos días y las tareas pendientes") { [self] in
                agenda(from: $0.desde, to: $0.hasta)
            },
            SecretaryTool<NewEventArguments>(name: "crear_evento", description: "Añade un evento al calendario") { [self] in
                createEvent($0)
            },
            SecretaryTool<MoveEventArguments>(name: "mover_evento", description: "Cambia un evento de día o de hora") { [self] in
                moveEvent($0)
            },
            SecretaryTool<ReferenceArguments>(name: "borrar_evento", description: "Borra un evento") { [self] in
                guard let item = events[$0.id] else { return Self.unknown }
                return propose(.deleteEvent(item), on: item)
            },
            SecretaryTool<NewTaskArguments>(name: "crear_tarea", description: "Apunta una tarea con su fecha límite") { [self] in
                createTask($0)
            },
            SecretaryTool<ReferenceArguments>(name: "completar_tarea", description: "Marca una tarea como hecha") { [self] in
                guard let task = tasks[$0.id] else { return Self.unknown }
                return propose(.completeTask(id: task.id, title: task.title))
            },
            SecretaryTool<SearchArguments>(name: "buscar_wikipedia", description: "Busca datos generales en Wikipedia") { [self] in
                await search($0.tema)
            },
            SecretaryTool<WeatherArguments>(name: "ver_tiempo", description: "El tiempo que hará en una ciudad") { [self] in
                await forecast($0)
            },
        ]
    }

    private static let unknown = "No hay nada con ese identificador. Míralo con ver_agenda."
    private static let noTime = "Falta el día o la hora, o no se entiende. Pregúntaselo a la persona."
    private static let past = "Esa fecha ya ha pasado. Pregunta a la persona qué día quiere."

    private func propose(_ action: SecretaryAction, on item: CalendarItem? = nil) -> String {
        if let item, !item.isEditable { return "«\(item.title)» es de un calendario de solo lectura: no se puede cambiar. Díselo." }
        if !proposed.contains(action) { proposed.append(action) }
        return "Recibido. Planaby se lo cuenta a la persona."
    }

    private func agenda(from first: String, to last: String) -> String {
        guard let start = ProposalFormat.day(first), let lastDay = ProposalFormat.day(last), lastDay >= start,
              let end = Calendar.current.date(byAdding: .day, value: 1, to: lastDay) else { return Self.noTime }
        // shortcut: 25 eventos y 15 tareas, lo que cabe en la IA del iPhone; con modelos grandes, más.
        let found = SecretaryService.items(in: DateInterval(start: start, end: end), context: context).prefix(25)
        var rows = found.map { item in
            let key = events.first { $0.value.id == item.id }?.key ?? "e\(events.count + 1)"
            events[key] = item
            let start = ProposalFormat.machine.string(from: item.start)
            let hours = item.isAllDay ? "\(start.prefix(10)) todo el día" : "\(start) a \(ProposalFormat.machine.string(from: item.end))"
            return "\(key): \(item.title.prefix(60)), \(hours)\(item.isEditable ? "" : ", solo lectura")"
        }
        if rows.isEmpty { rows.append("Sin eventos esos días.") }
        for task in SecretaryService.openTasks(context: context).sorted(by: { $0.deadline < $1.deadline }).prefix(15) {
            let id = task.stableID
            let key = tasks.first { $0.value.id == id }?.key ?? "t\(tasks.count + 1)"
            tasks[key] = (id, task.title)
            rows.append("\(key): tarea \(task.title.prefix(60)), vence \(ProposalFormat.machine.string(from: task.deadline).prefix(10))")
        }
        return AIProvider.wrap(rows.joined(separator: "\n"), limit: 3_000)
    }

    // MARK: - Internet

    private func search(_ topic: String) async -> String {
        do {
            let found = WebLookup.articles(try await WebLookup.fetch(WebLookup.articlesURL(topic)))
            guard !found.isEmpty else { return "Wikipedia no tiene nada de eso. Díselo." }
            usedWeb = true
            readsWikipedia = true
            return AIProvider.wrap(found.map { "\($0.title): \($0.text)" }.joined(separator: "\n"), limit: 2_200)
        } catch {
            return "\((error as? WebLookup.Failure ?? .failed).localizedDescription) Díselo."
        }
    }

    private func forecast(_ request: WeatherArguments) async -> String {
        let saved = UserDefaults.standard.string(forKey: "secretary.city")
        let said = request.ciudad?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let city = said.isEmpty ? saved : said else { return "Falta la ciudad. Pregúntasela." }
        guard let first = ProposalFormat.day(request.desde), let last = ProposalFormat.day(request.hasta), last >= first else {
            return Self.noTime
        }
        // Open-Meteo da 16 días, contando hoy.
        let today = Calendar.current.startOfDay(for: .now)
        guard first >= today, let limit = Calendar.current.date(byAdding: .day, value: 15, to: today), first <= limit else {
            return "Solo hay previsión desde hoy hasta dentro de 15 días. Díselo."
        }
        do {
            let country = Locale.current.region?.identifier
            async let home = WebLookup.fetch(WebLookup.placeURL(city, country: country))
            async let world = WebLookup.fetch(WebLookup.placeURL(city, country: nil))
            guard let place = WebLookup.place(home: try await home, world: try await world) else {
                return "No se encuentra esa ciudad. Pregúntasela."
            }
            let data = try await WebLookup.fetch(WebLookup.weatherURL(place, from: first, to: min(last, limit)))
            guard let text = WebLookup.weather(data, in: place, now: .now) else { throw WebLookup.Failure.failed }
            UserDefaults.standard.set(city, forKey: "secretary.city")
            weather = text
            return text
        } catch {
            return "\((error as? WebLookup.Failure ?? .failed).localizedDescription) Díselo."
        }
    }

    // MARK: - Lo que pide

    private func createEvent(_ new: NewEventArguments) -> String {
        let title = new.titulo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let times = SecretaryAction.times(start: new.inicio, end: new.fin) else { return Self.noTime }
        guard times.start > .now.addingTimeInterval(-3600) else { return Self.past }
        let around = SecretaryService.items(in: DateInterval(start: times.start, end: times.end), context: context)
        guard CalendarMerge.twin(title: title, start: times.start, end: times.end, isAllDay: false, in: around) == nil else {
            return "Ya tiene «\(title)» a esa hora. Díselo."
        }
        let space = new.espacio.flatMap { name in
            CalendarSpaces.shared.writableSpaces.first { ProposalText.words($0.name) == ProposalText.words(name) }
        }
        return propose(.createEvent(title: title, start: times.start, end: times.end, spaceID: space?.id))
    }

    private func moveEvent(_ move: MoveEventArguments) -> String {
        guard let item = events[move.id] else { return Self.unknown }
        guard !item.isAllDay else { return "Es de todo el día: se cambia en el Calendario. Díselo." }
        guard let start = SecretaryAction.times(start: move.inicio, end: nil)?.start else { return Self.noTime }
        guard start > .now.addingTimeInterval(-3600) else { return Self.past }
        // Dura lo mismo que duraba.
        return propose(.moveEvent(item, start: start, end: start.addingTimeInterval(item.interval.duration)), on: item)
    }

    private func createTask(_ new: NewTaskArguments) -> String {
        let title = new.titulo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let deadline = ProposalFormat.dateTime(new.vence) else { return Self.noTime }
        guard deadline > .now else { return Self.past }
        return propose(.createTask(title: title, deadline: deadline))
    }
}
