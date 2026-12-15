import AppKit
import NotchFlowCore
import SwiftUI

public final class NotchOverlayPanel: NSPanel {
    public var activeHitRectProvider: (() -> CGRect)?

    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = true
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }
}

@MainActor
public final class NotchPanelController {
    private let store: WorkflowStore
    private var panel: NotchOverlayPanel?
    private var metrics: NotchMetrics
    private var screenObserver: NSObjectProtocol?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var lastHitState = false
    private var lastPointerCheckTime: TimeInterval = 0

    public init(store: WorkflowStore) {
        self.store = store
        self.metrics = NotchMetrics.detect()
    }

    public func show() {
        if panel == nil {
            createPanel()
        }
        repositionPanel()
        panel?.orderFrontRegardless()
        installObservers()
    }

    public func close() {
        removeObservers()
        panel?.orderOut(nil)
        panel = nil
    }

    private func createPanel() {
        let canvasSize = metrics.panelCanvasSize
        let frame = panelFrame(for: metrics, canvasSize: canvasSize)
        let panel = NotchOverlayPanel(contentRect: frame)

        let rootView = NotchIslandView(
            store: store,
            metricsProvider: { [weak self] in
                self?.metrics ?? NotchMetrics.detect()
            }
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = NSRect(origin: .zero, size: canvasSize)
        hostingView.autoresizingMask = [.width, .height]
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor

        panel.contentView = hostingView
        self.panel = panel
    }

    private func panelFrame(for metrics: NotchMetrics, canvasSize: CGSize) -> CGRect {
        let x = metrics.screenFrame.midX - (canvasSize.width / 2.0)
        let y = metrics.screenFrame.maxY - canvasSize.height
        return CGRect(x: round(x), y: round(y), width: canvasSize.width, height: canvasSize.height)
    }

    private func repositionPanel() {
        metrics = NotchMetrics.detect()
        guard let panel else { return }
        let frame = panelFrame(for: metrics, canvasSize: metrics.panelCanvasSize)
        panel.setFrame(frame, display: true)
    }

    private func installObservers() {
        if screenObserver == nil {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.repositionPanel()
                }
            }
        }

        if globalMouseMonitor == nil {
            globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.mouseMoved, .leftMouseDragged]
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.updatePointerHitState(throttled: true)
                }
            }
        }

        if localMouseMonitor == nil {
            localMouseMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.mouseMoved, .leftMouseDown]
            ) { [weak self] event in
                let isClick = event.type == .leftMouseDown
                Task { @MainActor [weak self] in
                    self?.updatePointerHitState(throttled: !isClick)
                }
                return event
            }
        }
    }

    private func removeObservers() {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
    }

    private func updatePointerHitState(throttled: Bool = false) {
        guard let panel else { return }
        guard store.presentationState != .idle, let primary = store.primaryWorkflow else {
            if !panel.ignoresMouseEvents {
                panel.ignoresMouseEvents = true
            }
            if lastHitState {
                lastHitState = false
                store.setHovered(false)
            }
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        if throttled && (now - lastPointerCheckTime) < 0.045 {
            return
        }
        lastPointerCheckTime = now

        // Fast reject: cursor is far below the expanded island's maximum vertical extent
        let mouse = NSEvent.mouseLocation
        let screenTop = metrics.screenFrame.maxY
        if !lastHitState && mouse.y < (screenTop - (store.isExpanded ? 520 : 60)) {
            return
        }

        let islandSize = currentIslandSize(for: primary)
        let centerX = metrics.screenFrame.midX
        let padding: CGFloat = store.isExpanded ? 10 : 6
        let hitRect = CGRect(
            x: centerX - (islandSize.width / 2.0) - padding,
            y: screenTop - islandSize.height - padding,
            width: islandSize.width + padding * 2,
            height: islandSize.height + padding * 2
        )

        let inside = hitRect.contains(mouse)

        // Pass clicks through transparent canvas outside the active island area.
        if panel.ignoresMouseEvents != !inside {
            panel.ignoresMouseEvents = !inside
        }

        if inside != lastHitState {
            lastHitState = inside
            store.setHovered(inside)
        }
    }

    private func currentIslandSize(for workflow: WorkflowState) -> CGSize {
        switch store.presentationState {
        case .idle:
            return CGSize(width: metrics.notchWidth, height: metrics.notchHeight)
        case .compact:
            return CGSize(width: metrics.compactWidth(isActivityMode: workflow.isActivityMode), height: metrics.compactHeight)
        case .expanded:
            let hasMultiBar = store.activeWorkflows.count > 1
            let fallbackHeight = metrics.expandedHeight(
                stepCount: workflow.steps.count,
                hasMultiWorkflowBar: hasMultiBar
            )
            return CGSize(
                width: metrics.expandedWidth,
                height: store.measuredExpandedHeight ?? fallbackHeight
            )
        }
    }
}
