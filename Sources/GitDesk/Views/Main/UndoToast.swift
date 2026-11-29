import SwiftUI

/// "Committed “Fix login” — Undo". Disappears on its own after a few seconds.
struct UndoToast: View {
    let model: RepositoryModel

    var body: some View {
        if let entry = model.undoToast {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
                Text(entry.message)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Button("Undo") { model.undo(entry) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .help("Undo (⌘Z)")
                Button("Dismiss", systemImage: "xmark", action: model.dismissUndoToast)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: .capsule)
            .shadow(radius: 6, y: 2)
            .padding(.bottom, 16)
            .accessibilityElement(children: .contain)
            .task(id: entry.id) {
                do { try await Task.sleep(for: .seconds(8)) } catch { return }
                if model.undoToast?.id == entry.id { model.dismissUndoToast() }
            }
        }
    }
}
