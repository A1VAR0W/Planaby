import Foundation
import Observation
import UIKit

/// Junta la sesión, la Concentración del iPhone y Acceso Guiado para «Aislarme». La
/// Concentración la encienden y apagan los dos atajos de la persona; si está encendida solo lo dice
/// el filtro. La lógica está en `Isolation` e `IsolationStatus` (Shared, con tests).
@Observable
@MainActor
final class IsolationController {
    static let shared = IsolationController()

    private var isolation: Isolation? = Isolation.load()
    private var focusOn = SystemFocusState.isOn()
    /// Acceso Guiado: iOS no deja salir de Planaby, así que no se ofrece abrir otras apps.
    private(set) var isDeep = UIAccessibility.isGuidedAccessEnabled

    private init() {
        NotificationCenter.default.addObserver(
            forName: UIAccessibility.guidedAccessStatusDidChangeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { IsolationController.shared.refresh() }
        }
    }

    private var session: Date? { FocusTimer.shared.state?.sessionStart }

    func status(at now: Date = .now) -> IsolationStatus {
        .current(isolation: isolation, session: session, focusOn: focusOn, guidedAccess: isDeep, now: now)
    }

    /// Lo que queda encendido (o sin saberse) al acabar la sesión aquí, en un widget o con Siri.
    var leftover: Isolation.Leftover? { isolation?.leftover(session: session, focusOn: focusOn) }

    /// «Aislarme», con la sesión ya en marcha. Si la Concentración está apagada, abre el atajo.
    func begin() {
        guard let session else { return }
        refresh()
        // Con Acceso Guiado no se puede abrir Atajos (y ya se está más aislado).
        guard !isDeep else { return }
        set(Isolation.begin(session: session, focusOn: focusOn, previous: isolation, now: .now))
        if !focusOn { run(.enter) }
    }

    /// Al terminar desde la app: apaga la Concentración solo si la encendió «Aislarme».
    func sessionStopped() {
        if leftover == .on { turnOff() }
    }

    func turnOff() { run(.exit) }

    private func run(_ shortcut: IsolationShortcut) {
        guard !isDeep, let url = shortcut.url else { return }
        // Antes de abrirlo: el salto no es una distracción.
        LeaveGuard.shared.excuse(for: 30)
        UIApplication.shared.open(url)
    }

    /// Un aviso del filtro de Concentración. Devuelve si hay que dejar el plan como está.
    func focusChanged(active: Bool) -> Bool {
        let result = Isolation.signal(active: active, isolation: isolation, session: session, now: .now)
        set(result.isolation)
        focusOn = active
        return result.keepsPlan
    }

    func dismissLeftover() { set(nil) }

    func refresh() {
        focusOn = SystemFocusState.isOn()
        isDeep = UIAccessibility.isGuidedAccessEnabled
    }

    private func set(_ new: Isolation?) {
        isolation = new
        Isolation.save(new)
    }
}
