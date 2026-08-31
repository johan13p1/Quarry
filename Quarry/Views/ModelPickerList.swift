import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    nonisolated static let quarryModel = UTType(exportedAs: "com.johan.Quarry.model", conformingTo: .data)
}

/// Only the profile's identity travels with the drag, never its endpoint or key.
struct ModelDragReference: Codable, Transferable {
    let id: UUID

    nonisolated static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .quarryModel)
    }
}

struct ModelPickerList: View {
    @Environment(AppState.self) private var state
    var selectedID: UUID?
    var select: (UUID) -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 1) {
                ForEach(state.models) { model in
                    ModelPickerRow(model: model, selected: model.id == selectedID) {
                        select(model.id)
                    }
                }
            }
        }
        .frame(height: CGFloat(min(state.models.count, 10)) * 29)
        Text("Drag models to reorder")
            .font(.system(size: 10.5))
            .foregroundStyle(Theme.textTertiary)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
    }
}

private struct ModelPickerRow: View {
    @Environment(AppState.self) private var state
    let model: ModelProfile
    var selected: Bool
    var select: () -> Void
    @State private var targeted = false

    var body: some View {
        HStack(spacing: 0) {
            QuarryMenuRow(
                title: model.label, glyph: model.glyph, selected: selected, action: select)
            VStack(spacing: 2) {
                ForEach(0..<3) { _ in
                    HStack(spacing: 2) {
                        Circle().frame(width: 2, height: 2)
                        Circle().frame(width: 2, height: 2)
                    }
                }
            }
            .foregroundStyle(Theme.textTertiary)
            .frame(width: 20, height: 28)
            .help("Drag to reorder models")
            .accessibilityHidden(true)
        }
        .frame(height: 28)
        .background(targeted ? Theme.accentSoft : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .draggable(ModelDragReference(id: model.id))
        .dropDestination(for: ModelDragReference.self) { items, _ in
            targeted = false
            guard items.count == 1 else { return false }
            return state.moveModel(items[0].id, to: model.id)
        } isTargeted: { targeted = $0 }
        .clearModelDropTargetAfterSession($targeted)
        .accessibilityAction(named: Text("Move up")) { move(by: -1) }
        .accessibilityAction(named: Text("Move down")) { move(by: 1) }
    }

    private func move(by offset: Int) {
        guard let index = state.models.firstIndex(where: { $0.id == model.id }),
              state.models.indices.contains(index + offset) else { return }
        state.moveModel(model.id, to: state.models[index + offset].id)
    }
}

@available(macOS 26.0, *)
private struct ModelDropSessionModifier: ViewModifier {
    @Binding var targeted: Bool

    func body(content: Content) -> some View {
        content.onDropSessionUpdated { session in
            switch session.phase {
            case .ended, .dataTransferCompleted, .exiting: targeted = false
            default: break
            }
        }
    }
}

private extension View {
    @ViewBuilder
    func clearModelDropTargetAfterSession(_ targeted: Binding<Bool>) -> some View {
        if #available(macOS 26.0, *) {
            modifier(ModelDropSessionModifier(targeted: targeted))
        } else {
            self
        }
    }
}
