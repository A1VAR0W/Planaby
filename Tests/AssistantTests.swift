import Foundation
import Testing

private let tool = AssistantTool(
    name: "crear_evento", summary: "Crea un evento", fields: ["titulo": "El título", "inicio": "Fecha ISO"], required: ["titulo"]
)
private let openAI = AssistantService.openAI(base: "https://ejemplo.com/v1")

private func body(_ request: URLRequest) throws -> JSONValue {
    try JSONDecoder().decode(JSONValue.self, from: try #require(request.httpBody))
}

private func chat(_ service: AssistantService, tools: [AssistantTool] = [tool], searchesWeb: Bool = false) throws -> URLRequest {
    try service.chatRequest(
        model: "modelo", key: "CLAVE", instructions: "Eres un secretario.", turns: [service.userTurn("Hola")],
        tools: tools, searchesWeb: searchesWeb
    )
}

@Suite("Servicios de IA")
struct AssistantServiceTests {
    @Test func theKeyTravelsOnlyInTheHeader() throws {
        for service in [AssistantService.gemini, openAI] {
            for request in [try chat(service), try service.modelsRequest(key: "CLAVE")] {
                #expect(request.url?.absoluteString.contains("CLAVE") == false)
                #expect(request.httpBody.map { String(decoding: $0, as: UTF8.self).contains("CLAVE") } != true)
            }
        }
        #expect(try chat(.gemini).value(forHTTPHeaderField: "x-goog-api-key") == "CLAVE")
        #expect(try chat(openAI).value(forHTTPHeaderField: "Authorization") == "Bearer CLAVE")
    }

    @Test func theKeyIsNeverSentWithoutHTTPS() {
        for base in ["http://ejemplo.com/v1", "ejemplo.com/v1", "https://", ""] {
            #expect(throws: AssistantError.badAddress) { try chat(.openAI(base: base)) }
        }
    }

    @Test func geminiGetsItsTools() throws {
        let request = try chat(.gemini, searchesWeb: true)
        #expect(request.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/models/modelo:generateContent")
        let json = try body(request)
        #expect(json["tools"]?.list.first?["functionDeclarations"]?.list.first?["name"] == .string("crear_evento"))
        #expect(json["tools"]?.list.last?["googleSearch"] == .object([:]))
        #expect(json["toolConfig"]?["includeServerSideToolInvocations"] == .bool(true))
        // Sin buscar no se pide lo que solo tienen los modelos nuevos.
        #expect(try body(chat(.gemini))["toolConfig"] == nil)
        #expect(try body(chat(.gemini, tools: []))["tools"] == nil)
    }

    @Test func geminiAnswersWithActionsAndSources() throws {
        let data = Data("""
            {"candidates":[{"content":{"role":"model","parts":[
              {"text":"pensando","thought":true},
              {"text":" Hecho. "},
              {"functionCall":{"id":"a1","name":"crear_evento","args":{"titulo":"Dentista"}},"thoughtSignature":"XYZ"}]},
              "groundingMetadata":{"groundingChunks":[{"web":{"uri":"https://ejemplo.com/a","title":"Ejemplo"}}]}}]}
            """.utf8)
        let reply = try AssistantService.gemini.reply(from: data, status: 200)
        #expect(reply.text == "Hecho.")
        #expect(reply.calls == [.init(id: "a1", name: "crear_evento", arguments: ["titulo": .string("Dentista")])])
        #expect(reply.sources.map(\.title) == ["Ejemplo"])
        // El turno se devuelve entero: sin la firma, Gemini falla.
        #expect(reply.turn["parts"]?.list.last?["thoughtSignature"] == .string("XYZ"))
        let result = AssistantService.gemini.resultTurns([(call: reply.calls[0], result: "ok")])
        #expect(result.first?["parts"]?.list.first?["functionResponse"]?["id"] == .string("a1"))
    }

    @Test func openAIAnswersWithActions() throws {
        let data = Data(#"""
            {"choices":[{"message":{"role":"assistant","content":null,"tool_calls":[
              {"id":"c1","type":"function","function":{"name":"crear_evento","arguments":"{\"titulo\":\"Dentista\"}"}}]}}]}
            """#.utf8)
        let reply = try openAI.reply(from: data, status: 200)
        #expect(reply.text.isEmpty)
        #expect(reply.calls == [.init(id: "c1", name: "crear_evento", arguments: ["titulo": .string("Dentista")])])
        let result = openAI.resultTurns([(call: reply.calls[0], result: "ok")])
        #expect(result.first?["tool_call_id"] == .string("c1"))
        #expect(try body(chat(openAI))["messages"]?.list.first?["role"] == .string("system"))
    }

    @Test func onlyModelsThatTalkAreOffered() throws {
        let gemini = Data(#"""
            {"models":[{"name":"models/flash","supportedGenerationMethods":["generateContent"]},
                       {"name":"models/embed","supportedGenerationMethods":["embedContent"]}]}
            """#.utf8)
        #expect(try AssistantService.gemini.models(from: gemini, status: 200) == ["flash"])
        let other = Data(#"{"data":[{"id":"b"},{"id":"a"}]}"#.utf8)
        #expect(try openAI.models(from: other, status: 200) == ["a", "b"])
    }

    @Test func failuresAreExplained() {
        let badKey = Data(#"{"error":{"code":400,"message":"API key not valid. Please pass a valid API key."}}"#.utf8)
        #expect(throws: AssistantError.badKey) { try AssistantService.gemini.reply(from: badKey, status: 400) }
        #expect(throws: AssistantError.badKey) { try openAI.reply(from: Data(), status: 401) }
        #expect(throws: AssistantError.tooMany) { try openAI.reply(from: Data(), status: 429) }
        #expect(throws: AssistantError.empty) { try openAI.reply(from: Data("{}".utf8), status: 200) }
        #expect(throws: AssistantError.empty) { try openAI.reply(from: Data("<html>".utf8), status: 200) }
        #expect(throws: AssistantError.server("El servicio ha fallado (500).")) { try openAI.reply(from: Data(), status: 500) }
    }
}

@Suite("Qué hace el secretario sin preguntar")
struct ActionPolicyTests {
    @Test func onlySimpleThingsHappenAtOnce() {
        #expect(ActionPolicy.decide(.init()) == .doIt)
        for request in [ActionPolicy.Request(changes: 2), .init(usedWeb: true), .init(isHardToUndo: true)] {
            guard case .ask = ActionPolicy.decide(request) else {
                Issue.record("Tenía que preguntar: \(request)")
                continue
            }
        }
    }

    /// Outlook no se toca aunque se confirme.
    @Test func readOnlyCalendarsAreNeverTouched() {
        guard case .refuse = ActionPolicy.decide(.init(changes: 5, isEditable: false, usedWeb: true, isHardToUndo: true)) else {
            Issue.record("Tenía que negarse")
            return
        }
    }
}
