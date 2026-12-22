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

@Suite("Cambios que pide el modelo")
struct SecretaryActionTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return calendar
    }()
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 14))! }
    private func at(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }
    private func item(isEditable: Bool) -> CalendarItem {
        CalendarItem(
            id: "1", title: "Inglés", start: at(23, 9), end: at(23, 10), isAllDay: false, colorHex: "", spaceName: "Trabajo",
            calendarTitle: "Outlook", isRoutine: false, isEditable: isEditable, source: .legacy
        )
    }

    @Test func planabyTellsWhatItDid() {
        let create = SecretaryAction.createEvent(title: "Dentista", start: at(23, 17), end: at(23, 18), spaceID: nil)
        #expect(create.text(done: false, now: now, calendar: calendar) == "Añadir «Dentista», mañana, de 17:00 a 18:00")
        #expect(create.text(done: true, now: now, calendar: calendar) == "Añadido «Dentista», mañana, de 17:00 a 18:00")
        #expect(SecretaryAction.createTask(title: "Informe", deadline: at(22, 20)).text(done: true, now: now, calendar: calendar)
            == "Apuntada la tarea «Informe», para hoy")
    }

    @Test func deletingAsksAndOutlookIsRefused() {
        let create = SecretaryAction.createTask(title: "Informe", deadline: at(23, 20))
        #expect(SecretaryAction.decide([create], usedWeb: false, isSpoken: false) == .doIt)
        guard case .ask = SecretaryAction.decide([.deleteEvent(item(isEditable: true))], usedWeb: false, isSpoken: false),
              case .ask = SecretaryAction.decide([create, create], usedWeb: false, isSpoken: false),
              // Lo dictado se confirma siempre con un toque.
              case .ask = SecretaryAction.decide([create], usedWeb: false, isSpoken: true),
              case .refuse = SecretaryAction.decide([.deleteEvent(item(isEditable: false))], usedWeb: false, isSpoken: false) else {
            Issue.record("Borrar o varios cambios preguntan; Outlook no se toca")
            return
        }
    }

    /// Si el modelo dice que lo ha hecho sin pedirlo, no se enseña.
    @Test func falseClaimsAreCaught() {
        for text in ["He añadido el dentista mañana.", "Ya está guardado.", "Hecho.", "¡Listo! Lo tienes mañana.", "Añadido a tu agenda."] {
            #expect(SecretaryAction.claimsChange(text), "\(text)")
        }
        for text in ["Mañana tienes 3 cosas.", "¿A qué hora lo añado?", "He mirado tu agenda y estás libre.", "¿Qué día quieres?"] {
            #expect(!SecretaryAction.claimsChange(text), "\(text)")
        }
    }

    @Test func hoursAreNeverInvented() {
        func times(_ start: String?, _ end: String? = nil) -> [Date]? {
            SecretaryAction.times(start: start, end: end, calendar: calendar).map { [$0.start, $0.end] }
        }
        #expect(times("2026-12-23 17:00") == [at(23, 17), at(23, 18)])
        #expect(times("2026-12-23T17:00:00", "2026-12-23 19:00") == [at(23, 17), at(23, 19)])
        #expect(times("2026-12-23 17:00", "2026-12-23 17:05") == [at(23, 17), at(23, 17).addingTimeInterval(900)])
        #expect(times("2026-12-23") == nil)
        #expect(times("mañana a las cinco") == nil)
        #expect(times(nil) == nil)
        #expect(times("2026-12-23 17:00", "2026-12-23 16:00") == nil)
    }
}

@Suite("Internet sin clave")
struct WebLookupTests {
    private func json(_ text: String) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) }
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return calendar
    }()

    @Test func wikipediaIsReadInOrder() throws {
        let found = WebLookup.articles(try json(#"""
            {"query":{"pages":[{"title":"Santiago del Teide","index":3,"extract":"Municipio."},
            {"title":"Vacío","index":2,"extract":""},{"title":"Teide","index":1,"extract":"Mide 3715 metros."}]}}
            """#))
        #expect(found.map(\.title) == ["Teide", "Santiago del Teide"])
        #expect(WebLookup.articles(try json(#"{"batchcomplete":true}"#)).isEmpty)
        #expect(WebLookup.articlesURL("C++ y más")?.absoluteString.contains("gsrsearch=C%2B%2B%20y%20m%C3%A1s") == true)
    }

    /// «Toledo» daba el de Ohio y «París», un barrio de Madrid.
    @Test func theCityIsTheOneYouMean() throws {
        let toledo = try json(#"{"results":[{"name":"Toledo","admin1":"Castilla-La Mancha","latitude":39.8,"longitude":-4,"population":86526}]}"#)
        let ohio = try json(#"{"results":[{"name":"Toledo","admin1":"Ohio","latitude":41.6,"longitude":-83.5,"population":270871}]}"#)
        let park = try json(#"{"results":[{"name":"París Park","admin1":"Madrid","latitude":40.5,"longitude":-3.9}]}"#)
        let paris = try json(#"{"results":[{"name":"París","admin1":"Isla de Francia","latitude":48.8,"longitude":2.3,"population":2138551}]}"#)
        let nothing = try json("{}")
        #expect(WebLookup.place(home: toledo, world: ohio)?.region == "Castilla-La Mancha")
        #expect(WebLookup.place(home: park, world: paris)?.name == "París")
        #expect(WebLookup.place(home: nothing, world: paris)?.name == "París")
        #expect(WebLookup.place(home: park, world: nothing)?.name == "París Park")
        #expect(WebLookup.place(home: nothing, world: nothing) == nil)
    }

    @Test func theForecastIsWrittenFromTheData() throws {
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 14)))
        let madrid = WebLookup.Place(name: "Madrid", region: "Madrid", latitude: 40.42, longitude: -3.7)
        let one = try json(#"""
            {"daily":{"time":["2026-12-23"],"weather_code":[3],"temperature_2m_max":[11.9],"temperature_2m_min":[3.9],"precipitation_probability_max":[0]}}
            """#)
        #expect(WebLookup.weather(one, in: madrid, now: now, calendar: calendar)
            == "El tiempo en Madrid: mañana, nublado, de 4 a 12 °C y 0 % de lluvia.")
        let two = try json(#"""
            {"daily":{"time":["2026-12-22","2026-12-23"],"weather_code":[61,null],"temperature_2m_max":[11,12],"temperature_2m_min":[6,4],"precipitation_probability_max":[null,0]}}
            """#)
        #expect(WebLookup.weather(two, in: madrid, now: now, calendar: calendar) == "El tiempo en Madrid: hoy, con lluvia, de 6 a 11 °C.")
        #expect(WebLookup.weather(try json(#"{"error":true}"#), in: madrid, now: now, calendar: calendar) == nil)
        #expect(WebLookup.weatherURL(madrid, from: now, to: now, calendar: calendar)?.absoluteString.contains("start_date=2026-12-22") == true)
    }
}
