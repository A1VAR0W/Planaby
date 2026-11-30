import SwiftUI

/// Una pantalla de una guía: una sola cosa que hacer (o que saber).
struct GuidePage {
    enum Link {
        case shortcuts
        /// El editor de Atajos con un atajo nuevo y vacío.
        case newShortcut
        case settings
        case url(String, URL)

        var title: String {
            switch self {
            case .shortcuts: "Abrir Atajos"
            case .newShortcut: "Crear el atajo"
            case .settings: "Abrir Ajustes"
            case .url(let title, _): title
            }
        }

        @MainActor
        var url: URL? {
            switch self {
            case .shortcuts: URL(string: "shortcuts://")
            case .newShortcut: URL(string: "shortcuts://create-shortcut")
            case .settings: URL(string: UIApplication.openSettingsURLString)
            case .url(_, let url): url
            }
        }
    }

    /// Algo que hay que pegar tal cual en otra app.
    struct Copy: Hashable {
        let title: String
        let value: String
    }

    /// Solo con una señal real. Si iOS no deja comprobarlo, no hay `check`.
    struct Check {
        let isDone: Bool
        let text: String
    }

    let symbol: String
    let title: String
    var lines: [String] = []
    /// Cosas que saber, no que hacer: sin casillas.
    var isInfo = false
    var copies: [Copy] = []
    var link: Link?
    var warning: String?
    var note: String?
    var check: Check?
}

/// Una guía: una cosa por pantalla, con casillas para no perderse al ir y volver de Atajos o de
/// Ajustes. `extra` son los controles propios de una pantalla.
struct GuideView<Extra: View>: View {
    let title: String
    let pages: [GuidePage]
    @Binding var step: Int
    var canContinue = true
    var finishTitle = "Listo"
    let onFinish: () -> Void
    @ViewBuilder let extra: (Int) -> Extra

    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var goesBack = false
    @State private var done: Set<String> = []
    @State private var copied: GuidePage.Copy?

    private var index: Int { min(max(step, 0), pages.count - 1) }

    var body: some View {
        let page = pages[index]
        VStack(spacing: 0) {
            ProgressView(value: Double(index + 1), total: Double(pages.count))
                .tint(Theme.orange)
                .padding(.horizontal, Space.l)
                .padding(.vertical, Space.s)
                .accessibilityLabel("Paso \(index + 1) de \(pages.count)")
            ScrollView {
                content(page)
                    .padding(Space.l)
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
            }
            // Con su propio id, cada pantalla empieza arriba.
            .id(index)
            .transition(slide)
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            footer
        }
        .background(Color.black)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
        .sensoryFeedback(.selection, trigger: index)
        .sensoryFeedback(.success, trigger: page.check?.isDone ?? false) { old, new in !old && new }
        .onChange(of: index) {
            copied = nil
            AccessibilityNotification.ScreenChanged().post()
        }
    }

    private var slide: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .move(edge: goesBack ? .leading : .trailing).combined(with: .opacity), removal: .opacity
        )
    }

    // MARK: - Piezas

    private func content(_ page: GuidePage) -> some View {
        VStack(spacing: Space.l) {
            GuideSymbol(name: page.symbol)
            Text(page.title)
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)

            if let warning = page.warning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.orange)
                    .card()
            }
            if !page.lines.isEmpty {
                VStack(alignment: .leading, spacing: Space.s) {
                    ForEach(Array(page.lines.enumerated()), id: \.offset) { offset, line in
                        row(line, number: offset + 1, isInfo: page.isInfo)
                            .staggeredAppear(offset)
                    }
                }
                .card()
            }
            extra(index)
            ForEach(page.copies, id: \.self) { copyRow($0) }
            if let link = page.link, let url = link.url {
                Button { openURL(url) } label: {
                    Label(link.title, systemImage: "arrow.up.forward.app")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 32)
                        .padding(.horizontal, Space.s)
                }
                .buttonStyle(.glass)
                .disabled(IsolationController.shared.isDeep)
            }
            if let check = page.check { GuideCheckLabel(check: check) }
            if let note = page.note {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func row(_ text: String, number: Int, isInfo: Bool) -> some View {
        if isInfo {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Image(systemName: "circle.fill")
                    .font(.system(size: 6))
                    .foregroundStyle(Theme.orange)
                    .accessibilityHidden(true)
                Text(text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, Space.xs)
        } else {
            tickRow(text, number: number)
        }
    }

    private func tickRow(_ text: String, number: Int) -> some View {
        let id = "\(index).\(number)"
        let isDone = done.contains(id)
        return Button {
            withAnimation(Motion.adaptive(Motion.quick, reduceMotion: reduceMotion)) {
                if isDone { done.remove(id) } else { done.insert(id) }
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Image(systemName: isDone ? "checkmark.circle.fill" : "\(number).circle")
                    .font(.title3)
                    .foregroundStyle(Theme.orange)
                    .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                    .accessibilityHidden(true)
                Text(text)
                    .foregroundStyle(isDone ? Theme.secondaryText : Color.white)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("\(number). \(text)")
        .accessibilityAddTraits(isDone ? .isSelected : [])
        .accessibilityHint("Márcalo cuando lo hagas")
    }

    private func copyRow(_ copy: GuidePage.Copy) -> some View {
        let isCopied = copied == copy
        return Button {
            UIPasteboard.general.string = copy.value
            withAnimation(Motion.adaptive(Motion.quick, reduceMotion: reduceMotion)) { copied = copy }
            AccessibilityNotification.Announcement("Copiado").post()
        } label: {
            HStack(spacing: Space.m) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(copy.title)
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                    Text(copy.value)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                    .foregroundStyle(Theme.orange)
                    .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                    .accessibilityHidden(true)
            }
            .card()
        }
        .buttonStyle(.pressable)
        .accessibilityHint(isCopied ? "Copiado" : "Lo copia")
    }

    private var footer: some View {
        HStack(spacing: Space.s) {
            if index > 0 {
                Button { go(to: index - 1) } label: {
                    Image(systemName: "chevron.left")
                        .font(.headline)
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel("Atrás")
            }
            Button {
                if index == pages.count - 1 { onFinish() } else { go(to: index + 1) }
            } label: {
                Text(index == pages.count - 1 ? finishTitle : "Siguiente")
                    .font(.headline)
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.orange)
            .disabled(!canContinue)
        }
        .controlSize(.large)
        .frame(maxWidth: 560)
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.s)
    }

    private func go(to new: Int) {
        goesBack = new < index
        withAnimation(Motion.adaptive(Motion.standard, reduceMotion: reduceMotion)) { step = new }
    }
}

/// El símbolo de la pantalla, en su halo. Da un salto al aparecer, una sola vez.
private struct GuideSymbol: View {
    let name: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 40, weight: .medium))
            .foregroundStyle(Theme.orange)
            .symbolEffect(.bounce, value: appeared)
            .frame(width: 96, height: 96)
            .background(Theme.orange.opacity(0.14), in: .circle)
            .accessibilityHidden(true)
            .onAppear {
                if !reduceMotion { appeared = true }
            }
    }
}

private struct GuideCheckLabel: View {
    let check: GuidePage.Check
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Label {
            Text(check.text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: check.isDone ? "checkmark.circle.fill" : "hourglass")
                .foregroundStyle(Theme.orange)
                .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
        }
        .font(.subheadline.weight(.semibold))
        .card()
        .highlightOnChange(of: check.isDone, cornerRadius: Theme.cardRadius)
        .accessibilityElement(children: .combine)
    }
}
