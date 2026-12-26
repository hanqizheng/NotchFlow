import Foundation
import NotchFlowCore

enum HookBridge {
    static func handle(brand: BrandKind, socketPath: String, grokDesktop: Bool) {
        let stdinData = FileHandle.standardInput.readDataToEndOfFile()
        let tty = TerminalSessionDiscovery.controllingTTY()
        let context = HookBridgeContext(terminalTTY: tty,
            parentHost: tty == nil || grokDesktop ? HostAppKind.parentApplication() : nil,
            grokDesktop: grokDesktop)
        var delivered = false
        let outcome = HookBridgeProcessor.process(brand: brand, stdinData: stdinData, context: context) { requests in
            let client = UnixSocketClient(socketPath: socketPath)
            for request in requests {
                try client.send(request)
            }
            delivered = !requests.isEmpty
        }
        if delivered, let target = IntegrationTarget(rawValue: grokDesktop ? "grok-desktop" : brand.rawValue) {
            HookReceipt.record(target, host: outcome.host)
        }
        if let stdoutText = outcome.stdoutText {
            fputs(stdoutText, stdout)
            fflush(stdout)
        }
    }
}
