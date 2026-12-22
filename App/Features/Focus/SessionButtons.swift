import SwiftUI

/// Botón de la sesión con forma fija (vertical y horizontal): crece a lo ancho y nunca se aplasta.
struct SessionPill: View {
    let title: String
    var ink: Color = .white
    var prominent = false
    var tint: Color = Theme.orange
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .foregroundStyle(prominent ? Color.black : ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(prominent ? tint : ink.opacity(0.1), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(PressableButtonStyle())
        .layoutPriority(1)
    }
}

/// Botón redondo de la sesión, del mismo alto que `SessionPill`.
struct SessionCircle: View {
    let systemImage: String
    let label: String
    var ink: Color = .white
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(ink)
                .frame(width: 52, height: 52)
                .background(ink.opacity(0.1), in: .circle)
                .contentShape(.circle)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(label)
    }
}
