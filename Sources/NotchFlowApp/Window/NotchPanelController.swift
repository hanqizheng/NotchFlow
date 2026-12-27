import AppKit
import NotchFlowCore
import SwiftUI
import Observation

@MainActor @Observable
private final class PanelGeometry {
    var metrics = NotchMetrics.detect()
}

enum DisplayRouting {
    static func target(screens: [CGRect], pointer: CGPoint, window: CGRect? = nil) -> Int? {
        if let window {
            let overlap = screens.map { screen -> CGFloat in
                let rect = window.intersection(screen)
                return rect.isNull ? 0 : rect.width * rect.height
            }
            if let index = overlap.indices.max(by: { overlap[$0] < overlap[$1] }), overlap[index] > 0 {
                return index
            }
        }
        return screens.firstIndex(where: { $0.contains(pointer) })
    }

    static func isSeparate(screens: [CGRect], pointer: CGPoint, frontWindow: CGRect?) -> Bool {
        guard let window = frontWindow, let work = screens.firstIndex(where: { $0.contains(pointer) }),
              let front = target(screens: screens, pointer: pointer, window: window) else { return false }
        return work != front
    }

    // Quartz uses the upper-left of the primary display, AppKit the lower-left.
    static func appKitRect(_ rect: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryTop - rect.maxY, width: rect.width, height: rect.height)
    }
}

public final class NotchOverlayPanel: NSPanel {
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
    private let geometry = PanelGeometry()
    private var metrics: NotchMetrics { geometry.metrics }
    private var workspaceObservers: [NSObjectProtocol] = []
    private var routedAwayFromFront = false
    private var lastPointerScreen: CGRect?
    private var routingTask: Task<Void, Never>?
    private var screenObserver: NSObjectProtocol?
    private var globalMouseMonitor: Any?
    private var globalClickMonitor: Any?
    private var localMouseMonitor: Any?
    private var lastHitState = false
    private var lastPointerCheckTime: TimeInterval = 0
    private var pendingPointerCheck: Task<Void, Never>?
    private var lastPointerLocation: NSPoint?

    public init(store: WorkflowStore) {
        self.store = store
        store.onDisplayPolicyChanged = { [weak self] in self?.repositionPanel() }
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

    private func repositionPanel(useFrontWindow: Bool = true) {
        guard let panel else { return }
        let screens = NSScreen.screens
        var target: NSScreen?
        var separate = false
        let pointer = NSEvent.mouseLocation
        lastPointerScreen = screens.first { $0.frame.contains(pointer) }?.frame
        if store.settingsStore.attention.followDisplay && screens.count > 1 {
            let window = frontWindow(primaryTop: screens[0].frame.maxY)
            let frames = screens.map(\.frame)
            separate = !useFrontWindow && DisplayRouting.isSeparate(screens: frames, pointer: pointer, frontWindow: window)
            if let index = DisplayRouting.target(screens: frames, pointer: pointer, window: useFrontWindow ? window : nil) {
                target = screens[index]
            }
        }
        let next = NotchMetrics.detect(for: target)
        if metrics != next {
            if lastHitState { store.setHovered(false) }
            lastHitState = false
            panel.ignoresMouseEvents = true
            geometry.metrics = next
        }
        panel.setFrame(panelFrame(for: metrics, canvasSize: metrics.panelCanvasSize), display: true)
        routedAwayFromFront = separate
        store.attention.workingDisplayChanged(awayFromFrontWindow: separate)
    }

    // One metadata snapshot per app/Space switch. No window contents or titles are needed.
    private func frontWindow(primaryTop: CGFloat) -> CGRect? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]] else { return nil }
        for window in windows where window[kCGWindowOwnerPID as String] as? Int32 == pid &&
            window[kCGWindowLayer as String] as? Int == 0 {
            guard let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds), rect.width > 100, rect.height > 80 else { continue }
            return DisplayRouting.appKitRect(rect, primaryTop: primaryTop)
        }
        return nil
    }

    private func routePointer(click: Bool) {
        store.attention.userReturned()
        guard store.settingsStore.attention.followDisplay, !store.isExpanded else { return }
        let point = NSEvent.mouseLocation
        if !click && lastPointerScreen?.contains(point) == true { return }
        guard NSScreen.screens.count > 1 else { return }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else { return }
        lastPointerScreen = screen.frame
        if screen.frame == metrics.screenFrame {
            // Clicking another window of the same app can move its focus to the
            // pointer display without a workspace activation notification.
            if click && routedAwayFromFront {
                routingTask?.cancel()
                routingTask = Task { [weak self] in
                    do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                    guard let self, !self.store.isExpanded else { return }
                    self.repositionPanel(useFrontWindow: false)
                }
            }
            return
        }
        routingTask?.cancel()
        repositionPanel(useFrontWindow: false)
    }

    private func applicationChanged() {
        guard store.settingsStore.attention.followDisplay else { return }
        routingTask?.cancel()
        routingTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            guard let self, !self.store.isExpanded, !self.lastHitState else { return }
            self.repositionPanel()
        }
    }

    private func installObservers() {
        if workspaceObservers.isEmpty {
            for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
                let observer = NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.applicationChanged() }
                }
                workspaceObservers.append(observer)
            }
        }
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
                self?.pointerMoved()
            }
        }

        if globalClickMonitor == nil {
            globalClickMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown]
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleOutsideClickIfPinned()
                    self?.store.attention.terminalClicked()
                    self?.routePointer(click: true)
                }
            }
        }

        if localMouseMonitor == nil {
            localMouseMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.mouseMoved, .leftMouseDown]
            ) { [weak self] event in
                let isClick = event.type == .leftMouseDown
                if isClick { self?.syncPointerStateImmediately() }
                else { self?.pointerMoved() }
                return event
            }
        }
    }

    private func removeObservers() {
        pendingPointerCheck?.cancel()
        pendingPointerCheck = nil
        routingTask?.cancel()
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        workspaceObservers.removeAll()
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
        pendingPointerCheck?.cancel()
        pendingPointerCheck = nil
        updatePointerHitState()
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

    // Mouse monitors run on the main thread. Read the latest position once at
    // the trailing edge so a final enter or exit cannot be dropped.
    private func pointerMoved() {
        guard let panel, pendingPointerCheck == nil else { return }
        let point = NSEvent.mouseLocation
        if !lastHitState, !panel.frame.contains(point), lastPointerScreen?.contains(point) == true {
            store.attention.userReturned()
            return
        }
        let delay = 1.0 / 60 - (ProcessInfo.processInfo.systemUptime - lastPointerCheckTime)
        if delay <= 0 {
            checkLatestPointer()
            return
        }
        pendingPointerCheck = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            self?.pendingPointerCheck = nil
            self?.checkLatestPointer()
        }
    }

    private func checkLatestPointer() {
        lastPointerCheckTime = ProcessInfo.processInfo.systemUptime
        routePointer(click: false)
        updatePointerHitState()
    }

    private func updatePointerHitState() {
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
