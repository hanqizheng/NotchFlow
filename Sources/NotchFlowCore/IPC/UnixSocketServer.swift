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
    private let handler: RequestHandler

    private var serverFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var connections: [Int32: ClientConnection] = [:]

    public init(
        socketPath: String = NotchFlowIPC.defaultSocketPath,
        handler: @escaping RequestHandler
    ) {
        self.socketPath = socketPath
        self.handler = handler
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
        queue.sync {
            for (_, connection) in connections {
                connection.close()
            }
            connections.removeAll()

            acceptSource?.cancel()
            acceptSource = nil

            if serverFD >= 0 {
                Darwin.close(serverFD)
                serverFD = -1
            }

            unlink(socketPath)
        }
    }

    private func startLocked() throws {
        if serverFD >= 0 { return }

        let parentURL = URL(fileURLWithPath: socketPath).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentURL, withIntermediateDirectories: true)

        unlink(socketPath)

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8CString)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxLen else {
            throw UnixSocketServerError.socketPathTooLong(socketPath)
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (idx, byte) in pathBytes.enumerated() {
                raw[idx] = UInt8(bitPattern: byte)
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

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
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

        chmod(socketPath, 0o600)

        guard Darwin.listen(sock, 64) == 0 else {
            let err = errno
            Darwin.close(sock)
            unlink(socketPath)
            throw UnixSocketServerError.listenFailed(err)
        }

        self.serverFD = sock

        let source = DispatchSource.makeReadSource(fileDescriptor: sock, queue: queue)
        source.setEventHandler { [weak self] in
            self?.acceptPendingConnections()
        }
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

            let connection = ClientConnection(
                fd: clientFD,
                queue: queue,
                onLine: { [weak self] lineData, reply in
                    self?.handleLine(lineData, reply: reply)
                },
                onClose: { [weak self] closedFD in
                    self?.connections.removeValue(forKey: closedFD)
                }
            )
            connections[clientFD] = connection
            connection.start()
        }
    }

    private func handleLine(_ data: Data, reply: @escaping @Sendable (IPCResponse) -> Void) {
        guard !data.isEmpty else { return }
        do {
            let request = try NDJSONCodec.decodeLine(IPCRequest.self, from: data)
            let handler = self.handler
            Task {
                let response = await handler(request)
                reply(response)
            }
        } catch {
            reply(.failure("Invalid JSON payload: \(error.localizedDescription)"))
        }
    }
}

private final class ClientConnection: @unchecked Sendable {
    private let fd: Int32
    private let queue: DispatchQueue
    private let onLine: (Data, @escaping @Sendable (IPCResponse) -> Void) -> Void
    private let onClose: (Int32) -> Void

    private var readSource: DispatchSourceRead?
    private var buffer = Data()
    private var isClosed = false

    init(
        fd: Int32,
        queue: DispatchQueue,
        onLine: @escaping (Data, @escaping @Sendable (IPCResponse) -> Void) -> Void,
        onClose: @escaping (Int32) -> Void
    ) {
        self.fd = fd
        self.queue = queue
        self.onLine = onLine
        self.onClose = onClose
    }

    func start() {
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            self?.drainSocket()
        }
        source.setCancelHandler { [fd] in
            Darwin.close(fd)
        }
        source.resume()
        self.readSource = source
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        readSource?.cancel()
        readSource = nil
        onClose(fd)
    }

    private func drainSocket() {
        guard !isClosed else { return }
        var chunk = [UInt8](repeating: 0, count: 4096)

        while true {
            let count = Darwin.read(fd, &chunk, chunk.count)
            if count > 0 {
                buffer.append(contentsOf: chunk[0..<count])
                if buffer.count > NotchFlowIPC.maxLineBytes {
                    sendResponse(.failure("Payload exceeds \(NotchFlowIPC.maxLineBytes) byte limit"))
                    close()
                    return
                }
                extractLines()
            } else if count == 0 {
                if !buffer.isEmpty {
                    let trailing = buffer
                    buffer.removeAll(keepingCapacity: false)
                    dispatchLine(trailing)
                }
                close()
                return
            } else {
                if errno == EAGAIN || errno == EWOULDBLOCK {
                    return
                }
                if errno == EINTR {
                    continue
                }
                close()
                return
            }
        }
    }

    private func extractLines() {
        while let newlineIndex = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer[..<newlineIndex])
            let nextIndex = buffer.index(after: newlineIndex)
            buffer.removeSubrange(..<nextIndex)
            dispatchLine(line)
        }
    }

    private func dispatchLine(_ raw: Data) {
        let trimmed = raw.trimmingWhitespaceAndCR()
        guard !trimmed.isEmpty else { return }
        onLine(trimmed) { [weak self] response in
            guard let connection = self else { return }
            connection.queue.async {
                connection.sendResponse(response)
            }
        }
    }

    private func sendResponse(_ response: IPCResponse) {
        guard !isClosed else { return }
        guard let encoded = try? NDJSONCodec.encodeLine(response) else { return }
        encoded.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var total = 0
            while total < encoded.count {
                let written = Darwin.write(fd, base.advanced(by: total), encoded.count - total)
                if written < 0 {
                    if errno == EINTR { continue }
                    if errno == EAGAIN || errno == EWOULDBLOCK { break }
                    close()
                    return
                }
                total += written
            }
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
