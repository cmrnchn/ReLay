import CoreGraphics

/// Operation-local discovery. Discard after a refresh or Apply; never a global AX cache.
final class LayoutReadSnapshot<Window> {
    private let readWindows: (String) -> [Window]
    private let readConstraints: (Window) -> (CGSize, CGSize)
    private let sameWindow: (Window, Window) -> Bool
    private let readScreen: () -> CGRect
    private var lists: [String: [Window]] = [:]
    private var facts: [(Window, CGSize, CGSize)] = []
    private var display: CGRect?

    init(windows: @escaping (String) -> [Window], constraints: @escaping (Window) -> (CGSize, CGSize),
         sameWindow: @escaping (Window, Window) -> Bool, screen: @escaping () -> CGRect) {
        readWindows = windows; readConstraints = constraints
        self.sameWindow = sameWindow; readScreen = screen
    }
    func windows(for bundle: String) -> [Window] {
        if let cached = lists[bundle] { return cached }
        let value = readWindows(bundle); lists[bundle] = value; return value
    }
    func constraints(for window: Window) -> (CGSize, CGSize) {
        if let cached = facts.first(where: { sameWindow($0.0, window) }) { return (cached.1, cached.2) }
        let value = readConstraints(window); facts.append((window, value.0, value.1)); return value
    }
    func screen() -> CGRect {
        if let display { return display }
        let value = readScreen(); display = value; return value
    }
}
