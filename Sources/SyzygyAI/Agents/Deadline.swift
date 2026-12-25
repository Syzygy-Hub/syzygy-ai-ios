import Foundation

/// Runs `operation` and returns as soon as it finishes, the deadline passes or the caller is
/// cancelled, even if the operation ignores cancellation.
func withDeadline<T: Sendable>(
    milliseconds: Int?,
    onTimeout: AIError,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    let race = DeadlineRace<T>()
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
            guard race.install(continuation) else { return }
            race.add(Task {
                do {
                    race.finish(.success(try await operation()))
                } catch {
                    race.finish(.failure(error))
                }
            })
            guard let milliseconds else { return }
            race.add(Task {
                try? await Task.sleep(for: .milliseconds(max(0, milliseconds)))
                if !Task.isCancelled { race.finish(.failure(onTimeout)) }
            })
        }
    } onCancel: {
        race.finish(.failure(CancellationError()))
    }
}

/// Resumes one continuation exactly once. All state is guarded by `lock`.
private final class DeadlineRace<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var result: Result<T, Error>?
    private var tasks: [Task<Void, Never>] = []

    /// Returns `false` if the race was already over, after resuming the continuation.
    func install(_ continuation: CheckedContinuation<T, Error>) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let result {
            continuation.resume(with: result)
            return false
        }
        self.continuation = continuation
        return true
    }

    func add(_ task: Task<Void, Never>) {
        lock.lock()
        defer { lock.unlock() }
        if result == nil {
            tasks.append(task)
        } else {
            task.cancel()
        }
    }

    func finish(_ outcome: Result<T, Error>) {
        lock.lock()
        guard result == nil else {
            lock.unlock()
            return
        }
        result = outcome
        let waiting = continuation
        let running = tasks
        continuation = nil
        tasks = []
        lock.unlock()
        running.forEach { $0.cancel() }
        waiting?.resume(with: outcome)
    }
}
