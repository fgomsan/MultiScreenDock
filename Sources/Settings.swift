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
        static let launchAtLoginDesired = "launchAtLoginDesired"
        static let lastLoginItemRecoveryPromptOSBuild = "lastLoginItemRecoveryPromptOSBuild"
    }

    private static let appleDockDefaults = UserDefaults(suiteName: "com.apple.dock")

    var onChange: (() -> Void)?
    var onMenuBarIconVisibilityChange: ((Bool) -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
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

    static let loginItemsSettingsURL = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!

    private static var isShowingLoginItemRecoveryAlert = false

    private var legacyLaunchAgentURL: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Library/LaunchAgents/\(Self.launchAgentLabel).plist")
    }

    /// Raw stored user intent (`nil` when never bootstrapped or explicitly toggled yet).
    var launchAtLoginDesiredStored: Bool? {
        defaults.object(forKey: Keys.launchAtLoginDesired) as? Bool
    }

    var launchAtLoginDesired: Bool {
        get { launchAtLoginDesiredStored ?? false }
        set { defaults.set(newValue, forKey: Keys.launchAtLoginDesired) }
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

    func migrateLegacyLaunchAgentIfNeeded() {
        guard !Self.effectiveIsSandboxed else { return }
        let fm = FileManager.default
        guard fm.fileExists(atPath: legacyLaunchAgentURL.path) else { return }
        try? fm.removeItem(at: legacyLaunchAgentURL)
        launchAtLoginDesired = true
        if SMAppService.mainApp.status != .enabled {
            try? SMAppService.mainApp.register()
        }
    }

    static func openLoginItemsSystemSettings() {
        if !NSWorkspace.shared.open(loginItemsSettingsURL) {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    static func presentLoginItemRecoveryAlert() {
        let presentBlock = {
            guard !isShowingLoginItemRecoveryAlert else { return }
            guard SMAppService.mainApp.status != .enabled else { return }
            isShowingLoginItemRecoveryAlert = true
            defer { isShowingLoginItemRecoveryAlert = false }

            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = L10n.loginItemRecoveryTitle
            alert.informativeText = L10n.loginItemRecoveryMessage
            alert.addButton(withTitle: L10n.openLoginItemsSettingsBtn)
            alert.addButton(withTitle: L10n.laterButton)
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                openLoginItemsSystemSettings()
            }
        }
        if Thread.isMainThread {
            presentBlock()
        } else {
            DispatchQueue.main.async(execute: presentBlock)
        }
    }

    /// Startup Launch-at-Login recovery invoked when running from a `.app` bundle.
    /// Bootstraps `launchAtLoginDesired` safely on first check from `SMAppService.mainApp.status == .enabled`,
    /// silently attempts one `SMAppService.mainApp.register()` if macOS dropped the Login Item after an update,
    /// and shows at most one guided alert per macOS build if manual approval is required or re-registration fails.
    @discardableResult
    func recoverLaunchAtLoginIfNeeded(
        isAppBundle: Bool = (Bundle.main.bundleURL.pathExtension == "app"),
        osBuild: String = ProcessInfo.processInfo.operatingSystemVersionString,
        statusProvider: () -> LoginItemServiceStatus = { LoginItemServiceStatus(smStatus: SMAppService.mainApp.status) },
        registerHandler: () throws -> Void = { try SMAppService.mainApp.register() },
        promptHandler: (() -> Void)? = nil
    ) -> LoginItemRecoveryOutcome {
        guard isAppBundle else { return .skippedNotAppBundle }

        let currentStatus = statusProvider()
        let decision = LoginItemRecoveryEvaluator.evaluateStartup(
            isRunningFromAppBundle: true,
            storedDesired: launchAtLoginDesiredStored,
            currentStatus: currentStatus,
            currentOSBuild: osBuild,
            lastPromptedOSBuild: lastLoginItemRecoveryPromptOSBuild
        )

        if let bootstrapped = decision.bootstrapDesiredToPersist {
            launchAtLoginDesired = bootstrapped
        }

        let triggerPrompt: (String) -> Void = { buildToRecord in
            self.lastLoginItemRecoveryPromptOSBuild = buildToRecord
            if let customPrompt = promptHandler {
                customPrompt()
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    Self.presentLoginItemRecoveryAlert()
                }
            }
        }

        switch decision.action {
        case .noAction:
            return .noActionNeeded

        case .promptUserToApprove(let buildToRecord):
            triggerPrompt(buildToRecord)
            return .promptedUser

        case .attemptSilentRegister:
            var didThrow = false
            do {
                try registerHandler()
            } catch {
                didThrow = true
            }
            let postStatus = statusProvider()
            let postOutcome = LoginItemRecoveryEvaluator.evaluateAfterSilentRegisterAttempt(
                didThrowError: didThrow,
                postAttemptStatus: postStatus,
                currentOSBuild: osBuild,
                lastPromptedOSBuild: lastLoginItemRecoveryPromptOSBuild
            )
            switch postOutcome {
            case .recoveredSilently:
                return .recoveredSilently
            case .promptUser(let buildToRecord):
                triggerPrompt(buildToRecord)
                return .promptedUser
            case .suppressedAlreadyPromptedForOSBuild:
                return .suppressedAlreadyPromptedForOSBuild
            }
        }
    }

    var launchAtLoginRequiresApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    @discardableResult
    func setLaunchAtLogin(
        _ enabled: Bool,
        statusProvider: () -> LoginItemServiceStatus = { LoginItemServiceStatus(smStatus: SMAppService.mainApp.status) },
        registerHandler: () throws -> Void = { try SMAppService.mainApp.register() },
        unregisterHandler: () throws -> Void = { try SMAppService.mainApp.unregister() },
        openSettingsHandler: () -> Void = { DockSettings.openLoginItemsSystemSettings() },
        errorHandler: ((Error) -> Void)? = nil
    ) -> Bool {
        launchAtLoginDesired = enabled

        if !Self.effectiveIsSandboxed {
            let fm = FileManager.default
            if fm.fileExists(atPath: legacyLaunchAgentURL.path) {
                try? fm.removeItem(at: legacyLaunchAgentURL)
            }
        }

        do {
            if enabled {
                try registerHandler()
                if statusProvider() == .requiresApproval {
                    openSettingsHandler()
                }
            } else if statusProvider() != .notRegistered {
                try unregisterHandler()
            }
            return true
        } catch {
            if enabled && statusProvider() == .requiresApproval {
                openSettingsHandler()
                return true
            }
            if let errorHandler = errorHandler {
                errorHandler(error)
            } else {
                NSSound.beep()
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = L10n.loginItemErrorTitle
                alert.informativeText = error.localizedDescription
                alert.addButton(withTitle: L10n.okBtn)
                alert.runModal()
            }
            return false
        }
    }

    var launchAtLogin: Bool {
        get {
            let status = SMAppService.mainApp.status
            return status == .enabled || status == .requiresApproval
        }
        set {
            setLaunchAtLogin(newValue)
        }
    }
}

// MARK: - Pure Login Item Recovery State Machine (v1.14.1)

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

enum LoginItemRecoveryOutcome: Equatable {
    case skippedNotAppBundle
    case noActionNeeded
    case recoveredSilently
    case promptedUser
    case suppressedAlreadyPromptedForOSBuild
}

enum LoginItemRecoveryEvaluator {
    enum StartupAction: Equatable {
        case noAction
        case attemptSilentRegister
        case promptUserToApprove(osBuildToRecord: String)
    }

    struct StartupDecision: Equatable {
        let bootstrapDesiredToPersist: Bool?
        let action: StartupAction
    }

    enum PostRegisterOutcome: Equatable {
        case recoveredSilently
        case promptUser(osBuildToRecord: String)
        case suppressedAlreadyPromptedForOSBuild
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

    static func evaluateStartup(
        isRunningFromAppBundle: Bool,
        storedDesired: Bool?,
        currentStatus: LoginItemServiceStatus,
        currentOSBuild: String,
        lastPromptedOSBuild: String?
    ) -> StartupDecision {
        guard isRunningFromAppBundle else {
            return StartupDecision(bootstrapDesiredToPersist: nil, action: .noAction)
        }

        let bootstrapToPersist: Bool?
        let desired: Bool
        if let stored = storedDesired {
            bootstrapToPersist = nil
            desired = stored
        } else {
            let inferred = (currentStatus == .enabled)
            bootstrapToPersist = inferred
            desired = inferred
        }

        guard desired else {
            return StartupDecision(bootstrapDesiredToPersist: bootstrapToPersist, action: .noAction)
        }

        switch currentStatus {
        case .enabled, .notFound:
            return StartupDecision(bootstrapDesiredToPersist: bootstrapToPersist, action: .noAction)

        case .notRegistered:
            return StartupDecision(bootstrapDesiredToPersist: bootstrapToPersist, action: .attemptSilentRegister)

        case .requiresApproval:
            if shouldPromptForOSBuild(currentOSBuild: currentOSBuild, lastPromptedOSBuild: lastPromptedOSBuild) {
                return StartupDecision(
                    bootstrapDesiredToPersist: bootstrapToPersist,
                    action: .promptUserToApprove(osBuildToRecord: normalizedOSBuild(currentOSBuild))
                )
            }
            return StartupDecision(bootstrapDesiredToPersist: bootstrapToPersist, action: .noAction)
        }
    }

    static func evaluateAfterSilentRegisterAttempt(
        didThrowError: Bool,
        postAttemptStatus: LoginItemServiceStatus,
        currentOSBuild: String,
        lastPromptedOSBuild: String?
    ) -> PostRegisterOutcome {
        if postAttemptStatus == .enabled {
            return .recoveredSilently
        }
        _ = didThrowError
        if shouldPromptForOSBuild(currentOSBuild: currentOSBuild, lastPromptedOSBuild: lastPromptedOSBuild) {
            return .promptUser(osBuildToRecord: normalizedOSBuild(currentOSBuild))
        }
        return .suppressedAlreadyPromptedForOSBuild
    }
}
