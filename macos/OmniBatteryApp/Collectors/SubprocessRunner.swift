import Darwin
import Foundation

/// Outcome of an asynchronous, timeout-guarded external subprocess execution.
public struct SubprocessResult: Sendable, Equatable {
    /// POSIX exit status of the child process (`0` on success, `-1` on timeout, cancellation, or launch failure).
    public let terminationStatus: Int32
    /// Raw UTF-8/binary payload captured from the child process's `stdout`.
    public let stdout: Data
    /// `true` when the child process exceeded the configured watchdog deadline and was terminated.
    public let timedOut: Bool

    /// Creates a new subprocess execution result.
    ///
    /// - Parameters:
    ///   - terminationStatus: Child process exit status code.
    ///   - stdout: Captured standard output bytes.
    ///   - timedOut: Whether termination was forced by the watchdog timer.
    public init(terminationStatus: Int32, stdout: Data, timedOut: Bool) {
        self.terminationStatus = terminationStatus
        self.stdout = stdout
        self.timedOut = timedOut
    }
}

/// Non-blocking asynchronous subprocess executor with a hard watchdog deadline (`<= 3.0s`).
///
/// Designed for Swift 6 Strict Concurrency: never blocks `@MainActor` or the Swift cooperative
/// thread pool with `Process.waitUntilExit()`, drains `stdout` exclusively on a single serial
/// reader queue via throwing `FileHandle.read(upToCount:)` (preventing pipe deadlocks and
/// `NSFileHandleOperationException`), and sends `SIGTERM` followed by `SIGKILL` on timeout or
/// Swift `Task` cancellation.
public enum SubprocessRunner {
    /// Hard upper bound (`3.0` seconds) enforced on every subprocess watchdog deadline.
    public static let maximumTimeoutSeconds: TimeInterval = 3.0

    /// Executes an external executable asynchronously and captures its `stdout`.
    ///
    /// - Parameters:
    ///   - executableURL: Absolute file URL to the executable binary.
    ///   - arguments: Command-line arguments forwarded verbatim to the process.
    ///   - timeoutSeconds: Watchdog timeout in seconds; clamped to `0.1...3.0`.
    /// - Returns: A `SubprocessResult` containing exit status, captured `stdout`, and timeout flag.
    public static func run(
        executableURL: URL,
        arguments: [String],
        timeoutSeconds: TimeInterval = maximumTimeoutSeconds
    ) async -> SubprocessResult {
        let clampedTimeout = min(max(timeoutSeconds, 0.1), maximumTimeoutSeconds)
        let state = ExecutionState()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                state.start(
                    executableURL: executableURL,
                    arguments: arguments,
                    timeoutSeconds: clampedTimeout,
                    continuation: continuation
                )
            }
        } onCancel: {
            state.cancel()
        }
    }
}

// MARK: - Thread-Safe Execution State

private final class ExecutionState: @unchecked Sendable {
    private static let readChunkBytes = 65_536

    private let lock = NSLock()
    private let readQueue = DispatchQueue(label: "com.jingyao.omnibattery.subprocess.read", qos: .utility)
    private let watchdogQueue = DispatchQueue(label: "com.jingyao.omnibattery.subprocess.watchdog", qos: .utility)

    private var process: Process?
    private var hasLaunched = false
    private var stdoutBuffer = Data()
    private var stdoutEOF = false
    private var exitStatus: Int32?
    private var continuation: CheckedContinuation<SubprocessResult, Never>?
    private var timeoutItem: DispatchWorkItem?
    private var isFinished = false

    func start(
        executableURL: URL,
        arguments: [String],
        timeoutSeconds: TimeInterval,
        continuation: CheckedContinuation<SubprocessResult, Never>
    ) {
        let proc = Process()
        proc.executableURL = executableURL
        proc.arguments = arguments

        let stdoutPipe = Pipe()
        proc.standardOutput = stdoutPipe
        proc.standardError = FileHandle.nullDevice

        let reader = stdoutPipe.fileHandleForReading
        let writer = stdoutPipe.fileHandleForWriting

        lock.lock()
        if isFinished {
            lock.unlock()
            try? reader.close()
            try? writer.close()
            continuation.resume(returning: SubprocessResult(terminationStatus: -1, stdout: Data(), timedOut: false))
            return
        }
        self.process = proc
        self.continuation = continuation
        lock.unlock()

        proc.terminationHandler = { [weak self] terminated in
            self?.handleTermination(status: terminated.terminationStatus)
        }

        do {
            try proc.run()
            // Close the parent's copy of the write end so the child's exit delivers EOF promptly.
            try? writer.close()
        } catch {
            try? reader.close()
            try? writer.close()
            finish(result: SubprocessResult(terminationStatus: -1, stdout: Data(), timedOut: false))
            return
        }

        let watchdog = DispatchWorkItem { [weak self] in
            self?.terminateChild(timedOut: true)
        }

        lock.lock()
        self.hasLaunched = true
        if self.isFinished {
            // Cancellation raced with `proc.run()`: kill the newly spawned child immediately.
            self.process = nil
            lock.unlock()
            try? reader.close()
            terminateAndKill(proc)
            return
        }
        self.timeoutItem = watchdog
        lock.unlock()

        watchdogQueue.asyncAfter(deadline: .now() + timeoutSeconds, execute: watchdog)

        // Single owner of `reader`: drains stdout via catchable Swift `read(upToCount:)` and
        // closes `reader` exactly once on exit.
        readQueue.async {
            defer { try? reader.close() }
            while true {
                do {
                    guard let chunk = try reader.read(upToCount: Self.readChunkBytes), !chunk.isEmpty else {
                        break
                    }
                    self.appendStdout(chunk)
                } catch {
                    break
                }
            }
            self.handleStdoutEOF()
        }
    }

    func cancel() {
        terminateChild(timedOut: false)
    }

    private func appendStdout(_ chunk: Data) {
        lock.lock()
        if !isFinished {
            stdoutBuffer.append(chunk)
        }
        lock.unlock()
    }

    private func handleStdoutEOF() {
        lock.lock()
        stdoutEOF = true
        let readyStatus = exitStatus
        let data = stdoutBuffer
        let alreadyFinished = isFinished
        lock.unlock()

        if !alreadyFinished, let status = readyStatus {
            finish(result: SubprocessResult(terminationStatus: status, stdout: data, timedOut: false))
        }
    }

    private func handleTermination(status: Int32) {
        lock.lock()
        exitStatus = status
        let eof = stdoutEOF
        let data = stdoutBuffer
        let alreadyFinished = isFinished
        lock.unlock()

        if !alreadyFinished, eof {
            finish(result: SubprocessResult(terminationStatus: status, stdout: data, timedOut: false))
        }
    }

    private func terminateChild(timedOut: Bool) {
        lock.lock()
        if isFinished {
            lock.unlock()
            return
        }
        let procToKill = hasLaunched ? process : nil
        lock.unlock()

        finish(result: SubprocessResult(terminationStatus: -1, stdout: Data(), timedOut: timedOut))

        if let procToKill {
            terminateAndKill(procToKill)
        }
    }

    private func terminateAndKill(_ proc: Process) {
        guard proc.isRunning else { return }
        let pid = proc.processIdentifier
        proc.terminate()
        watchdogQueue.asyncAfter(deadline: .now() + 0.15) {
            if proc.isRunning && pid > 0 {
                _ = Darwin.kill(pid, SIGKILL)
            }
        }
    }

    private func finish(result: SubprocessResult) {
        lock.lock()
        guard !isFinished else {
            lock.unlock()
            return
        }
        isFinished = true
        let cont = self.continuation
        self.continuation = nil
        let watchdog = self.timeoutItem
        self.timeoutItem = nil
        self.process = nil
        lock.unlock()

        watchdog?.cancel()
        cont?.resume(returning: result)
    }
}
