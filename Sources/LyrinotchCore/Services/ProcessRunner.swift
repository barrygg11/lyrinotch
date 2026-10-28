import Darwin
import Foundation

/// Result from a short-lived child process.
public struct ProcessResult: Sendable, Equatable {
    public var exitCode: Int32
    public var stdout: String
    public var stderr: String

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

public enum ProcessRunnerError: Error, Sendable, LocalizedError, Equatable {
    case timedOut(seconds: TimeInterval)
    case launchFailed(String)
    case outputTooLarge(maximumBytes: Int)

    public var errorDescription: String? {
        switch self {
        case .timedOut(let seconds):
            return "Process timed out after \(String(format: "%.1f", seconds)) seconds"
        case .launchFailed(let message):
            return message
        case .outputTooLarge(let maximumBytes):
            return "Process output exceeds the \(maximumBytes)-byte limit"
        }
    }
}

/// Runs Foundation `Process` without blocking an actor, drains both pipes while
/// the child is alive, and terminates the child on timeout or task cancellation.
public enum ProcessRunner {
    public static func run(
        executableURL: URL,
        arguments: [String],
        timeout: TimeInterval,
        maximumOutputBytes: Int = 4 * 1_048_576
    ) async throws -> ProcessResult {
        let state = ProcessState()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: runBlocking(
                        executableURL: executableURL,
                        arguments: arguments,
                        timeout: max(0.1, timeout),
                        maximumOutputBytes: max(0, maximumOutputBytes),
                        state: state
                    ))
                }
            }
        } onCancel: {
            state.cancel()
        }
    }

    private static func runBlocking(
        executableURL: URL,
        arguments: [String],
        timeout: TimeInterval,
        maximumOutputBytes: Int,
        state: ProcessState
    ) -> Result<ProcessResult, Error> {
        if state.isCancelled {
            return .failure(CancellationError())
        }

        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            return .failure(ProcessRunnerError.launchFailed(error.localizedDescription))
        }
        state.install(process)

        let output = ProcessOutputBuffer(maximumBytes: maximumOutputBytes)
        let readers = DispatchGroup()
        readers.enter()
        DispatchQueue.global(qos: .utility).async {
            output.drain(stdoutPipe.fileHandleForReading, isStandardError: false)
            readers.leave()
        }
        readers.enter()
        DispatchQueue.global(qos: .utility).async {
            output.drain(stderrPipe.fileHandleForReading, isStandardError: true)
            readers.leave()
        }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning, Date() < deadline, !state.isCancelled,
              !output.exceededLimit, !output.readFailed {
            Thread.sleep(forTimeInterval: 0.02)
        }

        let cancelled = state.isCancelled
        let timedOut = process.isRunning && !cancelled && !output.exceededLimit && !output.readFailed
        if process.isRunning {
            process.terminate()
            let terminationDeadline = Date().addingTimeInterval(0.5)
            while process.isRunning, Date() < terminationDeadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
            if process.isRunning {
                process.interrupt()
            }
            let killDeadline = Date().addingTimeInterval(0.5)
            while process.isRunning, Date() < killDeadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }
        process.waitUntilExit()
        readers.wait()
        state.finish()

        if cancelled {
            return .failure(CancellationError())
        }
        if output.exceededLimit {
            return .failure(ProcessRunnerError.outputTooLarge(maximumBytes: maximumOutputBytes))
        }
        if output.readFailed {
            return .failure(ProcessRunnerError.launchFailed("Could not read process output"))
        }
        if timedOut {
            return .failure(ProcessRunnerError.timedOut(seconds: timeout))
        }

        return .success(ProcessResult(
            exitCode: process.terminationStatus,
            stdout: output.standardOutput,
            stderr: output.standardError
        ))
    }
}

private final class ProcessState: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    var isCancelled: Bool {
        lock.withLock { cancelled }
    }

    func install(_ process: Process) {
        let shouldTerminate = lock.withLock { () -> Bool in
            self.process = process
            return cancelled
        }
        if shouldTerminate, process.isRunning {
            process.terminate()
        }
    }

    func cancel() {
        let running = lock.withLock { () -> Process? in
            cancelled = true
            return process
        }
        if let running, running.isRunning {
            running.terminate()
        }
    }

    func finish() {
        lock.withLock { process = nil }
    }
}

private final class ProcessOutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private let maximumBytes: Int
    private var stdout = Data()
    private var stderr = Data()
    private var overflowed = false
    private var failed = false

    init(maximumBytes: Int) {
        self.maximumBytes = maximumBytes
    }

    func drain(_ handle: FileHandle, isStandardError: Bool) {
        // Keep draining after overflow until termination, so neither pipe can
        // block the child. Never retain more than the combined byte budget.
        while true {
            let data: Data
            do {
                data = try handle.read(upToCount: 4_096) ?? Data()
            } catch {
                lock.withLock { failed = true }
                return
            }
            guard !data.isEmpty else { return }
            lock.withLock {
                let remaining = maximumBytes - stdout.count - stderr.count
                if isStandardError {
                    stderr.append(data.prefix(remaining))
                } else {
                    stdout.append(data.prefix(remaining))
                }
                if data.count > remaining { overflowed = true }
            }
        }
    }

    var exceededLimit: Bool { lock.withLock { overflowed } }
    var readFailed: Bool { lock.withLock { failed } }
    var standardOutput: String { lock.withLock { String(data: stdout, encoding: .utf8) ?? "" } }
    var standardError: String { lock.withLock { String(data: stderr, encoding: .utf8) ?? "" } }
}
