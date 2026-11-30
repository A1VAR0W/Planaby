import SwiftUI

extension IsolationStatus {
    var title: String {
        switch self {
        case .inactive: "Sin activar"
        case .waiting: "Esperando a la Concentración"
        case .active: "Concentración activa"
        case .unconfirmed: "Concentración sin confirmar"
        case .deep: "Aislamiento profundo"
        }
    }

    var symbol: String {
        switch self {
        case .inactive: "moon"
        case .waiting: "hourglass"
        case .active: "moon.fill"
        case .unconfirmed: "questionmark.circle"
        case .deep: "lock.fill"
        }
    }
}

/// Estado del aislamiento durante la sesión. Solo dice «activa» si lo ha contado iOS.
struct IsolationChip: View {
    private var isolation: IsolationController { .shared }

    var body: some View {
        let status = isolation.status()
        // Solo cambia sola al acabar la espera; lo demás llega con los avisos de iOS.
        if status == .waiting {
            TimelineView(.periodic(from: .now, by: 20)) { _ in
                chip(isolation.status())
            }
        } else {
            chip(status)
        }
    }

    @ViewBuilder
    private func chip(_ status: IsolationStatus) -> some View {
        if status != .inactive {
            HStack(spacing: Space.s) {
                Image(systemName: status.symbol)
                    .foregroundStyle(Theme.orange)
                    .accessibilityHidden(true)
                Text(status.title)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                if status == .unconfirmed {
                    Button("Reintentar") { isolation.begin() }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.orange)
                        .buttonStyle(.plain)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityHint("Vuelve a abrir el atajo. También puedes activarla en el Centro de Control.")
                }
            }
            .padding(.horizontal, Space.m)
            .frame(minHeight: 36)
            .background(Theme.surface, in: .capsule)
            .accessibilityElement(children: .contain)
        }
    }
}

/// Al acabar la sesión fuera de la app, o si nunca se confirmó: ofrece apagar la Concentración.
struct IsolationLeftoverCard: View {
    private var isolation: IsolationController { .shared }

    var body: some View {
        if let leftover = isolation.leftover {
            HStack(spacing: Space.s) {
                Text(leftover == .on ? "Concentración: sigue activa" : "Concentración sin confirmar: puede seguir activa")
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Desactivar") { isolation.turnOff() }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.orange)
                    .buttonStyle(.plain)
                    .frame(minWidth: 44, minHeight: 44)
                    .disabled(isolation.isDeep)
                    .accessibilityHint("Abre tu atajo Planaby Salir")
                Button("Ya está") { isolation.dismissLeftover() }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.orange)
                    .buttonStyle(.plain)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityHint("Oculta este aviso. No cambia la Concentración del iPhone.")
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.xs)
            .background(Theme.surface, in: .rect(cornerRadius: Theme.cardRadius))
        }
    }
}
