import Foundation

/// File checks with a time limit. A frozen network share blocks its caller inside the kernel, where it
/// can't be cancelled, so each check runs on its own thread that is abandoned when time runs out.
final class FileProbe: @unchecked Sendable {
    enum Kind { case missing, file, directory }

    static let shared = FileProbe()

    private let timeout: TimeInterval
    private let check: (String) -> Kind
    private let lock = NSLock()
    /// Volumes with an abandoned check still blocked, so later lookups fail fast. Clears on recovery.
    private var frozen: [String: Int] = [:]

    init(timeout: TimeInterval = 8, check: @escaping (String) -> Kind = FileProbe.stat) {
        self.timeout = timeout
        self.check = check
    }

    static func stat(_ path: String) -> Kind {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else { return .missing }
        return isDir.boolValue ? .directory : .file
    }

    /// nil when `volume` did not answer in time.
    func kind(of path: String, volume: String) -> Kind? {
        if lock.withLock({ frozen[volume] != nil }) { return nil }

        final class Job { var result: Kind?; var abandoned = false }
        let job = Job()
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread { [self] in
            let result = check(path)
            lock.withLock {
                job.result = result
                if job.abandoned {
                    let left = (frozen[volume] ?? 1) - 1
                    frozen[volume] = left > 0 ? left : nil
                }
            }
            done.signal()
        }
        _ = done.wait(timeout: .now() + timeout)
        return lock.withLock {
            if job.result == nil {
                job.abandoned = true
                frozen[volume, default: 0] += 1
            }
            return job.result
        }
    }
}
