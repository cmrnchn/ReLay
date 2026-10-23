import AppKit
import ApplicationServices

// MARK: - Pasteboard Type

private let kLayoutAppPasteboardType = NSPasteboard.PasteboardType("com.relay.layoutapp")

// MARK: - LayoutLibrary

public final class LayoutLibrary: NSWindowController {
    public static let shared = LayoutLibrary()

    private let history    = LayoutHistoryStore.shared
    private let appLibrary = AppLibraryStore.shared

    public private(set) var isPresented: Bool = false

    private var selectedTemplateID: String = LayoutTemplate.all.first?.id ?? "split"
    private var slotAssignments: [Int: String] = [:]
    private var triggerWindow: AXUIElement?
    private var currentWindows: [LayoutWindowItem] = []
    private var availableTemplates: [LayoutTemplate] = []
    private var selectedSavedID: UUID?
    private var restoreTask: Task<Void, Never>?
    private var restoreOperation = WorkspaceOperationGate()
    private var keyMonitor: Any?

    private var templateStrip: LayoutTemplateStrip?
    private var canvasView: LibraryCanvasView?
    private var dockView: LibraryAppDockView?

    private init() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.transient, .ignoresCycle, .canJoinAllApplications, .fullScreenAuxiliary]
        super.init(window: panel)
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Present / Dismiss

    public func present(triggerWindow: AXUIElement? = nil) {
        guard !isPresented else { dismiss(); return }
        self.triggerWindow = triggerWindow
        currentWindows = makeWindowItems(triggerWindow: triggerWindow)

        // Spatial suggestion — picks best template, then role-based auto-fill
        let screen = screenForWindow(triggerWindow)
        let suggestion = LayoutSuggestionEngine.rank(context: LayoutSuggestionEngine.Context(
            windows: currentWindows,
            activeWindow: currentWindows.first(where: { $0.isActive }),
            screenSize: screen.size,
            isUltrawide: screen.width / max(screen.height, 1) > 2.0,
            recentTemplateIDs: history.getRecentTemplateIDs(),
            workspaces: history.getWorkspaces(),
            history: history.getHistory()
        )).first { suggestion in
            let assignments = LayoutAssignment.autoFill(template: suggestion.template, windows: currentWindows)
            return fittedFrames(template: suggestion.template, assignments: assignments) != nil
        }

        selectedTemplateID = suggestion?.template.id
            ?? history.getRecentTemplateIDs().first
            ?? LayoutTemplate.all.first!.id
        let template = templateByID(selectedTemplateID) ?? LayoutTemplate.all[0]
        slotAssignments = LayoutAssignment.autoFill(template: template, windows: currentWindows)
        selectedSavedID = nil
        availableTemplates = fittingTemplates()

        buildUI()
        center()
        animateIn()
        isPresented = true
        // Activate so Apply / keyboard reach the panel reliably.
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        Logger.log(
            "library present template=\(selectedTemplateID) windows=\(currentWindows.count) slots=\(slotAssignments.count)",
            subsystem: "layout"
        )
    }

    public func dismiss() {
        guard isPresented else { return }
        restoreTask?.cancel(); restoreTask = nil
        restoreOperation.cancel()
        isPresented = false
        animateOut { [weak self] in
            guard let self, !self.isPresented else { return }
            self.window?.orderOut(nil)
            self.cleanupUI()
        }
    }

    /// Returns (templateID, displayName) pairs for the most recent layouts.
    /// Used by the menu bar to populate dynamic items without exposing LayoutTemplate.
    public func recentMenuItems(max: Int = 4) -> [(id: String, name: String)] {
        let screen = WindowRuntime.mainUsableScreen()
        let windows = AXWindowOps.allVisible()
        return history.getRecentTemplateIDs().compactMap { id -> (id: String, name: String)? in
            guard let template = templateByID(id) else { return nil }
            let selected = Array(windows.prefix(template.slots.count))
            guard LayoutFitPolicy.frames(template: template, slotIDs: Array(template.slots.prefix(selected.count)).map { $0.id },
                minimums: selected.map { AXWindowOps.minimumSize(for: $0) }, maximums: selected.map { AXWindowOps.maximumSize(for: $0) },
                screen: screen, gap: ReLaySettings.layoutPadding) != nil else { return nil }
            return (id, template.name)
        }.prefix(max).map { $0 }
    }

    /// Instantly tiles visible windows into the named template. Bypasses the Library UI.
    public func quickApply(templateID: String, triggerWindow: AXUIElement?) {
        quickApply(templateID: templateID, triggerWindow: triggerWindow, windows: AXWindowOps.allVisible())
    }

    func quickApply(templateID: String, triggerWindow: AXUIElement?, windows candidates: [AXUIElement]) {
        guard let template = templateByID(templateID) else { return }
        let screen = screenForWindow(triggerWindow)
        guard screen != .zero else { return }

        let windows = LayoutAssignment.orderForQuickApply(
            windows: candidates,
            trigger: triggerWindow
        )
        guard applyFrames(template: template, windows: windows, screen: screen) else { return }

        history.recordApply(event: AppliedLayoutEvent(
            layoutTemplateID: templateID,
            workspacePresetID: nil,
            visibleWindowRoles: [],
            visibleAppBundleIDs: [],
            screenAspectRatio: screen.width / max(screen.height, 1),
            displayCount: NSScreen.screens.count
        ))
    }

    public func promptSaveCurrentFromMenu() {
        if !isPresented { present(triggerWindow: nil) }
        promptSaveLayout()
    }

    public func handleKeyCode(_ code: UInt16) {
        switch code {
        case 53: dismiss()
        case 36, 76: applyLayout()
        default: break
        }
    }

    // MARK: - Build UI
    //
    // Layout (top → bottom):
    //   [Template strip  112pt] ← hero: large horizontal card row
    //   [Canvas          flex ] ← slot assignment area
    //   [App dock         92pt] ← sole drag source

    private func buildUI() {
        guard let panel = window else { return }

        let fx = NSVisualEffectView(frame: panel.contentView!.bounds)
        fx.material = .sidebar
        fx.blendingMode = .behindWindow
        fx.state = .active
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 16
        fx.layer?.masksToBounds = true
        fx.autoresizingMask = [.width, .height]
        panel.contentView = fx

        let root = NSView(frame: fx.bounds)
        root.autoresizingMask = [.width, .height]
        fx.addSubview(root)

        let stripH: CGFloat = 114
        let dockH:  CGFloat = 92
        let w = root.bounds.width
        let h = root.bounds.height

        // Template strip — top hero row
        let strip = LayoutTemplateStrip(
            frame: CGRect(x: 0, y: h - stripH, width: w, height: stripH),
            templates: availableTemplates,
            savedLayouts: offeredWorkspaces(),
            unverifiedSavedIDs: Set(offeredWorkspaces().filter { !shortages($0.slotBundleIDs).isEmpty }.map { $0.id }),
            selectedID: selectedTemplateID,
            onSelect: { [weak self] id in self?.selectTemplate(id) },
            onApplySaved: { [weak self] layout in self?.applySavedLayout(layout) }
        )
        strip.autoresizingMask = [.width, .minYMargin]
        root.addSubview(strip)
        self.templateStrip = strip

        // Separator below strip
        let sep = NSView(frame: CGRect(x: 0, y: h - stripH - 1, width: w, height: 1))
        sep.wantsLayer = true
        sep.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.4).cgColor
        sep.autoresizingMask = [.width, .minYMargin]
        root.addSubview(sep)

        // App dock — bottom
        let dock = LibraryAppDockView(
            frame: CGRect(x: 0, y: 0, width: w, height: dockH),
            apps: dockApps()
        )
        dock.autoresizingMask = [.width]
        root.addSubview(dock)
        self.dockView = dock

        // Canvas — middle, fills remaining space
        let template = templateByID(selectedTemplateID) ?? LayoutTemplate.all[0]
        let canvasY = dockH
        let canvasH = h - stripH - 1 - dockH
        let canvas = LibraryCanvasView(
            frame: CGRect(x: 0, y: canvasY, width: w, height: canvasH),
            template: template,
            assignments: slotAssignments,
            appLibrary: appLibrary,
            onDrop:  { [weak self] slotID, bid in self?.assignApp(bid, toSlot: slotID) },
            onApply: { [weak self] in self?.applyLayout() },
            onSave:  { [weak self] in self?.promptSaveLayout() }
        )
        canvas.autoresizingMask = [.width, .height]
        root.addSubview(canvas)
        self.canvasView = canvas

        // Close button
        fx.addSubview(makeCloseButton(in: fx))

        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isPresented, self.window?.attachedSheet == nil else { return event }
            self.handleKeyCode(event.keyCode)
            return event
        }
        refreshFitUI()
    }

    private func cleanupUI() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        window?.contentView?.subviews.forEach { $0.removeFromSuperview() }
        templateStrip = nil; canvasView = nil; dockView = nil
    }

    private func makeCloseButton(in parent: NSView) -> NSButton {
        let btn = NSButton(frame: CGRect(x: 14, y: parent.bounds.height - 34, width: 14, height: 14))
        btn.bezelStyle = .circular
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 7
        btn.layer?.backgroundColor = NSColor.systemRed.withAlphaComponent(0.85).cgColor
        btn.target = self
        btn.action = #selector(closeButtonTapped)
        btn.autoresizingMask = [.minYMargin]
        return btn
    }

    @objc private func closeButtonTapped() { dismiss() }

    // MARK: - Animations

    private func animateIn() {
        guard let panel = window, let screen = NSScreen.main else { window?.orderFront(nil); return }
        let sf = screen.visibleFrame
        let pw = panel.frame
        let targetOrigin = CGPoint(x: sf.midX - pw.width / 2, y: sf.midY - pw.height / 2)
        panel.setFrameOrigin(CGPoint(x: targetOrigin.x, y: targetOrigin.y - 20))
        panel.alphaValue = 0
        panel.orderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.26
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.46, 0.45, 0.94)
            panel.animator().alphaValue = 1
            panel.animator().setFrameOrigin(targetOrigin)
        }
    }

    private func animateOut(completion: @escaping () -> Void) {
        guard let panel = window else { completion(); return }
        let origin = panel.frame.origin
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
            panel.animator().setFrameOrigin(CGPoint(x: origin.x, y: origin.y - 14))
        }, completionHandler: completion)
    }

    // MARK: - Template Selection

    private func selectTemplate(_ id: String) {
        guard restoreTask == nil else { return }
        guard availableTemplates.contains(where: { $0.id == id }) else { return }
        selectedSavedID = nil
        selectedTemplateID = id
        guard let template = templateByID(id) else { return }
        let selected = selectedWindowItems() ?? []
        slotAssignments = LayoutAssignment.autoFill(template: template, windows: selected.isEmpty ? currentWindows : selected)
        canvasView?.switchTemplate(template, assignments: slotAssignments)
        templateStrip?.setSelected(id)
        refreshFitUI()
    }

    // MARK: - Slot Assignment

    private func assignApp(_ bundleID: String, toSlot slotID: Int) {
        guard restoreTask == nil else { return }
        // An app may own several windows; Apply resolves a distinct one per slot.
        slotAssignments[slotID] = bundleID
        selectedSavedID = nil
        // Update in-place so the spring animation plays on the live slot view
        let appInfo = appLibrary.app(bundleID: bundleID)
        canvasView?.dropApp(appInfo, intoSlot: slotID)
        refreshFitUI()
    }

    // MARK: - Apply

    private func applyLayout() {
        guard restoreTask == nil, let template = templateByID(selectedTemplateID) else { return }
        let assignments = slotAssignments.isEmpty
            ? LayoutAssignment.autoFill(template: template, windows: currentWindows) : slotAssignments
        let savedID = selectedSavedID
        let operationID = restoreOperation.begin()
        canvasView?.setStatus("Opening apps and checking window sizes…", canApply: false)
        restoreTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if self.restoreOperation.finish(operationID) { self.restoreTask = nil } }
            do {
                let restorer = WorkspaceRestorer<AXUIElement>(windows: { self.windowsForBundle($0) }, launch: { id in
                    try await WorkspaceApplicationLauncher.launch(bundleID: id)
                })
                try await restorer.restore(assignments: assignments) { resolved in
                    guard self.restoreOperation.owns(operationID), !Task.isCancelled else { throw CancellationError() }
                    let screen = self.resolveScreen()
                    let ids = assignments.keys.sorted()
                    let windows = ids.compactMap { resolved[$0] }
                    guard let frames = self.fittedFrames(template: template, assignments: assignments, resolved: resolved),
                          frames.count == windows.count else { return false }
                    NotificationCenter.default.post(name: .relayLayoutApplied, object: nil)
                    for window in windows { _ = AXWindowOps.unminimize(window) }
                    return LayoutMotion.apply(windows: windows, frames: frames, duration: 0.24,
                        animated: false, screenHeight: NSScreen.screens.first?.frame.height ?? 0, screen: screen)
                }
                guard self.restoreOperation.owns(operationID), !Task.isCancelled else { return }
                self.history.recordApply(event: AppliedLayoutEvent(layoutTemplateID: template.id, workspacePresetID: nil,
                    visibleWindowRoles: self.currentWindows.map { $0.role }, visibleAppBundleIDs: Array(assignments.values),
                    screenAspectRatio: self.resolveScreen().width / max(1, self.resolveScreen().height), displayCount: NSScreen.screens.count))
                if let savedID { self.history.touchSavedLayout(id: savedID) }
                self.dismiss()
            } catch is CancellationError {
                // Closing the Library cancels a pending restore without later frame writes.
            } catch {
                guard self.restoreOperation.owns(operationID), !Task.isCancelled else { return }
                self.canvasView?.setStatus(error.localizedDescription, canApply: true)
                self.showWorkspaceError(error.localizedDescription)
            }
        }
    }

    // MARK: - Save

    private func promptSaveLayout() {
        guard restoreTask == nil else { return }
        guard let template = templateByID(selectedTemplateID),
              let w = window else { return }
        let alert = NSAlert()
        alert.messageText = "Save Workspace"
        alert.informativeText = "Save this layout and its assigned apps. Restoring opens missing apps; documents and browser tabs are not saved."
        let field = NSTextField(frame: CGRect(x: 0, y: 0, width: 260, height: 22))
        field.placeholderString = template.name
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: w) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            let name = field.stringValue.trimmingCharacters(in: .whitespaces)
            let assignments = self.slotAssignments.isEmpty
                ? LayoutAssignment.autoFill(template: template, windows: self.currentWindows) : self.slotAssignments
            guard !assignments.isEmpty else { self.showWorkspaceError("Assign at least one app before saving."); return }
            let success = self.history.saveSavedLayout(SavedLayout(
                name: name.isEmpty ? template.name : name,
                templateID: self.selectedTemplateID,
                slotBundleIDs: assignments
            ))
            guard success else { self.showWorkspaceError("The workspace could not be saved. Check available disk space and try again."); return }
            self.refreshFitUI()
        }
    }

    private func applySavedLayout(_ layout: SavedLayout) {
        guard restoreTask == nil else { return }
        selectedSavedID = layout.id
        selectedTemplateID = layout.templateID
        slotAssignments = layout.slotBundleIDs
        guard let template = templateByID(layout.templateID) else { return }
        canvasView?.switchTemplate(template, assignments: slotAssignments)
        templateStrip?.setSelected(layout.templateID)
        applyLayout()
    }

    // MARK: - Helpers

    private func windowsForBundle(_ bundleID: String) -> [AXUIElement] {
        guard WindowMutabilityPolicy.decision(for: bundleID) == .allow,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return [] }
        var ref: CFTypeRef?
        AXUIElementCopyAttributeValue(AXUIElementCreateApplication(app.processIdentifier), kAXWindowsAttribute as CFString, &ref)
        let discovered = (ref as? [AXUIElement] ?? []).filter { AXWindowOps.isStandardWindow($0) && AXWindowOps.frame($0) != nil }
        // Captured identities retain the intended windows even after app activation / Stage Manager switches.
        let captured = currentWindows.filter { $0.bundleID == bundleID }.map { $0.element }
            .filter { window in discovered.contains { CFEqual($0, window) } }
        return captured + discovered.filter { window in !captured.contains { CFEqual($0, window) } }
    }

    private func fittedFrames(template: LayoutTemplate, assignments: [Int: String],
                              resolved: [Int: AXUIElement]? = nil) -> [CGRect]? {
        let ids = assignments.keys.sorted()
        var candidates = Dictionary(uniqueKeysWithValues: Set(assignments.values).map { ($0, windowsForBundle($0)) })
        var windows: [AXUIElement] = []
        for id in ids {
            if let window = resolved?[id] { windows.append(window); continue }
            guard let app = assignments[id], var list = candidates[app], !list.isEmpty else { return nil }
            windows.append(list.removeFirst()); candidates[app] = list
        }
        return LayoutFitPolicy.frames(template: template, slotIDs: ids,
            minimums: windows.map { AXWindowOps.minimumSize(for: $0) },
            maximums: windows.map { AXWindowOps.maximumSize(for: $0) },
            screen: resolveScreen(), gap: ReLaySettings.layoutPadding)
    }

    private func fittingTemplates() -> [LayoutTemplate] {
        guard let items = selectedWindowItems() else { return [] }
        let candidates = items.isEmpty ? currentWindows : items
        guard !candidates.isEmpty else { return [] }
        return LayoutTemplate.all.filter { template in
            guard template.slots.count >= candidates.count else { return false }
            let assignments = LayoutAssignment.autoFill(template: template, windows: candidates)
            return assignments.count == candidates.count && fittedFrames(template: template, assignments: assignments) != nil
        }
    }

    private func selectedWindowItems() -> [LayoutWindowItem]? {
        guard let resolved = WorkspaceSelection.resolve(assignments: slotAssignments, windows: windowsForBundle) else { return nil }
        return LayoutAssignment.selectedItems(assignments: slotAssignments, resolved: resolved, captured: currentWindows) { slot, bundleID, window in
            let name = self.appLibrary.app(bundleID: bundleID)?.name
            return LayoutWindowItem(id: "selected-\(slot)", element: window, title: "Window", appName: name,
                bundleID: bundleID, appIcon: nil, role: WindowRoleClassifier.classify(appName: name, windowTitle: "Window"))
        }
    }

    private func shortages(_ assignments: [Int: String]) -> [String: Int] {
        WorkspaceSelection.shortages(assignments: assignments, available: Dictionary(uniqueKeysWithValues:
            Set(assignments.values).map { ($0, windowsForBundle($0).count) }))
    }

    private func offeredWorkspaces() -> [SavedLayout] {
        history.getSavedLayouts().filter { saved in
            guard let template = templateByID(saved.templateID) else { return false }
            let counts = Dictionary(uniqueKeysWithValues: Set(saved.slotBundleIDs.values).map { ($0, windowsForBundle($0).count) })
            return WorkspaceSelection.offer(assignments: saved.slotBundleIDs, available: counts,
                fits: fittedFrames(template: template, assignments: saved.slotBundleIDs) != nil).isOffered
        }
    }

    private func refreshFitUI() {
        guard restoreTask == nil, let template = templateByID(selectedTemplateID) else { return }
        availableTemplates = fittingTemplates()
        templateStrip?.reloadTemplates(availableTemplates)
        let saved = offeredWorkspaces()
        templateStrip?.reloadSaved(saved, unverified: Set(saved.filter { !shortages($0.slotBundleIDs).isEmpty }.map { $0.id }))
        if let frames = fittedFrames(template: template, assignments: slotAssignments) {
            var preview = template
            if !frames.isEmpty {
                let screen = resolveScreen()
                let mapped = Dictionary(uniqueKeysWithValues: zip(slotAssignments.keys.sorted(), frames))
                preview = LayoutTemplate(id: template.id, name: template.name, isSuggested: template.isSuggested,
                    slots: template.slots.map { slot in
                        guard let frame = mapped[slot.id] else { return slot }
                        return LayoutTemplate.Slot(id: slot.id, rect: CGRect(x: (frame.minX - screen.minX) / screen.width,
                            y: (frame.minY - screen.minY) / screen.height, width: frame.width / screen.width,
                            height: frame.height / screen.height), preferredRoles: slot.preferredRoles)
                    }, scoringHints: template.scoringHints)
            }
            canvasView?.switchTemplate(preview, assignments: slotAssignments)
            canvasView?.showOccupiedPreview(slotIDs: Set(slotAssignments.keys))
            canvasView?.setStatus("Fits the display and selected app size limits", canApply: true)
        } else {
            let missing = !shortages(slotAssignments).isEmpty
            canvasView?.setStatus(missing ? "More app windows are needed. Open them or restore to launch missing apps." : "This arrangement cannot fit. Choose another layout or change the apps.",
                                  canApply: missing, applyTitle: missing ? "Check & Restore" : "Cannot Fit")
        }
    }

    private func showWorkspaceError(_ message: String) {
        guard let window else { return }
        let alert = NSAlert(); alert.messageText = "Workspace not restored"; alert.informativeText = message
        alert.addButton(withTitle: "OK"); alert.beginSheetModal(for: window)
    }

    private func dockApps() -> [AppInfo] {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
        var apps = appLibrary.allApps
        apps.sort { a, b in
            let ar = running.contains(a.id), br = running.contains(b.id)
            if ar != br { return ar }
            return a.name < b.name
        }
        return apps
    }

    private func center() {
        guard let screen = NSScreen.main, let panel = window else { return }
        let sf = screen.visibleFrame, pw = panel.frame
        panel.setFrameOrigin(CGPoint(x: sf.midX - pw.width / 2, y: sf.midY - pw.height / 2))
    }

    private func axWindow(forBundleID id: String) -> AXUIElement? {
        // Prefer the element captured at present() — same Space, same window.
        if let item = currentWindows.first(where: { $0.bundleID == id }) {
            return item.element
        }
        guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == id }) else { return nil }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &ref) == .success,
              let windows = ref as? [AXUIElement] else { return nil }
        return windows.first(where: { AXWindowOps.isStandardWindow($0) })
            ?? windows.first
    }

    private func resolveScreen() -> CGRect {
        if let tw = triggerWindow, let frame = AXWindowOps.frame(tw), !frame.isEmpty {
            let screen = WindowRuntime.usableScreen(containing: frame)
            if screen != .zero { return screen }
        }
        for item in currentWindows {
            if let frame = AXWindowOps.frame(item.element), !frame.isEmpty {
                let screen = WindowRuntime.usableScreen(containing: frame)
                if screen != .zero { return screen }
            }
        }
        return WindowRuntime.mainUsableScreen()
    }

    private func makeWindowItems(triggerWindow: AXUIElement?) -> [LayoutWindowItem] {
        var items: [LayoutWindowItem] = []
        let order = WindowServerList.onScreenOrder()
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            var ref: CFTypeRef?
            guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &ref) == .success,
                  let windows = ref as? [AXUIElement] else { continue }
            for (index, win) in windows.enumerated() where AXWindowOps.isStandardWindow(win) {
                guard let frame = AXWindowOps.frame(win),
                      WindowServerList.zOrder(of: frame, pid: app.processIdentifier, in: order, tolerance: 24) != nil
                else { continue }
                let title = AXWindowOps.title(win)
                let role  = WindowRoleClassifier.classify(appName: app.localizedName, windowTitle: title)
                var isActive = false
                if let tw = triggerWindow {
                    var twPID: pid_t = 0, wPID: pid_t = 0
                    AXUIElementGetPid(tw, &twPID); AXUIElementGetPid(win, &wPID)
                    isActive = twPID == wPID
                } else { isActive = app == NSWorkspace.shared.frontmostApplication }
                var item = LayoutWindowItem(
                    id: "\(app.processIdentifier)-\(index)", element: win, title: title,
                    appName: app.localizedName, bundleID: app.bundleIdentifier,
                    appIcon: app.icon, role: role
                )
                item.isActive = isActive
                items.append(item)
            }
        }
        return items
    }

    private func templateByID(_ id: String) -> LayoutTemplate? {
        LayoutTemplate.all.first(where: { $0.id == id })
    }

    private func screenForWindow(_ window: AXUIElement?) -> CGRect {
        if let window, let frame = AXWindowOps.frame(window), !frame.isEmpty {
            return WindowRuntime.usableScreen(containing: frame)
        }
        return WindowRuntime.mainUsableScreen()
    }

    @discardableResult private func applyFrames(template: LayoutTemplate, windows: [AXUIElement], screen: CGRect) -> Bool {
        var movable: [AXUIElement] = []
        var frames: [CGRect] = []
        var skipped = 0
        for (i, slot) in template.slots.enumerated() where i < windows.count {
            let win = windows[i]
            let bundleID = AXWindowOps.bundleID(for: win)
            guard WindowMutabilityPolicy.decision(for: bundleID) == .allow else { skipped += 1; continue }
            movable.append(win)
            frames.append(LayoutAssignment.frameForSlot(slot, in: screen))
        }
        guard let fitted = LayoutFitPolicy.frames(template: template,
            slotIDs: Array(template.slots.prefix(movable.count)).map { $0.id },
            minimums: movable.map { AXWindowOps.minimumSize(for: $0) }, maximums: movable.map { AXWindowOps.maximumSize(for: $0) },
            screen: screen, gap: ReLaySettings.layoutPadding) else { return false }
        frames = fitted
        var applied = movable.count
        if applied > 0 {
            let height = NSScreen.screens.first?.frame.height ?? 0
            let success = LayoutMotion.apply(
                windows: movable,
                frames: frames,
                duration: 0.01,
                animated: false,
                screenHeight: height,
                plan: .spatial(frames),
                screen: screen
            )
            if success {
                NotificationCenter.default.post(name: .relayLayoutApplied, object: nil)
            } else {
                skipped += applied
                applied = 0
            }
        }
        Logger.log("quickApply template=\(template.id) applied=\(applied) skipped=\(skipped)", subsystem: "layout")
        return applied > 0
    }

}

// MARK: - LayoutTemplateStrip

final class LayoutTemplateStrip: NSView {
    private var onSelect: (String) -> Void
    private var onApplySaved: (SavedLayout) -> Void
    private var selectedID: String
    private var templates: [LayoutTemplate]
    private var savedLayouts: [SavedLayout]
    private var unverifiedSavedIDs: Set<UUID>
    private var cardViews: [LayoutTemplateCard] = []
    private var scrollView: NSScrollView!
    private var stackView: NSStackView!

    init(frame: CGRect,
         templates: [LayoutTemplate],
         savedLayouts: [SavedLayout],
         unverifiedSavedIDs: Set<UUID> = [],
         selectedID: String,
         onSelect: @escaping (String) -> Void,
         onApplySaved: @escaping (SavedLayout) -> Void) {
        self.templates    = templates
        self.savedLayouts = savedLayouts
        self.unverifiedSavedIDs = unverifiedSavedIDs
        self.selectedID   = selectedID
        self.onSelect     = onSelect
        self.onApplySaved = onApplySaved
        super.init(frame: frame)
        wantsLayer = true
        build()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        subviews.forEach { $0.removeFromSuperview() }
        cardViews = []

        stackView = NSStackView()
        stackView.orientation = .horizontal
        stackView.spacing = 8
        stackView.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)
        stackView.alignment = .centerY

        // Template cards
        for template in templates {
            addCard(templateID: template.id, name: template.name, template: template, saved: nil)
        }

        // Saved layouts — separated by a thin rule
        if !savedLayouts.isEmpty {
            let rule = NSView()
            rule.wantsLayer = true
            rule.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.4).cgColor
            rule.widthAnchor.constraint(equalToConstant: 1).isActive = true
            rule.heightAnchor.constraint(equalToConstant: 60).isActive = true
            stackView.addArrangedSubview(rule)

            for saved in savedLayouts {
                let template = LayoutTemplate.all.first(where: { $0.id == saved.templateID })
                addCard(templateID: saved.templateID, name: saved.name + (unverifiedSavedIDs.contains(saved.id) ? " · Check fit" : ""), template: template, saved: saved)
            }
        }

        let totalW = CGFloat(cardViews.count) * (148 + 8) + 32 + CGFloat(savedLayouts.isEmpty ? 0 : 17)
        stackView.frame = CGRect(x: 0, y: 0, width: max(totalW, bounds.width), height: bounds.height)

        scrollView = NSScrollView(frame: bounds)
        scrollView.documentView = stackView
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller   = false
        scrollView.drawsBackground       = false
        scrollView.autoresizingMask      = [.width, .height]
        addSubview(scrollView)
    }

    private func addCard(templateID: String, name: String, template: LayoutTemplate?, saved: SavedLayout?) {
        let card = LayoutTemplateCard(
            templateID: templateID,
            name: name,
            template: template,
            isSaved: saved != nil,
            isSelected: templateID == selectedID,
            onTap: { [weak self] in
                if let saved { self?.onApplySaved(saved) } else { self?.onSelect(templateID) }
            }
        )
        card.setAccessibilityElement(true)
        card.setAccessibilityRole(.button)
        card.setAccessibilityLabel(saved.map { "Restore workspace \($0.name)" } ?? "Layout \(name)")
        card.toolTip = saved.map { unverifiedSavedIDs.contains($0.id)
            ? "Open missing apps and check all window sizes before restoring" : "Restore this workspace; current app windows fit" } ?? "Use this layout"
        stackView.addArrangedSubview(card)
        cardViews.append(card)
    }

    func setSelected(_ id: String) {
        selectedID = id
        for card in cardViews { card.setSelected(card.templateID == id) }
    }

    func reloadSaved(_ saved: [SavedLayout], unverified: Set<UUID> = []) {
        savedLayouts = saved
        unverifiedSavedIDs = unverified
        build()
    }

    func reloadTemplates(_ templates: [LayoutTemplate]) {
        self.templates = templates
        build()
    }
}

// MARK: - LayoutTemplateCard

final class LayoutTemplateCard: NSView {
    let templateID: String
    private let name: String
    private let template: LayoutTemplate?
    private let isSaved: Bool
    private var isSelected: Bool
    private var isHovered = false
    private var onTap: () -> Void

    init(templateID: String, name: String, template: LayoutTemplate?,
         isSaved: Bool, isSelected: Bool, onTap: @escaping () -> Void) {
        self.templateID = templateID
        self.name       = name
        self.template   = template
        self.isSaved    = isSaved
        self.isSelected = isSelected
        self.onTap      = onTap
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 148).isActive = true
        heightAnchor.constraint(equalToConstant: 90).isActive = true
        refreshBackground()
    }

    required init?(coder: NSCoder) { fatalError() }

    func setSelected(_ selected: Bool) {
        guard isSelected != selected else { return }
        isSelected = selected
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            self.animator().layer?.backgroundColor = self.cardBG().cgColor
        }
        needsDisplay = true
    }

    private func cardBG() -> NSColor {
        if isSelected { return .controlAccentColor }
        if isHovered  { return NSColor.controlAccentColor.withAlphaComponent(0.14) }
        return NSColor.quaternaryLabelColor.withAlphaComponent(0.35)
    }

    private func refreshBackground() {
        layer?.backgroundColor = cardBG().cgColor
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let previewRect = CGRect(x: 10, y: 22, width: bounds.width - 20, height: bounds.height - 38)
        let gap: CGFloat = 2.5

        let slotFill   = isSelected ? NSColor.white.withAlphaComponent(0.28) : NSColor.labelColor.withAlphaComponent(0.13)
        let slotStroke = isSelected ? NSColor.white.withAlphaComponent(0.45) : NSColor.labelColor.withAlphaComponent(0.22)

        if let template {
            for slot in template.slots {
                let r = CGRect(
                    x:      previewRect.minX + slot.rect.minX * previewRect.width  + gap,
                    y:      previewRect.minY + slot.rect.minY * previewRect.height + gap,
                    width:  slot.rect.width  * previewRect.width  - gap * 2,
                    height: slot.rect.height * previewRect.height - gap * 2
                )
                let path = NSBezierPath(roundedRect: r, xRadius: 3.5, yRadius: 3.5)
                slotFill.setFill();   path.fill()
                slotStroke.setStroke(); path.lineWidth = 0.75; path.stroke()
            }
        }

        let color: NSColor = isSelected ? .white : .labelColor
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: isSelected ? .medium : .regular),
            .foregroundColor: color
        ]
        name.draw(in: CGRect(x: 10, y: 6, width: bounds.width - 20, height: 16), withAttributes: attrs)

        if isSaved {
            let badgeColor = isSelected ? NSColor.white.withAlphaComponent(0.7) : NSColor.controlAccentColor
            let img = NSImage(systemSymbolName: "bookmark.fill", accessibilityDescription: nil)!
            img.size = NSSize(width: 9, height: 11)
            let tinted = img.copy() as! NSImage
            tinted.lockFocus()
            badgeColor.set()
            NSRect(origin: .zero, size: tinted.size).fill(using: .sourceAtop)
            tinted.unlockFocus()
            tinted.draw(in: CGRect(x: bounds.width - 16, y: bounds.height - 16, width: 9, height: 11))
        }
    }

    override func mouseDown(with event: NSEvent) { onTap() }

    override func mouseEntered(with event: NSEvent) {
        guard !isSelected else { return }
        isHovered = true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.1
            self.animator().layer?.backgroundColor = self.cardBG().cgColor
        }
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        guard !isSelected else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.1
            self.animator().layer?.backgroundColor = self.cardBG().cgColor
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil
        ))
    }
}

// MARK: - LibraryCanvasView

final class LibraryCanvasView: NSView {
    private var previewOccupied: Set<Int>?
    private var applyButton: NSButton?
    private var statusLabel: NSTextField?
    private var template: LayoutTemplate
    private var assignments: [Int: String]
    private let appLibrary: AppLibraryStore
    private var onDrop: (Int, String) -> Void
    private var onApply: () -> Void
    private var onSave: () -> Void
    private var slotViews: [Int: LibrarySlotView] = [:]
    private var canvasArea: NSView!

    init(frame: CGRect, template: LayoutTemplate, assignments: [Int: String],
         appLibrary: AppLibraryStore,
         onDrop:  @escaping (Int, String) -> Void,
         onApply: @escaping () -> Void,
         onSave:  @escaping () -> Void) {
        self.template    = template
        self.assignments = assignments
        self.appLibrary  = appLibrary
        self.onDrop      = onDrop
        self.onApply     = onApply
        self.onSave      = onSave
        super.init(frame: frame)
        wantsLayer = true
        buildCanvas()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func buildCanvas() {
        subviews.forEach { $0.removeFromSuperview() }
        slotViews = [:]

        let nameLabel = NSTextField(labelWithString: template.name)
        nameLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        nameLabel.textColor = .labelColor
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(nameLabel)

        let hint = NSTextField(labelWithString: "Drag apps from the shelf below into slots")
        statusLabel = hint
        hint.font = .systemFont(ofSize: 11.5)
        hint.textColor = .tertiaryLabelColor
        hint.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hint)

        canvasArea = NSView()
        canvasArea.wantsLayer = true
        canvasArea.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.05).cgColor
        canvasArea.layer?.cornerRadius = 14
        canvasArea.translatesAutoresizingMaskIntoConstraints = false
        addSubview(canvasArea)

        let applyBtn = makeApplyButton()
        addSubview(applyBtn)
        let saveBtn = NSButton(title: "Save Workspace…", target: self, action: #selector(saveTapped))
        saveBtn.bezelStyle = .roundRect
        saveBtn.translatesAutoresizingMaskIntoConstraints = false
        addSubview(saveBtn)

        NSLayoutConstraint.activate([
            nameLabel.topAnchor.constraint(equalTo: topAnchor, constant: 22),
            nameLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 28),

            hint.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 2),
            hint.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 28),

            canvasArea.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 14),
            canvasArea.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 28),
            canvasArea.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -28),
            canvasArea.bottomAnchor.constraint(equalTo: applyBtn.topAnchor, constant: -14),

            applyBtn.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -20),
            applyBtn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -28),
            applyBtn.widthAnchor.constraint(equalToConstant: 140),
            applyBtn.heightAnchor.constraint(equalToConstant: 34),

            saveBtn.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -20),
            saveBtn.trailingAnchor.constraint(equalTo: applyBtn.leadingAnchor, constant: -8),
            saveBtn.heightAnchor.constraint(equalToConstant: 34),
        ])

        layoutSubtreeIfNeeded()
        buildSlots()
    }

    private func makeApplyButton() -> NSButton {
        let btn = NSButton(title: "Apply Layout", target: self, action: #selector(applyTapped))
        applyButton = btn
        btn.bezelStyle = .roundRect
        btn.wantsLayer = true
        btn.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        btn.layer?.cornerRadius = 8
        btn.contentTintColor = .white
        btn.font = .systemFont(ofSize: 13, weight: .medium)
        btn.translatesAutoresizingMaskIntoConstraints = false
        return btn
    }

    private func buildSlots() {
        slotViews.values.forEach { $0.removeFromSuperview() }
        slotViews = [:]
        let aw = canvasArea.bounds.width, ah = canvasArea.bounds.height
        guard aw > 10, ah > 10 else {
            DispatchQueue.main.async { [weak self] in self?.buildSlots() }
            return
        }
        let pad: CGFloat = 16
        let vacancies = template.slots.filter { previewOccupied != nil && !previewOccupied!.contains($0.id) }
        let shelf: CGFloat = vacancies.isEmpty ? 0 : 64
        let inner = CGRect(x: pad, y: pad + shelf, width: aw - pad * 2, height: max(1, ah - pad * 2 - shelf))
        for slot in template.slots {
            var f = CGRect(
                x: inner.minX + slot.rect.minX * inner.width,
                y: inner.maxY - slot.rect.maxY * inner.height,
                width: slot.rect.width * inner.width,
                height: slot.rect.height * inner.height
            ).insetBy(dx: 5, dy: 5)
            if let index = vacancies.firstIndex(where: { $0.id == slot.id }) {
                let width = min(128, (aw - pad * 2) / CGFloat(max(1, vacancies.count)) - 8)
                f = CGRect(x: pad + CGFloat(index) * (width + 8), y: 24, width: width, height: 36)
            }
            let appInfo = assignments[slot.id].flatMap { appLibrary.app(bundleID: $0) }
            let sv = LibrarySlotView(frame: f, slotID: slot.id, appInfo: appInfo) { [weak self] bid in
                self?.onDrop(slot.id, bid)
            }
            canvasArea.addSubview(sv)
            sv.toolTip = vacancies.contains(where: { $0.id == slot.id }) ? "Add an app; empty slots reserve no space" : appInfo?.name
            slotViews[slot.id] = sv
        }
        if !vacancies.isEmpty {
            let label = NSTextField(labelWithString: "Add apps — empty slots reserve no space")
            label.font = .systemFont(ofSize: 10); label.textColor = .secondaryLabelColor
            label.frame = CGRect(x: pad, y: 5, width: aw - pad * 2, height: 14)
            canvasArea.addSubview(label)
        }
    }

    func switchTemplate(_ template: LayoutTemplate, assignments: [Int: String] = [:]) {
        self.template = template
        self.assignments = assignments
        previewOccupied = nil
        buildCanvas()
    }

    func dropApp(_ appInfo: AppInfo?, intoSlot slotID: Int) {
        guard let sv = slotViews[slotID] else { return }
        sv.assignApp(appInfo)
    }

    func setStatus(_ message: String, canApply: Bool, applyTitle: String = "Apply Layout") {
        statusLabel?.stringValue = message
        statusLabel?.toolTip = message
        applyButton?.isEnabled = canApply
        applyButton?.title = applyTitle
    }

    func showOccupiedPreview(slotIDs: Set<Int>) {
        previewOccupied = slotIDs
        canvasArea.subviews.forEach { $0.removeFromSuperview() }
        buildSlots()
    }

    @objc private func applyTapped() { onApply() }
    @objc private func saveTapped()  { onSave()  }
}

// MARK: - LibrarySlotView

final class LibrarySlotView: NSView {
    private let slotID: Int
    private var appInfo: AppInfo?
    private var onDrop: (String) -> Void
    private var isDropTarget = false

    init(frame: CGRect, slotID: Int, appInfo: AppInfo?, onDrop: @escaping (String) -> Void) {
        self.slotID  = slotID
        self.appInfo = appInfo
        self.onDrop  = onDrop
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.borderWidth  = 1.5
        registerForDraggedTypes([kLayoutAppPasteboardType])
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    func assignApp(_ info: AppInfo?) {
        appInfo = info
        refresh()
        let spring = CASpringAnimation(keyPath: "transform.scale")
        spring.fromValue   = 1.08
        spring.toValue     = 1.0
        spring.mass        = 1
        spring.stiffness   = 280
        spring.damping     = 20
        spring.duration    = spring.settlingDuration
        layer?.add(spring, forKey: "spring")
    }

    private func refresh() {
        subviews.forEach { $0.removeFromSuperview() }
        layer?.borderColor = isDropTarget
            ? NSColor.controlAccentColor.cgColor
            : NSColor.separatorColor.withAlphaComponent(0.6).cgColor
        layer?.backgroundColor = isDropTarget
            ? NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor
            : NSColor.controlBackgroundColor.withAlphaComponent(0.5).cgColor

        if let app = appInfo {
            let iconSize: CGFloat = min(bounds.width, bounds.height) * 0.44
            let iv = NSImageView(image: app.icon ?? fallbackIcon())
            iv.imageScaling = .scaleProportionallyUpOrDown
            iv.frame = CGRect(x: (bounds.width - iconSize) / 2,
                              y: (bounds.height - iconSize) / 2 + 10,
                              width: iconSize, height: iconSize)
            addSubview(iv)

            let label = NSTextField(labelWithString: app.name)
            label.font = .systemFont(ofSize: 10, weight: .medium)
            label.textColor = .secondaryLabelColor
            label.alignment = .center
            label.lineBreakMode = .byTruncatingTail
            label.frame = CGRect(x: 4, y: 8, width: bounds.width - 8, height: 14)
            addSubview(label)
        } else {
            let plus = NSTextField(labelWithString: "+")
            plus.font = .systemFont(ofSize: 26, weight: .ultraLight)
            plus.textColor = .quaternaryLabelColor
            plus.alignment = .center
            plus.frame = CGRect(x: 0, y: (bounds.height - 34) / 2, width: bounds.width, height: 34)
            addSubview(plus)
        }
    }

    private func fallbackIcon() -> NSImage {
        NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) ?? NSImage(size: NSSize(width: 40, height: 40))
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingPasteboard.string(forType: kLayoutAppPasteboardType) != nil else { return [] }
        isDropTarget = true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.1
            self.animator().layer?.borderColor     = NSColor.controlAccentColor.cgColor
            self.animator().layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
        }
        let pulse = CABasicAnimation(keyPath: "transform.scale")
        pulse.fromValue = 1.0; pulse.toValue = 1.04
        pulse.duration  = 0.1; pulse.autoreverses = true
        layer?.add(pulse, forKey: "pulse")
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isDropTarget = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            self.animator().layer?.borderColor     = NSColor.separatorColor.withAlphaComponent(0.6).cgColor
            self.animator().layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.5).cgColor
        }
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        isDropTarget = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            self.animator().layer?.borderColor     = NSColor.separatorColor.withAlphaComponent(0.6).cgColor
            self.animator().layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.5).cgColor
        }
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let bid = sender.draggingPasteboard.string(forType: kLayoutAppPasteboardType) else { return false }
        onDrop(bid)
        return true
    }
}

// MARK: - LibraryAppDockView

final class LibraryAppDockView: NSView {
    private var apps: [AppInfo]
    private var scrollView: NSScrollView!
    private var stackView: NSStackView!
    private var searchField: NSSearchField!

    init(frame: CGRect, apps: [AppInfo]) {
        self.apps = apps
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.035).cgColor
        buildDock()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func buildDock() {
        subviews.forEach { $0.removeFromSuperview() }

        let sep = NSView(frame: CGRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1))
        sep.wantsLayer = true
        sep.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.4).cgColor
        sep.autoresizingMask = [.width, .minYMargin]
        addSubview(sep)

        searchField = NSSearchField(frame: CGRect(x: bounds.width - 186, y: (bounds.height - 24) / 2, width: 166, height: 24))
        searchField.placeholderString = "Search apps…"
        searchField.font = .systemFont(ofSize: 11)
        searchField.autoresizingMask = [.minXMargin]
        searchField.target = self
        searchField.action = #selector(searchChanged)
        addSubview(searchField)

        scrollView = NSScrollView(frame: CGRect(x: 4, y: 2, width: bounds.width - 206, height: bounds.height - 4))
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller   = false
        scrollView.drawsBackground       = false
        scrollView.autoresizingMask      = [.width]

        stackView = NSStackView()
        stackView.orientation = .horizontal
        stackView.spacing     = 6
        stackView.edgeInsets  = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        stackView.alignment   = .centerY

        rebuildItems(apps.prefix(80))
        scrollView.documentView = stackView
        addSubview(scrollView)
    }

    private func rebuildItems(_ source: any Collection<AppInfo>) {
        stackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let items = Array(source)
        for app in items { stackView.addArrangedSubview(LibraryAppItemView(app: app)) }
        let w = max(CGFloat(items.count) * 64, scrollView.bounds.width)
        stackView.frame = CGRect(x: 0, y: 0, width: w, height: bounds.height - 4)
    }

    @objc private func searchChanged() {
        let q = searchField.stringValue
        let filtered = q.isEmpty ? apps : apps.filter { $0.name.localizedCaseInsensitiveContains(q) }
        rebuildItems(filtered.prefix(80))
    }
}

// MARK: - LibraryAppItemView

final class LibraryAppItemView: NSView, NSDraggingSource {
    private let app: AppInfo
    private var mouseDownPoint: NSPoint = .zero
    private var dragging = false

    init(app: AppInfo) {
        self.app = app
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 58).isActive = true
        heightAnchor.constraint(equalToConstant: bounds.height > 0 ? bounds.height : 80).isActive = true
        buildView()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func buildView() {
        let iconSize: CGFloat = 38
        let iv = NSImageView(frame: CGRect(x: (58 - iconSize) / 2, y: 24, width: iconSize, height: iconSize))
        iv.image = app.icon
        iv.imageScaling = .scaleProportionallyUpOrDown
        addSubview(iv)
        let label = NSTextField(labelWithString: app.name)
        label.font = .systemFont(ofSize: 9)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.frame = CGRect(x: 2, y: 5, width: 54, height: 14)
        addSubview(label)
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = event.locationInWindow
        dragging = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.08
            self.animator().layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.15).cgColor
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !dragging else { return }
        let loc = event.locationInWindow
        let dx = loc.x - mouseDownPoint.x
        let dy = loc.y - mouseDownPoint.y
        guard dx * dx + dy * dy > 16 else { return }
        dragging = true
        layer?.backgroundColor = nil

        let icon = app.icon ?? NSImage(size: NSSize(width: 38, height: 38))
        let dragImg = NSImage(size: NSSize(width: 40, height: 40))
        dragImg.lockFocus()
        icon.draw(in: NSRect(origin: .zero, size: dragImg.size))
        dragImg.unlockFocus()

        let pb = NSPasteboardItem()
        pb.setString(app.id, forType: kLayoutAppPasteboardType)
        let item = NSDraggingItem(pasteboardWriter: pb)
        item.setDraggingFrame(CGRect(x: 9, y: 20, width: 40, height: 40), contents: dragImg)

        let session = beginDraggingSession(with: [item], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    override func mouseUp(with event: NSEvent) {
        dragging = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            self.animator().layer?.backgroundColor = NSColor.clear.cgColor
        }
    }

    override func mouseEntered(with event: NSEvent) {
        guard !dragging else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.1
            self.animator().layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.06).cgColor
        }
    }

    override func mouseExited(with event: NSEvent) {
        guard !dragging else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.1
            self.animator().layer?.backgroundColor = NSColor.clear.cgColor
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil))
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        return .copy
    }
}
