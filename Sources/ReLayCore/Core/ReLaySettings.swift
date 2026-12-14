import Foundation
import CoreGraphics

/// Centralized UserDefaults access for ReLay settings.
public enum ReLaySettings {

    public static let settingsChanged = Notification.Name("ReLaySettingsChanged")
    public static let interceptionToggled = Notification.Name("ReLayInterceptionToggled")

    // MARK: - Keys

    public enum Key {
        public static let lockThreshold = "lockThreshold"
        public static let cancelThreshold = "cancelThreshold"
        public static let actionThreshold = "actionThreshold"
        public static let flickVelocity = "flickVelocity"
        public static let snapDuration = "snapDuration"
        public static let snapHapticsEnabled = "snapHapticsEnabled"
        public static let interceptionEnabled = "interceptionEnabled"
        public static let snapPreviewEnabled = "snapPreviewEnabled"
        public static let snapAnimateEnabled = "snapAnimateEnabled"
        public static let autoLayoutEnabled = "autoLayoutEnabled"
        public static let layoutPadding = "layoutPadding"
        public static let physicalScreenCenter = "physicalScreenCenter"
    }

    // MARK: - Defaults

    public enum Default {
        public static let lockThreshold: Double = 20
        public static let cancelThreshold: Double = 25
        public static let actionThreshold: Double = 100
        public static let flickVelocity: Double = 800
        public static let snapDuration: Double = 0.18
        public static let snapHapticsEnabled = true
        public static let interceptionEnabled = true
        /// Thin landing outline during a swipe. Off only when the user turns it off.
        public static let snapPreviewEnabled = true
        public static let snapAnimateEnabled = true
        /// Auto-tile when a new window appears (2→halves, 3→thirds, 4→2×2 grid).
        public static let autoLayoutEnabled = true
        /// Gap between tiled windows and the screen edge (points).
        public static let layoutPadding: Double = 8
        public static let physicalScreenCenter = false
    }

    // MARK: - Read

    public static var lockThreshold: CGFloat {
        CGFloat(positiveDouble(forKey: Key.lockThreshold, default: Default.lockThreshold))
    }

    public static var cancelThreshold: CGFloat {
        CGFloat(positiveDouble(forKey: Key.cancelThreshold, default: Default.cancelThreshold))
    }

    public static var actionThreshold: CGFloat {
        CGFloat(positiveDouble(forKey: Key.actionThreshold, default: Default.actionThreshold))
    }

    public static var flickVelocity: CGFloat {
        CGFloat(positiveDouble(forKey: Key.flickVelocity, default: Default.flickVelocity))
    }

    public static var snapDuration: TimeInterval {
        positiveDouble(forKey: Key.snapDuration, default: Default.snapDuration)
    }

    public static var hapticsEnabled: Bool {
        bool(forKey: Key.snapHapticsEnabled, default: Default.snapHapticsEnabled)
    }

    public static var interceptionEnabled: Bool {
        bool(forKey: Key.interceptionEnabled, default: Default.interceptionEnabled)
    }

    public static var snapPreviewEnabled: Bool {
        bool(forKey: Key.snapPreviewEnabled, default: Default.snapPreviewEnabled)
    }

    public static var snapAnimateEnabled: Bool {
        bool(forKey: Key.snapAnimateEnabled, default: Default.snapAnimateEnabled)
    }

    public static var autoLayoutEnabled: Bool {
        bool(forKey: Key.autoLayoutEnabled, default: Default.autoLayoutEnabled)
    }

    /// Padding between windows and screen edges / neighbouring tiles.
    public static var layoutPadding: CGFloat {
        CGFloat(nonNegativeDouble(forKey: Key.layoutPadding, default: Default.layoutPadding))
    }

    public static var physicalScreenCenter: Bool {
        bool(forKey: Key.physicalScreenCenter, default: Default.physicalScreenCenter)
    }

    // MARK: - Write

    public static func set(_ value: Double, forKey key: String) {
        UserDefaults.standard.set(value, forKey: key)
        postSettingsChanged()
    }

    public static func set(_ value: Bool, forKey key: String) {
        UserDefaults.standard.set(value, forKey: key)
        postSettingsChanged()
    }

    public static func resetAll() {
        set(Default.lockThreshold, forKey: Key.lockThreshold)
        set(Default.cancelThreshold, forKey: Key.cancelThreshold)
        set(Default.actionThreshold, forKey: Key.actionThreshold)
        set(Default.flickVelocity, forKey: Key.flickVelocity)
        set(Default.snapDuration, forKey: Key.snapDuration)
        set(Default.snapHapticsEnabled, forKey: Key.snapHapticsEnabled)
        set(Default.interceptionEnabled, forKey: Key.interceptionEnabled)
        set(Default.snapPreviewEnabled, forKey: Key.snapPreviewEnabled)
        set(Default.snapAnimateEnabled, forKey: Key.snapAnimateEnabled)
        set(Default.autoLayoutEnabled, forKey: Key.autoLayoutEnabled)
        set(Default.layoutPadding, forKey: Key.layoutPadding)
        set(Default.physicalScreenCenter, forKey: Key.physicalScreenCenter)
    }

    /// One-shot: turn auto-tile on for the 3rd/4th-window join behavior.
    /// Supersedes the earlier V3 force-off (tiny-window stacking is guarded now).
    /// A stored cinematic settle (including the string "0.45") outran the snappy gesture thresholds.
    /// Bring that one slow value back to the short settle. Later slider moves still stick.
    public static func migrateSnapFeelV5IfNeeded() {
        let flag = "didSnapFeelV5"
        guard UserDefaults.standard.object(forKey: flag) == nil else { return }
        UserDefaults.standard.set(true, forKey: flag)
        if storedDouble(forKey: Key.snapDuration) >= 0.34 {
            UserDefaults.standard.set(Default.snapDuration, forKey: Key.snapDuration)
            postSettingsChanged()
        }
    }

    public static func migrateEnableAutoLayoutV4IfNeeded() {
        let flag = "didEnableAutoLayoutV4"
        guard UserDefaults.standard.object(forKey: flag) == nil else { return }
        UserDefaults.standard.set(true, forKey: Key.autoLayoutEnabled)
        UserDefaults.standard.set(true, forKey: flag)
        postSettingsChanged()
    }

    public static func postSettingsChanged() {
        NotificationCenter.default.post(name: settingsChanged, object: nil)
    }

    // MARK: - Helpers

    private static func storedDouble(forKey key: String) -> Double {
        let object = UserDefaults.standard.object(forKey: key)
        if let number = object as? NSNumber { return number.doubleValue }
        if let text = object as? String { return Double(text) ?? 0 }
        return 0
    }

    private static func positiveDouble(forKey key: String, default defaultValue: Double) -> Double {
        let stored = storedDouble(forKey: key)
        return stored > 0 ? stored : defaultValue
    }

    /// Like `positiveDouble`, but allows an explicit stored `0`.
    private static func nonNegativeDouble(forKey key: String, default defaultValue: Double) -> Double {
        guard UserDefaults.standard.object(forKey: key) != nil else { return defaultValue }
        return max(0, UserDefaults.standard.double(forKey: key))
    }

    private static func bool(forKey key: String, default defaultValue: Bool) -> Bool {
        guard UserDefaults.standard.object(forKey: key) != nil else { return defaultValue }
        return UserDefaults.standard.bool(forKey: key)
    }
}
