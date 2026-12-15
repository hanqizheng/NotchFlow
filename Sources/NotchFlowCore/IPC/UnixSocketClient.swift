import Darwin
import Foundation

public enum UnixSocketError: Error, LocalizedError, Sendable {
    case socketPathTooLong(String)
    case socketCreationFailed(Int32)
    case connectFailed(path: String, errno: Int32)
    case writeFailed(Int32)
    case readFailed(Int32)
    case serverError(String)
    case emptyResponse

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
        case .serverError(let message):
            return "NotchFlow rejected request: \(message)"
        case .emptyResponse:
            return "NotchFlow closed the connection without responding"
        }
    }
}

public final class UnixSocketClient: @unchecked Sendable {
    public let socketPath: String
    private var fd: Int32 = -1

    public init(socketPath: String = NotchFlowIPC.defaultSocketPath) {
        self.socketPath = socketPath
    }

    deinit {
        disconnect()
    }

    public func connect(timeoutSeconds: Double = 2.0) throws {
        if fd >= 0 { return }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8CString)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxLen else {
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
        if fd >= 0 {
            Darwin.close(fd)
            fd = -1
        }
    }

    @discardableResult
    public func send(_ request: IPCRequest, awaitReply: Bool = true) throws -> IPCResponse? {
        if fd < 0 {
            try connect()
        }

        let line = try NDJSONCodec.encodeLine(request)
        try writeAll(line)

        guard awaitReply else {
            return nil
        }

        let replyData = try readLine()
        let response = try NDJSONCodec.decodeLine(IPCResponse.self, from: replyData)
        if !response.ok {
            throw UnixSocketError.serverError(response.error ?? "unknown error")
        }
        return response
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
                totalWritten += written
            }
        }
    }

    private func readLine() throws -> Data {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 1024)
        while buffer.count < NotchFlowIPC.maxLineBytes {
            let count = Darwin.read(fd, &chunk, chunk.count)
            if count < 0 {
                if errno == EINTR { continue }
                throw UnixSocketError.readFailed(errno)
            }
            if count == 0 {
                break
            }
            buffer.append(contentsOf: chunk[0..<count])
            if let newlineIdx = buffer.firstIndex(of: 0x0A) {
                return Data(buffer[..<newlineIdx])
            }
        }
        if buffer.isEmpty {
            throw UnixSocketError.emptyResponse
        }
        return buffer
    }
}
