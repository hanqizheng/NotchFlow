import Foundation
import NotchFlowCore

enum HookBridge {
    static func handle(brand: BrandKind, socketPath: String) {
        let stdinData = FileHandle.standardInput.readDataToEndOfFile()
        let outcome = HookBridgeProcessor.process(brand: brand, stdinData: stdinData)

        for req in outcome.requests {
            _ = try? UnixSocketClient.sendOnce(req, socketPath: socketPath, awaitReply: true)
        }
        if let stdoutText = outcome.stdoutText {
            fputs(stdoutText, stdout)
            fflush(stdout)
        }
    }
}
