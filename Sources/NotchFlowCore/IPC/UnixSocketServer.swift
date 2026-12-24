import Darwin
import Dispatch
import Foundation

public enum UnixSocketServerError: Error, LocalizedError, Sendable {
    case socketPathTooLong(String)
    case socketCreationFailed(Int32)
    case bindFailed(path: String, errno: Int32)
    case listenFailed(Int32)

    public var errorDescription: String? {
        switch self {
        case .socketPathTooLong(let path):
            return "Socket path too long: \(path)"
        case .socketCreationFailed(let code):
            return "Socket creation failed: \(String(cString: strerror(code)))"
        case .bindFailed(let path, let code):
            return "Bind failed at \(path): \(String(cString: strerror(code)))"
        case .listenFailed(let code):
            return "Listen failed: \(String(cString: strerror(code)))"
        }
    }
}

public final class UnixSocketServer: @unchecked Sendable {
    public typealias RequestHandler = @Sendable (IPCRequest) async -> IPCResponse

    public let socketPath: String
    private let queue = DispatchQueue(label: "com.notchflow.ipc.server", qos: .userInteractive)
    private let queueKey = DispatchSpecificKey<Bool>()
    private let handler: RequestHandler

    private struct SocketIdentity: Equatable {
        let device: dev_t
        let inode: ino_t

        init?(_ path: String) {
            var info = stat()
            guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFSOCK,
                  info.st_uid == geteuid() else { return nil }
            device = info.st_dev
            inode = info.st_ino
        }
    }

    private var boundSocket: SocketIdentity?
    private var serverFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var connections: [Int32: ClientConnection] = [:]

    public init(
        socketPath: String = NotchFlowIPC.defaultSocketPath,
        handler: @escaping RequestHandler
    ) {
        self.socketPath = socketPath
        self.handler = handler
        queue.setSpecific(key: queueKey, value: true)
    }

    deinit {
        stop()
    }

    public func start() throws {
        var startError: Error?
        queue.sync {
            do {
                try startLocked()
            } catch {
                startError = error
            }
        }
        if let startError {
            throw startError
        }
    }

    public func stop() {
        // The last reference can be released by the accept or close callback.
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            stopLocked()
        } else {
            queue.sync { stopLocked() }
        }
    }

    private func stopLocked() {
        for connection in connections.values { connection.close() }
        connections.removeAll()
        acceptSource?.cancel()
        acceptSource = nil
        serverFD = -1
        removeBoundSocket()
    }

    private func removeBoundSocket() {
        guard let identity = boundSocket else { return }
        boundSocket = nil
        if SocketIdentity(socketPath) == identity { unlink(socketPath) }
    }

    private func startLocked() throws {
        if serverFD >= 0 { return }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8CString)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard !socketPath.isEmpty, !socketPath.utf8.contains(0), pathBytes.count <= maxLen else {
            throw UnixSocketServerError.socketPathTooLong(socketPath)
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (idx, byte) in pathBytes.enumerated() {
                raw[idx] = UInt8(bitPattern: byte)
            }
        }

        let parentURL = URL(fileURLWithPath: socketPath).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentURL, withIntermediateDirectories: true)

        // Serialize probe/bind/listen across processes. A socket in the small
        // interval between bind and listen would otherwise look abandoned.
        let lock = open(socketPath + ".lock", O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0o600)
        guard lock >= 0 else { throw UnixSocketServerError.bindFailed(path: socketPath, errno: errno) }
        defer { Darwin.close(lock) }
        var info = stat()
        guard fstat(lock, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(),
              flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            throw UnixSocketServerError.bindFailed(path: socketPath, errno: EADDRINUSE)
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        if let old = SocketIdentity(socketPath) {
            let probe = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
            guard probe >= 0 else { throw UnixSocketServerError.socketCreationFailed(errno) }
            defer { Darwin.close(probe) }
            guard fcntl(probe, F_SETFL, O_NONBLOCK) == 0 else {
                throw UnixSocketServerError.bindFailed(path: socketPath, errno: errno)
            }
            let stale = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(probe, $0, addrLen) == -1 && errno == ECONNREFUSED
                }
            }
            guard stale, SocketIdentity(socketPath) == old, unlink(socketPath) == 0 else {
                throw UnixSocketServerError.bindFailed(path: socketPath, errno: EADDRINUSE)
            }
        }

        let sock = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard sock >= 0 else {
            throw UnixSocketServerError.socketCreationFailed(errno)
        }

        var noSigPipe: Int32 = 1
        _ = setsockopt(sock, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        let flags = fcntl(sock, F_GETFL, 0)
        _ = fcntl(sock, F_SETFL, flags | O_NONBLOCK)

        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(sock, sockPtr, addrLen)
            }
        }
        guard bindRes == 0 else {
            let err = errno
            Darwin.close(sock)
            throw UnixSocketServerError.bindFailed(path: socketPath, errno: err)
        }

        boundSocket = SocketIdentity(socketPath)
        guard boundSocket != nil, chmod(socketPath, 0o600) == 0, Darwin.listen(sock, 64) == 0 else {
            let err = errno
            Darwin.close(sock)
            removeBoundSocket()
            throw UnixSocketServerError.listenFailed(err)
        }

        self.serverFD = sock

        let source = DispatchSource.makeReadSource(fileDescriptor: sock, queue: queue)
        source.setEventHandler { [weak self] in
            self?.acceptPendingConnections()
        }
        source.setCancelHandler { Darwin.close(sock) }
        source.resume()
        self.acceptSource = source
    }

    private func acceptPendingConnections() {
        while serverFD >= 0 {
            let clientFD = Darwin.accept(serverFD, nil, nil)
            if clientFD < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK {
                    break
                }
                if errno == EINTR {
                    continue
                }
                break
            }

            var noSigPipe: Int32 = 1
            _ = setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
            let flags = fcntl(clientFD, F_GETFL, 0)
            _ = fcntl(clientFD, F_SETFL, flags | O_NONBLOCK)

            let connection = ClientConnection(fd: clientFD, queue: queue, handler: handler) { [weak self] fd in
                self?.connections.removeValue(forKey: fd)
            }
            connections[clientFD] = connection
            connection.start()
        }
    }
}

/// The server queue owns all mutable state. Keep only one request and one
/// partial response in flight per peer, so a slow peer backpressures only itself.
private final class ClientConnection: @unchecked Sendable {
    private let fd: Int32
    private let queue: DispatchQueue
    private let handler: UnixSocketServer.RequestHandler
    private let onClose: (Int32) -> Void
    private let sources = DispatchGroup()
    private var readSource: DispatchSourceRead?
    private var writeSource: DispatchSourceWrite?
    private var input = Data()
    private var scanned = 0
    private var output = Data()
    private var offset = 0
    private var busy = false
    private var endOfInput = false
    private var peerStoppedReading = false

    init(fd: Int32, queue: DispatchQueue, handler: @escaping UnixSocketServer.RequestHandler,
         onClose: @escaping (Int32) -> Void) {
        self.fd = fd
        self.queue = queue
        self.handler = handler
        self.onClose = onClose
    }

    func start() {
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        sources.enter()
        source.setCancelHandler { [sources] in sources.leave() }
        source.setEventHandler { [weak self] in self?.drainSocket() }
        readSource = source
        source.resume()
    }

    func close() {
        guard let source = readSource else { return }
        readSource = nil
        source.cancel()
        if busy { source.resume() }
        writeSource?.cancel()
        writeSource = nil
        sources.notify(queue: queue) { [fd] in Darwin.close(fd) }
        onClose(fd)
    }

    private func drainSocket() {
        guard let source = readSource, !busy else { return }
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let newline = input[(input.startIndex + scanned)...].firstIndex(of: 0x0A)
            let length = (newline ?? input.endIndex) - input.startIndex
            if length > NotchFlowIPC.maxLineBytes {
                endOfInput = true
                busy = true
                source.suspend()
                respond(.failure("Payload exceeds \(NotchFlowIPC.maxLineBytes) byte limit"))
                return
            }
            if newline != nil || endOfInput {
                let line = Data(input.prefix(length)).trimmingWhitespaceAndCR()
                input.removeFirst(length + (newline == nil ? 0 : 1))
                scanned = 0
                if line.isEmpty {
                    if endOfInput { close(); return }
                    continue
                }
                busy = true
                source.suspend()
                do {
                    let request = try NDJSONCodec.decodeLine(IPCRequest.self, from: line)
                    Task { [handler, weak self] in
                        let response = await handler(request)
                        self?.queue.async { [weak self] in self?.respond(response) }
                    }
                } catch {
                    respond(.failure("Invalid JSON payload: \(error.localizedDescription)"))
                }
                return
            }
            scanned = input.count
            let count = Darwin.read(fd, &chunk, chunk.count)
            if count > 0 {
                input.append(contentsOf: chunk[..<count])
            } else if count == 0 {
                // A peer may half-close after its final request and still expect a reply.
                endOfInput = true
            } else if errno == EAGAIN || errno == EWOULDBLOCK {
                return
            } else if errno != EINTR {
                close()
                return
            }
        }
    }

    private func respond(_ response: IPCResponse) {
        guard readSource != nil else { return }
        do {
            output = try NDJSONCodec.encodeLine(response)
            if output.count - 1 > NotchFlowIPC.maxLineBytes {
                output = try NDJSONCodec.encodeLine(IPCResponse.failure("Response exceeds IPC byte limit"))
            }
        } catch {
            close()
            return
        }
        offset = 0
        flushResponse()
    }

    private func flushResponse() {
        guard let source = readSource, busy else { return }
        while !peerStoppedReading && offset < output.count {
            let written = output.withUnsafeBytes { bytes in
                Darwin.write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
            }
            if written > 0 {
                offset += written
            } else if written < 0 && errno == EINTR {
                continue
            } else if written < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) {
                if writeSource == nil {
                    let writable = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: queue)
                    sources.enter()
                    writable.setCancelHandler { [sources] in sources.leave() }
                    writable.setEventHandler { [weak self] in self?.flushResponse() }
                    writeSource = writable
                    writable.resume()
                }
                return
            } else if written < 0 && (errno == EPIPE || errno == ECONNRESET || errno == ENOTCONN) {
                // Fire-and-forget clients can close immediately after a batch.
                // Keep draining their requests even though no reply can be read.
                peerStoppedReading = true
            } else {
                close()
                return
            }
        }
        writeSource?.cancel()
        writeSource = nil
        output.removeAll()
        if endOfInput { close(); return }
        busy = false
        source.resume()
        // Leftover frames can be entirely in user space, with no new read event.
        if !input.isEmpty {
            queue.async { [weak self] in self?.drainSocket() }
        }
    }
}

private extension Data {
    func trimmingWhitespaceAndCR() -> Data {
        var start = startIndex
        var end = endIndex
        while start < end && (self[start] == 0x20 || self[start] == 0x09 || self[start] == 0x0D) {
            start = index(after: start)
        }
        while end > start {
            let prev = index(before: end)
            if self[prev] == 0x20 || self[prev] == 0x09 || self[prev] == 0x0D {
                end = prev
            } else {
                break
            }
        }
        return Data(self[start..<end])
    }
}
