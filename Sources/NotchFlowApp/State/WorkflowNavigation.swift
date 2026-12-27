import AppKit
import NotchFlowCore

extension WorkflowStore {
    public func focusTerminalTab(for workflow: WorkflowState) {
        guard attention.allowInteraction(), let current = self.workflow(workflow.id), current.terminalTTY == workflow.terminalTTY,
              current.hostApp == workflow.hostApp else { return }
        if let event = pending.first(where: { $0.workflowID == workflow.id && !$0.seen }) {
            lastPending = event.id
            attention.viewed(event.id)
        }
        workReturn.disarm()
        let origin = workReturn.capture()
        let request = pending.first { $0.workflowID == workflow.id }
        if canFocusTab(workflow), let app = workflow.terminalApp, let tty = workflow.terminalTTY {
            if isExpanded {
                collapse()
            }
            Task { [weak self] in
                let sameApp = TerminalAppKind.from(bundleIdentifier: origin?.app.bundleIdentifier) == app
                let (success, previous) = await Task.detached(priority: .userInitiated) {
                    let previous = sameApp ? TerminalWindowInspector.inspectWindows(for: [app]).values.first {
                        $0.isFocusedWindow && $0.isActiveTab
                    } : nil
                    return (TerminalWindowInspector.focusTab(app: app, tty: tty), previous)
                }.value
                if success {
                    var target = origin
                    target?.tab = previous
                    self?.workReturn.arrived(from: target, at: app.bundleIdentifiers)
                    if let self, self.settingsStore.attention.autoReturn, let request,
                       self.pending.contains(where: { $0.id == request.id }) {
                        self.workReturn.arm(.init(workflowID: workflow.id, request: request.id,
                                                   turn: workflow.startedAt, app: app, tty: tty))
                    }
                    return
                }
                guard let self, !self.isExpanded,
                      self.workflow(workflow.id)?.terminalTTY == tty else { return }
                self.focusRow(workflow.id)
                self.jumpFailedID = workflow.id
            }
            return
        }

        if let hostApp = workflow.hostApp {
            if isExpanded {
                collapse()
            }
            Task { [weak self] in
                let success = await Self.activateHostApp(hostApp)
                if success {
                    self?.workReturn.arrived(from: origin, at: hostApp.bundleIdentifiers)
                    return
                }
                guard let self, !self.isExpanded,
                      self.workflow(workflow.id)?.hostApp == hostApp else { return }
                self.focusRow(workflow.id)
                self.jumpFailedID = workflow.id
            }
        }
    }

    func destinationLabel(for workflow: WorkflowState) -> String {
        let zh = settingsStore.language == .zhHans
        guard canFocusTerminalTab(for: workflow) else { return zh ? "定位任务" : "Locate task" }
        if let host = workflow.hostApp, !canFocusTab(workflow) {
            return zh ? "打开 \(host.displayName)" : "Open \(host.displayName)"
        }
        return zh ? "前往终端标签页" : "Go to terminal tab"
    }

    func unavailableLabel(for workflow: WorkflowState) -> String {
        let zh = settingsStore.language == .zhHans
        if let app = workflow.terminalApp, app.supportsWindowAutomation {
            if !settingsStore.enableWindowAutomation {
                return zh ? "开启窗口自动化后可跳转到 \(app.displayName) 标签页。" :
                    "Enable Window Automation to jump to \(app.displayName) tabs."
            }
            return zh ? "无法定位标签页。请检查窗口自动化权限和终端会话。" :
                "Could not locate this tab. Check Window Automation permissions and the terminal session."
        }
        return zh ? "当前会话无法精确跳转，请在原窗口处理。" :
            "Direct navigation is unavailable. Respond in the original window."
    }

    public func canFocusTerminalTab(for workflow: WorkflowState?) -> Bool {
        guard let workflow else { return false }
        return canFocusTab(workflow) || workflow.hostApp != nil
    }

    private func canFocusTab(_ workflow: WorkflowState) -> Bool {
        settingsStore.enableWindowAutomation && workflow.terminalApp?.supportsWindowAutomation == true
            && workflow.terminalTTY?.isEmpty == false
    }

    private static func activateHostApp(_ hostApp: HostAppKind) async -> Bool {
        for bundleId in hostApp.bundleIdentifiers {
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first(where: {
                guard hostApp == .cursor || hostApp == .grokBuild else { return true }
                return HostAppKind.fromApplicationPath($0.bundleURL?.path) == hostApp
            }) {
                return running.activate()
            }
        }
        for appPath in hostApp.appPaths where FileManager.default.fileExists(atPath: appPath) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            do {
                _ = try await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: appPath), configuration: config)
                return true
            } catch { continue }
        }
        return false
    }

    var jumpTarget: WorkflowState? {
        guard let primary = primaryWorkflow, canFocusTerminalTab(for: primary) else { return nil }
        return primary
    }

    public func focusPrimaryTerminalTab() {
        guard attention.allowInteraction() else { return }
        if !recap.isEmpty {
            if let event = liveRecap.first {
                openRecapEvent(event)
            }
        } else if let event = (isExpanded
            ? attention.queue.allEvents.first(where: { $0.workflowID == primaryWorkflow?.id })
            : alertTarget) {
            visit(event)
        } else if let jumpTarget {
            focusTerminalTab(for: jumpTarget)
        } else if let primary = primaryWorkflow {
            focusRow(primary.id)
            jumpFailedID = primary.id
        }
    }

    public func cycleTabViaShortcut(step: Int) {
        guard !activeWorkflows.isEmpty else { return }
        if let targetId = WorkflowState.adjacentTabWorkflowId(
            in: activeWorkflows,
            currentId: primaryWorkflow?.id,
            multiWindowPolicy: settingsStore.multiWindowPolicy,
            step: step
        ) {
            focusRow(targetId)
        } else {
            openQueue()
        }
    }

    public func cycleWindowViaShortcut(step: Int) {
        guard !activeWorkflows.isEmpty else { return }
        if let targetId = WorkflowState.adjacentWindowWorkflowId(
            in: activeWorkflows,
            currentId: primaryWorkflow?.id,
            step: step
        ) {
            focusRow(targetId)
        } else {
            openQueue()
        }
    }
}
