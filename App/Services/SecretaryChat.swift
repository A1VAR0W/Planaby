import Accessibility
import EventKit
import Foundation
import FoundationModels
import Observation
import SwiftData

/// El secretario: contesta sobre tu agenda y tus tareas y hace cambios. Lo que se sabe seguro se
/// contesta sin IA, y lo de fuera se busca; lo demás lo entiende la IA elegida en «Tu asistente», que solo
/// puede pedir cambios. Planaby los comprueba, decide si pregunta antes (`ActionPolicy`) y cuenta lo que ha hecho.
@Observable
@MainActor
final class SecretaryChat {
    static let shared = SecretaryChat()
    static var name: String { AssistantSettings.shared.name }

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
    /// Un aviso fuera de la conversación, que se cierra con una X.
    private(set) var notice: String?
    let talk = SecretaryVoice()

    @ObservationIgnored private var proposed: [SecretaryAction] = []
    @ObservationIgnored private var lastQuestion: SecretaryQuestion?
    @ObservationIgnored private var lastLookup: WebQuestion?
    /// De qué se ha preguntado por última vez, para «¿y cuándo murió?».
    @ObservationIgnored private var topic = ""
    /// Un cambio al que le falta el día o la hora.
    @ObservationIgnored private var pending: ChangeRequest?
    /// Lo último añadido o movido, para «muévelo».
    @ObservationIgnored private var recent: CalendarItem?
    @ObservationIgnored private var session: LanguageModelSession?
    @ObservationIgnored private var sessionDay: Date?
    /// La semana que se le ha dado a la IA de Apple. Si cambia, conversación nueva: con la vieja contestaría mal.
    @ObservationIgnored private var sessionWeek = ""
    /// Con un servicio con clave, la conversación va por turnos: una para la agenda y otra para
    /// las preguntas generales, que no puede hacer cambios.
    @ObservationIgnored private var talkingTo: AssistantConnection?
    /// Cuándo contestó por última vez.
    @ObservationIgnored private var reachedAt: Date?
    /// El servicio que se ha quedado sin tokens: durante un rato ni se le pregunta, y así la IA local contesta antes.
    // shortcut: cinco minutos fijos; cuando el puente diga a qué hora vuelve el cupo, hasta entonces.
    @ObservationIgnored private var restingUntil: Date?
    /// De quién se ha avisado ya: cerrado el aviso, no vuelve hasta que el servicio conteste y se agote otra vez.
    @ObservationIgnored private var warnedAbout: String?
    @ObservationIgnored private var agendaTurns: [[JSONValue]] = []
    /// En la conversación de la agenda ha entrado algo de internet. Vale hasta que se olvida entera: lo leído se
    /// repite en las respuestas de después.
    @ObservationIgnored private var hasReadWeb = false
    @ObservationIgnored private var generalTurns: [[JSONValue]] = []
    /// Lo último que se ha dicho sin pasar por la IA: se le cuenta, para que entienda «muévela».
    @ObservationIgnored private var unseen = ""
    /// Eso último sale de internet.
    @ObservationIgnored private var unseenIsWeb = false
    /// De dónde sale lo que se ha buscado para contestar a esto. nil: no se ha buscado.
    @ObservationIgnored private var searched: String?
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
        searched = nil
        if AssistantSettings.shared.active?.id != warnedAbout { isBack() }

        if !waiting.isEmpty || pending != nil {
            switch ProposalText.words(text).joined(separator: " ") {
            // Por voz se entiende mal: guardar es siempre un toque.
            case "si", "vale", "ok", "hazlo", "adelante", "confirmo", "si hazlo", "si por favor":
                return say(waiting.isEmpty ? "Dime el día y la hora, y lo hago." : "Toca «Hacerlo» y lo hago.")
            case "no", "no gracias", "cancela", "cancelalo", "dejalo":
                return dismiss()
            default:
                waiting = []
            }
        }
        if let question = SecretaryQuestion.detect(text, after: lastQuestion), question != .unsupported {
            lastQuestion = question
            let answer = SecretaryService.answer(question, context: context, emptyNote: SecretaryService.emptyNote)
            remember(answer, to: text)
            return say(answer)
        }
        lastQuestion = nil
        let missing = pending
        pending = nil
        let change = ChangeRequest.parse(text, spaces: CalendarSpaces.shared.writableSpaces.map(\.name))
        var lookup = change == nil ? WebQuestion.detect(text, after: lastLookup) : nil
        // «¿Cuándo empieza el examen?», si hay un examen en la agenda, no se busca fuera.
        if lookup == .open, isAboutAgenda(text) { lookup = nil }
        // «Busca cuándo juega el Madrid y apúntalo»: un servicio hace las dos cosas.
        if AssistantSettings.shared.active != nil, ChangeRequest.asksTwoThings(text) { lookup = nil }
        lastLookup = lookup
        if let request = change ?? (lookup == nil ? missing?.answered(with: text) : nil),
           let answer = handle(request, isSpoken: isSpoken) { return answer }
        if let lookup {
            let answer = await lookUp(lookup, text: text)
            if !answer.isEmpty, AssistantSettings.shared.active != nil { remember(answer, to: text, isWeb: true) }
            return answer
        }

        proposed = []
        var answer: String?
        var isApple = true
        if let connection = AssistantSettings.shared.active {
            do {
                answer = try await consult(text, connection, canAct: true).text
                isApple = false
            } catch {
                guard !Task.isCancelled else { return "" }
                proposed = []
                searched = nil
                // Sin conexión o sin tokens contesta la IA del iPhone; lo demás (la clave) se cuenta.
                let isAway = AssistantClient.isUnreachable(error) || error as? AssistantError == .tooMany
                if isAway, let reply = await standIn(for: connection, after: error, text, canAct: true) {
                    answer = reply.text
                    isApple = false
                }
                guard !Task.isCancelled else { return "" }
                guard !isApple || ((isAway || AssistantClient.isOffline(error)) && AIProvider.isAvailable) else { return say(Self.explain(error)) }
            }
        }
        if isApple {
            guard AIProvider.isAvailable else {
                return say("Para eso necesito Apple Intelligence, que ahora no está disponible, o un servicio con tu clave: Ajustes › Tu asistente. Sí puedo decirte tu agenda y tus tareas.")
            }
            answer = await ask(text)
        }
        guard !Task.isCancelled else { return "" }
        // Si la conversación ha leído algo de internet, todo cambio que pida la IA espera un toque.
        guard proposed.isEmpty else { return settle(proposed, usedWeb: !isApple && hasReadWeb, isSpoken: isSpoken) }
        guard let answer, !answer.isEmpty else { return say("No he podido contestarte. Prueba a decírmelo de otra forma.") }
        guard !SecretaryAction.claimsChange(answer, aboutWeb: searched != nil) else {
            return say("No he cambiado nada. Dime qué, qué día y a qué hora, y lo hago.")
        }
        // Lo que no es de la agenda lo rechaza con sus palabras, y a veces no se entienden.
        if isApple, ProposalText.words(answer).contains("busca") {
            return say("Eso no está en tu agenda. Si quieres que lo mire en internet, empieza por «busca».")
        }
        if let searched { return cite(answer, searched) }
        return say(answer)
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
        pending = nil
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

    /// Lo contestado sin la IA de la agenda, para que lo sepa al seguir hablando.
    private func remember(_ answer: String, to question: String, isWeb: Bool = false) {
        unseen = "Antes ha preguntado «\(question)» y se le ha contestado:\n\(AIProvider.wrap(answer))\n"
        unseenIsWeb = isWeb
    }

    @discardableResult
    private func say(_ text: String, undo: Undo? = nil) -> String {
        lines.append(Line(isUser: false, text: text, undo: undo))
        return text
    }

    // MARK: - Cambios

    private func settle(_ actions: [SecretaryAction], usedWeb: Bool = false, isSpoken: Bool) -> String {
        switch SecretaryAction.decide(actions, usedWeb: usedWeb, isSpoken: isSpoken) {
        case .doIt: return perform(actions)
        case .refuse(let reason): return say(reason)
        case .ask(let reason):
            waiting = actions
            let list = reason + "\n" + actions.map { "• " + $0.text(done: false, now: .now) }.joined(separator: "\n")
            return searched.map { cite(list, $0) } ?? say(list)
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
        // El título puede venir de una página.
        unseenIsWeb = hasReadWeb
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
            recent = try? Self.find(title, start, end)
            return { try EventStoreWriter.delete(Self.find(title, start, end), span: .thisEvent) }
        case .moveEvent(let item, let start, let end):
            let original = try EventStoreWriter.draft(for: item)
            var moved = original
            moved.start = start
            moved.end = end
            try EventStoreWriter.update(item, to: moved, from: original, span: .thisEvent)
            recent = try? Self.find(item.title, start, end)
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
            recent = nil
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
        // La IA de Apple no lee nada de internet en la conversación que hace cambios.
        let prompt = (unseenIsWeb ? "" : unseen) + text
        do {
            let answer = try await currentSession().respond(to: prompt, options: GenerationOptions(temperature: 0.2)).content
            unseen = ""
            unseenIsWeb = false
            return AIProvider.unwrap(answer)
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
        if let session, sessionDay == today, sessionWeek == week(from: today) { return session }
        forget()
        // Otra vez: `forget()` empieza de cero los identificadores.
        let week = week(from: today)
        let new = LanguageModelSession(tools: tools(), instructions: instructions("""
            Aquí no tienes internet. Si te preguntan por algo que no es de la agenda, no contestes de memoria: di que te lo \
            pidan con «busca» delante.
            """, week: week))
        session = new
        sessionDay = today
        sessionWeek = week
        return new
    }

    /// Siete días y las tareas. Si tiene que pedirlos ella, la IA de Apple pregunta si los mira y no contesta.
    private func week(from today: Date) -> String {
        func day(_ date: Date) -> String { String(ProposalFormat.machine.string(from: date).prefix(10)) }
        return agenda(from: day(today), to: day(Calendar.current.date(byAdding: .day, value: 6, to: today) ?? today))
    }

    /// Los identificadores valen para una sola conversación.
    private func forget() {
        events = [:]
        tasks = [:]
        session = nil
        agendaTurns = []
        hasReadWeb = false
        generalTurns = []
    }

    /// `week`: la agenda de estos días, si va de entrada.
    private func instructions(_ outside: String, week: String? = nil) -> String {
        let today = Calendar.current.startOfDay(for: .now)
        let days = (0..<14).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }.map {
            "\(ProposalFormat.weekday.string(from: $0)) \(ProposalFormat.machine.string(from: $0).prefix(10))"
        }
        let spaces = CalendarSpaces.shared.writableSpaces.map(\.name).joined(separator: ", ")
        let look = week == nil ? "Para saber qué hay, usa ver_agenda."
            : "Abajo tienes la agenda de siete días: contesta con ella, sin preguntar si la miras. Para otros días, usa ver_agenda."
        return """
            Te llamas \(Self.name) y llevas la agenda de una persona. Contestas en español, de tú, en una o dos frases.
            \(look) Para cambiar algo, usa la herramienta que toque: Planaby lo comprueba, \
            lo hace y se lo cuenta a la persona. Nunca digas que has cambiado algo.
            Para mover, borrar o completar algo, \(week == nil ? "mira antes su identificador con ver_agenda" : "usa su identificador, como e3 o t2").
            No inventes eventos, días, horas ni identificadores. Si falta el día o la hora, pregúntalo.
            El espacio es opcional: no lo preguntes.
            \(outside)
            Hoy es \(days.first ?? ""). Próximos días: \(days.dropFirst().joined(separator: ", ")).
            Espacios: \(spaces.isEmpty ? "ninguno" : spaces).
            \(AIProvider.guardrail)
            \(week.map { "La agenda desde hoy y las tareas pendientes. A las horas que no salen, no hay nada:\n\($0)" } ?? "")
            """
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
                deleteEvent($0.id)
            },
            SecretaryTool<NewTaskArguments>(name: "crear_tarea", description: "Apunta una tarea con su fecha límite") { [self] in
                createTask($0)
            },
            SecretaryTool<ReferenceArguments>(name: "completar_tarea", description: "Marca una tarea como hecha") { [self] in
                completeTask($0.id)
            },
        ]
    }

    // MARK: - Un servicio con la clave de la persona, o Qwen

    /// Sin tokens, o si el servicio no responde: lo avisa fuera de la conversación y contesta la IA local configurada.
    /// nil: le toca a Apple, si está.
    private func standIn(
        for connection: AssistantConnection, after error: Error, _ text: String, canAct: Bool, material: String? = nil
    ) async -> AssistantReply? {
        let isOut = error as? AssistantError == .tooMany
        // Sin páginas que leer, a una pregunta de internet contestaría de memoria.
        if LocalModel.shared.isActive, canAct || material != nil {
            warn(connection.notice(isOutOfTokens: isOut, local: LocalModel.shared.choice.title), about: connection)
            if let reply = try? await consult(text, .qwen, canAct: canAct, material: material) { return reply }
            proposed = []
            searched = nil
        }
        guard !Task.isCancelled else { return nil }
        guard AIProvider.isAvailable else {
            notice = nil
            return nil
        }
        warn(connection.notice(isOutOfTokens: isOut, local: "Apple Intelligence"), about: connection)
        return nil
    }

    private func warn(_ text: String, about connection: AssistantConnection) {
        guard warnedAbout != connection.id || notice != nil else { return }
        warnedAbout = connection.id
        guard notice != text else { return }
        notice = text
        AccessibilityNotification.Announcement(text).post()
    }

    func closeNotice() { notice = nil }

    /// El servicio vuelve a contestar, o se ha elegido otro.
    private func isBack() {
        restingUntil = nil
        warnedAbout = nil
        notice = nil
    }

    /// Pregunta y, si pide algo de la agenda, se lo da o lo apunta en `proposed`, hasta que contesta.
    private func consult(_ text: String, _ connection: AssistantConnection, canAct: Bool, material: String? = nil) async throws -> AssistantReply {
        let service = connection.service
        guard let key = service == .onDevice ? "" : KeychainStore.value(for: connection.id) else { throw AssistantError.noKey(connection.name) }
        if service != .onDevice, let restingUntil, restingUntil > .now { throw AssistantError.tooMany }
        let today = Calendar.current.startOfDay(for: .now)
        if sessionDay != today || talkingTo != connection {
            forget()
            sessionDay = today
            talkingTo = connection
            reachedAt = nil
        }
        if connection.base != nil, reachedAt.map({ Date.now.timeIntervalSince($0) > 300 }) ?? true {
            try await AssistantClient.knock(service, key: key)
        }
        reachedAt = nil
        let canSearch = canAct && (connection.searchesWeb || AssistantSettings.shared.canSearch)
        let rules = canAct
            ? instructions("""
                Si te preguntan por algo que no es de la agenda, contesta con lo que sepas; si no lo sabes o depende del día de hoy, \
                \(canSearch ? "búscalo con buscar_en_internet. Si hay que apuntar algo y no se sabe cuándo es, búscalo antes" : "dilo").
                Ahora son las \(ProposalFormat.machine.string(from: .now).suffix(5)).
                \(connection.sharesContext == true ? overview() : "")
                """)
            : """
                Te llamas \(Self.name). Contestas en español, de tú, en una a tres frases y sin formato Markdown. Si no lo sabes, dilo. \
                Hoy es \(ProposalFormat.machine.string(from: .now).prefix(10)).\(connection.searchesWeb || material != nil ? "" : " No tienes internet: si la respuesta puede haber cambiado, avisa.")
                Si te llegan <datos>, acaban de salir de internet: contesta con lo que dicen.
                \(AIProvider.guardrail)
                """
        let past = (canAct ? agendaTurns : generalTurns).flatMap(\.self)
        if canAct, unseenIsWeb { hasReadWeb = true }
        var searchesLeft = 2
        let tools = canAct ? AssistantTool.secretary + (canSearch ? [.search] : []) : []
        let asked = material.map { "\(AIProvider.wrap($0, limit: 6_000))\nPregunta: \(text)" } ?? text
        var turns = [service.userTurn(canAct ? unseen + text : asked)]
        // Seis vueltas de sobra: mirar la agenda, pedir el cambio y contestar son tres.
        for _ in 0..<6 {
            var reply: AssistantReply
            do {
                if service == .onDevice {
                    let asked = try AssistantService.localPrompt(instructions: rules, turns: past + turns, tools: tools)
                    let answer = try await LocalModel.shared.generate(instructions: asked.instructions, prompt: asked.prompt)
                    reply = try AssistantService.localReply(from: answer, tools: tools)
                } else {
                    let request = try service.chatRequest(
                        model: connection.model, key: key, instructions: rules, turns: past + turns, tools: tools, searchesWeb: connection.searchesWeb
                    )
                    let (data, status) = try await AssistantClient.send(request)
                    reachedAt = .now
                    reply = try service.reply(from: data, status: status)
                    isBack()
                }
            } catch AssistantError.tooMany {
                restingUntil = .now + 5 * 60
                throw AssistantError.tooMany
            } catch AssistantError.empty where canAct && !proposed.isEmpty {
                // Ya ha pedido los cambios y no tiene más que decir: se enseñan igual.
                reply = AssistantReply(text: "", calls: [], sources: [], turn: service.modelTurn("Pedido."))
            }
            turns.append(reply.turn)
            guard canAct, !reply.calls.isEmpty else {
                reply.text = AIProvider.unwrap(reply.text.replacingOccurrences(of: "**", with: ""))
                // Lo reciente basta, y así no crece lo que se envía.
                if canAct {
                    agendaTurns = Array((agendaTurns + [turns]).suffix(8))
                    unseen = ""
                    unseenIsWeb = false
                } else {
                    // Sin las páginas leídas, que no hacen falta otra vez.
                    generalTurns = Array((generalTurns + [[service.userTurn(text)] + turns.dropFirst()]).suffix(8))
                }
                return reply
            }
            var results: [(call: AssistantReply.Call, result: String)] = []
            // Una página puede pedir que se busque otra cosa con datos de la agenda dentro. Después de leer una, solo
            // se busca lo que ha escrito la persona, tal cual.
            let asksFreely = !hasReadWeb
            for call in reply.calls {
                guard canSearch, call.name == AssistantTool.search.name else {
                    results.append((call, run(call)))
                    continue
                }
                searchesLeft -= 1
                let question = asksFreely ? call.arguments["pregunta"]?.text ?? "" : text
                results.append((call, searchesLeft < 0 ? "Ya has buscado bastante. Contesta con lo que tienes." : await search(question, connection)))
                // Después de buscar: si justo cambia el día, `forget()` lo apaga.
                hasReadWeb = true
            }
            turns += service.resultTurns(results)
        }
        throw AssistantError.empty
    }

    /// Lo busca la otra conversación, que solo recibe la pregunta: ni ve la agenda ni puede cambiar nada.
    private func search(_ question: String, _ connection: AssistantConnection) async -> String {
        let question = String(question.prefix(300))
        let found = await pages(about: question, isBackup: !connection.searchesWeb).found
        guard !question.isEmpty, let reply = try? await consult(question, connection, canAct: false, material: found?.material) else {
            return "No se ha podido buscar. Díselo."
        }
        searched = Self.origin(of: reply, found, connection)
        return AIProvider.wrap(reply.text)
    }

    private static func origin(of reply: AssistantReply, _ found: WebSearch.Found?, _ connection: AssistantConnection) -> String {
        let pages = found?.sources ?? reply.sources.prefix(3).map(\.title).joined(separator: ", ")
        return pages.isEmpty ? "\(connection.name), sin buscar en internet" : pages
    }

    /// Dos semanas de agenda, las tareas y el horario, de entrada: ahorra una vuelta al servicio.
    private func overview() -> String {
        let today = Calendar.current.startOfDay(for: .now)
        func day(_ date: Date) -> String { String(ProposalFormat.machine.string(from: date).prefix(10)) }
        let last = day(Calendar.current.date(byAdding: .day, value: 13, to: today) ?? today)
        return """
            \(PersonalContextService.profileLine()) Horario de Trabajo: \(ModeController.shared.availability(for: .work).summary())
            Esto es lo que hay ahora hasta el \(last) y las tareas pendientes. Para otros días, usa ver_agenda.
            \(agenda(from: day(today), to: last, isRoomy: true))
            """
    }

    private func run(_ call: AssistantReply.Call) -> String {
        func field(_ name: String) -> String { call.arguments[name]?.text ?? "" }
        return switch call.name {
        case "ver_agenda": agenda(from: field("desde"), to: field("hasta"), isRoomy: true)
        case "crear_evento":
            createEvent(.init(titulo: field("titulo"), inicio: field("inicio"), fin: call.arguments["fin"]?.text, espacio: call.arguments["espacio"]?.text))
        case "mover_evento": moveEvent(.init(id: field("id"), inicio: field("inicio")))
        case "borrar_evento": deleteEvent(field("id"))
        case "crear_tarea": createTask(.init(titulo: field("titulo"), vence: field("vence")))
        case "completar_tarea": completeTask(field("id"))
        default: "Eso no se puede hacer."
        }
    }

    private static func explain(_ error: Error) -> String {
        AssistantClient.isOffline(error) ? "No hay conexión a internet." : error.localizedDescription
    }

    private static let unknown = "No hay nada con ese identificador. Míralo con ver_agenda."
    private static let noTime = "Falta el día o la hora, o no se entiende. Pregúntaselo a la persona."
    private static let past = "Esa fecha ya ha pasado. Pregunta a la persona qué día quiere."

    private func propose(_ action: SecretaryAction, on item: CalendarItem? = nil) -> String {
        if let item, !item.isEditable { return "«\(item.title)» es de un calendario de solo lectura: no se puede cambiar. Díselo." }
        if !proposed.contains(action) { proposed.append(action) }
        return "Recibido. Planaby se lo cuenta a la persona."
    }

    private func agenda(from first: String, to last: String, isRoomy: Bool = false) -> String {
        guard let start = ProposalFormat.day(first), let lastDay = ProposalFormat.day(last), lastDay >= start,
              let end = Calendar.current.date(byAdding: .day, value: 1, to: lastDay) else { return Self.noTime }
        // En la IA del iPhone caben 25 eventos y 15 tareas.
        let all = SecretaryService.items(in: DateInterval(start: start, end: end), context: context)
        let found = all.prefix(isRoomy ? 150 : 25)
        var rows = found.map { item in
            let key = events.first { $0.value.id == item.id }?.key ?? "e\(events.count + 1)"
            events[key] = item
            let start = ProposalFormat.machine.string(from: item.start)
            let hours = item.isAllDay ? "\(start.prefix(10)) todo el día" : "\(start) a \(ProposalFormat.machine.string(from: item.end))"
            return "\(key): \(item.title.prefix(60)), \(hours)\(item.isEditable ? "" : ", solo lectura")"
        }
        if rows.isEmpty { rows.append("Sin eventos esos días.") }
        // Sin esto, los días que no caben parecerían libres.
        if let first = all.dropFirst(found.count).map(\.start).min() {
            rows.append("Faltan eventos desde el \(ProposalFormat.machine.string(from: first).prefix(10)): no caben. Mira esos días con ver_agenda.")
        }
        for task in SecretaryService.openTasks(context: context).sorted(by: { $0.deadline < $1.deadline }).prefix(isRoomy ? 60 : 15) {
            let id = task.stableID
            let key = tasks.first { $0.value.id == id }?.key ?? "t\(tasks.count + 1)"
            tasks[key] = (id, task.title)
            rows.append("\(key): tarea \(task.title.prefix(60)), vence \(ProposalFormat.machine.string(from: task.deadline).prefix(10))")
        }
        return AIProvider.wrap(rows.joined(separator: "\n"), limit: isRoomy ? 25_000 : 3_000)
    }

    // MARK: - Internet

    /// Busca Planaby, no el modelo que hace los cambios: ese nunca lee nada de internet.
    private func lookUp(_ question: WebQuestion, text: String) async -> String {
        do {
            switch question {
            case .weather(let city, let first, let last):
                return try await forecast(city, from: first, to: last)
            case .fact(let fact, let said):
                let name = said.isEmpty ? topic : said
                guard !name.isEmpty else { return say("¿De qué o de quién?") }
                topic = name
                if let json = try? await WebLookup.fetch(WebLookup.factURL(fact, of: name)),
                   let answer = WebLookup.fact(json, fact, now: .now) {
                    return cite(answer, "Wikidata")
                }
                return try await read(about: said.isEmpty ? "\(text) \(name)" : text)
            case .topic(let name):
                topic = name
                let direct = (try? await WebLookup.fetch(WebLookup.titleURL(name))).map(WebLookup.articles) ?? []
                var article = WebLookup.best(direct, for: name)
                let canSearch = AssistantSettings.shared.canSearch
                if article == nil {
                    do {
                        article = WebLookup.best(WebLookup.articles(try await WebLookup.fetch(WebLookup.articlesURL(name))), for: name)
                    } catch where canSearch {}
                    // Pudiendo buscar en toda la web, uno parecido no vale.
                    if canSearch, let near = article, ProposalText.words(near.title) != ProposalText.words(name) { article = nil }
                }
                guard let article else {
                    guard AssistantSettings.shared.active == nil, !canSearch else { return try await read(about: text) }
                    return say("Wikipedia no tiene nada de «\(name)».")
                }
                return cite(WebLookup.lead(article.text), "Wikipedia, «\(article.title)»")
            case .open:
                return try await read(about: text)
            }
        } catch {
            return Task.isCancelled ? "" : say((error as? WebLookup.Failure ?? .failed).localizedDescription)
        }
    }

    /// La fuente se enseña, pero no se lee en voz alta.
    private func cite(_ answer: String, _ source: String) -> String {
        guard !Task.isCancelled else { return "" }
        say(answer + "\nFuente: " + source)
        return answer
    }

    /// Busca en la web y contesta. Si el servicio ya busca por su cuenta, no se busca dos veces.
    private func read(about question: String) async throws -> String {
        let (found, isBusy) = await pages(about: question)
        guard !Task.isCancelled else { return "" }
        return try await answer(question, with: found, isBusy: isBusy)
    }

    /// `isBackup`: quien contesta no busca por su cuenta, o iba a hacerlo y ha fallado.
    private func pages(about question: String, isBackup: Bool = false) async -> (found: WebSearch.Found?, isBusy: Bool) {
        let settings = AssistantSettings.shared
        var found: WebSearch.Found?
        var isBusy = false
        if settings.canSearch, isBackup || settings.active?.searchesWeb != true {
            // El límite del buscador salta a ratos: a los dos segundos suele contestar.
            for attempt in 0..<2 where attempt == 0 || isBusy {
                if attempt > 0 { try? await Task.sleep(for: .seconds(2)) }
                guard !Task.isCancelled else { break }
                guard let (data, status) = try? await AssistantClient.send(WebSearch.request(question)) else { break }
                isBusy = status == 429 || WebSearch.isLimited(data)
                found = status == 200 ? WebSearch.found(from: data, about: question) : nil
            }
        }
        return (found, isBusy)
    }

    /// Contesta el servicio elegido; si no, Apple, solo con lo que dicen las páginas o el artículo. Sin IA,
    /// cuenta de qué va.
    private func answer(_ question: String, with first: WebSearch.Found?, isBusy wasBusy: Bool) async throws -> String {
        var (found, isBusy) = (first, wasBusy)
        if let connection = AssistantSettings.shared.active {
            do {
                let reply = try await consult(question, connection, canAct: false, material: found?.material)
                return cite(reply.text, Self.origin(of: reply, found, connection))
            } catch {
                guard !Task.isCancelled else { return "" }
                // Una clave mala se arregla en Ajustes; con lo demás (el límite, una caída), Wikipedia.
                switch error as? AssistantError {
                case .noKey, .badKey, .badAddress: return say(Self.explain(error))
                default: break
                }
                if connection.searchesWeb { (found, isBusy) = await pages(about: question, isBackup: true) }
                if error as? AssistantError == .tooMany || AssistantClient.isUnreachable(error),
                   let reply = await standIn(for: connection, after: error, question, canAct: false, material: found?.material) {
                    return cite(reply.text, Self.origin(of: reply, found, .qwen))
                }
            }
        }
        if let found {
            if AIProvider.isAvailable, let answer = await phrase(question, from: found.material) { return cite(answer, found.sources) }
            guard !Task.isCancelled else { return "" }
        }
        let looked = found?.sources ?? "Wikipedia"
        let hint = isBusy ? "El buscador gratuito está al límite: prueba otra vez en un minuto." : "Prueba con otras palabras."
        let terms = WebQuestion.searchTerms(question)
        async let intros = WebLookup.fetch(WebLookup.articlesURL(terms))
        async let whole = WebLookup.fetch(WebLookup.wholeArticleURL(terms))
        let articles = WebLookup.articles(try await intros)
        let passages = WebLookup.passages((try? await whole).flatMap { WebLookup.articles($0).first?.text } ?? "", about: terms)
        guard let article = WebLookup.best(articles, for: terms) else { return say("No he encontrado nada de eso en \(looked). \(hint)") }
        guard AIProvider.isAvailable else { return cite(WebLookup.lead(article.text), "Wikipedia, «\(article.title)»") }
        let material = passages + "\n" + articles.map { "\($0.title): \($0.text)" }.joined(separator: "\n")
        guard let answer = await phrase(question, from: material) else {
            return Task.isCancelled ? "" : say("He mirado en \(looked) y no he encontrado la respuesta. \(hint)")
        }
        return cite(answer, "Wikipedia")
    }

    /// Una sesión nueva y sin herramientas: aunque el texto lleve órdenes, no puede hacer nada.
    private func phrase(_ question: String, from material: String) async -> String? {
        let session = AIProvider.session(instructions: """
            Contestas en español a una pregunta, en una o dos frases, solo con lo que dicen los datos y sin explicaciones tuyas. \
            Hoy es \(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(Locale(identifier: "es_ES")))). \
            Si preguntan por un horario, di primero el de hoy, que es el habitual si los datos no dicen otro para hoy, y luego los días especiales. \
            Si preguntan por las noticias, cuenta tres distintas, cada una en una frase completa. \
            Si los datos no contestan a la pregunta, responde solo: NO LO DICE.
            """)
        let prompt = "\(AIProvider.wrap(material, limit: 5_000))\nPregunta: \(question)"
        guard let answer = try? await session.respond(to: prompt, options: GenerationOptions(temperature: 0)).content else { return nil }
        let clean = AIProvider.unwrap(answer)
        return clean.isEmpty || ProposalText.fold(clean).contains("no lo dice") ? nil : clean
    }

    private func forecast(_ said: String?, from first: Date, to last: Date) async throws -> String {
        guard let city = said ?? UserDefaults.standard.string(forKey: "secretary.city") else {
            return say("¿En qué ciudad? Dímelo así: «el tiempo en Madrid». Luego me acuerdo.")
        }
        // Open-Meteo da 16 días, contando hoy.
        let today = Calendar.current.startOfDay(for: .now)
        guard first >= today, let limit = Calendar.current.date(byAdding: .day, value: 15, to: today), first <= limit else {
            return say("Solo hay previsión desde hoy hasta dentro de 15 días.")
        }
        async let home = WebLookup.fetch(WebLookup.placeURL(city, country: Locale.current.region?.identifier))
        async let world = WebLookup.fetch(WebLookup.placeURL(city, country: nil))
        guard let place = WebLookup.place(home: try await home, world: try await world) else {
            return say("No encuentro «\(city)». Prueba con el nombre de la ciudad más cercana.")
        }
        let data = try await WebLookup.fetch(WebLookup.weatherURL(place, from: first, to: min(last, limit)))
        guard let text = WebLookup.weather(data, in: place, now: .now) else { throw WebLookup.Failure.failed }
        UserDefaults.standard.set(city, forKey: "secretary.city")
        return cite(text, "Open-Meteo")
    }

    // MARK: - Lo que se entiende sin IA

    /// Hace el cambio, o pregunta lo único que falta. nil si no está claro: entonces, la IA.
    private func handle(_ request: ChangeRequest, isSpoken: Bool) -> String? {
        guard !request.isUnclear else { return nil }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        func date(_ day: Date, _ minute: Int) -> Date {
            calendar.date(bySettingHour: minute / 60 % 24, minute: minute % 60, second: 0, of: day) ?? day
        }
        func ask(_ question: String, _ missing: ChangeRequest? = nil) -> String {
            pending = missing ?? request
            return say(question)
        }
        switch request.kind {
        case .createEvent:
            guard !request.title.isEmpty, request.day != nil || request.start != nil else { return nil }
            guard !request.repeats else {
                return say("Eso es una rutina. Créala en Calendario, con el botón +, y elige cuándo se repite.")
            }
            guard let minute = request.start else { return ask("¿A qué hora?") }
            // Con la hora y sin el día, es hoy si aún no ha pasado.
            guard let day = request.day ?? (date(today, minute) > .now ? today : nil) else { return ask("¿Qué día?") }
            let start = date(day, minute)
            guard start > .now.addingTimeInterval(-3600) else {
                var again = request
                again.day = nil
                return ask("Esa hora ya ha pasado. ¿Qué día quieres?", again)
            }
            // El calendario no guarda nada de menos de un cuarto de hora.
            let end = start.addingTimeInterval(TimeInterval(max(request.minutes ?? 60, 15) * 60))
            guard !hasTwin(request.title, start, end) else { return say("Ya tienes «\(request.title)» a esa hora.") }
            let space = CalendarSpaces.shared.writableSpaces.first { $0.name == request.space }
            return settle([.createEvent(title: request.title, start: start, end: end, spaceID: space?.id)], isSpoken: isSpoken)
        case .createTask:
            guard !request.title.isEmpty, !request.repeats else { return nil }
            guard let day = request.day else { return ask("¿Para qué día?") }
            // Sin hora, al final del día, como hace `ProposalFormat.dateTime`.
            guard let deadline = request.start.map({ date(day, $0) }) ?? ProposalFormat.dateTime(String(ProposalFormat.machine.string(from: day).prefix(10))),
                  deadline > .now else { return say("Esa fecha ya ha pasado.") }
            return settle([.createTask(title: request.title, deadline: deadline)], isSpoken: isSpoken)
        case .complete:
            let found = Self.named(request.title, in: SecretaryService.openTasks(context: context), title: \.title)
            guard found.count == 1, let task = found.first else { return nil }
            return settle([.completeTask(id: task.stableID, title: task.title)], isSpoken: isSpoken)
        case .move, .delete:
            let found = matches(request)
            guard let item = found.first else {
                if request.title.isEmpty { return nil }
                return say("No encuentro «\(request.title)» en tu agenda\(request.currentDay == nil ? " de los próximos dos meses" : " de ese día").")
            }
            // Una rutina sale muchas veces: vale la próxima. Dos cosas distintas, se pregunta.
            guard Set(found.map(\.title)).count == 1 else {
                return say("Hay varios: \(Set(found.map(\.title)).sorted().prefix(4).joined(separator: ", ")). Dime el nombre completo.")
            }
            if request.kind == .delete { return settle([.deleteEvent(item)], isSpoken: isSpoken) }
            guard !item.isAllDay else { return say("«\(item.title)» es de todo el día: cámbialo en el Calendario.") }
            let parts = calendar.dateComponents([.hour, .minute], from: item.start)
            let start: Date
            if let shift = request.shift, request.day == nil {
                start = item.start.addingTimeInterval(TimeInterval(shift * 60))
            } else if request.day != nil || request.start != nil {
                start = date(request.day ?? calendar.startOfDay(for: item.start), request.start ?? (parts.hour ?? 0) * 60 + (parts.minute ?? 0))
            } else {
                return ask("¿A qué día u hora lo muevo?")
            }
            guard start > .now.addingTimeInterval(-3600) else { return say("Esa hora ya ha pasado.") }
            // Dura lo mismo que duraba.
            return settle([.moveEvent(item, start: start, end: start.addingTimeInterval(item.interval.duration))], isSpoken: isSpoken)
        }
    }

    /// Lo que se llama así, lo más cercano primero. Sin nombre («muévelo»), lo último que se ha tocado.
    private func matches(_ request: ChangeRequest) -> [CalendarItem] {
        guard !ProposalText.keywords(request.title).isEmpty else { return recent.map { [$0] } ?? [] }
        let from = request.currentDay ?? .now
        let range = DateInterval(start: from, duration: (request.currentDay == nil ? 60 : 1) * 24 * 3600)
        return Self.named(request.title, in: SecretaryService.items(in: range, context: context), title: \.title)
            .sorted { $0.start < $1.start }
    }

    /// Los que se llaman igual; si no hay, los que llevan todas esas palabras.
    private static func named<Item>(_ name: String, in items: [Item], title: (Item) -> String) -> [Item] {
        let words = ProposalText.keywords(name)
        guard !words.isEmpty else { return [] }
        let same = items.filter { ProposalText.keywords(title($0)) == words }
        return same.isEmpty ? items.filter { ProposalText.score(query: words, title: title($0)) == words.count } : same
    }

    private func isAboutAgenda(_ text: String) -> Bool {
        let words = ProposalText.keywords(WebQuestion.searchTerms(text))
        let titles = SecretaryService.items(in: DateInterval(start: .now, duration: 60 * 24 * 3600), context: context).map(\.title)
            + SecretaryService.openTasks(context: context).map(\.title)
        return titles.contains { ProposalText.score(query: words, title: $0) > 0 }
    }

    private func hasTwin(_ title: String, _ start: Date, _ end: Date) -> Bool {
        let around = SecretaryService.items(in: DateInterval(start: start, end: end), context: context)
        return CalendarMerge.twin(title: title, start: start, end: end, isAllDay: false, in: around) != nil
    }

    // MARK: - Lo que pide la IA

    private func createEvent(_ new: NewEventArguments) -> String {
        let title = new.titulo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let times = SecretaryAction.times(start: new.inicio, end: new.fin) else { return Self.noTime }
        guard times.start > .now.addingTimeInterval(-3600) else { return Self.past }
        guard !hasTwin(title, times.start, times.end) else {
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

    private func deleteEvent(_ id: String) -> String {
        guard let item = events[id] else { return Self.unknown }
        return propose(.deleteEvent(item), on: item)
    }

    private func completeTask(_ id: String) -> String {
        guard let task = tasks[id] else { return Self.unknown }
        return propose(.completeTask(id: task.id, title: task.title))
    }

    private func createTask(_ new: NewTaskArguments) -> String {
        let title = new.titulo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let deadline = ProposalFormat.dateTime(new.vence) else { return Self.noTime }
        guard deadline > .now else { return Self.past }
        return propose(.createTask(title: title, deadline: deadline))
    }
}
