import Foundation
import NotchFlowCore

enum HookBridge {
    static func handle(brand: BrandKind, socketPath: String) {
        let stdinData = FileHandle.standardInput.readDataToEndOfFile()
        let context = HookBridgeContext(terminalTTY: TerminalSessionDiscovery.controllingTTY())
        let outcome = HookBridgeProcessor.process(brand: brand, stdinData: stdinData, context: context) { requests in
            let client = UnixSocketClient(socketPath: socketPath)
            for request in requests {
                try client.send(request)
            }
        }
        if let stdoutText = outcome.stdoutText {
            fputs(stdoutText, stdout)
            fflush(stdout)
        }
    }
}
