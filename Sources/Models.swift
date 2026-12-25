import Cocoa
import Darwin

enum DockStackSortOrder: Int, Equatable {
    case name = 1
    case dateAdded = 2
    case dateModified = 3
    case dateCreated = 4
    case kind = 5
}

enum DockStackStyle: Int, Equatable {
    case automatic = 0
    case fan = 1
    case grid = 2
    case list = 3
}

struct DockFolderStackConfig: Equatable {
    let sortOrder: DockStackSortOrder
    let style: DockStackStyle
    let displayAsStack: Bool

    static func parse(from tileData: [String: Any], folderURL: URL) -> DockFolderStackConfig {
        let isDownloads = folderURL.standardizedFileURL.lastPathComponent.lowercased() == "downloads"
        let defaultSort: DockStackSortOrder = isDownloads ? .dateAdded : .name
        let rawSort = (tileData["arrangement"] as? Int) ?? defaultSort.rawValue
        let sortOrder = DockStackSortOrder(rawValue: rawSort) ?? defaultSort

        let rawStyle = (tileData["showas"] as? Int) ?? 0
        let style = DockStackStyle(rawValue: rawStyle) ?? .automatic

        let rawDisplayAs = (tileData["displayas"] as? Int) ?? (isDownloads ? 0 : 1)
        return DockFolderStackConfig(
            sortOrder: sortOrder,
            style: style,
            displayAsStack: rawDisplayAs == 0
        )
    }
}

enum DockItemKind: Equatable {
    case finder
    case application(bundleID: String?, url: URL)
    case directoryOrFile(url: URL, isDirectory: Bool, stackConfig: DockFolderStackConfig? = nil)
    case separator
    case spacer(isSmall: Bool)
    case trash(isFull: Bool)

    var isTile: Bool {
        switch self {
        case .finder, .application, .directoryOrFile, .trash:
            return true
        case .separator, .spacer:
            return false
        }
    }
}

enum DockPersistentAppEntry: Equatable {
    case application(label: String, bundleID: String?, url: URL)
    case spacer(isSmall: Bool)
}

enum DockPersistentOtherEntry: Equatable {
    case item(label: String, url: URL, isDirectory: Bool, stackConfig: DockFolderStackConfig?)
    case spacer(isSmall: Bool)
}

struct DockBadgeSnapshot: Equatable {
    struct AppNameBadgeEntry: Equatable {
        let normalizedPath: String
        let badge: String
    }

    let byNormalizedPath: [String: String]
    let byUniqueAppName: [String: AppNameBadgeEntry]
    let byUniqueLowercaseTitle: [String: String]

    static let empty = DockBadgeSnapshot(
        byNormalizedPath: [:],
        byUniqueAppName: [:],
        byUniqueLowercaseTitle: [:]
    )
}

enum DockBadgeMatcher {
    struct RawBadgeEntry {
        let url: URL?
        let title: String?
        let rawBadge: String?
    }

    static func normalizedBadgeText(_ raw: String?) -> String? {
        guard let raw = raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Abbreviate large numeric counts explicitly so digits are never silently clipped into misleading numbers.
        let compactDigits = trimmed.replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\u{00A0}", with: "")
        if !compactDigits.isEmpty,
           compactDigits.allSatisfy({ $0.isASCII && $0.isNumber }),
           let count = Int(compactDigits) {
            if count <= 999 {
                return "\(count)"
            } else if count < 10_000 {
                let tenths = count / 100
                let whole = tenths / 10
                let frac = tenths % 10
                return frac == 0 ? "\(whole)k" : "\(whole).\(frac)k"
            } else if count < 100_000 {
                return "\(count / 1000)k"
            } else {
                return "99k+"
            }
        }

        if trimmed.count > 4 {
            return String(trimmed.prefix(3)) + "…"
        }
        return trimmed
    }

    static func buildSnapshot(from entries: [RawBadgeEntry]) -> DockBadgeSnapshot {
        var byPath: [String: String] = [:]
        var allPathsSeen = Set<String>()
        var allAppNameCounts: [String: Int] = [:]
        var allTitleCounts: [String: Int] = [:]
        var appNameBadges: [String: DockBadgeSnapshot.AppNameBadgeEntry] = [:]
        var urlLessTitleBadges: [String: String] = [:]

        // First pass: count all identities (including unbadged Dock items) so duplicate copies are never conflated.
        for entry in entries {
            if let url = entry.url {
                let norm = AppInstanceMatcher.normalizedPath(url)
                if allPathsSeen.insert(norm).inserted {
                    let appName = URL(fileURLWithPath: norm).lastPathComponent
                    if !appName.isEmpty {
                        allAppNameCounts[appName, default: 0] += 1
                    }
                    let rawName = url.lastPathComponent
                    if !rawName.isEmpty && rawName != appName {
                        allAppNameCounts[rawName, default: 0] += 1
                    }
                }
            }
            if let rawTitle = entry.title?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawTitle.isEmpty {
                allTitleCounts[rawTitle.lowercased(), default: 0] += 1
            }
        }

        // Second pass: record badges without letting URL-backed badges leak across distinct copies via title fallback.
        for entry in entries {
            guard let badge = normalizedBadgeText(entry.rawBadge) else { continue }
            if let url = entry.url {
                let norm = AppInstanceMatcher.normalizedPath(url)
                byPath[norm] = badge
                let normName = URL(fileURLWithPath: norm).lastPathComponent
                if !normName.isEmpty {
                    appNameBadges[normName] = .init(normalizedPath: norm, badge: badge)
                }
                let rawName = url.lastPathComponent
                if !rawName.isEmpty && rawName != normName {
                    appNameBadges[rawName] = .init(normalizedPath: norm, badge: badge)
                }
            } else if let rawTitle = entry.title?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !rawTitle.isEmpty {
                urlLessTitleBadges[rawTitle.lowercased()] = badge
            }
        }

        let uniqueByAppName = appNameBadges.filter { allAppNameCounts[$0.key] == 1 }
        let uniqueByTitle = urlLessTitleBadges.filter { allTitleCounts[$0.key] == 1 }
        return DockBadgeSnapshot(
            byNormalizedPath: byPath,
            byUniqueAppName: uniqueByAppName,
            byUniqueLowercaseTitle: uniqueByTitle
        )
    }

    static func badgeLabel(for kind: DockItemKind, label: String, in snapshot: DockBadgeSnapshot) -> String? {
        guard !snapshot.byNormalizedPath.isEmpty
            || !snapshot.byUniqueAppName.isEmpty
            || !snapshot.byUniqueLowercaseTitle.isEmpty else {
            return nil
        }

        switch kind {
        case .application(_, let url):
            let norm = AppInstanceMatcher.normalizedPath(url)
            if let exact = snapshot.byNormalizedPath[norm] {
                return exact
            }
            let appName = url.lastPathComponent
            if !appName.isEmpty, let byName = snapshot.byUniqueAppName[appName] {
                // Only fall back to filename when either side is a macOS System/Cryptex firmlink or Gatekeeper
                // AppTranslocation path (matching AppInstanceMatcher.preferredIndex).
                let isSystemOrTranslocatedAlias =
                    norm.hasPrefix("/System/")
                    || byName.normalizedPath.hasPrefix("/System/")
                    || norm.contains("/AppTranslocation/")
                    || byName.normalizedPath.contains("/AppTranslocation/")
                if isSystemOrTranslocatedAlias {
                    return byName.badge
                }
            }
            let titleKey = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !titleKey.isEmpty, let byTitle = snapshot.byUniqueLowercaseTitle[titleKey] {
                return byTitle
            }
            return nil

        case .finder:
            let finderNorm = AppInstanceMatcher.normalizedPath(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"))
            if let exact = snapshot.byNormalizedPath[finderNorm] {
                return exact
            }
            return snapshot.byUniqueAppName["Finder.app"]?.badge

        case .directoryOrFile, .separator, .spacer, .trash:
            return nil
        }
    }
}

struct DockItem: Equatable {
    let id: String
    let label: String
    let kind: DockItemKind
    let icon: NSImage
    let isRunning: Bool
    let isFrontmost: Bool
    let badgeLabel: String?
    let runningAppPID: pid_t?
    let runningAppLaunchDate: Date?

    init(
        id: String,
        label: String,
        kind: DockItemKind,
        icon: NSImage,
        isRunning: Bool,
        isFrontmost: Bool,
        badgeLabel: String? = nil,
        runningAppPID: pid_t? = nil,
        runningAppLaunchDate: Date? = nil
    ) {
        self.id = id
        self.label = label
        self.kind = kind
        self.icon = icon
        self.isRunning = isRunning
        self.isFrontmost = isFrontmost
        self.badgeLabel = badgeLabel
        self.runningAppPID = runningAppPID
        self.runningAppLaunchDate = runningAppLaunchDate
    }

    static func == (lhs: DockItem, rhs: DockItem) -> Bool {
        lhs.id == rhs.id &&
        lhs.label == rhs.label &&
        lhs.kind == rhs.kind &&
        lhs.isRunning == rhs.isRunning &&
        lhs.isFrontmost == rhs.isFrontmost &&
        lhs.badgeLabel == rhs.badgeLabel &&
        lhs.runningAppPID == rhs.runningAppPID &&
        lhs.runningAppLaunchDate == rhs.runningAppLaunchDate
    }
}

enum AppInstanceMatcher {
    struct IndexedCandidate {
        let bundleID: String?
        let bundleURL: URL?
        let normalizedPath: String?
        let standardizedPath: String?
        let lastPathComponent: String?
    }

    static func normalizedPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    static func indexCandidates(_ candidates: [(bundleID: String?, bundleURL: URL?)]) -> [IndexedCandidate] {
        candidates.map { cand in
            guard let u = cand.bundleURL else {
                return IndexedCandidate(bundleID: cand.bundleID, bundleURL: nil, normalizedPath: nil, standardizedPath: nil, lastPathComponent: nil)
            }
            return IndexedCandidate(
                bundleID: cand.bundleID,
                bundleURL: u,
                normalizedPath: normalizedPath(u),
                standardizedPath: u.standardizedFileURL.path,
                lastPathComponent: u.lastPathComponent
            )
        }
    }

    /// Matches a running app instance by exact bundle path first. Falls back to bundleIdentifier only when
    /// macOS mounts a system app via Cryptex/System firmlinks (e.g. Safari) or Gatekeeper AppTranslocation
    /// with the same bundle filename, preventing two distinct copies of an app (e.g. Xcode vs Xcode-beta)
    /// from confusing Hide/Quit/dots.
    static func preferredIndex(
        targetBundleID: String?,
        targetURL: URL,
        indexedCandidates: [IndexedCandidate]
    ) -> Int? {
        let targetNorm = normalizedPath(targetURL)
        if let exactIdx = indexedCandidates.firstIndex(where: { $0.normalizedPath == targetNorm }) {
            return exactIdx
        }

        guard let bid = targetBundleID, !bid.isEmpty else { return nil }
        let targetName = targetURL.lastPathComponent
        return indexedCandidates.firstIndex(where: { cand in
            guard cand.bundleID == bid else { return false }
            guard let candPath = cand.standardizedPath, let candName = cand.lastPathComponent else { return true }
            guard candName == targetName else { return false }
            let isSystemAlias = candPath.hasPrefix("/System/") || targetNorm.hasPrefix("/System/")
            let isTranslocated = candPath.contains("/AppTranslocation/")
            return isSystemAlias || isTranslocated
        })
    }

    static func preferredIndex(
        targetBundleID: String?,
        targetURL: URL,
        candidates: [(bundleID: String?, bundleURL: URL?)]
    ) -> Int? {
        preferredIndex(
            targetBundleID: targetBundleID,
            targetURL: targetURL,
            indexedCandidates: indexCandidates(candidates)
        )
    }
}

enum ProcessLivenessEvaluator {
    enum KernelProbeResult: Equatable {
        case alive(isZombie: Bool, startTimeEpoch: TimeInterval?)
        case notFound
        case permissionDenied
    }

    /// Pure, deterministic liveness verdict combining NSRunningApplication flags, kernel process
    /// state (`SZOMB` zombie rejection), and PID reuse detection (`procStart > launchDate + 30s`).
    static func isLiveProcess(
        pid: pid_t,
        isTerminated: Bool,
        launchDateEpoch: TimeInterval?,
        kernelProbe: KernelProbeResult
    ) -> Bool {
        guard pid > 0, !isTerminated else { return false }
        switch kernelProbe {
        case .notFound:
            return false
        case .permissionDenied:
            // Inside App Sandbox where sysctl / kill(pid, 0) may return EPERM, trust non-terminated state.
            return true
        case .alive(let isZombie, let startTimeEpoch):
            if isZombie { return false }
            if let launch = launchDateEpoch, let start = startTimeEpoch, (start - launch) > 30.0 {
                return false
            }
            return true
        }
    }
}

final class DockModelReader {
    static let shared = DockModelReader()

    private var iconCache: [String: NSImage] = [:]
    private var lastPlistModDate: Date?
    private var lastTrashModDate: Date?
    private var cachedTrashNonEmpty: Bool?
    private var cachedPersistentApps: [DockPersistentAppEntry] = []
    private var cachedPersistentOthers: [DockPersistentOtherEntry] = []
    private var cachedTrashFullFromPlist: Bool = false
    private(set) var hasLoadedRealDockPlist: Bool = false

    static var realUserHomeDirectoryURL: URL {
        if let pw = getpwuid(getuid()), let dirPtr = pw.pointee.pw_dir {
            let path = String(cString: dirPtr)
            if !path.isEmpty {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    static var realUserPreferencesDirectoryURL: URL {
        realUserHomeDirectoryURL.appendingPathComponent("Library/Preferences", isDirectory: true)
    }

    private let dockPlistURL: URL = {
        DockModelReader.realUserPreferencesDirectoryURL
            .appendingPathComponent("com.apple.dock.plist")
    }()

    private init() {
        reloadPlistCache()
    }

    /// Standard macOS applications used as an immediate out-of-the-box fallback when running inside
    /// an App Sandbox container before the user has authorized `com.apple.dock.plist`.
    static func defaultFallbackPersistentApps() -> [(label: String, bundleID: String?, url: URL)] {
        let candidates: [(bundleID: String, paths: [String])] = [
            ("com.apple.Safari", [
                "/Applications/Safari.app",
                "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app"
            ]),
            ("com.apple.mail", ["/System/Applications/Mail.app"]),
            ("com.apple.MobileSMS", ["/System/Applications/Messages.app"]),
            ("com.apple.iCal", ["/System/Applications/Calendar.app"]),
            ("com.apple.Notes", ["/System/Applications/Notes.app"]),
            ("com.apple.Music", ["/System/Applications/Music.app"]),
            ("com.apple.systempreferences", ["/System/Applications/System Settings.app"])
        ]

        let fm = FileManager.default
        var results: [(label: String, bundleID: String?, url: URL)] = []
        for candidate in candidates {
            var resolvedURL: URL?
            for path in candidate.paths where fm.fileExists(atPath: path) {
                resolvedURL = URL(fileURLWithPath: path)
                break
            }
            if resolvedURL == nil {
                resolvedURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: candidate.bundleID)
            }
            guard let appURL = resolvedURL, fm.fileExists(atPath: appURL.path) else { continue }
            let rawName = fm.displayName(atPath: appURL.path)
            let label = rawName.hasSuffix(".app")
                ? String(rawName.dropLast(4))
                : appURL.deletingPathExtension().lastPathComponent
            results.append((label: label, bundleID: candidate.bundleID, url: appURL))
        }
        return results
    }

    private func loadDockPlistDataAndModDate() -> (data: Data, modDate: Date?)? {
        if let bookmarkData = DockSettings.shared.dockPlistBookmarkData {
            var isStale = false
            if let bookmarkedURL = try? URL(
                resolvingBookmarkData: bookmarkData,
                options: [.withSecurityScope, .withoutUI],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) {
                let didStart = bookmarkedURL.startAccessingSecurityScopedResource()
                defer {
                    if didStart {
                        bookmarkedURL.stopAccessingSecurityScopedResource()
                    }
                }
                let targetURL: URL
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: bookmarkedURL.path, isDirectory: &isDir), isDir.boolValue {
                    targetURL = bookmarkedURL.appendingPathComponent("com.apple.dock.plist")
                } else {
                    targetURL = bookmarkedURL
                }
                if let data = try? Data(contentsOf: targetURL) {
                    let attrs = try? FileManager.default.attributesOfItem(atPath: targetURL.path)
                    let modDate = attrs?[.modificationDate] as? Date
                    if isStale,
                       let refreshed = try? bookmarkedURL.bookmarkData(
                           options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                           includingResourceValuesForKeys: nil,
                           relativeTo: nil
                       ) {
                        DockSettings.shared.saveRefreshedBookmarkSilently(refreshed)
                    }
                    return (data: data, modDate: modDate)
                }
            }
        }

        if let data = try? Data(contentsOf: dockPlistURL) {
            let attrs = try? FileManager.default.attributesOfItem(atPath: dockPlistURL.path)
            let modDate = attrs?[.modificationDate] as? Date
            return (data: data, modDate: modDate)
        }
        return nil
    }

    @discardableResult
    func promptToAuthorizeNativeDockPlist() -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = L10n.authorizeNativeDockSync
        panel.message = L10n.authorizeDockSyncPanelMessage
        panel.prompt = L10n.authorizeDockSyncPanelPrompt
        panel.directoryURL = Self.realUserPreferencesDirectoryURL
        panel.showsHiddenFiles = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let selectedURL = panel.url else {
            return false
        }
        if let bookmark = try? selectedURL.bookmarkData(
            options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            DockSettings.shared.dockPlistBookmarkData = bookmark
        }
        reloadPlistCache(clearIcons: true)
        return hasLoadedRealDockPlist
    }

    /// Parses a `file-data` dictionary from `com.apple.dock.plist`, supporting both `_CFURLStringType = 15`
    /// (`file:///...` URLs) and `_CFURLStringType = 0` (POSIX paths written by `defaults write` scripts).
    static func parseDockFileURL(from fileData: [String: Any]?) -> URL? {
        guard let raw = fileData?["_CFURLString"] as? String, !raw.isEmpty else { return nil }
        let urlType = fileData?["_CFURLStringType"] as? Int ?? (raw.hasPrefix("/") ? 0 : 15)
        if urlType == 0 || raw.hasPrefix("/") {
            return URL(fileURLWithPath: raw)
        }
        guard let u = URL(string: raw), u.isFileURL else { return nil }
        return u
    }

    private static func resolveBookmarkAliasURL(from fileData: [String: Any]?) -> URL? {
        guard let aliasData = fileData?["_CFURLAliasData"] as? Data else { return nil }
        var isStale = false
        guard let resolved = try? URL(
            resolvingBookmarkData: aliasData,
            options: [.withoutUI, .withoutMounting],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ), resolved.isFileURL, FileManager.default.fileExists(atPath: resolved.path) else {
            return nil
        }
        return resolved
    }

    @discardableResult
    func checkPlistChangedAndReloadIfNeeded() -> Bool {
        if let attrs = try? FileManager.default.attributesOfItem(atPath: dockPlistURL.path),
           let modDate = attrs[.modificationDate] as? Date {
            if lastPlistModDate != modDate {
                reloadPlistCache()
                return true
            }
            return false
        }
        guard let loaded = loadDockPlistDataAndModDate(),
              let modDate = loaded.modDate else {
            return false
        }
        if lastPlistModDate != modDate {
            reloadPlistCache()
            return true
        }
        return false
    }

    static func spacerIsSmall(forTileType tileType: String) -> Bool? {
        guard tileType.contains("spacer") else { return nil }
        return tileType.contains("small")
    }

    static func parsePersistentApps(from rawApps: [[String: Any]]) -> [DockPersistentAppEntry] {
        var appsResult: [DockPersistentAppEntry] = []
        for entry in rawApps {
            let tileType = entry["tile-type"] as? String ?? "file-tile"
            if let isSmall = spacerIsSmall(forTileType: tileType) {
                appsResult.append(.spacer(isSmall: isSmall))
                continue
            }
            guard let tileData = entry["tile-data"] as? [String: Any] else { continue }

            let bundleID = tileData["bundle-identifier"] as? String
            let rawLabel = tileData["file-label"] as? String
            let fileData = tileData["file-data"] as? [String: Any]

            var resolvedURL: URL?
            if let candidate = Self.parseDockFileURL(from: fileData),
               FileManager.default.fileExists(atPath: candidate.path) {
                resolvedURL = candidate
            } else if let aliasCandidate = Self.resolveBookmarkAliasURL(from: fileData) {
                resolvedURL = aliasCandidate
            } else if let bundleID = bundleID,
                      let candidate = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                resolvedURL = candidate
            }

            guard let finalURL = resolvedURL else { continue }
            let label = rawLabel ?? finalURL.deletingPathExtension().lastPathComponent
            appsResult.append(.application(label: label, bundleID: bundleID, url: finalURL))
        }
        return appsResult
    }

    static func parsePersistentOthers(from rawOthers: [[String: Any]]) -> [DockPersistentOtherEntry] {
        var othersResult: [DockPersistentOtherEntry] = []
        for entry in rawOthers {
            let tileType = entry["tile-type"] as? String ?? "file-tile"
            if let isSmall = spacerIsSmall(forTileType: tileType) {
                othersResult.append(.spacer(isSmall: isSmall))
                continue
            }
            guard let tileData = entry["tile-data"] as? [String: Any] else { continue }
            let fileData = tileData["file-data"] as? [String: Any]

            let resolvedOtherURL: URL?
            if let candidate = Self.parseDockFileURL(from: fileData),
               FileManager.default.fileExists(atPath: candidate.path) {
                resolvedOtherURL = candidate
            } else {
                resolvedOtherURL = Self.resolveBookmarkAliasURL(from: fileData)
            }

            guard let fileURL = resolvedOtherURL else { continue }
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDir)
            // Treat macOS bundles (.app, .rtfd, .pages, etc.) as files rather than expandable folders
            let isPackage = (try? fileURL.resourceValues(forKeys: [.isPackageKey]).isPackage) ?? false
            let isExpandableDirectory = isDir.boolValue && !isPackage
            let stackCfg = isExpandableDirectory
                ? DockFolderStackConfig.parse(from: tileData, folderURL: fileURL)
                : nil
            let label = (tileData["file-label"] as? String) ?? fileURL.lastPathComponent
            othersResult.append(.item(label: label, url: fileURL, isDirectory: isExpandableDirectory, stackConfig: stackCfg))
        }
        return othersResult
    }

    func reloadPlistCache(clearIcons: Bool = false) {
        if clearIcons {
            iconCache.removeAll()
        }
        guard let loaded = loadDockPlistDataAndModDate(),
              let plist = try? PropertyListSerialization.propertyList(from: loaded.data, options: [], format: nil) as? [String: Any] else {
            hasLoadedRealDockPlist = false
            if cachedPersistentApps.isEmpty {
                cachedPersistentApps = Self.defaultFallbackPersistentApps().map {
                    .application(label: $0.label, bundleID: $0.bundleID, url: $0.url)
                }
            }
            return
        }
        hasLoadedRealDockPlist = true
        if let modDate = loaded.modDate {
            lastPlistModDate = modDate
        }

        cachedTrashFullFromPlist = (plist["trash-full"] as? Bool) ?? false

        let appsResult = (plist["persistent-apps"] as? [[String: Any]]).map(Self.parsePersistentApps) ?? []
        cachedPersistentApps = appsResult

        let othersResult = (plist["persistent-others"] as? [[String: Any]]).map(Self.parsePersistentOthers) ?? []
        cachedPersistentOthers = othersResult

        if !clearIcons {
            var keepKeys: Set<String> = [
                "/System/Library/CoreServices/Finder.app",
                "__trash_full__",
                "__trash_empty__"
            ]
            for case .application(_, _, let url) in appsResult { keepKeys.insert(url.path) }
            for case .item(_, let url, _, _) in othersResult { keepKeys.insert(url.path) }
            iconCache = iconCache.filter { keepKeys.contains($0.key) }
        }
    }

    static func probeKernelProcess(_ pid: pid_t) -> ProcessLivenessEvaluator.KernelProbeResult {
        guard pid > 0 else { return .notFound }
        if !DockSettings.effectiveIsSandboxed && !DockSettings.effectiveIsAppStoreBuild {
            var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
            var info = kinfo_proc()
            var size = MemoryLayout<kinfo_proc>.stride
            let rc = Darwin.sysctl(&mib, u_int(mib.count), &info, &size, nil, 0)
            if rc == 0 && size >= MemoryLayout<kinfo_proc>.size {
                let isZombie = (info.kp_proc.p_stat == Int8(SZOMB))
                let startSec = TimeInterval(info.kp_proc.p_starttime.tv_sec)
                    + TimeInterval(info.kp_proc.p_starttime.tv_usec) / 1_000_000.0
                return .alive(isZombie: isZombie, startTimeEpoch: startSec > 0 ? startSec : nil)
            }
        }
        // Fallback (also safe inside App Sandbox): kill(pid, 0) distinguishes live/EPERM vs ESRCH.
        if Darwin.kill(pid, 0) == 0 {
            return .alive(isZombie: false, startTimeEpoch: nil)
        }
        if errno == EPERM {
            return .permissionDenied
        }
        return .notFound
    }

    /// Verifies that an `NSRunningApplication` still corresponds to an active, non-zombie kernel
    /// process. Prevents stale LaunchServices entries from raw/Wine executables (`wine64-preloader`,
    /// `SIGKILL`, or `TransformProcessType`) from lingering on secondary Docks after exit.
    static func isLiveRunningApplication(_ app: NSRunningApplication) -> Bool {
        let pid = app.processIdentifier
        guard pid > 0, !app.isTerminated else { return false }
        if let fresh = NSRunningApplication(processIdentifier: pid), fresh.isTerminated {
            return false
        }
        let probe = probeKernelProcess(pid)
        return ProcessLivenessEvaluator.isLiveProcess(
            pid: pid,
            isTerminated: app.isTerminated,
            launchDateEpoch: app.launchDate?.timeIntervalSince1970,
            kernelProbe: probe
        )
    }

    /// Lightweight signature of currently live `.regular` applications for periodic reconciliation
    /// in `alwaysVisible` mode when non-Cocoa processes (e.g. Wine) exit or change activation policy
    /// without delivering `NSWorkspace.didTerminateApplicationNotification`.
    func liveRegularAppsSignature() -> String {
        let workspace = NSWorkspace.shared
        let frontPID = workspace.frontmostApplication?.processIdentifier ?? 0
        let entries = workspace.runningApplications
            .compactMap { app -> (pid: pid_t, entry: String)? in
                guard Self.isLiveRunningApplication(app) else { return nil }
                let freshPolicy = NSRunningApplication(processIdentifier: app.processIdentifier)?.activationPolicy
                    ?? app.activationPolicy
                guard freshPolicy == .regular else { return nil }
                let pid = app.processIdentifier
                let path = app.bundleURL?.path ?? ""
                return (pid, "\(pid):\(app.isHidden ? 1 : 0):\(path)")
            }
            .sorted { $0.pid < $1.pid }
            .map(\.entry)
            .joined(separator: "|")
        return "\(frontPID)#\(entries)"
    }

    /// Resolves the exact running process associated with `item`, honoring its captured `runningAppPID`
    /// and `runningAppLaunchDate` first so two concurrent instances of the same `.app` bundle stay distinct
    /// (and running tiles skip redundant filesystem symlink walks on the main thread).
    static func resolveRunningApplication(for item: DockItem) -> NSRunningApplication? {
        switch item.kind {
        case .finder:
            if let pid = item.runningAppPID,
               let byPID = NSRunningApplication(processIdentifier: pid),
               isLiveRunningApplication(byPID),
               byPID.bundleIdentifier == "com.apple.finder",
               byPID.launchDate == item.runningAppLaunchDate {
                return byPID
            }
            return NSWorkspace.shared.runningApplications
                .first(where: { $0.bundleIdentifier == "com.apple.finder" && isLiveRunningApplication($0) })

        case .application(let bundleID, let url):
            if let pid = item.runningAppPID {
                if let byPID = NSRunningApplication(processIdentifier: pid),
                   isLiveRunningApplication(byPID),
                   byPID.bundleIdentifier == bundleID,
                   byPID.launchDate == item.runningAppLaunchDate {
                    return byPID
                }
                // For explicit unpinned per-instance tiles (`running-<pid>-...`), never cross-bind to
                // a different running instance if this specific process has already terminated.
                if item.id.hasPrefix("running-") {
                    return nil
                }
            }
            return findRunningApplication(bundleID: bundleID, url: url)

        case .directoryOrFile, .trash, .separator, .spacer:
            return nil
        }
    }

    enum InstanceResolution: Equatable, Sendable {
        case unavailable
        case unique
        case ambiguous
    }

    struct IdentitySnapshot: Equatable, Sendable {
        let pid: pid_t
        let bundleID: String?
        let normalizedPath: String?
        let launchDate: Date?
        let isLive: Bool
    }

    /// Pure, unit-testable tri-state classifier distinguishing whether a previously selected running app
    /// instance is still alive and uniquely addressable by LaunchServices (`.unique`), collides with another
    /// live process at the exact same bundle path (`.ambiguous`), or disappeared / had its PID recycled (`.unavailable`).
    static func classifyInstanceResolution(
        targetPID: pid_t,
        targetBundleID: String?,
        targetNormalizedPath: String?,
        targetLaunchDate: Date?,
        candidates: [IdentitySnapshot]
    ) -> InstanceResolution {
        guard targetPID > 0 else { return .unavailable }
        guard let matchedTarget = candidates.first(where: { cand in
            cand.isLive
                && cand.pid == targetPID
                && cand.bundleID == targetBundleID
                && cand.launchDate == targetLaunchDate
        }) else {
            return .unavailable
        }
        let effectivePath = matchedTarget.normalizedPath ?? targetNormalizedPath
        if let path = effectivePath, !path.isEmpty {
            let samePathCount = candidates.filter { $0.isLive && $0.normalizedPath == path }.count
            return (samePathCount > 1) ? .ambiguous : .unique
        }
        if let bid = targetBundleID, !bid.isEmpty {
            let sameBidWithoutPath = candidates.filter { $0.isLive && $0.bundleID == bid && $0.normalizedPath == nil }.count
            return (sameBidWithoutPath > 1) ? .ambiguous : .unique
        }
        return .unique
    }

    /// Resolves tri-state live instance state without performing redundant symlink traversals on unrelated apps
    /// (only resolves symlinks for candidates matching `app`'s bundle ID or bundle filename).
    static func resolveInstanceState(
        for app: NSRunningApplication,
        expectedLaunchDate: Date?,
        among apps: [NSRunningApplication] = NSWorkspace.shared.runningApplications
    ) -> InstanceResolution {
        let targetPID = app.processIdentifier
        guard targetPID > 0, !app.isTerminated, app.launchDate == expectedLaunchDate else {
            return .unavailable
        }
        let targetBid = app.bundleIdentifier
        let targetURL = app.bundleURL
        let targetName = targetURL?.lastPathComponent
        let targetNormPath = targetURL.map { AppInstanceMatcher.normalizedPath($0) }

        let relevant = apps.filter { cand in
            if cand.processIdentifier == targetPID { return true }
            if let bid = targetBid, !bid.isEmpty, cand.bundleIdentifier == bid { return true }
            if let name = targetName, cand.bundleURL?.lastPathComponent == name { return true }
            return false
        }

        let snapshots: [IdentitySnapshot] = relevant.map { cand in
            let live = isLiveRunningApplication(cand)
            let normPath = live ? cand.bundleURL.map { AppInstanceMatcher.normalizedPath($0) } : nil
            return IdentitySnapshot(
                pid: cand.processIdentifier,
                bundleID: cand.bundleIdentifier,
                normalizedPath: normPath,
                launchDate: cand.launchDate,
                isLive: live
            )
        }
        return classifyInstanceResolution(
            targetPID: targetPID,
            targetBundleID: targetBid,
            targetNormalizedPath: targetNormPath,
            targetLaunchDate: expectedLaunchDate,
            candidates: snapshots
        )
    }

    static func findRunningApplication(
        bundleID: String?,
        url: URL,
        among apps: [NSRunningApplication] = NSWorkspace.shared.runningApplications
    ) -> NSRunningApplication? {
        let live = apps.filter { isLiveRunningApplication($0) }
        let pairs = live.map { (bundleID: $0.bundleIdentifier, bundleURL: $0.bundleURL) }
        guard let idx = AppInstanceMatcher.preferredIndex(
            targetBundleID: bundleID,
            targetURL: url,
            candidates: pairs
        ) else {
            return nil
        }
        return live[idx]
    }

    func buildItems(includeUnpinnedRunning: Bool, badgeSnapshot: DockBadgeSnapshot = .empty) -> [DockItem] {
        let workspace = NSWorkspace.shared
        let runningApps = workspace.runningApplications.filter { Self.isLiveRunningApplication($0) }
        let indexedRunning = AppInstanceMatcher.indexCandidates(
            runningApps.map { (bundleID: $0.bundleIdentifier, bundleURL: $0.bundleURL) }
        )
        let frontmostPID = workspace.frontmostApplication?.processIdentifier
        let frontmostBundleID = workspace.frontmostApplication?.bundleIdentifier

        var items: [DockItem] = []
        var claimedPIDs = Set<pid_t>()

        // 1. Finder (siempre primero en macOS)
        let finderBundleID = "com.apple.finder"
        let finderURL = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        let finderApp = runningApps.first(where: { $0.bundleIdentifier == finderBundleID })
        if let finderApp {
            claimedPIDs.insert(finderApp.processIdentifier)
        }
        items.append(DockItem(
            id: "finder",
            label: L10n.finderLabel,
            kind: .finder,
            icon: iconForFile(finderURL.path),
            isRunning: true,
            isFrontmost: frontmostBundleID == finderBundleID,
            badgeLabel: DockBadgeMatcher.badgeLabel(for: .finder, label: L10n.finderLabel, in: badgeSnapshot),
            runningAppPID: finderApp?.processIdentifier,
            runningAppLaunchDate: finderApp?.launchDate
        ))

        // 2. Apps ancladas en com.apple.dock (persistent-apps)
        for (idx, entry) in cachedPersistentApps.enumerated() {
            switch entry {
            case .spacer(let isSmall):
                items.append(DockItem(
                    id: "spacer-app-\(idx)-\(isSmall ? "small" : "regular")",
                    label: "",
                    kind: .spacer(isSmall: isSmall),
                    icon: NSImage(),
                    isRunning: false,
                    isFrontmost: false
                ))

            case .application(let label, let bundleID, let url):
                if bundleID == finderBundleID { continue }

                let matchedIdx = AppInstanceMatcher.preferredIndex(
                    targetBundleID: bundleID,
                    targetURL: url,
                    indexedCandidates: indexedRunning
                )
                let matchedApp = matchedIdx.map { runningApps[$0] }
                if let matched = matchedApp {
                    claimedPIDs.insert(matched.processIdentifier)
                }
                let running = (matchedApp != nil)
                let front = (matchedApp != nil && matchedApp?.processIdentifier == frontmostPID)
                let appKind: DockItemKind = .application(bundleID: bundleID, url: url)

                items.append(DockItem(
                    id: "pinned-\(bundleID ?? url.path)-\(idx)",
                    label: label,
                    kind: appKind,
                    icon: iconForFile(url.path),
                    isRunning: running,
                    isFrontmost: front,
                    badgeLabel: DockBadgeMatcher.badgeLabel(for: appKind, label: label, in: badgeSnapshot),
                    runningAppPID: matchedApp?.processIdentifier,
                    runningAppLaunchDate: matchedApp?.launchDate
                ))
            }
        }

        // 3. Apps regulares abiertas que no están ancladas (incluye copias adicionales en otra ruta)
        if includeUnpinnedRunning {
            let ownBundleID = Bundle.main.bundleIdentifier ?? DockSettings.bundleIdentifier
            var extraItems: [DockItem] = []
            for app in runningApps {
                let effectivePolicy = NSRunningApplication(processIdentifier: app.processIdentifier)?.activationPolicy
                    ?? app.activationPolicy
                guard effectivePolicy == .regular else { continue }
                if claimedPIDs.contains(app.processIdentifier) { continue }
                let bid = app.bundleIdentifier
                if bid == ownBundleID || bid == "com.apple.dock" || bid == finderBundleID { continue }
                guard let appURL = app.bundleURL else { continue }

                claimedPIDs.insert(app.processIdentifier)

                let name = app.localizedName ?? appURL.deletingPathExtension().lastPathComponent
                let front = (app.processIdentifier == frontmostPID)
                let icon = app.icon ?? iconForFile(appURL.path)
                let appKind: DockItemKind = .application(bundleID: bid, url: appURL)

                extraItems.append(DockItem(
                    id: "running-\(app.processIdentifier)-\(appURL.path)",
                    label: name,
                    kind: appKind,
                    icon: icon,
                    isRunning: true,
                    isFrontmost: front,
                    badgeLabel: DockBadgeMatcher.badgeLabel(for: appKind, label: name, in: badgeSnapshot),
                    runningAppPID: app.processIdentifier,
                    runningAppLaunchDate: app.launchDate
                ))
            }

            if !extraItems.isEmpty {
                items.append(DockItem(
                    id: "sep-running",
                    label: "",
                    kind: .separator,
                    icon: NSImage(),
                    isRunning: false,
                    isFrontmost: false
                ))
                items.append(contentsOf: extraItems)
            }
        }

        // 4. Separador final + Carpetas/Archivos (persistent-others) + Papelera
        items.append(DockItem(
            id: "sep-others",
            label: "",
            kind: .separator,
            icon: NSImage(),
            isRunning: false,
            isFrontmost: false
        ))

        for (idx, other) in cachedPersistentOthers.enumerated() {
            switch other {
            case .spacer(let isSmall):
                items.append(DockItem(
                    id: "spacer-other-\(idx)-\(isSmall ? "small" : "regular")",
                    label: "",
                    kind: .spacer(isSmall: isSmall),
                    icon: NSImage(),
                    isRunning: false,
                    isFrontmost: false
                ))

            case .item(let label, let url, let isDirectory, let stackConfig):
                items.append(DockItem(
                    id: "other-\(url.path)-\(idx)",
                    label: label,
                    kind: .directoryOrFile(url: url, isDirectory: isDirectory, stackConfig: stackConfig),
                    icon: iconForFile(url.path),
                    isRunning: false,
                    isFrontmost: false
                ))
            }
        }

        let isTrashFull = isUserTrashNonEmpty() ?? cachedTrashFullFromPlist
        items.append(DockItem(
            id: "trash",
            label: L10n.trashLabel,
            kind: .trash(isFull: isTrashFull),
            icon: trashIcon(isFull: isTrashFull),
            isRunning: false,
            isFrontmost: false
        ))

        return items
    }

    private func iconForFile(_ path: String) -> NSImage {
        if let cached = iconCache[path] {
            return cached
        }
        let img = NSWorkspace.shared.icon(forFile: path)
        img.size = NSSize(width: 64, height: 64)
        iconCache[path] = img
        return img
    }

    private func isUserTrashNonEmpty() -> Bool? {
        guard let trashURL = FileManager.default.urls(for: .trashDirectory, in: .userDomainMask).first else {
            return nil
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: trashURL.path),
           let modDate = attrs[.modificationDate] as? Date {
            if lastTrashModDate == modDate, let cached = cachedTrashNonEmpty {
                return cached
            }
            lastTrashModDate = modDate
        }
        guard let contents = try? FileManager.default.contentsOfDirectory(atPath: trashURL.path) else {
            return nil
        }
        let nonEmpty = contents.contains { $0 != ".DS_Store" }
        cachedTrashNonEmpty = nonEmpty
        return nonEmpty
    }

    private func trashIcon(isFull: Bool) -> NSImage {
        let key = isFull ? "__trash_full__" : "__trash_empty__"
        if let cached = iconCache[key] {
            return cached
        }
        let dockRes = "/System/Library/CoreServices/Dock.app/Contents/Resources/"
        let candidates = isFull
            ? [dockRes + "trashfull@2x.png", dockRes + "trashfull.png", "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/FullTrashIcon.icns"]
            : [dockRes + "trashempty@2x.png", dockRes + "trashempty.png", "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/TrashIcon.icns"]

        for p in candidates {
            if let img = NSImage(contentsOfFile: p) {
                iconCache[key] = img
                return img
            }
        }
        return NSWorkspace.shared.icon(forFile: "/System/Library/CoreServices/Finder.app")
    }
}
