import CoreServices
import Foundation

/// What kind of change happened on disk, so the app only reloads what's needed.
public struct RepositoryChange: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// Working tree or index changed → reload status.
    public static let workingTree = RepositoryChange(rawValue: 1 << 0)
    /// HEAD, branches, tags or remotes changed → reload branches and history.
    public static let refs = RepositoryChange(rawValue: 1 << 1)
}

/// Watches a repository with FSEvents and reports coalesced changes as an `AsyncStream`.
public enum RepositoryWatcher {
    public static func changes(
        rootURL: URL,
        gitDirectoryURL: URL,
        commonDirectoryURL: URL? = nil,
        latency: Duration = .milliseconds(200)
    ) -> AsyncStream<RepositoryChange> {
        let (stream, continuation) = AsyncStream.makeStream(
            of: RepositoryChange.self, bufferingPolicy: .bufferingNewest(8))

        let gitPath = gitDirectoryURL.resolvingSymlinksInPath().path(percentEncoded: false)
        let commonPath = (commonDirectoryURL ?? gitDirectoryURL).resolvingSymlinksInPath().path(percentEncoded: false)
        let classifier = ChangeClassifier(gitDirectory: gitPath, commonDirectory: commonPath)
        let box = EventStreamBox(classifier: classifier, continuation: continuation)

        var paths = [rootURL.resolvingSymlinksInPath().path(percentEncoded: false)]
        // Linked worktrees and submodules keep their git directory elsewhere; a linked worktree's
        // branches live in the main repository's (common) directory.
        for path in [gitPath, commonPath] where !paths.contains(where: { path.hasPrefix($0) }) {
            paths.append(path)
        }

        guard box.start(paths: paths, latency: latency) else {
            continuation.finish()
            return stream
        }
        continuation.onTermination = { _ in box.stop() }
        return stream
    }
}

/// Decides which `RepositoryChange` a changed path means.
struct ChangeClassifier: Sendable {
    let gitDirectory: String
    var commonDirectory: String?

    func classify(_ path: String) -> RepositoryChange {
        if let commonDirectory, commonDirectory != gitDirectory, !isInside(path, gitDirectory),
           isInside(path, commonDirectory) {
            // Another worktree's files (its own index, HEAD…) don't concern this one; shared refs do.
            let relative = String(path.dropFirst(prefix(commonDirectory).count))
            if relative.hasPrefix("refs/") || relative == "packed-refs" { return [.refs] }
            return []
        }
        guard isInside(path, gitDirectory) else { return .workingTree }

        let relative = String(path.dropFirst(prefix(gitDirectory).count))
        if relative.hasPrefix("objects/") || relative.hasPrefix("logs/") || relative.hasSuffix(".lock") {
            return []
        }
        if relative == "index" { return .workingTree }
        if relative == "HEAD" || relative.hasPrefix("refs/") || relative == "packed-refs"
            || relative == "FETCH_HEAD" || relative == "ORIG_HEAD" || relative == "MERGE_HEAD"
            || relative == "CHERRY_PICK_HEAD" || relative == "REVERT_HEAD"
            || relative.hasPrefix("rebase-merge") || relative.hasPrefix("rebase-apply") {
            return [.refs, .workingTree]
        }
        return []
    }

    private func prefix(_ directory: String) -> String { directory.hasSuffix("/") ? directory : directory + "/" }
    private func isInside(_ path: String, _ directory: String) -> Bool {
        path.hasPrefix(prefix(directory)) || path == directory
    }
}

/// Owns the FSEventStream. Low-level C interop: the stream is only created, scheduled, stopped and
/// released on `queue` (a serial dispatch queue), which is what makes `@unchecked Sendable` safe.
private final class EventStreamBox: @unchecked Sendable {
    private let classifier: ChangeClassifier
    private let continuation: AsyncStream<RepositoryChange>.Continuation
    private let queue = DispatchQueue(label: "GitCore.RepositoryWatcher", qos: .utility)
    private var stream: FSEventStreamRef?

    init(classifier: ChangeClassifier, continuation: AsyncStream<RepositoryChange>.Continuation) {
        self.classifier = classifier
        self.continuation = continuation
    }

    func start(paths: [String], latency: Duration) -> Bool {
        queue.sync {
            var context = FSEventStreamContext(
                version: 0,
                info: Unmanaged.passUnretained(self).toOpaque(),
                retain: nil, release: nil, copyDescription: nil)

            let callback: FSEventStreamCallback = { _, info, count, eventPaths, _, _ in
                guard let info else { return }
                let box = Unmanaged<EventStreamBox>.fromOpaque(info).takeUnretainedValue()
                let cfPaths = unsafeBitCast(eventPaths, to: NSArray.self)
                var change: RepositoryChange = []
                for index in 0..<count {
                    if let path = cfPaths[index] as? String { change.formUnion(box.classifier.classify(path)) }
                }
                if !change.isEmpty { box.continuation.yield(change) }
            }

            let flags = FSEventStreamCreateFlags(
                kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents
                    | kFSEventStreamCreateFlagNoDefer)
            let seconds = Double(latency.components.seconds) + Double(latency.components.attoseconds) / 1e18
            guard let created = FSEventStreamCreate(
                kCFAllocatorDefault, callback, &context, paths as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow), seconds, flags)
            else { return false }

            FSEventStreamSetDispatchQueue(created, queue)
            guard FSEventStreamStart(created) else {
                FSEventStreamInvalidate(created)
                FSEventStreamRelease(created)
                return false
            }
            // The stream's callback holds `self` unretained; keep `self` alive until `stop()`.
            _ = Unmanaged.passRetained(self)
            stream = created
            return true
        }
    }

    func stop() {
        queue.async { [self] in
            guard let stream else { return }
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
            Unmanaged.passUnretained(self).release() // balances passRetained in start()
        }
    }
}
