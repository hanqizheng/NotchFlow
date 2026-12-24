import Darwin
import Foundation

/// A missing config may be created. An unreadable, malformed or concurrently
/// modified config must never be treated as an empty one.
struct IntegrationFile {
    let url: URL
    private let original: Data?
    private let isLink: Bool

    init(_ path: String) throws {
        let source = URL(fileURLWithPath: path)
        var info = stat()
        guard lstat(path, &info) == 0 else {
            guard errno == ENOENT else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            url = source
            original = nil
            isLink = false
            return
        }
        isLink = info.st_mode & S_IFMT == S_IFLNK
        url = isLink ? source.resolvingSymlinksInPath() : source
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            throw CocoaError(.fileReadUnsupportedScheme, userInfo: [NSFilePathErrorKey: path])
        }
        original = try Data(contentsOf: url)
    }

    func invalidFormat() -> CocoaError {
        CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path])
    }

    func json() throws -> [String: Any] {
        guard let original else { return [:] }
        guard let root = try JSONSerialization.jsonObject(with: original) as? [String: Any] else {
            throw invalidFormat()
        }
        return root
    }

    func text() throws -> String? {
        guard let original else { return nil }
        guard let value = String(data: original, encoding: .utf8) else { throw invalidFormat() }
        return value
    }

    func writeJSON(_ root: [String: Any], deleteIfEmpty: Bool = false) throws {
        if deleteIfEmpty && root.isEmpty && !isLink {
            try delete()
        } else {
            try write(JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]))
        }
    }

    func write(_ data: Data) throws {
        if data == original { return }
        if original == nil {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .withoutOverwriting)
        } else {
            try checkUnchanged()
            try data.write(to: url, options: .atomic)
        }
    }

    func delete() throws {
        guard original != nil else { return }
        guard !isLink else { throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: url.path]) }
        try checkUnchanged()
        guard unlink(url.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    private func checkUnchanged() throws {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              try Data(contentsOf: url) == original else {
            throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: url.path])
        }
    }
}
