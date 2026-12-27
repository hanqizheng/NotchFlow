import Darwin
import Foundation

public enum UnixSocketError: Error, LocalizedError, Sendable {
    case socketPathTooLong(String)
    case socketCreationFailed(Int32)
    case connectFailed(path: String, errno: Int32)
    case writeFailed(Int32)
    case readFailed(Int32)
    case serverError(String, code: String? = nil)
    case emptyResponse
    case lineTooLong

    public var errorDescription: String? {
        switch self {
        case .socketPathTooLong(let path):
            return "Unix socket path exceeds sockaddr_un limit: \(path)"
        case .socketCreationFailed(let code):
            return "Failed to create AF_UNIX socket: \(String(cString: strerror(code)))"
        case .connectFailed(let path, let code):
            return "Cannot connect to NotchFlow at \(path): \(String(cString: strerror(code)))"
        case .writeFailed(let code):
            return "Failed to write to socket: \(String(cString: strerror(code)))"
        case .readFailed(let code):
            return "Failed to read from socket: \(String(cString: strerror(code)))"
        case .serverError(let message, _):
            return "NotchFlow rejected request: \(message)"
        case .lineTooLong:
            return "IPC line exceeds \(NotchFlowIPC.maxLineBytes) bytes"
        case .emptyResponse:
            return "NotchFlow closed the connection without responding"
        }
    }

    func isUnknownWorkflow(_ id: String) -> Bool {
        guard case .serverError(let message, let code) = self else { return false }
        if let code { return code == IPCResponse.unknownWorkflowCode }
        // Original v2 listeners sent only a message. Match the precise ID, never a prefix.
        return message == IPCResponse.unknownWorkflow(id).error
    }
}

public final class UnixSocketClient: @unchecked Sendable {
    public let socketPath: String
    private let lock = NSLock()
    private var fd: Int32 = -1
    private var unread = Data()
    private var skippedReplies = 0

    public init(socketPath: String = NotchFlowIPC.defaultSocketPath) {
        self.socketPath = socketPath
    }

    deinit {
        disconnect()
    }

    public func connect(timeoutSeconds: Double = 2.0) throws {
        try lock.withLock { try connectLocked(timeoutSeconds: timeoutSeconds) }
    }

    private func connectLocked(timeoutSeconds: Double = 2.0) throws {
        if fd >= 0 { return }
        guard timeoutSeconds.isFinite, timeoutSeconds >= 0, timeoutSeconds < Double(Int.max) else {
            throw UnixSocketError.connectFailed(path: socketPath, errno: EINVAL)
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8CString)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard !socketPath.isEmpty, !socketPath.utf8.contains(0), pathBytes.count <= maxLen else {
            throw UnixSocketError.socketPathTooLong(socketPath)
        }

        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (index, byte) in pathBytes.enumerated() {
                raw[index] = UInt8(bitPattern: byte)
            }
        }

        let sock = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard sock >= 0 else {
            throw UnixSocketError.socketCreationFailed(errno)
        }

        var noSigPipe: Int32 = 1
        _ = setsockopt(sock, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var tv = timeval(
            tv_sec: Int(timeoutSeconds),
            tv_usec: __darwin_suseconds_t((timeoutSeconds - floor(timeoutSeconds)) * 1_000_000)
        )
        _ = setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        _ = setsockopt(sock, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let res = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(sock, sockPtr, addrLen)
            }
        }
        guard res == 0 else {
            let err = errno
            Darwin.close(sock)
            throw UnixSocketError.connectFailed(path: socketPath, errno: err)
        }

        self.fd = sock
    }

    public func disconnect() {
        lock.withLock { disconnectLocked() }
    }

    private func disconnectLocked() {
        unread.removeAll()
        skippedReplies = 0
        if fd >= 0 {
            Darwin.close(fd)
            fd = -1
        }
    }

    @discardableResult
    public func send(_ request: IPCRequest, awaitReply: Bool = true) throws -> IPCResponse? {
        let line = try NDJSONCodec.encodeLine(request)
        guard line.count - 1 <= NotchFlowIPC.maxLineBytes else { throw UnixSocketError.lineTooLong }
        return try lock.withLock {
            try connectLocked()
            let response: IPCResponse
            do {
                // Every request has one reply on the wire, even if its caller didn't wait.
                if awaitReply {
                    while skippedReplies > 0 {
                        _ = try readLine()
                        skippedReplies -= 1
                    }
                }
                try writeAll(line)
                guard awaitReply else {
                    skippedReplies += 1
                    return nil
                }
                response = try NDJSONCodec.decodeLine(IPCResponse.self, from: readLine())
            } catch {
                // A late or partial response must never be consumed by a later request.
                disconnectLocked()
                throw error
            }
            guard response.ok else {
                throw UnixSocketError.serverError(response.error ?? "unknown error", code: response.errorCode)
            }
            return response
        }
    }

    @discardableResult
    public static func sendOnce(
        _ request: IPCRequest,
        socketPath: String = NotchFlowIPC.defaultSocketPath,
        awaitReply: Bool = true
    ) throws -> IPCResponse? {
        let client = UnixSocketClient(socketPath: socketPath)
        defer { client.disconnect() }
        return try client.send(request, awaitReply: awaitReply)
    }

    private func writeAll(_ data: Data) throws {
        try data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var totalWritten = 0
            while totalWritten < data.count {
                let written = Darwin.write(fd, base.advanced(by: totalWritten), data.count - totalWritten)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw UnixSocketError.writeFailed(errno)
                }
                guard written > 0 else { throw UnixSocketError.writeFailed(EPIPE) }
                totalWritten += written
            }
        }
    }

    private func readLine() throws -> Data {
        var chunk = [UInt8](repeating: 0, count: 4096)
        var scanned = unread.startIndex
        while true {
            if let newline = unread[scanned...].firstIndex(of: 0x0A) {
                guard newline - unread.startIndex <= NotchFlowIPC.maxLineBytes else { throw UnixSocketError.lineTooLong }
                let line = Data(unread[..<newline])
                unread.removeSubrange(...newline)
                return line
            }
            guard unread.count <= NotchFlowIPC.maxLineBytes else { throw UnixSocketError.lineTooLong }
            scanned = unread.endIndex
            let count = Darwin.read(fd, &chunk, chunk.count)
            if count < 0 {
                if errno == EINTR { continue }
                throw UnixSocketError.readFailed(errno)
            }
            guard count > 0 else { throw UnixSocketError.emptyResponse }
            unread.append(contentsOf: chunk[..<count])
        }
    }
}
