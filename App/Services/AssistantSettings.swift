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
        static let quota = "assistant.searches"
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

    /// Las búsquedas de Tavily de este mes. nil: sin clave.
    private(set) var quota: SearchQuota? {
        didSet { UserDefaults.standard.set(quota.flatMap { try? JSONEncoder().encode($0) }, forKey: Keys.quota) }
    }

    private init() {
        quota = UserDefaults.standard.data(forKey: Keys.quota).flatMap { try? JSONDecoder().decode(SearchQuota.self, from: $0) }
        connections = UserDefaults.standard.data(forKey: Keys.connections)
            .flatMap { try? JSONDecoder().decode([AssistantConnection].self, from: $0) } ?? []
    }

    /// Corto, para que quepa en la barra.
    var name: String {
        let clean = typedName.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return clean.isEmpty ? "Secretario" : String(clean.prefix(14))
    }

    /// Quien contesta, si no es Apple.
    var active: AssistantConnection? { connections.first { $0.id == chosenID } }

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

    // MARK: - Tavily

    var canSearch: Bool {
        quota?.roll(to: .now)
        return quota.map { !$0.isSpent } ?? false
    }

    /// Comprueba la clave y mira cuánto se ha gastado. `newKey` nil: con la que ya hay.
    func checkSearch(newKey: String? = nil) async throws {
        guard let key = newKey ?? KeychainStore.value(for: WebSearch.account) else {
            quota = nil
            return
        }
        let (data, status) = try await AssistantClient.send(WebSearch.usageRequest(key: key))
        let usage = try WebSearch.usage(from: data, status: status)
        if let newKey, !KeychainStore.set(newKey, for: WebSearch.account) { throw WebSearch.Failure.failed }
        if newKey != nil || quota == nil { quota = SearchQuota(used: usage.used, limit: usage.limit, now: .now) }
        quota?.roll(to: .now)
        quota?.update(used: usage.used, limit: usage.limit)
    }

    func removeSearch() {
        KeychainStore.set(nil, for: WebSearch.account)
        quota = nil
    }

    /// nil si no hay clave, si no quedan búsquedas o si no ha encontrado nada.
    func search(_ question: String) async throws -> WebSearch.Found? {
        guard canSearch, let key = KeychainStore.value(for: WebSearch.account) else { return nil }
        do {
            let (data, status) = try await AssistantClient.send(WebSearch.request(question, key: key))
            let found = try WebSearch.found(from: data, status: status)
            quota?.spend()
            return found
        } catch WebSearch.Failure.spent {
            quota?.exhaust()
            return nil
        }
    }

    /// Lo que hay que contar de las búsquedas que quedan, una sola vez.
    func searchNotice() -> String? { quota?.notice() }
}

/// Envía las peticiones de `AssistantService`. No guarda nada en disco.
enum AssistantClient {
    private static let session = URLSession(configuration: .ephemeral)

    static func send(_ request: URLRequest) async throws -> (data: Data, status: Int) {
        let (data, response) = try await session.data(for: request, delegate: NoRedirects())
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    static func isOffline(_ error: Error) -> Bool {
        [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff].contains((error as? URLError)?.code)
    }
}

/// Un servicio que manda a otra dirección se llevaría la clave.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}
