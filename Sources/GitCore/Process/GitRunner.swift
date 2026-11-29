import Foundation
import Synchronization

/// Raw result of a git invocation.
public struct GitOutput: Sendable {
    public let standardOutput: Data
    public let standardError: Data
    public let exitCode: Int32

    public var text: String { String(decoding: standardOutput, as: UTF8.self) }
    public var errorText: String { String(decoding: standardError, as: UTF8.self) }
}

/// A finished git command, reported to observers (the in-app console).
public struct GitCommandRecord: Sendable, Identifiable {
    public let id: UUID
    public let arguments: [String]
    public let startedAt: Date
    public let duration: Duration
    public let exitCode: Int32
    public let standardError: String
    /// `true` for read-only commands (status, log, diff…). The console hides these by default.
    public let isQuery: Bool

    public var commandLine: String {
        (["git"] + arguments.map(Self.shellQuoted)).joined(separator: " ")
    }

    public var succeeded: Bool { exitCode == 0 }

    private static func shellQuoted(_ argument: String) -> String {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_./=:@%+,^~"))
        if !argument.isEmpty, argument.unicodeScalars.allSatisfy(safe.contains) { return argument }
        return "'" + argument.replacing("'", with: "'\\''") + "'"
    }
}

/// Runs the `git` executable. Value type, safe to pass between tasks.
public struct GitRunner: Sendable {
    public let executableURL: URL
    public let workingDirectory: URL
    private let observer: (@Sendable (GitCommandRecord) -> Void)?

    public init(
        executableURL: URL,
        workingDirectory: URL,
        observer: (@Sendable (GitCommandRecord) -> Void)? = nil
    ) {
        self.executableURL = executableURL
        self.workingDirectory = workingDirectory
        self.observer = observer
    }

    public func withWorkingDirectory(_ url: URL) -> GitRunner {
        GitRunner(executableURL: executableURL, workingDirectory: url, observer: observer)
    }

    /// Runs `git <arguments>` and returns its output.
    ///
    /// - Parameters:
    ///   - input: bytes written to the process' standard input (patches, commit messages).
    ///   - allowedExitCodes: exit codes that are not errors (e.g. `diff --no-index` returns 1).
    ///   - isQuery: read-only command; adds `--no-optional-locks` so background refreshes never
    ///     fight with the user's own git commands for `index.lock`.
    ///   - overrides: environment variables for this command only.
    /// - Throws: `GitError` for a disallowed exit code, `CancellationError` when the task is cancelled
    ///   (the process is terminated).
    @concurrent
    public func run(
        _ arguments: [String],
        input: Data? = nil,
        allowedExitCodes: Set<Int32> = [0],
        isQuery: Bool = true,
        environment overrides: [String: String] = [:],
        progress: (@Sendable (GitProgress) -> Void)? = nil
    ) async throws -> GitOutput {
        try Task.checkCancellation()

        let fullArguments = Self.globalOptions(isQuery: isQuery) + arguments
        let startedAt = Date.now
        let clock = ContinuousClock()
        let start = clock.now

        var environment = Self.environment
        environment.merge(Self.additionalEnvironment) { _, new in new }
        environment.merge(overrides) { _, new in new }

        var onStandardErrorLine: (@Sendable (String) -> Void)?
        if let progress {
            onStandardErrorLine = { line in
                if let update = GitProgress.parse(line) { progress(update) }
            }
        }

        let output = try await ProcessExecution.run(
            executableURL: executableURL,
            arguments: fullArguments,
            workingDirectory: workingDirectory,
            environment: environment,
            input: input,
            onStandardErrorLine: onStandardErrorLine
        )

        observer?(GitCommandRecord(
            id: UUID(),
            arguments: arguments,
            startedAt: startedAt,
            duration: clock.now - start,
            exitCode: output.exitCode,
            standardError: output.errorText,
            isQuery: isQuery
        ))

        guard allowedExitCodes.contains(output.exitCode) else {
            throw GitError(arguments: arguments, exitCode: output.exitCode,
                           standardError: output.errorText, standardOutput: output.text)
        }
        return output
    }

    private static func globalOptions(isQuery: Bool) -> [String] {
        var options = [
            "-c", "core.quotepath=false",
            "-c", "color.ui=false",
            "-c", "core.pager=cat",
            // Security: a repository's config can name a program to run as its file-system monitor,
            // and git runs it on every `status`. GitDesk runs status as soon as a repository opens,
            // so it never uses a configured fsmonitor.
            "-c", "core.fsmonitor=false",
            // Never allow the `ext::` transport (runs arbitrary commands), even if config allows it.
            "-c", "protocol.ext.allow=never",
        ]
        if isQuery { options.insert("--no-optional-locks", at: 0) }
        return options
    }

    /// Extra environment set by the app at launch (credential prompts, preferred settings).
    private static let extraEnvironment = Mutex<[String: String]>([:])

    /// Adds variables to every git process from now on (e.g. `GIT_ASKPASS`).
    public static func setAdditionalEnvironment(_ variables: [String: String]) {
        extraEnvironment.withLock { $0 = variables }
    }

    static var additionalEnvironment: [String: String] { extraEnvironment.withLock { $0 } }

    /// Environment for every git process. Computed once.
    private static let environment: [String: String] = {
        var env = ProcessInfo.processInfo.environment
        // Never block waiting for a username/password on a terminal that doesn't exist.
        env["GIT_TERMINAL_PROMPT"] = "0"
        // Never open an editor or a pager.
        env["GIT_EDITOR"] = "true"
        env["GIT_PAGER"] = "cat"
        env["PAGER"] = "cat"
        // Paths are always literal (a file named `*.txt` must not act as a glob).
        env["GIT_LITERAL_PATHSPECS"] = "1"
        // English, UTF-8 messages so error translation can match them.
        env["LC_ALL"] = "en_US.UTF-8"
        // Apps launched from Finder get a minimal PATH; hooks and git-lfs live in Homebrew.
        let extraPaths = ["/opt/homebrew/bin", "/usr/local/bin"]
        let current = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        let missing = extraPaths.filter { !current.split(separator: ":").contains(Substring($0)) }
        env["PATH"] = ([current] + missing).joined(separator: ":")
        return env
    }()
}

// MARK: - Process execution

/// Bridges `Process` (callback-based) to async/await without blocking a thread while git runs.
enum ProcessExecution {
    static func run(
        executableURL: URL,
        arguments: [String],
        workingDirectory: URL,
        environment: [String: String],
        input: Data?,
        onStandardErrorLine: (@Sendable (String) -> Void)? = nil
    ) async throws -> GitOutput {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        process.currentDirectoryURL = workingDirectory
        process.environment = environment

        let stdout = Pipe()
        let stderr = Pipe()
        let stdin = input.map { _ in Pipe() }
        process.standardOutput = stdout
        process.standardError = stderr
        process.standardInput = stdin ?? FileHandle.nullDevice

        let state = ExecutionState(process: process)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<GitOutput, Error>) in
                state.setContinuation(continuation)

                stdout.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        state.finishStream(.stdout)
                    } else {
                        state.append(chunk, to: .stdout)
                    }
                }
                stderr.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        state.finishStream(.stderr)
                    } else {
                        state.append(chunk, to: .stderr)
                        // Progress lines end in "\r" (same line updated) or "\n".
                        if let onStandardErrorLine {
                            String(decoding: chunk, as: UTF8.self)
                                .split(whereSeparator: { $0 == "\r" || $0 == "\n" || $0 == "\r\n" })
                                .forEach { onStandardErrorLine(String($0)) }
                        }
                    }
                }
                process.terminationHandler = { finished in
                    state.finishProcess(exitCode: finished.terminationStatus)
                }

                do {
                    try process.run()
                } catch {
                    stdout.fileHandleForReading.readabilityHandler = nil
                    stderr.fileHandleForReading.readabilityHandler = nil
                    state.fail(error)
                    return
                }
                state.markLaunched()

                if let input, let stdin {
                    let writer = stdin.fileHandleForWriting
                    // Low-level pipe interop: a large write blocks until git reads it, so it must not
                    // run on a Swift concurrency thread. A global queue is the right tool here.
                    DispatchQueue.global(qos: .userInitiated).async {
                        try? writer.write(contentsOf: input)
                        try? writer.close()
                    }
                }
            }
        } onCancel: {
            state.cancel()
        }
    }
}

/// Shared between the pipe handlers, the termination handler and the cancellation handler.
/// All mutable state is behind `storage` (a `Mutex`); `process` is only touched to terminate it,
/// which `Process` allows from any thread once launched.
private final class ExecutionState: Sendable {
    enum Stream { case stdout, stderr }

    private struct Storage {
        var stdout = Data()
        var stderr = Data()
        var stdoutClosed = false
        var stderrClosed = false
        var exitCode: Int32?
        var launched = false
        var cancelled = false
        var finished = false
        var continuation: CheckedContinuation<GitOutput, Error>?
    }

    private let storage = Mutex(Storage())
    private let process: Process

    init(process: Process) { self.process = process }

    func setContinuation(_ continuation: CheckedContinuation<GitOutput, Error>) {
        storage.withLock { $0.continuation = continuation }
    }

    func append(_ data: Data, to stream: Stream) {
        storage.withLock {
            switch stream {
            case .stdout: $0.stdout.append(data)
            case .stderr: $0.stderr.append(data)
            }
        }
    }

    func finishStream(_ stream: Stream) {
        complete {
            switch stream {
            case .stdout: $0.stdoutClosed = true
            case .stderr: $0.stderrClosed = true
            }
        }
    }

    func finishProcess(exitCode: Int32) {
        complete { $0.exitCode = exitCode }
        // A grandchild (a hook, an ssh ControlMaster, `!sleep` aliases…) can inherit the pipes and keep
        // them open long after git exited, so EOF may never come. Everything git itself wrote is already
        // in the pipe buffer, so give the readers a short grace period, then finish without EOF.
        // Low-level interop timer: GCD is used deliberately (no Swift task to hang onto here).
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .milliseconds(250)) { [self] in
            complete {
                $0.stdoutClosed = true
                $0.stderrClosed = true
            }
        }
    }

    func markLaunched() {
        let shouldTerminate = storage.withLock { storage -> Bool in
            storage.launched = true
            return storage.cancelled
        }
        if shouldTerminate { process.terminate() }
    }

    func cancel() {
        let shouldTerminate = storage.withLock { storage -> Bool in
            storage.cancelled = true
            return storage.launched && !storage.finished
        }
        if shouldTerminate { process.terminate() }
    }

    func fail(_ error: Error) {
        let continuation = storage.withLock { storage -> CheckedContinuation<GitOutput, Error>? in
            guard !storage.finished else { return nil }
            storage.finished = true
            defer { storage.continuation = nil }
            return storage.continuation
        }
        continuation?.resume(throwing: error)
    }

    /// Applies `update`, then resumes the continuation exactly once when both pipes are closed
    /// and the process has exited.
    private func complete(_ update: (inout Storage) -> Void) {
        let result = storage.withLock { storage -> (CheckedContinuation<GitOutput, Error>, Result<GitOutput, Error>)? in
            update(&storage)
            guard !storage.finished,
                  storage.stdoutClosed, storage.stderrClosed,
                  let exitCode = storage.exitCode,
                  let continuation = storage.continuation
            else { return nil }
            storage.finished = true
            storage.continuation = nil
            if storage.cancelled { return (continuation, .failure(CancellationError())) }
            return (continuation, .success(GitOutput(
                standardOutput: storage.stdout, standardError: storage.stderr, exitCode: exitCode)))
        }
        if let (continuation, outcome) = result { continuation.resume(with: outcome) }
    }
}
