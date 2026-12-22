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

@Generable(description: "Algo que buscar en Wikipedia")
struct SearchArguments {
    @Guide(description: "El tema, en pocas palabras, como «Teide» o «Marie Curie»")
    var tema: String
}

@Generable(description: "Dónde y cuándo se quiere saber el tiempo")
struct WeatherArguments {
    @Guide(description: "La ciudad. Solo si se ha dicho")
    var ciudad: String?
    @Guide(description: "Primer día, aaaa-mm-dd")
    var desde: String
    @Guide(description: "Último día, aaaa-mm-dd")
    var hasta: String
}

/// Lo que la IA de Apple puede pedir. Nada se hace aquí: se le pasa a `SecretaryChat`.
struct SecretaryTool<Arguments: Generable & Sendable>: Tool {
    let name: String
    let description: String
    let run: @MainActor @Sendable (Arguments) async -> String

    func call(arguments: Arguments) async throws -> String { await run(arguments) }
}
