import CrosspadCore
import SwiftUI

/// Pairs a Windows computer: pick it, check that both screens show the same code, done.
public struct PairingView: View {
    let step: PairingStep
    let onPick: (PairingCandidate) -> Void
    let onConfirm: () -> Void
    let onRetry: () -> Void
    let onClose: () -> Void

    public init(
        step: PairingStep, onPick: @escaping (PairingCandidate) -> Void, onConfirm: @escaping () -> Void,
        onRetry: @escaping () -> Void, onClose: @escaping () -> Void
    ) {
        self.step = step
        self.onPick = onPick
        self.onConfirm = onConfirm
        self.onRetry = onRetry
        self.onClose = onClose
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title3.bold())
                Text(explanation).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            content.frame(maxWidth: .infinity, minHeight: 132, alignment: .center)
            HStack {
                Spacer()
                buttons
            }
            .controlSize(.large)
        }
        .padding(20)
        .frame(width: 460)
    }

    private var title: String {
        switch step {
        case .searching: "Emparejar una laptop con Windows"
        case let .connecting(name): "Conectando con \(name)…"
        case .code: "¿Es el mismo código en las dos pantallas?"
        case .waitingForPeer: "Confirma también en la laptop"
        case let .done(name): "\(name) quedó emparejada"
        case .failed: "No se pudo emparejar"
        }
    }

    private var explanation: String {
        switch step {
        case .searching(let found) where found.isEmpty:
            "En la laptop, abre Crosspad y elige Emparejar una Mac. Las dos tienen que estar en la misma red."
        case .searching: "Elige la tuya."
        case .connecting: "Un momento."
        case let .code(_, name): "Compara este número con el que muestra \(name). Si no coincide, cancela."
        case let .waitingForPeer(_, name): "Falta que elijas Coincide en \(name)."
        case .done: "Se conectará sola cuando esté en la misma red. Ahora ponla en el lado donde la tienes."
        case let .failed(reason): reason
        }
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .searching(let found) where found.isEmpty:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Buscando en tu red…").foregroundStyle(.secondary)
            }
        case .searching(let found):
            VStack(spacing: 0) {
                ForEach(found) { candidate in
                    if candidate != found.first { Divider().padding(.leading, 52) }
                    Button { onPick(candidate) } label: { row(candidate.name) }.buttonStyle(.plain)
                }
            }
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
        case .connecting:
            ProgressView()
        case let .code(code, _), let .waitingForPeer(code, _):
            Text(Self.spaced(code))
                .font(.system(size: 52, weight: .semibold, design: .rounded)).monospacedDigit()
                .textSelection(.disabled)
                .accessibilityLabel("Código")
                .accessibilityValue(code.map(String.init).joined(separator: " "))
        case .done:
            Image(systemName: "checkmark.circle.fill").font(.system(size: 52)).foregroundStyle(.green)
                .accessibilityHidden(true)
        case .failed:
            Image(systemName: "exclamationmark.triangle").font(.system(size: 44)).foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    private func row(_ name: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "laptopcomputer").font(.title2).frame(width: 28).accessibilityHidden(true)
            Text(name).lineLimit(1).truncationMode(.middle)
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 48)
        .contentShape(.rect)
    }

    @ViewBuilder private var buttons: some View {
        switch step {
        case .searching, .connecting, .waitingForPeer:
            Button("Cancelar", action: onClose).keyboardShortcut(.cancelAction)
        case .code:
            Button("No coincide", action: onClose).keyboardShortcut(.cancelAction)
            // Not the default button: pressing Return without looking would defeat the check.
            Button("Coincide", action: onConfirm)
        case .done:
            Button("Ordenar equipos…", action: onClose).keyboardShortcut(.defaultAction)
        case .failed:
            Button("Cerrar", action: onClose).keyboardShortcut(.cancelAction)
            Button("Intentar otra vez", action: onRetry).keyboardShortcut(.defaultAction)
        }
    }

    private static func spaced(_ code: String) -> String {
        guard code.count == 6 else { return code }
        return "\(code.prefix(3)) \(code.suffix(3))"
    }
}
