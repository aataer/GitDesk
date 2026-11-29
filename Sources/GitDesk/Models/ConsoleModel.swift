import Foundation
import GitCore
import Observation

/// Every git command the app ran, so users can see (and learn) what happens under the hood.
@Observable
final class ConsoleModel {
    private(set) var records: [GitCommandRecord] = []
    /// What the console shows; recomputed when records or the filter change, never in `body`.
    private(set) var visibleRecords: [GitCommandRecord] = []
    var showsReadOnlyCommands = false {
        didSet { recomputeVisible() }
    }

    private static let limit = 500

    func consume(_ stream: AsyncStream<GitCommandRecord>) async {
        for await record in stream {
            append(record)
        }
    }

    func clear() {
        records = []
        visibleRecords = []
    }

    private func append(_ record: GitCommandRecord) {
        records.append(record)
        if records.count > Self.limit { records.removeFirst(records.count - Self.limit) }
        if showsReadOnlyCommands || !record.isQuery {
            visibleRecords.append(record)
            if visibleRecords.count > Self.limit { visibleRecords.removeFirst() }
        }
    }

    private func recomputeVisible() {
        visibleRecords = showsReadOnlyCommands ? records : records.filter { !$0.isQuery }
    }
}
