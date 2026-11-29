import GitCore
import SwiftUI

/// Every git command GitDesk ran: a transparent, educational view of what happens under the hood.
struct ConsoleView: View {
    @Bindable var console: ConsoleModel

    var body: some View {
        VStack(spacing: 0) {
            List(console.visibleRecords) { record in
                ConsoleRecordRow(record: record)
            }
            .overlay {
                if console.visibleRecords.isEmpty {
                    ContentUnavailableView("No Commands Yet", systemImage: "terminal",
                                           description: Text("Git commands you trigger (stage, commit, push…) appear here."))
                }
            }
            .defaultScrollAnchor(.bottom)

            Divider()
            HStack {
                Toggle("Show read-only commands", isOn: $console.showsReadOnlyCommands)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                Spacer()
                Button("Clear", action: console.clear)
                    .controlSize(.small)
            }
            .padding(8)
        }
        // No `.navigationTitle` here: inside an inspector it would replace the window's title.
        .accessibilityLabel("Git Console")
    }
}

private struct ConsoleRecordRow: View {
    let record: GitCommandRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: record.succeeded ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .foregroundStyle(record.succeeded ? .green : .red)
                    .accessibilityLabel(record.succeeded ? "Succeeded" : "Failed")
                Text(verbatim: record.commandLine)
                    .font(.callout.monospaced())
                    .lineLimit(3)
                    .textSelection(.enabled)
            }
            HStack(spacing: 8) {
                Text(record.startedAt, format: .dateTime.hour().minute().second())
                Text(record.duration, format: .units(allowed: [.seconds, .milliseconds], width: .narrow))
                if !record.succeeded {
                    Text("exit code \(record.exitCode)")
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            if !record.succeeded, !record.standardError.isEmpty {
                Text(record.standardError.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.caption.monospaced())
                    .foregroundStyle(.red)
                    .lineLimit(6)
                    .textSelection(.enabled)
            }
        }
        .padding(.vertical, 2)
        .contextMenu {
            Button("Copy Command") { SystemActions.copyToPasteboard(record.commandLine) }
        }
    }
}
