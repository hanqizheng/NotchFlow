import Darwin
import Foundation
import XCTest
@testable import NotchFlowCore

final class SocketOwnershipTests: XCTestCase {
    private let directory = URL(fileURLWithPath: "/tmp").appendingPathComponent("nf-\(UUID().uuidString)")
    private var path: String { directory.appendingPathComponent("ipc.sock").path }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func server(_ count: Int = 1) -> UnixSocketServer {
        UnixSocketServer(socketPath: path) { _ in .success(activeCount: count) }
    }

    func testUnknownWorkflowCodeSurvivesTransportAndLegacyRepliesDecode() throws {
        let legacy = try NDJSONCodec.decodeLine(IPCResponse.self, from: Data(
            #"{"ok":false,"protocolVersion":2,"error":"Unknown workflowId 'job'"}"#.utf8))
        XCTAssertNil(legacy.errorCode)
        let server = UnixSocketServer(socketPath: path) { _ in
            var reply = IPCResponse.unknownWorkflow("job")
            reply.error = "任务不存在"
            return reply
        }
        try server.start()
        defer { server.stop() }
        XCTAssertThrowsError(try UnixSocketClient.sendOnce(.finish(workflowId: "job", message: nil),
                                                            socketPath: path)) { error in
            guard case UnixSocketError.serverError(let message, let code) = error else { return XCTFail() }
            XCTAssertEqual(message, "任务不存在")
            XCTAssertEqual(code, "unknownWorkflow")
        }
    }

    func testStopBeforeStartAndFailedStartPreserveRegularFile() throws {
        let file = URL(fileURLWithPath: path)
        try Data("keep".utf8).write(to: file)
        server().stop()
        XCTAssertEqual(try Data(contentsOf: file), Data("keep".utf8))
        let s = server()
        XCTAssertThrowsError(try s.start())
        s.stop()
        XCTAssertEqual(try Data(contentsOf: file), Data("keep".utf8))
    }

    func testSecondListenerCannotDisplaceFirst() throws {
        let first = server()
        let second = server(2)
        try first.start()
        defer { first.stop() }
        XCTAssertThrowsError(try second.start())
        second.stop()
        XCTAssertEqual(try UnixSocketClient.sendOnce(.ping, socketPath: path)?.activeCount, 1)
        first.stop()
        try second.start()
        first.stop()
        XCTAssertEqual(try UnixSocketClient.sendOnce(.ping, socketPath: path)?.activeCount, 2)
        second.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    func testStopPreservesReplacementAndSymlink() throws {
        let s = server()
        try s.start()
        let fm = FileManager.default
        try fm.removeItem(atPath: path)
        try fm.createSymbolicLink(atPath: path, withDestinationPath: "missing")
        s.stop()
        XCTAssertThrowsError(try s.start())
        s.stop()
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: path), "missing")
    }

    func testFireAndForgetBurstIsProcessedEvenAfterClientDisconnects() throws {
        let received = expectation(description: "All queued operations applied")
        received.expectedFulfillmentCount = 12
        let server = UnixSocketServer(socketPath: path) { request in
            if request == .ping { try? await Task.sleep(for: .milliseconds(50)) }
            received.fulfill()
            return .success()
        }
        try server.start()
        defer { server.stop() }
        let client = UnixSocketClient(socketPath: path)
        try client.send(.ping, awaitReply: false)
        for i in 1..<12 { try client.send(.dismiss(workflowId: "\(i)"), awaitReply: false) }
        client.disconnect()
        wait(for: [received], timeout: 2)
    }

    func testMixedReplyModesPreserveOrderAndDiscardOnlyUnwantedReplies() throws {
        let server = UnixSocketServer(socketPath: path) { request in
            guard case .dismiss(let id) = request else { return .failure("unexpected") }
            if id == "0" { try? await Task.sleep(for: .milliseconds(60)) }
            if id == "1" { return .failure("ignored") }
            return .success(activeCount: Int(id))
        }
        try server.start()
        defer { server.stop() }
        let client = UnixSocketClient(socketPath: path)
        for n in 0..<30 {
            let wait = n % 3 == 2
            let result = try client.send(.dismiss(workflowId: String(n)), awaitReply: wait)
            XCTAssertEqual(result?.activeCount, wait ? n : nil)
        }
        XCTAssertThrowsError(try client.send(.dismiss(workflowId: "1")))
        XCTAssertEqual(try client.send(.dismiss(workflowId: "31"))?.activeCount, 31)
    }

    private func rawConnection() throws -> FileHandle {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        XCTAssertEqual(setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)), 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8CString.map { UInt8(bitPattern: $0) }) }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        XCTAssertEqual(result, 0)
        return file
    }

    func testPipelinedSlowFirstRequestAndBackpressureWithHalfClose() throws {
        let payload = String(repeating: "x", count: 60_000)
        let server = UnixSocketServer(socketPath: path) { request in
            guard case .dismiss(let id) = request else { return .success(activeCount: 42) }
            if id == "0" { try? await Task.sleep(for: .milliseconds(50)) }
            return IPCResponse(ok: true, error: payload, activeCount: Int(id))
        }
        try server.start()
        defer { server.stop() }
        let file = try rawConnection()
        var data = Data()
        for n in 0..<12 {
            data.append(try NDJSONCodec.encodeLine(IPCRequest.dismiss(workflowId: String(n))))
            if n == 0 { data.append(Data("not json\n".utf8)) }
        }
        try file.write(contentsOf: data)
        XCTAssertEqual(shutdown(file.fileDescriptor, SHUT_WR), 0)
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(try UnixSocketClient.sendOnce(.ping, socketPath: path)?.activeCount, 42)
        let replies = try XCTUnwrap(file.readToEnd()).split(separator: 10).map {
            try NDJSONCodec.decodeLine(IPCResponse.self, from: Data($0))
        }
        XCTAssertEqual(replies.count, 13)
        XCTAssertEqual(replies.compactMap(\.activeCount), Array(0..<12))
        XCTAssertEqual(replies.firstIndex(where: { !$0.ok }), 1)
        XCTAssertTrue(replies.filter(\.ok).allSatisfy { $0.error == payload })
    }

    func testSizeLimitAppliesToIndividualFramesAndOversizeIsRejected() throws {
        let server = server()
        try server.start()
        defer { server.stop() }
        let file = try rawConnection()
        let ping = try NDJSONCodec.encodeLine(IPCRequest.ping)
        var bytes = Data(repeating: 32, count: NotchFlowIPC.maxLineBytes - ping.count + 1)
        bytes.append(ping)
        bytes.append(ping)
        bytes.append(Data(repeating: 65, count: NotchFlowIPC.maxLineBytes + 1))
        try file.write(contentsOf: bytes)
        let responses = try XCTUnwrap(file.readToEnd()).split(separator: 10).map {
            try NDJSONCodec.decodeLine(IPCResponse.self, from: Data($0))
        }
        XCTAssertEqual(responses.map(\.ok), [true, true, false])
        let client = UnixSocketClient(socketPath: path)
        XCTAssertThrowsError(try client.send(.dismiss(workflowId: String(repeating: "a", count: NotchFlowIPC.maxLineBytes))))
        XCTAssertEqual(try client.send(.ping)?.activeCount, 1)
    }

    func testTimedOutConnectionCannotReturnLateReplyToNextRequest() throws {
        let server = UnixSocketServer(socketPath: path) { request in
            if request == .ping {
                try? await Task.sleep(for: .milliseconds(200))
                return .success(activeCount: 1)
            }
            return .success(activeCount: 2)
        }
        try server.start()
        defer { server.stop() }
        let client = UnixSocketClient(socketPath: path)
        try client.connect(timeoutSeconds: 0.04)
        XCTAssertThrowsError(try client.send(.ping))
        XCTAssertEqual(try client.send(.dismiss(workflowId: "a"))?.activeCount, 2)
    }

    func testStaleSocketIsRecovered() throws {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(fd, 0)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: path.utf8CString.map { UInt8(bitPattern: $0) }) }
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        Darwin.close(fd)
        XCTAssertEqual(result, 0)
        let s = server()
        try s.start()
        defer { s.stop() }
        XCTAssertEqual(try UnixSocketClient.sendOnce(.ping, socketPath: path)?.activeCount, 1)
    }
}
