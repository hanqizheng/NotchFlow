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
    private var globalClickMonitor: Any?
    private var localMouseMonitor: Any?
    private var lastHitState = false
    private var lastPointerCheckTime: TimeInterval = 0
    private var lastPointerLocation: NSPoint?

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
            },
            onSizeChanged: { [weak self] in
                // A withdrawn preview must not leave an invisible mouse target behind.
                guard let self, self.lastHitState else { return }
                self.syncPointerStateImmediately()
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
        let x = metrics.notchCenterX - (canvasSize.width / 2.0)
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

        if globalClickMonitor == nil {
            globalClickMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown]
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleOutsideClickIfPinned()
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
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
    }

    public func syncPointerStateImmediately() {
        updatePointerHitState(throttled: false)
    }

    private func handleOutsideClickIfPinned() {
        guard store.isExpanded && store.isPinnedExpanded,
              store.presentationState != .idle else {
            return
        }
        let mouse = NSEvent.mouseLocation
        let hitRect = activeHitRect()
        if !hitRect.contains(mouse) {
            store.collapse()
            if let panel, !panel.ignoresMouseEvents {
                panel.ignoresMouseEvents = true
            }
            lastHitState = false
        }
    }

    private func activeHitRect() -> CGRect {
        metrics.hitRect(for: store.islandSize(in: metrics), expanded: store.presentationState != .compact)
    }

    private func updatePointerHitState(throttled: Bool = false) {
        guard let panel else { return }
        guard store.presentationState != .idle else {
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

        let mouse = NSEvent.mouseLocation
        // Avoid ranking workflows on mouse moves far from the island.
        let limit = store.presentationState == .compact ? metrics.compactHeight : metrics.maximumExpandedHeight
        if !lastHitState && mouse.y < metrics.screenFrame.maxY - limit - 10 { return }
        let hitRect = activeHitRect()
        let inside = hitRect.contains(mouse)
        let pointerActuallyMoved: Bool = {
            defer { lastPointerLocation = mouse }
            guard let prev = lastPointerLocation else { return false }
            return abs(mouse.x - prev.x) > 1.0 || abs(mouse.y - prev.y) > 1.0
        }()

        // Pass clicks through transparent canvas outside the active island area.
        if panel.ignoresMouseEvents != !inside {
            panel.ignoresMouseEvents = !inside
        }

        if inside != lastHitState {
            lastHitState = inside
            // Do not unpin a shortcut-expanded island simply because the stationary cursor
            // happened to sit inside the hit rect when the shortcut fired.
            if inside && store.isPinnedExpanded && !pointerActuallyMoved {
                return
            }
            store.setHovered(inside)
        }
    }
}
