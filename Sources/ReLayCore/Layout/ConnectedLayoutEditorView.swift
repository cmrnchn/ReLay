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
    private struct Placement {
        var preview: [Int: CGRect]
        var screen: [Int: CGRect]
        var fitted: Bool
    }
    private var placementCache: Placement?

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
        setAccessibilityLabel("Connected layout editor. Select a block; drag its body to swap, or an edge to resize. Arrow keys nudge the shared edge. Preview only.")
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
        if let placementCache { return placementCache.preview }
        let placement = placement(for: draft)
        placementCache = placement
        return placement.preview
    }
    private func placement(for layout: ConnectedLayout) -> Placement {
        guard hasScreen, canvas.width > 0, canvas.height > 0 else { return Placement(preview: [:], screen: [:], fitted: false) }
        let fitted = layout.frames(in: screen, minimums: minimums, maximums: maximums, gap: gap)
        let fallback = Dictionary(uniqueKeysWithValues: layout.blockIDs.map { ($0, CGSize(width: 0.001, height: 0.001)) })
        let used = fitted ?? layout.frames(in: screen, minimums: fallback, maximums: [:], gap: gap) ?? [:]
        let preview = used.mapValues { rect in
            CGRect(x: canvas.minX + rect.minX / screenSize.width * canvas.width,
                   y: canvas.minY + rect.minY / screenSize.height * canvas.height,
                   width: rect.width / screenSize.width * canvas.width,
                   height: rect.height / screenSize.height * canvas.height)
        }
        return Placement(preview: preview, screen: used, fitted: fitted != nil)
    }
    private func previewFrames(for layout: ConnectedLayout) -> [Int: CGRect] {
        placement(for: layout).preview
    }
    private func blockIsUndersized(_ id: Int, _ current: Placement) -> Bool {
        guard !current.fitted, let frame = current.screen[id], let minimum = minimums[id] else { return false }
        return frame.width + 0.5 < minimum.width || frame.height + 0.5 < minimum.height
    }
    private func sizeText(_ id: Int, _ frames: [Int: CGRect]) -> String? {
        guard let frame = frames[id], frame.width.isFinite, frame.height.isFinite, frame.width > 0, frame.height > 0 else { return nil }
        return "\(Int(frame.width.rounded())) × \(Int(frame.height.rounded()))"
    }
    private func block(at point: CGPoint) -> Int? { draft.blockIDs.first { tileFrames[$0]?.contains(point) == true } }
    private func refresh() {
        placementCache = nil
        if !draft.blockIDs.contains(selectedBlockID) { selectedBlockID = draft.blockIDs.first ?? 0 }
        addButton.isEnabled = interactionEnabled && draft.blockIDs.count < 6
        removeButton.isEnabled = interactionEnabled && draft.blockIDs.count > 1
        clearButton.isEnabled = interactionEnabled && assignments[selectedBlockID] != nil
        setAccessibilityHelp(statusHint)
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }
    private func adopt(_ candidate: ConnectedLayout) {
        guard interactionEnabled else { return }
        guard valid(candidate) else { return }
        if candidate == draft {
            if rejectionMessage != nil {
                rejectionMessage = nil
                refresh()
            }
            return
        }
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
        placementCache = nil
        let width = max(0, min(100, (bounds.width - 40) / 3))
        for (index, button) in [addButton, removeButton, clearButton].enumerated() {
            button.frame = CGRect(x: 12 + CGFloat(index) * (width + 8), y: 10, width: width, height: 28)
        }
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }
    private var statusHint: String {
        if let rejectionMessage { return rejectionMessage }
        let current = placement(for: draft)
        guard current.fitted else { return "Doesn’t fit this screen. Resize blocks, remove one, or choose smaller apps." }
        let size = sizeText(selectedBlockID, current.screen).map { "\($0) · " } ?? ""
        return size + "Drag blocks to swap • Drag edges to resize • Drop an app"
    }
    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let hintStyle = NSMutableParagraphStyle()
        hintStyle.lineBreakMode = .byWordWrapping
        let current = placement(for: draft)
        placementCache = current
        let hintColor = current.fitted && rejectionMessage == nil ? NSColor.secondaryLabelColor : NSColor.systemOrange
        (statusHint as NSString).draw(in: CGRect(x: 16, y: 44, width: max(0, bounds.width - 32), height: 30), withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: hintColor, .paragraphStyle: hintStyle])
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        for id in draft.blockIDs {
            guard let rect = current.preview[id] else { continue }
            let undersized = blockIsUndersized(id, current)
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 2, dy: 2), xRadius: 7, yRadius: 7)
            (dropTarget == id ? NSColor.controlAccentColor.withAlphaComponent(0.25) : NSColor.controlBackgroundColor).setFill()
            path.fill()
            let stroke = undersized ? NSColor.systemOrange : (selectedBlockID == id ? NSColor.controlAccentColor : NSColor.separatorColor)
            stroke.setStroke()
            path.lineWidth = selectedBlockID == id || undersized ? 2 : 1
            path.stroke()
            let app = assignments[id].flatMap { appLibrary.app(bundleID: $0) }
            let text = app?.name ?? assignments[id] ?? "Drop an app"
            if let icon = app?.icon, rect.width > 48, rect.height > 64 {
                icon.draw(in: CGRect(x: rect.midX - 14, y: rect.midY - 30, width: 28, height: 28), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            (text as NSString).draw(in: CGRect(x: rect.minX + 10, y: rect.midY + 3, width: max(0, rect.width - 20), height: 20), withAttributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor, .paragraphStyle: style])
            if let size = sizeText(id, current.screen), rect.width > 56, rect.height > 48 {
                (size as NSString).draw(in: CGRect(x: rect.minX + 8, y: rect.maxY - 22, width: max(0, rect.width - 16), height: 16), withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style])
            }
            if selectedBlockID == id {
                NSColor.controlAccentColor.setFill()
                for point in handlePoints(rect) { NSBezierPath(ovalIn: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)).fill() }
            }
        }
    }
    public override func resetCursorRects() {
        super.resetCursorRects()
        let slop: CGFloat = 6
        for id in draft.blockIDs {
            guard let rect = tileFrames[id], rect.width > 16, rect.height > 16 else { continue }
            let vertical = CGFloat(max(0, rect.height - slop * 2))
            let horizontal = CGFloat(max(0, rect.width - slop * 2))
            addCursorRect(CGRect(x: rect.minX - slop, y: rect.minY + slop, width: slop * 2, height: vertical), cursor: .resizeLeftRight)
            addCursorRect(CGRect(x: rect.maxX - slop, y: rect.minY + slop, width: slop * 2, height: vertical), cursor: .resizeLeftRight)
            addCursorRect(CGRect(x: rect.minX + slop, y: rect.minY - slop, width: horizontal, height: slop * 2), cursor: .resizeUpDown)
            addCursorRect(CGRect(x: rect.minX + slop, y: rect.maxY - slop, width: horizontal, height: slop * 2), cursor: .resizeUpDown)
        }
    }
    private func handlePoints(_ r: CGRect) -> [CGPoint] {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.midY), CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
    }
    /// An edge within 8 points starts a resize. A closer edge wins; a tie keeps the selected block.
    private func resizeTarget(at point: CGPoint) -> (id: Int, edges: [ConnectedLayout.Edge])? {
        let slop: CGFloat = 8
        struct Hit { var id: Int; var edges: [ConnectedLayout.Edge]; var distance: CGFloat }
        var hits: [Hit] = []
        for id in draft.blockIDs {
            guard let rect = tileFrames[id] else { continue }
            let left = abs(point.x - rect.minX), right = abs(point.x - rect.maxX)
            let top = abs(point.y - rect.minY), bottom = abs(point.y - rect.maxY)
            let besideX = point.y >= rect.minY - slop && point.y <= rect.maxY + slop
            let besideY = point.x >= rect.minX - slop && point.x <= rect.maxX + slop
            var edges: [ConnectedLayout.Edge] = []
            if besideX, left <= slop, left <= right { edges.append(.left) }
            else if besideX, right <= slop { edges.append(.right) }
            if besideY, top <= slop, top <= bottom { edges.append(.top) }
            else if besideY, bottom <= slop { edges.append(.bottom) }
            guard !edges.isEmpty else { continue }
            let distance = edges.map { edge -> CGFloat in
                switch edge {
                case .left: return left
                case .right: return right
                case .top: return top
                case .bottom: return bottom
                }
            }.max() ?? 0
            hits.append(Hit(id: id, edges: edges, distance: distance))
        }
        guard var best = hits.first else { return nil }
        for hit in hits.dropFirst() {
            let closer = hit.distance + 0.5 < best.distance
            let tie = abs(hit.distance - best.distance) <= 0.5
            if closer || (tie && hit.id == selectedBlockID && best.id != selectedBlockID) {
                best = hit
            }
        }
        return (best.id, best.edges)
    }
    public override func mouseDown(with event: NSEvent) {
        guard interactionEnabled else { return }
        let point = convert(event.locationInWindow, from: nil)
        let target = resizeTarget(at: point)
        guard let id = target?.id ?? block(at: point) else { return }
        selectedBlockID = id
        rejectionMessage = nil
        gesture = (draft, id, point, target?.edges ?? [])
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
        if event.keyCode == 53 { nextResponder?.keyDown(with: event); return }
        switch event.keyCode {
        case 51, 117: removeSelectedBlock()
        case 123: nudge(horizontal: true, positive: false)
        case 124: nudge(horizontal: true, positive: true)
        case 125: nudge(horizontal: false, positive: true)
        case 126: nudge(horizontal: false, positive: false)
        default: super.keyDown(with: event)
        }
    }
    /// Moves the selected block’s shared edge. The outer edge is tried first, then the opposite edge.
    private func nudge(horizontal: Bool, positive: Bool) {
        guard interactionEnabled,
              let frames = draft.frames(in: screen, minimums: minimums, maximums: maximums, gap: gap),
              let leaf = frames[selectedBlockID] else { return }
        let delta: CGFloat = positive ? 24 : -24
        let primary: ConnectedLayout.Edge = horizontal ? (positive ? .right : .left) : (positive ? .bottom : .top)
        let secondary: ConnectedLayout.Edge = horizontal ? (positive ? .left : .right) : (positive ? .top : .bottom)
        if resize(primary, leaf: leaf, delta: delta) { return }
        _ = resize(secondary, leaf: leaf, delta: delta)
    }
    private func resize(_ edge: ConnectedLayout.Edge, leaf: CGRect, delta: CGFloat) -> Bool {
        let point: CGPoint
        switch edge {
        case .left: point = CGPoint(x: leaf.minX + delta, y: leaf.midY)
        case .right: point = CGPoint(x: leaf.maxX + delta, y: leaf.midY)
        case .top: point = CGPoint(x: leaf.midX, y: leaf.minY + delta)
        case .bottom: point = CGPoint(x: leaf.midX, y: leaf.maxY + delta)
        }
        var candidate = draft
        guard candidate.resize(blockID: selectedBlockID, edge: edge, to: point, in: screen, minimums: minimums, maximums: maximums, gap: gap) else { return false }
        adopt(candidate)
        return true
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
