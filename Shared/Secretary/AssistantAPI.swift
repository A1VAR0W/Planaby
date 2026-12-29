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
    case badAddress, noKey(String), badKey, tooMany, empty, server(String)

    var errorDescription: String? {
        switch self {
        case .badAddress: "La dirección tiene que empezar por https://"
        case .noKey(let name): "Falta la clave de \(name). Ponla en Ajustes › Tu asistente."
        case .badKey: "La clave no vale o no tiene permiso para este modelo."
        case .tooMany: "El servicio ha llegado a su límite. Prueba en un rato o con otro modelo."
        case .empty: "El modelo no ha contestado nada. Vuelve a intentarlo."
        case .server(let message): message
        }
    }
}

/// Un servicio conectado. La clave no va aquí: está en el Llavero, con `id` como cuenta.
struct AssistantConnection: Codable, Equatable, Identifiable, Sendable {
    static let geminiID = "gemini"
    /// Qwen, en el iPhone: ni clave ni dirección.
    static let qwen = AssistantConnection(id: "qwen", name: "Qwen", model: "qwen")

    var id = geminiID
    var name = "Gemini"
    /// nil en Gemini; en los demás, hasta `/v1`.
    var base: String?
    var model = ""
    /// Busca él mismo en internet: Gemini con Google; los demás, si saben (`web_search_options`).
    var searchesWeb = false
    /// Recibe de entrada la agenda de dos semanas, las tareas y el horario. nil en las conexiones de antes.
    var sharesContext: Bool?

    var service: AssistantService { id == Self.qwen.id ? .onDevice : base.map(AssistantService.openAI) ?? .gemini }

    /// `local`: la IA del iPhone que contesta en su lugar.
    func notice(isOutOfTokens: Bool, local: String) -> String {
        // El puente del servidor se presenta con el modelo «codex»: los tokens son del plan de ChatGPT.
        let what = isOutOfTokens ? "\(model == "codex" ? "ChatGPT" : name) se encuentra sin tokens" : "\(name) no responde"
        return "\(what). Contesta la IA local configurada: \(local)."
    }

    /// La dirección que se pega suele traer una barra al final o la ruta entera.
    static func tidy(_ address: String) -> String {
        address.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"(/chat/completions|/models)?/*$"#, with: "", options: .regularExpression)
    }
}

/// Un servicio en internet con la clave de cada persona: Gemini o cualquiera que hable como OpenAI
/// (OpenAI, OpenRouter, un Ollama propio…). Aquí solo se escriben peticiones y se leen respuestas.
enum AssistantService: Equatable, Sendable {
    case gemini
    /// Hasta `/v1`, sin barra final.
    case openAI(base: String)
    /// Un modelo en el iPhone: no hay petición. Se le escribe un texto (`localPrompt`) y contesta otro (`localReply`).
    case onDevice

    // MARK: - Peticiones

    func modelsRequest(key: String) throws -> URLRequest {
        switch self {
        case .gemini: try request("/models?pageSize=1000", key: key)
        case .openAI: try request("/models", key: key)
        case .onDevice: throw AssistantError.badAddress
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
            // Buscar o actuar, nunca a la vez: quien hace cambios no lee nada de internet.
            if !tools.isEmpty {
                body["tools"] = .array([.object(["functionDeclarations": .array(tools.map(\.declaration))])])
            } else if searchesWeb {
                body["tools"] = .array([.object(["googleSearch": .object([:])])])
            }
        case .openAI:
            chat = try request("/chat/completions", key: key)
            let system = JSONValue.object(["role": .string("system"), "content": .string(instructions)])
            body = ["model": .string(model), "messages": .array([system] + turns)]
            if !tools.isEmpty {
                body["tools"] = .array(tools.map { .object(["type": .string("function"), "function": $0.declaration]) })
            } else if searchesWeb {
                body["web_search_options"] = .object([:])
            }
        case .onDevice: throw AssistantError.badAddress
        }
        chat.httpMethod = "POST"
        chat.setValue("application/json", forHTTPHeaderField: "Content-Type")
        chat.httpBody = try JSONEncoder().encode(JSONValue.object(body))
        return chat
    }

    func userTurn(_ text: String) -> JSONValue {
        switch self {
        case .gemini: .object(["role": .string("user"), "parts": .array([.object(["text": .string(text)])])])
        case .openAI, .onDevice: .object(["role": .string("user"), "content": .string(text)])
        }
    }

    func modelTurn(_ text: String) -> JSONValue {
        switch self {
        case .gemini: .object(["role": .string("model"), "parts": .array([.object(["text": .string(text)])])])
        case .openAI, .onDevice: .object(["role": .string("assistant"), "content": .string(text)])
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
        case .openAI, .onDevice:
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
        case .onDevice: ""
        }
        guard let url = URL(string: root + path), url.scheme?.lowercased() == "https", url.host()?.isEmpty == false else {
            throw AssistantError.badAddress
        }
        // Un servicio propio que busca y piensa antes de contestar pasa del minuto.
        var request = URLRequest(url: url, timeoutInterval: self == .gemini ? 60 : 120)
        switch self {
        case .gemini: request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        case .openAI: request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        case .onDevice: break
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
                guard methods.contains("generateContent"), let full = model["name"]?.text else { return nil }
                let name = full.hasPrefix("models/") ? String(full.dropFirst("models/".count)) : full
                // La lista no dice cuáles son de imagen o de voz: solo se sabe por el nombre.
                return name.hasPrefix("gemini") && !Self.otherUses.contains { name.contains($0) } ? name : nil
            }
        case .openAI:
            return (json["data"]?.list ?? []).compactMap { $0["id"]?.text }.sorted()
        case .onDevice: return []
        }
    }

    private static let otherUses = [
        "image", "tts", "live", "audio", "transcribe", "embedding", "robotics", "omni", "computer-use", "deep-research",
    ]

    /// El que se marca de entrada: el Flash al día, que es rápido y suele ser gratis. En los demás servicios
    /// no se elige por la persona, que puede costarle dinero.
    func suggested(from models: [String]) -> String? {
        guard self == .gemini else { return models.count == 1 ? models[0] : nil }
        return models.first { $0 == "gemini-flash-latest" } ?? models.first { $0.contains("flash") && !$0.contains("lite") } ?? models.first
    }

    func reply(from data: Data, status: Int) throws -> AssistantReply {
        let json = try Self.json(data, status: status)
        let reply: AssistantReply? = switch self {
        case .gemini: Self.geminiReply(json)
        case .openAI: Self.openAIReply(json)
        case .onDevice: nil
        }
        guard let reply, !reply.text.isEmpty || !reply.calls.isEmpty else { throw AssistantError.empty }
        return reply
    }

    // MARK: - En el iPhone

    static func localPrompt(instructions: String, turns: [JSONValue], tools: [AssistantTool]) throws -> (instructions: String, prompt: String) {
        func json(_ value: JSONValue) throws -> String { String(decoding: try JSONEncoder().encode(value), as: UTF8.self) }
        guard !tools.isEmpty else { return (instructions, try json(.array(turns)) + "\nContesta a lo último, solo con el texto.") }
        let rules = """
            \(instructions)
            Contestas siempre con un solo objeto JSON: {"texto": "lo que dices", "llamadas": [{"nombre": "herramienta", "argumentos": {}}]}.
            Para usar una herramienta, ponla en «llamadas» y deja «texto» vacío. Si no hace falta, «llamadas» va vacía.
            Herramientas: \(try json(.array(tools.map(\.declaration))))
            """
        return (rules, try json(.array(turns)) + "\nContesta a lo último, solo con el objeto JSON.")
    }

    /// Un modelo pequeño a veces contesta sin el JSON: entonces vale como texto y no hace nada.
    static func localReply(from answer: String, tools: [AssistantTool]) throws -> AssistantReply {
        let turn = JSONValue.object(["role": .string("assistant"), "content": .string(answer)])
        var text = trim(answer), calls: [AssistantReply.Call] = []
        if !tools.isEmpty, let first = answer.firstIndex(of: "{"), let last = answer.lastIndex(of: "}"), first < last {
            guard let json = try? JSONDecoder().decode(JSONValue.self, from: Data(answer[first...last].utf8)) else { throw AssistantError.empty }
            text = trim(json["texto"]?.text ?? "")
            // Con algo escrito alrededor puede ser un ejemplo, no una petición: no se hace nada.
            let isAlone = ["", "```", "```json"].contains(trim(String(answer[..<first])))
                && ["", "```"].contains(trim(String(answer[answer.index(after: last)...])))
            calls = !isAlone ? [] : (json["llamadas"]?.list ?? []).enumerated().compactMap { index, call in
                guard let name = call["nombre"]?.text, tools.contains(where: { $0.name == name }) else { return nil }
                return .init(id: "c\(index)", name: name, arguments: fields(call["argumentos"]))
            }
        }
        guard !text.isEmpty || !calls.isEmpty else { throw AssistantError.empty }
        return AssistantReply(text: text, calls: calls, sources: [], turn: turn)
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
        let sources = (message["annotations"]?.list ?? []).compactMap { note -> AssistantReply.Source? in
            guard let page = note["url_citation"], let url = page["url"]?.text.flatMap(URL.init(string:)) else { return nil }
            return .init(title: page["title"]?.text ?? url.host() ?? "Página", url: url)
        }
        return AssistantReply(text: trim(message["content"]?.text ?? ""), calls: calls, sources: sources, turn: message)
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
