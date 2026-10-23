import ApplicationServices
import CoreGraphics
import Foundation

// MARK: - LayoutAssignment
// Pure helpers for Layout Library slot fill + geometry. No AX writes.

enum LayoutAssignment {
    static func selectedItems(assignments: [Int: String], resolved: [Int: AXUIElement],
                              captured: [LayoutWindowItem], fallback: (Int, String, AXUIElement) -> LayoutWindowItem) -> [LayoutWindowItem]? {
        guard resolved.count == assignments.count else { return nil }
        return assignments.keys.sorted().compactMap { slot in
            guard let element = resolved[slot], let bundleID = assignments[slot] else { return nil }
            return captured.first(where: { CFEqual($0.element, element) }) ?? fallback(slot, bundleID, element)
        }
    }

    /// Assign visible windows to template slots by preferred role, then fill
    /// leftovers in window order. Returns slotID → bundleID.
    static func autoFill(template: LayoutTemplate, windows: [LayoutWindowItem]) -> [Int: String] {
        var assignments: [Int: String] = [:]
        var remaining = windows.filter { $0.bundleID != nil }

        for slot in template.slots {
            guard !slot.preferredRoles.isEmpty,
                  let index = remaining.firstIndex(where: { slot.preferredRoles.contains($0.role) }),
                  let bundleID = remaining[index].bundleID
            else { continue }
            assignments[slot.id] = bundleID
            remaining.remove(at: index)
        }

        for slot in template.slots {
            guard assignments[slot.id] == nil,
                  let next = remaining.first,
                  let bundleID = next.bundleID
            else { continue }
            assignments[slot.id] = bundleID
            remaining.removeFirst()
        }

        return assignments
    }

    /// Resolve each slot to a distinct window, even when an app owns several.
    static func assignedWindows(
        assignments: [Int: String], windows: [LayoutWindowItem]
    ) -> [Int: LayoutWindowItem] {
        var remaining = windows
        var result: [Int: LayoutWindowItem] = [:]
        for slotID in assignments.keys.sorted() {
            guard let index = remaining.firstIndex(where: { $0.bundleID == assignments[slotID] }) else { continue }
            result[slotID] = remaining.remove(at: index)
        }
        return result
    }

    /// Normalized slot rect → pixel frame in `screen`, with padding inset.
    static func frameForSlot(
        _ slot: LayoutTemplate.Slot,
        in screen: CGRect,
        gap: CGFloat = ReLaySettings.layoutPadding
    ) -> CGRect {
        CGRect(
            x: screen.minX + slot.rect.minX * screen.width + gap / 2,
            y: screen.minY + slot.rect.minY * screen.height + gap / 2,
            width: max(1, slot.rect.width * screen.width - gap),
            height: max(1, slot.rect.height * screen.height - gap)
        )
    }

    /// Trigger / frontmost-matching window first, then remaining in list order.
    static func orderForQuickApply(windows: [AXUIElement], trigger: AXUIElement?) -> [AXUIElement] {
        guard let trigger else { return windows }
        var rest = windows
        if let idx = rest.firstIndex(where: { CFEqual($0, trigger) }) {
            let first = rest.remove(at: idx)
            return [first] + rest
        }
        var triggerPID: pid_t = 0
        AXUIElementGetPid(trigger, &triggerPID)
        if triggerPID != 0,
           let idx = rest.firstIndex(where: {
               var pid: pid_t = 0
               AXUIElementGetPid($0, &pid)
               return pid == triggerPID
           }) {
            let first = rest.remove(at: idx)
            return [first] + rest
        }
        return windows
    }
}

extension Notification.Name {
    /// Posted after Layout Library successfully moves one or more windows.
    /// WindowRuntime observes this to suspend AutoLayoutWatcher briefly.
    static let relayLayoutApplied = Notification.Name("ReLayLayoutApplied")
}
