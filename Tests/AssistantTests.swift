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

@Suite("Buscar con Tavily")
struct WebSearchTests {
    @Test func onlyTheQuestionIsSent() throws {
        let request = try WebSearch.request("¿Quién ganó ayer?", key: "CLAVE")
        #expect(request.url?.absoluteString == "https://api.tavily.com/search")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer CLAVE")
        let json = try body(request)
        #expect(json["query"] == .string("¿Quién ganó ayer?"))
        // «advanced» gastaría dos.
        #expect(json["search_depth"] == .string("basic"))
        #expect(String(decoding: try #require(request.httpBody), as: UTF8.self).contains("CLAVE") == false)
    }

    @Test func pagesBecomeMaterialAndSources() throws {
        let data = Data(#"""
            {"answer":"Ganó España.","results":[
              {"title":"Final","url":"https://www.marca.com/a","content":"España ganó 1-0."},
              {"title":"Otra","url":"https://marca.com/b","content":"Gol de Iniesta."},
              {"title":"Más","url":"https://elpais.com/c","content":"En Sudáfrica."}]}
            """#.utf8)
        let found = try #require(try WebSearch.found(from: data, status: 200))
        #expect(found.sources == "marca.com, elpais.com")
        #expect(found.material == "Ganó España.\nFinal: España ganó 1-0.\nOtra: Gol de Iniesta.\nMás: En Sudáfrica.")
        #expect(try WebSearch.found(from: Data(#"{"answer":null,"results":[]}"#.utf8), status: 200) == nil)
        #expect(throws: WebSearch.Failure.badKey) { try WebSearch.found(from: Data(), status: 401) }
        #expect(throws: WebSearch.Failure.spent) { try WebSearch.found(from: Data(), status: 432) }
        for status in [403, 429, 500] {
            #expect(throws: WebSearch.Failure.failed) { try WebSearch.found(from: Data(), status: status) }
        }
    }

    @Test func usageIsRead() throws {
        let data = Data(#"{"key":{"usage":3,"limit":null},"account":{"current_plan":"Researcher","plan_usage":340,"plan_limit":1000}}"#.utf8)
        let usage = try WebSearch.usage(from: data, status: 200)
        #expect(usage.used == 340 && usage.limit == 1_000)
    }

    @Test func warnsOnceAtOneHundredAndOnceAtTheEnd() throws {
        let calendar = Calendar(identifier: .gregorian)
        let december = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 23)))
        let january = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1)))
        var quota = SearchQuota(used: 898, limit: 1_000, now: december, calendar: calendar)
        quota.spend()
        #expect(quota.notice() == nil)
        quota.spend()
        #expect(quota.notice() == "Te quedan 100 búsquedas de Tavily este mes.")
        quota.spend()
        #expect(quota.notice() == nil)
        quota.update(used: 950, limit: 1_000)
        #expect(quota.notice() == nil)
        quota.exhaust()
        #expect(quota.isSpent)
        #expect(quota.notice()?.contains("día 1") == true)
        #expect(quota.notice() == nil)
        quota.roll(to: december, calendar: calendar)
        #expect(quota.isSpent)
        quota.roll(to: january, calendar: calendar)
        #expect(quota.used == 0 && !quota.isSpent)
    }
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
        let request = try chat(.gemini)
        #expect(request.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/models/modelo:generateContent")
        let json = try body(request)
        #expect(json["tools"]?.list.first?["functionDeclarations"]?.list.first?["name"] == .string("crear_evento"))
        #expect(try body(chat(.gemini, tools: []))["tools"] == nil)
        #expect(try body(chat(.gemini, tools: [], searchesWeb: true))["tools"] == .array([.object(["googleSearch": .object([:])])]))
        // Quien puede hacer cambios no lee nada de internet.
        #expect(try body(chat(.gemini, searchesWeb: true)) == json)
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
            {"models":[{"name":"models/gemini-9-flash","supportedGenerationMethods":["generateContent"]},
                       {"name":"models/gemini-9-flash-image","supportedGenerationMethods":["generateContent"]},
                       {"name":"models/gemini-embed","supportedGenerationMethods":["embedContent"]}]}
            """#.utf8)
        #expect(try AssistantService.gemini.models(from: gemini, status: 200) == ["gemini-9-flash"])
        let other = Data(#"{"data":[{"id":"b"},{"id":"a"}]}"#.utf8)
        #expect(try openAI.models(from: other, status: 200) == ["a", "b"])
    }

    @Test func aModelIsSuggestedOnlyWhenItIsSafe() {
        #expect(AssistantService.gemini.suggested(from: ["gemini-9-pro", "gemini-9-flash-lite", "gemini-9-flash"]) == "gemini-9-flash")
        #expect(AssistantService.gemini.suggested(from: ["gemini-9-flash", "gemini-flash-latest"]) == "gemini-flash-latest")
        #expect(openAI.suggested(from: ["caro", "barato"]) == nil)
        #expect(openAI.suggested(from: ["unico"]) == "unico")
    }

    @Test func pastedAddressesAreTidied() {
        for address in ["https://a.com/v1", " https://a.com/v1/ ", "https://a.com/v1/chat/completions", "https://a.com/v1/models/"] {
            #expect(AssistantConnection.tidy(address) == "https://a.com/v1")
        }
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
        let move = SecretaryAction.moveEvent(item(isEditable: true), start: at(28, 12), end: at(28, 13))
        #expect(move.text(done: true, now: now, calendar: calendar) == "Movido «Inglés» al lunes 28 de diciembre, de 12:00 a 13:00")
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

/// Lo que falló en el iPhone con la build 124, frase a frase.
@Suite("El secretario entiende sin IA")
struct SecretaryRulesTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
        calendar.firstWeekday = 2
        return calendar
    }()
    /// Martes, 22 de diciembre de 2026.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 14))! }
    private func day(_ day: Int, _ month: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: month == 12 ? 2026 : 2027, month: month, day: day))!
    }
    private func web(_ text: String, after previous: WebQuestion? = nil) -> WebQuestion? {
        WebQuestion.detect(text, after: previous, now: now, calendar: calendar)
    }
    private func change(_ text: String) -> ChangeRequest? {
        ChangeRequest.parse(text, spaces: ["Personal", "Trabajo"], now: now, calendar: calendar)
    }
    private func json(_ text: String) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) }

    @Test func theWeatherNeedsNoDates() {
        let today = WebQuestion.weather(city: "Madrid", first: day(22), last: day(22))
        #expect(web("Que tiempo hace en Madrid") == today)
        #expect(web("¿Qué tiempo hará mañana en La Coruña?") == .weather(city: "La Coruña", first: day(23), last: day(23)))
        #expect(web("¿Va a llover el jueves?") == .weather(city: nil, first: day(24), last: day(24)))
        #expect(web("el tiempo en San Sebastián este fin de semana") == .weather(city: "San Sebastián", first: day(26), last: day(27)))
        #expect(web("¿Y mañana?", after: today) == .weather(city: nil, first: day(23), last: day(23)))
        #expect(web("¿y en Sevilla?", after: today) == .weather(city: "Sevilla", first: day(22), last: day(22)))
        for text in ["¿Cuánto tiempo tengo libre mañana?", "Crea un evento a las 10", "¿Y mañana?"] {
            #expect(web(text) == nil, "\(text)")
        }
    }

    @Test func exactFactsAreLookedUp() {
        #expect(web("Cuánto mide la torre Eiffel") == .fact(.height, of: "torre Eiffel"))
        #expect(web("Quien es el presidente de Francia") == .fact(.leader, of: "Francia"))
        #expect(web("¿Quién es el presidente de España?") == .fact(.government, of: "España"))
        #expect(web("¿Cuántos habitantes tiene Sevilla?") == .fact(.population, of: "Sevilla"))
        #expect(web("dime cuál es la capital de Australia") == .fact(.capital, of: "Australia"))
        #expect(web("¿Cuándo murió Cervantes?") == .fact(.died, of: "Cervantes"))
        #expect(web("¿Y cuándo nació?") == .fact(.born, of: ""))
        #expect(web("¿Cuánto mide de largo el Nilo?") == .fact(.length, of: "Nilo"))
    }

    @Test func searchingSearches() {
        #expect(web("Busca Torre Eiffel") == .topic("Torre Eiffel"))
        #expect(web("Por favor, búscame Goya") == .topic("Goya"))
        #expect(web("¿Quién fue Marie Curie?") == .topic("Marie Curie"))
        #expect(web("¿Por qué el cielo es azul?") == .open)
        for news in ["noticias de hoy", "Dime las últimas noticias de Apple", "¿Qué noticias hay?"] { #expect(web(news) == .open) }
        for task in ["recuérdame ver las noticias a las 9", "ver las noticias mañana", "apunta leer las noticias"] { #expect(web(task) == nil) }
        #expect(web("¿A qué hora cierra el Mercadona?") == .open)
        #expect(web("Busca el precio de la gasolina") == .open)
        // De la agenda o dudoso: no sale del iPhone.
        #expect(web("¿A qué hora quedé con Ana?") == nil)
        #expect(web("¿Hay clase mañana?") == nil)
        #expect(web("¿Cuántos huesos tiene el cuerpo humano?") == .open)
        #expect(WebQuestion.searchTerms("¿Cuántos huesos tiene el cuerpo humano?") == "huesos cuerpo humano")
        for text in ["Busca mi reunión con Ana", "¿Quién eres?", "¿Cómo estás?", "gracias", "¿Qué puedes hacer?",
                     "¿Qué hay este mes?", "¿Qué hay el lunes y el martes?", "¿Qué hay mañana a primera hora?"] {
            #expect(web(text) == nil, "\(text)")
        }
    }

    @Test func eventsAreReadWithoutAsking() {
        let zeta = change("Crea el evento Zeta el lunes 28 de diciembre a las 10")
        #expect(zeta?.kind == .createEvent && zeta?.title == "Zeta" && zeta?.day == day(28) && zeta?.start == 600)
        let full = change("Crea el evento Zeta en Personal el lunes 28 de diciembre de 10 a 11")
        #expect(full?.title == "Zeta" && full?.space == "Personal" && full?.start == 600 && full?.minutes == 60 && full?.isUnclear == false)
        let told = change("Pasado mañana tengo dentista a las 17:30")
        #expect(told?.kind == .createEvent && told?.title == "Dentista" && told?.day == day(24) && told?.start == 1050)
        let lunch = change("añade comida con Ana el viernes a las 14 durante dos horas")
        #expect(lunch?.title == "Comida con Ana" && lunch?.day == day(25) && lunch?.start == 840 && lunch?.minutes == 120)
        // «2 amigos» no son las 2 a. m.
        #expect(change("Añade cena con dos amigos el viernes")?.start == nil)
        let task = change("Apunta comprar pan para mañana")
        #expect(task?.kind == .createTask && task?.title == "Comprar pan" && task?.day == day(23))
        #expect(change("crea yoga todos los lunes a las 9")?.repeats == true)
        #expect(change("Reunión con Pablo mañana a las 9")?.title == "Reunión con Pablo")
        let owed = change("Tengo que entregar el trabajo el viernes")
        #expect(owed?.kind == .createTask && owed?.title == "Entregar el trabajo" && owed?.day == day(25))
    }

    @Test func whatIsMissingIsAskedOnce() {
        let half = change("Crea el evento Zeta el lunes 28 de diciembre")
        #expect(half?.start == nil)
        #expect(half?.answered(with: "a las 10", now: now, calendar: calendar)?.start == 600)
        #expect(half?.answered(with: "de 10 a 12", now: now, calendar: calendar)?.minutes == 120)
        #expect(half?.answered(with: "no sé", now: now, calendar: calendar) == nil)
    }

    @Test func movingAndDeleting() {
        let move = change("Mueve la reunión del jueves al viernes a las 12")
        #expect(move?.kind == .move && move?.title == "Reunión" && move?.currentDay == day(24) && move?.day == day(25) && move?.start == 720)
        #expect(change("Mueve la reunión al jueves de 10 a 12")?.start == 600)
        #expect(change("Mueve la cena de las 21 a las 22")?.start == 1320)
        let later = change("Mueve el dentista de mañana a las 18")
        #expect(later?.title == "Dentista" && later?.currentDay == day(23) && later?.day == nil && later?.start == 1080)
        #expect(change("retrasa el dentista una hora")?.shift == 60)
        #expect(change("adelanta el dentista media hora")?.shift == -30)
        #expect(change("muévelo al 4 de enero")?.title == "")
        #expect(change("muévelo al 4 de enero")?.day == day(4, 1))
        let delete = change("Borra el evento Zeta del lunes 28 de diciembre")
        #expect(delete?.kind == .delete && delete?.title == "Zeta" && delete?.currentDay == day(28))
        #expect(change("marca comprar pan como hecha")?.title == "Comprar pan")
    }

    /// Preguntas, dos cosas a la vez o nombres que se parecen a un verbo: no se adivina.
    @Test func doubtsAreNotChanges() {
        for text in ["¿Qué tengo mañana a las 10?", "Marcos viene el lunes", "Crea Zeta el lunes y borra el dentista", "Pon una alarma a las 7", "Elimina todo lo de mañana", "Busca Torre Eiffel"] {
            #expect(change(text) == nil, "\(text)")
        }
    }

    @Test func factsAreWrittenFromTheData() throws {
        func answer(_ fact: WebFact, _ rows: String) throws -> String? {
            WebLookup.fact(try json(#"{"results":{"bindings":[\#(rows)]}}"#), fact, now: now, calendar: calendar)
        }
        func row(_ num: Int, _ name: String, _ property: String, _ value: String, _ label: String = "", _ precision: Int = 11) -> String {
            #"""
            {"num":{"value":"\#(num)"},"itemLabel":{"value":"\#(name)"},"p":{"value":"\#(property)"},"v":{"value":"\#(value)"},
            "vLabel":{"value":"\#(label)"},"prec":{"value":"\#(precision)"}}
            """#
        }
        #expect(try answer(.height, row(0, "torre Eiffel", "P2048", "330") + "," + row(3, "otra", "P2048", "9")) == "Torre Eiffel: 330 metros de altura.")
        #expect(try answer(.leader, row(0, "Francia", "P35", "x", "Emmanuel Macron")) == "Jefatura del Estado de Francia: Emmanuel Macron.")
        #expect(try answer(.length, row(0, "Nilo", "P2043", "6650000")) == "Nilo: 6650 kilómetros de longitud.")
        #expect(try answer(.died, row(0, "Julio César", "P570", "-0043-03-15T00:00:00Z", "", 9)) == "Julio César murió en 43 a. C.")
        #expect(try answer(.born, row(0, "Ana", "P569", "1990-05-02T00:00:00Z")) == "Ana nació el 2 de mayo de 1990: tiene 36 años.")
        #expect(try answer(.height, "") == nil)
        // El nombre va dentro de la consulta: no puede cerrarla.
        let url = try #require(WebLookup.factURL(.height, of: #"torre" } DROP {"#)?.absoluteString.removingPercentEncoding)
        #expect(url.contains(#"mwapi:search "torre  DROP""#))
    }

    @Test func articlesAreReadBySentences() {
        let text = "== Historia ==\nCésar murió en el 44 a. C. en Roma. El esqueleto tiene 206 huesos. Es un órgano vivo."
        #expect(WebLookup.passages(text, about: "huesos esqueleto") == "El esqueleto tiene 206 huesos.")
        let body = "El cuerpo humano es la estructura del ser humano. El cuerpo humano tiene órganos. Un adulto tiene 206 huesos."
        #expect(WebLookup.passages(body, about: "huesos cuerpo humano", limit: 40) == "Un adulto tiene 206 huesos.")
        #expect(WebLookup.lead("La torre Eiffel\u{200B} (en francés: Tour Eiffel, pronunciado /tu/; o Torre) es de hierro.") == "La torre Eiffel es de hierro.")
        let found = [WebLookup.Article(title: "Mercurio", text: "Mercurio puede referirse a:"), WebLookup.Article(title: "Mercurio (planeta)", text: "Es un planeta.")]
        #expect(WebLookup.best(found, for: "Mercurio")?.title == "Mercurio (planeta)")
    }
}
