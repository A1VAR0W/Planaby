import Foundation

/// Buscar en toda la web con Tavily y la clave de cada persona: noticias, precios, horarios y lo que
/// no está en Wikipedia. Solo se le envía la pregunta, nunca nada de la agenda.
enum WebSearch {
    /// La cuenta de su clave en el Llavero.
    static let account = "tavily"

    struct Found: Equatable, Sendable {
        /// Lo que contesta Tavily, a veces en inglés.
        let summary: String
        /// Los trozos de las páginas, para que los lea una IA sin herramientas.
        let material: String
        /// «marca.com, elpais.com».
        let sources: String
    }

    enum Failure: LocalizedError, Equatable {
        case badKey, spent, failed

        var errorDescription: String? {
            switch self {
            case .badKey: "La clave de Tavily no vale. Cámbiala en Ajustes › Tu asistente."
            case .spent: "Se han acabado las búsquedas de este mes."
            case .failed: "Tavily no responde. Prueba dentro de un rato."
            }
        }
    }

    static func request(_ question: String, key: String) throws -> URLRequest {
        var request = try authorized("/search", key: key)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // «basic» gasta una búsqueda; «advanced», dos.
        request.httpBody = try JSONEncoder().encode(JSONValue.object([
            "query": .string(String(question.prefix(400))), "search_depth": .string("basic"),
            "max_results": .number(5), "include_answer": .bool(true),
        ]))
        return request
    }

    static func usageRequest(key: String) throws -> URLRequest { try authorized("/usage", key: key) }

    private static func authorized(_ path: String, key: String) throws -> URLRequest {
        guard let url = URL(string: "https://api.tavily.com" + path) else { throw Failure.failed }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return request
    }

    /// nil si no ha encontrado nada.
    static func found(from data: Data, status: Int) throws -> Found? {
        let json = try json(data, status: status)
        let pages = json["results"]?.list ?? []
        let texts = pages.compactMap { page in
            page["content"]?.text.map { "\(page["title"]?.text ?? ""): \($0.prefix(500))" }
        }
        guard !texts.isEmpty else { return nil }
        let summary = json["answer"]?.text ?? ""
        let sites = pages.compactMap { $0["url"]?.text.flatMap(URL.init(string:))?.host() }
            .map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return Found(
            summary: summary, material: ([summary] + texts).filter { !$0.isEmpty }.joined(separator: "\n"),
            sources: sites.prefix(3).joined(separator: ", ")
        )
    }

    static func usage(from data: Data, status: Int) throws -> (used: Int, limit: Int) {
        let json = try json(data, status: status)
        guard let used = json["account"]?["plan_usage"]?.number ?? json["key"]?["usage"]?.number else { throw Failure.failed }
        return (Int(used), Int(json["account"]?["plan_limit"]?.number ?? json["key"]?["limit"]?.number ?? 1_000))
    }

    private static func json(_ data: Data, status: Int) throws -> JSONValue {
        switch status {
        case 200: break
        case 401, 403: throw Failure.badKey
        // Límite del plan y de pago por uso.
        case 432, 433: throw Failure.spent
        default: throw Failure.failed
        }
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: data) else { throw Failure.failed }
        return json
    }
}

/// Las búsquedas que quedan este mes. Tavily no avisa: avisa Planaby, una vez al quedar 100 y otra al acabarse.
struct SearchQuota: Codable, Equatable, Sendable {
    private(set) var used: Int
    private(set) var limit: Int
    private var month: String
    private var warned = 0

    init(used: Int, limit: Int, now: Date, calendar: Calendar = .current) {
        (self.used, self.limit) = (used, limit)
        month = Self.month(now, calendar)
    }

    var isSpent: Bool { used >= limit }

    /// El día 1 vuelven a estar todas.
    mutating func roll(to now: Date, calendar: Calendar = .current) {
        guard month != Self.month(now, calendar) else { return }
        self = SearchQuota(used: 0, limit: limit, now: now, calendar: calendar)
    }

    /// Lo que dice Tavily, sin repetir los avisos ya dados.
    mutating func update(used: Int, limit: Int) {
        (self.used, self.limit) = (used, limit)
        warned = min(warned, isSpent ? 2 : limit - used <= 100 ? 1 : 0)
    }

    mutating func spend() { used += 1 }
    mutating func exhaust() { used = max(used, limit) }

    mutating func notice() -> String? {
        let level = isSpent ? 2 : limit - used <= 100 ? 1 : 0
        guard level > warned else { return nil }
        warned = level
        return level == 2
            ? "Se han acabado las búsquedas de Tavily de este mes. Hasta el día 1 miro solo en Wikipedia."
            : "Te quedan \(limit - used) búsquedas de Tavily este mes."
    }

    private static func month(_ date: Date, _ calendar: Calendar) -> String {
        "\(calendar.component(.year, from: date))-\(calendar.component(.month, from: date))"
    }
}
