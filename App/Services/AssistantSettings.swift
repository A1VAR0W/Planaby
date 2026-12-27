import Foundation
import Observation

/// Cómo se llama el asistente, con qué voz habla y quién contesta. Las claves van aparte, en el Llavero.
@Observable
@MainActor
final class AssistantSettings {
    static let shared = AssistantSettings()

    private enum Keys {
        static let name = "assistant.name"
        static let voice = "assistant.voice"
        static let connections = "assistant.connections"
        static let chosen = "assistant.chosen"
        static let search = "assistant.search"
    }

    /// Lo escrito tal cual; vacío, «Secretario».
    var typedName = UserDefaults.standard.string(forKey: Keys.name) ?? "" {
        didSet { UserDefaults.standard.set(typedName, forKey: Keys.name) }
    }
    /// nil: la mejor voz en español que haya.
    var voiceID = UserDefaults.standard.string(forKey: Keys.voice) {
        didSet { UserDefaults.standard.set(voiceID, forKey: Keys.voice) }
    }
    private(set) var connections: [AssistantConnection] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(connections), forKey: Keys.connections) }
    }
    /// nil: la IA de Apple.
    var chosenID = UserDefaults.standard.string(forKey: Keys.chosen) {
        didSet { UserDefaults.standard.set(chosenID, forKey: Keys.chosen) }
    }

    /// Buscar en toda la web. Apagado, solo Wikipedia, Wikidata y el tiempo.
    var canSearch: Bool {
        didSet { UserDefaults.standard.set(canSearch, forKey: Keys.search) }
    }

    private init() {
        canSearch = UserDefaults.standard.object(forKey: Keys.search) as? Bool ?? true
        connections = UserDefaults.standard.data(forKey: Keys.connections)
            .flatMap { try? JSONDecoder().decode([AssistantConnection].self, from: $0) } ?? []
    }

    /// Corto, para que quepa en la barra.
    var name: String {
        let clean = typedName.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return clean.isEmpty ? "Secretario" : String(clean.prefix(14))
    }

    /// Quien contesta, si no es Apple.
    var active: AssistantConnection? {
        if chosenID == AssistantConnection.qwen.id { return LocalModel.shared.installed.contains(LocalModel.shared.choice) ? .qwen : nil }
        return connections.first { $0.id == chosenID }
    }

    /// Guarda la conexión y la elige. `key` nil: la que ya había. false si el Llavero no la ha guardado.
    func save(_ connection: AssistantConnection, key: String?) -> Bool {
        if let key, !KeychainStore.set(key, for: connection.id) { return false }
        if let index = connections.firstIndex(where: { $0.id == connection.id }) {
            connections[index] = connection
        } else {
            connections.append(connection)
        }
        chosenID = connection.id
        return true
    }

    func remove(_ connection: AssistantConnection) {
        KeychainStore.set(nil, for: connection.id)
        connections.removeAll { $0.id == connection.id }
        if chosenID == connection.id { chosenID = nil }
    }
}

/// Envía las peticiones de `AssistantService`. No guarda nada en disco.
enum AssistantClient {
    private static let session = URLSession(configuration: .ephemeral)

    static func send(_ request: URLRequest) async throws -> (data: Data, status: Int) {
        let (data, response) = try await session.data(for: request, delegate: NoRedirects())
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    /// Un servidor propio apagado, o con la VPN sin conectar, puede no contestar nada: se sabe en
    /// segundos y no al cabo de dos minutos.
    static func knock(_ service: AssistantService, key: String) async throws {
        var request = try service.modelsRequest(key: key)
        request.timeoutInterval = 6
        _ = try await send(request)
    }

    static func isOffline(_ error: Error) -> Bool {
        [.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff].contains((error as? URLError)?.code)
    }

    /// Hay internet, pero el servicio no aparece o se corta a medias: un servidor propio apagado o la VPN sin conectar.
    static func isUnreachable(_ error: Error) -> Bool {
        [.cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .secureConnectionFailed, .networkConnectionLost, .timedOut].contains((error as? URLError)?.code)
    }
}

/// Un servicio que manda a otra dirección se llevaría la clave.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}
