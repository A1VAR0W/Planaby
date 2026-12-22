import Foundation

/// JSON tal cual. La conversación se guarda en el formato de cada servicio: Gemini exige que se le
/// devuelvan sus turnos enteros, con partes que Planaby no entiende (`thoughtSignature`).
enum JSONValue: Codable, Equatable, Sendable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let box = try decoder.singleValueContainer()
        if box.decodeNil() {
            self = .null
        } else if let value = try? box.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? box.decode(Double.self) {
            self = .number(value)
        } else if let value = try? box.decode(String.self) {
            self = .string(value)
        } else if let value = try? box.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try box.decode([String: JSONValue].self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.singleValueContainer()
        switch self {
        case .null: try box.encodeNil()
        case .bool(let value): try box.encode(value)
        case .number(let value): try box.encode(value)
        case .string(let value): try box.encode(value)
        case .array(let value): try box.encode(value)
        case .object(let value): try box.encode(value)
        }
    }

    subscript(key: String) -> JSONValue? {
        if case .object(let fields) = self { fields[key] } else { nil }
    }

    var text: String? { if case .string(let value) = self { value } else { nil } }
    var number: Double? { if case .number(let value) = self { value } else { nil } }
    var list: [JSONValue] { if case .array(let value) = self { value } else { [] } }
}

/// Algo que el secretario puede pedir: su nombre, para qué sirve y sus datos (todos texto).
struct AssistantTool: Equatable, Sendable {
    var name: String
    var summary: String
    /// Nombre del dato → qué es.
    var fields: [String: String]
    var required: [String]

    fileprivate var schema: JSONValue {
        .object([
            "type": .string("object"),
            "properties": .object(fields.mapValues { .object(["type": .string("string"), "description": .string($0)]) }),
            "required": .array(required.map(JSONValue.string)),
        ])
    }

    fileprivate var declaration: JSONValue {
        .object(["name": .string(name), "description": .string(summary), "parameters": schema])
    }
}

/// Lo que contesta el modelo en un turno.
struct AssistantReply: Equatable, Sendable {
    struct Call: Equatable, Sendable {
        var id: String
        var name: String
        var arguments: [String: JSONValue]
    }

    struct Source: Equatable, Sendable {
        var title: String
        var url: URL
    }

    var text: String
    var calls: [Call]
    /// Las páginas en las que se ha apoyado. Si hay alguna, nada se guarda sin preguntar.
    var sources: [Source]
    /// El turno entero, para devolvérselo en la siguiente petición.
    var turn: JSONValue
}

enum AssistantError: LocalizedError, Equatable {
    case badAddress, badKey, tooMany, empty, server(String)

    var errorDescription: String? {
        switch self {
        case .badAddress: "La dirección tiene que empezar por https://"
        case .badKey: "La clave no vale o no tiene permiso para este modelo."
        case .tooMany: "Has llegado al límite de tu clave. Prueba en un rato o con otro modelo."
        case .empty: "El modelo no ha contestado nada. Vuelve a intentarlo."
        case .server(let message): message
        }
    }
}

/// Un servicio en internet con la clave de cada persona: Gemini o cualquiera que hable como OpenAI
/// (OpenAI, OpenRouter, un Ollama propio…). Aquí solo se escriben peticiones y se leen respuestas.
enum AssistantService: Equatable, Sendable {
    case gemini
    /// Hasta `/v1`, sin barra final.
    case openAI(base: String)

    // MARK: - Peticiones

    func modelsRequest(key: String) throws -> URLRequest {
        switch self {
        case .gemini: try request("/models?pageSize=1000", key: key)
        case .openAI: try request("/models", key: key)
        }
    }

    /// `turns`: la conversación en el formato del servicio (`userTurn`, `AssistantReply.turn`, `resultTurns`).
    func chatRequest(
        model: String, key: String, instructions: String, turns: [JSONValue], tools: [AssistantTool], searchesWeb: Bool
    ) throws -> URLRequest {
        var body: [String: JSONValue]
        var chat: URLRequest
        switch self {
        case .gemini:
            chat = try request("/models/\(model):generateContent", key: key)
            body = [
                "systemInstruction": .object(["parts": .array([.object(["text": .string(instructions)])])]),
                "contents": .array(turns),
            ]
            var offered: [JSONValue] = tools.isEmpty ? [] : [.object(["functionDeclarations": .array(tools.map(\.declaration))])]
            if searchesWeb { offered.append(.object(["googleSearch": .object([:])])) }
            if !offered.isEmpty { body["tools"] = .array(offered) }
            // Buscar y actuar en la misma petición: solo Gemini 3 y posteriores.
            if searchesWeb, !tools.isEmpty { body["toolConfig"] = .object(["includeServerSideToolInvocations": .bool(true)]) }
        case .openAI:
            chat = try request("/chat/completions", key: key)
            let system = JSONValue.object(["role": .string("system"), "content": .string(instructions)])
            body = ["model": .string(model), "messages": .array([system] + turns)]
            if !tools.isEmpty {
                body["tools"] = .array(tools.map { .object(["type": .string("function"), "function": $0.declaration]) })
            }
        }
        chat.httpMethod = "POST"
        chat.setValue("application/json", forHTTPHeaderField: "Content-Type")
        chat.httpBody = try JSONEncoder().encode(JSONValue.object(body))
        return chat
    }

    func userTurn(_ text: String) -> JSONValue {
        switch self {
        case .gemini: .object(["role": .string("user"), "parts": .array([.object(["text": .string(text)])])])
        case .openAI: .object(["role": .string("user"), "content": .string(text)])
        }
    }

    /// Lo que ha pasado con cada cosa que pidió, en el mismo orden.
    func resultTurns(_ results: [(call: AssistantReply.Call, result: String)]) -> [JSONValue] {
        switch self {
        case .gemini:
            let parts = results.map { entry -> JSONValue in
                var response: [String: JSONValue] = [
                    "name": .string(entry.call.name), "response": .object(["result": .string(entry.result)]),
                ]
                if !entry.call.id.isEmpty { response["id"] = .string(entry.call.id) }
                return .object(["functionResponse": .object(response)])
            }
            return [.object(["role": .string("user"), "parts": .array(parts)])]
        case .openAI:
            return results.map {
                .object(["role": .string("tool"), "tool_call_id": .string($0.call.id), "content": .string($0.result)])
            }
        }
    }

    /// La clave va siempre en la cabecera, nunca en la dirección, y solo por https.
    private func request(_ path: String, key: String) throws -> URLRequest {
        let root = switch self {
        case .gemini: "https://generativelanguage.googleapis.com/v1beta"
        case .openAI(let base): base
        }
        guard let url = URL(string: root + path), url.scheme?.lowercased() == "https", url.host()?.isEmpty == false else {
            throw AssistantError.badAddress
        }
        var request = URLRequest(url: url, timeoutInterval: 60)
        switch self {
        case .gemini: request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        case .openAI: request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    // MARK: - Respuestas

    /// Los modelos que permite la clave (en Gemini, solo los que conversan).
    func models(from data: Data, status: Int) throws -> [String] {
        let json = try Self.json(data, status: status)
        switch self {
        case .gemini:
            return (json["models"]?.list ?? []).compactMap { model in
                let methods = (model["supportedGenerationMethods"]?.list ?? []).compactMap(\.text)
                guard methods.contains("generateContent"), let name = model["name"]?.text else { return nil }
                return name.hasPrefix("models/") ? String(name.dropFirst("models/".count)) : name
            }
        case .openAI:
            return (json["data"]?.list ?? []).compactMap { $0["id"]?.text }.sorted()
        }
    }

    func reply(from data: Data, status: Int) throws -> AssistantReply {
        let json = try Self.json(data, status: status)
        let reply: AssistantReply? = switch self {
        case .gemini: Self.geminiReply(json)
        case .openAI: Self.openAIReply(json)
        }
        guard let reply, !reply.text.isEmpty || !reply.calls.isEmpty else { throw AssistantError.empty }
        return reply
    }

    private static func geminiReply(_ json: JSONValue) -> AssistantReply? {
        guard let candidate = json["candidates"]?.list.first, let content = candidate["content"] else { return nil }
        let parts = content["parts"]?.list ?? []
        // Lo que piensa por dentro (`thought`) no se enseña.
        let text = parts.filter { $0["thought"] != .bool(true) }.compactMap { $0["text"]?.text }.joined()
        let calls = parts.compactMap { part -> AssistantReply.Call? in
            guard let call = part["functionCall"], let name = call["name"]?.text else { return nil }
            return .init(id: call["id"]?.text ?? "", name: name, arguments: fields(call["args"]))
        }
        let sources = (candidate["groundingMetadata"]?["groundingChunks"]?.list ?? []).compactMap { chunk -> AssistantReply.Source? in
            guard let web = chunk["web"], let url = web["uri"]?.text.flatMap(URL.init(string:)) else { return nil }
            return .init(title: web["title"]?.text ?? url.host() ?? "Página", url: url)
        }
        return AssistantReply(text: trim(text), calls: calls, sources: sources, turn: content)
    }

    private static func openAIReply(_ json: JSONValue) -> AssistantReply? {
        guard let message = json["choices"]?.list.first?["message"] else { return nil }
        let calls = (message["tool_calls"]?.list ?? []).compactMap { call -> AssistantReply.Call? in
            guard let function = call["function"], let name = function["name"]?.text else { return nil }
            // Los datos llegan como un texto que lleva JSON dentro.
            let arguments = function["arguments"]?.text.flatMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0.utf8)) }
            return .init(id: call["id"]?.text ?? "", name: name, arguments: fields(arguments))
        }
        return AssistantReply(text: trim(message["content"]?.text ?? ""), calls: calls, sources: [], turn: message)
    }

    private static func json(_ data: Data, status: Int) throws -> JSONValue {
        let json = try? JSONDecoder().decode(JSONValue.self, from: data)
        switch status {
        case 200..<300:
            guard let json else { throw AssistantError.empty }
            return json
        case 401, 403: throw AssistantError.badKey
        case 429: throw AssistantError.tooMany
        default:
            let message = json?["error"]?["message"]?.text ?? "El servicio ha fallado (\(status))."
            // Gemini contesta 400, no 401, a una clave mal escrita.
            throw message.localizedCaseInsensitiveContains("api key") ? AssistantError.badKey : AssistantError.server(message)
        }
    }

    private static func fields(_ value: JSONValue?) -> [String: JSONValue] {
        if case .object(let fields) = value { fields } else { [:] }
    }

    private static func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}
