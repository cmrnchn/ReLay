import CoreGraphics

/// The same constraint-aware geometry drives Library previews and final writes.
enum LayoutFitPolicy {
    static func frames(template: LayoutTemplate, slotIDs: [Int], minimums: [CGSize], maximums: [CGSize],
                       screen: CGRect, gap: CGFloat) -> [CGRect]? {
        guard !slotIDs.isEmpty, Set(slotIDs).count == slotIDs.count,
              slotIDs.count == minimums.count, slotIDs.count == maximums.count else { return nil }
        let slots = slotIDs.compactMap { id in template.slots.first { $0.id == id } }
        guard slots.count == slotIDs.count else { return nil }
        let desired = slots.map { LayoutAssignment.frameForSlot($0, in: screen, gap: gap) }
        return WindowLayoutPlanner.frames(plan: .spatial(desired), minimumSizes: minimums,
                                         maximumSizes: maximums, in: screen, gap: gap)
    }
}
