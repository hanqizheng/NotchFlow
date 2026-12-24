import Darwin
import Foundation
import os

/// Only full discovery and native hook routing decode JSON. The timer can use
/// metadata cached by those paths to locate active child transcripts.
final class ClaudeSessionIndex: Sendable {
    typealias Session = ClaudeAdapter.SessionMeta
    private struct Entry: Sendable {
        let stamp: String
        let session: Session?
    }
    private let cache = OSAllocatedUnfairLock(initialState: [String: Entry]())

    private static func stamp(_ path: String) -> String? {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return "\(info.st_ino):\(info.st_mtimespec.tv_sec):\(info.st_mtimespec.tv_nsec):\(info.st_size)"
    }

    private func files(in directory: String, suffixes: [String]) -> [(name: String, path: String, stamp: String)] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
        return names.compactMap { name in
            guard !name.hasPrefix("."), suffixes.contains(where: { name.hasSuffix($0) }) else { return nil }
            let path = directory + "/" + name
            guard let stamp = Self.stamp(path) else { return nil }
            return (name, path, stamp)
        }
    }

    func sessions(homeDir: URL, read: (URL) throws -> Data = { try Data(contentsOf: $0) }) -> [pid_t: Session] {
        let files = files(in: homeDir.appendingPathComponent(".claude/sessions").path, suffixes: [".json"])
        let prior = cache.withLock { $0 }
        var next: [String: Entry] = [:]
        var sessions: [pid_t: Session] = [:]
        for file in files {
            let entry: Entry
            if let cached = prior[file.path], cached.stamp == file.stamp {
                entry = cached
            } else {
                guard let data = try? read(URL(fileURLWithPath: file.path)) else { continue }
                entry = Entry(stamp: file.stamp, session: try? JSONDecoder().decode(Session.self, from: data))
            }
            next[file.path] = entry
            if let session = entry.session { sessions[session.pid] = session }
        }
        cache.withLock { [next] in $0 = next }
        return sessions
    }

    func fingerprint(homeDir: URL) -> [String] {
        let sessions = files(in: homeDir.appendingPathComponent(".claude/sessions").path, suffixes: [".json"])
        let cached = cache.withLock { $0 }
        var result: [String] = []
        for file in sessions {
            result.append("\(file.name):\(file.stamp)")
            guard let entry = cached[file.path], entry.stamp == file.stamp,
                  let meta = entry.session, meta.status?.lowercased() == "busy",
                  !meta.isBackgroundWorker || meta.jobId != nil, let cwd = meta.cwd else { continue }
            let dir = ClaudeAdapter.subagentDirectory(cwd: cwd, sessionId: meta.sessionId, homeDir: homeDir)
            for child in files(in: dir.path, suffixes: [".meta.json", ".jsonl"]) {
                result.append("sub:\(file.name):\(child.name):\(child.stamp)")
            }
        }
        return result.sorted()
    }
}
