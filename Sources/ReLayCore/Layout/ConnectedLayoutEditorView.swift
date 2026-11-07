import AppKit

/// A local, top-left-coordinate layout preview. Never reads or writes application windows.
public final class ConnectedLayoutEditorView: NSView {
    public private(set) var draft: ConnectedLayout
    public private(set) var selectedBlockID: Int
    private var assignments: [Int: String]
    private let appLibrary: AppLibraryStore
    private var screenSize: CGSize
    private(set) var minimums: [Int: CGSize]
    var interactionEnabled = true { didSet { refresh() } }
    private var maximums: [Int: CGSize]
    private let gap: CGFloat
    private var rejectionMessage: String?
    private let onChange: (ConnectedLayout) -> Void
    private let onAssign: (Int, String) -> Void
    private let onClear: (Int) -> Void
    private let addButton = NSButton(title: "Add block", target: nil, action: nil)
    private let removeButton = NSButton(title: "Remove block", target: nil, action: nil)
    private let clearButton = NSButton(title: "Clear app", target: nil, action: nil)
    private static let appType = NSPasteboard.PasteboardType("com.relay.layoutapp")
    private var gesture: (original: ConnectedLayout, id: Int, start: CGPoint, edges: [ConnectedLayout.Edge])?
    private var dropTarget: Int?
    private var didDrag = false
    private var frameCache: [Int: CGRect]?

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    public init(frame: CGRect, layout: ConnectedLayout, assignments: [Int: String], appLibrary: AppLibraryStore = .shared, screenSize: CGSize, minimums: [Int: CGSize] = [:], maximums: [Int: CGSize] = [:], gap: CGFloat = 8, onChange: @escaping (ConnectedLayout) -> Void, onAssign: @escaping (Int, String) -> Void, onClear: @escaping (Int) -> Void) {
        draft = layout
        selectedBlockID = layout.blockIDs.first ?? 0
        self.assignments = assignments
        self.appLibrary = appLibrary
        self.screenSize = screenSize
        self.minimums = minimums
        self.maximums = maximums
        self.gap = gap.isFinite ? max(0, gap) : 8
        self.onChange = onChange
        self.onAssign = onAssign
        self.onClear = onClear
        super.init(frame: frame)
        for button in [addButton, removeButton, clearButton] {
            button.bezelStyle = .rounded
            button.target = self
            button.setAccessibilityLabel(button.title)
            addSubview(button)
        }
        addButton.action = #selector(addBlock)
        removeButton.action = #selector(removeSelectedBlock)
        clearButton.action = #selector(clearSelectedApp)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Connected layout editor. Select a block; drag its body to swap, or its handles to resize. Preview only.")
        registerForDraggedTypes([Self.appType])
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    public func update(layout: ConnectedLayout, assignments: [Int: String], screenSize: CGSize, minimums: [Int: CGSize] = [:], maximums: [Int: CGSize] = [:]) {
        gesture = nil
        dropTarget = nil
        rejectionMessage = nil
        draft = layout
        self.assignments = assignments
        self.screenSize = screenSize
        self.minimums = minimums
        self.maximums = maximums
        refresh()
    }

    private var screen: CGRect { CGRect(origin: .zero, size: screenSize) }
    private var hasScreen: Bool { screenSize.width.isFinite && screenSize.height.isFinite && screenSize.width > 0 && screenSize.height > 0 }
    private func valid(_ layout: ConnectedLayout) -> Bool {
        hasScreen && layout.frames(in: screen, minimums: minimums, maximums: maximums, gap: gap) != nil
    }
    private var canvas: CGRect {
        let area = CGRect(x: 16, y: 76, width: max(0, bounds.width - 32), height: max(0, bounds.height - 92))
        guard hasScreen else { return area }
        let scale = min(area.width / screenSize.width, area.height / screenSize.height)
        let size = CGSize(width: screenSize.width * scale, height: screenSize.height * scale)
        return CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
    }
    private var tileFrames: [Int: CGRect] {
        if let frameCache { return frameCache }
        let mapped = previewFrames(for: draft)
        frameCache = mapped
        return mapped
    }
    private func previewFrames(for layout: ConnectedLayout) -> [Int: CGRect] {
        guard hasScreen, canvas.width > 0, canvas.height > 0 else { return [:] }
        let fallback = Dictionary(uniqueKeysWithValues: layout.blockIDs.map { ($0, CGSize(width: 0.001, height: 0.001)) })
        let frames = layout.frames(in: screen, minimums: minimums, maximums: maximums, gap: gap)
            ?? layout.frames(in: screen, minimums: fallback, maximums: [:], gap: gap) ?? [:]
        let mapped = frames.mapValues { rect in
            CGRect(x: canvas.minX + rect.minX / screenSize.width * canvas.width,
                   y: canvas.minY + rect.minY / screenSize.height * canvas.height,
                   width: rect.width / screenSize.width * canvas.width,
                   height: rect.height / screenSize.height * canvas.height)
        }
        return mapped
    }
    private func block(at point: CGPoint) -> Int? { draft.blockIDs.first { tileFrames[$0]?.contains(point) == true } }
    private func refresh() {
        frameCache = nil
        if !draft.blockIDs.contains(selectedBlockID) { selectedBlockID = draft.blockIDs.first ?? 0 }
        addButton.isEnabled = interactionEnabled && draft.blockIDs.count < 6
        removeButton.isEnabled = interactionEnabled && draft.blockIDs.count > 1
        clearButton.isEnabled = interactionEnabled && assignments[selectedBlockID] != nil
        setAccessibilityHelp(statusHint)
        needsDisplay = true
    }
    private func adopt(_ candidate: ConnectedLayout) {
        guard interactionEnabled else { return }
        guard candidate != draft, valid(candidate) else { return }
        draft = candidate
        rejectionMessage = nil
        refresh()
        onChange(candidate)
    }
    @objc public func addBlock() {
        guard draft.blockIDs.count < 6 else { return }
        var candidate = draft
        guard candidate.split(blockID: selectedBlockID), valid(candidate) else {
            rejectionMessage = "Cannot add a block: app size limits and spacing won’t fit. Resize blocks, clear an app, or use a larger screen."
            refresh()
            return
        }
        adopt(candidate)
    }
    @objc public func removeSelectedBlock() {
        guard draft.blockIDs.count > 1 else { return }
        var candidate = draft
        if candidate.remove(blockID: selectedBlockID) { adopt(candidate) }
    }
    @objc private func clearSelectedApp() {
        guard interactionEnabled else { return }
        guard assignments[selectedBlockID] != nil else { return }
        assignments.removeValue(forKey: selectedBlockID)
        refresh()
        onClear(selectedBlockID)
    }
    public override func layout() {
        super.layout()
        frameCache = nil
        let width = max(0, min(100, (bounds.width - 40) / 3))
        for (index, button) in [addButton, removeButton, clearButton].enumerated() {
            button.frame = CGRect(x: 12 + CGFloat(index) * (width + 8), y: 10, width: width, height: 28)
        }
        needsDisplay = true
    }
    private var statusHint: String {
        rejectionMessage ?? (valid(draft) ? "Drag blocks to swap • Drag handles to resize • Drop an app" : "Doesn’t fit this screen. Resize blocks, remove one, or choose smaller apps.")
    }
    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        (statusHint as NSString).draw(in: CGRect(x: 16, y: 46, width: max(0, bounds.width - 32), height: 28), withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: valid(draft) && rejectionMessage == nil ? NSColor.secondaryLabelColor : NSColor.systemOrange])
        for id in draft.blockIDs {
            guard let rect = tileFrames[id] else { continue }
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 2, dy: 2), xRadius: 7, yRadius: 7)
            (dropTarget == id ? NSColor.controlAccentColor.withAlphaComponent(0.25) : NSColor.controlBackgroundColor).setFill()
            path.fill()
            (selectedBlockID == id ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
            path.lineWidth = selectedBlockID == id ? 2 : 1
            path.stroke()
            let app = assignments[id].flatMap { appLibrary.app(bundleID: $0) }
            let text = app?.name ?? assignments[id] ?? "Drop an app"
            if let icon = app?.icon, rect.width > 48, rect.height > 64 {
                icon.draw(in: CGRect(x: rect.midX - 14, y: rect.midY - 30, width: 28, height: 28), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            style.lineBreakMode = .byTruncatingTail
            (text as NSString).draw(in: CGRect(x: rect.minX + 10, y: rect.midY + 3, width: max(0, rect.width - 20), height: 20), withAttributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor, .paragraphStyle: style])
            if selectedBlockID == id {
                NSColor.controlAccentColor.setFill()
                for point in handlePoints(rect) { NSBezierPath(ovalIn: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)).fill() }
            }
        }
    }
    private func handlePoints(_ r: CGRect) -> [CGPoint] {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.midY), CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
    }
    public override func mouseDown(with event: NSEvent) {
        guard interactionEnabled else { return }
        let point = convert(event.locationInWindow, from: nil)
        let frames = tileFrames
        let handleID = draft.blockIDs.first { id in
            guard id == selectedBlockID, let r = frames[id] else { return false }
            return handlePoints(r).contains { hypot($0.x - point.x, $0.y - point.y) <= 9 }
        }
        guard let id = handleID ?? block(at: point), let rect = frames[id] else { return }
        selectedBlockID = id
        var edges: [ConnectedLayout.Edge] = []
        if handleID != nil {
            if abs(point.x - rect.minX) <= 9 { edges.append(.left) }
            else if abs(point.x - rect.maxX) <= 9 { edges.append(.right) }
            if abs(point.y - rect.minY) <= 9 { edges.append(.top) }
            else if abs(point.y - rect.maxY) <= 9 { edges.append(.bottom) }
        }
        gesture = (draft, id, point, edges)
        didDrag = false
        window?.makeFirstResponder(self)
        refresh()
    }
    public override func mouseDragged(with event: NSEvent) {
        guard interactionEnabled else { return }
        guard let gesture else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - gesture.start.x, point.y - gesture.start.y) > 3 || didDrag else { return }
        didDrag = true
        if gesture.edges.isEmpty {
            previewBodyDrag(at: point)
        } else {
            guard canvas.width > 0, canvas.height > 0 else { return }
            let position = CGPoint(x: (point.x - canvas.minX) / canvas.width * screenSize.width, y: (point.y - canvas.minY) / canvas.height * screenSize.height)
            var candidate = gesture.original
            var resized = false
            for edge in gesture.edges {
                if candidate.resize(blockID: gesture.id, edge: edge, to: position, in: screen, minimums: minimums, maximums: maximums, gap: gap) { resized = true }
            }
            if resized { adopt(candidate) }
        }
    }
    public override func mouseUp(with event: NSEvent) {
        defer { gesture = nil; dropTarget = nil; needsDisplay = true }
        guard interactionEnabled else { return }
        guard let gesture, gesture.edges.isEmpty, didDrag else { return }
        previewBodyDrag(at: convert(event.locationInWindow, from: nil))
    }
    private func previewBodyDrag(at point: CGPoint) {
        guard let gesture else { return }
        let originalFrames = previewFrames(for: gesture.original)
        let target = gesture.original.blockIDs.first { originalFrames[$0]?.contains(point) == true }
        dropTarget = target.flatMap { $0 == gesture.id ? nil : $0 }
        var candidate = gesture.original
        if let target, target != gesture.id { candidate.swap(gesture.id, target) }
        adopt(candidate)
        needsDisplay = true
    }
    public override func keyDown(with event: NSEvent) {
        // Escape belongs to the enclosing Library, not this preview.
        if event.keyCode == 53 { nextResponder?.keyDown(with: event) }
        else { super.keyDown(with: event) }
    }
    public override func menu(for event: NSEvent) -> NSMenu? {
        guard let id = block(at: convert(event.locationInWindow, from: nil)) else { return nil }
        selectedBlockID = id
        refresh()
        guard assignments[id] != nil else { return nil }
        let menu = NSMenu()
        let item = menu.addItem(withTitle: "Clear app from block", action: #selector(clearSelectedApp), keyEquivalent: "")
        item.target = self
        return menu
    }
    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard interactionEnabled else { return [] }
        dropTarget = block(at: convert(sender.draggingLocation, from: nil))
        needsDisplay = true
        return dropTarget != nil && sender.draggingPasteboard.string(forType: Self.appType)?.isEmpty == false ? .copy : []
    }
    public override func draggingExited(_ sender: NSDraggingInfo?) { dropTarget = nil; needsDisplay = true }
    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { dropTarget = nil; needsDisplay = true }
        guard interactionEnabled else { return false }
        guard let id = block(at: convert(sender.draggingLocation, from: nil)), let bundle = sender.draggingPasteboard.string(forType: Self.appType), !bundle.isEmpty else { return false }
        selectedBlockID = id
        assignments[id] = bundle
        refresh()
        onAssign(id, bundle)
        return true
    }
}
