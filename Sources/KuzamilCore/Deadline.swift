import Foundation

/// `work`'s value, or nil if it takes longer than `timeout`. Doesn't wait for `work` to notice its
/// cancellation: a `rex` call or a browser read that hangs can't hold the caller up.
func withDeadline<T: Sendable>(
    _ timeout: Duration, _ work: @escaping @Sendable () async -> T?
) async -> T? {
    let once = ResumeOnce<T?>()
    return await withCheckedContinuation { continuation in
        let worker = Task {
            let value = await work()
            once.resume(continuation, returning: value)
        }
        Task {
            try? await Task.sleep(for: timeout)
            worker.cancel()
            once.resume(continuation, returning: nil)
        }
    }
}

/// Resumes a continuation the first time only.
private final class ResumeOnce<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var resumed = false

    func resume(_ continuation: CheckedContinuation<T, Never>, returning value: T) {
        let first = lock.withLock {
            defer { resumed = true }
            return !resumed
        }
        if first { continuation.resume(returning: value) }
    }
}
