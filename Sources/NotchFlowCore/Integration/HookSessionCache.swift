import Darwin
import Foundation

/// The reducer and maintenance share a lock separate from the atomically replaced JSON.
struct HookSessionLock {
    let fd: Int32
    let path: String

    init?(file: URL, wait: Bool) {
        path = file.deletingLastPathComponent().appendingPathComponent("." + file.lastPathComponent + ".lock").path
        while true {
            let descriptor = open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0o600)
            guard descriptor >= 0 else { return nil }
            var info = stat()
            guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  info.st_uid == geteuid(), info.st_size == 0 else {
                close(descriptor)
                return nil
            }
            while flock(descriptor, wait ? LOCK_EX : LOCK_EX | LOCK_NB) != 0 {
                if errno != EINTR { close(descriptor); return nil }
            }
            // Cleanup may have removed the old sidecar while this writer waited.
            if Self.matches(descriptor, path) {
                fd = descriptor
                return
            }
            close(descriptor)
            if !wait { return nil }
        }
    }

    private static func matches(_ descriptor: Int32, _ path: String) -> Bool {
        var held = stat()
        var current = stat()
        return fstat(descriptor, &held) == 0 && lstat(path, &current) == 0
            && held.st_ino == current.st_ino && held.st_dev == current.st_dev
    }

    func release(removing: Bool = false) {
        if removing && Self.matches(fd, path) { unlink(path) }
        close(fd)
    }
}

public enum HookSessionCache {
    /// Keep the newest inactive entries for up to 30 days. Never expire live turns.
    @discardableResult
    public static func prune(in directory: URL = HookBridgeProcessor.defaultStateDir, now: Date = Date(),
                             maxAge: TimeInterval = 30 * 86400, maxInactive: Int = 500) throws -> Int {
        var dirInfo = stat()
        guard lstat(directory.path, &dirInfo) == 0 else {
            if errno == ENOENT { return 0 }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard dirInfo.st_mode & S_IFMT == S_IFDIR, dirInfo.st_uid == geteuid() else {
            throw POSIXError(.EPERM)
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        let candidates = names.compactMap { name -> (file: URL, date: Date)? in
            guard name.hasSuffix(".json"), AgentAdapterRegistry.isAdapterWorkflowId(name) else { return nil }
            let file = directory.appendingPathComponent(name)
            guard let date = modified(file) else { return nil }
            return (file, date)
        }.sorted { $0.date == $1.date ? $0.file.path < $1.file.path : $0.date > $1.date }

        var kept = 0
        var removed = 0
        let cutoff = now.addingTimeInterval(-maxAge)
        for (file, date) in candidates {
            if candidates.count <= maxInactive && date > cutoff { continue }
            guard let state = inactive(file), modified(file) == date else { continue }
            if kept < maxInactive && date > cutoff {
                kept += 1
                continue
            }
            guard let lock = HookSessionLock(file: file, wait: false) else { continue }
            var deleted = false
            defer { lock.release(removing: deleted) }
            guard modified(file) == date, inactive(file) == state else { continue }
            if unlink(file.path) == 0 {
                deleted = true
                removed += 1
            }
        }
        return removed
    }

    private static func modified(_ file: URL) -> Date? {
        var info = stat()
        guard lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == geteuid(), info.st_nlink == 1 else { return nil }
        return Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9)
    }

    private static func inactive(_ file: URL) -> HookBridgeSessionState? {
        guard let data = try? Data(contentsOf: file),
              let state = try? JSONDecoder().decode(HookBridgeSessionState.self, from: data),
              !state.started, state.lastStatus?.isTerminal != false,
              let brand = AgentAdapterRegistry.allAdapters.first(where: {
                  file.lastPathComponent.hasPrefix($0.brand.rawValue + "-")
              })?.brand else { return nil }
        let stem = file.deletingPathExtension().lastPathComponent
        if let nativeID = state.nativeSessionId {
            let key = brand.rawValue + "-" + nativeID
            guard HookBridgeProcessor.stateURL(for: key, in: file.deletingLastPathComponent()) == file else { return nil }
        } else {
            let legacy = String(stem.prefix(brand.rawValue.count + 1 + 16))
            guard state.workflowId == stem || state.workflowId == legacy else { return nil }
        }
        return state
    }
}
