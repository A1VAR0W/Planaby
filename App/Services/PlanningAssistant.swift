import Foundation
import FoundationModels
import os
import SwiftData

// MARK: - Estructuras que genera el modelo

// La IA del iPhone tiene muy poco espacio (unos 4.000 tokens entre instrucciones, formato,
// contexto y respuesta). Con un solo formato para todo no cabía y la respuesta salía cortada
// («no es válida»). Ahora cada petición va por pasos: primero qué pide (`ParsedIntent`), y luego
// solo esa parte, con su formato pequeño y el contexto justo. El orden de las propiedades es el
// orden en que el modelo las escribe.

@Generable(description: "Qué pide la petición")
struct ParsedIntent {
    @Guide(description: "true solo si no tiene nada que ver con planificar eventos, tareas o el calendario")
    var offTopic: Bool
    @Guide(description: "true si pide crear eventos o tareas nuevos")
    var creates: Bool
    @Guide(description: "true si pide cambiar, mover, renombrar, borrar o priorizar algo que ya existe")
    var changes: Bool
    @Guide(description: "true si pone condiciones a todo el plan: dejar libre una franja, nada antes o después de una hora, menos intenso, lo difícil por la mañana, primero lo urgente")
    var conditions: Bool
    @Guide(description: "true si pide reorganizar o replanificar todo, adelantar trabajo o hacer hueco")
    var reorganize: Bool
}

@Generable(description: "Los eventos y tareas nuevos que pide")
struct ParsedCreation {
    @Guide(description: "Cuántos eventos y tareas nuevos pide en total, aunque les falten datos («dos eventos» son 2)", .range(0...30))
    var requestedCount: Int
    @Guide(description: "Cada evento nuevo, uno por elemento, aunque le falte el día o la hora")
    var events: [ParsedEvent]
    @Guide(description: "Trabajos nuevos con fecha límite que hay que repartir en bloques: entregas, informes, estudiar")
    var tasks: [ParsedTask]
    @Guide(description: "Respuesta breve solo si pide algo que Planaby no puede hacer; vacía si no")
    var question: String
}

@Generable(description: "Los cambios sobre lo que ya existe")
struct ParsedChanges {
    @Guide(description: "Un cambio por elemento")
    var edits: [ParsedEdit]
    @Guide(description: "Títulos exactos de tareas guardadas que quiere adelantar o priorizar, en orden; vacío si no")
    var prioritize: [String]
    @Guide(description: "Respuesta breve solo si pide algo que Planaby no puede hacer; vacía si no")
    var question: String
}

@Generable(description: "Las condiciones sobre todo el plan")
struct ParsedConditions {
    var conditions: [ParsedCondition]
}

// De los formatos de Apple Intelligence a lo común (`PlanReading`, también lo que lee el
// modelo local).

extension ParsedEvent {
    var reading: ReadEvent {
        ReadEvent(title: title, day: day, time: time, endTime: endTime, endsNextDay: endsNextDay,
                  durationMinutes: durationMinutes, mode: mode, reminderMinutes: reminderMinutes, repeats: repeats)
    }
}

extension ParsedTask {
    var reading: ReadTask {
        ReadTask(title: title, deadline: deadline, estimatedMinutes: estimatedMinutes, difficulty: difficulty,
                 mode: mode, priority: priority)
    }
}

extension ParsedEdit {
    /// Lo que no viene no cambia. Los valores fuera de rango se descartan en `makeEdit`.
    var fields: ProposalEditFields {
        ProposalEditFields(
            action: action, target: target, title: title ?? "", day: day ?? "", time: time ?? "",
            endTime: endTime ?? "", minutes: max(0, minutes ?? 0), deadline: deadline ?? "",
            priority: priority ?? -1, difficulty: difficulty ?? 0, mode: mode ?? "",
            repeats: repeats ?? "", reminderMinutes: reminderMinutes ?? -1, workDay: workDay ?? "",
            startShift: max(-720, min(720, startShift ?? 0)), keepEnd: keepEnd ?? false,
            endsNextDay: endsNextDay ?? false
        )
    }
}

extension ParsedCondition {
    var fields: ProposalConditionFields { ProposalConditionFields(kind: kind, day: day, from: from, to: to) }
}

/// Un cambio. Solo se escribe lo que cambia (lo demás se queda sin poner): así la respuesta es
/// corta y el modelo no rellena campos por rellenar.
@Generable(description: "Un cambio sobre un elemento que ya existe")
struct ParsedEdit {
    @Guide(description: "update cambia datos; delete lo borra del calendario; remove lo quita de la propuesta; first lo pone antes que las demás tareas; undo deshace el último cambio", .anyOf(["update", "delete", "remove", "first", "undo"]))
    var action: String
    @Guide(description: "Código del elemento (E1, T2, C3, P1); si no está claro cuál es, las palabras del usuario")
    var target: String
    @Guide(description: "Título nuevo")
    var title: String?
    @Guide(description: "Día nuevo yyyy-MM-dd")
    var day: String?
    @Guide(description: "Hora nueva de inicio HH:mm")
    var time: String?
    @Guide(description: "Hora nueva de fin HH:mm")
    var endTime: String?
    @Guide(description: "true si dice que el fin es del día siguiente")
    var endsNextDay: Bool?
    @Guide(description: "Minutos que se mueve solo el comienzo: adelantar media hora es -30, retrasar una hora 60")
    var startShift: Int?
    @Guide(description: "true si pide conservar la hora de fin")
    var keepEnd: Bool?
    @Guide(description: "Duración nueva de un evento o total nuevo de una tarea, en minutos")
    var minutes: Int?
    @Guide(description: "Día yyyy-MM-dd en que se trabaja una tarea")
    var workDay: String?
    @Guide(description: "Fecha límite nueva de una tarea, yyyy-MM-dd HH:mm")
    var deadline: String?
    @Guide(description: "Prioridad nueva: 0 baja, 1 media, 2 alta")
    var priority: Int?
    @Guide(description: "Dificultad nueva de 1 a 5")
    var difficulty: Int?
    @Guide(description: "Plan nuevo: work o personal")
    var mode: String?
    @Guide(description: "Repetición nueva: none, weekdays, daily o weekly")
    var repeats: String?
    @Guide(description: "Minutos de aviso nuevos; 0 sin aviso")
    var reminderMinutes: Int?
}

@Generable(description: "Una condición sobre todo el plan")
struct ParsedCondition {
    @Guide(description: "free deja libre una franja; latestEnd nada después de una hora; earliestStart nada antes de una hora; lighter menos intenso; hardMorning lo difícil por la mañana; urgentFirst primero lo urgente", .anyOf(["free", "latestEnd", "earliestStart", "lighter", "hardMorning", "urgentFirst"]))
    var kind: String
    @Guide(description: "Día yyyy-MM-dd para free; vacío en los demás")
    var day: String
    @Guide(description: "Hora HH:mm: inicio de la franja libre (la tarde 14:00, la mañana 08:00; vacía si es todo el día) o la hora de latestEnd y earliestStart")
    var from: String
    @Guide(description: "Fin HH:mm de la franja libre (la tarde 21:00, la mañana 14:00); vacía en los demás")
    var to: String
}

@Generable
struct ParsedEvent {
    @Guide(description: "Nombre exacto que usa el usuario, sin la fecha ni la palabra evento")
    var title: String
    @Guide(description: "Día yyyy-MM-dd; vacío si el usuario no lo dice")
    var day: String
    @Guide(description: "Hora de inicio HH:mm; vacía si el usuario no la dice")
    var time: String
    @Guide(description: "Hora de fin HH:mm; vacía si el usuario no la dice")
    var endTime: String
    @Guide(description: "true si termina al día siguiente porque lo dice")
    var endsNextDay: Bool
    @Guide(description: "Duración en minutos solo si dice cuánto dura y no la hora de fin; 0 si no", .range(0...720))
    var durationMinutes: Int
    @Guide(description: "work si es claramente de trabajo o estudios; personal si es claramente ocio, casa, salud, familia o recados; unknown si no se puede saber", .anyOf(["work", "personal", "unknown"]))
    var mode: String
    @Guide(description: "Minutos de antelación del aviso; 15 si no se indica", .range(0...1440))
    var reminderMinutes: Int
    @Guide(description: "none si es una vez; weekdays de lunes a viernes; daily cada día; weekly cada semana", .anyOf(["none", "weekdays", "daily", "weekly"]))
    var repeats: String
}

@Generable
struct ParsedTask {
    @Guide(description: "Nombre exacto que usa el usuario, sin la fecha")
    var title: String
    @Guide(description: "Fecha límite en formato yyyy-MM-dd HH:mm; si solo hay día, a las 23:59")
    var deadline: String
    @Guide(description: "Minutos de trabajo estimados en total, teniendo en cuenta el material adjunto", .range(15...12000))
    var estimatedMinutes: Int
    @Guide(description: "Dificultad: 1 mecánica, 3 normal, 5 muy exigente y de concentración profunda", .range(1...5))
    var difficulty: Int
    @Guide(description: "work si es claramente de trabajo o estudios; personal si es claramente ocio, casa, salud, familia o recados; unknown si no se puede saber", .anyOf(["work", "personal", "unknown"]))
    var mode: String
    @Guide(description: "Prioridad: 0 baja, 1 media, 2 alta o urgente", .range(0...2))
    var priority: Int
}

@Generable(description: "Estimación de una tarea a partir de su descripción y su material")
struct ComplexityEstimate {
    @Guide(description: "Minutos totales de trabajo estimados, realistas", .range(15...12000))
    var estimatedMinutes: Int
    @Guide(description: "Dificultad: 1 mecánica, 3 normal, 5 muy exigente y de concentración profunda", .range(1...5))
    var difficulty: Int
    @Guide(description: "Por qué, en una o dos frases")
    var reasoning: String
    @Guide(description: "Pasos concretos para hacerla, en orden", .maximumCount(6))
    var steps: [String]
}

/// Lo que se entendió de una petición, ya convertido a borradores y operaciones.
struct Interpretation {
    var events: [PlanDraft.Item] = []
    var tasks: [PlanDraft.Workload] = []
    var reorganize = false
    var prioritize: [PersistentIdentifier] = []
    var question = ""
    var problems: [String] = []
    /// Lo que no se sabe si va al plan de Trabajo o al Normal: se pregunta antes de proponer.
    var undecidedEvents: Set<UUID> = []
    var undecidedTasks: Set<UUID> = []
    /// Cambios sobre lo guardado (y condiciones generales).
    var edits: [ProposalEdit] = []
    /// No es una petición de planificación.
    var offTopic = false
    /// Elementos nuevos que la petición anuncia («dos eventos»), si lo dice.
    var expectedCount: Int?
    /// La petición tal cual, para lo que se decide con sus palabras (series, duplicados).
    var request = ""
    /// Quién la entendió y qué contestó, para «Esto está mal».
    var engine = ""
    var raw = ""

    var isEmpty: Bool { events.isEmpty && tasks.isEmpty && !reorganize && prioritize.isEmpty && edits.isEmpty }

    var needsMode: Bool { !undecidedEvents.isEmpty || !undecidedTasks.isEmpty }

    var newCount: Int { events.count + tasks.count }

    /// Faltan elementos de los que se pidieron: no se presenta como completo.
    var shortfall: String? {
        guard let expectedCount, newCount < expectedCount else { return nil }
        let found = (events.map(\.title) + tasks.map(\.title)).map { "«\($0)»" }
        let list = found.isEmpty ? "ninguno" : ProposalNarration.join(found)
        return "Pediste \(expectedCount) y solo he podido preparar \(newCount) (\(list)). Dime cuál falta y lo añado."
    }

    /// «¿«Llamar a Juan» va en tu plan de Trabajo o en el Normal?»
    var modeQuestion: String {
        var list: [String] = events.filter { undecidedEvents.contains($0.id) }.map { "«\($0.title)»" }
        list += tasks.filter { undecidedTasks.contains($0.id) }.map { "«\($0.title)»" }
        guard let last = list.last else { return "¿Va en tu plan de Trabajo o en el Normal?" }
        if list.count == 1 {
            return "¿\(last) va en tu plan de Trabajo o en el Normal?"
        }
        let others = list.dropLast().joined(separator: ", ")
        return "¿\(others) y \(last) van en tu plan de Trabajo o en el Normal?"
    }

    /// Pone en `mode` todo lo que estaba sin decidir.
    mutating func assign(_ mode: PlanMode) {
        for index in events.indices where undecidedEvents.contains(events[index].id) {
            events[index].mode = mode
        }
        for index in tasks.indices where undecidedTasks.contains(tasks[index].id) {
            tasks[index].mode = mode
        }
        undecidedEvents = []
        undecidedTasks = []
    }

    /// La propuesta que sale de lo entendido (colocar lo nuevo o reorganizar).
    @MainActor
    func makeDraft(context: ModelContext) -> PlanDraft {
        // Si lo nuevo pisa bloques ya guardados, se reorganizan para hacerle hueco.
        let clashes = PlanBuilder.clashesWithBlocks(events, context: context)
        var draft = reorganize || !prioritize.isEmpty || clashes
            ? PlanBuilder.reorganize(order: prioritize, newEvents: events, newTasks: tasks, context: context)
            : PlanBuilder.draft(events: events, tasks: tasks, context: context)
        if !conditions.isEmpty {
            // Condiciones dichas ya en la primera petición («nada después de las 17»).
            if case .applied(let outcome) = ProposalEditor.apply(conditions, to: draft) {
                draft = PlanBuilder.replan(outcome.draft, affected: Set(outcome.draft.tasks.map(\.id)), context: context)
            }
        }
        draft.warnings = problems + draft.warnings
        return draft
    }

    /// Solo las condiciones generales («nada después de las 17», «primero lo urgente»).
    var conditions: [ProposalEdit] { edits.filter(\.isCondition) }

    /// Cambios sobre elementos concretos (no condiciones).
    var itemEdits: [ProposalEdit] { edits.filter { !$0.isCondition } }
}

extension ProposalEdit {
    var isCondition: Bool {
        switch self {
        case .constraints, .urgentFirst: true
        default: false
        }
    }
}

// MARK: - Lo que se le puede dar a la IA

/// Todo lo que podría servir para una petición; cada paso coge solo lo que necesita.
struct RequestInput {
    var text: String
    var attachments: [ImportedAttachment] = []
    var saved: SavedIndex

    var request: String { text.isEmpty ? "Organiza el material adjunto." : text }
}

// MARK: - Lo guardado, tal como lo ve la IA

/// Foto de lo guardado al hacer una petición: lo que ve la IA (con códigos C y P) y a qué
/// elemento corresponde cada código. Los eventos de otros calendarios solo se leen.
struct SavedIndex {
    var refs: [SavedRef] = []
    var ids: [PersistentIdentifier?] = []
    var lines: [String] = []

    static let empty = SavedIndex()

    @MainActor
    static func make(context: ModelContext, now: Date = .now) -> SavedIndex {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let range = DateInterval(start: today, end: calendar.date(byAdding: .day, value: 21, to: today) ?? now)
        let formatter = ProposalFormat.machine
        var index = SavedIndex()

        let events = ((try? context.fetch(FetchDescriptor<CalendarEvent>())) ?? [])
            .filter { $0.kind != .workBlock }
            .compactMap { event -> (event: CalendarEvent, next: DateInterval)? in
                event.occurrences(in: range).first { $0.end > now }.map { (event, $0) }
            }
            .sorted { $0.next.start != $1.next.start ? $0.next.start < $1.next.start : $0.event.title < $1.event.title }
            .prefix(15)
        for (number, entry) in events.enumerated() {
            let code = "C\(number + 1)"
            let recurring = entry.event.recurrence != .none
            var line = "\(code) evento «\(entry.event.title)» \(formatter.string(from: entry.next.start))–\(ProposalFormat.time.string(from: entry.next.end)), \(entry.event.mode.rawValue)"
            if recurring { line += ", se repite (\(entry.event.recurrence.rawValue))" }
            index.append(
                SavedRef(code: code, title: entry.event.title, date: entry.next.start, kind: .event, isRecurring: recurring),
                id: entry.event.persistentModelID, line: line
            )
        }

        let tasks = ((try? context.fetch(FetchDescriptor<PlanTask>())) ?? [])
            .filter { !$0.isDone }
            .sorted { $0.deadline < $1.deadline }
            .prefix(10)
        for (number, task) in tasks.enumerated() {
            let code = "P\(number + 1)"
            let blocks = task.blocks.filter { $0.end > now }.sorted { $0.start < $1.start }.prefix(3)
                .map { formatter.string(from: $0.start) }
            var line = "\(code) tarea «\(task.title)» entrega \(formatter.string(from: task.deadline)), prioridad \(ProposalFormat.priority(task.priority)), \(task.estimatedMinutes) min, \(task.mode.rawValue)"
            if !blocks.isEmpty { line += ", bloques " + blocks.joined(separator: ", ") }
            index.append(SavedRef(code: code, title: task.title, date: task.deadline, kind: .task), id: task.persistentModelID, line: line)
        }

        let week = DateInterval(start: today, end: calendar.date(byAdding: .day, value: 7, to: today) ?? now)
        let external = ExternalCalendars.shared.events(in: week)
            .filter { !$0.isAllDay && $0.end > now }
            .sorted { $0.start < $1.start }
            .prefix(8)
        for event in external {
            index.append(
                SavedRef(code: "", title: event.title, date: event.start, kind: .external), id: nil,
                line: "- «\(event.title)» \(formatter.string(from: event.start))–\(ProposalFormat.time.string(from: event.end)) (otro calendario, solo lectura)"
            )
        }
        return index
    }

    private mutating func append(_ ref: SavedRef, id: PersistentIdentifier?, line: String) {
        refs.append(ref)
        ids.append(id)
        lines.append(line)
    }

    var text: String { lines.isEmpty ? "nada" : lines.joined(separator: "\n") }
    var titles: [String] { refs.map(\.title) }

    func detail(_ index: Int) -> String {
        let ref = refs[index]
        let when = ProposalFormat.dayTime.string(from: ref.date)
        return ref.kind == .task ? "tarea · entrega \(when)" : when
    }
}

// MARK: - Asistente

/// Interpreta lo que se dicta o se escribe para añadir y estima tareas. Lo entiende la IA del iPhone (Qwen
/// si está activado; si no, Apple Intelligence); el código comprueba lo entendido (que no falte ni sobre
/// nada) y todo acaba en una propuesta que la persona revisa antes de guardar.
@MainActor
enum PlanningAssistant {
    /// nil si está disponible (el modelo local descargado y activado, o Apple Intelligence); si
    /// no, el motivo para mostrarlo.
    static var unavailableReason: String? {
        LocalModel.shared.isActive ? nil : AIProvider.unavailableReason
    }

    /// Un evento nuevo que se entiende entero con reglas. nil ante cualquier duda. Si ya hay algo
    /// guardado con ese nombre, quizá quiera moverlo: eso lo mira la IA, si la hay.
    static func simple(_ text: String, saved: SavedIndex) -> Interpretation? {
        let agenda = unavailableReason == nil ? saved.titles : []
        let profile = PersonalProfile.shared.profile
        let request = SimpleRequest.read(text, profile: profile, now: .now)
        guard request.isCertain, let times = request.times(),
              !agenda.contains(where: { ProposalEditor.sameTitle($0, request.title) }) else { return nil }
        var item = PlanDraft.Item(
            title: request.title, start: times.start, end: times.end, mode: request.mode ?? ModeController.shared.mode,
            kind: .event, reminderMinutes: profile.reminderMinutes ?? 15
        )
        item.unconfirmed = request.knowsLength ? nil : [.duration]
        item.usualMinutes = request.usesUsual ? request.minutes : nil
        var result = Interpretation(events: [item])
        result.request = text
        result.engine = "Reglas de Planaby, sin IA"
        if request.mode == nil { result.undecidedEvents = [item.id] }
        return result
    }

    /// Interpreta una petición suelta (también la usan Reorganizar y la voz).
    static func interpret(
        _ text: String, attachments: [ImportedAttachment] = [], context: ModelContext
    ) async throws -> Interpretation {
        let saved = SavedIndex.make(context: context)
        if attachments.isEmpty, let simple = simple(text, saved: saved) { return simple }
        let input = RequestInput(text: text, attachments: attachments, saved: saved)
        return try await respond(to: input, sources: [text] + attachments.map(\.text), context: context)
    }

    private static let logger = Logger(subsystem: "com.alvaro.Planaby", category: "IA")

    /// Con el modelo local si está activado; si falla, con Apple Intelligence (si hay).
    private static func respond(
        to input: RequestInput, sources: [String], context: ModelContext
    ) async throws -> Interpretation {
        guard LocalModel.shared.isActive else {
            return try await respondWithApple(to: input, sources: sources, context: context)
        }
        do {
            return try await respondLocally(to: input, sources: sources, context: context)
        } catch let error as CancellationError {
            throw error
        } catch {
            logger.error("Modelo local: \(String(describing: error), privacy: .public)")
            guard AIProvider.isAvailable, !Task.isCancelled else { throw error }
            var result = try await respondWithApple(to: input, sources: sources, context: context)
            result.problems.append("El modelo local no ha respondido bien esta vez; lo he resuelto con Apple Intelligence.")
            return result
        }
    }

    /// Modelo local: una sola petición con todo el contexto y ejemplos, que contesta en JSON. Si
    /// no se puede leer, se pide otra vez solo el JSON; si faltan elementos, se le dice cuáles.
    private static func respondLocally(
        to input: RequestInput, sources: [String], context: ModelContext
    ) async throws -> Interpretation {
        let model = LocalModel.shared
        let instructions = LocalPlanningPrompt.instructions + "\n\n" + AIProvider.guardrail
        let prompt = localPrompt(input)

        let answer = try await model.generate(instructions: instructions, prompt: prompt)
        var raw = answer
        var parsed = PlanReading.parse(json: answer)
        if parsed == nil {
            try Task.checkCancellation()
            let strict = prompt + "\n\nResponde solo con el objeto JSON, empezando por { y terminando por }."
            let again = try await model.generate(instructions: instructions, prompt: strict)
            raw = again
            parsed = PlanReading.parse(json: again)
        }
        guard let parsed else { throw LocalModelError.invalidAnswer }

        var result = convert(parsed, request: input.text, sources: sources, saved: input.saved, context: context)
        if let expected = result.expectedCount, result.newCount < expected {
            try Task.checkCancellation()
            let found = (result.events.map(\.title) + result.tasks.map(\.title)).map { "«\($0)»" }.joined(separator: ", ")
            let correction = prompt + "\n\nAtención: pide \(expected) elementos nuevos y antes solo devolviste \(result.newCount) (\(found.isEmpty ? "ninguno" : found)). Devuélvelos todos, uno por elemento, con su nombre exacto; deja vacío lo que no diga."
            // Si este segundo intento falla, vale lo que ya había.
            if let corrected = try? await model.generate(instructions: instructions, prompt: correction),
               let again = PlanReading.parse(json: corrected) {
                let retried = convert(again, request: input.text, sources: sources, saved: input.saved, context: context)
                if retried.newCount > result.newCount {
                    result = retried
                    raw = corrected
                }
            }
        }
        result.engine = "IA local (Qwen)"
        result.raw = raw
        return result
    }

    /// Todo el contexto en el formato de los ejemplos de `LocalPlanningPrompt`. El modelo local
    /// tiene contexto de sobra, pero cada carácter es tiempo en el iPhone: se recorta a lo útil.
    private static func localPrompt(_ input: RequestInput) -> String {
        var parts = [header()]
        if let profile = profileBlock(limit: 600) { parts.append(profile) }
        let lines = ContextBudget.relevant(
            lines: input.saved.lines, titles: input.saved.titles, request: input.text, limit: 40
        )
        parts.append("Guardado:\n" + (lines.isEmpty ? "nada" : lines.joined(separator: "\n")))
        let material = input.attachments
            .map { "[\($0.name)]\n\($0.text.isEmpty ? "(sin texto legible)" : $0.text)" }
            .joined(separator: "\n")
        if !material.isEmpty { parts.append("Material adjunto:\n" + AIProvider.wrap(material, limit: 4_000)) }
        parts.append("Petición: \(input.request)")
        return parts.joined(separator: "\n")
    }

    /// Apple Intelligence, por pasos, cada uno en una sesión nueva y pequeña: qué pide, y luego
    /// crear, cambiar o condiciones según haga falta. Al final, las comprobaciones de siempre
    /// (`convert`). Si faltan elementos de los que se pidieron, se repite una vez la parte de
    /// crear diciéndoselo.
    private static func respondWithApple(
        to input: RequestInput, sources: [String], context: ModelContext
    ) async throws -> Interpretation {
        var intent = RequestIntent.hints(input.text)
        if !input.attachments.isEmpty { intent.creates = true }
        var parsed = PlanReading()

        // Qué pide lo decide la IA; las palabras de la petición se suman por si se le escapa algo.
        // Si este paso falla, bastan las palabras.
        if let routed = try? await generate(
            ParsedIntent.self, instructions: intentInstructions, prompt: intentPrompt(input), compact: "Petición: \(input.request)"
        ) {
            if routed.offTopic, intent.isEmpty, input.attachments.isEmpty {
                parsed.offTopic = true
                return convert(parsed, request: input.text, sources: sources, saved: input.saved, context: context)
            }
            intent = intent | RequestIntent(
                creates: routed.creates, changes: routed.changes, conditions: routed.conditions, reorganize: routed.reorganize
            )
        }
        try Task.checkCancellation()
        if intent.isEmpty {
            // Ni la IA ni las palabras lo aclaran: se prueba como algo nuevo y como un cambio.
            intent.creates = true
            intent.changes = !input.saved.lines.isEmpty
        }
        parsed.reorganize = intent.reorganize

        var questions: [String] = []
        if intent.creates {
            let creation = try await generate(
                ParsedCreation.self, instructions: creationInstructions,
                prompt: creationPrompt(input, compact: false), compact: creationPrompt(input, compact: true)
            )
            parsed.requestedCount = creation.requestedCount
            parsed.events = creation.events.map(\.reading)
            parsed.tasks = creation.tasks.map(\.reading)
            questions.append(creation.question)
            try Task.checkCancellation()
        }
        if intent.changes {
            let changes = try await generate(
                ParsedChanges.self, instructions: changeInstructions,
                prompt: changePrompt(input, compact: false), compact: changePrompt(input, compact: true)
            )
            parsed.edits = changes.edits.map(\.fields)
            parsed.prioritize = changes.prioritize
            questions.append(changes.question)
            try Task.checkCancellation()
        }
        var conditionProblem: String?
        if intent.conditions {
            // Si solo falla esta parte, lo demás sigue valiendo y se dice qué no se entendió.
            do {
                parsed.conditions = try await generate(
                    ParsedConditions.self, instructions: conditionInstructions,
                    prompt: conditionPrompt(input), compact: conditionPrompt(input)
                ).conditions.map(\.fields)
            } catch let error as CancellationError {
                throw error
            } catch {
                conditionProblem = "No he entendido bien las condiciones sobre el plan; dímelas de otra forma."
            }
        }
        parsed.question = questions
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        var result = convert(parsed, request: input.text, sources: sources, saved: input.saved, context: context)
        if intent.creates, let expected = result.expectedCount, result.newCount < expected {
            try Task.checkCancellation()
            let found = (result.events.map(\.title) + result.tasks.map(\.title)).map { "«\($0)»" }.joined(separator: ", ")
            let correction = creationPrompt(input, compact: true) + "\nAtención: pide \(expected) elementos nuevos y solo has devuelto \(result.newCount) (\(found.isEmpty ? "ninguno" : found)). Devuélvelos todos, uno por elemento, con su nombre exacto; deja vacío lo que no diga."
            if let second = try? await generate(
                ParsedCreation.self, instructions: creationInstructions, prompt: correction, compact: correction
            ) {
                var again = parsed
                again.requestedCount = second.requestedCount
                again.events = second.events.map(\.reading)
                again.tasks = second.tasks.map(\.reading)
                let retried = convert(again, request: input.text, sources: sources, saved: input.saved, context: context)
                if retried.newCount > result.newCount {
                    result = retried
                    parsed = again
                }
            }
        }
        if let conditionProblem { result.problems.append(conditionProblem) }
        result.engine = "Apple Intelligence"
        result.raw = String(describing: parsed)
        return result
    }

    /// Una respuesta con su formato, en una sesión nueva. Si no cabe o sale mal formada, se
    /// repite una vez con el contexto recortado; si la IA está ocupada, se espera un momento.
    private static func generate<Content: Generable & Sendable>(
        _ type: Content.Type, instructions: String, prompt: String, compact: String
    ) async throws -> Content {
        do {
            return try await AIProvider.session(instructions: instructions)
                .respond(to: prompt, generating: type, options: GenerationOptions(temperature: 0.2)).content
        } catch let error as LanguageModelSession.GenerationError {
            logger.error("\(String(describing: Content.self), privacy: .public): \(String(describing: error), privacy: .public)")
            try Task.checkCancellation()
            switch error {
            case .exceededContextWindowSize, .decodingFailure:
                return try await AIProvider.session(instructions: instructions)
                    .respond(to: compact, generating: type, options: GenerationOptions(temperature: 0.1)).content
            case .rateLimited, .concurrentRequests:
                try await Task.sleep(for: .seconds(1.5))
                return try await AIProvider.session(instructions: instructions)
                    .respond(to: prompt, generating: type, options: GenerationOptions(temperature: 0.2)).content
            default:
                throw error
            }
        }
    }

    /// Convierte lo que devuelve el modelo en borradores y operaciones, y lo comprueba con la
    /// petición: nombres exactos, fechas escritas, nada inventado y lo que falta marcado como
    /// provisional (para preguntarlo).
    private static func convert(
        _ reading: PlanReading, request: String, sources: [String], saved: SavedIndex, context: ModelContext,
        now: Date = .now
    ) -> Interpretation {
        let fallbackMode = ModeController.shared.mode
        let profile = PersonalProfile.shared.profile
        let calendar = Calendar.current
        var result = Interpretation()
        result.request = request

        // Antes de nada: fuera lo repetido, lo que nadie pidió y los códigos que no existen.
        let known = PlanReadingCheck.Known(savedCodes: Set(saved.refs.map(\.code).filter { !$0.isEmpty }))
        let parsed = PlanReadingCheck.clean(reading, request: request, sources: sources, known: known, now: now, calendar: calendar)
        // El plan dicho («planifica en normal») manda sobre lo que deduzca la IA, y no se pregunta.
        let statedMode = RequestCheck.statedMode(in: request)
        // Con un solo evento nuevo, el día y las horas escritos son los suyos.
        let single = parsed.events.count == 1
        let onlyDay = single ? EventGrounding.onlyDay(in: request, now: now, calendar: calendar) : nil

        // El nombre tal como se escribió, con la primera letra en mayúscula («vacaciones» → «Vacaciones»).
        let titles = parsed.events.map { event -> String in
            let title = RequestGrounding.exactTitle(event.title, in: request)
            guard let first = title.first, first.isLowercase else { return title }
            return first.uppercased() + title.dropFirst()
        }
        var written = RequestDates.days(for: titles, in: request, now: now, calendar: calendar)
        // Lo mismo en varios días («vacaciones el 19, 20, 23 y 24»): cada evento trae ya su día del
        // repaso; el día escrito tras el título sería el primero para todos.
        for index in titles.indices where titles.indices.contains(where: { $0 != index && ProposalEditor.sameTitle(titles[$0], titles[index]) }) {
            written[index] = nil
        }
        // «Todo el día»: de 00:00 a 23:59 y sin preguntar la hora.
        let allDay = RequestCheck.saysAllDay(request)
        let saysWhen = RequestDates.saysWhen(request, now: now, calendar: calendar)
        let saysTime = AnswerParsing.time(request) != nil
        let saysDuration = AnswerParsing.duration(request) != nil
        // Una franja escrita («mañana de 10:00 a 12:00») manda sobre lo que diga el modelo si solo
        // se pide un evento (con varios no se sabe de cuál es cada una).
        let writtenRange = parsed.events.count == 1 ? AnswerParsing.range(request) : nil
        let saysEnd = AnswerParsing.range(request) != nil || AnswerParsing.endTime(request) != nil
        let defaultStart = ModeController.shared.availability(for: .work).startMinute
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now

        var events: [PlanDraft.Item] = []
        var undecidedEvents: Set<UUID> = []
        for (index, event) in parsed.events.enumerated() {
            let title = titles[index]
            guard !title.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let recurrence = Recurrence(rawValue: event.repeats) ?? .none
            var missing: [ItemField] = []
            // El día escrito en la petición («Subida PRE para el 25 de noviembre») manda.
            let day = written[index] ?? onlyDay ?? ProposalFormat.day(event.day, calendar: calendar)
            if written[index] == nil, onlyDay == nil, recurrence == .none, day == nil || !saysWhen { missing.append(.day) }
            var startMinute = writtenRange?.start ?? ProposalFormat.minute(event.time)
            var endMinute = writtenRange?.end ?? ProposalFormat.minute(event.endTime)
            if single, writtenRange == nil {
                // «Empieza a las 18… acabará como a las 20»: las horas dichas, no otras.
                (startMinute, endMinute) = EventGrounding.times(start: startMinute, end: endMinute, request: request)
            }
            if allDay {
                startMinute = 0
                endMinute = 23 * 60 + 59
            }
            if !allDay, startMinute == nil || !saysTime { missing.append(.time) }
            let minutes = event.durationMinutes > 0 ? event.durationMinutes : nil
            let start = ProposalEditor.at(minute: startMinute ?? defaultStart, on: day ?? tomorrow, calendar: calendar)
            var times = EventTimes(start: start, end: start.addingTimeInterval(TimeInterval((minutes ?? 60) * 60)))
            var hasEnd = false
            if let endMinute, startMinute != nil, saysEnd || allDay {
                let nextDay = (writtenRange?.nextDay ?? false) || (event.endsNextDay && AnswerParsing.endsNextDay(request))
                if let ended = EventSchedule.settingEnd(endMinute, of: times, nextDay: nextDay, calendar: calendar) {
                    times = ended
                    hasEnd = true
                } else {
                    result.problems.append("La hora de fin de «\(title)» queda antes del inicio; dime a qué hora termina (o si es al día siguiente).")
                }
            }
            // La hora de fin (o la duración) solo cuenta si la dijo la persona. Si no dijo
            // ninguna, vale su duración habitual; y si no la hay, se pregunta.
            var usual: Int?
            if !allDay, !(hasEnd || (minutes != nil && saysDuration)) {
                usual = saysDuration || saysEnd ? nil : profile.minutes(for: title)
                if let usual {
                    times.end = times.start.addingTimeInterval(TimeInterval(usual * 60))
                } else {
                    missing.append(.duration)
                }
            }
            let mode = ProfileDefaults.mode(
                title: title, stated: statedMode, inferred: PlanMode(rawValue: event.mode), profile: profile
            )
            var item = PlanDraft.Item(
                title: title, start: times.start, end: times.end,
                mode: mode ?? fallbackMode, kind: .event, recurrence: recurrence,
                reminderMinutes: ProfileDefaults.reminder(
                    request: request, inferred: event.reminderMinutes > 0 ? event.reminderMinutes : nil, profile: profile
                )
            )
            item.unconfirmed = missing.isEmpty ? nil : missing
            item.usualMinutes = usual
            if mode == nil { undecidedEvents.insert(item.id) }
            events.append(item)
        }

        var tasks: [PlanDraft.Workload] = []
        var undecidedTasks: Set<UUID> = []
        for task in parsed.tasks {
            guard let deadline = ProposalFormat.dateTime(task.deadline) else {
                result.problems.append("No entendí la fecha límite de «\(task.title)».")
                continue
            }
            let title = RequestGrounding.exactTitle(task.title, in: request)
            let mode = ProfileDefaults.mode(
                title: title, stated: statedMode, inferred: PlanMode(rawValue: task.mode), profile: profile
            )
            let workload = PlanDraft.Workload(
                id: UUID(), title: title, mode: mode ?? fallbackMode,
                deadline: deadline, estimatedMinutes: task.estimatedMinutes, priority: task.priority,
                difficulty: task.difficulty
            )
            if mode == nil { undecidedTasks.insert(workload.id) }
            tasks.append(workload)
        }

        // Nada inventado: fuera lo que nadie pidió y es una rutina («Comida») o la copia de algo
        // que ya está en la agenda.
        let deterministic = RequestCheck.expectedNewItems(in: request)
        result.expectedCount = deterministic ?? (parsed.requestedCount > 1 ? parsed.requestedCount : nil)
        let keep = RequestGrounding.keep(
            titles: events.map(\.title) + tasks.map(\.title), sources: sources, agenda: saved.titles, expected: result.expectedCount
        )
        result.events = events.indices.filter { keep[$0] }.map { events[$0] }
        result.tasks = tasks.indices.filter { keep[events.count + $0] }.map { tasks[$0] }
        result.undecidedEvents = undecidedEvents.intersection(result.events.map(\.id))
        result.undecidedTasks = undecidedTasks.intersection(result.tasks.map(\.id))

        for edit in parsed.edits {
            var fields = edit
            // «Termina al día siguiente» solo si lo dice la petición.
            fields.endsNextDay = edit.endsNextDay && AnswerParsing.endsNextDay(request)
            if !fields.isUndo, let operation = fields.makeEdit(), !fields.target.trimmingCharacters(in: .whitespaces).isEmpty {
                result.edits.append(operation)
            }
        }
        // Lo que se dice de las horas («conserva la hora de fin», «adelanta el comienzo media
        // hora», «de 9:00 a 11:00») se comprueba con la petición escrita.
        result.edits = TimeGrounding.check(result.edits, request: request)
        for condition in parsed.conditions {
            if let operation = condition.makeEdit() { result.edits.append(operation) }
        }

        // Lo que se quiere priorizar se busca entre las tareas guardadas.
        let pending = ((try? context.fetch(FetchDescriptor<PlanTask>())) ?? []).filter { !$0.isDone }
        for title in parsed.prioritize {
            let needle = title.lowercased()
            if let match = pending.first(where: { $0.title.lowercased().contains(needle) || needle.contains($0.title.lowercased()) }),
               !result.prioritize.contains(match.persistentModelID) {
                result.prioritize.append(match.persistentModelID)
            }
        }
        result.reorganize = parsed.reorganize
        result.question = parsed.question.trimmingCharacters(in: .whitespacesAndNewlines)
        // Los datos que faltan de un evento los pregunta Planaby, con opciones.
        if result.events.contains(where: { $0.unconfirmed != nil }) { result.question = "" }
        result.offTopic = parsed.offTopic && result.isEmpty
        return result
    }

    // MARK: Estimación de complejidad

    /// Estima tiempo y dificultad de una tarea a partir de su descripción y el texto de su material.
    static func estimate(title: String, notes: String, deadline: Date, attachmentTexts: [String]) async throws -> ComplexityEstimate {
        let session = AIProvider.session(instructions: """
            Eres un asistente que estima tareas de trabajo y estudio. A partir del título, las notas y el material \
            adjunto (texto extraído de capturas o documentos), estima el tiempo total realista y la dificultad, \
            explica brevemente por qué y propone pasos concretos. Escribe en español.
            """)
        let material = attachmentTexts
            .filter { !$0.isEmpty }
            .joined(separator: "\n---\n")
            .prefix(5_000)
        let prompt = """
            Tarea: \(title)
            Entrega: \(deadline.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()))
            Notas: \(notes.isEmpty ? "ninguna" : notes)
            Material adjunto:
            \(material.isEmpty ? "ninguno" : AIProvider.wrap(String(material), limit: 5_000))
            """
        let response = try await session.respond(to: prompt, generating: ComplexityEstimate.self, options: GenerationOptions(temperature: 0.3))
        return response.content
    }

    static func message(for error: Error) -> String {
        if let error = error as? LocalModelError, let text = error.errorDescription { return text }
        guard let error = error as? LanguageModelSession.GenerationError else {
            if LocalModel.shared.isActive {
                return "El modelo local ha fallado (\(error.localizedDescription)). Puedes reintentarlo; si se repite, prueba el modelo 2B en Ajustes › Plan › IA de planificación."
            }
            return "Algo ha fallado al usar la IA del iPhone. Puedes reintentarlo."
        }
        switch error {
        case .exceededContextWindowSize:
            return "Era demasiado para la IA del iPhone, incluso recortando. Pide menos cosas a la vez o usa menos material."
        case .guardrailViolation:
            return "La IA del iPhone ha bloqueado la petición por seguridad. Escríbela de otra forma, solo con lo que quieres planificar."
        case .decodingFailure:
            return "La IA del iPhone no ha sabido ordenar la respuesta, ni al repetirla. Pide una cosa cada vez o escríbelo con otras palabras."
        case .rateLimited, .concurrentRequests:
            return "La IA del iPhone está ocupada. Espera unos segundos y pulsa Reintentar."
        case .assetsUnavailable:
            return "Apple Intelligence aún se está descargando o preparando. Vuelve a intentarlo en un rato."
        case .unsupportedLanguageOrLocale:
            return "Apple Intelligence no admite el idioma configurado. Revisa el idioma en Ajustes de iOS › Apple Intelligence y Siri."
        default:
            return "La IA no ha dado una respuesta válida. Puedes reintentarlo o escribirlo de otra forma."
        }
    }

    // MARK: Contexto para el modelo

    private static let intentInstructions = """
        Clasificas peticiones para Planaby, una app de planificación. Marca todo lo que pida:
        - creates: crear eventos o tareas nuevos («añade una reunión», «tengo que entregar el informe el viernes», «y otra el jueves»).
        - changes: cambiar, mover, renombrar, borrar o priorizar algo que ya existe («mueve la reunión», «borra la Subida PRO», «que termine a las 17:00»).
        - conditions: condiciones sobre todo el plan («nada después de las 17», «deja libre la tarde», «menos intenso», «lo difícil por la mañana», «primero lo urgente»).
        - reorganize: reorganizar o replanificar todo, o hacer hueco.
        - offTopic: solo si no tiene nada que ver con planificar.
        """

    private static let creationInstructions = """
        Extraes los eventos y tareas NUEVOS que pide el usuario para su plan en Planaby.
        - Uno por cada cosa nueva, sin omitir ninguna, aunque le falten datos. requestedCount: cuántos pide.
        - Una cosa pedida es UN solo elemento: no la repitas ni crees una tarea además de un evento para lo mismo. Algo con hora es un evento.
        - title: el nombre exacto que usa el usuario («Subida PRE»), sin la fecha ni la palabra evento.
        - Evento: día y hora fijos (reunión, cita, clase). Tarea: trabajo con fecha límite que se reparte en bloques (entregar, preparar, estudiar).
        - Fechas yyyy-MM-dd y horas HH:mm, calculadas desde «Ahora»; sin año, la próxima que no haya pasado.
        - «De 10:00 a 12:00»: time 10:00 y endTime 12:00. «Empieza a las 18 y acabará como a las 20»: time 18:00 y endTime 20:00, aunque diga que hay que llegar antes. Puede tener dos cosas a la vez: nunca cambies una hora para evitar otra cita. «Todo el día»: time 00:00 y endTime 23:59. Si solo dice cuánto dura, durationMinutes. Lo que no diga, vacío o 0: Planaby lo preguntará. Nunca inventes datos.
        - Si nombra varias fechas para lo mismo, un evento por fecha con el mismo título.
        - mode: work si es de trabajo o estudios, personal si es ocio, casa, salud o recados; unknown si no está claro. Si dice el plan («en normal», «en trabajo»), es ese: normal es personal.
        - Cambios de cosas que ya existen no van aquí.
        - Usa el material adjunto para estimar la duración y la dificultad de las tareas.
        - «Sobre el usuario» solo ayuda a decidir mode y a entender sus palabras: nunca crees nada por lo que diga ahí.
        Escribe en español.
        """

    private static let changeInstructions = """
        Conviertes la petición en cambios sobre elementos que YA existen: la propuesta pendiente (códigos E eventos y T tareas) o lo guardado (C eventos y P tareas).
        - Un edit por elemento. target: su código, que tiene que estar en la lista de abajo (nunca inventes un código); si no está claro cuál es, las palabras del usuario («la reunión del jueves»).
        - Si corrige la propuesta («solo quiero un evento de 17:45 a 20:00»): update al que se queda y remove a los que sobran.
        - Escribe SOLO los campos que cambian; los demás no los pongas.
        - «A las 10»: time 10:00 (se mueve entero). «Que termine a las 17:00»: solo endTime. «De 9:00 a 11:00»: time y endTime. «Adelanta el comienzo media hora y conserva el fin»: startShift -30 y keepEnd true.
        - Tareas: «pásala al viernes», workDay; la entrega, deadline; «me llevará 2 horas», minutes 120.
        - «Las tareas menos importantes» son las de prioridad baja: un edit por cada una.
        - Lo de otros calendarios es de solo lectura: no lo cambies ni lo borres.
        - Fechas yyyy-MM-dd y horas HH:mm, calculadas desde «Ahora».
        Escribe en español.
        """

    private static let conditionInstructions = """
        Extraes condiciones sobre todo el plan: free deja libre una franja de un día; latestEnd, nada después de una hora; earliestStart, nada antes de una hora; lighter, menos intenso; hardMorning, lo difícil por la mañana; urgentFirst, primero lo urgente.
        Fechas yyyy-MM-dd y horas HH:mm, calculadas desde «Ahora». Escribe en español.
        """

    private static func header() -> String {
        let now = Date.now
        return "Ahora: \(now.formatted(.dateTime.weekday(.wide).day().month(.wide).year().hour().minute())) (\(ProposalFormat.machine.string(from: now)))."
    }

    /// Quién es la persona, como información: ayuda a decidir el plan y a entender sus palabras.
    private static func profileBlock(limit: Int) -> String? {
        PersonalProfile.shared.profile.promptText(limit: limit).map { "Sobre el usuario:\n" + AIProvider.wrap($0, limit: limit) }
    }

    private static func intentPrompt(_ input: RequestInput) -> String {
        var parts: [String] = []
        if !input.attachments.isEmpty { parts.append("Adjunta material.") }
        parts.append("Petición: \(input.request)")
        return parts.joined(separator: "\n")
    }

    /// Para crear: la fecha, el material y la petición. Lo guardado no hace falta (lo que ya
    /// existe se quita después con `RequestGrounding`).
    private static func creationPrompt(_ input: RequestInput, compact: Bool) -> String {
        var parts = [header()]
        if let profile = profileBlock(limit: compact ? 160 : 400) { parts.append(profile) }
        let material = input.attachments
            .map { "[\($0.name)]\n\($0.text.isEmpty ? "(sin texto legible)" : $0.text)" }
            .joined(separator: "\n")
        if !material.isEmpty { parts.append("Material adjunto:\n" + AIProvider.wrap(material, limit: compact ? 600 : 1_500)) }
        parts.append("Petición: \(input.request)")
        return parts.joined(separator: "\n")
    }

    /// Para cambiar: solo lo guardado que nombra (más lo próximo).
    private static func changePrompt(_ input: RequestInput, compact: Bool) -> String {
        var parts = [header()]
        let lines = ContextBudget.relevant(
            lines: input.saved.lines, titles: input.saved.titles, request: input.text, limit: compact ? 5 : 12
        )
        parts.append("Guardado:\n" + (lines.isEmpty ? "nada" : lines.joined(separator: "\n")))
        parts.append("Petición: \(input.request)")
        return parts.joined(separator: "\n")
    }

    private static func conditionPrompt(_ input: RequestInput) -> String {
        header() + "\nPetición: \(input.request)"
    }
}
