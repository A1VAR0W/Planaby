import Foundation
import Testing

@Suite("Aislamiento")
struct IsolationStatusTests {
    let start = Date(timeIntervalSince1970: 3_000_000)

    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    private func status(
        _ isolation: Isolation?, session: Date?, focusOn: Bool = false, guided: Bool = false, after seconds: TimeInterval = 10
    ) -> IsolationStatus {
        .current(isolation: isolation, session: session, focusOn: focusOn, guidedAccess: guided, now: at(seconds))
    }

    private func asked() throws -> Isolation {
        try #require(Isolation.begin(session: start, focusOn: false, previous: nil, now: start))
    }

    // Sin el aviso del filtro no se da por activo: primero espera y después queda sin confirmar.
    @Test func withoutTheSignalItIsNeverActive() throws {
        let isolation = try asked()
        #expect(status(isolation, session: start) == .waiting)
        #expect(status(isolation, session: start, after: 121) == .unconfirmed)
        #expect(status(isolation, session: nil) == .inactive)
        #expect(status(nil, session: start) == .inactive)
        // Si el reloj va hacia atrás tampoco se queda esperando.
        #expect(status(isolation, session: start, after: -5) == .unconfirmed)
    }

    @Test func theSignalConfirmsAndKeepsThePlan() throws {
        let on = Isolation.signal(active: true, isolation: try asked(), session: start, now: at(20))
        #expect(on.keepsPlan)
        #expect(on.isolation?.confirmed == true)
        #expect(status(on.isolation, session: start, focusOn: true) == .active)
        // Repetido en la misma sesión, igual; al apagarse se olvida y tampoco toca el plan.
        #expect(Isolation.signal(active: true, isolation: on.isolation, session: start, now: at(900)).keepsPlan)
        let off = Isolation.signal(active: false, isolation: on.isolation, session: nil, now: at(1_000))
        #expect(off.keepsPlan)
        #expect(off.isolation == nil)
    }

    // Sin un aislamiento vigente, el filtro cambia el plan como en la 1.1.
    @Test func otherwiseTheFilterWorksAsBefore() throws {
        let isolation = try asked()
        #expect(!Isolation.signal(active: true, isolation: nil, session: start, now: start).keepsPlan)
        #expect(!Isolation.signal(active: false, isolation: nil, session: nil, now: start).keepsPlan)
        // Cancelado o sin confirmar: al día siguiente, o pasados dos minutos, la del horario es otra.
        let tomorrow = Isolation.signal(active: true, isolation: isolation, session: nil, now: at(86_400))
        #expect(!tomorrow.keepsPlan)
        #expect(tomorrow.isolation == nil)
        let late = Isolation.signal(active: true, isolation: isolation, session: start, now: at(120))
        #expect(!late.keepsPlan)
        #expect(late.isolation == nil)
        // Un apagado mientras se espera no lo cancela, pero tampoco se queda con el plan.
        let off = Isolation.signal(active: false, isolation: isolation, session: start, now: at(5))
        #expect(!off.keepsPlan)
        #expect(off.isolation == isolation)
    }

    // Se perdió el aviso de apagado (p. ej. se quitó el filtro): otra activación funciona como siempre.
    @Test func aLostOffSignalDoesNotStick() {
        let old = Isolation(session: start, askedAt: start, confirmed: true)
        let next = Isolation.signal(active: true, isolation: old, session: nil, now: at(86_400))
        #expect(!next.keepsPlan)
        #expect(next.isolation == nil)
    }

    // La Concentración ya estaba encendida: no es de «Aislarme» y no se pide apagarla.
    @Test func aFocusThatWasAlreadyOnIsNotOurs() {
        #expect(Isolation.begin(session: start, focusOn: true, previous: nil, now: start) == nil)
        let unconfirmed = Isolation(session: at(-500), askedAt: at(-500))
        #expect(Isolation.begin(session: start, focusOn: true, previous: unconfirmed, now: start) == nil)
        #expect(status(nil, session: start, focusOn: true) == .active)
    }

    @Test func aFocusTurnedOnForItIsLeftoverAfterTheSession() {
        let isolation = Isolation(session: start, askedAt: start, confirmed: true)
        #expect(isolation.leftover(session: start, focusOn: true) == nil)
        #expect(isolation.leftover(session: nil, focusOn: true) == .on)
        #expect(isolation.leftover(session: nil, focusOn: false) == nil)
        // Se abrió el atajo pero nunca se confirmó: no se da por encendida ni por apagada.
        let unconfirmed = Isolation(session: start, askedAt: start)
        #expect(unconfirmed.leftover(session: start, focusOn: false) == nil)
        #expect(unconfirmed.leftover(session: nil, focusOn: false) == .unknown)
        // Otra sesión aislada con ella aún encendida sigue siendo la de Planaby.
        let next = Isolation.begin(session: at(600), focusOn: true, previous: isolation, now: at(600))
        #expect(next == Isolation(session: at(600), askedAt: at(600), confirmed: true))
        // Otra sesión sin aislarse la deja pendiente de apagar.
        #expect(isolation.leftover(session: at(600), focusOn: true) == .on)
    }

    @Test func shortcutsComeBackToTheSameLink() throws {
        let url = try #require(IsolationShortcut.enter.url)
        #expect(url.absoluteString.hasPrefix("shortcuts://x-callback-url/run-shortcut?name=Planaby%20Aislar&"))
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.first?.value == "Planaby Aislar")
        for name in ["x-success", "x-cancel", "x-error"] {
            #expect(items.first { $0.name == name }?.value == "planaby://isolation")
        }
        #expect(IsolationShortcut.exit.url?.absoluteString.contains("name=Planaby%20Salir") == true)
    }

    @Test func itSurvivesARestart() throws {
        let defaults = try #require(UserDefaults(suiteName: "planaby.tests.\(UUID().uuidString)"))
        #expect(Isolation.load(defaults: defaults) == nil)
        let isolation = Isolation(session: start, askedAt: at(1), confirmed: true)
        Isolation.save(isolation, defaults: defaults)
        #expect(Isolation.load(defaults: defaults) == isolation)
        Isolation.save(nil, defaults: defaults)
        #expect(Isolation.load(defaults: defaults) == nil)
    }

    @Test func guidedAccessIsDeep() throws {
        #expect(status(nil, session: nil, guided: true) == .deep)
        #expect(status(try asked(), session: start, focusOn: true, guided: true) == .deep)
        #expect(status(nil, session: nil) == .inactive)
    }
}

@Suite("Mis apps")
struct AppChoicesTests {
    private let avoidable = [
        (id: "instagram", name: "Instagram"), (id: "whatsapp", name: "WhatsApp"), (id: "tiktok", name: "TikTok"),
    ]

    // Las apps de mensajes que también se pueden permitir salen una sola vez, con todo junto.
    @Test func eachAppIsOneRow() throws {
        let rows = AppChoices.rows(
            allowed: AllowedApps.catalog + [AllowedApp(id: "custom-1", name: "Banco", url: "")], avoidable: avoidable
        )
        #expect(Set(rows.map(\.id)).count == rows.count)
        #expect(Set(rows.map(\.name)).count == rows.count)
        let whatsapp = try #require(rows.first { $0.id == "whatsapp" })
        #expect(whatsapp.message == .whatsapp && whatsapp.canAllow && whatsapp.canAvoid)
        let instagram = try #require(rows.first { $0.id == "instagram" })
        #expect(instagram.message == .instagram && !instagram.canAllow && instagram.canAvoid)
        let bank = try #require(rows.first { $0.id == "custom-1" })
        #expect(bank.message == nil && bank.canAllow && !bank.canAvoid)
        #expect(!rows.contains { $0.message == .other })
    }

    @Test func changingOneAppKeepsTheRest() {
        let allowed: Set = ["teams", "custom-1", "whatsapp"]
        let avoided = "tiktok,desconocida,instagram"
        let avoid = AppChoices.set(.avoid, for: "whatsapp", allowed: allowed, avoided: avoided)
        #expect(avoid.allowed == ["teams", "custom-1"])
        #expect(avoid.avoided == "tiktok,desconocida,instagram,whatsapp")
        let normal = AppChoices.set(.normal, for: "whatsapp", allowed: avoid.allowed, avoided: avoid.avoided)
        #expect(normal.allowed == ["teams", "custom-1"])
        #expect(normal.avoided == avoided)
        let allow = AppChoices.set(.allowed, for: "instagram", allowed: allowed, avoided: avoided)
        #expect(allow.allowed == ["teams", "custom-1", "whatsapp", "instagram"])
        #expect(allow.avoided == "tiktok,desconocida")
    }

    // Permitida y evitada a la vez (posible desde la 1.1): se enseña así y no se cambia sola.
    @Test func bothListsStayUntilChosen() {
        #expect(AppChoices.opening("whatsapp", allowed: ["whatsapp"], avoided: "whatsapp") == .both)
        let same = AppChoices.set(.both, for: "whatsapp", allowed: ["whatsapp"], avoided: "whatsapp")
        #expect(same.allowed == ["whatsapp"] && same.avoided == "whatsapp")
        let avoid = AppChoices.set(.avoid, for: "whatsapp", allowed: ["whatsapp"], avoided: "whatsapp")
        #expect(avoid.allowed.isEmpty && avoid.avoided == "whatsapp")
    }

    @Test func choosingTheSameChangesNothing() {
        let settings = CommSettings(workApps: [.teams], focusExceptions: [.teams, .whatsapp], priorityUrgentBypass: false)
        let allowed: Set = ["teams", "whatsapp"]
        let avoided = "whatsapp,,raro"
        for row in AppChoices.rows(allowed: AllowedApps.catalog, avoidable: avoidable) {
            let opening = AppChoices.opening(row.id, allowed: allowed, avoided: avoided)
            let result = AppChoices.set(opening, for: row.id, allowed: allowed, avoided: avoided)
            #expect(result.allowed == allowed && result.avoided == avoided)
            if let app = row.message {
                #expect(AppChoices.set(AppChoices.message(app, in: settings), for: app, in: settings) == settings)
            }
        }
    }

    @Test func messageChoices() {
        let settings = CommSettings(workApps: [.teams, .outlook], focusExceptions: [.whatsapp], priorityUrgentBypass: false)
        let exception = AppChoices.set(.exception, for: .teams, in: settings)
        #expect(exception.workApps == [.outlook])
        #expect(exception.focusExceptions == [.whatsapp, .teams])
        #expect(!exception.priorityUrgentBypass)
        let wait = AppChoices.set(.wait, for: .whatsapp, in: settings)
        #expect(wait.workApps == [.teams, .outlook] && wait.focusExceptions.isEmpty)
        #expect(AppChoices.message(.whatsapp, in: AppChoices.set(.work, for: .whatsapp, in: settings)) == .work)
    }

    @Test func missingAutomationsCountsOnlyWhatIsUsed() {
        let settings = CommSettings(workApps: [.teams, .outlook], focusExceptions: [.whatsapp, .teams])
        func missing(_ avoided: String, open: Bool, signals: Set<CommApp> = []) -> Int {
            AppChoices.missingAutomations(
                settings: settings, avoided: avoided, hasMessageSignal: { signals.contains($0) }, hasOpenSignal: open
            )
        }
        #expect(missing("", open: false) == 3)
        #expect(missing("tiktok,instagram", open: false) == 4)
        #expect(missing("tiktok", open: true, signals: [.teams]) == 2)
        #expect(missing("tiktok", open: true, signals: [.teams, .outlook, .whatsapp]) == 0)
    }

    // La señal de una app no vale para otra, ni la de mensajes para la de apertura.
    @Test func signalsBelongToOneApp() throws {
        let defaults = try #require(UserDefaults(suiteName: "planaby.tests.\(UUID().uuidString)"))
        let date = Date(timeIntervalSince1970: 5_000)
        AppSignals.record(.message, app: "whatsapp", now: date, defaults: defaults)
        #expect(AppSignals.last(.message, app: "whatsapp", defaults: defaults) == date)
        #expect(AppSignals.last(.open, app: "whatsapp", defaults: defaults) == nil)
        #expect(AppSignals.last(.message, app: "teams", defaults: defaults) == nil)
    }
}
