import GitCore
import SwiftUI

/// A window with the blame and the history of one file.
struct FileWindow: View {
    @State private var model: FileInspectorModel
    @State private var isClaimed = false
    @Environment(WindowRegistry.self) private var windows
    @Environment(\.dismiss) private var dismiss

    init(target: FileWindowTarget) {
        _model = State(initialValue: FileInspectorModel(target: target))
    }

    var body: some View {
        FileWindowContent(model: model)
            .frame(minWidth: 760, idealWidth: 1000, minHeight: 480, idealHeight: 720)
            .navigationTitle(model.fileName)
            .navigationSubtitle(model.target.filePath)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("View", selection: $model.mode) {
                        Text("Blame").tag(FileInspectorModel.Mode.blame)
                        Text("History").tag(FileInspectorModel.Mode.history)
                    }
                    .pickerStyle(.segmented)
                    .help("Who changed each line, or every commit that changed this file")
                }
            }
            .task { await model.open() }
            .onAppear(perform: claimOrClose)
            #if DEBUG
            .background(DebugSnapshotAnchor(isEnabled: DebugSnapshot.blamePath != nil))
            #endif
            .onDisappear { if isClaimed { windows.release(key: windowKey) } }
    }

    private var windowKey: String { "blame:\(model.target.repositoryPath)|\(model.target.filePath)" }

    /// One window per file: a restored duplicate closes itself.
    private func claimOrClose() {
        if windows.isOpen(key: windowKey) {
            dismiss()
        } else {
            windows.claim(key: windowKey)
            isClaimed = true
        }
    }
}

private struct FileWindowContent: View {
    let model: FileInspectorModel

    var body: some View {
        if let error = model.openError {
            ContentUnavailableView("Couldn't Open Repository", systemImage: "exclamationmark.triangle",
                                   description: Text(error))
        } else if model.repository == nil {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            switch model.mode {
            case .blame: BlameView(model: model)
            case .history: FileHistoryView(model: model)
            }
        }
    }
}
