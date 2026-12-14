import CoreGraphics

/// Windows the user explicitly snapped. Later layouts reserve the on-screen
/// window-server footprint, including after Accessibility and the server diverge.
enum SnappedWindows {
    private static var records: [CGWindowID: pid_t] = [:]

    static func resetForTesting() { records.removeAll() }

    static func remember(id: CGWindowID, pid: pid_t) {
        guard id != 0 else { return }
        records[id] = pid
    }

    static func frames(on screen: CGRect, excluding ids: Set<CGWindowID>) -> [CGRect] {
        let known = Set(WindowServerList.windows(onScreenOnly: false).compactMap(\.id))
        records = records.filter { known.contains($0.key) }
        return reservedFrames(
            entries: WindowServerList.onScreenOrder(normalLayerOnly: false),
            ids: Set(records.keys),
            excluding: ids,
            screen: screen
        )
    }

    static func reservedFrames(entries: [WindowServerList.Entry], ids: Set<CGWindowID>,
                               excluding: Set<CGWindowID>, screen: CGRect) -> [CGRect] {
        entries.compactMap { entry in
            guard let id = entry.id, ids.contains(id), !excluding.contains(id),
                  WindowServerList.isPanelFrame(entry.bounds),
                  !entry.bounds.intersection(screen).isEmpty
            else { return nil }
            return entry.bounds
        }
    }
}
