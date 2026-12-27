import Foundation
import FoundationModels

@Generable(description: "Los días que se quieren mirar")
struct DaysArguments {
    @Guide(description: "Primer día, aaaa-mm-dd")
    var desde: String
    @Guide(description: "Último día, aaaa-mm-dd")
    var hasta: String
}

@Generable(description: "Un evento nuevo")
struct NewEventArguments {
    var titulo: String
    @Guide(description: "Día y hora de inicio, aaaa-mm-dd hh:mm")
    var inicio: String
    @Guide(description: "Día y hora de fin, aaaa-mm-dd hh:mm. Solo si se ha dicho")
    var fin: String?
    @Guide(description: "Nombre del espacio. Solo si se ha dicho")
    var espacio: String?
}

@Generable(description: "Un evento y su hora nueva")
struct MoveEventArguments {
    @Guide(description: "El identificador que da ver_agenda, como e3")
    var id: String
    @Guide(description: "Día y hora de inicio nuevos, aaaa-mm-dd hh:mm")
    var inicio: String
}

@Generable(description: "Algo que ya existe")
struct ReferenceArguments {
    @Guide(description: "El identificador que da ver_agenda, como e3 o t2")
    var id: String
}

@Generable(description: "Una tarea nueva")
struct NewTaskArguments {
    var titulo: String
    @Guide(description: "Para qué día es, aaaa-mm-dd")
    var vence: String
}

extension AssistantTool {
    /// Lo mismo, para los servicios con la clave de cada persona.
    static let secretary: [AssistantTool] = [
        .init(name: "ver_agenda", summary: "Los eventos entre dos días y las tareas pendientes",
              fields: ["desde": "Primer día, aaaa-mm-dd", "hasta": "Último día, aaaa-mm-dd"], required: ["desde", "hasta"]),
        .init(name: "crear_evento", summary: "Añade un evento al calendario",
              fields: ["titulo": "Título", "inicio": "Día y hora de inicio, aaaa-mm-dd hh:mm",
                       "fin": "Día y hora de fin, aaaa-mm-dd hh:mm. Solo si se ha dicho",
                       "espacio": "Nombre del espacio. Solo si se ha dicho"], required: ["titulo", "inicio"]),
        .init(name: "mover_evento", summary: "Cambia un evento de día o de hora",
              fields: ["id": "El identificador que da ver_agenda, como e3",
                       "inicio": "Día y hora de inicio nuevos, aaaa-mm-dd hh:mm"], required: ["id", "inicio"]),
        .init(name: "borrar_evento", summary: "Borra un evento",
              fields: ["id": "El identificador que da ver_agenda, como e3"], required: ["id"]),
        .init(name: "crear_tarea", summary: "Apunta una tarea con su fecha límite",
              fields: ["titulo": "Título", "vence": "Para qué día es, aaaa-mm-dd"], required: ["titulo", "vence"]),
        .init(name: "completar_tarea", summary: "Marca una tarea como hecha",
              fields: ["id": "El identificador que da ver_agenda, como t2"], required: ["id"]),
    ]

    /// Solo para esos servicios: la IA del iPhone se lía al encadenar buscar y apuntar.
    static let search = AssistantTool(
        name: "buscar_en_internet", summary: "Busca en internet algo que no está en la agenda y devuelve la respuesta",
        fields: ["pregunta": "La pregunta completa, sin datos personales ni nada de la agenda"], required: ["pregunta"]
    )
}

/// Lo que la IA de Apple puede pedir. Nada se hace aquí: se le pasa a `SecretaryChat`.
struct SecretaryTool<Arguments: Generable & Sendable>: Tool {
    let name: String
    let description: String
    let run: @MainActor @Sendable (Arguments) async -> String

    func call(arguments: Arguments) async throws -> String { await run(arguments) }
}
