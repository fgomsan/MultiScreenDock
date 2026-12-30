import Cocoa
import ColorSync
import ServiceManagement

enum DockVisibilityMode: String, CaseIterable {
    case alwaysVisible = "alwaysVisible"
    case smartAutoHide = "smartAutoHide"
    case autoHide = "autoHide"
}

enum DockAppearanceMode: String, CaseIterable {
    case system = "system"
    case light = "light"
    case dark = "dark"
}

enum DockScreenEdge: String, CaseIterable {
    case bottom = "bottom"
    case left = "left"
    case right = "right"

    var isVertical: Bool {
        self != .bottom
    }
}

enum DockPositionPreference: String, CaseIterable {
    case system = "system"
    case bottom = "bottom"
    case left = "left"
    case right = "right"
}

enum FolderStackStylePreference: String, CaseIterable {
    case dockDefault = "dockDefault"
    case fan = "fan"
    case grid = "grid"
    case list = "list"
}

enum AppLanguage: String, CaseIterable {
    case system = "system"
    case en = "en"
    case es = "es"
    case fr = "fr"
    case de = "de"
    case pt = "pt"
    case it = "it"
    case ja = "ja"
    case zhHans = "zh-Hans"

    var nativeDisplayName: String {
        switch self {
        case .system: return ""
        case .en: return "English"
        case .es: return "Español"
        case .fr: return "Français"
        case .de: return "Deutsch"
        case .pt: return "Português"
        case .it: return "Italiano"
        case .ja: return "日本語"
        case .zhHans: return "简体中文"
        }
    }
}

enum AutoHideResponsiveness: String {
    case fast = "fast"
    case balanced = "balanced"
    case relaxed = "relaxed"

    var bottomEdgeDwell: TimeInterval {
        switch self {
        case .fast: return 0.04
        case .balanced: return 0.08
        case .relaxed: return 0.16
        }
    }

    /// Dwell slightly longer when the bottom edge is shared with a lower monitor so fast vertical crossings never trigger the upper Dock.
    var stackedEdgeDwell: TimeInterval {
        switch self {
        case .fast: return 0.09
        case .balanced: return 0.15
        case .relaxed: return 0.25
        }
    }

    var hideDelay: TimeInterval {
        switch self {
        case .fast: return 0.22
        case .balanced: return 0.32
        case .relaxed: return 0.45
        }
    }
}

struct ScreenIdentityDescriptor: Equatable {
    let index: Int
    let baseKey: String
    let originX: Int
    let originY: Int
    let unitNumber: UInt32
    let displayID: CGDirectDisplayID
}

final class DockSettings {
    static let shared = DockSettings()

    static let bundleIdentifier = "io.github.fgomsan.MultiScreenDock"
    static let launchAgentLabel = "io.github.fgomsan.multiscreendock"
    static let statusItemAutosaveName: NSStatusItem.AutosaveName = "MultiScreenDockStatusItem"
    static let nativeStatusItemVisibleKey = "NSStatusItem Visible MultiScreenDockStatusItem"
    static let legacyStatusItemVisibleKey = "NSStatusItem Visible Item-0"

    #if APP_STORE
    static let isAppStoreBuild = true
    #else
    static let isAppStoreBuild = false
    #endif

    static var overrideIsAppStoreBuildForTesting: Bool?
    static var effectiveIsAppStoreBuild: Bool {
        overrideIsAppStoreBuildForTesting ?? isAppStoreBuild
    }

    static var isSandboxed: Bool {
        ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }

    static var overrideIsSandboxedForTesting: Bool?
    static var effectiveIsSandboxed: Bool {
        overrideIsSandboxedForTesting ?? isSandboxed
    }

    private let defaults: UserDefaults
    private let legacyLaunchAgentURL: URL?
    private let legacyLaunchAgentRemover: ((URL) throws -> Void)?

    private(set) var hasPendingLegacyCleanup: Bool = false
    private(set) var lastLegacyCleanupErrorDescription: String?
    private var legacyCleanupBackoffStep: Int = 0
    private var nextLegacyCleanupEligibleTimestamp: CFAbsoluteTime = 0

    private enum Keys {
        static let visibilityMode = "visibilityMode"
        static let responsiveness = "responsiveness"
        static let showHiddenHintPill = "showHiddenHintPill"
        static let skipPrimaryDisplay = "skipPrimaryDisplay"
        static let iconSize = "iconSize"
        static let avoidNativeDockOverlap = "avoidNativeDockOverlap"
        static let showOverFullScreen = "showOverFullScreen"
        static let hoverMagnification = "hoverMagnification"
        static let animateOpeningApplications = "animateOpeningApplications"
        static let showRunningUnpinned = "showRunningUnpinned"
        static let bottomMargin = "bottomMargin"
        static let disabledScreens = "disabledScreens"
        static let appLanguage = "appLanguage"
        static let autoCheckUpdates = "autoCheckUpdates"
        static let lastUpdateCheckTimestamp = "lastUpdateCheckTimestamp"
        static let folderStackStyle = "folderStackStyle"
        static let hoverOpensFolderStacks = "hoverOpensFolderStacks"
        static let appearanceMode = "appearanceMode"
        static let dockPosition = "dockPosition"
        static let perScreenDockPositions = "perScreenDockPositions"
        static let showSecondaryMenuBar = "showSecondaryMenuBar"
        static let reserveDockSpaceForWindows = "reserveDockSpaceForWindows"
        static let showMenuBarIcon = "showMenuBarIcon"
        static let showNotificationBadges = "showNotificationBadges"
        static let showWindowPreviewsOnHover = "showWindowPreviewsOnHover"
        static let dockPlistBookmarkData = "dockPlistBookmarkData"
        static let didMigrateFullScreenDefaultV143 = "didMigrateFullScreenDefaultV143"
        static let launchAtLoginIntent = "launchAtLoginIntent"
        static let lastLoginItemRecoveryPromptOSBuild = "lastLoginItemRecoveryPromptOSBuild"
    }

    private static let appleDockDefaults = UserDefaults(suiteName: "com.apple.dock")

    var onChange: (() -> Void)?
    var onMenuBarIconVisibilityChange: ((Bool) -> Void)?
    var onLaunchAtLoginStateChange: (() -> Void)?

    static var defaultLegacyLaunchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(launchAgentLabel).plist")
    }

    init(
        defaults: UserDefaults = .standard,
        legacyLaunchAgentURL: URL? = DockSettings.defaultLegacyLaunchAgentURL,
        legacyLaunchAgentRemover: ((URL) throws -> Void)? = nil
    ) {
        self.defaults = defaults
        self.legacyLaunchAgentURL = legacyLaunchAgentURL
        self.legacyLaunchAgentRemover = legacyLaunchAgentRemover
        let initialTileSize = Self.readNativeTileSize() ?? 36.0
        defaults.register(defaults: [
            Keys.visibilityMode: DockVisibilityMode.autoHide.rawValue,
            Keys.responsiveness: AutoHideResponsiveness.balanced.rawValue,
            Keys.showHiddenHintPill: true,
            Keys.skipPrimaryDisplay: true,
            Keys.iconSize: initialTileSize,
            Keys.avoidNativeDockOverlap: true,
            Keys.showOverFullScreen: false,
            Keys.hoverMagnification: true,
            Keys.animateOpeningApplications: true,
            Keys.showRunningUnpinned: true,
            Keys.bottomMargin: 6.0,
            Keys.disabledScreens: [String](),
            Keys.appLanguage: AppLanguage.system.rawValue,
            Keys.autoCheckUpdates: true,
            Keys.lastUpdateCheckTimestamp: 0.0,
            Keys.folderStackStyle: FolderStackStylePreference.dockDefault.rawValue,
            Keys.hoverOpensFolderStacks: false,
            Keys.appearanceMode: DockAppearanceMode.system.rawValue,
            Keys.dockPosition: DockPositionPreference.system.rawValue,
            Keys.showSecondaryMenuBar: false,
            Keys.reserveDockSpaceForWindows: false,
            Keys.showNotificationBadges: true,
            Keys.showWindowPreviewsOnHover: false
        ])
        if !defaults.bool(forKey: Keys.didMigrateFullScreenDefaultV143) {
            defaults.set(true, forKey: Keys.didMigrateFullScreenDefaultV143)
            defaults.set(false, forKey: Keys.showOverFullScreen)
        }
    }

    static func readNativeTileSize() -> Double? {
        guard let appleDock = appleDockDefaults else { return nil }
        let val = appleDock.double(forKey: "tilesize")
        return (val >= 20 && val <= 80) ? val : nil
    }

    static func readNativeDockEdge() -> DockScreenEdge {
        guard let appleDock = appleDockDefaults,
              let raw = appleDock.string(forKey: "orientation")?.lowercased() else {
            return .bottom
        }
        switch raw {
        case "left": return .left
        case "right": return .right
        default: return .bottom
        }
    }

    var visibilityMode: DockVisibilityMode {
        get {
            guard let raw = defaults.string(forKey: Keys.visibilityMode),
                  let mode = DockVisibilityMode(rawValue: raw) else {
                return .autoHide
            }
            return mode
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.visibilityMode)
            onChange?()
        }
    }

    var responsiveness: AutoHideResponsiveness {
        get {
            guard let raw = defaults.string(forKey: Keys.responsiveness),
                  let val = AutoHideResponsiveness(rawValue: raw) else {
                return .balanced
            }
            return val
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.responsiveness)
            onChange?()
        }
    }

    var showHiddenHintPill: Bool {
        get { defaults.bool(forKey: Keys.showHiddenHintPill) }
        set {
            defaults.set(newValue, forKey: Keys.showHiddenHintPill)
            onChange?()
        }
    }

    var skipPrimaryDisplay: Bool {
        get { defaults.bool(forKey: Keys.skipPrimaryDisplay) }
        set {
            defaults.set(newValue, forKey: Keys.skipPrimaryDisplay)
            onChange?()
        }
    }

    var iconSize: CGFloat {
        get {
            let v = defaults.double(forKey: Keys.iconSize)
            return (v >= 20 && v <= 80) ? CGFloat(v) : CGFloat(Self.readNativeTileSize() ?? 36.0)
        }
        set {
            let clamped = min(max(Double(newValue), 20.0), 80.0)
            defaults.set(clamped, forKey: Keys.iconSize)
            onChange?()
        }
    }

    var avoidNativeDockOverlap: Bool {
        get { defaults.bool(forKey: Keys.avoidNativeDockOverlap) }
        set {
            defaults.set(newValue, forKey: Keys.avoidNativeDockOverlap)
            onChange?()
        }
    }

    var showOverFullScreen: Bool {
        get { defaults.bool(forKey: Keys.showOverFullScreen) }
        set {
            defaults.set(newValue, forKey: Keys.showOverFullScreen)
            onChange?()
        }
    }

    var hoverMagnification: Bool {
        get { defaults.bool(forKey: Keys.hoverMagnification) }
        set {
            defaults.set(newValue, forKey: Keys.hoverMagnification)
            onChange?()
        }
    }

    var animateOpeningApplications: Bool {
        get { defaults.bool(forKey: Keys.animateOpeningApplications) }
        set {
            defaults.set(newValue, forKey: Keys.animateOpeningApplications)
            onChange?()
        }
    }

    var showRunningUnpinned: Bool {
        get { defaults.bool(forKey: Keys.showRunningUnpinned) }
        set {
            defaults.set(newValue, forKey: Keys.showRunningUnpinned)
            onChange?()
        }
    }

    var bottomMargin: CGFloat {
        get {
            guard defaults.object(forKey: Keys.bottomMargin) != nil else { return 6.0 }
            let v = defaults.double(forKey: Keys.bottomMargin)
            return (v >= 0 && v <= 40) ? CGFloat(v) : 6.0
        }
        set {
            let clamped = min(max(Double(newValue), 0.0), 40.0)
            defaults.set(clamped, forKey: Keys.bottomMargin)
            onChange?()
        }
    }

    var disabledScreens: Set<String> {
        get { Set(defaults.stringArray(forKey: Keys.disabledScreens) ?? []) }
        set {
            defaults.set(Array(newValue), forKey: Keys.disabledScreens)
            onChange?()
        }
    }

    var appLanguage: AppLanguage {
        get {
            guard let raw = defaults.string(forKey: Keys.appLanguage),
                  let lang = AppLanguage(rawValue: raw) else {
                return .system
            }
            return lang
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.appLanguage)
            onChange?()
        }
    }

    var autoCheckUpdates: Bool {
        get { defaults.bool(forKey: Keys.autoCheckUpdates) }
        set {
            defaults.set(newValue, forKey: Keys.autoCheckUpdates)
            onChange?()
        }
    }

    var lastUpdateCheckTimestamp: TimeInterval {
        get { defaults.double(forKey: Keys.lastUpdateCheckTimestamp) }
        set { defaults.set(newValue, forKey: Keys.lastUpdateCheckTimestamp) }
    }

    var folderStackStyle: FolderStackStylePreference {
        get {
            guard let raw = defaults.string(forKey: Keys.folderStackStyle),
                  let val = FolderStackStylePreference(rawValue: raw) else {
                return .dockDefault
            }
            return val
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.folderStackStyle)
            onChange?()
        }
    }

    var hoverOpensFolderStacks: Bool {
        get { defaults.bool(forKey: Keys.hoverOpensFolderStacks) }
        set {
            defaults.set(newValue, forKey: Keys.hoverOpensFolderStacks)
            onChange?()
        }
    }

    var appearanceMode: DockAppearanceMode {
        get {
            guard let raw = defaults.string(forKey: Keys.appearanceMode),
                  let val = DockAppearanceMode(rawValue: raw) else {
                return .system
            }
            return val
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.appearanceMode)
            onChange?()
        }
    }

    var dockPosition: DockPositionPreference {
        get {
            guard let raw = defaults.string(forKey: Keys.dockPosition),
                  let val = DockPositionPreference(rawValue: raw) else {
                return .system
            }
            return val
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.dockPosition)
            onChange?()
        }
    }

    var showSecondaryMenuBar: Bool {
        get { defaults.bool(forKey: Keys.showSecondaryMenuBar) }
        set {
            defaults.set(newValue, forKey: Keys.showSecondaryMenuBar)
            onChange?()
        }
    }

    var reserveDockSpaceForWindows: Bool {
        get { defaults.bool(forKey: Keys.reserveDockSpaceForWindows) }
        set {
            defaults.set(newValue, forKey: Keys.reserveDockSpaceForWindows)
            onChange?()
        }
    }

    /// Pure helper reconciling stored in-app preference with macOS's native NSStatusItem visibility keys
    /// (both the explicit `MultiScreenDockStatusItem` autosaveName and legacy pre-v1.8 `Item-0`).
    static func resolveInitialMenuBarIconVisibility(
        storedPreference: Bool?,
        nativeVisible: Bool?,
        legacyNativeVisible: Bool?
    ) -> Bool {
        if let nativeVisible = nativeVisible {
            return nativeVisible
        }
        if let storedPreference = storedPreference {
            return storedPreference
        }
        if let legacyNativeVisible = legacyNativeVisible {
            return legacyNativeVisible
        }
        return true
    }

    var showMenuBarIcon: Bool {
        get {
            (defaults.object(forKey: Keys.showMenuBarIcon) as? Bool) ?? true
        }
        set {
            defaults.set(newValue, forKey: Keys.showMenuBarIcon)
            defaults.set(newValue, forKey: Self.nativeStatusItemVisibleKey)
            onMenuBarIconVisibilityChange?(newValue)
            onChange?()
        }
    }

    @discardableResult
    func reconcileInitialMenuBarIconVisibility() -> Bool {
        let stored = defaults.object(forKey: Keys.showMenuBarIcon) as? Bool
        let native = defaults.object(forKey: Self.nativeStatusItemVisibleKey) as? Bool
        let legacy = defaults.object(forKey: Self.legacyStatusItemVisibleKey) as? Bool
        let resolved = Self.resolveInitialMenuBarIconVisibility(
            storedPreference: stored,
            nativeVisible: native,
            legacyNativeVisible: legacy
        )
        if stored != resolved {
            defaults.set(resolved, forKey: Keys.showMenuBarIcon)
        }
        if native != resolved {
            defaults.set(resolved, forKey: Self.nativeStatusItemVisibleKey)
        }
        return resolved
    }

    func syncMenuBarIconVisibilityFromSystem(_ visible: Bool) {
        if (defaults.object(forKey: Keys.showMenuBarIcon) as? Bool) != visible {
            defaults.set(visible, forKey: Keys.showMenuBarIcon)
        }
        if (defaults.object(forKey: Self.nativeStatusItemVisibleKey) as? Bool) != visible {
            defaults.set(visible, forKey: Self.nativeStatusItemVisibleKey)
        }
    }

    var showNotificationBadges: Bool {
        get {
            guard !Self.effectiveIsSandboxed && !Self.effectiveIsAppStoreBuild else { return false }
            return defaults.bool(forKey: Keys.showNotificationBadges)
        }
        set {
            defaults.set(newValue, forKey: Keys.showNotificationBadges)
            onChange?()
        }
    }

    /// Opt-in live window preview popover on hover (Direct / Homebrew builds only; disabled in Mac App Store / Sandbox).
    var showWindowPreviewsOnHover: Bool {
        get {
            guard !Self.effectiveIsSandboxed && !Self.effectiveIsAppStoreBuild else { return false }
            return defaults.bool(forKey: Keys.showWindowPreviewsOnHover)
        }
        set {
            defaults.set(newValue, forKey: Keys.showWindowPreviewsOnHover)
            onChange?()
        }
    }

    var dockPlistBookmarkData: Data? {
        get { defaults.data(forKey: Keys.dockPlistBookmarkData) }
        set {
            if let data = newValue {
                defaults.set(data, forKey: Keys.dockPlistBookmarkData)
            } else {
                defaults.removeObject(forKey: Keys.dockPlistBookmarkData)
            }
            onChange?()
        }
    }

    /// Persists a refreshed security-scoped bookmark without firing `onChange` (prevents `swift_once` re-entrancy during `DockModelReader.init`).
    func saveRefreshedBookmarkSilently(_ data: Data) {
        defaults.set(data, forKey: Keys.dockPlistBookmarkData)
    }

    func effectiveDockEdge(nativeEdgeOverride: DockScreenEdge? = nil) -> DockScreenEdge {
        Self.resolveDockEdge(
            overrideEdge: nil,
            globalPosition: dockPosition,
            nativeEdge: nativeEdgeOverride ?? Self.readNativeDockEdge()
        )
    }

    /// Pure helper resolving a display's effective Dock edge from optional per-display override + global preference.
    static func resolveDockEdge(
        overrideEdge: DockScreenEdge?,
        globalPosition: DockPositionPreference,
        nativeEdge: DockScreenEdge
    ) -> DockScreenEdge {
        if let overrideEdge = overrideEdge {
            return overrideEdge
        }
        switch globalPosition {
        case .bottom:
            return .bottom
        case .left:
            return .left
        case .right:
            return .right
        case .system:
            return nativeEdge
        }
    }

    /// Dictionary mapping persistent display keys (`uuid:...` or `uuid:...@slot:1`) to explicit per-display Dock edges (`bottom`/`left`/`right`).
    /// Displays absent from this dictionary follow the global `dockPosition` preference.
    var perScreenDockPositions: [String: String] {
        get { defaults.dictionary(forKey: Keys.perScreenDockPositions) as? [String: String] ?? [:] }
        set {
            defaults.set(newValue, forKey: Keys.perScreenDockPositions)
            onChange?()
        }
    }

    /// Pure helper reconciling single-monitor (`uuid:X`) and twin-monitor (`uuid:X@slot:1`) override keys
    /// across hot-plug topology transitions so connecting or unplugging a twin display preserves the user's choice.
    static func resolvePerScreenDockPositionOverride(
        map: [String: String],
        effectiveKey: String,
        baseKey: String
    ) -> DockScreenEdge? {
        guard !map.isEmpty else { return nil }
        if let raw = map[effectiveKey], let edge = DockScreenEdge(rawValue: raw) {
            return edge
        }
        let slot1Key = "\(baseKey)@slot:1"
        if effectiveKey == baseKey {
            if let raw = map[slot1Key], let edge = DockScreenEdge(rawValue: raw) {
                return edge
            }
        } else if effectiveKey == slot1Key {
            let hasAnyExplicitSlot = map.keys.contains { $0.hasPrefix("\(baseKey)@slot:") }
            if !hasAnyExplicitSlot, let raw = map[baseKey], let edge = DockScreenEdge(rawValue: raw) {
                return edge
            }
        }
        return nil
    }

    /// Pure helper returning an updated `perScreenDockPositions` map when setting or clearing (`nil` = Global) a display's override.
    static func updatedPerScreenDockPositions(
        map: [String: String],
        edge: DockScreenEdge?,
        effectiveKey: String,
        baseKey: String
    ) -> [String: String] {
        var updated = map
        let slot1Key = "\(baseKey)@slot:1"
        if let edge = edge {
            updated[effectiveKey] = edge.rawValue
            if effectiveKey == baseKey {
                updated.removeValue(forKey: slot1Key)
            } else if effectiveKey == slot1Key {
                updated.removeValue(forKey: baseKey)
            }
        } else {
            updated.removeValue(forKey: effectiveKey)
            if effectiveKey == baseKey {
                updated.removeValue(forKey: slot1Key)
            } else if effectiveKey == slot1Key {
                updated.removeValue(forKey: baseKey)
            }
        }
        return updated
    }

    /// Returns the explicit per-display Dock edge override (`bottom`/`left`/`right`) for `screen`, or `nil` when following the global setting.
    func dockPositionOverride(for screen: NSScreen, among screens: [NSScreen] = NSScreen.screens) -> DockScreenEdge? {
        let map = perScreenDockPositions
        guard !map.isEmpty else { return nil }
        let info = persistentScreenKeyInfo(for: screen, among: screens)
        return Self.resolvePerScreenDockPositionOverride(map: map, effectiveKey: info.effectiveKey, baseKey: info.baseKey)
    }

    /// Sets (`bottom`/`left`/`right`) or clears (`nil` = Follow Global) the per-display Dock edge for `screen`.
    func setDockPositionOverride(_ edge: DockScreenEdge?, for screen: NSScreen, among screens: [NSScreen] = NSScreen.screens) {
        let info = persistentScreenKeyInfo(for: screen, among: screens)
        perScreenDockPositions = Self.updatedPerScreenDockPositions(
            map: perScreenDockPositions,
            edge: edge,
            effectiveKey: info.effectiveKey,
            baseKey: info.baseKey
        )
    }

    /// Returns the effective Dock edge for a specific `screen` (honoring any per-display override first, otherwise global `dockPosition`).
    func effectiveDockEdge(
        for screen: NSScreen,
        among screens: [NSScreen] = NSScreen.screens,
        nativeEdgeOverride: DockScreenEdge? = nil
    ) -> DockScreenEdge {
        let overrideEdge = dockPositionOverride(for: screen, among: screens)
        let native = nativeEdgeOverride ?? Self.readNativeDockEdge()
        return Self.resolveDockEdge(overrideEdge: overrideEdge, globalPosition: dockPosition, nativeEdge: native)
    }

    func isEffectiveDarkAppearance(systemIsDarkOverride: Bool? = nil) -> Bool {
        switch appearanceMode {
        case .dark:
            return true
        case .light:
            return false
        case .system:
            if let override = systemIsDarkOverride {
                return override
            }
            if let app = NSApp {
                let match = app.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
                if let match = match {
                    return match == .darkAqua
                }
            }
            let style = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") ?? ""
            return style.caseInsensitiveCompare("Dark") == .orderedSame
        }
    }

    func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return CGDirectDisplayID(num.uint32Value)
    }

    private func legacyScreenKey(for screen: NSScreen) -> String {
        if let id = displayID(for: screen) {
            return "\(screen.localizedName)#\(id)"
        }
        return screen.localizedName
    }

    /// Disambiguates two identical monitors (which may share the same EDID UUID or vendor/model/0-serial)
    /// across in-memory panel/timer dictionaries by suffixing the active CGDirectDisplayID.
    static func composeRuntimeScreenKey(persistentKey: String, displayID: CGDirectDisplayID?) -> String {
        guard let id = displayID else { return persistentKey }
        return "\(persistentKey)#\(id)"
    }

    /// Resolves persistent preference keys across connected screens.
    /// Single-instance hardware UUIDs stay untouched (`uuid:...`), preserving position-independence.
    /// When 2+ identical monitors share the exact same hardware `baseKey` (e.g., cloned EDID or MST hub),
    /// they are deterministically disambiguated by arrangement slot (`@slot:1`, `@slot:2`, ...) ordered by
    /// `(originX, originY, unitNumber, displayID)` so each twin monitor can be toggled independently across reboots.
    static func resolvePersistentScreenKeys(for descriptors: [ScreenIdentityDescriptor]) -> [String] {
        guard !descriptors.isEmpty else { return [] }
        var countsByBase: [String: Int] = [:]
        for d in descriptors {
            countsByBase[d.baseKey, default: 0] += 1
        }

        var resolved = descriptors.map { $0.baseKey }
        for (baseKey, count) in countsByBase where count > 1 {
            let group = descriptors.filter { $0.baseKey == baseKey }.sorted { a, b in
                if a.originX != b.originX { return a.originX < b.originX }
                if a.originY != b.originY { return a.originY < b.originY }
                if a.unitNumber != b.unitNumber { return a.unitNumber < b.unitNumber }
                if a.displayID != b.displayID { return a.displayID < b.displayID }
                return a.index < b.index
            }
            for (slotOffset, item) in group.enumerated() where item.index >= 0 && item.index < resolved.count {
                resolved[item.index] = "\(baseKey)@slot:\(slotOffset + 1)"
            }
        }
        return resolved
    }

    /// Persistent hardware identifier across macOS reboots using ColorSync/EDID display UUID.
    func screenKey(for screen: NSScreen) -> String {
        if let id = displayID(for: screen) {
            if let unmanagedUUID = CGDisplayCreateUUIDFromDisplayID(id) {
                let uuid = unmanagedUUID.takeRetainedValue()
                if let cfStr = CFUUIDCreateString(nil, uuid) {
                    return "uuid:\(cfStr as String)"
                }
            }
            let vendor = CGDisplayVendorNumber(id)
            let model = CGDisplayModelNumber(id)
            let serial = CGDisplaySerialNumber(id)
            let builtin = CGDisplayIsBuiltin(id)
            return "hw:\(vendor)-\(model)-\(serial)-\(builtin)-\(screen.localizedName)"
        }
        return screen.localizedName
    }

    private func persistentScreenKeyInfo(
        for screen: NSScreen,
        among screens: [NSScreen] = NSScreen.screens
    ) -> (effectiveKey: String, baseKey: String, siblingEffectiveKeys: [String]) {
        let base = screenKey(for: screen)
        guard !screens.isEmpty else {
            return (base, base, [base])
        }
        let descriptors: [ScreenIdentityDescriptor] = screens.enumerated().map { idx, s in
            let id = displayID(for: s)
            return ScreenIdentityDescriptor(
                index: idx,
                baseKey: screenKey(for: s),
                originX: Int(round(s.frame.origin.x)),
                originY: Int(round(s.frame.origin.y)),
                unitNumber: id.map { CGDisplayUnitNumber($0) } ?? 0,
                displayID: id ?? 0
            )
        }
        let resolved = Self.resolvePersistentScreenKeys(for: descriptors)
        let targetID = displayID(for: screen)
        let matchIdx = screens.firstIndex(where: { $0 === screen })
            ?? screens.firstIndex(where: { s in
                guard let t = targetID, let sid = displayID(for: s) else { return false }
                return t == sid
            })

        guard let idx = matchIdx, idx < resolved.count else {
            return (base, base, [base])
        }
        let siblings = zip(descriptors, resolved)
            .filter { $0.0.baseKey == base }
            .map { $0.1 }
        return (resolved[idx], base, siblings)
    }

    /// Per-connection unique key used by runtime panel, hint, and auto-hide work item maps.
    func runtimeScreenKey(for screen: NSScreen) -> String {
        Self.composeRuntimeScreenKey(persistentKey: screenKey(for: screen), displayID: displayID(for: screen))
    }

    func isPrimaryDisplay(_ screen: NSScreen) -> Bool {
        if let id = displayID(for: screen) {
            return id == CGMainDisplayID()
        }
        return screen === NSScreen.screens.first
    }

    func isScreenEnabled(_ screen: NSScreen) -> Bool {
        if skipPrimaryDisplay && isPrimaryDisplay(screen) {
            return false
        }
        let current = disabledScreens
        if current.isEmpty {
            return true
        }
        let info = persistentScreenKeyInfo(for: screen)
        if current.contains(info.effectiveKey) {
            return false
        }
        if info.effectiveKey != info.baseKey && current.contains(info.baseKey) {
            return false
        }
        let legacyKey = legacyScreenKey(for: screen)
        if legacyKey != info.effectiveKey && current.contains(legacyKey) {
            return false
        }
        return true
    }

    func migrateLegacyDisabledScreenKeysIfNeeded(screens: [NSScreen] = NSScreen.screens) {
        let current = disabledScreens
        guard !current.isEmpty else { return }
        var migrated = current
        var changed = false
        for screen in screens {
            let info = persistentScreenKeyInfo(for: screen)
            let legacyKey = legacyScreenKey(for: screen)
            if legacyKey != info.effectiveKey && migrated.contains(legacyKey) {
                migrated.remove(legacyKey)
                migrated.insert(info.effectiveKey)
                changed = true
            }
        }
        if changed {
            defaults.set(Array(migrated), forKey: Keys.disabledScreens)
        }
    }

    func toggleScreen(_ screen: NSScreen) {
        let info = persistentScreenKeyInfo(for: screen)
        let legacyKey = legacyScreenKey(for: screen)
        if isPrimaryDisplay(screen) && skipPrimaryDisplay {
            defaults.set(false, forKey: Keys.skipPrimaryDisplay)
            var current = disabledScreens
            if info.effectiveKey != info.baseKey && current.contains(info.baseKey) {
                current.remove(info.baseKey)
                for sibling in info.siblingEffectiveKeys {
                    current.insert(sibling)
                }
            }
            current.remove(info.effectiveKey)
            current.remove(legacyKey)
            defaults.set(Array(current), forKey: Keys.disabledScreens)
            onChange?()
            return
        }
        var current = disabledScreens
        if info.effectiveKey != info.baseKey && current.contains(info.baseKey) {
            current.remove(info.baseKey)
            for sibling in info.siblingEffectiveKeys {
                current.insert(sibling)
            }
        }
        let wasDisabled = current.contains(info.effectiveKey) || current.contains(legacyKey)
        current.remove(legacyKey)
        if wasDisabled {
            current.remove(info.effectiveKey)
        } else {
            current.insert(info.effectiveKey)
        }
        disabledScreens = current
    }

    // MARK: - Native Apple Dock Autohide Control

    var isNativeDockAutohideEnabled: Bool {
        Self.appleDockDefaults?.bool(forKey: "autohide") ?? false
    }

    func setNativeDockAutohide(_ enabled: Bool) {
        if Self.effectiveIsSandboxed {
            if let url = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension") {
                NSWorkspace.shared.open(url)
            }
            return
        }
        let scriptSource = "tell application \"System Events\" to set autohide of dock preferences to \(enabled ? "true" : "false")"
        var scriptErr: NSDictionary?
        if let script = NSAppleScript(source: scriptSource) {
            script.executeAndReturnError(&scriptErr)
            if scriptErr == nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    self?.onChange?()
                }
                return
            }
        }

        let errNum = scriptErr?[NSAppleScript.errorNumber] as? Int
        let isPermDenied = (errNum == -1743)
        let extraDetail = (!isPermDenied ? (scriptErr?[NSAppleScript.errorMessage] as? String) : nil)

        // Ask explicit user confirmation before restarting Apple's Dock process
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = isPermDenied ? L10n.dockAutohidePermTitle : L10n.dockAutohideScriptErrorTitle
        if let detail = extraDetail, !detail.isEmpty {
            alert.informativeText = "\(L10n.dockAutohidePermMessage)\n\n(\(detail))"
        } else {
            alert.informativeText = L10n.dockAutohidePermMessage
        }
        alert.addButton(withTitle: L10n.dockAutohideRestartBtn)
        alert.addButton(withTitle: L10n.openAutomationSettingsBtn)
        alert.addButton(withTitle: L10n.cancelBtn)

        let choice = alert.runModal()
        if choice == .alertFirstButtonReturn {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
            proc.arguments = ["write", "com.apple.dock", "autohide", "-bool", enabled ? "true" : "false"]
            do {
                try proc.run()
                proc.waitUntilExit()
                guard proc.terminationStatus == 0 else { return }
            } catch {
                return
            }

            let killProc = Process()
            killProc.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
            killProc.arguments = ["Dock"]
            try? killProc.run()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.onChange?()
            }
        } else if choice == .alertSecondButtonReturn {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    // MARK: - Launch at Login (SMAppService on macOS 13+ with Post-Update Recovery)

    private static var isShowingLoginItemRecoveryAlert = false

    /// Tri-state persisted user intent (`.unset` / `.enabled` / `.disabled`).
    /// `.unset` remains open to inferring `.enabled` if the user later enables Launch at Login in System Settings.
    var launchAtLoginIntent: LaunchAtLoginIntent {
        get {
            guard let raw = defaults.string(forKey: Keys.launchAtLoginIntent),
                  let intent = LaunchAtLoginIntent(rawValue: raw) else {
                return .unset
            }
            return intent
        }
        set {
            if newValue == .unset {
                defaults.removeObject(forKey: Keys.launchAtLoginIntent)
            } else {
                defaults.set(newValue.rawValue, forKey: Keys.launchAtLoginIntent)
            }
        }
    }

    var lastLoginItemRecoveryPromptOSBuild: String? {
        get { defaults.string(forKey: Keys.lastLoginItemRecoveryPromptOSBuild) }
        set {
            if let value = newValue, !value.isEmpty {
                defaults.set(value, forKey: Keys.lastLoginItemRecoveryPromptOSBuild)
            } else {
                defaults.removeObject(forKey: Keys.lastLoginItemRecoveryPromptOSBuild)
            }
        }
    }

    /// Locale-independent macOS build key (`macOS-<major>.<minor>.<patch>-<kern.osversion>`), safe inside App Sandbox.
    static func currentOSBuildIdentifier() -> String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        var size = 0
        var kernBuild = ""
        if sysctlbyname("kern.osversion", nil, &size, nil, 0) == 0, size > 1 {
            var buffer = [CChar](repeating: 0, count: size)
            if sysctlbyname("kern.osversion", &buffer, &size, nil, 0) == 0 {
                kernBuild = String(cString: buffer).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return LoginItemRecoveryEvaluator.composeOSBuildIdentifier(
            major: v.majorVersion,
            minor: v.minorVersion,
            patch: v.patchVersion,
            kernelBuild: kernBuild
        )
    }

    enum LegacyLaunchAgentRemovalError: Error, Equatable {
        case stillPresentAfterRemoval
    }

    enum LegacyLaunchAgentRemovalResult {
        case absent
        case removed
        case failed(Error)
    }

    private func resetLegacyCleanupTracking() {
        hasPendingLegacyCleanup = false
        lastLegacyCleanupErrorDescription = nil
        legacyCleanupBackoffStep = 0
        nextLegacyCleanupEligibleTimestamp = 0
    }

    private func markPendingLegacyCleanup() {
        hasPendingLegacyCleanup = true
        legacyCleanupBackoffStep = 0
        nextLegacyCleanupEligibleTimestamp = 0
    }

    func removeLegacyLaunchAgentIfPresent(
        fileManager: FileManager = .default,
        legacyRemover: ((URL) throws -> Void)? = nil
    ) -> LegacyLaunchAgentRemovalResult {
        guard !Self.effectiveIsSandboxed,
              let legacyURL = legacyLaunchAgentURL,
              fileManager.fileExists(atPath: legacyURL.path) else {
            resetLegacyCleanupTracking()
            return .absent
        }
        do {
            if let remover = legacyRemover ?? legacyLaunchAgentRemover {
                try remover(legacyURL)
            } else {
                try fileManager.removeItem(at: legacyURL)
            }
            if fileManager.fileExists(atPath: legacyURL.path) {
                hasPendingLegacyCleanup = true
                lastLegacyCleanupErrorDescription = nil
                return .failed(LegacyLaunchAgentRemovalError.stillPresentAfterRemoval)
            }
            resetLegacyCleanupTracking()
            return .removed
        } catch {
            hasPendingLegacyCleanup = true
            lastLegacyCleanupErrorDescription = error.localizedDescription
            return .failed(error)
        }
    }

    /// Reconciles any lingering legacy LaunchAgent plist once modern `SMAppService` is confirmed `.enabled`
    /// (or when explicit intent is `.disabled`), preventing dual-launch overlap before the next reboot.
    /// Applies progressive backoff (`5 s -> 15 s -> 60 s`) BEFORE filesystem or `SMAppService` queries on
    /// non-forced periodic ticks; `force: true` (e.g. returning to Preferences) always runs immediately.
    @discardableResult
    func reconcilePendingLegacyCleanupIfModernEnabled(
        force: Bool = false,
        now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent(),
        statusProvider: () -> LoginItemServiceStatus = { LoginItemServiceStatus(smStatus: SMAppService.mainApp.status) },
        fileManager: FileManager = .default,
        legacyRemover: ((URL) throws -> Void)? = nil
    ) -> LegacyCleanupReconciliationResult {
        guard !Self.effectiveIsSandboxed, let legacyURL = legacyLaunchAgentURL else {
            resetLegacyCleanupTracking()
            return .absent
        }

        // R5-P3-01: Check progressive backoff BEFORE fileExists or SMAppService status queries on periodic ticks.
        if !force && nextLegacyCleanupEligibleTimestamp > 0 && now < nextLegacyCleanupEligibleTimestamp {
            return .throttled
        }

        guard fileManager.fileExists(atPath: legacyURL.path) else {
            resetLegacyCleanupTracking()
            return .absent
        }

        let liveStatus = statusProvider()
        guard liveStatus == .enabled || launchAtLoginIntent == .disabled else {
            // Modern is not .enabled yet (e.g., .requiresApproval / .notRegistered): keep legacy plist intact and back off!
            let delay = LoginItemRecoveryEvaluator.legacyCleanupBackoffInterval(attemptIndex: legacyCleanupBackoffStep)
            legacyCleanupBackoffStep = min(legacyCleanupBackoffStep + 1, 2)
            nextLegacyCleanupEligibleTimestamp = now + delay
            hasPendingLegacyCleanup = true
            return .preservedAwaitingModernEnabled
        }

        if liveStatus == .enabled && launchAtLoginIntent == .unset {
            launchAtLoginIntent = .enabled
        }

        switch removeLegacyLaunchAgentIfPresent(fileManager: fileManager, legacyRemover: legacyRemover) {
        case .absent:
            return .absent
        case .removed:
            return .removed
        case .failed(let err):
            let delay = LoginItemRecoveryEvaluator.legacyCleanupBackoffInterval(attemptIndex: legacyCleanupBackoffStep)
            legacyCleanupBackoffStep = min(legacyCleanupBackoffStep + 1, 2)
            nextLegacyCleanupEligibleTimestamp = now + delay
            let detail = Self.userFacingUnderlyingDetail(for: err) ?? ""
            return .failed(detail)
        }
    }

    private static func userFacingUnderlyingDetail(for error: Error) -> String? {
        if error is LegacyLaunchAgentRemovalError {
            return nil
        }
        let trimmed = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var currentLoginItemServiceStatus: LoginItemServiceStatus {
        LoginItemServiceStatus(smStatus: SMAppService.mainApp.status)
    }

    func currentLegacyLaunchAgentStatus(
        fileManager: FileManager = .default,
        legacyStatusProvider: (URL) -> LoginItemServiceStatus = { LoginItemServiceStatus(smStatus: SMAppService.statusForLegacyPlist(at: $0)) }
    ) -> LoginItemServiceStatus {
        guard !Self.effectiveIsSandboxed,
              let legacyURL = legacyLaunchAgentURL,
              fileManager.fileExists(atPath: legacyURL.path) else {
            return .notRegistered
        }
        return legacyStatusProvider(legacyURL)
    }

    static func openLoginItemsSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func launchAtLoginDisplayState(
        statusProvider: () -> LoginItemServiceStatus = { LoginItemServiceStatus(smStatus: SMAppService.mainApp.status) },
        fileManager: FileManager = .default,
        legacyStatusProvider: (URL) -> LoginItemServiceStatus = { LoginItemServiceStatus(smStatus: SMAppService.statusForLegacyPlist(at: $0)) }
    ) -> LaunchAtLoginDisplayState {
        let legacyStatus = currentLegacyLaunchAgentStatus(
            fileManager: fileManager,
            legacyStatusProvider: legacyStatusProvider
        )
        return LoginItemRecoveryEvaluator.resolveDisplayState(
            intent: launchAtLoginIntent,
            status: statusProvider(),
            legacyStatus: legacyStatus
        )
    }

    static func launchAtLoginControlTitle(for state: LaunchAtLoginDisplayState) -> String {
        switch state {
        case .off, .enabled:
            return L10n.launchAtLogin
        case .requiresApproval:
            return "\(L10n.launchAtLogin)\(L10n.loginItemRequiresApprovalBadge)"
        case .recoveryPending:
            return "\(L10n.launchAtLogin)\(L10n.loginItemRecoveryPendingBadge)"
        }
    }

    static func presentLoginItemRecoveryAlert(
        reason: LoginItemAlertReason,
        actions: LoginItemAlertActions
    ) {
        let presentBlock = {
            guard !isShowingLoginItemRecoveryAlert else { return }
            isShowingLoginItemRecoveryAlert = true
            defer { isShowingLoginItemRecoveryAlert = false }

            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = .informational
            switch reason {
            case .requiresApproval:
                alert.messageText = L10n.loginItemRecoveryRequiresApprovalTitle
                alert.informativeText = L10n.loginItemRecoveryRequiresApprovalMessage
                alert.addButton(withTitle: L10n.openLoginItemsSettingsBtn)
                alert.addButton(withTitle: L10n.laterButton)
                alert.addButton(withTitle: L10n.loginItemKeepOffBtn)
                let response = alert.runModal()
                if response == .alertFirstButtonReturn {
                    actions.openSettings()
                } else if response == .alertThirdButtonReturn {
                    actions.keepOff()
                }
            case .registrationFailed(let detail):
                alert.messageText = L10n.loginItemRecoveryFailedTitle
                if let detail = detail, !detail.isEmpty {
                    alert.informativeText = "\(L10n.loginItemRecoveryFailedMessage)\n\n(\(detail))"
                } else {
                    alert.informativeText = L10n.loginItemRecoveryFailedMessage
                }
                alert.addButton(withTitle: L10n.loginItemRetryBtn)
                alert.addButton(withTitle: L10n.laterButton)
                alert.addButton(withTitle: L10n.loginItemKeepOffBtn)
                let response = alert.runModal()
                if response == .alertFirstButtonReturn {
                    actions.retry()
                } else if response == .alertThirdButtonReturn {
                    actions.keepOff()
                }
            }
        }
        if Thread.isMainThread {
            presentBlock()
        } else {
            DispatchQueue.main.async(execute: presentBlock)
        }
    }

    /// Unified startup maintenance for Launch at Login (legacy LaunchAgent migration + post-update SMAppService recovery).
    /// - Checks real legacy LaunchAgent authorization (`SMAppService.statusForLegacyPlist(at:)`) before migrating;
    ///   never infers `.enabled` from a revoked/disabled/indeterminate legacy plist.
    /// - Registers modern `SMAppService.mainApp` FIRST before deleting a working legacy LaunchAgent plist, preserving
    ///   the legacy plist intact if modern registration fails or returns `.notFound`.
    /// - Performs at most ONE `SMAppService.mainApp.register()` call per startup.
    /// - Defers alert presentation and revalidates live intent + status on the main thread right before presenting,
    ///   recording `lastLoginItemRecoveryPromptOSBuild` only when the alert is actually shown.
    @discardableResult
    func recoverLaunchAtLoginIfNeeded(
        isAppBundle: Bool = (Bundle.main.bundleURL.pathExtension == "app"),
        osBuild: String = DockSettings.currentOSBuildIdentifier(),
        statusProvider: @escaping () -> LoginItemServiceStatus = { LoginItemServiceStatus(smStatus: SMAppService.mainApp.status) },
        legacyStatusProvider: @escaping (URL) -> LoginItemServiceStatus = { LoginItemServiceStatus(smStatus: SMAppService.statusForLegacyPlist(at: $0)) },
        registerHandler: @escaping () throws -> Void = { try SMAppService.mainApp.register() },
        unregisterHandler: @escaping () throws -> Void = { try SMAppService.mainApp.unregister() },
        openSettingsHandler: @escaping () -> Void = { DockSettings.openLoginItemsSystemSettings() },
        fileManager: FileManager = .default,
        scheduleDeferredPrompt: (@escaping () -> Void) -> Void = { work in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
        },
        alertPresenter: ((_ reason: LoginItemAlertReason, _ actions: LoginItemAlertActions) -> Void)? = nil,
        keepOffErrorHandler: ((Error) -> Void)? = nil,
        retryErrorHandler: ((Error) -> Void)? = nil
    ) -> LoginItemRecoveryOutcome {
        guard isAppBundle else { return .skippedNotAppBundle }

        func scheduleValidatedPrompt(_ initialReason: LoginItemAlertReason) {
            scheduleDeferredPrompt { [weak self] in
                guard let self = self else { return }
                let runRevalidatedPresentation = {
                    if alertPresenter == nil && Self.isShowingLoginItemRecoveryAlert {
                        return
                    }
                    let liveStatus = statusProvider()
                    let liveLegacyStatus = self.currentLegacyLaunchAgentStatus(
                        fileManager: fileManager,
                        legacyStatusProvider: legacyStatusProvider
                    )
                    let legacyPlistStillExists = !Self.effectiveIsSandboxed
                        && self.legacyLaunchAgentURL != nil
                        && fileManager.fileExists(atPath: self.legacyLaunchAgentURL!.path)
                    // R5-P2-01: If a legacy LaunchAgent became authorized (.enabled) or modern transitioned to
                    // .requiresApproval/.enabled during the 500 ms delay, arm reconciliation so periodic ticks
                    // remove the legacy plist as soon as modern becomes .enabled (or immediately if already .enabled).
                    if legacyPlistStillExists && (liveLegacyStatus == .enabled || liveStatus == .requiresApproval || liveStatus == .enabled) {
                        self.markPendingLegacyCleanup()
                        if liveStatus == .enabled {
                            _ = self.reconcilePendingLegacyCleanupIfModernEnabled(
                                force: true,
                                statusProvider: statusProvider,
                                fileManager: fileManager
                            )
                        }
                    }
                    guard let validated = LoginItemRecoveryEvaluator.revalidateDeferredPrompt(
                        currentIntent: self.launchAtLoginIntent,
                        currentStatus: liveStatus,
                        legacyStatus: liveLegacyStatus,
                        initialReason: initialReason,
                        currentOSBuild: osBuild,
                        lastPromptedOSBuild: self.lastLoginItemRecoveryPromptOSBuild
                    ) else {
                        return
                    }
                    self.lastLoginItemRecoveryPromptOSBuild = validated.osBuildToRecord
                    let actions = LoginItemAlertActions(
                        openSettings: openSettingsHandler,
                        retry: {
                            _ = self.setLaunchAtLogin(
                                true,
                                statusProvider: statusProvider,
                                registerHandler: registerHandler,
                                unregisterHandler: unregisterHandler,
                                openSettingsHandler: openSettingsHandler,
                                fileManager: fileManager,
                                errorHandler: retryErrorHandler
                            )
                            self.onLaunchAtLoginStateChange?()
                        },
                        keepOff: {
                            _ = self.setLaunchAtLogin(
                                false,
                                statusProvider: statusProvider,
                                registerHandler: registerHandler,
                                unregisterHandler: unregisterHandler,
                                openSettingsHandler: openSettingsHandler,
                                fileManager: fileManager,
                                errorHandler: keepOffErrorHandler
                            )
                            self.onLaunchAtLoginStateChange?()
                        }
                    )
                    if let customPresenter = alertPresenter {
                        customPresenter(validated.reason, actions)
                    } else {
                        Self.presentLoginItemRecoveryAlert(reason: validated.reason, actions: actions)
                    }
                }
                if alertPresenter != nil || Thread.isMainThread {
                    runRevalidatedPresentation()
                } else {
                    DispatchQueue.main.async(execute: runRevalidatedPresentation)
                }
            }
        }

        let currentStatus = statusProvider()
        let hasLegacyPlist = !Self.effectiveIsSandboxed
            && legacyLaunchAgentURL != nil
            && fileManager.fileExists(atPath: legacyLaunchAgentURL!.path)
        let legacyStatus: LoginItemServiceStatus = hasLegacyPlist
            ? legacyStatusProvider(legacyLaunchAgentURL!)
            : .notRegistered

        // 1. Safe legacy LaunchAgent migration:
        //    - Check real authorization via SMAppService.statusForLegacyPlist(at:).
        //    - Register modern SMAppService FIRST and ONLY delete a working .enabled legacy plist
        //      once modern SMAppService is confirmed .enabled (never when .requiresApproval/.notFound/.notRegistered).
        //    - Never silently ignore legacy removal failure via try?.
        if hasLegacyPlist {
            if launchAtLoginIntent == .disabled {
                // Respect explicit .disabled: clean up stale plist if removable, never infer .enabled, 0 register calls.
                switch removeLegacyLaunchAgentIfPresent(fileManager: fileManager) {
                case .removed, .absent:
                    return .noActionNeeded
                case .failed(let err):
                    return .pendingLegacyCleanup(errorDescription: Self.userFacingUnderlyingDetail(for: err) ?? "")
                }
            }

            if legacyStatus == .enabled {
                switch currentStatus {
                case .enabled:
                    launchAtLoginIntent = .enabled
                    switch removeLegacyLaunchAgentIfPresent(fileManager: fileManager) {
                    case .removed, .absent:
                        return .noActionNeeded
                    case .failed(let err):
                        return .recoveredWithPendingLegacyCleanup(errorDescription: Self.userFacingUnderlyingDetail(for: err) ?? "")
                    }

                case .requiresApproval:
                    // R3-P2-01 & R4-P2-01: Keep working legacy LaunchAgent intact until modern SMAppService reaches .enabled,
                    // and suppress the generic "disabled in System Settings" alert while the legacy LaunchAgent is still active.
                    // Mark pending legacy cleanup so reconciliation deletes the legacy plist as soon as modern becomes .enabled.
                    launchAtLoginIntent = .enabled
                    markPendingLegacyCleanup()
                    return .legacyAgentActiveAwaitingModernApproval

                case .notFound:
                    // Modern service unavailable: preserve working legacy LaunchAgent intact on disk!
                    markPendingLegacyCleanup()
                    return .serviceNotFound

                case .notRegistered:
                    // Register modern SMAppService FIRST before removing the working legacy plist.
                    var didThrow = false
                    var thrownMessage: String?
                    do {
                        try registerHandler()
                    } catch {
                        didThrow = true
                        thrownMessage = error.localizedDescription
                    }
                    let postStatus = statusProvider()
                    switch postStatus {
                    case .enabled:
                        launchAtLoginIntent = .enabled
                        switch removeLegacyLaunchAgentIfPresent(fileManager: fileManager) {
                        case .removed, .absent:
                            return .recoveredSilently
                        case .failed(let err):
                            return .recoveredWithPendingLegacyCleanup(errorDescription: Self.userFacingUnderlyingDetail(for: err) ?? "")
                        }

                    case .requiresApproval:
                        // R3-P2-01 & R4-P2-01: Modern is NOT .enabled yet — preserve working legacy plist and suppress
                        // the generic "disabled" alert while the legacy agent keeps Launch at Login operational.
                        launchAtLoginIntent = .enabled
                        markPendingLegacyCleanup()
                        return .legacyAgentActiveAwaitingModernApproval

                    case .notFound:
                        // Preserve working legacy LaunchAgent intact on disk.
                        markPendingLegacyCleanup()
                        return .serviceNotFound

                    case .notRegistered:
                        // Modern registration failed: preserve working legacy LaunchAgent intact on disk!
                        markPendingLegacyCleanup()
                        let trimmedError = thrownMessage?.trimmingCharacters(in: .whitespacesAndNewlines)
                        let preservedError = (didThrow && trimmedError?.isEmpty == false) ? trimmedError : nil
                        return .legacyMigrationIncompletePreservedLegacy(errorDescription: preservedError)
                    }
                }
            }
            // If legacyStatus != .enabled (revoked/disabled/indeterminate), do NOT infer .enabled from the plist!
            // Fall through to modern-only evaluation; if modern is confirmed .enabled, clean up the obsolete plist.
        }

        // 2. Modern SMAppService startup recovery using tri-state intent.
        let decision = LoginItemRecoveryEvaluator.evaluateStartup(
            isRunningFromAppBundle: true,
            storedIntent: launchAtLoginIntent,
            currentStatus: currentStatus,
            currentOSBuild: osBuild,
            lastPromptedOSBuild: lastLoginItemRecoveryPromptOSBuild
        )

        if let inferred = decision.intentToPersist {
            launchAtLoginIntent = inferred
        }

        if hasLegacyPlist && currentStatus == .enabled {
            if case .failed(let err) = removeLegacyLaunchAgentIfPresent(fileManager: fileManager) {
                return .recoveredWithPendingLegacyCleanup(errorDescription: Self.userFacingUnderlyingDetail(for: err) ?? "")
            }
        } else if hasLegacyPlist && currentStatus == .requiresApproval {
            markPendingLegacyCleanup()
        }

        switch decision.action {
        case .noAction:
            return .noActionNeeded

        case .schedulePrompt(let reason):
            scheduleValidatedPrompt(reason)
            return .scheduledPrompt(reason)

        case .suppressedAlreadyPromptedForOSBuild(let reason):
            return .suppressedAlreadyPromptedForOSBuild(reason)

        case .attemptSilentRegister:
            var didThrow = false
            var thrownMessage: String?
            do {
                try registerHandler()
            } catch {
                didThrow = true
                thrownMessage = error.localizedDescription
            }
            let postStatus = statusProvider()
            let postOutcome = LoginItemRecoveryEvaluator.evaluateAfterSilentRegisterAttempt(
                didThrowError: didThrow,
                errorDescription: thrownMessage,
                postAttemptStatus: postStatus,
                currentOSBuild: osBuild,
                lastPromptedOSBuild: lastLoginItemRecoveryPromptOSBuild
            )
            switch postOutcome {
            case .recoveredSilently:
                if hasLegacyPlist {
                    if case .failed(let err) = removeLegacyLaunchAgentIfPresent(fileManager: fileManager) {
                        return .recoveredWithPendingLegacyCleanup(errorDescription: Self.userFacingUnderlyingDetail(for: err) ?? "")
                    }
                }
                return .recoveredSilently
            case .serviceNotFound:
                return .serviceNotFound
            case .schedulePrompt(let reason):
                if hasLegacyPlist && postStatus == .requiresApproval {
                    markPendingLegacyCleanup()
                }
                scheduleValidatedPrompt(reason)
                return .scheduledPrompt(reason)
            case .suppressedAlreadyPromptedForOSBuild(let reason):
                if hasLegacyPlist && postStatus == .requiresApproval {
                    markPendingLegacyCleanup()
                }
                return .suppressedAlreadyPromptedForOSBuild(reason)
            }
        }
    }

    var launchAtLoginRequiresApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    static func alertTitle(for error: Error) -> String {
        if let opErr = error as? LoginItemOperationError, case .legacyCleanupPending = opErr {
            return L10n.loginItemLegacyCleanupTitle
        }
        return L10n.loginItemErrorTitle
    }

    private func presentOrDispatchLoginItemError(
        _ error: Error,
        offerLoginItemsSettings: Bool,
        openSettingsHandler: () -> Void,
        errorHandler: ((Error) -> Void)?
    ) {
        if let errorHandler = errorHandler {
            errorHandler(error)
        } else {
            let isNonFatalLegacyCleanup: Bool
            if let opErr = error as? LoginItemOperationError, case .legacyCleanupPending = opErr {
                isNonFatalLegacyCleanup = true
            } else {
                isNonFatalLegacyCleanup = false
            }
            if !isNonFatalLegacyCleanup {
                NSSound.beep()
            }
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = isNonFatalLegacyCleanup ? .informational : .warning
            alert.messageText = Self.alertTitle(for: error)
            alert.informativeText = error.localizedDescription
            if offerLoginItemsSettings {
                alert.addButton(withTitle: L10n.openLoginItemsSettingsBtn)
                alert.addButton(withTitle: L10n.okBtn)
                if alert.runModal() == .alertFirstButtonReturn {
                    openSettingsHandler()
                }
            } else {
                alert.addButton(withTitle: L10n.okBtn)
                alert.runModal()
            }
        }
    }

    @discardableResult
    func setLaunchAtLogin(
        _ enabled: Bool,
        statusProvider: () -> LoginItemServiceStatus = { LoginItemServiceStatus(smStatus: SMAppService.mainApp.status) },
        registerHandler: () throws -> Void = { try SMAppService.mainApp.register() },
        unregisterHandler: () throws -> Void = { try SMAppService.mainApp.unregister() },
        openSettingsHandler: () -> Void = { DockSettings.openLoginItemsSystemSettings() },
        fileManager: FileManager = .default,
        errorHandler: ((Error) -> Void)? = nil
    ) -> Bool {
        if !enabled {
            launchAtLoginIntent = .disabled

            var unregisterError: Error?
            var legacyRemovalError: Error?

            let currentStatus = statusProvider()
            if currentStatus == .enabled || currentStatus == .requiresApproval {
                do {
                    try unregisterHandler()
                } catch {
                    unregisterError = error
                }
            }

            if case .failed(let err) = removeLegacyLaunchAgentIfPresent(fileManager: fileManager) {
                legacyRemovalError = err
            }

            let postStatus = statusProvider()
            let modernStillPresent = (postStatus == .enabled || postStatus == .requiresApproval)
            let legacyStillPresent = !Self.effectiveIsSandboxed
                && legacyLaunchAgentURL != nil
                && fileManager.fileExists(atPath: legacyLaunchAgentURL!.path)

            // R3-P3-01 & R4-P3-01: Treat job-not-found / already-unregistered error as idempotent success
            // ONLY when final re-checks affirmatively confirm postStatus == .notRegistered (NOT .notFound,
            // which Apple defines as an indeterminate query error) AND legacy plist is absent.
            if let unregErr = unregisterError,
               LoginItemRecoveryEvaluator.isAlreadyUnregisteredError(unregErr),
               postStatus == .notRegistered,
               !legacyStillPresent,
               legacyRemovalError == nil {
                hasPendingLegacyCleanup = false
                lastLegacyCleanupErrorDescription = nil
                return true
            }

            if let err = unregisterError ?? legacyRemovalError {
                let wrapped = LoginItemOperationError.disableIncomplete(underlyingDetail: Self.userFacingUnderlyingDetail(for: err))
                presentOrDispatchLoginItemError(
                    wrapped,
                    offerLoginItemsSettings: true,
                    openSettingsHandler: openSettingsHandler,
                    errorHandler: errorHandler
                )
                return false
            }

            if modernStillPresent || legacyStillPresent {
                presentOrDispatchLoginItemError(
                    LoginItemOperationError.disableIncomplete(underlyingDetail: nil),
                    offerLoginItemsSettings: true,
                    openSettingsHandler: openSettingsHandler,
                    errorHandler: errorHandler
                )
                return false
            }

            return true
        }

        // enabled == true:
        // - Register modern SMAppService FIRST.
        // - Only remove any legacy LaunchAgent plist once modern SMAppService is confirmed .enabled
        //   (NEVER when .requiresApproval, so a working legacy LaunchAgent is not lost before approval).
        // - If modern reaches .enabled yet legacy plist removal fails, record pending cleanup and surface a
        //   clear non-fatal notice explicitly (R4-P2-02) rather than silently lumping .failed with .removed.
        func finalizeEnabledWithLegacyCleanup() -> Bool {
            launchAtLoginIntent = .enabled
            switch removeLegacyLaunchAgentIfPresent(fileManager: fileManager) {
            case .removed, .absent:
                return true
            case .failed(let err):
                presentOrDispatchLoginItemError(
                    LoginItemOperationError.legacyCleanupPending(underlyingDetail: Self.userFacingUnderlyingDetail(for: err)),
                    offerLoginItemsSettings: false,
                    openSettingsHandler: openSettingsHandler,
                    errorHandler: errorHandler
                )
                return true
            }
        }

        func finalizeRequiresApprovalPreservingLegacy() -> Bool {
            launchAtLoginIntent = .enabled
            if !Self.effectiveIsSandboxed, let legacyURL = legacyLaunchAgentURL,
               fileManager.fileExists(atPath: legacyURL.path) {
                markPendingLegacyCleanup()
            }
            openSettingsHandler()
            return true
        }

        do {
            try registerHandler()
            let postStatus = statusProvider()
            if postStatus == .enabled {
                return finalizeEnabledWithLegacyCleanup()
            }
            if postStatus == .requiresApproval {
                return finalizeRequiresApprovalPreservingLegacy()
            }
            let unconfirmedError: LoginItemOperationError = (postStatus == .notFound)
                ? .serviceNotFound
                : .registrationNotConfirmed
            presentOrDispatchLoginItemError(
                unconfirmedError,
                offerLoginItemsSettings: false,
                openSettingsHandler: openSettingsHandler,
                errorHandler: errorHandler
            )
            return false
        } catch {
            let postStatus = statusProvider()
            if postStatus == .enabled {
                return finalizeEnabledWithLegacyCleanup()
            }
            if postStatus == .requiresApproval {
                return finalizeRequiresApprovalPreservingLegacy()
            }
            presentOrDispatchLoginItemError(
                error,
                offerLoginItemsSettings: false,
                openSettingsHandler: openSettingsHandler,
                errorHandler: errorHandler
            )
            return false
        }
    }

    var launchAtLogin: Bool {
        get {
            launchAtLoginDisplayState() != .off
        }
        set {
            setLaunchAtLogin(newValue)
        }
    }
}

// MARK: - Pure Login Item Recovery State Machine (v1.14.1)

enum LaunchAtLoginIntent: String, Equatable {
    case unset = "unset"
    case enabled = "enabled"
    case disabled = "disabled"
}

enum LoginItemServiceStatus: Equatable {
    case notRegistered
    case enabled
    case requiresApproval
    case notFound

    init(smStatus: SMAppService.Status) {
        switch smStatus {
        case .notRegistered:
            self = .notRegistered
        case .enabled:
            self = .enabled
        case .requiresApproval:
            self = .requiresApproval
        case .notFound:
            self = .notFound
        @unknown default:
            self = .notFound
        }
    }
}

enum LaunchAtLoginDisplayState: Equatable {
    case off
    case enabled
    case requiresApproval
    case recoveryPending
}

enum LoginItemAlertReason: Equatable {
    case requiresApproval
    case registrationFailed(errorDescription: String?)
}

struct LoginItemAlertActions {
    let openSettings: () -> Void
    let retry: () -> Void
    let keepOff: () -> Void
}

enum LoginItemOperationError: LocalizedError, Equatable {
    case registrationNotConfirmed
    case serviceNotFound
    case disableIncomplete(underlyingDetail: String?)
    case legacyCleanupPending(underlyingDetail: String?)

    var errorDescription: String? {
        switch self {
        case .registrationNotConfirmed, .serviceNotFound:
            return L10n.loginItemRegisterUnconfirmedMessage
        case .disableIncomplete(let detail):
            if let detail = detail?.trimmingCharacters(in: .whitespacesAndNewlines), !detail.isEmpty {
                return "\(L10n.loginItemDisableIncompleteMessage)\n\n(\(detail))"
            }
            return L10n.loginItemDisableIncompleteMessage
        case .legacyCleanupPending(let detail):
            if let detail = detail?.trimmingCharacters(in: .whitespacesAndNewlines), !detail.isEmpty {
                return "\(L10n.loginItemLegacyCleanupPendingMessage)\n\n(\(detail))"
            }
            return L10n.loginItemLegacyCleanupPendingMessage
        }
    }
}

enum LegacyCleanupReconciliationResult: Equatable {
    case absent
    case preservedAwaitingModernEnabled
    case throttled
    case removed
    case failed(String)
}

enum LoginItemRecoveryOutcome: Equatable {
    case skippedNotAppBundle
    case noActionNeeded
    case recoveredSilently
    case legacyAgentActiveAwaitingModernApproval
    case recoveredWithPendingLegacyCleanup(errorDescription: String)
    case pendingLegacyCleanup(errorDescription: String)
    case serviceNotFound
    case legacyMigrationIncompletePreservedLegacy(errorDescription: String?)
    case scheduledPrompt(LoginItemAlertReason)
    case suppressedAlreadyPromptedForOSBuild(LoginItemAlertReason)
}

enum LoginItemRecoveryEvaluator {
    enum StartupAction: Equatable {
        case noAction
        case attemptSilentRegister
        case schedulePrompt(LoginItemAlertReason)
        case suppressedAlreadyPromptedForOSBuild(LoginItemAlertReason)
    }

    struct StartupDecision: Equatable {
        let intentToPersist: LaunchAtLoginIntent?
        let action: StartupAction
    }

    enum PostRegisterOutcome: Equatable {
        case recoveredSilently
        case serviceNotFound
        case schedulePrompt(LoginItemAlertReason)
        case suppressedAlreadyPromptedForOSBuild(LoginItemAlertReason)
    }

    struct ValidatedDeferredPrompt: Equatable {
        let reason: LoginItemAlertReason
        let osBuildToRecord: String
    }

    static func legacyCleanupBackoffInterval(attemptIndex: Int) -> TimeInterval {
        switch attemptIndex {
        case ...0:
            return 5.0
        case 1:
            return 15.0
        default:
            return 60.0
        }
    }

    static func isAlreadyUnregisteredError(_ error: Error) -> Bool {
        let nsError = error as NSError
        let domain = nsError.domain
        let code = nsError.code
        if code == Int(kSMErrorJobNotFound) || code == Int(kSMErrorJobPlistNotFound) {
            if domain == "SMAppServiceErrorDomain"
                || domain == "CFErrorDomainLaunchd"
                || domain == "kSMErrorDomainFramework"
                || domain == "kSMErrorDomainLaunchd" {
                return true
            }
            if #available(macOS 15.0, *), domain == SMAppServiceErrorDomain {
                return true
            }
        }
        if domain == NSPOSIXErrorDomain && code == Int(ENOENT) {
            return true
        }
        return false
    }

    static func composeOSBuildIdentifier(major: Int, minor: Int, patch: Int, kernelBuild: String) -> String {
        let cleanBuild = kernelBuild.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanBuild.isEmpty {
            return "macOS-\(major).\(minor).\(patch)"
        }
        return "macOS-\(major).\(minor).\(patch)-\(cleanBuild)"
    }

    static func normalizedOSBuild(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func shouldPromptForOSBuild(currentOSBuild: String, lastPromptedOSBuild: String?) -> Bool {
        let build = normalizedOSBuild(currentOSBuild)
        guard !build.isEmpty else { return false }
        let previous = lastPromptedOSBuild.map(normalizedOSBuild)
        return previous != build
    }

    static func resolveDisplayState(
        intent: LaunchAtLoginIntent,
        status: LoginItemServiceStatus,
        legacyStatus: LoginItemServiceStatus = .notRegistered
    ) -> LaunchAtLoginDisplayState {
        switch status {
        case .enabled:
            return .enabled
        case .requiresApproval:
            return .requiresApproval
        case .notRegistered, .notFound:
            if legacyStatus == .enabled {
                return .enabled
            }
            return intent == .enabled ? .recoveryPending : .off
        }
    }

    static func shouldOpenPreferencesOnSingleScreenLaunch(
        screenCount: Int,
        statusBeforeStartupRecovery: LoginItemServiceStatus,
        hadEnabledLegacyAgentBeforeRecovery: Bool = false
    ) -> Bool {
        guard screenCount <= 1 else { return false }
        // If neither modern SMAppService nor a legacy LaunchAgent was .enabled before startup,
        // macOS did not auto-launch this process at login — it is a manual launch, so open Preferences
        // even if silent recovery just restored .enabled.
        return statusBeforeStartupRecovery != .enabled && !hadEnabledLegacyAgentBeforeRecovery
    }

    static func evaluateStartup(
        isRunningFromAppBundle: Bool,
        storedIntent: LaunchAtLoginIntent,
        currentStatus: LoginItemServiceStatus,
        currentOSBuild: String,
        lastPromptedOSBuild: String?
    ) -> StartupDecision {
        guard isRunningFromAppBundle else {
            return StartupDecision(intentToPersist: nil, action: .noAction)
        }

        let intentToPersist: LaunchAtLoginIntent?
        let effectiveIntent: LaunchAtLoginIntent
        switch storedIntent {
        case .unset:
            if currentStatus == .enabled {
                intentToPersist = .enabled
                effectiveIntent = .enabled
            } else {
                // Keep .unset open so a later opt-in via System Settings can still be inferred automatically.
                intentToPersist = nil
                effectiveIntent = .unset
            }
        case .enabled:
            intentToPersist = nil
            effectiveIntent = .enabled
        case .disabled:
            intentToPersist = nil
            effectiveIntent = .disabled
        }

        guard effectiveIntent == .enabled else {
            return StartupDecision(intentToPersist: intentToPersist, action: .noAction)
        }

        switch currentStatus {
        case .enabled, .notFound:
            return StartupDecision(intentToPersist: intentToPersist, action: .noAction)

        case .notRegistered:
            return StartupDecision(intentToPersist: intentToPersist, action: .attemptSilentRegister)

        case .requiresApproval:
            let reason = LoginItemAlertReason.requiresApproval
            if shouldPromptForOSBuild(currentOSBuild: currentOSBuild, lastPromptedOSBuild: lastPromptedOSBuild) {
                return StartupDecision(intentToPersist: intentToPersist, action: .schedulePrompt(reason))
            }
            return StartupDecision(intentToPersist: intentToPersist, action: .suppressedAlreadyPromptedForOSBuild(reason))
        }
    }

    static func evaluateAfterSilentRegisterAttempt(
        didThrowError: Bool,
        errorDescription: String?,
        postAttemptStatus: LoginItemServiceStatus,
        currentOSBuild: String,
        lastPromptedOSBuild: String?
    ) -> PostRegisterOutcome {
        switch postAttemptStatus {
        case .enabled:
            return .recoveredSilently

        case .notFound:
            return .serviceNotFound

        case .requiresApproval:
            let reason = LoginItemAlertReason.requiresApproval
            if shouldPromptForOSBuild(currentOSBuild: currentOSBuild, lastPromptedOSBuild: lastPromptedOSBuild) {
                return .schedulePrompt(reason)
            }
            return .suppressedAlreadyPromptedForOSBuild(reason)

        case .notRegistered:
            let trimmedError = errorDescription?.trimmingCharacters(in: .whitespacesAndNewlines)
            let preservedError: String? = (didThrowError && trimmedError?.isEmpty == false) ? trimmedError : nil
            let reason = LoginItemAlertReason.registrationFailed(errorDescription: preservedError)
            if shouldPromptForOSBuild(currentOSBuild: currentOSBuild, lastPromptedOSBuild: lastPromptedOSBuild) {
                return .schedulePrompt(reason)
            }
            return .suppressedAlreadyPromptedForOSBuild(reason)
        }
    }

    /// Revalidates live intent, live SMAppService status, live legacy LaunchAgent status, and OS build throttling
    /// right before presenting a deferred alert so state changes during the startup delay never show stale alerts
    /// (or false "disabled" alerts while a legacy LaunchAgent is active) or burn the OS build slot.
    static func revalidateDeferredPrompt(
        currentIntent: LaunchAtLoginIntent,
        currentStatus: LoginItemServiceStatus,
        legacyStatus: LoginItemServiceStatus = .notRegistered,
        initialReason: LoginItemAlertReason,
        currentOSBuild: String,
        lastPromptedOSBuild: String?
    ) -> ValidatedDeferredPrompt? {
        guard currentIntent == .enabled else { return nil }
        guard legacyStatus != .enabled else { return nil }
        guard shouldPromptForOSBuild(currentOSBuild: currentOSBuild, lastPromptedOSBuild: lastPromptedOSBuild) else {
            return nil
        }

        let effectiveReason: LoginItemAlertReason
        switch currentStatus {
        case .enabled, .notFound:
            return nil
        case .requiresApproval:
            effectiveReason = .requiresApproval
        case .notRegistered:
            switch initialReason {
            case .registrationFailed:
                effectiveReason = initialReason
            case .requiresApproval:
                // Status dropped from .requiresApproval to .notRegistered during delay; do not show an approval prompt for an unregistered item.
                return nil
            }
        }
        return ValidatedDeferredPrompt(
            reason: effectiveReason,
            osBuildToRecord: normalizedOSBuild(currentOSBuild)
        )
    }
}
