import Foundation
import MLX

/// Lets only one piece of MLX work (the storyteller, a narrator sentence, a listening pass,
/// loading a model) use the GPU at a time. Running two at once can stall or crash the app.
/// Voice and listening work jumps the queue, so the narrator never waits behind a memory pass.
actor MLXGate {
    static let shared = MLXGate()

    private var held = false
    /// While the app is not in the foreground, iOS refuses GPU work and MLX would crash, so the
    /// gate hands out no turns until it comes back.
    private var paused = false
    private final class UrgentCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var any: Bool { lock.withLock { count > 0 } }
        func set(_ n: Int) { lock.withLock { count = n } }
    }

    private var waiters: [(CheckedContinuation<Void, Never>, String, Bool)] = []
    private let urgentTracker = UrgentCounter()

    /// Fast lock-protected check (zero actor hops) for whether an urgent GPU job like Kokoro is waiting.
    nonisolated var hasUrgentWaiter: Bool {
        urgentTracker.any
    }

    private func syncUrgentCount() {
        urgentTracker.set(waiters.reduce(0) { $0 + ($1.2 ? 1 : 0) })
    }

    /// What holds the gate now and since when, so a waiting voice can say what it is waiting for.
    private(set) var holder: String?
    private(set) var heldSince: Date?

    func acquire(urgent: Bool = false, label: String = "the storyteller") async {
        if !held && !paused { held = true; holder = label; heldSince = .now; return }
        await withCheckedContinuation { c in
            if urgent {
                let insertIdx = waiters.firstIndex(where: { !$0.2 }) ?? waiters.endIndex
                waiters.insert((c, label, true), at: insertIdx)
            } else {
                waiters.append((c, label, false))
            }
            syncUrgentCount()
        }
    }

    /// Briefly yields the GPU between storyteller tokens when an urgent job (e.g., Kokoro synthesizing
    /// a finished paragraph) is waiting, then re-acquires the gate cleanly once urgent jobs finish.
    func yieldToUrgentIfNeeded(label: String = "the storyteller") async {
        guard held, !paused, waiters.contains(where: \.2) else { return }
        release()
        await acquire(urgent: false, label: label)
    }

    /// "the storyteller (for 12 s)", or nil when the gate is free.
    func status() -> String? {
        guard held, let holder else { return nil }
        let s = heldSince.map { Int(Date.now.timeIntervalSince($0)) } ?? 0
        return "\(holder), busy for \(s) s"
    }

    /// Runs `body` while holding the gate. The work itself runs off the main thread.
    nonisolated func run<T: Sendable>(urgent: Bool = false, label: String = "the storyteller", _ body: @escaping @Sendable () async throws -> T) async throws -> T {
        await acquire(urgent: urgent, label: label)
        do {
            // Always on the same thread: MLX keeps its GPU streams and command encoders per thread,
            // so a voice that made speech on one thread could crash when asked again on another.
            let v = try await Task.detached(executorPreference: MLXThread.shared, priority: .userInitiated) { try await body() }.value
            await release()
            return v
        } catch {
            await release()
            throw error
        }
    }

    /// The app is leaving the foreground: no new GPU work until `resume()`.
    func pause() { paused = true }

    /// Back in the foreground: the next waiting job gets its turn.
    func resume() {
        paused = false
        guard !held, !waiters.isEmpty else { return }
        let (c, label, _) = waiters.removeFirst()
        syncUrgentCount()
        held = true; holder = label; heldSince = .now
        c.resume()
    }

    func release() {
        if waiters.isEmpty || paused {
            held = false; holder = nil; heldSince = nil
        } else {
            let (c, label, _) = waiters.removeFirst()
            syncUrgentCount()
            holder = label; heldSince = .now
            c.resume()
        }
    }
}

/// One long-lived thread that runs every gated piece of MLX work.
final class MLXThread: TaskExecutor, @unchecked Sendable {
    static let shared = MLXThread()

    private let lock = NSLock()
    private let ready = DispatchSemaphore(value: 0)
    private var jobs: [UnownedJob] = []

    private init() {
        let thread = Thread { [unowned self] in self.loop() }
        thread.name = "Phonodeck MLX"
        thread.qualityOfService = .userInitiated
        thread.stackSize = 8 << 20
        thread.start()
    }

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        lock.withLock { jobs.append(job) }
        ready.signal()
    }

    private func loop() {
        while true {
            ready.wait()
            guard let job = lock.withLock({ jobs.isEmpty ? nil : jobs.removeFirst() }) else { continue }
            job.runSynchronously(on: asUnownedTaskExecutor())
        }
    }
}

/// Carries a model object into background work. The gate makes sure only one task uses it at a time.
struct Unchecked<T>: @unchecked Sendable { let value: T }

/// Remembers the last MLX failure that would close the app, so the next launch can say what it was.
/// MLX reports some failures from outside the task that started the work, where `withError` can't
/// catch them; those still end the app, but the reason is no longer lost.
enum MLXCrashRecorder {
    static let key = "lastMLXError"

    static func install() {
        setErrorHandler({ message, _ in
            let text = message.map { String(cString: $0) } ?? "unknown MLX error"
            UserDefaults.standard.set(text, forKey: MLXCrashRecorder.key)
            UserDefaults.standard.synchronize()
            NSLog("Phonodeck MLX error: %@", text)
            fatalError(text)
        })
    }

    /// The failure from last time, if there was one. Reading it clears it.
    static func takeLast() -> String? {
        let text = UserDefaults.standard.string(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
        return text
    }
}

/// Whether the app is in the foreground, readable from any thread. Work that runs on the GPU
/// checks it between steps and stops when the app leaves the foreground, because iOS refuses GPU
/// work from the background ("Insufficient Permission") and MLX turns that into a crash.
final class AppActivity: @unchecked Sendable {
    static let shared = AppActivity()
    private let lock = NSLock()
    private var away = false

    var inBackground: Bool {
        get { lock.withLock { away } }
        set { lock.withLock { away = newValue } }
    }

    /// Called when the app leaves or returns to the foreground (inactive counts as leaving).
    func set(foreground: Bool) {
        inBackground = !foreground
        Task { if foreground { await MLXGate.shared.resume() } else { await MLXGate.shared.pause() } }
    }
}
