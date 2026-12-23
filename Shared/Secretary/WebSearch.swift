import Foundation

/// Buscar en toda la web con Parallel, que no pide cuenta, clave ni tarjeta: noticias, precios, horarios y lo
/// que no está en Wikipedia. Solo se le envía la pregunta, nunca nada de la agenda.
enum WebSearch {
    struct Found: Equatable, Sendable {
        /// Los trozos de las páginas que tienen que ver con la pregunta, para que los lea una IA sin herramientas.
        let material: String
        /// «marca.com, elpais.com».
        let sources: String
    }

    static func request(_ question: String, region: String? = Locale.current.region?.identifier) throws -> URLRequest {
        guard let url = URL(string: "https://search.parallel.ai/mcp") else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        let question = String(question.prefix(400))
        // Sin el país, «noticias de hoy» trae las de México.
        let country = region.flatMap { $0.contains(where: \.isNumber) ? nil : Locale(identifier: "es").localizedString(forRegionCode: $0) }
        request.httpBody = try JSONEncoder().encode(JSONValue.object([
            "jsonrpc": .string("2.0"), "id": .number(1), "method": .string("tools/call"),
            "params": .object(["name": .string("web_search"), "arguments": .object([
                "objective": .string(question + " (páginas en español" + (country.map { " de \($0))" } ?? ")")),
                "search_queries": .array([.string([WebQuestion.searchTerms(question), country].compactMap(\.self).joined(separator: " "))]),
            ])]),
        ]))
        return request
    }

    /// nil si no ha encontrado nada o no ha podido buscar.
    static func found(from data: Data, about question: String) -> Found? {
        // Llega suelto o como evento, tras «data:».
        let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
        let body = lines.last { $0.hasPrefix("data:") }.map { Data($0.dropFirst(5).utf8) } ?? data
        guard let reply = json(body)?["result"], reply["isError"] != .bool(true),
              let text = reply["content"]?.list.first?["text"]?.text,
              let pages = json(Data(text.utf8))?["results"]?.list else { return nil }
        let terms = WebQuestion.searchTerms(question)
        var texts: [String] = []
        var sites: [String] = []
        for page in pages where texts.count < 5 {
            let whole = plain((page["excerpts"]?.list ?? []).compactMap(\.text).joined(separator: "\n"))
            guard !whole.isEmpty else { continue }
            let useful = WebLookup.passages(whole, about: terms, limit: 420)
            let date = page["publish_date"]?.text.map { " (\($0))" } ?? ""
            texts.append("\(page["title"]?.text ?? "")\(date): \(useful.isEmpty ? String(whole.prefix(420)) : useful)")
            if var site = page["url"]?.text.flatMap(URL.init(string:))?.host() {
                if site.hasPrefix("www.") { site.removeFirst(4) }
                if !sites.contains(site) { sites.append(site) }
            }
        }
        return texts.isEmpty ? nil : Found(material: texts.joined(separator: "\n"), sources: sites.prefix(3).joined(separator: ", "))
    }

    private static func json(_ data: Data) -> JSONValue? { try? JSONDecoder().decode(JSONValue.self, from: data) }

    /// Sin enlaces, imágenes ni marcas de Markdown, que gastan sitio y no dicen nada.
    private static func plain(_ text: String) -> String {
        [(#"!?\[([^\]]*)\]\([^)]*\)"#, "$1"), (#"<[^>]+>|https?://\S+"#, ""), (#"[*#|\\`_]+"#, ""), (#"[ \t]+"#, " "), (#"\s*\n\s*"#, "\n")]
            .reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1, options: .regularExpression) }
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
