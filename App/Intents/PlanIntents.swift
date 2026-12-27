import AppIntents
import Foundation
import Observation

extension PlanMode: AppEnum {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Modo"
    static let caseDisplayRepresentations: [PlanMode: DisplayRepresentation] = [
        .work: DisplayRepresentation(title: "Trabajo", image: .init(systemName: "briefcase.fill")),
        .personal: DisplayRepresentation(title: "Normal", image: .init(systemName: "house.fill")),
    ]
}

struct SetPlanModeIntent: AppIntent {
    static let title: LocalizedStringResource = "Cambiar de modo"

    @Parameter(title: "Modo")
    var mode: PlanMode

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        ModeController.shared.set(mode)
        return .result(dialog: "Modo \(mode.title) activado.")
    }
}

/// Filtro de Concentración: al activar una Concentración del iPhone, Planaby cambia de modo.
/// Al desactivarla, iOS vuelve a ejecutarlo sin modo y Planaby regresa a Normal.
/// Además apunta que la Concentración está activa (para «Abrir escritorio si toca» y para guardar
/// lo personal hasta el descanso). Es independiente del plan Trabajo elegido a mano en Planaby.
/// Al desactivarse no abre ni cierra Planaby: solo actualiza su estado.
/// Si la Concentración se encendió para «Aislarme», no cambia el plan con el que se empezó.
struct PlanModeFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Modo de Planaby"

    @Parameter(title: "Modo")
    var mode: PlanMode?

    @Parameter(title: "Abrir escritorio al cargar en horizontal", default: true)
    var opensDesk: Bool

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "Planaby: modo \(mode?.title ?? "Normal")",
            subtitle: mode != nil && opensDesk ? "Abre el escritorio al cargar en horizontal" : nil
        )
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let controller = ModeController.shared
        let keepsPlan = IsolationController.shared.focusChanged(active: mode != nil)
        if let mode {
            if !keepsPlan { controller.set(mode, source: .focus) }
            SystemFocusState.set(active: true, opensDesk: opensDesk)
            IntentLog.record(.focusFilter, result: "Concentración activada (modo \(mode.title))")
        } else {
            if !keepsPlan, controller.source == .focus {
                controller.set(.personal, source: .manual)
            }
            SystemFocusState.set(active: false, opensDesk: false)
            IntentLog.record(.focusFilter, result: "Concentración desactivada")
        }
        return .result()
    }
}

/// «Pregunta a Planaby»: contesta sin abrir la app. Se abre si tarda o si hay que confirmar algo con un toque.
struct AskPlanabyIntent: AppIntent {
    static let title: LocalizedStringResource = "Preguntar a Planaby"
    static let description = IntentDescription("Pregunta por tu agenda, busca algo o pide un cambio. Los cambios los confirmas en Planaby.")
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]
    /// La agenda no se cuenta con el iPhone bloqueado.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    /// iOS corta a los 30 s.
    private static let patience = Duration.seconds(20)

    @Parameter(title: "Pregunta", requestValueDialog: "¿Qué quieres saber?")
    var question: String

    static var parameterSummary: some ParameterSummary {
        Summary("Preguntar \(\.$question) a Planaby")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let chat = SecretaryChat.shared
        guard !chat.isThinking else { return .result(dialog: "Aún estoy con la pregunta de antes.") }
        var answer: String?
        let asking = Task { answer = await chat.send(question, isSpoken: true) }
        let limit = ContinuousClock.now + Self.patience
        do {
            while answer == nil, ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(200)) }
            if answer == nil || !chat.waiting.isEmpty {
                chat.isOpen = true
                try await continueInForeground(alwaysConfirm: false)
                // Ya se ve en la app: aunque iOS corte aquí, que termine de contestar.
                await asking.value
                return .result(dialog: "Lo tienes en Planaby.")
            }
        } catch {
            // Cancelado en Siri: que no siga por detrás.
            asking.cancel()
            throw error
        }
        let said = answer ?? ""
        return .result(dialog: "\(said.isEmpty ? "No he podido contestarte." : SecretaryReply.spoken(said))")
    }
}

/// "Planifica con Planaby": le pide al secretario lo que se dicte a Siri.
struct AddToPlanIntent: AppIntent {
    static let title: LocalizedStringResource = "Planificar con Planaby"
    static let openAppWhenRun = true

    @Parameter(title: "¿Qué quieres planificar?")
    var request: String

    @MainActor
    func perform() async throws -> some IntentResult {
        PlanInbox.shared.pending = request
        return .result()
    }
}

/// Peticiones que llegan desde Siri o Atajos para que el secretario las recoja al abrirse.
@Observable
@MainActor
final class PlanInbox {
    static let shared = PlanInbox()
    var pending: String?
    private init() {}
}
