import Cocoa
import ServiceManagement

private var passedTests = 0
private var failedTests = 0

private func expect(_ condition: @autoclosure () -> Bool, _ message: String, file: String = #file, line: Int = #line) {
    if condition() {
        passedTests += 1
    } else {
        failedTests += 1
        fputs("FAIL [\(URL(fileURLWithPath: file).lastPathComponent):\(line)] \(message)\n", stderr)
    }
}

private func makeMockItems(tileCount: Int, separatorCount: Int) -> [DockItem] {
    var items: [DockItem] = []
    let dummyIcon = NSImage(size: NSSize(width: 32, height: 32))
    let firstHalf = tileCount / 2
    for i in 0..<firstHalf {
        items.append(DockItem(
            id: "tile-\(i)",
            label: "App \(i)",
            kind: .application(bundleID: "com.example.app\(i)", url: URL(fileURLWithPath: "/Applications/App\(i).app")),
            icon: dummyIcon,
            isRunning: i % 2 == 0,
            isFrontmost: i == 0
        ))
    }
    for s in 0..<separatorCount {
        items.append(DockItem(
            id: "sep-\(s)",
            label: "",
            kind: .separator,
            icon: dummyIcon,
            isRunning: false,
            isFrontmost: false
        ))
    }
    for i in firstHalf..<tileCount {
        items.append(DockItem(
            id: "tile-\(i)",
            label: "App \(i)",
            kind: .application(bundleID: "com.example.app\(i)", url: URL(fileURLWithPath: "/Applications/App\(i).app")),
            icon: dummyIcon,
            isRunning: false,
            isFrontmost: false
        ))
    }
    return items
}

// 1. Regression test: 34 pt spacing threshold overflow (e.g. 1440 pt display, 30 tiles + 2 separators, preferred 44 pt)
func testIconSizingNeverOverflowsDisplay() {
    let reproItems = makeMockItems(tileCount: 30, separatorCount: 2)
    let screenWidth: CGFloat = 1440
    let maxBarWidth = screenWidth * 0.97 // 1396.8 pt
    let chosen = DockLayoutMath.computeEffectiveIconSize(items: reproItems, preferred: 44, maxWidth: maxBarWidth)
    let rendered = DockLayoutMath.barSize(for: reproItems, iconSize: chosen)

    expect(rendered.width <= maxBarWidth,
           "30 tiles + 2 separators on 1440pt screen must fit within \(maxBarWidth)pt (got iconSize=\(chosen), width=\(rendered.width))")
    expect(chosen >= 34 && chosen < 44,
           "Chosen size for 30 tiles on 1440pt should step down cleanly inside >=34 tier (got \(chosen))")

    // Sweep across narrow/wide displays, icon counts, separator counts, and preferred sizes
    for width in [CGFloat(1024), 1280, 1440, 1512, 1728, 1920, 2560, 3840] {
        let limit = width * 0.97
        for tiles in [1, 5, 14, 24, 30, 42] {
            for seps in [0, 1, 2] {
                let list = makeMockItems(tileCount: tiles, separatorCount: seps)
                for pref in [CGFloat(28), 36, 44, 52] {
                    let eff = DockLayoutMath.computeEffectiveIconSize(items: list, preferred: pref, maxWidth: limit)
                    let sz = DockLayoutMath.barSize(for: list, iconSize: eff)
                    if eff > 14 {
                        expect(sz.width <= limit,
                               "Overflow on screenWidth=\(width) tiles=\(tiles) seps=\(seps) pref=\(pref) -> eff=\(eff), barW=\(sz.width) > \(limit)")
                    }
                    expect(eff <= pref, "Effective size \(eff) must never exceed preferred \(pref)")
                }
            }
        }
    }
}

// 2. Regression test: Stationary pointer inside triggerZone must ALWAYS be inside keepAliveZone (no reveal/hide pumping)
func testTriggerZoneStrictlyInsideKeepAliveZone() {
    let screenFrames: [NSRect] = [
        NSRect(x: 0, y: 0, width: 2560, height: 1440),
        NSRect(x: -1920, y: 1440, width: 1920, height: 1080), // Stacked upper display with negative X
        NSRect(x: 513, y: 1080, width: 1512, height: 982),    // Odd X origin Retina scaled
        NSRect(x: 0, y: 0, width: 1080, height: 1920),        // Portrait monitor
        NSRect(x: 2560, y: -420, width: 3840, height: 2160)
    ]

    for frame in screenFrames {
        for barWidth in [CGFloat(120), 340, 680, 1200, frame.width * 0.95] {
            let barSz = NSSize(width: barWidth, height: 52)
            for hasBelow in [false, true] {
                for margin in [CGFloat(0), 6, 12] {
                    let trigger = DockLayoutMath.triggerZone(screenFrame: frame, barSize: barSz, hasScreenBelow: hasBelow)
                    let keepAlive = DockLayoutMath.keepAliveZone(screenFrame: frame, barSize: barSz, bottomMargin: margin)

                    expect(keepAlive.contains(trigger),
                           "keepAlive \(keepAlive) must strictly contain trigger \(trigger) on frame \(frame)")

                    let leftEdgePt = NSPoint(x: trigger.minX + 0.1, y: trigger.minY + trigger.height - 0.1)
                    let rightEdgePt = NSPoint(x: trigger.maxX - 0.1, y: trigger.minY + 0.5)
                    expect(keepAlive.contains(leftEdgePt), "Left wing of trigger must stay inside keepAlive")
                    expect(keepAlive.contains(rightEdgePt), "Right wing of trigger must stay inside keepAlive")
                }
            }
        }
    }
}

// 3. Regression test: Multiple versions of the same app, Cryptex Safari, and Gatekeeper AppTranslocation (B5)
func testAppInstanceMatcherURLPriority() {
    let xcodeStable = URL(fileURLWithPath: "/Applications/Xcode.app")
    let xcodeBeta = URL(fileURLWithPath: "/Applications/Xcode-beta.app")

    // Case A: Both Xcode and Xcode-beta running -> each matches its exact path
    let bothRunning: [(bundleID: String?, bundleURL: URL?)] = [
        ("com.apple.dt.Xcode", xcodeBeta),
        ("com.apple.dt.Xcode", xcodeStable)
    ]
    expect(AppInstanceMatcher.preferredIndex(targetBundleID: "com.apple.dt.Xcode", targetURL: xcodeStable, candidates: bothRunning) == 1,
           "Pinned /Applications/Xcode.app must match index 1, not Xcode-beta at index 0")
    expect(AppInstanceMatcher.preferredIndex(targetBundleID: "com.apple.dt.Xcode", targetURL: xcodeBeta, candidates: bothRunning) == 0,
           "Xcode-beta must match index 0")

    // Case B: Only Xcode-beta is running while /Applications/Xcode.app is pinned -> must NOT hijack Xcode-beta
    let onlyBetaRunning: [(bundleID: String?, bundleURL: URL?)] = [
        ("com.apple.dt.Xcode", xcodeBeta)
    ]
    expect(AppInstanceMatcher.preferredIndex(targetBundleID: "com.apple.dt.Xcode", targetURL: xcodeStable, candidates: onlyBetaRunning) == nil,
           "Pinned /Applications/Xcode.app must not falsely claim running /Applications/Xcode-beta.app")

    // Case C: Safari pinned at /Applications/Safari.app while running from macOS Cryptex /System/Volumes/Preboot/...
    let safariPinned = URL(fileURLWithPath: "/Applications/Safari.app")
    let safariCryptex = URL(fileURLWithPath: "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app")
    let safariCandidates: [(bundleID: String?, bundleURL: URL?)] = [
        ("com.apple.Safari", safariCryptex)
    ]
    expect(AppInstanceMatcher.preferredIndex(targetBundleID: "com.apple.Safari", targetURL: safariPinned, candidates: safariCandidates) == 0,
           "Safari pinned at /Applications/Safari.app must still match Cryptex-mounted Safari.app")

    // Case D: App pinned from ~/Downloads running under Gatekeeper AppTranslocation
    let pinnedDownloaded = URL(fileURLWithPath: "/Users/alice/Downloads/MyTool.app")
    let translocated = URL(fileURLWithPath: "/private/var/folders/zz/abc123/T/AppTranslocation/9F1E-44AA/d/MyTool.app")
    let translocatedCandidates: [(bundleID: String?, bundleURL: URL?)] = [
        ("com.example.mytool", translocated)
    ]
    expect(AppInstanceMatcher.preferredIndex(targetBundleID: "com.example.mytool", targetURL: pinnedDownloaded, candidates: translocatedCandidates) == 0,
           "Translocated app with matching bundleID and bundle name must match its pinned tile")
}

// 4. Regression test (M1): Dock file-data URL parsing for _CFURLStringType = 0 (POSIX) and 15 (file://)
func testDockFileDataURLParsing() {
    let type0Simple: [String: Any] = [
        "_CFURLString": "/Applications/Safari.app",
        "_CFURLStringType": 0
    ]
    let u0 = DockModelReader.parseDockFileURL(from: type0Simple)
    expect(u0?.isFileURL == true && u0?.path == "/Applications/Safari.app",
           "Type 0 POSIX path must produce a valid file:// URL (got \(String(describing: u0)))")

    let type0WithSpaces: [String: Any] = [
        "_CFURLString": "/Applications/Visual Studio Code.app",
        "_CFURLStringType": 0
    ]
    let uSpaces = DockModelReader.parseDockFileURL(from: type0WithSpaces)
    expect(uSpaces?.isFileURL == true && uSpaces?.path == "/Applications/Visual Studio Code.app",
           "Type 0 POSIX path with spaces must produce a valid file:// URL (got \(String(describing: uSpaces)))")

    let type15URL: [String: Any] = [
        "_CFURLString": "file:///Applications/Visual%20Studio%20Code.app/",
        "_CFURLStringType": 15
    ]
    let u15 = DockModelReader.parseDockFileURL(from: type15URL)
    expect(u15?.isFileURL == true && u15?.path == "/Applications/Visual Studio Code.app",
           "Type 15 file:// URL must decode percent-encoding cleanly")

    let webTile: [String: Any] = [
        "_CFURLString": "https://multiscreendock.fgomsan.here.now/",
        "_CFURLStringType": 15
    ]
    expect(DockModelReader.parseDockFileURL(from: webTile) == nil,
           "Non-file URLs must not masquerade as local file tiles")
}

// 5. Regression test (M2): Identical monitors sharing EDID UUID must disambiguate runtime keys by CGDirectDisplayID
func testIdenticalMonitorsRuntimeKeyDisambiguation() {
    let sharedUUID = "uuid:00000000-0000-0000-0000-000000000000"
    let keyA = DockSettings.composeRuntimeScreenKey(persistentKey: sharedUUID, displayID: 3)
    let keyB = DockSettings.composeRuntimeScreenKey(persistentKey: sharedUUID, displayID: 7)
    expect(keyA != keyB, "Two identical displays with the same EDID UUID must receive distinct runtime keys (\(keyA) vs \(keyB))")
    expect(keyA == "\(sharedUUID)#3" && keyB == "\(sharedUUID)#7", "Runtime key format must suffix #displayID")
}

// 6. Regression test (M4): Structural signature ignores running/frontmost dot state and Trash empty/full state
func testStructuralSignatureInPlaceStateChanges() {
    let dummy = NSImage(size: NSSize(width: 32, height: 32))
    let base: [DockItem] = [
        DockItem(id: "finder", label: "Finder", kind: .finder, icon: dummy, isRunning: true, isFrontmost: true),
        DockItem(id: "pinned-safari-0", label: "Safari", kind: .application(bundleID: "com.apple.Safari", url: URL(fileURLWithPath: "/Applications/Safari.app")), icon: dummy, isRunning: true, isFrontmost: false),
        DockItem(id: "sep-others", label: "", kind: .separator, icon: dummy, isRunning: false, isFrontmost: false),
        DockItem(id: "trash", label: "Trash", kind: .trash(isFull: false), icon: dummy, isRunning: false, isFrontmost: false)
    ]
    let activatedSafariAndFilledTrash: [DockItem] = [
        DockItem(id: "finder", label: "Finder", kind: .finder, icon: dummy, isRunning: true, isFrontmost: false),
        DockItem(id: "pinned-safari-0", label: "Safari", kind: .application(bundleID: "com.apple.Safari", url: URL(fileURLWithPath: "/Applications/Safari.app")), icon: dummy, isRunning: true, isFrontmost: true),
        DockItem(id: "sep-others", label: "", kind: .separator, icon: dummy, isRunning: false, isFrontmost: false),
        DockItem(id: "trash", label: "Trash", kind: .trash(isFull: true), icon: dummy, isRunning: false, isFrontmost: false)
    ]
    expect(DockLayoutMath.structuralSignature(for: base) == DockLayoutMath.structuralSignature(for: activatedSafariAndFilledTrash),
           "Focus switch and Trash icon swap must NOT trigger full DockTileView teardown")

    var addedApp = activatedSafariAndFilledTrash
    addedApp.insert(
        DockItem(id: "running-999", label: "Terminal", kind: .application(bundleID: "com.apple.Terminal", url: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")), icon: dummy, isRunning: true, isFrontmost: false),
        at: 2
    )
    expect(DockLayoutMath.structuralSignature(for: base) != DockLayoutMath.structuralSignature(for: addedApp),
           "Adding a new tile MUST change structuralSignature to trigger layout rebuild")
}

// 7. Regression test (B12): Stacked display detection works with negative minY when upper monitor is primary (0,0)
func testStackedDisplayGeometryDetection() {
    let upperPrimary = NSRect(x: 0, y: 0, width: 2560, height: 1440)
    let lowerNegative = NSRect(x: 0, y: -1440, width: 2560, height: 1440)
    let sideOffset = NSRect(x: 2560, y: 700, width: 1920, height: 1080)
    let all = [upperPrimary, lowerNegative, sideOffset]

    expect(DockLayoutMath.hasMonitorDirectlyBelow(targetFrame: upperPrimary, among: all),
           "Upper primary monitor at (0,0) must detect lower monitor at y=-1440")
    expect(DockLayoutMath.hasMonitorDirectlyAbove(targetFrame: lowerNegative, among: all),
           "Lower monitor at y=-1440 must detect upper primary monitor above it")
    expect(!DockLayoutMath.hasMonitorDirectlyBelow(targetFrame: sideOffset, among: all) &&
           !DockLayoutMath.hasMonitorDirectlyAbove(targetFrame: sideOffset, among: all),
           "Side-by-side monitor offset vertically by 700pt without X overlap must NOT be labeled Upper/Lower")
}

// 8. Regression test (B18, B25): Settings bounds clamping in an isolated UserDefaults suite (leaves zero files behind)
func testSettingsBoundsValidationInIsolatedSuite() {
    let suiteName = "io.github.fgomsan.MultiScreenDock.tests.\(UUID().uuidString)"
    guard let suite = UserDefaults(suiteName: suiteName) else {
        expect(false, "Could not create isolated UserDefaults suite")
        return
    }
    defer { suite.removePersistentDomain(forName: suiteName) }

    let settings = DockSettings(defaults: suite)

    suite.set("corrupt", forKey: "iconSize")
    expect((20...80).contains(settings.iconSize), "Corrupt iconSize string must fall back within 20...80 (got \(settings.iconSize))")

    suite.set(0.0, forKey: "iconSize")
    expect((20...80).contains(settings.iconSize), "Zero iconSize must fall back within 20...80")

    settings.iconSize = 500
    expect(settings.iconSize == 80, "iconSize setter must clamp upper bound to 80")

    suite.set(-15.0, forKey: "bottomMargin")
    expect(settings.bottomMargin == 6.0, "Negative bottomMargin must fall back to 6.0")

    settings.bottomMargin = 120
    expect(settings.bottomMargin == 40.0, "bottomMargin setter must clamp to 40.0")
}

// 9. Regression test (B19-B26): Side-effect-free localization & language detection checks
func testLocalizationAndLanguageDetectionSideEffectFree() {
    defer { L10n.overrideLanguageForTesting = nil }

    expect(L10n.detectLanguage(from: ["zh-Hans-CN", "en-US"]) == .zhHans, "zh-Hans-CN must map to .zhHans")
    expect(L10n.detectLanguage(from: ["zh-SG"]) == .zhHans, "zh-SG must map to .zhHans")
    expect(L10n.detectLanguage(from: ["zh-Hant-TW", "en-US"]) == .en, "Traditional Chinese zh-Hant-TW must fall back to English")
    expect(L10n.detectLanguage(from: ["zh-Hant-HK", "es-ES"]) == .es, "zh-Hant-HK followed by es-ES must pick Spanish")

    L10n.overrideLanguageForTesting = .pt
    expect(L10n.showContainerInFinder == "Mostrar na Pasta", "Portuguese enclosing folder mistranslation regression")

    L10n.overrideLanguageForTesting = .ja
    expect(L10n.hideSingle == "隠す", "Japanese Hide verb must match macOS Dock standard 隠す")

    L10n.overrideLanguageForTesting = .zhHans
    expect(L10n.finderLabel == "访达", "Simplified Chinese Finder label must be 访达")

    L10n.overrideLanguageForTesting = .es
    expect(L10n.modeAlwaysVisible.contains("fijo y visible"), "Spanish modeAlwaysVisible grammar check")
    expect(L10n.headerAutoHide(enabledCount: 1, total: 1).hasSuffix("1 pantalla"), "Spanish singular display header")

    L10n.overrideLanguageForTesting = .fr
    let frHeader = L10n.headerAutoHide(enabledCount: 1, total: 2)
    expect(!frHeader.contains("actif sur 1 écran(s) sur"), "French header must not repeat 'sur ... sur'")

    for lang in AppLanguage.allCases where lang != .system {
        L10n.overrideLanguageForTesting = lang
        expect(!L10n.tooltipStatus.isEmpty, "tooltipStatus empty for \(lang)")
        expect(!L10n.finderLabel.isEmpty, "finderLabel empty for \(lang)")
        expect(!L10n.runningAccessibilityState.isEmpty, "runningAccessibilityState empty for \(lang)")
        expect(!L10n.trashLabel.isEmpty, "trashLabel empty for \(lang)")
        expect(!L10n.emptyTrashConfirmTitle.isEmpty, "emptyTrashConfirmTitle empty for \(lang)")
        expect(!L10n.dragCopyErrorTitle.isEmpty, "dragCopyErrorTitle empty for \(lang)")
        expect(!L10n.dockAutohideScriptErrorTitle.isEmpty, "dockAutohideScriptErrorTitle empty for \(lang)")
    }
}

// 10. Regression test: Hidden (⌘H), minimized (⌘M), and closed-window (⌘W) running apps must route through LaunchServices reopen
func testApplicationClickReopenAndHiddenSemantics() {
    let plistURL = URL(fileURLWithPath: "/Applications/Safari.app")
    let translocatedURL = URL(fileURLWithPath: "/private/var/folders/xx/AppTranslocation/ABC/d/Safari.app")

    // Hidden running app clicked -> must unhide first AND reopen via LaunchServices
    let hiddenClick = DockLayoutMath.planApplicationClick(
        plistURL: plistURL,
        runningBundleURL: nil,
        isRunning: true,
        isActive: false,
        isHidden: true,
        modifiers: []
    )
    expect(
        hiddenClick == .reopenAndActivate(url: plistURL, unhideFirst: true, hidesOthers: false),
        "Clicking a hidden running app must unhide first and reopen via LaunchServices"
    )

    // Running app with closed (⌘W) or minimized (⌘M) window -> must still reopen via LaunchServices (even if already active!)
    let activeWindowlessClick = DockLayoutMath.planApplicationClick(
        plistURL: plistURL,
        runningBundleURL: translocatedURL,
        isRunning: true,
        isActive: true,
        isHidden: false,
        modifiers: []
    )
    expect(
        activeWindowlessClick == .reopenAndActivate(url: translocatedURL, unhideFirst: false, hidesOthers: false),
        "Clicking an already-running app must still dispatch reopenAndActivate (using runningBundleURL when present)"
    )

    // Option-click on visible frontmost app -> hides it
    let optActiveClick = DockLayoutMath.planApplicationClick(
        plistURL: plistURL,
        runningBundleURL: nil,
        isRunning: true,
        isActive: true,
        isHidden: false,
        modifiers: [.option]
    )
    expect(optActiveClick == .hideRunningApp, "Option-clicking active visible app must hide it")

    // Option-click on hidden app -> must NOT re-hide; must unhide, reopen, and hide others
    let optHiddenClick = DockLayoutMath.planApplicationClick(
        plistURL: plistURL,
        runningBundleURL: nil,
        isRunning: true,
        isActive: true,
        isHidden: true,
        modifiers: [.option]
    )
    expect(
        optHiddenClick == .reopenAndActivate(url: plistURL, unhideFirst: true, hidesOthers: true),
        "Option-clicking a hidden app must unhide it and hide others"
    )

    // Command-click -> reveals in Finder
    let cmdClick = DockLayoutMath.planApplicationClick(
        plistURL: plistURL,
        runningBundleURL: translocatedURL,
        isRunning: true,
        isActive: false,
        isHidden: false,
        modifiers: [.command]
    )
    expect(cmdClick == .revealInFinder(translocatedURL), "Command-click must reveal running bundle in Finder")
}

// 11. Identical twin monitors sharing the same EDID UUID must get independent persistent slot keys while unique UUIDs stay untouched
func testTwinMonitorPersistentDisambiguation() {
    let uniqueA = ScreenIdentityDescriptor(index: 0, baseKey: "uuid:1111-AAAA", originX: 0, originY: 0, unitNumber: 0, displayID: 1)
    let twinRight = ScreenIdentityDescriptor(index: 1, baseKey: "uuid:2222-TWIN", originX: 2560, originY: 0, unitNumber: 2, displayID: 99)
    let twinLeft = ScreenIdentityDescriptor(index: 2, baseKey: "uuid:2222-TWIN", originX: -2560, originY: 0, unitNumber: 1, displayID: 42)

    let resolved = DockSettings.resolvePersistentScreenKeys(for: [uniqueA, twinRight, twinLeft])
    expect(resolved.count == 3, "resolvePersistentScreenKeys must preserve descriptor count")
    expect(resolved[0] == "uuid:1111-AAAA", "Unique UUID monitor must remain position-independent without @slot suffix")
    expect(resolved[1] == "uuid:2222-TWIN@slot:2", "Right-hand twin monitor must resolve to @slot:2 regardless of enumeration order")
    expect(resolved[2] == "uuid:2222-TWIN@slot:1", "Left-hand twin monitor must resolve to @slot:1 regardless of enumeration order")

    // Reversed enumeration order after macOS reboot must still map the physical left/right arrangement slots identically
    let rebootDescriptors = [
        ScreenIdentityDescriptor(index: 0, baseKey: "uuid:2222-TWIN", originX: -2560, originY: 0, unitNumber: 5, displayID: 777),
        ScreenIdentityDescriptor(index: 1, baseKey: "uuid:1111-AAAA", originX: 500, originY: 1440, unitNumber: 0, displayID: 1),
        ScreenIdentityDescriptor(index: 2, baseKey: "uuid:2222-TWIN", originX: 2560, originY: 0, unitNumber: 4, displayID: 333)
    ]
    let rebootResolved = DockSettings.resolvePersistentScreenKeys(for: rebootDescriptors)
    expect(rebootResolved[0] == "uuid:2222-TWIN@slot:1", "Left twin must keep @slot:1 across reboots and displayID changes")
    expect(rebootResolved[1] == "uuid:1111-AAAA", "Moved unique monitor must still keep plain uuid:1111-AAAA")
    expect(rebootResolved[2] == "uuid:2222-TWIN@slot:2", "Right twin must keep @slot:2 across reboots and displayID changes")
}

// 12. UpdateChecker semantic version comparison, feedback issue URL builder, and v1.3.5 L10n completeness
func testUpdateCheckerAndFeedbackHelpers() {
    defer { L10n.overrideLanguageForTesting = nil }

    expect(UpdateChecker.isVersion("1.3.5", newerThan: "1.3.4"), "1.3.5 must be newer than 1.3.4")
    expect(UpdateChecker.isVersion("v1.10.0", newerThan: "1.3.9"), "v1.10.0 must compare numerically > 1.3.9")
    expect(UpdateChecker.isVersion("2.0", newerThan: "1.9.9"), "2.0 must be newer than 1.9.9")
    expect(!UpdateChecker.isVersion("v1.3.5", newerThan: "1.3.5"), "Same version must NOT report an update")
    expect(!UpdateChecker.isVersion("1.3.5.0", newerThan: "1.3.5"), "Trailing .0 must be treated as equal version")
    expect(!UpdateChecker.isVersion("1.3.4", newerThan: "1.3.5"), "Older version must NOT report an update")
    expect(!UpdateChecker.isVersion("1.3.5-beta.1", newerThan: "1.3.5"), "Prerelease must NOT be newer than matching stable")
    expect(UpdateChecker.isVersion("1.3.5", newerThan: "1.3.5-rc.1"), "Stable must be newer than matching prerelease")

    let issueURL = UpdateChecker.buildFeedbackIssueURL(
        appVersion: "1.3.5",
        osVersion: "Version 15.4 (Build 24E248)",
        screenCount: 5,
        mode: "autoHide"
    )
    expect(issueURL.host == "github.com", "Feedback URL must point to github.com")
    expect(issueURL.path == "/fgomsan/MultiScreenDock/issues/new", "Feedback URL path must target /issues/new")
    let query = issueURL.query ?? ""
    expect(query.contains("1.3.5") && query.contains("autoHide"), "Feedback URL query must prefill version and mode")

    for lang in AppLanguage.allCases where lang != .system {
        L10n.overrideLanguageForTesting = lang
        expect(!L10n.suggestImprovement.isEmpty, "suggestImprovement empty for \(lang)")
        expect(!L10n.checkForUpdates.isEmpty, "checkForUpdates empty for \(lang)")
        expect(!L10n.autoCheckUpdates.isEmpty, "autoCheckUpdates empty for \(lang)")
        expect(L10n.updateAvailableMenu("1.4.0").contains("1.4.0"), "updateAvailableMenu missing version for \(lang)")
        expect(L10n.updateAvailableTitle("1.4.0").contains("1.4.0"), "updateAvailableTitle missing version for \(lang)")
        expect(!L10n.updateInstallAndRelaunchBtn.isEmpty, "updateInstallAndRelaunchBtn empty for \(lang)")
        expect(!L10n.upToDateTitle.isEmpty, "upToDateTitle empty for \(lang)")
    }
}

// 13. Folder Stacks (v1.4.0): plist config parsing, 5 sort modes, Fan/Grid/List resolution, screen-clamped Fan geometry & directory reader
func testFolderStackSortStyleGeometryAndDirectoryReader() {
    defer { L10n.overrideLanguageForTesting = nil }

    // 13a. Plist config parsing defaults (Downloads defaults to Date Added + Automatic; generic folder to Name)
    let downloadsURL = URL(fileURLWithPath: "/Users/test/Downloads", isDirectory: true)
    let docsURL = URL(fileURLWithPath: "/Users/test/Documents", isDirectory: true)
    let dlDefaultCfg = DockFolderStackConfig.parse(from: [:], folderURL: downloadsURL)
    expect(dlDefaultCfg.sortOrder == .dateAdded, "Downloads without arrangement key must default to .dateAdded")
    expect(dlDefaultCfg.style == .automatic, "Downloads without showas key must default to .automatic")
    expect(dlDefaultCfg.displayAsStack == true, "Downloads without displayas key must default to stack")

    let explicitFanCfg = DockFolderStackConfig.parse(
        from: ["arrangement": 2, "showas": 1, "displayas": 0],
        folderURL: downloadsURL
    )
    expect(explicitFanCfg.sortOrder == .dateAdded && explicitFanCfg.style == .fan, "Explicit arrangement=2, showas=1 must parse to Date Added + Fan")

    let docsCfg = DockFolderStackConfig.parse(from: [:], folderURL: docsURL)
    expect(docsCfg.sortOrder == .name && docsCfg.displayAsStack == false, "Generic folder must default to .name and folder display")

    // 13b. Sorting across Name, Date Added (descending), Date Modified (descending), Kind
    let t1 = Date(timeIntervalSince1970: 1_000)
    let t2 = Date(timeIntervalSince1970: 2_000)
    let t3 = Date(timeIntervalSince1970: 3_000)
    let sampleEntries = [
        FolderStackEntry(url: URL(fileURLWithPath: "/tmp/file10.pdf"), displayName: "file10.pdf", isSubfolder: false, dateAdded: t1, dateModified: t3, dateCreated: t1, kindDescription: "PDF Document", fileSize: 100),
        FolderStackEntry(url: URL(fileURLWithPath: "/tmp/file2.png"), displayName: "file2.png", isSubfolder: false, dateAdded: t3, dateModified: t1, dateCreated: t2, kindDescription: "PNG Image", fileSize: 200),
        FolderStackEntry(url: URL(fileURLWithPath: "/tmp/Archive"), displayName: "Archive", isSubfolder: true, dateAdded: t2, dateModified: t2, dateCreated: t3, kindDescription: "Folder", fileSize: nil)
    ]

    let byName = FolderStackEngine.sortEntries(sampleEntries, by: .name)
    expect(byName.map(\.displayName) == ["Archive", "file2.png", "file10.pdf"], "Natural Finder sort must put file2 before file10")

    let byAdded = FolderStackEngine.sortEntries(sampleEntries, by: .dateAdded)
    expect(byAdded.first?.displayName == "file2.png" && byAdded.last?.displayName == "file10.pdf", "Date Added sort must place newest-added item first")

    let byModified = FolderStackEngine.sortEntries(sampleEntries, by: .dateModified)
    expect(byModified.first?.displayName == "file10.pdf", "Date Modified sort must place most-recently-modified item first")

    let byKind = FolderStackEngine.sortEntries(sampleEntries, by: .kind)
    expect(byKind.first?.displayName == "Archive", "Kind sort must order Folder ahead of PDF/PNG")

    // 13c. Effective style resolution (Auto: 1..7 -> Fan, >=8 -> Grid, 0 -> Grid, Subfolder -> Grid)
    expect(
        FolderStackEngine.resolveEffectiveStyle(preference: .dockDefault, dockConfig: dlDefaultCfg, itemCount: 5, isSubfolder: false) == .fan,
        "Automatic style with 5 items must choose .fan"
    )
    expect(
        FolderStackEngine.resolveEffectiveStyle(preference: .dockDefault, dockConfig: dlDefaultCfg, itemCount: 12, isSubfolder: false) == .grid,
        "Automatic style with 12 items must choose .grid"
    )
    expect(
        FolderStackEngine.resolveEffectiveStyle(preference: .fan, dockConfig: explicitFanCfg, itemCount: 0, isSubfolder: false) == .grid,
        "Empty folder in Fan mode must render clean empty-state card (.grid)"
    )
    expect(
        FolderStackEngine.resolveEffectiveStyle(preference: .fan, dockConfig: explicitFanCfg, itemCount: 4, isSubfolder: true) == .grid,
        "Drilling into a subfolder from Fan must switch to .grid card with Back button"
    )
    expect(
        FolderStackEngine.resolveEffectiveStyle(preference: .list, dockConfig: explicitFanCfg, itemCount: 4, isSubfolder: false) == .list,
        "User preference override (.list) must override plist showas=1"
    )

    // 13d. Fan curve geometry stays strictly inside screen horizontal bounds even near right/left display edges
    let rightEdgeCenters = FolderStackEngine.computeFanIconCenters(
        rowCount: 9,
        anchorMidX: 2545,
        baseY: 70,
        screenMinX: 0,
        screenMaxX: 2560,
        iconSize: 50
    )
    expect(rightEdgeCenters.count == 9, "computeFanIconCenters must return exact rowCount")
    for pt in rightEdgeCenters {
        expect(pt.x - 25 >= 0 && pt.x + 25 <= 2560, "Fan icon at right display edge must never clip off-screen (got x=\(pt.x))")
    }

    // 13e. Real temp directory reader skips dotfiles and treats .app bundles as openable files rather than subfolders
    let fm = FileManager.default
    let tmpDir = fm.temporaryDirectory.appendingPathComponent("msd_stack_test_\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: tmpDir) }
    try? fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    try? Data("hi".utf8).write(to: tmpDir.appendingPathComponent(".DS_Store"))
    try? Data("pdf".utf8).write(to: tmpDir.appendingPathComponent("report.pdf"))
    try? fm.createDirectory(at: tmpDir.appendingPathComponent("Subfolder", isDirectory: true), withIntermediateDirectories: true)
    let fakeApp = tmpDir.appendingPathComponent("Sample.app", isDirectory: true)
    try? fm.createDirectory(at: fakeApp.appendingPathComponent("Contents", isDirectory: true), withIntermediateDirectories: true)

    if let readEntries = try? FolderStackEngine.readDirectoryEntries(at: tmpDir, sortOrder: .name) {
        expect(readEntries.count == 3, "Directory reader must skip .DS_Store and return 3 visible items")
        let sub = readEntries.first { $0.displayName.hasPrefix("Subfolder") }
        let app = readEntries.first { $0.url.lastPathComponent == "Sample.app" }
        expect(sub?.isSubfolder == true, "Regular directory must be marked isSubfolder = true")
        expect(app?.isSubfolder == false, ".app bundle in Downloads must NOT be treated as a drill-down subfolder")
    } else {
        expect(false, "readDirectoryEntries failed on temp directory")
    }

    // 13f. All 8 languages non-empty for v1.4.0 strings
    for lang in AppLanguage.allCases where lang != .system {
        L10n.overrideLanguageForTesting = lang
        expect(!L10n.openFolderStack.isEmpty, "openFolderStack empty for \(lang)")
        expect(!L10n.stackEmptyFolder.isEmpty, "stackEmptyFolder empty for \(lang)")
        expect(L10n.stackMoreInFinder(14).contains("14"), "stackMoreInFinder missing count for \(lang)")
        expect(!L10n.stackBackBtn.isEmpty, "stackBackBtn empty for \(lang)")
        expect(!L10n.stackStyleMenu.isEmpty, "stackStyleMenu empty for \(lang)")
        expect(!L10n.stackStyleDockDefault.isEmpty, "stackStyleDockDefault empty for \(lang)")
        expect(!L10n.stackStyleFan.isEmpty, "stackStyleFan empty for \(lang)")
        expect(!L10n.stackStyleGrid.isEmpty, "stackStyleGrid empty for \(lang)")
        expect(!L10n.stackStyleList.isEmpty, "stackStyleList empty for \(lang)")
    }
}

// 14. Continuous 120 Hz raised-cosine magnification wave, neighbor falloff, focal-point lock & gap-free label tracking
func testContinuousCosineWaveMagnificationAndFocalLock() {
    // 8 tiles + 1 separator + 2 tiles = 11 slots
    var slots: [DockLayoutMath.WaveSlotInput] = Array(repeating: .init(isSeparator: false), count: 8)
    slots.append(.init(isSeparator: true))
    slots.append(.init(isSeparator: false))
    slots.append(.init(isSeparator: false))

    let mockItems: [DockItem] = slots.enumerated().map { idx, s in
        DockItem(
            id: "w-\(idx)",
            label: "Item \(idx)",
            kind: s.isSeparator ? .separator : .finder,
            icon: NSImage(),
            isRunning: false,
            isFrontmost: false
        )
    }

    let baseIcon: CGFloat = 36
    let expectedBarSz = DockLayoutMath.barSize(for: mockItems, iconSize: baseIcon)
    let containerW = expectedBarSz.width + 116 // +58 headroom per side

    // 14a. Rest layout (cursor = nil, envelope = 0) matches barSize exactly
    let rest = DockLayoutMath.computeWaveLayout(
        slots: slots,
        baseIconSize: baseIcon,
        containerWidth: containerW,
        cursorXInContainer: nil,
        envelope: 0.0
    )
    expect(abs(rest.barWidth - expectedBarSz.width) < 0.01, "Rest wave barWidth must match DockLayoutMath.barSize")
    expect(rest.hoveredSlotIndex == nil, "Rest wave without cursor must have nil hoveredSlotIndex")

    // 14b. Hovering center of tile #4 creates smooth symmetric cosine bell curve across neighbors #3, #2 and #5, #6
    let tile4RestCenter = rest.barOriginXInContainer + rest.slots[4].tileOriginX + rest.slots[4].slotWidth * 0.5
    let midWave = DockLayoutMath.computeWaveLayout(
        slots: slots,
        baseIconSize: baseIcon,
        containerWidth: containerW,
        cursorXInContainer: tile4RestCenter,
        envelope: 1.0
    )
    expect(midWave.hoveredSlotIndex == 4, "Hovering tile 4 center must report hoveredSlotIndex == 4")
    expect(midWave.barWidth > rest.barWidth + 24, "Magnified wave must smoothly expand total pill width")
    expect(midWave.slots[4].iconSize > midWave.slots[3].iconSize, "Center icon must be larger than ±1 neighbor")
    expect(midWave.slots[3].iconSize > midWave.slots[2].iconSize, "±1 neighbor must be larger than ±2 neighbor")
    expect(midWave.slots[2].iconSize > baseIcon, "±2 neighbor must still participate gently in cosine wave")
    expect(abs(midWave.slots[0].iconSize - baseIcon) < 0.01, "Distant icon #0 must remain at baseIconSize")

    // 14c. Focal-point lock: hovering leftmost (#0), middle (#4), or rightmost (#10) tile keeps that tile's center locked under cursor!
    for targetIdx in [0, 4, 10] {
        let targetRestCenter = rest.barOriginXInContainer + rest.slots[targetIdx].tileOriginX + rest.slots[targetIdx].slotWidth * 0.5
        let w = DockLayoutMath.computeWaveLayout(
            slots: slots,
            baseIconSize: baseIcon,
            containerWidth: containerW,
            cursorXInContainer: targetRestCenter,
            envelope: 1.0
        )
        let renderedCenter = w.barOriginXInContainer + w.slots[targetIdx].tileOriginX + w.slots[targetIdx].slotWidth * 0.5
        expect(
            abs(renderedCenter - targetRestCenter) < 0.5,
            "Focal-point lock failed at slot \(targetIdx): cursor=\(targetRestCenter), renderedCenter=\(renderedCenter)"
        )
        expect(w.hoveredSlotIndex == targetIdx, "hoveredSlotIndex must stay locked on slot \(targetIdx)")
    }

    // 14d. Sweeping pixel-by-pixel across tiles 1..3 never drops hoveredSlotIndex to nil in the 2 pt inter-tile gap
    let startSweepX = Int(ceil(rest.barOriginXInContainer + rest.slots[1].tileOriginX + 4))
    let endSweepX = Int(floor(rest.barOriginXInContainer + rest.slots[3].tileOriginX + rest.slots[3].slotWidth - 4))
    for px in startSweepX...endSweepX {
        let w = DockLayoutMath.computeWaveLayout(
            slots: slots,
            baseIconSize: baseIcon,
            containerWidth: containerW,
            cursorXInContainer: CGFloat(px),
            envelope: 1.0
        )
        expect(w.hoveredSlotIndex != nil, "Sweeping at x=\(px) between adjacent tiles must not flicker hoveredSlotIndex to nil")
    }
}

// 15. Fan & Card Folder Stack hit-testing, first-mouse acceptance & drag-out lifecycle on upper stacked monitors
func testFanStackHitTestingFirstMouseAndDragLifecycleOnStackedMonitors() {
    let upperScreenFrame = NSRect(x: -1632, y: 1117, width: 2560, height: 1440)
    let anchorMidX: CGFloat = -210
    let baseY: CGFloat = 1188
    let iconSize: CGFloat = 50
    let rowCount = 9 // 8 files + 1 top cap

    let centers = FolderStackEngine.computeFanIconCenters(
        rowCount: rowCount,
        anchorMidX: anchorMidX,
        baseY: baseY,
        screenMinX: upperScreenFrame.minX,
        screenMaxX: upperScreenFrame.maxX,
        iconSize: iconSize
    )
    expect(centers.count == rowCount, "Fan centers count must match rowCount")

    var unionRect = NSRect.null
    let maxPillW: CGFloat = 230
    let rowHeight: CGFloat = 54
    for c in centers {
        let rowRect = NSRect(
            x: c.x - iconSize / 2 - maxPillW - 16,
            y: c.y - rowHeight / 2,
            width: maxPillW + 16 + iconSize + 16,
            height: rowHeight
        )
        unionRect = unionRect.union(rowRect)
    }
    unionRect = unionRect.insetBy(dx: -12, dy: -12)

    let root = FanPassthroughRootView(frame: NSRect(origin: .zero, size: unionRect.size))
    var controls: [DraggableStackItemControl] = []

    for (idx, center) in centers.enumerated() {
        let localCenter = NSPoint(x: center.x - unionRect.minX, y: center.y - unionRect.minY)
        let pillWidth: CGFloat = idx % 2 == 0 ? 150 : 92
        let gap: CGFloat = 10
        let totalW = pillWidth + gap + iconSize + 8
        let totalH = iconSize + 8
        let rowOrigin = NSPoint(
            x: round(localIconCenterX(localCenter.x, iconSize: iconSize, gap: gap, pillWidth: pillWidth)),
            y: round(localCenter.y - totalH / 2)
        )
        let entry = FolderStackEntry(
            url: URL(fileURLWithPath: "/tmp/doc-\(idx).pdf"),
            displayName: "doc-\(idx).pdf",
            isSubfolder: false,
            dateAdded: Date(),
            dateModified: Date(),
            dateCreated: Date(),
            kindDescription: "PDF",
            fileSize: 1024
        )
        let ctrl = DraggableStackItemControl(entry: entry, frame: NSRect(origin: rowOrigin, size: NSSize(width: totalW, height: totalH)))
        let pill = NSVisualEffectView(frame: NSRect(x: 0, y: 17, width: pillWidth, height: 24))
        let lbl = NSTextField(labelWithString: entry.displayName)
        lbl.frame = NSRect(x: 10, y: 4, width: pillWidth - 20, height: 16)
        pill.addSubview(lbl)
        ctrl.addSubview(pill)
        let img = NSImageView(frame: NSRect(x: pillWidth + gap, y: 4, width: iconSize, height: iconSize))
        ctrl.addSubview(img)

        root.addSubview(ctrl)
        controls.append(ctrl)
    }

    let stackPanel = FolderStackPanel(contentRect: unionRect)
    stackPanel.contentView = root

    for (idx, ctrl) in controls.enumerated() {
        // Test hit on icon center and hit on pill label center for every row (0..8)
        let iconPtInWin = NSPoint(x: ctrl.frame.maxX - 28, y: ctrl.frame.midY)
        let pillPtInWin = NSPoint(x: ctrl.frame.minX + 24, y: ctrl.frame.midY)

        let hitIcon = stackPanel.hitInteractiveView(atWindowPoint: iconPtInWin)
        let hitPill = stackPanel.hitInteractiveView(atWindowPoint: pillPtInWin)

        expect(hitIcon === ctrl, "Fan row \(idx) icon hitTest must return DraggableStackItemControl itself, got \(String(describing: hitIcon))")
        expect(hitPill === ctrl, "Fan row \(idx) pill hitTest must return DraggableStackItemControl itself, got \(String(describing: hitPill))")
        expect(hitIcon?.acceptsFirstMouse(for: nil) == true, "Fan row \(idx) icon hit must accept first mouse on non-activating panel")

        // Empty transparent space well to the left of short pills must pass through (nil)
        if ctrl.frame.minX > 20 {
            let emptyLeftPt = NSPoint(x: 6, y: ctrl.frame.midY)
            expect(stackPanel.hitInteractiveView(atWindowPoint: emptyLeftPt) == nil, "Transparent empty space left of row \(idx) must return nil")
        }
    }
    stackPanel.close()

    // Drag lifecycle state protection: dismiss(animated:) is suppressed while a cross-monitor file drag is active
    let controller = FolderStackController.shared
    controller.prepareForOutgoingFileDrag()
    controller.didBeginOutgoingFileDrag()
    expect(controller.isDraggingFile == true, "isDraggingFile must be true during active outgoing drag")
    controller.dismiss(animated: false)
    expect(controller.isDraggingFile == true, "External dismiss must not abort active outgoing drag before endedAt")
    controller.didEndOutgoingFileDrag()
    RunLoop.main.run(until: Date().addingTimeInterval(0.03))
    expect(controller.isDraggingFile == false, "didEndOutgoingFileDrag must cleanly reset isDraggingFile")
}

private func localIconCenterX(_ cx: CGFloat, iconSize: CGFloat, gap: CGFloat, pillWidth: CGFloat) -> CGFloat {
    cx - iconSize / 2 - gap - pillWidth
}

// 16. Smart Auto-Hide (Dodge Windows): Quartz-to-AppKit multi-monitor coordinate conversion & Dock overlap geometry
func testSmartAutoHideWindowOverlapAndQuartzCoordinateConversion() {
    let primaryHeight: CGFloat = 1117.0 // 16" MacBook Pro

    // 16a. Primary display window at bottom (Quartz y = 1017, h = 100 -> AppKit y = 0, h = 100)
    let qPrimaryBottom = CGRect(x: 200, y: 1017, width: 1200, height: 100)
    let akPrimaryBottom = DockLayoutMath.quartzRectToAppKit(qPrimaryBottom, primaryScreenHeight: primaryHeight)
    expect(abs(akPrimaryBottom.origin.y - 0.0) < 0.01, "Primary bottom window Quartz->AppKit Y must be 0")

    // 16b. Upper stacked display (AppKit frame: x = 0, y = 1117, w = 2560, h = 1440)
    // In Quartz coordinates, top of upper display is y = -1440; a maximized window (y = -1415, h = 1415) touches y = 0 in Quartz -> AppKit y = 1117
    let upperScreen = NSRect(x: 0, y: 1117, width: 2560, height: 1440)
    let upperDodge = DockLayoutMath.dockDodgeZone(
        screenFrame: upperScreen,
        barSize: NSSize(width: 640, height: 52),
        bottomMargin: 6
    )
    expect(upperDodge.minY == 1117 && upperDodge.height == 62, "Upper display dodge zone must sit at y=1117 with height 62")

    // Window in top half of upper display (Quartz y = -1400, h = 700 -> AppKit y = 1817..2517): NO overlap
    let akUpperTopHalf = DockLayoutMath.quartzRectToAppKit(
        CGRect(x: 100, y: -1400, width: 1800, height: 700),
        primaryScreenHeight: primaryHeight
    )
    expect(
        !DockLayoutMath.doesAnyWindowOverlapDock(dockZone: upperDodge, windowRectsInAppKit: [akUpperTopHalf]),
        "Window in top half of upper stacked monitor must NOT trigger Smart Auto-Hide"
    )

    // Window reaching bottom center of upper display (Quartz y = -1200, h = 1190 -> AppKit y = 1127..2317): OVERLAPS!
    let akUpperBottom = DockLayoutMath.quartzRectToAppKit(
        CGRect(x: 400, y: -1200, width: 1600, height: 1190),
        primaryScreenHeight: primaryHeight
    )
    expect(
        DockLayoutMath.doesAnyWindowOverlapDock(dockZone: upperDodge, windowRectsInAppKit: [akUpperBottom]),
        "Window overlapping bottom center of upper stacked monitor MUST trigger Smart Auto-Hide"
    )

    // Window at bottom-left corner of wide 2560px monitor, completely to the left of centered 640px Dock pill: NO overlap!
    let akUpperLeftCorner = NSRect(x: 10, y: 1117, width: 400, height: 600)
    expect(
        !DockLayoutMath.doesAnyWindowOverlapDock(dockZone: upperDodge, windowRectsInAppKit: [akUpperLeftCorner]),
        "Side window that does not touch the centered Dock pill must NOT hide the Dock"
    )

    // Tiny tooltip/helper window (< 80x60) inside dockZone is ignored
    let tinyTooltip = NSRect(x: upperScreen.midX - 20, y: 1120, width: 40, height: 24)
    expect(
        !DockLayoutMath.doesAnyWindowOverlapDock(dockZone: upperDodge, windowRectsInAppKit: [tinyTooltip]),
        "Tiny tooltip windows (<80x60) must be ignored by Smart Auto-Hide"
    )

    // 16c. Isolated UserDefaults persistence & all 8 language localizations for .smartAutoHide
    let suiteName = "io.github.fgomsan.MultiScreenDock.smartTest.\(UUID().uuidString)"
    if let suite = UserDefaults(suiteName: suiteName) {
        defer { suite.removePersistentDomain(forName: suiteName) }
        let s = DockSettings(defaults: suite)
        s.visibilityMode = .smartAutoHide
        expect(s.visibilityMode == .smartAutoHide, "DockSettings must persist .smartAutoHide")
    }

    for lang in AppLanguage.allCases where lang != .system {
        L10n.overrideLanguageForTesting = lang
        expect(!L10n.modeSmartAutoHide.isEmpty, "modeSmartAutoHide empty for \(lang)")
        let hdr = L10n.headerSmartAutoHide(visible: 2, enabledCount: 4, total: 5)
        expect(hdr.contains("2/4") && hdr.contains("5"), "headerSmartAutoHide missing counts for \(lang)")
    }
    L10n.overrideLanguageForTesting = nil
}

// 17. Light / Dark Appearance Mode (#3) & Per-Display Fullscreen Detection (#4)
func testLightDarkAppearanceAndFullscreenDisplayDetection() {
    let suiteName = "io.github.fgomsan.MultiScreenDock.appearanceTest.\(UUID().uuidString)"
    if let suite = UserDefaults(suiteName: suiteName) {
        defer { suite.removePersistentDomain(forName: suiteName) }
        let s = DockSettings(defaults: suite)

        // Default appearanceMode must be .system, and default showOverFullScreen must be false (Issue #4 safe default)
        expect(s.appearanceMode == .system, "Default appearanceMode must be .system")
        expect(s.showOverFullScreen == false, "Default showOverFullScreen must be false to prevent fullscreen Space interference")
        expect(s.isEffectiveDarkAppearance(systemIsDarkOverride: false) == false, ".system with Light OS must resolve to light")
        expect(s.isEffectiveDarkAppearance(systemIsDarkOverride: true) == true, ".system with Dark OS must resolve to dark")

        s.appearanceMode = .light
        expect(s.appearanceMode == .light, "appearanceMode must persist .light")
        expect(s.isEffectiveDarkAppearance(systemIsDarkOverride: true) == false, ".light must force light even when OS is dark")

        s.appearanceMode = .dark
        expect(s.appearanceMode == .dark, "appearanceMode must persist .dark")
        expect(s.isEffectiveDarkAppearance(systemIsDarkOverride: false) == true, ".dark must force dark even when OS is light")
    }

    let lightPalette = DockThemePalette(isDark: false)
    let darkPalette = DockThemePalette(isDark: true)
    expect(lightPalette.nsAppearance?.name == .aqua, "Light palette must use .aqua appearance")
    expect(darkPalette.nsAppearance?.name == .darkAqua, "Dark palette must use .darkAqua appearance")
    expect(lightPalette.barMaterial == .menu, "Light palette must use translucent .menu glass material")
    expect(darkPalette.barMaterial == .hudWindow, "Dark palette must use .hudWindow material")

    // Fullscreen window detection on multi-monitor setups (Issue #4)
    let screen1 = NSRect(x: 0, y: 0, width: 1728, height: 1117)
    let screen2 = NSRect(x: 1728, y: 0, width: 2560, height: 1440)
    let normalWindowOnScreen1 = NSRect(x: 100, y: 80, width: 1200, height: 900)
    let fullscreenWindowOnScreen2 = NSRect(x: 1728, y: 0, width: 2560, height: 1440)

    expect(
        !DockLayoutMath.doesAnyWindowFillScreen(screenFrame: screen1, windowRectsInAppKit: [normalWindowOnScreen1, fullscreenWindowOnScreen2]),
        "Screen 1 with normal windowed app must NOT be detected as fullscreen"
    )
    expect(
        DockLayoutMath.doesAnyWindowFillScreen(screenFrame: screen2, windowRectsInAppKit: [normalWindowOnScreen1, fullscreenWindowOnScreen2]),
        "Screen 2 with a 2560x1440 fullscreen window must be detected as fullscreen"
    )

    // Screen-dimming overlay apps (e.g. Monocle) expose layer-0 full-screen windows and must be ignored
    let monocleBounds = CGRect(x: 1728, y: 0, width: 2560, height: 1440).dictionaryRepresentation as NSDictionary
    let monocleEntry: [String: Any] = [
        kCGWindowLayer as String: 0,
        kCGWindowOwnerPID as String: pid_t(99999),
        kCGWindowAlpha as String: 1.0,
        kCGWindowIsOnscreen as String: true,
        kCGWindowOwnerName as String: "Monocle",
        kCGWindowBounds as String: monocleBounds
    ]
    let regularAppEntry: [String: Any] = [
        kCGWindowLayer as String: 0,
        kCGWindowOwnerPID as String: pid_t(99998),
        kCGWindowAlpha as String: 1.0,
        kCGWindowIsOnscreen as String: true,
        kCGWindowOwnerName as String: "Safari",
        kCGWindowBounds as String: monocleBounds
    ]
    expect(
        DockWindowOverlapDetector.standardWindowRectInAppKit(from: monocleEntry, ownPID: 1, primaryScreenHeight: 1440) == nil,
        "Monocle dimming overlay must be ignored by DockWindowOverlapDetector"
    )
    expect(
        DockWindowOverlapDetector.standardWindowRectInAppKit(from: regularAppEntry, ownPID: 1, primaryScreenHeight: 1440) != nil,
        "Standard fullscreen app window must still be detected by DockWindowOverlapDetector"
    )

    for lang in AppLanguage.allCases where lang != .system {
        L10n.overrideLanguageForTesting = lang
        expect(!L10n.appearanceMenu.isEmpty, "appearanceMenu empty for \(lang)")
        expect(!L10n.appearanceSystemAuto.isEmpty, "appearanceSystemAuto empty for \(lang)")
        expect(!L10n.appearanceLight.isEmpty, "appearanceLight empty for \(lang)")
        expect(!L10n.appearanceDark.isEmpty, "appearanceDark empty for \(lang)")
    }
    L10n.overrideLanguageForTesting = nil
}

// 18. Dock Position on Screen: System / Bottom / Left / Right Edge Geometry & Native Dock Overlap (#5)
func testDockPositionLeftRightBottomGeometryAndNativeDockOverlap() {
    let suiteName = "io.github.fgomsan.MultiScreenDock.positionTest.\(UUID().uuidString)"
    if let suite = UserDefaults(suiteName: suiteName) {
        defer { suite.removePersistentDomain(forName: suiteName) }
        let s = DockSettings(defaults: suite)
        expect(s.dockPosition == .system, "Default dockPosition must be .system")
        expect(s.effectiveDockEdge(nativeEdgeOverride: .right) == .right, ".system must follow native right Dock")
        expect(s.effectiveDockEdge(nativeEdgeOverride: .left) == .left, ".system must follow native left Dock")

        s.dockPosition = .left
        expect(s.dockPosition == .left, "dockPosition must persist .left")
        expect(s.effectiveDockEdge(nativeEdgeOverride: .bottom) == .left, "Explicit .left must override native bottom")

        s.dockPosition = .right
        expect(s.dockPosition == .right, "dockPosition must persist .right")
        expect(s.effectiveDockEdge(nativeEdgeOverride: .bottom) == .right, "Explicit .right must override native bottom")
    }

    let screen = NSRect(x: 1728, y: 0, width: 2560, height: 1440)
    let barSz = NSSize(width: 580, height: 52) // 580 pt span along edge, 52 pt thickness

    for edge in DockScreenEdge.allCases {
        let trigNoNeighbor = DockLayoutMath.triggerZone(screenFrame: screen, barSize: barSz, hasScreenBelow: false, edge: edge)
        let trigWithNeighbor = DockLayoutMath.triggerZone(screenFrame: screen, barSize: barSz, hasScreenBelow: true, edge: edge)
        let keepAlive = DockLayoutMath.keepAliveZone(screenFrame: screen, barSize: barSz, bottomMargin: 6, edge: edge)
        let dodge = DockLayoutMath.dockDodgeZone(screenFrame: screen, barSize: barSz, bottomMargin: 6, edge: edge)

        expect(keepAlive.contains(trigNoNeighbor), "keepAliveZone must strictly contain triggerZone (no neighbor) on \(edge)")
        expect(keepAlive.contains(trigWithNeighbor), "keepAliveZone must strictly contain triggerZone (with neighbor) on \(edge)")

        switch edge {
        case .bottom:
            expect(trigNoNeighbor.minY == screen.minY && dodge.minY == screen.minY, "Bottom zones must anchor to screen.minY")
        case .left:
            expect(trigNoNeighbor.minX == screen.minX && dodge.minX == screen.minX, "Left zones must anchor to screen.minX")
            expect(dodge.width == 62 && dodge.height == 588, "Left dodge zone must swap thickness (62) and vertical span (588)")
        case .right:
            expect(trigNoNeighbor.maxX == screen.maxX && dodge.maxX == screen.maxX, "Right zones must anchor to screen.maxX")
            expect(dodge.width == 62 && dodge.height == 588, "Right dodge zone must swap thickness (62) and vertical span (588)")
        }
    }

    // Native Dock visibility detection on Bottom, Left, and Right edges
    let fullScreen = NSRect(x: 0, y: 0, width: 2560, height: 1440)
    let visBottomDock = NSRect(x: 0, y: 70, width: 2560, height: 1345)
    let visLeftDock = NSRect(x: 68, y: 0, width: 2492, height: 1415)
    let visRightDock = NSRect(x: 0, y: 0, width: 2492, height: 1415)

    expect(DockLayoutMath.isNativeDockVisible(on: .bottom, screenFrame: fullScreen, visibleFrame: visBottomDock), "Must detect native Dock on bottom")
    expect(!DockLayoutMath.isNativeDockVisible(on: .right, screenFrame: fullScreen, visibleFrame: visBottomDock), "Bottom native Dock must not report visible on right")
    expect(DockLayoutMath.isNativeDockVisible(on: .left, screenFrame: fullScreen, visibleFrame: visLeftDock), "Must detect native Dock on left")
    expect(DockLayoutMath.isNativeDockVisible(on: .right, screenFrame: fullScreen, visibleFrame: visRightDock), "Must detect native Dock on right")

    // Adjacent monitor detection across left & right edges
    let leftMon = NSRect(x: 0, y: 0, width: 1728, height: 1117)
    let rightMon = NSRect(x: 1728, y: 0, width: 2560, height: 1440)
    let allMonitors = [leftMon, rightMon]
    expect(DockLayoutMath.hasAdjacentMonitor(on: .right, targetFrame: leftMon, among: allMonitors), "leftMon must detect neighbor on its right edge")
    expect(!DockLayoutMath.hasAdjacentMonitor(on: .left, targetFrame: leftMon, among: allMonitors), "leftMon must not detect neighbor on its outer left edge")
    expect(DockLayoutMath.hasAdjacentMonitor(on: .left, targetFrame: rightMon, among: allMonitors), "rightMon must detect neighbor on its left edge")
    expect(!DockLayoutMath.hasAdjacentMonitor(on: .right, targetFrame: rightMon, among: allMonitors), "rightMon must not detect neighbor on its outer right edge")

    // Tile wave geometry on Left vs Right vertical edges
    let dummyItem = DockItem(
        id: "test-app",
        label: "Test",
        kind: .finder,
        icon: NSImage(size: NSSize(width: 36, height: 36)),
        isRunning: true,
        isFrontmost: true
    )
    let tile = DockTileView(item: dummyItem, iconSize: 36, tilePadX: 2.5)
    tile.applyWaveState(slotOriginX: 120, slotWidth: 41, magIconSize: 48, liftY: 3.0, edge: .left, rightBarMaxX: 92)
    expect(tile.frame.origin.x == 1 && tile.frame.origin.y == 120, "Left vertical tile must anchor at x=1, y=120")
    expect(tile.liveIconFrameInSuperview.origin.x == 13.0, "Left vertical icon must lift rightward to x = 1 + 9 + 3 = 13")

    tile.applyWaveState(slotOriginX: 120, slotWidth: 41, magIconSize: 48, liftY: 3.0, edge: .right, rightBarMaxX: 92)
    expect(tile.frame.maxX == 91 && tile.frame.origin.y == 120, "Right vertical tile must anchor its right edge at rightBarMaxX - 1 (91)")
    expect(tile.liveIconFrameInSuperview.maxX == 79.0, "Right vertical icon must lift leftward away from right edge (92 - 10 - 3 = 79)")

    for lang in AppLanguage.allCases where lang != .system {
        L10n.overrideLanguageForTesting = lang
        expect(!L10n.positionMenu.isEmpty, "positionMenu empty for \(lang)")
        expect(!L10n.positionSystemAuto.isEmpty, "positionSystemAuto empty for \(lang)")
        expect(!L10n.positionBottom.isEmpty, "positionBottom empty for \(lang)")
        expect(!L10n.positionLeft.isEmpty, "positionLeft empty for \(lang)")
        expect(!L10n.positionRight.isEmpty, "positionRight empty for \(lang)")
    }
    L10n.overrideLanguageForTesting = nil
}

// 19. Mac App Store Build Menu Compliance (Guidelines 2.5.2 & 3.1.1) and App Sandbox Fallback
func testMacAppStoreMenuComplianceAndSandboxFallbackApps() {
    let suiteName = "io.github.fgomsan.MultiScreenDock.masTest.\(UUID().uuidString)"
    if let suite = UserDefaults(suiteName: suiteName) {
        defer { suite.removePersistentDomain(forName: suiteName) }
        let s = DockSettings(defaults: suite)
        expect(s.dockPlistBookmarkData == nil, "dockPlistBookmarkData must default to nil")
        let sampleData = Data([0x42, 0x4D, 0x4B])
        s.dockPlistBookmarkData = sampleData
        expect(s.dockPlistBookmarkData == sampleData, "dockPlistBookmarkData must persist Data")
        s.dockPlistBookmarkData = nil
        expect(s.dockPlistBookmarkData == nil, "dockPlistBookmarkData must clear when set to nil")
    }

    let fallbackApps = DockModelReader.defaultFallbackPersistentApps()
    expect(!fallbackApps.isEmpty, "defaultFallbackPersistentApps must return installed standard macOS apps")
    for app in fallbackApps {
        expect(!app.label.isEmpty, "Fallback app label must not be empty")
        expect(FileManager.default.fileExists(atPath: app.url.path), "Fallback app URL must exist on disk: \(app.url.path)")
    }
    expect(
        FileManager.default.fileExists(atPath: DockModelReader.realUserHomeDirectoryURL.path),
        "realUserHomeDirectoryURL must resolve to an existing directory"
    )

    let appDelegate = AppDelegate()
    defer {
        DockSettings.overrideIsAppStoreBuildForTesting = nil
        DockSettings.overrideIsSandboxedForTesting = nil
    }

    // Standard GitHub / Homebrew build
    DockSettings.overrideIsAppStoreBuildForTesting = false
    DockSettings.overrideIsSandboxedForTesting = false
    let standardMenu = appDelegate.buildFreshSettingsMenu(includeShortcuts: false)
    let standardTitles = Set(standardMenu.items.map { $0.title })
    expect(standardTitles.contains(L10n.checkForUpdates), "Standard build must include Check for Updates")
    expect(standardTitles.contains(L10n.autoCheckUpdates), "Standard build must include Auto Check Updates")
    expect(standardTitles.contains(L10n.buyMeACoffee), "Standard build must include Buy Me a Coffee")
    expect(!standardTitles.contains(L10n.authorizeNativeDockSync), "Non-sandboxed build must not show sandbox import prompt")

    // Mac App Store + App Sandbox build
    DockSettings.overrideIsAppStoreBuildForTesting = true
    DockSettings.overrideIsSandboxedForTesting = true
    let masMenu = appDelegate.buildFreshSettingsMenu(includeShortcuts: false)
    let masTitles = Set(masMenu.items.map { $0.title })
    expect(!masTitles.contains(L10n.checkForUpdates), "MAS build must omit external updater (Guideline 2.5.2)")
    expect(!masTitles.contains(L10n.autoCheckUpdates), "MAS build must omit auto-update toggle (Guideline 2.5.2)")
    expect(!masTitles.contains(L10n.buyMeACoffee), "MAS build must omit external donation link (Guideline 3.1.1)")
    expect(masTitles.contains(L10n.authorizeNativeDockSync), "Sandboxed MAS build must include Import Pinned Apps from macOS Dock")

    for lang in AppLanguage.allCases where lang != .system {
        L10n.overrideLanguageForTesting = lang
        expect(!L10n.authorizeNativeDockSync.isEmpty, "authorizeNativeDockSync empty for \(lang)")
        expect(!L10n.authorizeDockSyncPanelMessage.isEmpty, "authorizeDockSyncPanelMessage empty for \(lang)")
        expect(!L10n.authorizeDockSyncPanelPrompt.isEmpty, "authorizeDockSyncPanelPrompt empty for \(lang)")
        expect(!L10n.openPreferencesWindow.isEmpty, "openPreferencesWindow empty for \(lang)")
        expect(!L10n.preferencesWindowTitle.isEmpty, "preferencesWindowTitle empty for \(lang)")
        expect(!L10n.showSecondaryMenuBar.isEmpty, "showSecondaryMenuBar empty for \(lang)")
        expect(!L10n.prefSectionVisibility.isEmpty, "prefSectionVisibility empty for \(lang)")
        expect(!L10n.prefSectionLayoutAndTheme.isEmpty, "prefSectionLayoutAndTheme empty for \(lang)")
        expect(!L10n.prefSectionDisplays.isEmpty, "prefSectionDisplays empty for \(lang)")
        expect(!L10n.prefSectionNativeIntegration.isEmpty, "prefSectionNativeIntegration empty for \(lang)")
        expect(!L10n.menuBarSwitchApp.isEmpty, "menuBarSwitchApp empty for \(lang)")
        expect(!L10n.menuBarEnableLiveMenus.isEmpty, "menuBarEnableLiveMenus empty for \(lang)")
    }
    L10n.overrideLanguageForTesting = nil
}

// 20. macOS Dock Spacers (spacer-tile and small-spacer-tile) Parsing, Layout & Wave Behavior
func testDockSpacerTilesParsingAndLayout() {
    let finderEntry: [String: Any] = [
        "tile-type": "file-tile",
        "tile-data": [
            "file-label": "Finder",
            "bundle-identifier": "com.apple.finder",
            "file-data": [
                "_CFURLString": "file:///System/Library/CoreServices/Finder.app/",
                "_CFURLStringType": 15
            ]
        ]
    ]
    let smallSpacerWithData: [String: Any] = [
        "tile-type": "small-spacer-tile",
        "tile-data": ["file-label": ""]
    ]
    let regularSpacerNoData: [String: Any] = [
        "tile-type": "spacer-tile"
    ]

    let parsedApps = DockModelReader.parsePersistentApps(from: [finderEntry, smallSpacerWithData, finderEntry, regularSpacerNoData])
    expect(parsedApps.count == 4, "All 4 entries including both spacers must be preserved (got \(parsedApps.count))")
    if parsedApps.count == 4 {
        if case .application = parsedApps[0] {} else { expect(false, "Index 0 must be application") }
        expect(parsedApps[1] == .spacer(isSmall: true), "Index 1 must be small spacer")
        if case .application = parsedApps[2] {} else { expect(false, "Index 2 must be application") }
        expect(parsedApps[3] == .spacer(isSmall: false), "Index 3 must be regular spacer")
    }

    let downloadsURL = URL(fileURLWithPath: "/Applications")
    let dirEntry: [String: Any] = [
        "tile-type": "directory-tile",
        "tile-data": [
            "file-label": "Applications",
            "file-data": [
                "_CFURLString": downloadsURL.absoluteString,
                "_CFURLStringType": 15
            ]
        ]
    ]
    let parsedOthers = DockModelReader.parsePersistentOthers(from: [smallSpacerWithData, dirEntry, regularSpacerNoData])
    expect(parsedOthers.count == 3, "persistent-others spacers must also be preserved (got \(parsedOthers.count))")
    if parsedOthers.count == 3 {
        expect(parsedOthers[0] == .spacer(isSmall: true), "Others index 0 must be small spacer")
        if case .item = parsedOthers[1] {} else { expect(false, "Others index 1 must be item") }
        expect(parsedOthers[2] == .spacer(isSmall: false), "Others index 2 must be regular spacer")
    }

    let dummy = NSImage()
    let itemsWithSmallSpacer: [DockItem] = [
        DockItem(id: "app-0", label: "Finder", kind: .finder, icon: dummy, isRunning: true, isFrontmost: false),
        DockItem(id: "sp-small", label: "", kind: .spacer(isSmall: true), icon: dummy, isRunning: false, isFrontmost: false),
        DockItem(id: "app-1", label: "Finder", kind: .finder, icon: dummy, isRunning: false, isFrontmost: false),
        DockItem(id: "sep", label: "", kind: .separator, icon: dummy, isRunning: false, isFrontmost: false),
        DockItem(id: "trash", label: "Trash", kind: .trash(isFull: false), icon: dummy, isRunning: false, isFrontmost: false)
    ]
    let itemsWithoutSpacer = itemsWithSmallSpacer.filter {
        if case .spacer = $0.kind { return false }
        return true
    }
    let iconSize: CGFloat = 48
    let widthWithSmall = DockLayoutMath.barSize(for: itemsWithSmallSpacer, iconSize: iconSize).width
    let widthWithout = DockLayoutMath.barSize(for: itemsWithoutSpacer, iconSize: iconSize).width
    let pg = DockLayoutMath.tilePadAndGap(for: iconSize)
    let smallW = DockLayoutMath.spacerWidth(isSmall: true, baseIconSize: iconSize, pad: pg.pad)
    let regularW = DockLayoutMath.spacerWidth(isSmall: false, baseIconSize: iconSize, pad: pg.pad)
    expect(regularW == iconSize + pg.pad * 2, "Regular spacer must match full tile width")
    expect(smallW > 0 && smallW < regularW, "Small spacer width (\(smallW)) must be positive and narrower than regular spacer (\(regularW))")
    expect(abs((widthWithSmall - widthWithout) - (smallW + pg.gap)) < 0.01, "Small spacer must increase bar width by spacerWidth + gap")

    let waveSlots: [DockLayoutMath.WaveSlotInput] = itemsWithSmallSpacer.map { item in
        switch item.kind {
        case .separator: return .init(kind: .separator)
        case .spacer(let isSmall): return .init(kind: .spacer(isSmall: isSmall))
        case .finder, .application, .directoryOrFile, .trash: return .init(kind: .tile)
        }
    }
    let rest = DockLayoutMath.computeWaveLayout(
        slots: waveSlots,
        baseIconSize: iconSize,
        containerWidth: widthWithSmall + 116,
        cursorXInContainer: nil,
        envelope: 0
    )
    expect(abs(rest.barWidth - widthWithSmall) < 0.01, "Wave rest width with spacers must equal DockLayoutMath.barSize")
    let spacerCenter = rest.barOriginXInContainer + rest.slots[1].tileOriginX + rest.slots[1].slotWidth * 0.5
    let hoverOverSpacer = DockLayoutMath.computeWaveLayout(
        slots: waveSlots,
        baseIconSize: iconSize,
        containerWidth: widthWithSmall + 116,
        cursorXInContainer: spacerCenter,
        envelope: 1.0
    )
    expect(hoverOverSpacer.hoveredSlotIndex == nil, "Hovering center of spacer must not select a hovered tile")

    let sigSmall = DockLayoutMath.structuralSignature(for: itemsWithSmallSpacer)
    let itemsWithRegularSpacer = itemsWithSmallSpacer.map {
        $0.id == "sp-small"
            ? DockItem(id: "sp-small", label: "", kind: .spacer(isSmall: false), icon: dummy, isRunning: false, isFrontmost: false)
            : $0
    }
    expect(sigSmall != DockLayoutMath.structuralSignature(for: itemsWithRegularSpacer), "structuralSignature must distinguish small vs regular spacer")
}

// 21. Secondary Menu Bar Geometry & Persistent Preferences Window Integration (v1.6.0)
func testSecondaryMenuBarGeometryAndPreferencesWindowIntegration() {
    let suiteName = "io.github.fgomsan.MultiScreenDock.tests.secmenubar.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let settings = DockSettings(defaults: defaults)
    expect(settings.showSecondaryMenuBar == false, "showSecondaryMenuBar should default to false")
    var changeCount = 0
    settings.onChange = { changeCount += 1 }
    settings.showSecondaryMenuBar = true
    expect(settings.showSecondaryMenuBar == true, "showSecondaryMenuBar should persist true")
    expect(changeCount == 1, "Toggling showSecondaryMenuBar should fire onChange")

    let screenFrame = NSRect(x: 2560, y: 0, width: 2560, height: 1440)
    let barFrame = SecondaryMenuBarLayoutMath.menuBarFrame(screenFrame: screenFrame, height: 28)
    expect(barFrame.minX == 2560, "Menu bar minX must match screenFrame.minX")
    expect(barFrame.width == 2560, "Menu bar width must match screenFrame.width")
    expect(barFrame.height == 28, "Menu bar height must be 28")
    expect(barFrame.maxY == 1440, "Menu bar maxY must sit flush with top of screenFrame")

    let clampedSmall = SecondaryMenuBarLayoutMath.menuBarFrame(screenFrame: screenFrame, height: 10)
    expect(clampedSmall.height == 22, "Menu bar height must clamp to minimum 22 pt")
    let clampedLarge = SecondaryMenuBarLayoutMath.menuBarFrame(screenFrame: screenFrame, height: 80)
    expect(clampedLarge.height == 44, "Menu bar height must clamp to maximum 44 pt")

    let visibleWithNativeMenuBar = NSRect(x: 2560, y: 0, width: 2560, height: 1415)
    expect(
        SecondaryMenuBarLayoutMath.isNativeTopMenuBarVisible(screenFrame: screenFrame, visibleFrame: visibleWithNativeMenuBar),
        "25 pt top inset should be detected as native top menu bar visible"
    )
    expect(
        !SecondaryMenuBarLayoutMath.isNativeTopMenuBarVisible(screenFrame: screenFrame, visibleFrame: screenFrame),
        "0 pt top inset should be detected as no native top menu bar"
    )

    let appDelegate = AppDelegate()
    let menu = appDelegate.buildFreshSettingsMenu(includeShortcuts: true)
    let titles = Set(menu.items.map { $0.title })
    expect(titles.contains(L10n.openPreferencesWindow), "Menu must include Preferences… item")
    expect(titles.contains(L10n.showSecondaryMenuBar), "Menu must include Show Top Menu Bar on Extra Displays item")
}

// 22. v1.6.1 Adversarial Audit Hardening: Updater Security, Window Space Reservation (Issue #8), Notch & Silent Bookmark
func testV161AuditHardeningAndWindowSpaceReservation() {
    // 1. Trusted release host, asset naming, and ZIP traversal checks
    expect(UpdateChecker.isTrustedReleaseURL(URL(string: "https://github.com/fgomsan/MultiScreenDock/releases/download/v1.6.1/MultiScreenDock-v1.6.1-macOS.zip")!), "github.com HTTPS must be trusted")
    expect(UpdateChecker.isTrustedReleaseURL(URL(string: "https://objects.githubusercontent.com/github-production-release-asset/foo.zip")!), "githubusercontent.com HTTPS must be trusted")
    expect(!UpdateChecker.isTrustedReleaseURL(URL(string: "http://github.com/fgomsan/MultiScreenDock/releases")!), "HTTP github.com must be rejected")
    expect(!UpdateChecker.isTrustedReleaseURL(URL(string: "https://github.com.evil.example/MultiScreenDock.zip")!), "Lookalike host must be rejected")
    expect(!UpdateChecker.isTrustedReleaseURL(URL(string: "https://attacker.example/MultiScreenDock.zip")!), "Unrelated HTTPS host must be rejected")

    expect(UpdateChecker.isExpectedReleaseAssetName("MultiScreenDock-v1.6.1-macOS.zip"), "Expected release zip name must match")
    expect(!UpdateChecker.isExpectedReleaseAssetName("checksums.zip"), "Non-app zip asset must be rejected")
    expect(!UpdateChecker.isExpectedReleaseAssetName("MultiScreenDock-v1.6.1.dmg"), "Non-zip asset must be rejected")

    expect(UpdateChecker.areZipEntryPathsSafe(["MultiScreenDock.app/", "MultiScreenDock.app/Contents/Info.plist"]), "Safe ZIP paths must pass")
    expect(!UpdateChecker.areZipEntryPathsSafe(["../evil.app/Contents/MacOS/x"]), "Relative parent traversal must be rejected")
    expect(!UpdateChecker.areZipEntryPathsSafe(["/Applications/MultiScreenDock.app"]), "Absolute ZIP path must be rejected")
    expect(!UpdateChecker.areZipEntryPathsSafe([]), "Empty ZIP entry list must be rejected")

    // 2. Adversarial TeamIdentifier spoofing regression test (ad-hoc signed bundle with spoofed executable name)
    let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("msd-adv-test-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }
    let fakeApp = tmpDir.appendingPathComponent("MultiScreenDock.app", isDirectory: true)
    let fakeMacOS = fakeApp.appendingPathComponent("Contents/MacOS", isDirectory: true)
    let spoofedExecName = "MultiScreenDock-TeamIdentifier=G387RJ72S5"
    do {
        try FileManager.default.createDirectory(at: fakeMacOS, withIntermediateDirectories: true)
        let execURL = fakeMacOS.appendingPathComponent(spoofedExecName)
        try "#!/bin/sh\nexit 0\n".write(to: execURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execURL.path)
        let infoPlist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
          <key>CFBundleIdentifier</key><string>io.github.fgomsan.MultiScreenDock</string>
          <key>CFBundleExecutable</key><string>\(spoofedExecName)</string>
          <key>CFBundleShortVersionString</key><string>9.9.9</string>
        </dict></plist>
        """
        try infoPlist.write(to: fakeApp.appendingPathComponent("Contents/Info.plist"), atomically: true, encoding: .utf8)
        _ = try UpdateChecker.runProcess(executable: "/usr/bin/codesign", arguments: ["--force", "--sign", "-", fakeApp.path])
        var rejected = false
        do {
            try UpdateChecker.verifySignedBundle(at: fakeApp, expectedVersion: "1.6.1", requireGatekeeper: false)
        } catch {
            rejected = true
        }
        expect(rejected, "Ad-hoc bundle spoofing TeamIdentifier in executable name MUST be rejected by verifySignedBundle")
    } catch {
        expect(false, "Adversarial fixture setup failed: \(error)")
    }

    // 3. Silent bookmark refresh must not fire onChange (prevents swift_once deadlock)
    let suiteName = "io.github.fgomsan.MultiScreenDock.tests.v161.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let s = DockSettings(defaults: defaults)
    var onChangeCalls = 0
    s.onChange = { onChangeCalls += 1 }
    let sampleBookmark = Data([0x01, 0x02, 0x03, 0x04])
    s.saveRefreshedBookmarkSilently(sampleBookmark)
    expect(s.dockPlistBookmarkData == sampleBookmark, "Silent bookmark save must persist data")
    expect(onChangeCalls == 0, "Silent bookmark save must NOT trigger onChange")

    // 4. AX shortcut modifier formatting
    expect(LiveAppMenuIntrospector.formatShortcut(cmdChar: "S", modifiersMask: 0) == "⌘S", "Default modifier must be ⌘")
    expect(LiveAppMenuIntrospector.formatShortcut(cmdChar: "S", modifiersMask: 0x01) == "⇧⌘S", "Shift+Cmd must format as ⇧⌘S")
    expect(LiveAppMenuIntrospector.formatShortcut(cmdChar: "I", modifiersMask: 0x02) == "⌥⌘I", "Option+Cmd must format as ⌥⌘I")
    expect(LiveAppMenuIntrospector.formatShortcut(cmdChar: "A", modifiersMask: 0x05) == "⌃⇧⌘A", "Ctrl+Shift+Cmd must format as ⌃⇧⌘A")
    expect(LiveAppMenuIntrospector.formatShortcut(cmdChar: "Q", modifiersMask: 0x08) == "Q", "NoCommand bit (0x08) must omit ⌘")

    // 5. Notch-aware secondary menu bar spans
    let notchScreen = NSRect(x: 0, y: 0, width: 1728, height: 1117)
    let notchBar = SecondaryMenuBarLayoutMath.menuBarFrame(screenFrame: notchScreen, height: 28, safeAreaTopInset: 37)
    expect(notchBar.height == 37, "Menu bar height must expand to 37 pt safeAreaTopInset on notched displays")
    let spans = SecondaryMenuBarLayoutMath.usableTopSpans(screenFrame: notchScreen, safeAreaTopInset: 37, auxiliaryLeftWidth: 740, auxiliaryRightWidth: 740)
    expect(spans.leftMaxX == 740 && spans.rightMinX == 988, "Notch usableTopSpans must reserve central camera gap")

    // 6. Issue #8 Window Space Reservation math across Bottom, Left, and Right edges
    let secScreen = NSRect(x: 2560, y: 0, width: 2560, height: 1440)
    let secVisible = NSRect(x: 2560, y: 0, width: 2560, height: 1412)
    let maxWin = NSRect(x: 2560, y: 0, width: 2560, height: 1412)
    let clampedBottom = DockWindowSpaceMath.clampedWindowRect(windowAppKitRect: maxWin, screenFrame: secScreen, visibleFrame: secVisible, dockThickness: 58, edge: .bottom, margin: 6)
    expect(clampedBottom != nil, "Maximized window extending under bottom Dock must be clamped")
    if let cb = clampedBottom {
        expect(abs(cb.minY - 68) < 0.01, "Clamped bottom window minY must equal dockThickness(58)+margin(6)+4 = 68 (got \(cb.minY))")
        expect(abs(cb.maxY - maxWin.maxY) < 1.0, "Clamped bottom window top edge must remain unchanged")
    }
    let smallWin = NSRect(x: 2700, y: 10, width: 800, height: 500)
    expect(
        DockWindowSpaceMath.clampedWindowRect(windowAppKitRect: smallWin, screenFrame: secScreen, visibleFrame: secVisible, dockThickness: 58, edge: .bottom, margin: 6) == nil,
        "Small non-maximized window (<55% screen height) must not be forcibly resized"
    )
    let clearWin = NSRect(x: 2560, y: 80, width: 2560, height: 1300)
    expect(
        DockWindowSpaceMath.clampedWindowRect(windowAppKitRect: clearWin, screenFrame: secScreen, visibleFrame: secVisible, dockThickness: 58, edge: .bottom, margin: 6) == nil,
        "Window already clearing the bottom Dock must not be modified"
    )
    let clampedLeft = DockWindowSpaceMath.clampedWindowRect(windowAppKitRect: maxWin, screenFrame: secScreen, visibleFrame: secVisible, dockThickness: 58, edge: .left, margin: 6)
    expect(clampedLeft != nil && abs(clampedLeft!.minX - 2628) < 0.01, "Maximized window under left Dock must shift right by 68 pt")
    let clampedRight = DockWindowSpaceMath.clampedWindowRect(windowAppKitRect: maxWin, screenFrame: secScreen, visibleFrame: secVisible, dockThickness: 58, edge: .right, margin: 6)
    expect(clampedRight != nil && abs(clampedRight!.maxX - (2560 + 2560 - 68)) < 0.01, "Maximized window under right Dock must trim right edge by 68 pt")

    // 7. Localization completeness for new v1.6.1 strings
    for lang in AppLanguage.allCases where lang != .system {
        L10n.overrideLanguageForTesting = lang
        expect(!L10n.reserveDockSpaceForWindows.isEmpty, "reserveDockSpaceForWindows empty for \(lang)")
        expect(!L10n.menuBarMoreItems.isEmpty, "menuBarMoreItems empty for \(lang)")
    }
    L10n.overrideLanguageForTesting = nil
}

// 23. Issue #9 Regression Tests: Zero-bleed Click-Through, Fitts Bezel Mapping, Idempotent Clamping (All 3 Edges) & Safe Settlement
func testIssue9ClickThroughAndNoShrinkingLoop() {
    // 1. Click-through & Fitts's Law bezel mapping across Left, Right, and Bottom edges
    let leftBarFrame = NSRect(x: 0, y: 100, width: 56, height: 600)
    let magnifiedFinder = NSRect(x: 10, y: 630, width: 64, height: 64) // protrudes to x=74 while hovering Finder

    expect(
        DockLayoutMath.isPointInsideInteractiveDock(
            pointInSliding: NSPoint(x: 28, y: 400),
            barFrame: leftBarFrame,
            magnifiedIconFrames: [],
            edge: .left,
            edgeMargin: 6,
            isWaveActive: false
        ),
        "Pointer inside visible Left Dock capsule must be interactive"
    )

    // Physical left-edge bezel strip maps straight onto bar centerline for Fitts's Law icon clicks
    let leftBezelMapped = DockLayoutMath.mappedHitPointForBezel(
        pointInSliding: NSPoint(x: -4, y: 400),
        barFrame: leftBarFrame,
        edge: .left,
        edgeMargin: 6
    )
    expect(
        leftBezelMapped != nil && leftBarFrame.contains(leftBezelMapped!) && abs(leftBezelMapped!.y - 400) < 0.01,
        "Left bezel margin must map onto bar centerline preserving Y so hitTest hits the exact Dock tile"
    )

    // Adjacent window's red Close button / sidebar inside 40pt transparent headroom (x=70, y=650) when idle -> MUST pass through
    expect(
        DockLayoutMath.mappedHitPointForBezel(pointInSliding: NSPoint(x: 70, y: 650), barFrame: leftBarFrame, edge: .left, edgeMargin: 6) == nil,
        "Desktop-facing headroom beside Left Dock must NEVER map into barFrame"
    )
    expect(
        !DockLayoutMath.isPointInsideInteractiveDock(
            pointInSliding: NSPoint(x: 70, y: 650),
            barFrame: leftBarFrame,
            magnifiedIconFrames: [magnifiedFinder],
            edge: .left,
            edgeMargin: 6,
            isWaveActive: false
        ),
        "Transparent 40pt headroom beside idle Left Dock must pass through to underlying window"
    )
    // Directly over actively magnified Finder icon when wave IS active -> interactive; above it -> pass through
    expect(
        DockLayoutMath.isPointInsideInteractiveDock(
            pointInSliding: NSPoint(x: 70, y: 650),
            barFrame: leftBarFrame,
            magnifiedIconFrames: [magnifiedFinder],
            edge: .left,
            edgeMargin: 6,
            isWaveActive: true
        ),
        "Pointer directly on actively magnified icon must remain clickable while wave is active"
    )
    expect(
        !DockLayoutMath.isPointInsideInteractiveDock(
            pointInSliding: NSPoint(x: 70, y: 710),
            barFrame: leftBarFrame,
            magnifiedIconFrames: [magnifiedFinder],
            edge: .left,
            edgeMargin: 6,
            isWaveActive: true
        ),
        "Point above magnified icon in side headroom must pass through even while wave is active"
    )

    // Right edge (bar sits at x = 40..96 in slidingContainer; bezel margin is x = 96..102; desktop headroom is x = 0..40)
    let rightBarFrame = NSRect(x: 40, y: 100, width: 56, height: 600)
    let rightBezelMapped = DockLayoutMath.mappedHitPointForBezel(
        pointInSliding: NSPoint(x: 101, y: 350),
        barFrame: rightBarFrame,
        edge: .right,
        edgeMargin: 6
    )
    expect(
        rightBezelMapped != nil && rightBarFrame.contains(rightBezelMapped!) && abs(rightBezelMapped!.y - 350) < 0.01,
        "Right bezel margin (x=101) must map onto bar centerline so Fitts's Law clicking works on Right edge"
    )
    expect(
        !DockLayoutMath.isPointInsideInteractiveDock(
            pointInSliding: NSPoint(x: 20, y: 350),
            barFrame: rightBarFrame,
            magnifiedIconFrames: [],
            edge: .right,
            edgeMargin: 6,
            isWaveActive: false
        ),
        "Desktop-facing headroom to the left of idle Right Dock (x=20) must pass clicks through"
    )

    // Bottom edge headroom + Fitts's Law bottom bezel check
    let bottomBarFrame = NSRect(x: 200, y: 0, width: 600, height: 56)
    expect(
        !DockLayoutMath.isPointInsideInteractiveDock(
            pointInSliding: NSPoint(x: 300, y: 70),
            barFrame: bottomBarFrame,
            magnifiedIconFrames: [],
            edge: .bottom,
            edgeMargin: 6,
            isWaveActive: false
        ),
        "Transparent topHeadroom above idle Bottom Dock must pass clicks through"
    )
    let bottomBezelMapped = DockLayoutMath.mappedHitPointForBezel(
        pointInSliding: NSPoint(x: 300, y: -4),
        barFrame: bottomBarFrame,
        edge: .bottom,
        edgeMargin: 6
    )
    expect(
        bottomBezelMapped != nil && bottomBarFrame.contains(bottomBezelMapped!) && abs(bottomBezelMapped!.x - 300) < 0.01,
        "Bottom screen-edge bezel gap must map onto bar centerline preserving X for Fitts's Law clicking"
    )

    // 2. Idempotent 10-tick clamping across Left, Right, and Bottom edges (including displaced secondary display)
    let display = NSRect(x: -1280, y: 120, width: 1280, height: 720)
    let visible = NSRect(x: -1280, y: 120, width: 1280, height: 695)
    let clearance: CGFloat = 52 + 6 + 4 // 62

    // 2a. Left edge: simulate stubborn Chrome rejecting AXPosition for 10 ticks
    var simLeft = NSRect(x: -1280, y: 120, width: 1280, height: 695)
    let expectedLeftW: CGFloat = 1280 - clearance // 1218
    for tick in 1...10 {
        let clamped = DockWindowSpaceMath.clampedWindowRect(
            windowAppKitRect: simLeft, screenFrame: display, visibleFrame: visible, dockThickness: 52, edge: .left, margin: 6
        )
        expect(clamped != nil, "Left tick \(tick): intruding window must propose move")
        if let c = clamped {
            expect(abs(c.width - expectedLeftW) < 0.01, "Left tick \(tick): width must stay idempotent at \(expectedLeftW) (got \(c.width))")
            expect(abs(c.origin.x - (-1280 + clearance)) < 0.01, "Left tick \(tick): origin.x must stay at \(-1280 + clearance)")
            simLeft.size.width = c.width // simulate rejected AXPosition
        }
    }
    expect(abs(simLeft.width - expectedLeftW) < 0.01, "Left: 10 ticks with rejected AXPosition must never shrink below \(expectedLeftW)")

    // 2b. Right edge: maximized 10-tick idempotency + wide offset window MUST NOT teleport left to screen.minX
    var simRight = NSRect(x: -1280, y: 120, width: 1280, height: 695)
    for tick in 1...10 {
        let clamped = DockWindowSpaceMath.clampedWindowRect(
            windowAppKitRect: simRight, screenFrame: display, visibleFrame: visible, dockThickness: 52, edge: .right, margin: 6
        )
        if tick == 1 {
            expect(clamped != nil && abs(clamped!.width - expectedLeftW) < 0.01 && abs(clamped!.origin.x - (-1280)) < 0.01,
                   "Right tick 1: maximized window must trim cleanly to width \(expectedLeftW)")
            if let c = clamped { simRight = c }
        } else {
            expect(clamped == nil, "Right tick \(tick): already-cleared window must return nil")
        }
    }
    let wideOffsetRight = NSRect(x: 200, y: 0, width: 1400, height: 800)
    let rightScreen = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let clampedOffsetRight = DockWindowSpaceMath.clampedWindowRect(
        windowAppKitRect: wideOffsetRight, screenFrame: rightScreen, visibleFrame: rightScreen, dockThickness: 58, edge: .right, margin: 6
    )
    expect(
        clampedOffsetRight != nil
            && abs(clampedOffsetRight!.origin.x - 200) < 0.01
            && abs(clampedOffsetRight!.maxX - (1440 - 68)) < 0.01,
        "Right edge: wide offset window (x=200, w=1400) must stay anchored at x=200 and trim right edge without teleporting to x=0"
    )

    // 2c. Bottom edge: 10-tick idempotency with rejected origin.y
    var simBottom = NSRect(x: -1280, y: 120, width: 1280, height: 695)
    let expectedBottomH: CGFloat = 695 - clearance // 633
    for tick in 1...10 {
        let clamped = DockWindowSpaceMath.clampedWindowRect(
            windowAppKitRect: simBottom, screenFrame: display, visibleFrame: visible, dockThickness: 52, edge: .bottom, margin: 6
        )
        expect(clamped != nil, "Bottom tick \(tick): intruding window must propose clamp")
        if let c = clamped {
            expect(abs(c.height - expectedBottomH) < 0.01, "Bottom tick \(tick): height must stay idempotent at \(expectedBottomH) (got \(c.height))")
            simBottom.size.height = c.height // simulate rejected origin move
        }
    }
    expect(abs(simBottom.height - expectedBottomH) < 0.01, "Bottom: 10 ticks must never shrink below \(expectedBottomH)")

    // 3. Non-maximized large window (70% width) overlapping Left Dock shifts cleanly without shrinking
    let wideNonMax = NSRect(x: -1280, y: 120, width: 900, height: 695)
    let shiftedLeft = DockWindowSpaceMath.clampedWindowRect(
        windowAppKitRect: wideNonMax, screenFrame: display, visibleFrame: visible, dockThickness: 52, edge: .left, margin: 6
    )
    expect(
        shiftedLeft != nil && abs(shiftedLeft!.origin.x - (-1280 + clearance)) < 0.01 && abs(shiftedLeft!.width - 900) < 0.01,
        "70%-wide window behind Left Dock must shift right preserving width=900"
    )

    // 4. Safe post-write verification: rejects stuck origin, 4-10px micro-nudge, and off-screen overflow across all 3 edges
    let screen0 = NSRect(x: 0, y: 0, width: 1280, height: 720)
    let targetLeft = NSRect(x: 62, y: 0, width: 1218, height: 695)
    expect(!DockWindowSpaceMath.didWindowSettleSafely(after: NSRect(x: 0, y: 0, width: 1218, height: 695), target: targetLeft, screenFrame: screen0, edge: .left),
           "Stuck origin.x=0 must fail verification")
    expect(!DockWindowSpaceMath.didWindowSettleSafely(after: NSRect(x: 10, y: 0, width: 1218, height: 695), target: targetLeft, screenFrame: screen0, edge: .left),
           "10px partial micro-nudge must fail verification (no 4px false positive)")
    expect(!DockWindowSpaceMath.didWindowSettleSafely(after: NSRect(x: 62, y: 0, width: 1280, height: 695), target: targetLeft, screenFrame: screen0, edge: .left),
           "Rejected shrink + accepted move spilling off right edge (maxX=1342 > 1280) must fail verification")
    expect(DockWindowSpaceMath.didWindowSettleSafely(after: targetLeft, target: targetLeft, screenFrame: screen0, edge: .left),
           "Cleanly settled Left window must pass verification")

    let targetRight = NSRect(x: 0, y: 0, width: 1218, height: 695)
    expect(!DockWindowSpaceMath.didWindowSettleSafely(after: NSRect(x: -40, y: 0, width: 1258, height: 695), target: targetRight, screenFrame: screen0, edge: .right),
           "Right window spilling off left edge (minX=-40) must fail verification")
    expect(DockWindowSpaceMath.didWindowSettleSafely(after: targetRight, target: targetRight, screenFrame: screen0, edge: .right),
           "Cleanly settled Right window must pass verification")

    let targetBottom = NSRect(x: 0, y: 62, width: 1280, height: 633)
    expect(!DockWindowSpaceMath.didWindowSettleSafely(after: NSRect(x: 0, y: 12, width: 1280, height: 633), target: targetBottom, screenFrame: screen0, edge: .bottom),
           "Bottom window stopping short at y=12 must fail verification")
    expect(!DockWindowSpaceMath.didWindowSettleSafely(after: NSRect(x: 0, y: 62, width: 1280, height: 700), target: targetBottom, screenFrame: screen0, edge: .bottom),
           "Bottom window spilling above screen maxY (762 > 720) must fail verification")
    expect(DockWindowSpaceMath.didWindowSettleSafely(after: targetBottom, target: targetBottom, screenFrame: screen0, edge: .bottom),
           "Cleanly settled Bottom window must pass verification")

    // 5. Tight-when-idle DockBarPanel frame: zero overlap with clamped windows AND 0.0 pt capsule shift on expand across all 3 edges
    let testBarSize = NSSize(width: 500, height: 56)
    let testMargin: CGFloat = 6
    let testScreen = NSRect(x: 100, y: 50, width: 1920, height: 1080)
    for edge in [DockScreenEdge.bottom, .left, .right] {
        let tight = DockLayoutMath.panelWindowFrame(screenFrame: testScreen, barSize: testBarSize, edge: edge, margin: testMargin, topHeadroom: 3, sideHeadroom: 4)
        let expanded = DockLayoutMath.panelWindowFrame(screenFrame: testScreen, barSize: testBarSize, edge: edge, margin: testMargin, topHeadroom: 40, sideHeadroom: 58)
        let clamped = DockWindowSpaceMath.clampedWindowRect(
            windowAppKitRect: testScreen, screenFrame: testScreen, visibleFrame: testScreen, dockThickness: testBarSize.height, edge: edge, margin: testMargin
        )
        expect(clamped != nil, "panelWindowFrame test: maximized window must clamp on \(edge)")
        if let cw = clamped {
            let inter = tight.intersection(cw)
            expect(inter.isNull || inter.width <= 0 || inter.height <= 0,
                   "Tight idle Dock window on \(edge) must have ZERO overlap with clamped adjacent window (inter=\(inter))")
        }
        // Verify glass capsule screen rect is 100% invariant between tight (3/4) and expanded (40/58)
        switch edge {
        case .bottom:
            let tightCapsuleMinY = tight.minY + testMargin
            let expCapsuleMinY = expanded.minY + testMargin
            let tightCapsuleCenterX = tight.midX
            let expCapsuleCenterX = expanded.midX
            expect(abs(tightCapsuleMinY - expCapsuleMinY) < 0.01 && abs(tightCapsuleCenterX - expCapsuleCenterX) < 0.01,
                   "Bottom glass capsule must stay at identical screen coordinates on expand")
        case .left:
            let tightCapsuleMinX = tight.minX + testMargin
            let expCapsuleMinX = expanded.minX + testMargin
            expect(abs(tightCapsuleMinX - expCapsuleMinX) < 0.01 && abs(tight.midY - expanded.midY) < 0.01,
                   "Left glass capsule must stay at identical screen coordinates on expand")
        case .right:
            let tightCapsuleMinX = tight.minX + 3
            let expCapsuleMinX = expanded.minX + 40
            expect(abs(tightCapsuleMinX - expCapsuleMinX) < 0.01 && abs(tight.midY - expanded.midY) < 0.01,
                   "Right glass capsule must stay at identical screen coordinates on expand")
        }
    }

    // 6. Finder drag-and-drop regression test: NSImageView inside DockTileView MUST NOT hijack NSFilenamesPboardType
    let tmpDownloads = FileManager.default.temporaryDirectory.appendingPathComponent("msd-drag-test-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tmpDownloads) }
    try? FileManager.default.createDirectory(at: tmpDownloads, withIntermediateDirectories: true)

    let downloadsItem = DockItem(
        id: "test-downloads",
        label: "Downloads",
        kind: .directoryOrFile(url: tmpDownloads, isDirectory: true),
        icon: NSImage(size: NSSize(width: 48, height: 48)),
        isRunning: false,
        isFrontmost: false
    )
    let trashItem = DockItem(
        id: "test-trash",
        label: "Trash",
        kind: .trash(isFull: false),
        icon: NSImage(size: NSSize(width: 48, height: 48)),
        isRunning: false,
        isFrontmost: false
    )
    for tile in [DockTileView(item: downloadsItem, iconSize: 48), DockTileView(item: trashItem, iconSize: 48)] {
        expect(tile.registeredDraggedTypes.contains(.fileURL), "DockTileView must register .fileURL")
        expect(tile.registeredDraggedTypes.contains(NSPasteboard.PasteboardType("NSFilenamesPboardType")),
               "DockTileView must register NSFilenamesPboardType")
        for sub in tile.subviews {
            expect(sub.registeredDraggedTypes.isEmpty,
                   "Internal NSImageView subview MUST unregister dragged types so CoreDrag reaches DockTileView (got \(sub.registeredDraggedTypes))")
        }
        let centerHit = tile.hitTest(NSPoint(x: tile.frame.midX, y: tile.frame.midY))
        expect(centerHit === tile, "DockTileView.hitTest must return DockTileView itself, never NSImageView")
    }

    // Verify extractDraggedFileURLs handles both modern .fileURL and legacy NSFilenamesPboardType pasteboards
    let sampleFile = tmpDownloads.appendingPathComponent("sample.txt")
    try? "hello".write(to: sampleFile, atomically: true, encoding: .utf8)
    let pbModern = NSPasteboard.withUniqueName()
    pbModern.writeObjects([sampleFile as NSURL])
    expect(DockTileView.extractDraggedFileURLs(from: pbModern).first?.standardizedFileURL == sampleFile.standardizedFileURL,
           "extractDraggedFileURLs must decode modern .fileURL pasteboard")
    pbModern.releaseGlobally()

    let pbLegacy = NSPasteboard.withUniqueName()
    let legacyType = NSPasteboard.PasteboardType("NSFilenamesPboardType")
    pbLegacy.declareTypes([legacyType], owner: nil)
    pbLegacy.setPropertyList([sampleFile.path], forType: legacyType)
    expect(DockTileView.extractDraggedFileURLs(from: pbLegacy).first?.standardizedFileURL == sampleFile.standardizedFileURL,
           "extractDraggedFileURLs must decode legacy NSFilenamesPboardType pasteboard")
    pbLegacy.releaseGlobally()
}

// 24. Per-display Dock position (v1.7.0): Global / Bottom / Left / Right per monitor + twin disambiguation + heterogeneous clamping + 8-language L10n
func testV170PerDisplayDockPosition() {
    defer { L10n.overrideLanguageForTesting = nil }

    // 1. Exhaustive resolution matrix: nil override follows global; explicit override always wins
    for nativeEdge in DockScreenEdge.allCases {
        expect(
            DockSettings.resolveDockEdge(overrideEdge: nil, globalPosition: .system, nativeEdge: nativeEdge) == nativeEdge,
            "Nil override + .system must follow native edge \(nativeEdge)"
        )
        expect(
            DockSettings.resolveDockEdge(overrideEdge: nil, globalPosition: .bottom, nativeEdge: nativeEdge) == .bottom,
            "Nil override + .bottom must resolve to .bottom"
        )
        expect(
            DockSettings.resolveDockEdge(overrideEdge: nil, globalPosition: .left, nativeEdge: nativeEdge) == .left,
            "Nil override + .left must resolve to .left"
        )
        expect(
            DockSettings.resolveDockEdge(overrideEdge: nil, globalPosition: .right, nativeEdge: nativeEdge) == .right,
            "Nil override + .right must resolve to .right"
        )
        for explicitOverride in DockScreenEdge.allCases {
            for globalPref in DockPositionPreference.allCases {
                expect(
                    DockSettings.resolveDockEdge(overrideEdge: explicitOverride, globalPosition: globalPref, nativeEdge: nativeEdge) == explicitOverride,
                    "Explicit per-display override \(explicitOverride) must always beat global \(globalPref) and native \(nativeEdge)"
                )
            }
        }
    }

    // 2. Isolated UserDefaults suite persistence + twin-monitor independent slots + onChange callback
    let suiteName = "io.github.fgomsan.MultiScreenDock.tests.perScreenPos.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let settings = DockSettings(defaults: defaults)
    expect(settings.perScreenDockPositions.isEmpty, "Fresh suite must start with zero per-display position overrides")

    var changeCount = 0
    settings.onChange = { changeCount += 1 }
    settings.perScreenDockPositions = [
        "uuid:ARZOPA@slot:1": DockScreenEdge.left.rawValue,
        "uuid:ARZOPA@slot:2": DockScreenEdge.right.rawValue,
        "uuid:LG@slot:1": DockScreenEdge.bottom.rawValue
    ]
    expect(changeCount == 1, "Updating perScreenDockPositions must trigger onChange")

    // Verify reload across fresh DockSettings instance backed by the same suite
    let reloaded = DockSettings(defaults: defaults)
    expect(reloaded.perScreenDockPositions["uuid:ARZOPA@slot:1"] == "left", "Twin monitor slot 1 must persist .left")
    expect(reloaded.perScreenDockPositions["uuid:ARZOPA@slot:2"] == "right", "Twin monitor slot 2 must persist .right")
    expect(reloaded.perScreenDockPositions["uuid:LG@slot:1"] == "bottom", "Upper monitor slot 1 must persist .bottom")

    // Live NSScreen round-trip (works on headless 0-screen CI and real multi-monitor Macs)
    let liveScreens = NSScreen.screens
    if let firstScreen = liveScreens.first {
        settings.dockPosition = .bottom
        expect(settings.dockPositionOverride(for: firstScreen, among: liveScreens) == nil, "Unconfigured live screen must return nil override")
        expect(settings.effectiveDockEdge(for: firstScreen, among: liveScreens, nativeEdgeOverride: .right) == .bottom,
               "Unconfigured live screen must follow global .bottom")

        settings.setDockPositionOverride(.left, for: firstScreen, among: liveScreens)
        expect(settings.dockPositionOverride(for: firstScreen, among: liveScreens) == .left,
               "setDockPositionOverride(.left) must persist for live screen")
        expect(settings.effectiveDockEdge(for: firstScreen, among: liveScreens, nativeEdgeOverride: .bottom) == .left,
               "effectiveDockEdge(for:) must return .left override even when global is .bottom")

        settings.setDockPositionOverride(.right, for: firstScreen, among: liveScreens)
        expect(settings.effectiveDockEdge(for: firstScreen, among: liveScreens, nativeEdgeOverride: .bottom) == .right,
               "setDockPositionOverride(.right) must overwrite previous override cleanly")

        settings.setDockPositionOverride(nil, for: firstScreen, among: liveScreens)
        expect(settings.dockPositionOverride(for: firstScreen, among: liveScreens) == nil,
               "setDockPositionOverride(nil) must clear override back to Global")
        expect(settings.effectiveDockEdge(for: firstScreen, among: liveScreens, nativeEdgeOverride: .bottom) == .bottom,
               "After clearing override, effectiveDockEdge(for:) must fall back to global .bottom")
    }

    // 3. Heterogeneous 5-monitor desk simulation: ARZOPA L (.left), ARZOPA R (.right), LG Upper (.bottom)
    let mbp = NSRect(x: 0, y: 0, width: 1728, height: 1117)
    let arzopaL = NSRect(x: -1920, y: 37, width: 1920, height: 1080)
    let arzopaR = NSRect(x: 1728, y: 37, width: 1920, height: 1080)
    let lgUpper = NSRect(x: -1632, y: 1117, width: 2560, height: 1440)
    let deskFrames = [mbp, arzopaL, arzopaR, lgUpper]

    expect(!DockLayoutMath.hasAdjacentMonitor(on: .left, targetFrame: arzopaL, among: deskFrames),
           "Outer left edge of ARZOPA (1) has no adjacent monitor")
    expect(!DockLayoutMath.hasAdjacentMonitor(on: .right, targetFrame: arzopaR, among: deskFrames),
           "Outer right edge of ARZOPA (2) has no adjacent monitor")
    expect(DockLayoutMath.hasAdjacentMonitor(on: .bottom, targetFrame: lgUpper, among: deskFrames),
           "Bottom edge of stacked upper LG UltraFine shares a border with lower displays")

    let barSize = NSSize(width: 480, height: 54)
    let margin: CGFloat = 6
    let setups: [(NSRect, DockScreenEdge)] = [(arzopaL, .left), (arzopaR, .right), (lgUpper, .bottom)]
    for (frame, edge) in setups {
        let clamped = DockWindowSpaceMath.clampedWindowRect(
            windowAppKitRect: frame, screenFrame: frame, visibleFrame: frame, dockThickness: barSize.height, edge: edge, margin: margin
        )
        let tightDock = DockLayoutMath.panelWindowFrame(
            screenFrame: frame, barSize: barSize, edge: edge, margin: margin, topHeadroom: 3, sideHeadroom: 4
        )
        expect(clamped != nil, "Heterogeneous desk screen on \(edge) must clamp maximized window")
        if let c = clamped {
            let overlap = tightDock.intersection(c)
            expect(overlap.isNull || overlap.width <= 0 || overlap.height <= 0,
                   "Per-display \(edge) Dock must have zero overlap with its clamped window (overlap=\(overlap))")
            expect(DockWindowSpaceMath.didWindowSettleSafely(after: c, target: c, screenFrame: frame, edge: edge),
                   "Per-display \(edge) clamped window must satisfy post-write safety check")
        }
        let trigger = DockLayoutMath.triggerZone(screenFrame: frame, barSize: barSize, hasScreenBelow: false, edge: edge)
        let keepAlive = DockLayoutMath.keepAliveZone(screenFrame: frame, barSize: barSize, bottomMargin: margin, edge: edge)
        expect(keepAlive.contains(trigger), "Per-display \(edge) keep-alive zone must strictly contain trigger zone")
    }

    // 4. All 8 languages provide non-empty per-display UI strings and distinct localized edge names
    for lang in AppLanguage.allCases where lang != .system {
        L10n.overrideLanguageForTesting = lang
        expect(!L10n.positionFollowGlobal.isEmpty, "positionFollowGlobal empty for \(lang)")
        expect(!L10n.showDockOnDisplay.isEmpty, "showDockOnDisplay empty for \(lang)")
        let b = L10n.localizedEdgeName(.bottom)
        let l = L10n.localizedEdgeName(.left)
        let r = L10n.localizedEdgeName(.right)
        expect(!b.isEmpty && !l.isEmpty && !r.isEmpty, "localizedEdgeName empty for \(lang)")
        expect(b != l && l != r && b != r, "localizedEdgeName values must be distinct for \(lang)")
    }

    // 5. Codex audit hardening: single <-> twin hot-plug key reconciliation & bottom menu-bar topLimit verification
    let baseKey = "uuid:ARZOPA-SHARED"
    let slot1 = "\(baseKey)@slot:1"
    let slot2 = "\(baseKey)@slot:2"

    // 5a. Single monitor set to .left -> plugging second twin lets slot 1 inherit .left while slot 2 stays Global (nil)
    let singleMap = DockSettings.updatedPerScreenDockPositions(map: [:], edge: .left, effectiveKey: baseKey, baseKey: baseKey)
    expect(DockSettings.resolvePerScreenDockPositionOverride(map: singleMap, effectiveKey: slot1, baseKey: baseKey) == .left,
           "Connecting a twin monitor must preserve prior single-monitor override on slot 1")
    expect(DockSettings.resolvePerScreenDockPositionOverride(map: singleMap, effectiveKey: slot2, baseKey: baseKey) == nil,
           "Newly connected twin monitor on slot 2 must remain Global (nil)")

    // 5b. Explicit twin overrides (slot1=.left, slot2=.right) -> unplugging twin 2 preserves slot 1 override on remaining monitor
    var twinMap = DockSettings.updatedPerScreenDockPositions(map: singleMap, edge: .left, effectiveKey: slot1, baseKey: baseKey)
    twinMap = DockSettings.updatedPerScreenDockPositions(map: twinMap, edge: .right, effectiveKey: slot2, baseKey: baseKey)
    expect(twinMap[baseKey] == nil, "Setting explicit slot 1 override must clean legacy baseKey")
    expect(DockSettings.resolvePerScreenDockPositionOverride(map: twinMap, effectiveKey: baseKey, baseKey: baseKey) == .left,
           "Unplugging twin 2 must preserve slot 1's .left override on remaining single monitor")

    // 5c. Resetting single monitor back to Global (nil) clears stale slot 1 alias so it never ghost-reappears
    let clearedSingle = DockSettings.updatedPerScreenDockPositions(map: twinMap, edge: nil, effectiveKey: baseKey, baseKey: baseKey)
    expect(DockSettings.resolvePerScreenDockPositionOverride(map: clearedSingle, effectiveKey: baseKey, baseKey: baseKey) == nil,
           "Clearing single monitor to Global must resolve to nil")
    expect(DockSettings.resolvePerScreenDockPositionOverride(map: clearedSingle, effectiveKey: slot1, baseKey: baseKey) == nil,
           "Clearing single monitor to Global must also clear stale @slot:1 alias")
    expect(DockSettings.resolvePerScreenDockPositionOverride(map: clearedSingle, effectiveKey: slot2, baseKey: baseKey) == .right,
           "Clearing single monitor must not wipe slot 2's independent override")

    // 5d. Bottom settlement verification must reject title bar sliding under top menu bar (visibleFrame.maxY)
    let scr = NSRect(x: 0, y: 0, width: 1280, height: 720)
    let visWithMenuBar = NSRect(x: 0, y: 0, width: 1280, height: 695)
    let bottomTarget = NSRect(x: 0, y: 62, width: 1280, height: 633)
    expect(!DockWindowSpaceMath.didWindowSettleSafely(
        after: NSRect(x: 0, y: 62, width: 1280, height: 656), // maxY = 718 > visibleFrame.maxY (695)
        target: bottomTarget,
        screenFrame: scr,
        edge: .bottom,
        visibleFrame: visWithMenuBar
    ), "Bottom window whose title bar slides under top menu bar (maxY=718 > 695) must fail verification")
    expect(DockWindowSpaceMath.didWindowSettleSafely(
        after: bottomTarget,
        target: bottomTarget,
        screenFrame: scr,
        edge: .bottom,
        visibleFrame: visWithMenuBar
    ), "Bottom window staying within visibleFrame.maxY (695) must pass verification")
}

func testV180MenuBarPersistenceAndNotificationBadges() {
    let suiteName = "io.github.fgomsan.MultiScreenDock.tests.v180.\(UUID().uuidString)"
    guard let suite = UserDefaults(suiteName: suiteName) else {
        expect(false, "Failed to create isolated UserDefaults suite for v1.8.0 tests")
        return
    }
    defer { suite.removePersistentDomain(forName: suiteName) }

    // 1. Issue #11: Pure initial menu bar visibility reconciliation across stored, native, and legacy Item-0 keys
    expect(DockSettings.resolveInitialMenuBarIconVisibility(storedPreference: nil, nativeVisible: nil, legacyNativeVisible: nil) == true,
           "Fresh install must default to showing the menu bar icon")
    expect(DockSettings.resolveInitialMenuBarIconVisibility(storedPreference: nil, nativeVisible: nil, legacyNativeVisible: false) == false,
           "Legacy pre-v1.8 Item-0 hidden preference must be migrated and preserved")
    expect(DockSettings.resolveInitialMenuBarIconVisibility(storedPreference: false, nativeVisible: nil, legacyNativeVisible: nil) == false,
           "Stored in-app hidden preference must persist across restarts")
    expect(DockSettings.resolveInitialMenuBarIconVisibility(storedPreference: true, nativeVisible: false, legacyNativeVisible: nil) == false,
           "External macOS System Settings hide (nativeVisible=false) must override stale true stored preference")
    expect(DockSettings.resolveInitialMenuBarIconVisibility(storedPreference: false, nativeVisible: true, legacyNativeVisible: false) == true,
           "External macOS System Settings re-enable (nativeVisible=true) must restore the menu bar icon")

    // 2. Issue #11: DockSettings isolated UserDefaults persistence & bidirectional sync
    suite.set(false, forKey: DockSettings.legacyStatusItemVisibleKey)
    let settings = DockSettings(defaults: suite)
    expect(settings.reconcileInitialMenuBarIconVisibility() == false,
           "reconcileInitialMenuBarIconVisibility must migrate legacy Item-0=false to hidden")
    expect(settings.showMenuBarIcon == false,
           "Migrated showMenuBarIcon must read false")
    expect((suite.object(forKey: DockSettings.nativeStatusItemVisibleKey) as? Bool) == false,
           "Migrated nativeStatusItemVisibleKey must persist false")

    var observedVisible: Bool?
    settings.onMenuBarIconVisibilityChange = { observedVisible = $0 }
    settings.showMenuBarIcon = true
    expect(observedVisible == true, "Toggling showMenuBarIcon true must notify status item visibility callback")
    expect((suite.object(forKey: DockSettings.nativeStatusItemVisibleKey) as? Bool) == true,
           "Setting showMenuBarIcon=true must sync nativeStatusItemVisibleKey=true")

    settings.syncMenuBarIconVisibilityFromSystem(false)
    expect(settings.showMenuBarIcon == false,
           "syncMenuBarIconVisibilityFromSystem(false) must persist hidden state across restarts")
    let reloadedSettings = DockSettings(defaults: suite)
    expect(reloadedSettings.reconcileInitialMenuBarIconVisibility() == false,
           "Re-created DockSettings after simulated restart must stay hidden")

    // 3. Issue #10: Badge text sanitization & matching logic
    expect(DockBadgeMatcher.normalizedBadgeText(nil) == nil, "nil badge must normalize to nil")
    expect(DockBadgeMatcher.normalizedBadgeText("") == nil, "empty badge must normalize to nil")
    expect(DockBadgeMatcher.normalizedBadgeText("   \n\t ") == nil, "whitespace-only badge must normalize to nil")
    expect(DockBadgeMatcher.normalizedBadgeText(" 42 ") == "42", "numeric badge must trim whitespace cleanly")
    expect(DockBadgeMatcher.normalizedBadgeText("999") == "999", "3-digit badge must stay exact")
    expect(DockBadgeMatcher.normalizedBadgeText("1,250") == "1.2k", "4-digit badge must abbreviate explicitly to compact form")
    expect(DockBadgeMatcher.normalizedBadgeText("12345") == "12k", "5-digit badge must abbreviate explicitly to prevent silent digit clipping")
    expect(DockBadgeMatcher.normalizedBadgeText("250000") == "99k+", "6+ digit badge must cap explicitly at 99k+")
    expect(DockBadgeMatcher.normalizedBadgeText("•") == "•", "bullet badge must be preserved")
    expect(DockBadgeMatcher.normalizedBadgeText("NEWALERT") == "NEW…", "excessively long non-numeric badge must truncate to 4 chars")

    let mailURL = URL(fileURLWithPath: "/System/Applications/Mail.app")
    let slackURL = URL(fileURLWithPath: "/Applications/Slack.app")
    let xcodeMain = URL(fileURLWithPath: "/Applications/Xcode.app")
    let xcodeAlt = URL(fileURLWithPath: "/Users/test/Desktop/Xcode.app")
    let safariCryptex = URL(fileURLWithPath: "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app")
    let safariApp = URL(fileURLWithPath: "/Applications/Safari.app")
    let messagesURL = URL(fileURLWithPath: "/System/Applications/Messages.app")

    let snapshot = DockBadgeMatcher.buildSnapshot(from: [
        .init(url: mailURL, title: "Mail", rawBadge: "5"),
        .init(url: slackURL, title: "Slack", rawBadge: "•"),
        .init(url: xcodeMain, title: "Xcode", rawBadge: "2"),
        .init(url: safariApp, title: "Safari", rawBadge: "1"),
        .init(url: nil, title: "Messages", rawBadge: "12"),
        .init(url: URL(fileURLWithPath: "/Applications/Notes.app"), title: "Notes", rawBadge: "   ")
    ])

    expect(DockBadgeMatcher.badgeLabel(for: .application(bundleID: "com.apple.mail", url: mailURL), label: "Mail", in: snapshot) == "5",
           "Exact normalized path must match Mail badge")
    expect(DockBadgeMatcher.badgeLabel(for: .application(bundleID: "com.tinyspeck.slackmacgap", url: slackURL), label: "Slack", in: snapshot) == "•",
           "Exact normalized path must match Slack bullet badge")
    expect(DockBadgeMatcher.badgeLabel(for: .application(bundleID: "com.apple.dt.Xcode", url: xcodeMain), label: "Xcode", in: snapshot) == "2",
           "Exact path copy of Xcode must match its badge")
    expect(DockBadgeMatcher.badgeLabel(for: .application(bundleID: "com.apple.dt.Xcode", url: xcodeAlt), label: "Xcode", in: snapshot) == nil,
           "Distinct non-system copy of Xcode even with identical label 'Xcode' must NOT inherit badge from /Applications/Xcode.app")
    // Explicit symlinked app test (reproduces CI runners where /Applications/Xcode.app -> /Applications/Xcode_16.4.app)
    let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("msd-symlink-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }
    let realTarget = tmpDir.appendingPathComponent("MyIDE_16.app")
    let symlinkApp = tmpDir.appendingPathComponent("MyIDE.app")
    let distinctCopy = tmpDir.appendingPathComponent("Other/MyIDE.app")
    try? FileManager.default.createDirectory(at: realTarget, withIntermediateDirectories: true)
    try? FileManager.default.createSymbolicLink(at: symlinkApp, withDestinationURL: realTarget)
    let symlinkSnap = DockBadgeMatcher.buildSnapshot(from: [
        .init(url: symlinkApp, title: "MyIDE", rawBadge: "4")
    ])
    expect(DockBadgeMatcher.badgeLabel(for: .application(bundleID: "com.test.ide", url: symlinkApp), label: "MyIDE", in: symlinkSnap) == "4",
           "Symlinked app must still match its own badge")
    expect(DockBadgeMatcher.badgeLabel(for: .application(bundleID: "com.test.ide", url: distinctCopy), label: "MyIDE", in: symlinkSnap) == nil,
           "Distinct copy sharing a symlinked app's filename must NOT inherit its badge")
    expect(DockBadgeMatcher.badgeLabel(for: .application(bundleID: "com.apple.Safari", url: safariCryptex), label: "Safari", in: snapshot) == "1",
           "System Cryptex alias path for Safari must match Safari.app badge")
    expect(DockBadgeMatcher.badgeLabel(for: .application(bundleID: "com.apple.MobileSMS", url: messagesURL), label: "Messages", in: snapshot) == "12",
           "Unique title fallback must match when AXURL is absent")
    expect(DockBadgeMatcher.badgeLabel(for: .application(bundleID: "com.apple.Notes", url: URL(fileURLWithPath: "/Applications/Notes.app")), label: "Notes", in: snapshot) == nil,
           "Whitespace-only raw badge must not match")
    expect(DockBadgeMatcher.badgeLabel(for: .trash(isFull: true), label: "Trash", in: snapshot) == nil,
           "Trash tile must never display an app notification badge")
    expect(DockBadgeMatcher.badgeLabel(for: .spacer(isSmall: false), label: "", in: snapshot) == nil,
           "Spacer tile must never display an app notification badge")
    expect(DockBadgeMatcher.badgeLabel(for: .directoryOrFile(url: URL(fileURLWithPath: "/tmp"), isDirectory: true), label: "Mail", in: snapshot) == nil,
           "Folder tile named Mail must never inherit Mail.app notification badge")

    let mailTrailingSlashURL = URL(string: "file:///System/Applications/Mail.app/")!
    let snapshotWithTrailingSlash = DockBadgeMatcher.buildSnapshot(from: [
        .init(url: mailTrailingSlashURL, title: "Mail", rawBadge: "7")
    ])
    expect(DockBadgeMatcher.badgeLabel(for: .application(bundleID: "com.apple.mail", url: mailURL), label: "Mail", in: snapshotWithTrailingSlash) == "7",
           "AXURL with trailing slash must normalize and match Mail.app without trailing slash")

    // 4. Issue #10: DockItem equality detects badge changes while structuralSignature stays invariant (in-place update!)
    let itemNoBadge = DockItem(id: "pinned-mail-0", label: "Mail", kind: .application(bundleID: "com.apple.mail", url: mailURL), icon: NSImage(), isRunning: true, isFrontmost: false, badgeLabel: nil)
    let itemBadge3 = DockItem(id: "pinned-mail-0", label: "Mail", kind: .application(bundleID: "com.apple.mail", url: mailURL), icon: NSImage(), isRunning: true, isFrontmost: false, badgeLabel: "3")
    expect(itemNoBadge != itemBadge3, "Changing badgeLabel must mark DockItem as changed so tile updates in place")
    expect(DockLayoutMath.structuralSignature(for: [itemNoBadge]) == DockLayoutMath.structuralSignature(for: [itemBadge3]),
           "Changing badgeLabel must keep structuralSignature identical so subviews are never torn down")

    // 5. Issue #10: Badge layout geometry math across icon sizes and single vs multi-digit counts
    let smallIcon = NSRect(x: 2.5, y: 9, width: 36, height: 36)
    let singleLayout = DockBadgeLayoutMath.badgeLayout(forIconFrame: smallIcon, badgeText: "3")
    expect(abs(singleLayout.frame.width - singleLayout.frame.height) < 0.01,
           "Single-character badge must be a perfect circle")
    expect(singleLayout.frame.maxX <= smallIcon.maxX && singleLayout.frame.maxY <= smallIcon.maxY,
           "Badge must stay cleanly anchored at top-right of icon frame")
    expect(abs(singleLayout.cornerRadius - singleLayout.frame.height / 2.0) < 0.01,
           "Badge cornerRadius must be half its height (capsule/circle)")

    let multiLayout = DockBadgeLayoutMath.badgeLayout(forIconFrame: smallIcon, badgeText: "99+")
    expect(multiLayout.frame.width > singleLayout.frame.width,
           "Multi-character badge must expand horizontally into a capsule")
    expect(multiLayout.frame.width <= smallIcon.width,
           "Multi-character badge width must stay bounded within the icon width")

    let tinyIcon = NSRect(x: 2.5, y: 9, width: 28, height: 28)
    let compactHighCount = DockBadgeLayoutMath.badgeLayout(forIconFrame: tinyIcon, badgeText: "99k+")
    let measuredHigh = ceil(("99k+" as NSString).size(withAttributes: [
        .font: NSFont.monospacedDigitSystemFont(ofSize: compactHighCount.fontSize, weight: .bold)
    ]).width)
    expect(measuredHigh <= compactHighCount.frame.width,
           "Abbreviated high count '99k+' must fit cleanly inside 28 pt icon badge without clipping digits")

    let bigIcon = NSRect(x: 4, y: 12, width: 64, height: 64)
    let bigLayout = DockBadgeLayoutMath.badgeLayout(forIconFrame: bigIcon, badgeText: "3")
    expect(bigLayout.frame.height > singleLayout.frame.height && bigLayout.fontSize > singleLayout.fontSize,
           "Badge must scale proportionally upward during 120 Hz hover magnification")

    // 6. Issue #10: App Store / Sandbox gating for showNotificationBadges
    let prevMAS = DockSettings.overrideIsAppStoreBuildForTesting
    let prevSB = DockSettings.overrideIsSandboxedForTesting
    defer {
        DockSettings.overrideIsAppStoreBuildForTesting = prevMAS
        DockSettings.overrideIsSandboxedForTesting = prevSB
    }
    DockSettings.overrideIsAppStoreBuildForTesting = false
    DockSettings.overrideIsSandboxedForTesting = false
    expect(settings.showNotificationBadges == true, "Direct non-sandboxed build must default showNotificationBadges to true")
    DockSettings.overrideIsAppStoreBuildForTesting = true
    expect(settings.showNotificationBadges == false, "Mac App Store build must always disable showNotificationBadges")
    DockSettings.overrideIsAppStoreBuildForTesting = false
    DockSettings.overrideIsSandboxedForTesting = true
    expect(settings.showNotificationBadges == false, "Sandboxed build must always disable showNotificationBadges")

    // 7. All 8 languages provide non-empty v1.8.0 localized strings
    let prevLang = L10n.overrideLanguageForTesting
    defer { L10n.overrideLanguageForTesting = prevLang }
    for lang in AppLanguage.allCases where lang != .system {
        L10n.overrideLanguageForTesting = lang
        expect(!L10n.showMenuBarIcon.isEmpty, "showMenuBarIcon empty for \(lang)")
        expect(!L10n.showNotificationBadges.isEmpty, "showNotificationBadges empty for \(lang)")
        expect(L10n.notificationBadgeAccessibilityValue("5").contains("5"),
               "notificationBadgeAccessibilityValue must embed count for \(lang)")
    }
}

func testV190WindowCyclingAndFolderStackSymlinksAliases() {
    // 1. PR #13: WindowCyclerMath subrole filtering
    expect(WindowCyclerMath.isCycleableWindow(role: kAXWindowRole as String, subrole: kAXStandardWindowSubrole as String),
           "Standard AXWindow must be cycleable")
    expect(WindowCyclerMath.isCycleableWindow(role: kAXWindowRole as String, subrole: kAXDialogSubrole as String),
           "Dialog AXWindow must be cycleable")
    expect(WindowCyclerMath.isCycleableWindow(role: kAXWindowRole as String, subrole: nil),
           "AXWindow with nil subrole must be cycleable")
    expect(!WindowCyclerMath.isCycleableWindow(role: kAXWindowRole as String, subrole: "AXSheet"),
           "Sheet subrole must NOT be cycleable")
    expect(!WindowCyclerMath.isCycleableWindow(role: kAXWindowRole as String, subrole: kAXFloatingWindowSubrole as String),
           "Floating window auxiliary subrole must NOT be cycleable")
    expect(!WindowCyclerMath.isCycleableWindow(role: kAXWindowRole as String, subrole: kAXSystemDialogSubrole as String),
           "System dialog auxiliary subrole must NOT be cycleable")
    expect(!WindowCyclerMath.isCycleableWindow(role: kAXButtonRole as String, subrole: kAXStandardWindowSubrole as String),
           "Non-AXWindow role must NOT be cycleable")

    // 2. PR #13: WindowCyclerMath deterministic sorting & tie-breaking regardless of stack order
    let keyA = WindowCyclerMath.stableKey(title: "Alpha", position: CGPoint(x: 100, y: 100), size: CGSize(width: 800, height: 600))
    let keyB = WindowCyclerMath.stableKey(title: "Beta", position: CGPoint(x: 200, y: 100), size: CGSize(width: 800, height: 600))
    let order1 = WindowCyclerMath.sortedIndices(for: [
        .init(index: 0, stableKey: keyB, tieBreaker: 20),
        .init(index: 1, stableKey: keyA, tieBreaker: 30),
        .init(index: 2, stableKey: keyA, tieBreaker: 10)
    ])
    expect(order1 == [2, 1, 0], "Identical stableKeys must break ties deterministically via tieBreaker (got \(order1))")

    let order2 = WindowCyclerMath.sortedIndices(for: [
        .init(index: 0, stableKey: keyA, tieBreaker: 10),
        .init(index: 1, stableKey: keyB, tieBreaker: 20),
        .init(index: 2, stableKey: keyA, tieBreaker: 30)
    ])
    expect(order2 == [0, 2, 1], "Reordered input stack must preserve identical canonical order by (stableKey, tieBreaker)")

    // 3. PR #13: Forward & reverse (Shift) cyclic indexing
    expect(WindowCyclerMath.nextTargetPosition(count: 0, currentPosition: nil, reverse: false) == nil, "0 windows cannot cycle")
    expect(WindowCyclerMath.nextTargetPosition(count: 1, currentPosition: 0, reverse: false) == nil, "1 window cannot cycle")
    expect(WindowCyclerMath.nextTargetPosition(count: 3, currentPosition: 0, reverse: false) == 1, "Forward 0 -> 1")
    expect(WindowCyclerMath.nextTargetPosition(count: 3, currentPosition: 2, reverse: false) == 0, "Forward wrap 2 -> 0")
    expect(WindowCyclerMath.nextTargetPosition(count: 3, currentPosition: 0, reverse: true) == 2, "Reverse wrap 0 -> 2")
    expect(WindowCyclerMath.nextTargetPosition(count: 3, currentPosition: 2, reverse: true) == 1, "Reverse 2 -> 1")
    expect(WindowCyclerMath.nextTargetPosition(count: 3, currentPosition: nil, reverse: false) == 0, "Unknown current forward -> 0")
    expect(WindowCyclerMath.nextTargetPosition(count: 3, currentPosition: nil, reverse: true) == 2, "Unknown current reverse -> last")

    // 4. Issue #12: FolderStackEngine UNIX symlink & Finder alias subfolder traversal + safety guards
    let fm = FileManager.default
    let rootTmp = fm.temporaryDirectory.appendingPathComponent("msd-v190-stack-\(UUID().uuidString)")
    let parentDir = rootTmp.appendingPathComponent("ParentStack")
    let targetDir = rootTmp.appendingPathComponent("RealTargetFolder")
    let nestedFile = targetDir.appendingPathComponent("nested-doc.txt")
    let plainFile = rootTmp.appendingPathComponent("plain-target.txt")
    let fakeAppBundle = rootTmp.appendingPathComponent("SampleTool.app")
    try? fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
    try? fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
    try? fm.createDirectory(at: fakeAppBundle.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    try? "hello".write(to: nestedFile, atomically: true, encoding: .utf8)
    try? "file".write(to: plainFile, atomically: true, encoding: .utf8)
    defer { try? fm.removeItem(at: rootTmp) }

    // 4a. UNIX symlink to real folder
    let folderSymlink = parentDir.appendingPathComponent("LinkedFolder")
    try? fm.createSymbolicLink(at: folderSymlink, withDestinationURL: targetDir)

    // 4b. Chained UNIX symlink -> symlink -> real folder
    let chainedSymlink = parentDir.appendingPathComponent("ChainedFolderLink")
    try? fm.createSymbolicLink(at: chainedSymlink, withDestinationURL: folderSymlink)

    // 4c. Broken UNIX symlink
    let brokenSymlink = parentDir.appendingPathComponent("BrokenLink")
    try? fm.createSymbolicLink(at: brokenSymlink, withDestinationURL: rootTmp.appendingPathComponent("DoesNotExist"))

    // 4d. UNIX symlink to a regular file (must NOT be treated as subfolder)
    let fileSymlink = parentDir.appendingPathComponent("LinkedFile")
    try? fm.createSymbolicLink(at: fileSymlink, withDestinationURL: plainFile)

    // 4e. UNIX symlink to a macOS .app package (must NOT be treated as subfolder)
    let appSymlink = parentDir.appendingPathComponent("LinkedApp")
    try? fm.createSymbolicLink(at: appSymlink, withDestinationURL: fakeAppBundle)

    // 4f. Real Finder Alias file pointing to targetDir
    let finderAlias = parentDir.appendingPathComponent("AliasedFolder")
    if let aliasBookmark = try? targetDir.bookmarkData(
        options: [.suitableForBookmarkFile],
        includingResourceValuesForKeys: nil,
        relativeTo: nil
    ) {
        try? URL.writeBookmarkData(aliasBookmark, to: finderAlias)
    }

    let entries = (try? FolderStackEngine.readDirectoryEntries(at: parentDir, sortOrder: .name)) ?? []
    let byName = Dictionary(uniqueKeysWithValues: entries.map { ($0.url.lastPathComponent, $0) })

    let canonicalTarget = targetDir.resolvingSymlinksInPath().standardizedFileURL

    if let symEntry = byName["LinkedFolder"] {
        expect(symEntry.isSubfolder == true, "UNIX symlink to directory must be marked as navigable subfolder")
        expect(symEntry.url.lastPathComponent == "LinkedFolder", "entry.url must preserve original symlink path for reveal/drag")
        expect(symEntry.navigationTargetURL.resolvingSymlinksInPath().standardizedFileURL == canonicalTarget,
               "navigationTargetURL must resolve symlink to real target folder")
        let nested = (try? FolderStackEngine.readDirectoryEntries(at: symEntry.navigationTargetURL, sortOrder: .name)) ?? []
        expect(nested.contains { $0.url.lastPathComponent == "nested-doc.txt" },
               "Traversing symlinked subfolder must list its nested contents")
    } else {
        expect(false, "LinkedFolder entry missing from readDirectoryEntries")
    }

    if let chainedEntry = byName["ChainedFolderLink"] {
        expect(chainedEntry.isSubfolder == true, "Chained symlink to folder must be marked as navigable subfolder")
        expect(chainedEntry.navigationTargetURL.resolvingSymlinksInPath().standardizedFileURL == canonicalTarget,
               "Chained symlink must resolve all hops to target folder")
    } else {
        expect(false, "ChainedFolderLink entry missing from readDirectoryEntries")
    }

    if let aliasEntry = byName["AliasedFolder"] {
        expect(aliasEntry.isSubfolder == true, "Finder alias to directory must be marked as navigable subfolder")
        expect(aliasEntry.url.lastPathComponent == "AliasedFolder", "entry.url must preserve original Finder alias path")
        expect(aliasEntry.navigationTargetURL.resolvingSymlinksInPath().standardizedFileURL == canonicalTarget,
               "navigationTargetURL must resolve Finder alias to real target folder")
        let nested = (try? FolderStackEngine.readDirectoryEntries(at: aliasEntry.navigationTargetURL, sortOrder: .name)) ?? []
        expect(nested.contains { $0.url.lastPathComponent == "nested-doc.txt" },
               "Traversing Finder-aliased subfolder must list its nested contents")
    } else {
        expect(false, "AliasedFolder entry missing from readDirectoryEntries")
    }

    if let brokenEntry = byName["BrokenLink"] {
        expect(brokenEntry.isSubfolder == false, "Broken symlink must NOT be treated as a navigable subfolder")
    } else {
        expect(false, "BrokenLink entry missing from readDirectoryEntries")
    }

    if let fileSymEntry = byName["LinkedFile"] {
        expect(fileSymEntry.isSubfolder == false, "Symlink to a regular file must NOT be treated as a subfolder")
    } else {
        expect(false, "LinkedFile entry missing from readDirectoryEntries")
    }

    if let appSymEntry = byName["LinkedApp"] {
        expect(appSymEntry.isSubfolder == false, "Symlink to a .app package must NOT be treated as a subfolder")
    } else {
        expect(false, "LinkedApp entry missing from readDirectoryEntries")
    }

    // 5. Issue #12: Anti-loop depth guard
    expect(FolderStackEngine.canDrillIntoSubfolder(currentDepth: 1) == true, "Depth 1 must allow subfolder drill-down")
    expect(FolderStackEngine.canDrillIntoSubfolder(currentDepth: FolderStackEngine.maxNavigationDepth - 1) == true,
           "Depth below maxNavigationDepth must allow drill-down")
    expect(FolderStackEngine.canDrillIntoSubfolder(currentDepth: FolderStackEngine.maxNavigationDepth) == false,
           "Depth reaching maxNavigationDepth must stop recursive symlink loops")
}

func testV1100CascadingListHoverPlacementAndSafeTriangle() {
    let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let childSize = NSSize(width: 300, height: 320)
    let childHeaderH: CGFloat = 34

    // 1. Initial cascade direction follows Dock edge
    expect(FolderStackEngine.initialCascadeDirection(for: .bottom) == .right, "Bottom Dock starts cascading right")
    expect(FolderStackEngine.initialCascadeDirection(for: .left) == .right, "Left Dock starts cascading right")
    expect(FolderStackEngine.initialCascadeDirection(for: .right) == .left, "Right Dock starts cascading inward to the left")

    // 2. Normal rightward expansion beside parent card with zero window overlap (shadowPad == 0 + native window shadow)
    let parentLeft = NSRect(x: 120, y: 120, width: 336, height: 420)
    let rowRect = NSRect(x: 128, y: 460, width: 320, height: 34)
    let rightPlacement = FolderStackEngine.cascadeChildPlacement(
        parentCardFrame: parentLeft,
        anchorRowFrame: rowRect,
        childCardSize: childSize,
        childHeaderHeight: childHeaderH,
        shadowPad: 0,
        preferredDirection: .right,
        screenFrame: screen,
        ancestorCardFrames: [parentLeft]
    )
    expect(rightPlacement.direction == .right, "Child must expand rightward when space is available")
    expect(rightPlacement.windowFrame == rightPlacement.cardFrame, "Zero-pad native-shadow cascade must match windowFrame == cardFrame")
    expect(parentLeft.intersects(rightPlacement.windowFrame) == false,
           "Side-by-side child window must have 0 pt overlap with parent card/scrollbar")
    expect(abs(rightPlacement.cardFrame.minX - (parentLeft.maxX + 2.0)) < 0.5,
           "Child glass card must sit 2 pt to the right of parent card")
    expect(abs(rightPlacement.cardFrame.maxY - (rowRect.maxY + childHeaderH + 6.0)) < 0.5,
           "Child first list item must align horizontally with hovered parent row")
    expect(screen.contains(rightPlacement.windowFrame),
           "Child windowFrame must stay strictly contained inside screenFrame")

    // 3. Automatic right-to-left flip when approaching the monitor's right edge
    let parentNearRight = NSRect(x: 1080, y: 120, width: 336, height: 420) // maxX = 1416
    let flippedLeft = FolderStackEngine.cascadeChildPlacement(
        parentCardFrame: parentNearRight,
        anchorRowFrame: NSRect(x: 1088, y: 420, width: 320, height: 34),
        childCardSize: childSize,
        childHeaderHeight: childHeaderH,
        shadowPad: 0,
        preferredDirection: .right,
        screenFrame: screen,
        ancestorCardFrames: [parentNearRight]
    )
    expect(flippedLeft.direction == .left, "Child must flip automatically to the left when hitting monitor right edge")
    expect(abs(flippedLeft.cardFrame.maxX - (parentNearRight.minX - 2.0)) < 0.5,
           "Flipped child must open cleanly 2 pt to the left of parent card")
    expect(parentNearRight.intersects(flippedLeft.windowFrame) == false,
           "Flipped child window must have 0 pt overlap with parent card")
    expect(screen.contains(flippedLeft.windowFrame),
           "Flipped child windowFrame must remain strictly inside monitor bounds")

    // 4. Automatic left-to-right flip when marching left and reaching monitor left edge
    let parentNearLeft = NSRect(x: 20, y: 120, width: 300, height: 420)
    let flippedBackRight = FolderStackEngine.cascadeChildPlacement(
        parentCardFrame: parentNearLeft,
        anchorRowFrame: NSRect(x: 28, y: 380, width: 284, height: 34),
        childCardSize: childSize,
        childHeaderHeight: childHeaderH,
        shadowPad: 0,
        preferredDirection: .left,
        screenFrame: screen,
        ancestorCardFrames: [parentNearLeft]
    )
    expect(flippedBackRight.direction == .right, "Child marching left must flip back right upon hitting monitor left edge")
    expect(abs(flippedBackRight.cardFrame.minX - (parentNearLeft.maxX + 2.0)) < 0.5,
           "Left-edge flipped child must sit 2 pt to the right of parent card")

    // 5. Full windowFrame containment across translated stacked monitors (negative, zero, positive origins) even with non-zero shadowPad
    let multiScreens: [NSRect] = [
        NSRect(x: -1440, y: -900, width: 1440, height: 900),
        NSRect(x: 0, y: 0, width: 1440, height: 900),
        NSRect(x: 2560, y: 900, width: 1440, height: 900)
    ]
    for mon in multiScreens {
        let lowParent = NSRect(x: mon.minX + 100, y: mon.minY + 40, width: 336, height: 420)
        for pad in [CGFloat(0), CGFloat(14)] {
            let lowPlaced = FolderStackEngine.cascadeChildPlacement(
                parentCardFrame: lowParent,
                anchorRowFrame: NSRect(x: lowParent.minX + 8, y: mon.minY + 20, width: 320, height: 34),
                childCardSize: childSize,
                childHeaderHeight: childHeaderH,
                shadowPad: pad,
                preferredDirection: .right,
                screenFrame: mon
            )
            expect(mon.contains(lowPlaced.windowFrame),
                   "Low child windowFrame (pad=\(pad)) must never spill outside monitor \(mon)")

            let highPlaced = FolderStackEngine.cascadeChildPlacement(
                parentCardFrame: lowParent,
                anchorRowFrame: NSRect(x: lowParent.minX + 8, y: mon.maxY - 24, width: 320, height: 34),
                childCardSize: childSize,
                childHeaderHeight: childHeaderH,
                shadowPad: pad,
                preferredDirection: .right,
                screenFrame: mon
            )
            expect(mon.contains(highPlaced.windowFrame),
                   "High child windowFrame (pad=\(pad)) must never spill outside monitor \(mon)")

            let rightEdgeParent = NSRect(x: mon.maxX - 310, y: mon.minY + 120, width: 300, height: 420)
            let rightEdgePlaced = FolderStackEngine.cascadeChildPlacement(
                parentCardFrame: rightEdgeParent,
                anchorRowFrame: NSRect(x: rightEdgeParent.minX + 8, y: mon.minY + 380, width: 284, height: 34),
                childCardSize: childSize,
                childHeaderHeight: childHeaderH,
                shadowPad: pad,
                preferredDirection: .right,
                screenFrame: mon
            )
            expect(mon.contains(rightEdgePlaced.windowFrame),
                   "Right-edge flipped windowFrame (pad=\(pad)) must never spill outside monitor \(mon)")
        }
    }

    // 6. Multi-level flip ancestor visibility: Codex's 1440 px 3-level flip scenario must NEVER eclipse Level 1!
    let rootCard = NSRect(x: 450, y: 180, width: 336, height: 360)   // [450..786]
    let d1Place = FolderStackEngine.cascadeChildPlacement(
        parentCardFrame: rootCard,
        anchorRowFrame: NSRect(x: 458, y: 460, width: 320, height: 34),
        childCardSize: NSSize(width: 300, height: 360),
        childHeaderHeight: childHeaderH,
        shadowPad: 0,
        preferredDirection: .right,
        screenFrame: screen,
        ancestorCardFrames: [rootCard]
    )
    let d2Place = FolderStackEngine.cascadeChildPlacement(
        parentCardFrame: d1Place.cardFrame,
        anchorRowFrame: NSRect(x: d1Place.cardFrame.minX + 8, y: 460, width: 284, height: 34),
        childCardSize: NSSize(width: 300, height: 360),
        childHeaderHeight: childHeaderH,
        shadowPad: 0,
        preferredDirection: d1Place.direction,
        screenFrame: screen,
        ancestorCardFrames: [rootCard, d1Place.cardFrame]
    )
    let d3Place = FolderStackEngine.cascadeChildPlacement(
        parentCardFrame: d2Place.cardFrame,
        anchorRowFrame: NSRect(x: d2Place.cardFrame.minX + 8, y: 460, width: 284, height: 34),
        childCardSize: NSSize(width: 300, height: 360),
        childHeaderHeight: childHeaderH,
        shadowPad: 0,
        preferredDirection: d2Place.direction,
        screenFrame: screen,
        ancestorCardFrames: [rootCard, d1Place.cardFrame, d2Place.cardFrame]
    )
    expect(d3Place.direction == .left, "Level 3 at right edge must flip left")
    expect(screen.contains(d3Place.windowFrame), "Level 3 must stay strictly within 1440 px screen")
    let gapD3ToD2 = max(0, max(d3Place.cardFrame.minX - d2Place.cardFrame.maxX, d2Place.cardFrame.minX - d3Place.cardFrame.maxX))
    expect(gapD3ToD2 <= 2.5, "Level 3 must remain directly reachable from Level 2 without a gap over Level 1")
    for (idx, anc) in [rootCard, d1Place.cardFrame, d2Place.cardFrame].enumerated() {
        let leftExposed = max(0, d3Place.cardFrame.minX - anc.minX)
        let rightExposed = max(0, anc.maxX - d3Place.cardFrame.maxX)
        let fullyClear = d3Place.cardFrame.maxX <= anc.minX || d3Place.cardFrame.minX >= anc.maxX
        let exposed = fullyClear ? anc.width : max(leftExposed, rightExposed)
        expect(exposed >= FolderStackEngine.minVisibleAncestorStrip - 0.5,
               "Ancestor \(idx) must keep >= 48 pt exposed after Level 3 flip (got \(exposed) pt)")
    }

    // 6b. 4-level cumulative ancestor visibility on 1440 px screen (subtracting ALL higher-depth panels!)
    let d4Place = FolderStackEngine.cascadeChildPlacement(
        parentCardFrame: d3Place.cardFrame,
        anchorRowFrame: NSRect(x: d3Place.cardFrame.minX + 8, y: 460, width: 284, height: 34),
        childCardSize: NSSize(width: 300, height: 360),
        childHeaderHeight: childHeaderH,
        shadowPad: 0,
        preferredDirection: d3Place.direction,
        screenFrame: screen,
        ancestorCardFrames: [rootCard, d1Place.cardFrame, d2Place.cardFrame, d3Place.cardFrame]
    )
    let gapD4ToD3 = max(0, max(d4Place.cardFrame.minX - d3Place.cardFrame.maxX, d3Place.cardFrame.minX - d4Place.cardFrame.maxX))
    expect(gapD4ToD3 <= 2.5, "Level 4 must stay directly attached to Level 3 (got gap \(gapD4ToD3))")
    expect(screen.contains(d4Place.windowFrame), "Level 4 must stay strictly within 1440 px screen")
    let chain4 = [rootCard, d1Place.cardFrame, d2Place.cardFrame, d3Place.cardFrame, d4Place.cardFrame]
    for i in 0..<4 {
        var segs: [(CGFloat, CGFloat)] = [(chain4[i].minX, chain4[i].maxX)]
        for j in (i + 1)..<chain4.count {
            let h = chain4[j]
            var next: [(CGFloat, CGFloat)] = []
            for (a, b) in segs {
                if h.maxX <= a || h.minX >= b {
                    next.append((a, b))
                } else {
                    if h.minX > a { next.append((a, h.minX)) }
                    if h.maxX < b { next.append((h.maxX, b)) }
                }
            }
            segs = next
        }
        let maxExposed = segs.map { $0.1 - $0.0 }.max() ?? 0
        expect(maxExposed >= FolderStackEngine.minVisibleAncestorStrip - 0.5,
               "Level \(i) must keep >= 48 pt cumulative exposed strip after Level 4 placement (got \(maxExposed) pt)")
    }

    // 6c. Deep 15-level cascade on narrow 1024 px screen must NEVER detach child from parent or spill off-screen
    let narrowScreen = NSRect(x: 0, y: 0, width: 1024, height: 768)
    var narrowChain: [NSRect] = [NSRect(x: 6, y: 120, width: 336, height: 360)]
    var narrowDir: CascadeHorizontalDirection = .right
    for depth in 1..<FolderStackEngine.maxNavigationDepth {
        let parent = narrowChain.last!
        let placed = FolderStackEngine.cascadeChildPlacement(
            parentCardFrame: parent,
            anchorRowFrame: NSRect(x: parent.minX + 8, y: 400, width: parent.width - 16, height: 34),
            childCardSize: NSSize(width: 300, height: 360),
            childHeaderHeight: childHeaderH,
            shadowPad: 0,
            preferredDirection: narrowDir,
            screenFrame: narrowScreen,
            ancestorCardFrames: narrowChain
        )
        let gapToParent = max(0, max(placed.cardFrame.minX - parent.maxX, parent.minX - placed.cardFrame.maxX))
        expect(narrowScreen.contains(placed.windowFrame),
               "Narrow 1024 px cascade depth \(depth) must stay strictly within screen")
        expect(gapToParent <= 2.5,
               "Narrow 1024 px cascade depth \(depth) must NEVER detach from immediate parent (gap=\(gapToParent))")
        narrowChain.append(placed.cardFrame)
        narrowDir = placed.direction
    }

    // 7. Diagonal safe-triangle corridor test (including reversal inside the triangle)
    let anchorPt = NSPoint(x: 340, y: 470)
    let childCardRight = NSRect(x: 458, y: 210, width: 300, height: 320) // minX = 458, y in [210, 530]
    expect(FolderStackEngine.isPointInCascadeSafeTriangle(
        point: NSPoint(x: 410, y: 410),
        anchorMousePoint: anchorPt,
        childCardFrame: childCardRight,
        childDirection: .right,
        previousPoint: NSPoint(x: 380, y: 440)
    ) == true, "Diagonal pointer path heading toward right child card must be inside safe corridor")
    expect(FolderStackEngine.isPointInCascadeSafeTriangle(
        point: NSPoint(x: 395, y: 405),
        anchorMousePoint: anchorPt,
        childCardFrame: childCardRight,
        childDirection: .right,
        previousPoint: NSPoint(x: 415, y: 410)
    ) == false, "Pointer reversing leftward INSIDE the safe triangle must immediately cancel grace delay")
    expect(FolderStackEngine.isPointInCascadeSafeTriangle(
        point: NSPoint(x: 330, y: 430),
        anchorMousePoint: anchorPt,
        childCardFrame: childCardRight,
        childDirection: .right
    ) == false, "Pointer behind anchor moving away from right child must NOT trigger safe corridor")
    expect(FolderStackEngine.isPointInCascadeSafeTriangle(
        point: NSPoint(x: 342, y: 380),
        anchorMousePoint: anchorPt,
        childCardFrame: childCardRight,
        childDirection: .right
    ) == false, "Pointer moving steeply down vertically inside parent list must NOT be blocked by safe corridor")

    let anchorPtLeft = NSPoint(x: 1180, y: 430)
    let childCardLeft = NSRect(x: 778, y: 180, width: 300, height: 320) // maxX = 1078
    expect(FolderStackEngine.isPointInCascadeSafeTriangle(
        point: NSPoint(x: 1120, y: 380),
        anchorMousePoint: anchorPtLeft,
        childCardFrame: childCardLeft,
        childDirection: .left,
        previousPoint: NSPoint(x: 1150, y: 405)
    ) == true, "Diagonal pointer path heading toward left-flipped child card must be inside safe corridor")
    expect(FolderStackEngine.isPointInCascadeSafeTriangle(
        point: NSPoint(x: 1140, y: 375),
        anchorMousePoint: anchorPtLeft,
        childCardFrame: childCardLeft,
        childDirection: .left,
        previousPoint: NSPoint(x: 1120, y: 380)
    ) == false, "Pointer reversing rightward INSIDE left-flipped safe triangle must immediately cancel grace delay")

    // 8. Thread-safe FolderStackCancellationBox rejects superseded tokens before FileManager I/O
    let cancelBox = FolderStackCancellationBox()
    let t1 = cancelBox.advance()
    expect(cancelBox.isCurrent(t1) == true, "Fresh token must be current")
    let t2 = cancelBox.advance()
    expect(cancelBox.isCurrent(t1) == false && cancelBox.isCurrent(t2) == true,
           "Advancing token must immediately cancel prior queued I/O token")
    cancelBox.invalidate()
    expect(cancelBox.isCurrent(t2) == false, "Invalidate must cancel all active queued I/O tokens")

    // 9. AppKit FolderStackPanel native shadow & non-overlapping window geometry verification
    let parentPanel = FolderStackPanel(contentRect: parentLeft)
    parentPanel.hasShadow = true
    let childPanel = FolderStackPanel(contentRect: rightPlacement.windowFrame)
    childPanel.hasShadow = true
    expect(parentPanel.isReleasedWhenClosed == false && childPanel.isReleasedWhenClosed == false,
           "FolderStackPanel must keep isReleasedWhenClosed == false under ARC")
    expect(parentPanel.hasShadow == true && childPanel.hasShadow == true,
           "Card panels must use native WindowServer shadow with zero event-absorbing shadow padding")
    expect(parentPanel.frame.intersects(childPanel.frame) == false,
           "Adjacent parent and child FolderStackPanels must have zero overlapping window pixels")
    parentPanel.close()
    childPanel.close()
}

func testV1110DynamicListSizingInternalDropValidationAndSettings() {
    func makeEntry(_ name: String, isSubfolder: Bool = false, base: String = "/tmp/root") -> FolderStackEntry {
        let url = URL(fileURLWithPath: "\(base)/\(name)")
        return FolderStackEntry(
            url: url,
            displayName: name,
            isSubfolder: isSubfolder,
            resolvedFolderURL: nil,
            dateAdded: .distantPast,
            dateModified: .distantPast,
            dateCreated: .distantPast,
            kindDescription: isSubfolder ? "Folder" : "PDF",
            fileSize: isSubfolder ? nil : 1024
        )
    }

    let screen1440p = NSRect(x: 0, y: 0, width: 2560, height: 1415)
    let screen1080p = NSRect(x: 0, y: 0, width: 1920, height: 1055)
    let charMeasurer: (String, NSFont) -> CGFloat = { text, _ in CGFloat(text.count) * 7.2 }

    // 1. Short child folder shrinks neatly instead of wasting 300-336 pt
    let shortEntries = [makeEntry("Dev", isSubfolder: true), makeEntry("Tech", isSubfolder: true), makeEntry("Tools", isSubfolder: true)]
    let shortMetrics = FolderStackEngine.computeDynamicListCardSize(
        entries: shortEntries,
        titleText: "Equipment (3)",
        isRoot: false,
        isUnreadable: false,
        headerHeight: FolderStackEngine.listChildHeaderHeight,
        footerHeight: 0,
        screenBounds: screen1440p,
        measureTextWidth: charMeasurer
    )
    expect(shortMetrics.cardWidth <= 230, "Short child folder must shrink neatly near minChildWidth (got \(shortMetrics.cardWidth))")
    expect(shortMetrics.needsScroll == false, "3-item folder must not require scrolling")
    expect(abs(shortMetrics.cardHeight - (FolderStackEngine.listChildHeaderHeight + FolderStackEngine.listPadY * 2 + 3 * FolderStackEngine.listRowHeight)) < 0.5,
           "Dynamic height must match exact compact 24 pt rows")

    // 2. Wide folder with long filenames expands dynamically up to cap so names are NOT truncated
    let longName = "Bluetooth amplifier board - TDA7492P Wireless Bluetooth 4.0 Audio Receiver Digital Amplifier Board"
    var wide59: [FolderStackEntry] = [makeEntry(longName, isSubfolder: true)]
    for i in 1..<59 {
        wide59.append(makeEntry("Device Manual #\(i) - Specification Sheet.pdf", isSubfolder: false))
    }
    let wideMetrics1440p = FolderStackEngine.computeDynamicListCardSize(
        entries: wide59,
        titleText: "Consumer electronics (59)",
        isRoot: false,
        isUnreadable: false,
        headerHeight: FolderStackEngine.listChildHeaderHeight,
        footerHeight: 0,
        screenBounds: screen1440p,
        measureTextWidth: charMeasurer
    )
    expect(wideMetrics1440p.cardWidth >= 600 && wideMetrics1440p.cardWidth <= FolderStackEngine.listMaxWidthCap,
           "Wide folder must expand up to maxWidthCap to avoid truncating long names (got \(wideMetrics1440p.cardWidth))")
    expect(wideMetrics1440p.cardHeight <= screen1440p.height - 16.0 + 0.5,
           "Tall 59-item folder must never exceed visibleFrame vertical budget")

    // On a 1500 pt tall screen, 59 compact 24 pt rows (1428 pt + 30 pt header = 1458 pt) fit with ZERO scroll!
    let tallScreen = NSRect(x: 0, y: 0, width: 2560, height: 1500)
    let noScroll59 = FolderStackEngine.computeDynamicListCardSize(
        entries: wide59,
        titleText: "Consumer electronics (59)",
        isRoot: false,
        isUnreadable: false,
        headerHeight: FolderStackEngine.listChildHeaderHeight,
        footerHeight: 0,
        screenBounds: tallScreen,
        measureTextWidth: charMeasurer
    )
    expect(noScroll59.needsScroll == false, "59 compact 24 pt items must fit on a 1500 pt display with zero scrolling")

    // On a 1080p screen, 59 items enable scroll cleanly and stay bounded inside screen height
    let scroll1080 = FolderStackEngine.computeDynamicListCardSize(
        entries: wide59,
        titleText: "Consumer electronics (59)",
        isRoot: false,
        isUnreadable: false,
        headerHeight: FolderStackEngine.listChildHeaderHeight,
        footerHeight: 0,
        screenBounds: screen1080p,
        measureTextWidth: charMeasurer
    )
    expect(scroll1080.needsScroll == true, "59 items on 1055 pt height must enable scrolling")
    expect(scroll1080.cardHeight <= screen1080p.height - 16.0 + 0.5, "Scrolling card must stay strictly within 1080p height")
    expect(scroll1080.cardWidth <= floor(screen1080p.width * 0.48) + 0.5, "Card width must stay <= 48% of monitor width")

    // 3. Bottom-Dock root List respects available space ABOVE the Dock anchor
    let bottomAnchor = NSRect(x: 400, y: 6, width: 48, height: 54) // maxY = 60
    let bottomRoot = FolderStackEngine.computeDynamicListCardSize(
        entries: wide59,
        titleText: "Downloads (59)",
        isRoot: true,
        isUnreadable: false,
        headerHeight: FolderStackEngine.listRootHeaderHeight,
        footerHeight: 0,
        screenBounds: screen1080p,
        dockEdge: .bottom,
        anchorScreenRect: bottomAnchor,
        measureTextWidth: charMeasurer
    )
    expect(bottomRoot.cardHeight <= screen1080p.maxY - (bottomAnchor.maxY + 8.0) - 8.0 + 0.5,
           "Root List above bottom Dock must never clip past top menu bar")

    // 4. Empty, unreadable, and ultra-tiny physical screen containment (physical bounds beat visual minimums!)
    let emptyMetrics = FolderStackEngine.computeDynamicListCardSize(
        entries: [],
        titleText: "Empty (0)",
        isRoot: false,
        isUnreadable: false,
        headerHeight: FolderStackEngine.listChildHeaderHeight,
        footerHeight: 0,
        screenBounds: screen1080p,
        measureTextWidth: charMeasurer
    )
    expect(emptyMetrics.cardWidth >= 220 && emptyMetrics.needsScroll == false, "Empty folder must stay compact without scroll")

    let unreadableMetrics = FolderStackEngine.computeDynamicListCardSize(
        entries: [],
        titleText: "Private",
        isRoot: false,
        isUnreadable: true,
        headerHeight: FolderStackEngine.listChildHeaderHeight,
        footerHeight: 0,
        screenBounds: screen1080p,
        measureTextWidth: charMeasurer
    )
    expect(unreadableMetrics.cardWidth >= 240 && unreadableMetrics.contentHeight == 96, "Unreadable folder must reserve lock+button height")

    let tinyScreen = NSRect(x: 0, y: 0, width: 240, height: 180)
    let tinyRoot = FolderStackEngine.computeDynamicListCardSize(
        entries: wide59,
        titleText: "Downloads (59)",
        isRoot: true,
        isUnreadable: false,
        headerHeight: FolderStackEngine.listRootHeaderHeight,
        footerHeight: 0,
        screenBounds: tinyScreen,
        dockEdge: .left,
        measureTextWidth: charMeasurer
    )
    expect(tinyRoot.cardWidth <= tinyScreen.width - 12.0 + 0.5 && tinyRoot.cardHeight <= tinyScreen.height - 16.0 + 0.5,
           "Physical screen bounds must strictly override visual minimums on tiny screens (got \(tinyRoot.cardWidth)x\(tinyRoot.cardHeight))")

    // 4b. Codex 800 pt narrow-screen dynamic-width cascade: width compression preserves ancestors + recomputes direction!
    let narrow800 = NSRect(x: 0, y: 0, width: 800, height: 700)
    let root800 = NSRect(x: 70, y: 100, width: 248, height: 500)
    let d1_800 = FolderStackEngine.cascadeChildPlacement(
        parentCardFrame: root800,
        anchorRowFrame: NSRect(x: 76, y: 500, width: 236, height: 24),
        childCardSize: NSSize(width: 206, height: 500),
        childHeaderHeight: 30,
        preferredDirection: .right,
        screenFrame: narrow800,
        ancestorCardFrames: [root800],
        minDynamicWidth: FolderStackEngine.listMinChildWidth
    )
    let d2_800 = FolderStackEngine.cascadeChildPlacement(
        parentCardFrame: d1_800.cardFrame,
        anchorRowFrame: NSRect(x: d1_800.cardFrame.minX + 6, y: 500, width: 194, height: 24),
        childCardSize: NSSize(width: 384, height: 500),
        childHeaderHeight: 30,
        preferredDirection: d1_800.direction,
        screenFrame: narrow800,
        ancestorCardFrames: [root800, d1_800.cardFrame],
        minDynamicWidth: FolderStackEngine.listMinChildWidth
    )
    expect(narrow800.contains(d2_800.windowFrame), "Compressed D2 on 800 pt screen must stay strictly inside screen")
    expect(d2_800.direction == (d2_800.cardFrame.midX >= d1_800.cardFrame.midX ? .right : .left),
           "Final cascade direction must match true post-placement side relative to parent")
    let d3_800 = FolderStackEngine.cascadeChildPlacement(
        parentCardFrame: d2_800.cardFrame,
        anchorRowFrame: NSRect(x: d2_800.cardFrame.minX + 6, y: 500, width: 194, height: 24),
        childCardSize: NSSize(width: 384, height: 500),
        childHeaderHeight: 30,
        preferredDirection: d2_800.direction,
        screenFrame: narrow800,
        ancestorCardFrames: [root800, d1_800.cardFrame, d2_800.cardFrame],
        minDynamicWidth: FolderStackEngine.listMinChildWidth
    )
    let d4_800 = FolderStackEngine.cascadeChildPlacement(
        parentCardFrame: d3_800.cardFrame,
        anchorRowFrame: NSRect(x: d3_800.cardFrame.minX + 6, y: 500, width: 194, height: 24),
        childCardSize: NSSize(width: 384, height: 500),
        childHeaderHeight: 30,
        preferredDirection: d3_800.direction,
        screenFrame: narrow800,
        ancestorCardFrames: [root800, d1_800.cardFrame, d2_800.cardFrame, d3_800.cardFrame],
        minDynamicWidth: FolderStackEngine.listMinChildWidth
    )
    let narrowChain4 = [root800, d1_800.cardFrame, d2_800.cardFrame, d3_800.cardFrame, d4_800.cardFrame]
    for i in 0..<4 {
        var segs: [(CGFloat, CGFloat)] = [(narrowChain4[i].minX, narrowChain4[i].maxX)]
        for j in (i + 1)..<narrowChain4.count {
            let h = narrowChain4[j]
            var next: [(CGFloat, CGFloat)] = []
            for (a, b) in segs {
                if h.maxX <= a || h.minX >= b {
                    next.append((a, b))
                } else {
                    if h.minX > a { next.append((a, h.minX)) }
                    if h.maxX < b { next.append((h.maxX, b)) }
                }
            }
            segs = next
        }
        let maxExp = segs.map { $0.1 - $0.0 }.max() ?? 0
        expect(maxExp >= FolderStackEngine.minVisibleAncestorStrip - 0.5,
               "Narrow 800 pt dynamic-width cascade ancestor \(i) must keep >= 48 pt exposed (got \(maxExp) pt)")
    }

    // 5. Internal cascade drop & spring-load validation (`actionableDropURLs`, `canSpringLoad`, `negotiatedDropOperation`)
    let fm = FileManager.default
    let tmpBase = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("msd_v111_drop_test_\(UUID().uuidString)", isDirectory: true)
    let dirA = tmpBase.appendingPathComponent("FolderA", isDirectory: true)
    let dirAChild = dirA.appendingPathComponent("Child", isDirectory: true)
    let dirAGrandchild = dirAChild.appendingPathComponent("Grandchild", isDirectory: true)
    let dirB = tmpBase.appendingPathComponent("FolderB", isDirectory: true)
    let fileInA = dirA.appendingPathComponent("manual.pdf")
    let symlinkToGrandchild = dirB.appendingPathComponent("LinkToGrandchild")
    let symlinkInBToFileInA = dirB.appendingPathComponent("LinkToManual.pdf")

    defer { try? fm.removeItem(at: tmpBase) }
    do {
        try fm.createDirectory(at: dirAGrandchild, withIntermediateDirectories: true)
        try fm.createDirectory(at: dirB, withIntermediateDirectories: true)
        try Data("pdf".utf8).write(to: fileInA)
        try fm.createSymbolicLink(at: symlinkToGrandchild, withDestinationURL: dirAGrandchild)
        try fm.createSymbolicLink(at: symlinkInBToFileInA, withDestinationURL: fileInA)

        expect(FolderStackEngine.actionableDropURLs(from: [fileInA], intoDestinationFolder: dirB) == [fileInA],
               "File dropped into a different sibling folder must be actionable")
        expect(FolderStackEngine.actionableDropURLs(from: [fileInA], intoDestinationFolder: dirAChild) == [fileInA],
               "File dropped into a nested subfolder must be actionable")
        expect(FolderStackEngine.actionableDropURLs(from: [fileInA], intoDestinationFolder: dirA).isEmpty,
               "File dropped onto its own direct parent folder must be rejected as no-op")
        expect(FolderStackEngine.actionableDropURLs(from: [dirA], intoDestinationFolder: dirA).isEmpty,
               "Dropping a folder onto itself must be rejected")
        expect(FolderStackEngine.actionableDropURLs(from: [dirA], intoDestinationFolder: dirAChild).isEmpty,
               "Dropping a folder into its direct child must be rejected")
        expect(FolderStackEngine.actionableDropURLs(from: [dirA], intoDestinationFolder: dirAGrandchild).isEmpty,
               "Dropping a folder into a deep grandchild must be rejected")
        expect(FolderStackEngine.actionableDropURLs(from: [dirA], intoDestinationFolder: symlinkToGrandchild).isEmpty,
               "Dropping a folder into a symlink pointing to its own descendant must be rejected")
        expect(FolderStackEngine.actionableDropURLs(from: [dirAChild], intoDestinationFolder: dirB) == [dirAChild],
               "Moving a subfolder into an unrelated sibling folder must be allowed")
        // Symlink source identity preserved: moving `/B/LinkToManual.pdf -> /A/manual.pdf` into `/A` is valid!
        expect(FolderStackEngine.actionableDropURLs(from: [symlinkInBToFileInA], intoDestinationFolder: dirA) == [symlinkInBToFileInA],
               "Moving/copying a symlink from FolderB into its target's parent FolderA must preserve link identity and succeed")
        // Moving symlink-to-directory `/B/LinkToGrandchild -> /A/Child/Grandchild` into `/A/Child/Grandchild` moves the link itself!
        expect(FolderStackEngine.actionableDropURLs(from: [symlinkToGrandchild], intoDestinationFolder: dirAGrandchild) == [symlinkToGrandchild],
               "Moving a symlink file (not a real directory) must not be falsely blocked as a recursive directory drop")

        // Spring-load decoupled from direct drop: dragging `FolderA/manual.pdf` back over `FolderA` MUST allow spring-loading!
        expect(FolderStackEngine.canSpringLoad(sourceURLs: [fileInA], intoSubfolder: dirA) == true,
               "Dragging a file back over its own parent folder must allow spring-loading into nested subfolders")
        expect(FolderStackEngine.canSpringLoad(sourceURLs: [dirA], intoSubfolder: dirA) == false,
               "Dragging a real directory over itself must NOT spring-load")
        expect(FolderStackEngine.canSpringLoad(sourceURLs: [dirA], intoSubfolder: dirAChild) == false,
               "Dragging a real directory over its own child must NOT spring-load")
        expect(FolderStackEngine.canSpringLoad(sourceURLs: [dirA], intoSubfolder: symlinkToGrandchild) == false,
               "Dragging a real directory over a symlink to its descendant must NOT spring-load")
    } catch {
        expect(false, "Failed to set up v1.11.0 internal drop test fixture: \(error)")
    }

    // 5b. Single-source drag operation negotiation (`negotiatedDropOperation`) obeys AppKit intersection contract
    expect(FolderStackEngine.negotiatedDropOperation(sourceMask: [], optionHeld: false, isCrossVolume: false) == [],
           "Empty source mask must negotiate []")
    expect(FolderStackEngine.negotiatedDropOperation(sourceMask: [.link], optionHeld: false, isCrossVolume: false) == [],
           "Link-only source mask must negotiate [] (never fabricate .copy)")
    expect(FolderStackEngine.negotiatedDropOperation(sourceMask: [.move], optionHeld: true, isCrossVolume: false) == [],
           "Option-copy when source forbids .copy must negotiate []")
    expect(FolderStackEngine.negotiatedDropOperation(sourceMask: [.move], optionHeld: false, isCrossVolume: true) == [],
           "Cross-volume copy when source forbids .copy must negotiate []")
    expect(FolderStackEngine.negotiatedDropOperation(sourceMask: [.move, .copy], optionHeld: false, isCrossVolume: true) == .copy,
           "Cross-volume drop when .copy is permitted must announce AND execute .copy")
    expect(FolderStackEngine.negotiatedDropOperation(sourceMask: [.move, .copy], optionHeld: false, isCrossVolume: false) == .move,
           "Same-volume drop without Option must announce AND execute .move")
    expect(FolderStackEngine.negotiatedDropOperation(sourceMask: [.move, .copy], optionHeld: true, isCrossVolume: false) == .copy,
           "Same-volume drop with Option held must announce AND execute .copy")

    // 5c. Mixed-volume batch drop negotiation (`negotiateBatchDropOperation`): [V1, V2] into V1 MUST negotiate ONE uniform .copy for ALL items!
    let vol1 = NSNumber(value: 101)
    let vol2 = NSNumber(value: 202)
    let destV1 = FolderStackEngine.ResolvedDropDestination(
        url: URL(fileURLWithPath: "/Volumes/V1/Target"),
        standardizedURL: URL(fileURLWithPath: "/Volumes/V1/Target"),
        realURL: URL(fileURLWithPath: "/Volumes/V1/Target"),
        volumeID: vol1
    )
    let srcV1 = FolderStackEngine.ResolvedDragSource(
        url: URL(fileURLWithPath: "/Volumes/V1/Origin/a.pdf"),
        standardizedURL: URL(fileURLWithPath: "/Volumes/V1/Origin/a.pdf"),
        parentRealURL: URL(fileURLWithPath: "/Volumes/V1/Origin"),
        isSymlink: false,
        realURL: URL(fileURLWithPath: "/Volumes/V1/Origin/a.pdf"),
        volumeID: vol1
    )
    let srcV2 = FolderStackEngine.ResolvedDragSource(
        url: URL(fileURLWithPath: "/Volumes/V2/Origin/b.pdf"),
        standardizedURL: URL(fileURLWithPath: "/Volumes/V2/Origin/b.pdf"),
        parentRealURL: URL(fileURLWithPath: "/Volumes/V2/Origin"),
        isSymlink: false,
        realURL: URL(fileURLWithPath: "/Volumes/V2/Origin/b.pdf"),
        volumeID: vol2
    )
    expect(FolderStackEngine.negotiateBatchDropOperation(
        actionableSources: [srcV1, srcV2],
        destination: destV1,
        sourceMask: [.move, .copy],
        optionHeld: false
    ) == .copy, "Mixed-volume batch [V1, V2] into V1 must negotiate uniform .copy for entire batch (never move V1 while announcing copy)")
    expect(FolderStackEngine.negotiateBatchDropOperation(
        actionableSources: [srcV1, srcV2],
        destination: destV1,
        sourceMask: [.move],
        optionHeld: false
    ) == [], "Mixed-volume batch [V1, V2] when source forbids .copy must reject the batch cleanly")
    expect(FolderStackEngine.negotiateBatchDropOperation(
        actionableSources: [srcV1],
        destination: destV1,
        sourceMask: [.move, .copy],
        optionHeld: false
    ) == .move, "Pure same-volume batch [V1] into V1 without Option must negotiate .move")

    // 6. Root hover preference defaults to false, persists cleanly, and localizes in all 8 languages
    let suiteName = "io.github.fgomsan.MultiScreenDock.test.v111.\(UUID().uuidString)"
    let isolatedDefaults = UserDefaults(suiteName: suiteName)!
    defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }
    let testSettings = DockSettings(defaults: isolatedDefaults)
    expect(testSettings.hoverOpensFolderStacks == false, "hoverOpensFolderStacks must default to false (opt-in)")
    testSettings.hoverOpensFolderStacks = true
    expect(testSettings.hoverOpensFolderStacks == true, "hoverOpensFolderStacks must persist cleanly")
    expect(!L10n.stackHoverOpensRoot.isEmpty, "Localized stackHoverOpensRoot string must be non-empty")
}

func testV1120WindowPreviewsMatchingLayoutCorridorCacheAndSettings() {
    let screens: [NSRect] = [
        NSRect(x: 0, y: 0, width: 1728, height: 1117),
        NSRect(x: 1728, y: 0, width: 2560, height: 1440)
    ]
    let primaryH: CGFloat = 1117

    // 1. AX <-> CG bipartite matching (100% public APIs, deterministic ordering: focused -> visible -> minimized)
    let axEntries: [WindowPreviewAXRawEntry] = [
        .init(index: 0, title: "Minimized Doc", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isMinimized: true, isFocused: false, canClose: true, canMinimize: true),
        .init(index: 1, title: "Background Tab", frameQuartz: CGRect(x: 1850, y: 120, width: 1200, height: 800), isMinimized: false, isFocused: false, canClose: true, canMinimize: true),
        .init(index: 2, title: "Active Window", frameQuartz: CGRect(x: 80, y: 80, width: 1100, height: 760), isMinimized: false, isFocused: true, canClose: true, canMinimize: true)
    ]
    let cgEntries: [WindowPreviewCGRawEntry] = [
        .init(windowID: 501, title: "Active Window", frameQuartz: CGRect(x: 82, y: 80, width: 1100, height: 760), isOnScreen: true, layer: 0),
        .init(windowID: 502, title: "", frameQuartz: CGRect(x: 1852, y: 121, width: 1200, height: 800), isOnScreen: true, layer: 0),
        .init(windowID: 503, title: "Tiny Helper", frameQuartz: CGRect(x: 0, y: 0, width: 40, height: 30), isOnScreen: true, layer: 0),
        .init(windowID: 504, title: "Floating Palette", frameQuartz: CGRect(x: 200, y: 200, width: 400, height: 300), isOnScreen: true, layer: 3),
        .init(windowID: 505, title: "Other Space Window", frameQuartz: CGRect(x: 2000, y: 150, width: 1000, height: 700), isOnScreen: true, layer: 0)
    ]

    let merged = WindowPreviewMath.mergeWindows(
        pid: 4242,
        appName: "Safari",
        axWindows: axEntries,
        cgWindows: cgEntries,
        screenFramesAppKit: screens,
        primaryScreenHeight: primaryH
    )
    expect(merged.descriptors.count == 4, "Should include 3 AX windows + 1 unmatched on-screen layer-0 CG window, skipping tiny & layer-3 helpers")
    expect(merged.descriptors[0].title == "Active Window" && merged.descriptors[0].windowID == 501 && merged.descriptors[0].isFocused,
           "Focused window must sort first and pair with CGWindowID 501")
    expect(merged.descriptors[0].screenIndex == 1, "Active Window on primary display must report Display 1")
    expect(merged.descriptors[1].windowID == 502 && merged.descriptors[1].screenIndex == 2,
           "Frame proximity match must pair Background Tab with untitled CGWindowID 502 on Display 2")
    expect(merged.descriptors[2].windowID == 505 && merged.descriptors[2].title == "Other Space Window" && !merged.descriptors[2].canRaise,
           "Unmatched CG window should remain selectable with app activation fallback")
    expect(merged.descriptors[3].isMinimized && merged.descriptors[3].screenIndex == nil,
           "Minimized window must sort last with nil display index")
    expect(merged.matchedAXIndicesByDescriptorID[merged.descriptors[0].id] == 2,
           "Matched AX index map must preserve original AX index for Active Window")

    // 1b. Regression (Codex Round 2 P1): swapped-position windows A & B with distinct titles MUST pair by title (A->101, B->102), NEVER cross-wire by geometry!
    let swappedAX: [WindowPreviewAXRawEntry] = [
        .init(index: 0, title: "Doc A", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isMinimized: false, isFocused: false, canClose: true, canMinimize: true),
        .init(index: 1, title: "Doc B", frameQuartz: CGRect(x: 1000, y: 100, width: 900, height: 700), isMinimized: false, isFocused: false, canClose: true, canMinimize: true)
    ]
    let swappedCG: [WindowPreviewCGRawEntry] = [
        .init(windowID: 101, title: "Doc A", frameQuartz: CGRect(x: 1000, y: 100, width: 900, height: 700), isOnScreen: true, layer: 0),
        .init(windowID: 102, title: "Doc B", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isOnScreen: true, layer: 0)
    ]
    let swappedMerged = WindowPreviewMath.mergeWindows(
        pid: 4242,
        appName: "Pages",
        axWindows: swappedAX,
        cgWindows: swappedCG,
        screenFramesAppKit: screens,
        primaryScreenHeight: primaryH
    )
    expect(swappedMerged.descriptors.count == 2, "Swapped A & B must produce 2 accurately paired descriptors")
    if let dA = swappedMerged.descriptors.first(where: { $0.title == "Doc A" }),
       let dB = swappedMerged.descriptors.first(where: { $0.title == "Doc B" }) {
        expect(dA.windowID == 101 && dB.windowID == 102,
               "Swapped positions with distinct titles MUST pair Doc A -> 101 and Doc B -> 102 (never cross-wire by geometry)")
    } else {
        expect(false, "Expected Doc A and Doc B in swapped merge")
    }

    // 1c. Regression (Codex Round 2 P1): contradictory non-empty titles at the EXACT same frame MUST NOT pair!
    let conflictAX: [WindowPreviewAXRawEntry] = [
        .init(index: 0, title: "Window Alpha", frameQuartz: CGRect(x: 200, y: 200, width: 800, height: 600), isMinimized: false, isFocused: false, canClose: true, canMinimize: true)
    ]
    let conflictCG: [WindowPreviewCGRawEntry] = [
        .init(windowID: 777, title: "Window Beta", frameQuartz: CGRect(x: 200, y: 200, width: 800, height: 600), isOnScreen: true, layer: 0)
    ]
    let conflictMerged = WindowPreviewMath.mergeWindows(
        pid: 4242,
        appName: "Editor",
        axWindows: conflictAX,
        cgWindows: conflictCG,
        screenFramesAppKit: screens,
        primaryScreenHeight: primaryH
    )
    expect(conflictMerged.descriptors.count == 2, "Contradictory titles at identical frame must remain separate")
    expect(conflictMerged.descriptors.first(where: { $0.title == "Window Alpha" })?.windowID == 0,
           "Window Alpha must NOT inherit contradictory Window Beta thumbnail ID 777")
    expect(conflictMerged.descriptors.first(where: { $0.windowID == 777 })?.canClose == false,
           "Window Beta CG entry must NOT inherit contradictory Window Alpha destructive Close action")

    // 1c-bis. Regression (Codex Round 3 P1): duplicate identical titles at identical frames with inverted CG order MUST NOT guess by array index!
    let dupTitleAX: [WindowPreviewAXRawEntry] = [
        .init(index: 0, title: "Informe", frameQuartz: CGRect(x: 300, y: 200, width: 900, height: 700), isMinimized: false, isFocused: false, canClose: true, canMinimize: true),
        .init(index: 1, title: "Informe", frameQuartz: CGRect(x: 300, y: 200, width: 900, height: 700), isMinimized: false, isFocused: false, canClose: true, canMinimize: true)
    ]
    let dupTitleCG: [WindowPreviewCGRawEntry] = [
        .init(windowID: 802, title: "Informe", frameQuartz: CGRect(x: 300, y: 200, width: 900, height: 700), isOnScreen: true, layer: 0),
        .init(windowID: 801, title: "Informe", frameQuartz: CGRect(x: 300, y: 200, width: 900, height: 700), isOnScreen: true, layer: 0)
    ]
    let dupTitleMerged = WindowPreviewMath.mergeWindows(
        pid: 4242,
        appName: "Word",
        axWindows: dupTitleAX,
        cgWindows: dupTitleCG,
        screenFramesAppKit: screens,
        primaryScreenHeight: primaryH
    )
    expect(dupTitleMerged.descriptors.count == 4,
           "Duplicate identical titles at identical frames must reject ambiguous pairing rather than guessing by array index")
    expect(dupTitleMerged.descriptors.filter { $0.canClose && $0.windowID > 0 }.isEmpty,
           "No ambiguous duplicate-title/duplicate-frame entry may bind a live thumbnail windowID to destructive Close actions")

    // 1c-ter. Regression (Codex Round 4 P1): cascading runner-up ties (AX x=99,101 vs CG x=100,97,97 all titled "Informe") MUST NOT fall through to Y/Z!
    let cascadeTieAX: [WindowPreviewAXRawEntry] = [
        .init(index: 0, title: "Informe", frameQuartz: CGRect(x: 99, y: 200, width: 900, height: 700), isMinimized: false, isFocused: false, canClose: true, canMinimize: true),
        .init(index: 1, title: "Informe", frameQuartz: CGRect(x: 101, y: 200, width: 900, height: 700), isMinimized: false, isFocused: false, canClose: true, canMinimize: true)
    ]
    let cascadeTieCG: [WindowPreviewCGRawEntry] = [
        .init(windowID: 901, title: "Informe", frameQuartz: CGRect(x: 100, y: 200, width: 900, height: 700), isOnScreen: true, layer: 0),
        .init(windowID: 902, title: "Informe", frameQuartz: CGRect(x: 97, y: 200, width: 900, height: 700), isOnScreen: true, layer: 0),
        .init(windowID: 903, title: "Informe", frameQuartz: CGRect(x: 97, y: 200, width: 900, height: 700), isOnScreen: true, layer: 0)
    ]
    let cascadeTieMerged = WindowPreviewMath.mergeWindows(
        pid: 4242,
        appName: "Word",
        axWindows: cascadeTieAX,
        cgWindows: cascadeTieCG,
        screenFramesAppKit: screens,
        primaryScreenHeight: primaryH
    )
    expect(cascadeTieMerged.descriptors.filter { $0.canClose && $0.windowID > 0 }.isEmpty,
           "Strict mutual-unique-best matching must never cascade down to tied runner-up CG windows (Y/Z)")
    expect(cascadeTieMerged.descriptors.count == 5,
           "All 2 AX windows and 3 CG windows must remain cleanly separated when top candidate X ties")

    // 1d. Regression (Codex Round 1 P1): ambiguous single-remaining AX + CG windows with different frames & titles MUST NOT cross-pair!
    let ambiguousAX: [WindowPreviewAXRawEntry] = [
        .init(index: 0, title: "Secret Draft A", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isMinimized: false, isFocused: false, canClose: true, canMinimize: true)
    ]
    let ambiguousCG: [WindowPreviewCGRawEntry] = [
        .init(windowID: 999, title: "Completely Different Window B", frameQuartz: CGRect(x: 1900, y: 200, width: 1200, height: 800), isOnScreen: true, layer: 0)
    ]
    let ambiguousMerged = WindowPreviewMath.mergeWindows(
        pid: 4242,
        appName: "Notes",
        axWindows: ambiguousAX,
        cgWindows: ambiguousCG,
        screenFramesAppKit: screens,
        primaryScreenHeight: primaryH
    )
    expect(ambiguousMerged.descriptors.count == 2,
           "Ambiguous mismatched single AX and single CG window must remain separate rather than cross-pairing thumbnail B to action A")
    if let descA = ambiguousMerged.descriptors.first(where: { $0.title == "Secret Draft A" }),
       let descB = ambiguousMerged.descriptors.first(where: { $0.windowID == 999 }) {
        expect(descA.windowID == 0 && descA.canClose, "Unmatched AX window keeps its AX actions with windowID == 0 (no wrong thumbnail)")
        expect(descB.title == "Completely Different Window B" && !descB.canClose && !descB.canRaise,
               "Unmatched CG window keeps its thumbnail windowID without destructive AX actions")
    } else {
        expect(false, "Expected both separate descriptors A and B in ambiguous merge")
    }

    // 2. Capture pixel sizing preserves aspect ratio and stays inside Retina bounds
    let widePx = WindowPreviewMath.capturePixelSize(forWindowFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
    expect(widePx.width == 448 && widePx.height == 252, "16:9 capture should scale cleanly to 448x252 without stretching")
    let tallPx = WindowPreviewMath.capturePixelSize(forWindowFrame: CGRect(x: 0, y: 0, width: 600, height: 1200))
    expect(tallPx.height == 280 && tallPx.width == 140, "Tall portrait capture should preserve 1:2 ratio inside 280 px max height")
    let minPx = WindowPreviewMath.capturePixelSize(forWindowFrame: CGRect(x: 0, y: 0, width: 2000, height: 80))
    expect(minPx.width <= 448 && minPx.height >= 64, "Ultra-thin window must clamp minimum capture height >= 64 px")

    // 3. Popover layout math across Bottom, Left, Right edges + clamping + scroll activation + footer spacing
    let visible = NSRect(x: 0, y: 0, width: 1280, height: 800)
    let bottomAnchor = NSRect(x: 1180, y: 10, width: 44, height: 44)
    let bottomBar = NSRect(x: 340, y: 6, width: 920, height: 56)
    let bottomLayout = WindowPreviewMath.computePopoverLayout(
        cardCount: 3,
        useThumbnailCards: true,
        hasFooterHint: false,
        anchorScreenRect: bottomAnchor,
        dockBarScreenRect: bottomBar,
        screenVisibleFrame: visible,
        edge: .bottom
    )
    expect(!bottomLayout.isVerticalStack && !bottomLayout.needsScroll, "3 thumbnail cards on 1280px screen should fit horizontally without scroll")
    expect(bottomLayout.windowFrame.maxX <= visible.maxX - WindowPreviewMath.screenMargin + 0.5,
           "Bottom popover near right edge must clamp inside visibleFrame")
    expect(bottomLayout.windowFrame.minY >= bottomBar.maxY + WindowPreviewMath.anchorGap - 0.5,
           "Bottom popover must float cleanly above the Dock bar")
    expect(bottomLayout.footerFrame == nil, "No footer frame when hasFooterHint == false")

    let crowdedBottom = WindowPreviewMath.computePopoverLayout(
        cardCount: 10,
        useThumbnailCards: true,
        hasFooterHint: true,
        anchorScreenRect: NSRect(x: 600, y: 10, width: 44, height: 44),
        dockBarScreenRect: bottomBar,
        screenVisibleFrame: visible,
        edge: .bottom
    )
    expect(crowdedBottom.needsScroll, "10 thumbnail cards on 1280px screen must enable horizontal scroll")
    expect(crowdedBottom.windowFrame.width <= visible.width - WindowPreviewMath.screenMargin * 2 + 0.5,
           "Crowded bottom popover must never overflow visibleFrame width")
    if let fFrame = crowdedBottom.footerFrame {
        expect(crowdedBottom.scrollViewportFrame.minY >= fFrame.maxY + WindowPreviewMath.footerGap - 0.5,
               "Scroll viewport must sit strictly above footer button with zero overlap")
    } else {
        expect(false, "Expected footerFrame when hasFooterHint == true")
    }

    let leftLayout = WindowPreviewMath.computePopoverLayout(
        cardCount: 6,
        useThumbnailCards: true,
        hasFooterHint: false,
        anchorScreenRect: NSRect(x: 10, y: 380, width: 44, height: 44),
        dockBarScreenRect: NSRect(x: 6, y: 120, width: 56, height: 560),
        screenVisibleFrame: visible,
        edge: .left
    )
    expect(leftLayout.isVerticalStack && leftLayout.needsScroll, "6 tall cards on 800px height Left Dock must stack vertically and scroll")
    expect(leftLayout.windowFrame.minX >= 62 + WindowPreviewMath.anchorGap - 0.5,
           "Left Dock popover must float to the right of the Dock bar")
    expect(leftLayout.windowFrame.minY >= visible.minY + WindowPreviewMath.screenMargin - 0.5
        && leftLayout.windowFrame.maxY <= visible.maxY - WindowPreviewMath.screenMargin + 0.5,
           "Left Dock popover must clamp vertically inside visibleFrame")

    let rightLayout = WindowPreviewMath.computePopoverLayout(
        cardCount: 2,
        useThumbnailCards: false,
        hasFooterHint: true,
        anchorScreenRect: NSRect(x: 1226, y: 380, width: 44, height: 44),
        dockBarScreenRect: NSRect(x: 1218, y: 120, width: 56, height: 560),
        screenVisibleFrame: visible,
        edge: .right
    )
    expect(rightLayout.isVerticalStack && !rightLayout.needsScroll, "2 compact title cards on Right Dock must stack cleanly without scroll")
    expect(rightLayout.cardSize.height == WindowPreviewMath.compactCardHeight, "Compact fallback must use compactCardHeight")
    expect(rightLayout.windowFrame.maxX <= 1218 - WindowPreviewMath.anchorGap + 0.5,
           "Right Dock popover must float to the left of the Dock bar")

    // 3b. Regression (Codex P2 #10): classic ("Always") scrollbar thickness must expand cross-axis viewport so cards are never clipped
    let legacyCrowdedBottom = WindowPreviewMath.computePopoverLayout(
        cardCount: 10,
        useThumbnailCards: true,
        hasFooterHint: false,
        anchorScreenRect: NSRect(x: 600, y: 10, width: 44, height: 44),
        dockBarScreenRect: bottomBar,
        screenVisibleFrame: visible,
        edge: .bottom,
        legacyScrollerThickness: 15.0
    )
    expect(legacyCrowdedBottom.needsScroll, "10 cards with legacy scrollbars must scroll horizontally")
    expect(legacyCrowdedBottom.scrollViewportFrame.height >= WindowPreviewMath.thumbCardHeight + 14.5,
           "Classic horizontal scrollbar must add 15 pt height so bottom titles are never clipped")

    let legacyCrowdedLeft = WindowPreviewMath.computePopoverLayout(
        cardCount: 6,
        useThumbnailCards: true,
        hasFooterHint: false,
        anchorScreenRect: NSRect(x: 10, y: 380, width: 44, height: 44),
        dockBarScreenRect: NSRect(x: 6, y: 120, width: 56, height: 560),
        screenVisibleFrame: visible,
        edge: .left,
        legacyScrollerThickness: 15.0
    )
    expect(legacyCrowdedLeft.needsScroll, "6 tall cards with legacy scrollbars on Left Dock must scroll vertically")
    expect(legacyCrowdedLeft.scrollViewportFrame.width >= WindowPreviewMath.thumbCardWidth + 14.5,
           "Classic vertical scrollbar must add 15 pt width so right-side close buttons are never clipped")

    // 4. Trapezoidal keep-alive bridging corridor across all 3 edges (Codex P2 #5 regression)
    let widePopoverBottom = NSRect(x: 12, y: 72, width: 1256, height: 202)
    let midBottomAnchor = NSRect(x: 600, y: 10, width: 44, height: 44)
    expect(WindowPreviewMath.isPointInKeepAliveCorridor(
        point: NSPoint(x: midBottomAnchor.midX, y: 62),
        anchorRect: midBottomAnchor,
        popoverRect: widePopoverBottom,
        edge: .bottom
    ), "Pointer crossing straight up between Bottom Dock icon and popover must stay alive")
    expect(WindowPreviewMath.isPointInKeepAliveCorridor(
        point: NSPoint(x: 820, y: 66),
        anchorRect: midBottomAnchor,
        popoverRect: widePopoverBottom,
        edge: .bottom
    ), "Pointer moving diagonally upward toward a side card inside the trapezoid must stay alive")
    expect(!WindowPreviewMath.isPointInKeepAliveCorridor(
        point: NSPoint(x: 1000, y: 30),
        anchorRect: midBottomAnchor,
        popoverRect: widePopoverBottom,
        edge: .bottom
    ), "Pointer hovering a different Dock tile (e.g. Trash at x=1000, y=30) must NOT be trapped inside corridor")
    expect(!WindowPreviewMath.isPointInKeepAliveCorridor(
        point: NSPoint(x: 50, y: 750),
        anchorRect: bottomAnchor,
        popoverRect: bottomLayout.windowFrame,
        edge: .bottom
    ), "Pointer far away from Bottom Dock and popover must NOT stay in corridor")
    expect(WindowPreviewMath.isPointInKeepAliveCorridor(
        point: NSPoint(x: 66, y: 400),
        anchorRect: NSRect(x: 10, y: 380, width: 44, height: 44),
        popoverRect: leftLayout.windowFrame,
        edge: .left
    ), "Pointer crossing the gap on Left Dock must stay alive")
    expect(!WindowPreviewMath.isPointInKeepAliveCorridor(
        point: NSPoint(x: 24, y: 680),
        anchorRect: NSRect(x: 10, y: 380, width: 44, height: 44),
        popoverRect: leftLayout.windowFrame,
        edge: .left
    ), "Pointer on a different Left Dock tile must NOT stay in corridor")
    expect(WindowPreviewMath.isPointInKeepAliveCorridor(
        point: NSPoint(x: 1212, y: 400),
        anchorRect: NSRect(x: 1226, y: 380, width: 44, height: 44),
        popoverRect: rightLayout.windowFrame,
        edge: .right
    ), "Pointer crossing the gap on Right Dock must stay alive")

    // 5. Thumbnail cache TTL expiration, epoch invalidation (Codex P2 #3), eviction, and clear
    let cache = WindowPreviewThumbnailCache(ttl: 1.5, maxEntries: 2)
    let imgA = NSImage(size: NSSize(width: 10, height: 10))
    let imgB = NSImage(size: NSSize(width: 10, height: 10))
    let imgC = NSImage(size: NSSize(width: 10, height: 10))
    let keyA = WindowPreviewThumbnailCache.cacheKey(windowID: 1, frame: CGRect(x: 0, y: 0, width: 800, height: 600))
    let keyB = WindowPreviewThumbnailCache.cacheKey(windowID: 2, frame: CGRect(x: 0, y: 0, width: 800, height: 600))
    let keyC = WindowPreviewThumbnailCache.cacheKey(windowID: 3, frame: CGRect(x: 0, y: 0, width: 800, height: 600))
    let epoch0 = cache.currentEpoch()
    expect(cache.store(imgA, forKey: keyA, expectedEpoch: epoch0, now: 100.0), "Store with matching epoch must succeed")
    cache.store(imgB, forKey: keyB, expectedEpoch: epoch0, now: 100.5)
    expect(cache.image(forKey: keyA, now: 101.0) != nil, "Thumbnail must hit cache within TTL")
    expect(cache.image(forKey: keyA, now: 102.0) == nil, "Thumbnail must expire after TTL")
    cache.store(imgA, forKey: keyA, now: 103.0)
    cache.store(imgB, forKey: keyB, now: 103.2)
    cache.store(imgC, forKey: keyC, now: 103.4)
    expect(cache.image(forKey: keyA, now: 103.5) == nil && cache.image(forKey: keyC, now: 103.5) != nil,
           "Cache must evict oldest entry when maxEntries is exceeded")
    cache.clear()
    expect(cache.image(forKey: keyC, now: 103.5) == nil, "Cache clear must remove all thumbnails")
    expect(!cache.store(imgA, forKey: keyA, expectedEpoch: epoch0, now: 103.6),
           "In-flight capture from pre-clear epoch must be rejected after clearCache()")
    expect(cache.image(forKey: keyA, now: 103.6) == nil,
           "Cache must remain empty after rejecting stale-epoch store")

    // 6. Opt-in default, App Store / Sandbox strict gating, and 8-language localization
    let suiteName = "io.github.fgomsan.MultiScreenDock.test.v112.\(UUID().uuidString)"
    let isolatedDefaults = UserDefaults(suiteName: suiteName)!
    defer {
        isolatedDefaults.removePersistentDomain(forName: suiteName)
        DockSettings.overrideIsAppStoreBuildForTesting = nil
        DockSettings.overrideIsSandboxedForTesting = nil
    }
    let testSettings = DockSettings(defaults: isolatedDefaults)
    DockSettings.overrideIsAppStoreBuildForTesting = false
    DockSettings.overrideIsSandboxedForTesting = false
    expect(testSettings.showWindowPreviewsOnHover == false, "showWindowPreviewsOnHover must default to false (100% opt-in)")
    testSettings.showWindowPreviewsOnHover = true
    expect(testSettings.showWindowPreviewsOnHover == true, "showWindowPreviewsOnHover must persist cleanly in Direct/Homebrew builds")
    DockSettings.overrideIsAppStoreBuildForTesting = true
    expect(testSettings.showWindowPreviewsOnHover == false, "showWindowPreviewsOnHover must be strictly false in Mac App Store builds")
    DockSettings.overrideIsAppStoreBuildForTesting = false
    DockSettings.overrideIsSandboxedForTesting = true
    expect(testSettings.showWindowPreviewsOnHover == false, "showWindowPreviewsOnHover must be strictly false in App Sandbox")
    DockSettings.overrideIsSandboxedForTesting = false

    let prevLang = DockSettings.shared.appLanguage
    defer { DockSettings.shared.appLanguage = prevLang }
    for lang in AppLanguage.allCases where lang != .system {
        DockSettings.shared.appLanguage = lang
        expect(!L10n.showWindowPreviewsOnHover.isEmpty, "L10n.showWindowPreviewsOnHover non-empty for \(lang.rawValue)")
        expect(!L10n.windowPreviewMinimizedBadge.isEmpty, "L10n.windowPreviewMinimizedBadge non-empty for \(lang.rawValue)")
        expect(!L10n.windowPreviewDisplayBadge(2).isEmpty, "L10n.windowPreviewDisplayBadge non-empty for \(lang.rawValue)")
        expect(!L10n.windowPreviewCloseAction.isEmpty, "L10n.windowPreviewCloseAction non-empty for \(lang.rawValue)")
        expect(!L10n.windowPreviewMinimizeAction.isEmpty, "L10n.windowPreviewMinimizeAction non-empty for \(lang.rawValue)")
        expect(!L10n.windowPreviewEnableThumbnailsHint.isEmpty, "L10n.windowPreviewEnableThumbnailsHint non-empty for \(lang.rawValue)")
        expect(!L10n.windowPreviewEnableAccessibilityHint.isEmpty, "L10n.windowPreviewEnableAccessibilityHint non-empty for \(lang.rawValue)")
    }
}

func testV1121StaleProcessLivenessAndAccessibilityGuidance() {
    // 1. Pure ProcessLivenessEvaluator truth table (dead Wine PID, zombie SZOMB, reused PID, sandbox EPERM)
    expect(!ProcessLivenessEvaluator.isLiveProcess(pid: 0, isTerminated: false, launchDateEpoch: nil, kernelProbe: .alive(isZombie: false, startTimeEpoch: 1000)),
           "PID 0 must never be treated as live")
    expect(!ProcessLivenessEvaluator.isLiveProcess(pid: -1, isTerminated: false, launchDateEpoch: nil, kernelProbe: .alive(isZombie: false, startTimeEpoch: 1000)),
           "Negative PID must never be treated as live")
    expect(!ProcessLivenessEvaluator.isLiveProcess(pid: 4242, isTerminated: true, launchDateEpoch: 1000, kernelProbe: .alive(isZombie: false, startTimeEpoch: 1000)),
           "Terminated NSRunningApplication must never be treated as live")
    expect(!ProcessLivenessEvaluator.isLiveProcess(pid: 4242, isTerminated: false, launchDateEpoch: 1000, kernelProbe: .notFound),
           "Stale LaunchServices entry with dead kernel PID (ESRCH) must be pruned")
    expect(!ProcessLivenessEvaluator.isLiveProcess(pid: 4242, isTerminated: false, launchDateEpoch: 1000, kernelProbe: .alive(isZombie: true, startTimeEpoch: 1000)),
           "Zombie kernel process (SZOMB) must be pruned even if isTerminated is false")
    expect(!ProcessLivenessEvaluator.isLiveProcess(pid: 4242, isTerminated: false, launchDateEpoch: 1000, kernelProbe: .alive(isZombie: false, startTimeEpoch: 1500)),
           "Reused PID whose kernel start time is >30s after launchDate must be pruned")
    expect(ProcessLivenessEvaluator.isLiveProcess(pid: 4242, isTerminated: false, launchDateEpoch: 1000, kernelProbe: .alive(isZombie: false, startTimeEpoch: 1002)),
           "Live non-zombie process within start-time tolerance must be kept")
    expect(ProcessLivenessEvaluator.isLiveProcess(pid: 4242, isTerminated: false, launchDateEpoch: nil, kernelProbe: .alive(isZombie: false, startTimeEpoch: 1000)),
           "Live process without launchDate (e.g. Finder) must be kept")
    expect(ProcessLivenessEvaluator.isLiveProcess(pid: 4242, isTerminated: false, launchDateEpoch: 1000, kernelProbe: .permissionDenied),
           "Sandbox EPERM probe fallback must preserve non-terminated app")

    // 2. Real macOS kernel probe on current test process & impossible dead PID
    let selfPID = ProcessInfo.processInfo.processIdentifier
    let selfProbe = DockModelReader.probeKernelProcess(selfPID)
    switch selfProbe {
    case .alive(let isZombie, let startSec):
        expect(!isZombie, "Current running test process must not be reported as zombie")
        expect((startSec ?? 0) > 0, "Current running test process must report a valid kernel start timestamp")
    default:
        expect(false, "Current running test process must probe as .alive, got \(selfProbe)")
    }
    expect(DockModelReader.probeKernelProcess(-1) == .notFound, "probeKernelProcess(-1) must return .notFound")
    expect(DockModelReader.probeKernelProcess(0) == .notFound, "probeKernelProcess(0) must return .notFound")
    expect(DockModelReader.probeKernelProcess(999_999) == .notFound, "probeKernelProcess(999999) must return .notFound")
    expect(DockModelReader.isLiveRunningApplication(NSRunningApplication.current),
           "NSRunningApplication.current must pass isLiveRunningApplication")
    let sig1 = DockModelReader.shared.liveRegularAppsSignature()
    let sig2 = DockModelReader.shared.liveRegularAppsSignature()
    expect(sig1.contains("#"), "liveRegularAppsSignature must encode frontmost PID and regular entries")
    expect(sig1 == sig2, "Consecutive liveRegularAppsSignature calls must be deterministic")

    // 3. Accessibility guidance localization across all 8 languages
    let prevLang = DockSettings.shared.appLanguage
    defer { DockSettings.shared.appLanguage = prevLang }
    for lang in AppLanguage.allCases where lang != .system {
        DockSettings.shared.appLanguage = lang
        expect(!L10n.accessibilityRequiredTitle.isEmpty, "L10n.accessibilityRequiredTitle non-empty for \(lang.rawValue)")
        let msg = L10n.accessibilityRequiredMessage(L10n.showNotificationBadges)
        expect(!msg.isEmpty && msg.contains(L10n.showNotificationBadges),
               "L10n.accessibilityRequiredMessage must embed feature name for \(lang.rawValue)")
        expect(!L10n.openAccessibilitySettings.isEmpty, "L10n.openAccessibilitySettings non-empty for \(lang.rawValue)")
        expect(!L10n.laterButton.isEmpty, "L10n.laterButton non-empty for \(lang.rawValue)")
    }
}

func testV1122PreviewDeduplicationAndMinimizedThumbnails() {
    let primaryH: CGFloat = 1440
    let screens: [NSRect] = [
        NSRect(x: 0, y: 0, width: 2560, height: 1440),
        NSRect(x: 2560, y: 0, width: 2560, height: 1440)
    ]

    // 1. Apple Mail (#14 shot2): AX subtitle ("Toutes les boîtes – 4608 messages") + CG base title ("Toutes les boîtes")
    //    + hidden off-screen cached sheet ("Nettoyage de Mail iCloud", isOnScreen=false) must merge into ONE card!
    let mailAX: [WindowPreviewAXRawEntry] = [
        .init(index: 0, title: "Toutes les boîtes – 4608 messages, 2 non lus", frameQuartz: CGRect(x: 120, y: 80, width: 1400, height: 900), isMinimized: false, isFocused: true, canClose: true, canMinimize: true)
    ]
    let mailCG: [WindowPreviewCGRawEntry] = [
        .init(windowID: 2001, title: "Toutes les boîtes", frameQuartz: CGRect(x: 120, y: 80, width: 1400, height: 900), isOnScreen: true, layer: 0),
        .init(windowID: 2002, title: "Nettoyage de Mail iCloud", frameQuartz: CGRect(x: 500, y: 200, width: 620, height: 740), isOnScreen: false, layer: 0)
    ]
    let mailMerged = WindowPreviewMath.mergeWindows(
        pid: 1111,
        appName: "Mail",
        axWindows: mailAX,
        cgWindows: mailCG,
        screenFramesAppKit: screens,
        primaryScreenHeight: primaryH
    )
    expect(mailMerged.descriptors.count == 1, "Mail single open window + off-screen sheet must produce exactly 1 preview card, got \(mailMerged.descriptors.count)")
    expect(mailMerged.descriptors.first?.windowID == 2001, "Mail card must bind live CGWindowID 2001")
    expect(mailMerged.descriptors.first?.canClose == true, "Mail card must retain AX Close/Minimize actions")

    // 2. ChatGPT (#14 shot3): AX generic app title ("ChatGPT") + CG conversation title ("Lancer le tri Google Drive")
    //    at exact same frame must merge into ONE card preferring the specific CG title!
    let chatAX: [WindowPreviewAXRawEntry] = [
        .init(index: 0, title: "ChatGPT", frameQuartz: CGRect(x: 300, y: 100, width: 1200, height: 850), isMinimized: false, isFocused: true, canClose: true, canMinimize: true)
    ]
    let chatCG: [WindowPreviewCGRawEntry] = [
        .init(windowID: 3001, title: "Lancer le tri Google Drive", frameQuartz: CGRect(x: 300, y: 100, width: 1200, height: 850), isOnScreen: true, layer: 0)
    ]
    let chatMerged = WindowPreviewMath.mergeWindows(
        pid: 2222,
        appName: "ChatGPT",
        axWindows: chatAX,
        cgWindows: chatCG,
        screenFramesAppKit: screens,
        primaryScreenHeight: primaryH
    )
    expect(chatMerged.descriptors.count == 1, "ChatGPT single window must merge into 1 preview card, got \(chatMerged.descriptors.count)")
    expect(chatMerged.descriptors.first?.windowID == 3001, "ChatGPT card must bind CGWindowID 3001")
    expect(chatMerged.descriptors.first?.title == "Lancer le tri Google Drive",
           "ChatGPT card must display the specific CG conversation title instead of generic app name")

    // 3. Electron / Claude hidden backing clone at identical frame (onScreen=false vs onScreen=true) + hidden helpers
    let claudeAX: [WindowPreviewAXRawEntry] = [
        .init(index: 0, title: "Claude", frameQuartz: CGRect(x: 200, y: 60, width: 1542, height: 962), isMinimized: false, isFocused: true, canClose: true, canMinimize: true)
    ]
    let claudeCG: [WindowPreviewCGRawEntry] = [
        .init(windowID: 4001, title: "", frameQuartz: CGRect(x: 200, y: 60, width: 1542, height: 962), isOnScreen: false, layer: 0),
        .init(windowID: 4002, title: "", frameQuartz: CGRect(x: 200, y: 60, width: 1542, height: 962), isOnScreen: true, layer: 0),
        .init(windowID: 4003, title: "", frameQuartz: CGRect(x: 400, y: 200, width: 900, height: 700), isOnScreen: false, layer: 0)
    ]
    let claudeMerged = WindowPreviewMath.mergeWindows(
        pid: 3333,
        appName: "Claude",
        axWindows: claudeAX,
        cgWindows: claudeCG,
        screenFramesAppKit: screens,
        primaryScreenHeight: primaryH
    )
    expect(claudeMerged.descriptors.count == 1, "Electron app with hidden backing clone + helpers must produce 1 card, got \(claudeMerged.descriptors.count)")
    expect(claudeMerged.descriptors.first?.windowID == 4002,
           "State alignment bonus must select on-screen CGWindowID 4002 over hidden clone 4001")

    // 4. App with 0 AX windows + 1 hidden off-screen CG window (Obsidian) must produce 0 phantom cards!
    let obsidianMerged = WindowPreviewMath.mergeWindows(
        pid: 4444,
        appName: "Obsidian",
        axWindows: [],
        cgWindows: [
            .init(windowID: 5001, title: "", frameQuartz: CGRect(x: 0, y: 617, width: 500, height: 500), isOnScreen: false, layer: 0)
        ],
        screenFramesAppKit: screens,
        primaryScreenHeight: primaryH
    )
    expect(obsidianMerged.descriptors.isEmpty, "Hidden off-screen CG window with 0 AX windows must produce 0 phantom cards")

    // 5. Minimized Music / Outlook window (#14 shot1) must pair with its off-screen CGWindowID for thumbnail capture!
    let musicAX: [WindowPreviewAXRawEntry] = [
        .init(index: 0, title: "Musique", frameQuartz: CGRect(x: 150, y: 120, width: 1100, height: 760), isMinimized: true, isFocused: false, canClose: true, canMinimize: true)
    ]
    let musicCG: [WindowPreviewCGRawEntry] = [
        .init(windowID: 6001, title: "", frameQuartz: CGRect(x: 150, y: 120, width: 1100, height: 760), isOnScreen: false, layer: 0)
    ]
    let musicMerged = WindowPreviewMath.mergeWindows(
        pid: 5555,
        appName: "Musique",
        axWindows: musicAX,
        cgWindows: musicCG,
        screenFramesAppKit: screens,
        primaryScreenHeight: primaryH
    )
    expect(musicMerged.descriptors.count == 1, "Minimized Music window must produce 1 card")
    expect(musicMerged.descriptors.first?.windowID == 6001 && musicMerged.descriptors.first?.isMinimized == true,
           "Minimized Music window must bind its exact off-screen CGWindowID 6001 for live/cached thumbnail preview")

    // 6. Safety invariants (Codex v1.12.2 Round 1 P1/P2 regressions):
    // 6a. Two identical-frame ChatGPT windows MUST remain unpaired
    let twoChatAX: [WindowPreviewAXRawEntry] = [
        .init(index: 0, title: "ChatGPT", frameQuartz: CGRect(x: 300, y: 100, width: 1200, height: 850), isMinimized: false, isFocused: false, canClose: true, canMinimize: true),
        .init(index: 1, title: "ChatGPT", frameQuartz: CGRect(x: 300, y: 100, width: 1200, height: 850), isMinimized: false, isFocused: false, canClose: true, canMinimize: true)
    ]
    let twoChatCG: [WindowPreviewCGRawEntry] = [
        .init(windowID: 7001, title: "Thread A", frameQuartz: CGRect(x: 300, y: 100, width: 1200, height: 850), isOnScreen: true, layer: 0),
        .init(windowID: 7002, title: "Thread B", frameQuartz: CGRect(x: 300, y: 100, width: 1200, height: 850), isOnScreen: true, layer: 0)
    ]
    let twoChatMerged = WindowPreviewMath.mergeWindows(
        pid: 6666,
        appName: "ChatGPT",
        axWindows: twoChatAX,
        cgWindows: twoChatCG,
        screenFramesAppKit: screens,
        primaryScreenHeight: primaryH
    )
    expect(twoChatMerged.descriptors.filter { $0.canClose && $0.windowID > 0 }.isEmpty,
           "Two generic-title windows at identical frames must remain unpaired rather than guessing Close bindings")

    // 6b. Codex P1 #1: AX A="ChatGPT"@x=100 MUST pick CG A="ChatGPT"@x=1000 (exact title) over CG B="Thread B"@x=100!
    let movedChatMerged = WindowPreviewMath.mergeWindows(
        pid: 6667,
        appName: "ChatGPT",
        axWindows: [
            .init(index: 0, title: "ChatGPT", frameQuartz: CGRect(x: 100, y: 100, width: 1200, height: 850), isMinimized: false, isFocused: true, canClose: true, canMinimize: true)
        ],
        cgWindows: [
            .init(windowID: 7101, title: "ChatGPT", frameQuartz: CGRect(x: 1000, y: 100, width: 1200, height: 850), isOnScreen: true, layer: 0),
            .init(windowID: 7102, title: "Thread B", frameQuartz: CGRect(x: 100, y: 100, width: 1200, height: 850), isOnScreen: true, layer: 0)
        ],
        screenFramesAppKit: screens,
        primaryScreenHeight: primaryH
    )
    expect(movedChatMerged.descriptors.first(where: { $0.canClose })?.windowID == 7101,
           "Exact title CG A (7101) MUST beat relaxed genericAppName CG B (7102) even when CG B sits at x=100")

    // 6c. Codex P1 #1b: Partial AX enumeration (axEnumerationComplete=false) must disable relaxed prefix & genericAppName matching!
    let partialAXMerged = WindowPreviewMath.mergeWindows(
        pid: 6668,
        appName: "Mail",
        axWindows: [
            .init(index: 0, title: "Budget", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isMinimized: false, isFocused: false, canClose: true, canMinimize: true)
        ],
        cgWindows: [
            .init(windowID: 7201, title: "Budget – draft – Edited", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isOnScreen: true, layer: 0)
        ],
        screenFramesAppKit: screens,
        primaryScreenHeight: primaryH,
        axEnumerationComplete: false
    )
    expect(partialAXMerged.descriptors.filter { $0.canClose && $0.windowID > 0 }.isEmpty,
           "Incomplete AX enumeration must disable relaxed prefix matching to prevent cross-window Close binding")

    // 6d. Codex P1 #2 + Round 2 P1 #1: Off-screen exact-frame CG A (x=100) must beat same-title visible CG B
    //     both 7pt away (x=107) AND 1pt away (x=101) without shadow classification discarding real Space windows!
    let spaceOverlapMerged = WindowPreviewMath.mergeWindows(
        pid: 6669,
        appName: "Pages",
        axWindows: [
            .init(index: 0, title: "Report", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isMinimized: false, isFocused: false, canClose: true, canMinimize: true)
        ],
        cgWindows: [
            .init(windowID: 7301, title: "Report", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isOnScreen: false, layer: 0),
            .init(windowID: 7302, title: "Report", frameQuartz: CGRect(x: 101, y: 100, width: 900, height: 700), isOnScreen: true, layer: 0)
        ],
        screenFramesAppKit: screens,
        primaryScreenHeight: primaryH
    )
    expect(spaceOverlapMerged.descriptors.first(where: { $0.canClose })?.windowID == 7301,
           "Exact-frame off-screen CG A (7301) must win over 1pt-offset on-screen CG B (7302) without shadow false-positive")

    // 6d-bis. Codex Round 2 P1 #2: Swapped-snapshot competing prefix family (complete AX!) MUST refuse cross-binding!
    let swappedPrefixMerged = WindowPreviewMath.mergeWindows(
        pid: 6672,
        appName: "Pages",
        axWindows: [
            .init(index: 0, title: "Budget", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isMinimized: false, isFocused: false, canClose: true, canMinimize: true),
            .init(index: 1, title: "Budget – draft", frameQuartz: CGRect(x: 1000, y: 100, width: 900, height: 700), isMinimized: false, isFocused: false, canClose: true, canMinimize: true)
        ],
        cgWindows: [
            .init(windowID: 7601, title: "Budget – 12 items", frameQuartz: CGRect(x: 1000, y: 100, width: 900, height: 700), isOnScreen: true, layer: 0),
            .init(windowID: 7602, title: "Budget – draft – Edited", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isOnScreen: true, layer: 0)
        ],
        screenFramesAppKit: screens,
        primaryScreenHeight: primaryH,
        axEnumerationComplete: true
    )
    expect(swappedPrefixMerged.descriptors.filter { $0.canClose && $0.windowID > 0 }.isEmpty,
           "Competing prefix title family across swapped snapshots must refuse relaxed Close/Minimize binding even when AX is complete")

    let minVsVisMerged = WindowPreviewMath.mergeWindows(
        pid: 6670,
        appName: "Safari",
        axWindows: [
            .init(index: 0, title: "Minimized Doc", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isMinimized: true, isFocused: false, canClose: true, canMinimize: true)
        ],
        cgWindows: [
            .init(windowID: 7401, title: "", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isOnScreen: true, layer: 0)
        ],
        screenFramesAppKit: screens,
        primaryScreenHeight: primaryH
    )
    expect(minVsVisMerged.descriptors.first(where: { $0.isMinimized })?.windowID == 0,
           "Minimized AX window must NEVER bind to an on-screen CG window")

    // 6e. Codex P2 #5: Named hidden Electron clone (AX="Claude", hidden CG="Claude", visible CG="Conversation" at identical frame)
    let namedCloneMerged = WindowPreviewMath.mergeWindows(
        pid: 6671,
        appName: "Claude",
        axWindows: [
            .init(index: 0, title: "Claude", frameQuartz: CGRect(x: 200, y: 60, width: 1542, height: 962), isMinimized: false, isFocused: true, canClose: true, canMinimize: true)
        ],
        cgWindows: [
            .init(windowID: 7501, title: "Claude", frameQuartz: CGRect(x: 200, y: 60, width: 1542, height: 962), isOnScreen: false, layer: 0),
            .init(windowID: 7502, title: "Conversation", frameQuartz: CGRect(x: 200, y: 60, width: 1542, height: 962), isOnScreen: true, layer: 0)
        ],
        screenFramesAppKit: screens,
        primaryScreenHeight: primaryH
    )
    expect(namedCloneMerged.descriptors.count == 1 && namedCloneMerged.descriptors.first?.windowID == 7502 && namedCloneMerged.descriptors.first?.title == "Conversation",
           "Named hidden Electron clone (7501) at identical frame must be excluded so AX binds visible window 7502 ('Conversation') in 1 card")

    // 6f. Codex Round 3 P1 #1: Unknown minimized state (isMinimizedKnown=false) must NOT bind via .oneEmpty to on-screen CG!
    let unknownMinMerged = WindowPreviewMath.mergeWindows(
        pid: 6673,
        appName: "Safari",
        axWindows: [
            .init(index: 0, title: "Unknown State Doc", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isMinimized: false, isMinimizedKnown: false, isFocused: false, canClose: true, canMinimize: true)
        ],
        cgWindows: [
            .init(windowID: 7701, title: "", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isOnScreen: true, layer: 0)
        ],
        screenFramesAppKit: screens,
        primaryScreenHeight: primaryH,
        axEnumerationComplete: false
    )
    expect(unknownMinMerged.descriptors.first(where: { $0.canClose })?.windowID == 0,
           "AX window with unreadable minimized state (isMinimizedKnown=false) must not bind via .oneEmpty to an on-screen CG window")

    // 6g. Codex Round 3 P1 #2: CG-only helper window C@2000 must NOT cause real off-Space AX A='Claude'@100 to be
    //     classified as a hidden clone and cross-bound to on-screen untitled CG B@100!
    let helperCloneTrapMerged = WindowPreviewMath.mergeWindows(
        pid: 6674,
        appName: "Claude",
        axWindows: [
            .init(index: 0, title: "Claude", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isMinimized: false, isFocused: false, canClose: true, canMinimize: true),
            .init(index: 1, title: "Report", frameQuartz: CGRect(x: 1000, y: 100, width: 900, height: 700), isMinimized: false, isFocused: false, canClose: true, canMinimize: true)
        ],
        cgWindows: [
            .init(windowID: 7801, title: "Claude", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isOnScreen: false, layer: 0),
            .init(windowID: 7802, title: "", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isOnScreen: true, layer: 0),
            .init(windowID: 7803, title: "Helper", frameQuartz: CGRect(x: 2000, y: 100, width: 900, height: 700), isOnScreen: true, layer: 0)
        ],
        screenFramesAppKit: screens,
        primaryScreenHeight: primaryH,
        axEnumerationComplete: true
    )
    expect(helperCloneTrapMerged.descriptors.first(where: { $0.title == "Claude" && $0.canClose })?.windowID == 7801,
           "CG-only helper C@2000 must not let off-screen real window A (7801) be discarded in favor of untitled CG B (7802)")

    // 6h. Codex Round 4 P1 #1: Unknown minimized state with duplicate exact titles ('Report') MUST neither commit
    //     a cross-window pair itself nor let sibling AX B steal CG A!
    let unknownMinDupTitleMerged = WindowPreviewMath.mergeWindows(
        pid: 6675,
        appName: "Pages",
        axWindows: [
            .init(index: 0, title: "Report", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isMinimized: false, isMinimizedKnown: false, isFocused: false, canClose: true, canMinimize: true),
            .init(index: 1, title: "Report", frameQuartz: CGRect(x: 102, y: 100, width: 900, height: 700), isMinimized: false, isMinimizedKnown: true, isFocused: false, canClose: true, canMinimize: true)
        ],
        cgWindows: [
            .init(windowID: 7901, title: "Report", frameQuartz: CGRect(x: 101, y: 100, width: 900, height: 700), isOnScreen: false, layer: 0),
            .init(windowID: 7902, title: "Report", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isOnScreen: true, layer: 0)
        ],
        screenFramesAppKit: screens,
        primaryScreenHeight: primaryH,
        axEnumerationComplete: false
    )
    expect(unknownMinDupTitleMerged.descriptors.filter { $0.canClose && $0.windowID > 0 }.isEmpty,
           "Unknown minimized state with duplicate exact titles must block both A->B and sibling B->A cross-window matches")

    // 6h-bis. Codex Round 5 P1: Moving CG 7901 to x=102 (so known AX B out-scores unknown AX A by 1000 vs 998)
    //         MUST STILL be unconditionally vetoed by compatible unknown-state AX A regardless of geometry score!
    let unknownMinOutscoreVeto = WindowPreviewMath.mergeWindows(
        pid: 6677,
        appName: "Pages",
        axWindows: [
            .init(index: 0, title: "Report", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isMinimized: false, isMinimizedKnown: false, isFocused: false, canClose: true, canMinimize: true),
            .init(index: 1, title: "Report", frameQuartz: CGRect(x: 102, y: 100, width: 900, height: 700), isMinimized: false, isMinimizedKnown: true, isFocused: false, canClose: true, canMinimize: true),
            .init(index: 2, title: "Invoice", frameQuartz: CGRect(x: 600, y: 100, width: 900, height: 700), isMinimized: false, isMinimizedKnown: true, isFocused: false, canClose: true, canMinimize: true)
        ],
        cgWindows: [
            .init(windowID: 7901, title: "Report", frameQuartz: CGRect(x: 102, y: 100, width: 900, height: 700), isOnScreen: false, layer: 0),
            .init(windowID: 7902, title: "Report", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isOnScreen: true, layer: 0),
            .init(windowID: 7903, title: "Invoice", frameQuartz: CGRect(x: 600, y: 100, width: 900, height: 700), isOnScreen: true, layer: 0)
        ],
        screenFramesAppKit: screens,
        primaryScreenHeight: primaryH,
        axEnumerationComplete: false
    )
    expect(unknownMinOutscoreVeto.descriptors.filter { $0.title == "Report" && $0.canClose && $0.windowID > 0 }.isEmpty,
           "Compatible unknown-state AX competitor must unconditionally veto sibling B->7901 even when B out-scores A")
    expect(unknownMinOutscoreVeto.descriptors.first(where: { $0.title == "Invoice" && $0.canClose })?.windowID == 7903,
           "Conflicting-title unrelated window ('Invoice') must still bind cleanly when another window has unknown minimized state")

    // 6i. Codex Round 4 P1 #2: Two non-minimized AX windows sharing one on-screen CG frame (with an unrelated helper
    //     at x=2000) MUST NOT satisfy clone coverage or suppress real off-Space CG A!
    let sharedCounterpartCloneTrap = WindowPreviewMath.mergeWindows(
        pid: 6676,
        appName: "Claude",
        axWindows: [
            .init(index: 0, title: "Doc A", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isMinimized: false, isFocused: false, canClose: true, canMinimize: true),
            .init(index: 1, title: "Doc B", frameQuartz: CGRect(x: 101, y: 100, width: 900, height: 700), isMinimized: false, isFocused: false, canClose: true, canMinimize: true)
        ],
        cgWindows: [
            .init(windowID: 7911, title: "", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isOnScreen: false, layer: 0),
            .init(windowID: 7912, title: "", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isOnScreen: true, layer: 0),
            .init(windowID: 7913, title: "Helper", frameQuartz: CGRect(x: 2000, y: 100, width: 900, height: 700), isOnScreen: true, layer: 0)
        ],
        screenFramesAppKit: screens,
        primaryScreenHeight: primaryH,
        axEnumerationComplete: true
    )
    expect(sharedCounterpartCloneTrap.descriptors.filter { $0.canClose && $0.windowID > 0 }.isEmpty,
           "Two AX windows sharing a single on-screen CG frame must fail unique 1-to-1 clone coverage so CG A is not suppressed")

    // 6j. Codex 0.180 P1 #1: Minimized AX A sharing frame with visible AX B MUST NOT claim B's identified hidden clone!
    let minimizedCannotClaimClone = WindowPreviewMath.mergeWindows(
        pid: 6678,
        appName: "Claude",
        axWindows: [
            .init(index: 0, title: "Doc A", frameQuartz: CGRect(x: 200, y: 60, width: 1200, height: 800), isMinimized: true, isFocused: false, canClose: true, canMinimize: true),
            .init(index: 1, title: "Doc B", frameQuartz: CGRect(x: 200, y: 60, width: 1200, height: 800), isMinimized: false, isFocused: true, canClose: true, canMinimize: true)
        ],
        cgWindows: [
            .init(windowID: 7921, title: "", frameQuartz: CGRect(x: 200, y: 60, width: 1200, height: 800), isOnScreen: true, layer: 0),
            .init(windowID: 7922, title: "", frameQuartz: CGRect(x: 200, y: 60, width: 1200, height: 800), isOnScreen: false, layer: 0)
        ],
        screenFramesAppKit: screens,
        primaryScreenHeight: primaryH,
        axEnumerationComplete: true
    )
    expect(minimizedCannotClaimClone.descriptors.first(where: { $0.title == "Doc B" })?.windowID == 7921,
           "Visible AX B must still bind its own on-screen CG 7921")
    expect(minimizedCannotClaimClone.descriptors.first(where: { $0.title == "Doc A" && $0.isMinimized })?.windowID == 0,
           "Minimized AX A sharing frame with visible AX B must NEVER claim B's identified hidden clone 7922")

    // 6k. Codex 0.180 P1 #2: Minimized AX A ('Budget') MUST be vetoed from prefix-matching off-Space non-minimized
    //     AX B's CG ('Budget – draft – Edited') even though A and B have different isMinimized states!
    let mixedMinimizedOffSpacePrefixVeto = WindowPreviewMath.mergeWindows(
        pid: 6679,
        appName: "Pages",
        axWindows: [
            .init(index: 0, title: "Budget", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isMinimized: true, isFocused: false, canClose: true, canMinimize: true),
            .init(index: 1, title: "Budget – draft", frameQuartz: CGRect(x: 1000, y: 100, width: 900, height: 700), isMinimized: false, isFocused: false, canClose: true, canMinimize: true)
        ],
        cgWindows: [
            .init(windowID: 7931, title: "Budget – draft – Edited", frameQuartz: CGRect(x: 100, y: 100, width: 900, height: 700), isOnScreen: false, layer: 0)
        ],
        screenFramesAppKit: screens,
        primaryScreenHeight: primaryH,
        axEnumerationComplete: true
    )
    expect(mixedMinimizedOffSpacePrefixVeto.descriptors.filter { $0.canClose && $0.windowID > 0 }.isEmpty,
           "Non-minimized off-Space AX B ('Budget – draft') must veto minimized AX A ('Budget') from prefix-binding CG 7931")

    // 7. Memory-safe blank vs real CGImage detection & timestamp-preserving last-known cache
    func makeTestCGImage(r: UInt8, g: UInt8, b: UInt8, a: UInt8) -> CGImage {
        let w = 32, h = 32
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        for i in stride(from: 0, to: bytes.count, by: 4) {
            bytes[i] = r; bytes[i + 1] = g; bytes[i + 2] = b; bytes[i + 3] = a
        }
        return bytes.withUnsafeMutableBytes { rawBuf -> CGImage in
            let ctx = CGContext(
                data: rawBuf.baseAddress!,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: w * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            return ctx.makeImage()!
        }
    }
    expect(!WindowPreviewMath.isUsefulThumbnailImage(makeTestCGImage(r: 0, g: 0, b: 0, a: 0)),
           "Fully transparent captured frame must be rejected as blank")
    expect(!WindowPreviewMath.isUsefulThumbnailImage(makeTestCGImage(r: 0, g: 0, b: 0, a: 255)),
           "Solid pure-black dummy frame must be rejected as blank for minimized targets")
    expect(WindowPreviewMath.isUsefulThumbnailImage(makeTestCGImage(r: 42, g: 48, b: 60, a: 255)),
           "Real dark-mode UI frame must be accepted as a useful thumbnail")

    let lkCache = WindowPreviewThumbnailCache(ttl: 1.5, lastKnownTTL: 300.0, maxEntries: 8)
    let ep0 = lkCache.currentEpoch()
    let dummyImg = NSImage(size: NSSize(width: 100, height: 60))
    let liveKey = WindowPreviewThumbnailCache.cacheKey(windowID: 6001, frame: CGRect(x: 0, y: 0, width: 1100, height: 760))
    let lkKey = WindowPreviewThumbnailCache.lastKnownKey(pid: 5555, windowID: 6001)
    let otherPIDKey = WindowPreviewThumbnailCache.lastKnownKey(pid: 9999, windowID: 6001)
    expect(lkCache.store(dummyImg, forKey: liveKey, lastKnownKey: lkKey, expectedEpoch: ep0, capturedAt: 1000.0, now: 1000.0),
           "Cache store with matching epoch must succeed")
    expect(lkCache.image(forKey: liveKey, now: 1005.0) == nil,
           "Live 1.5s TTL entry must expire after 5s")
    expect(lkCache.lastKnownEntry(forKey: lkKey, now: 1005.0)?.capturedAt == 1000.0,
           "Minimized last-known volatile RAM entry must preserve its original capture timestamp")
    // Re-storing an older snapshot on minimize must NOT rejuvenate its timestamp past lastKnownTTL!
    expect(lkCache.store(dummyImg, forKey: liveKey, lastKnownKey: lkKey, expectedEpoch: ep0, capturedAt: 1000.0, now: 1200.0),
           "Re-storing valid un-expired snapshot preserves original timestamp in lastKnownEntries")
    expect(lkCache.image(forKey: liveKey, now: 1200.0) == nil,
           "200s-old snapshot must NOT be promoted back into the 1.5s live cache")
    expect(lkCache.lastKnownImage(forKey: lkKey, now: 1301.0) == nil,
           "Re-stored snapshot must still expire strictly at original capturedAt + lastKnownTTL (1300s)")
    expect(lkCache.lastKnownImage(forKey: otherPIDKey, now: 1005.0) == nil,
           "Last-known key must be isolated per PID to prevent cross-app CGWindowID reuse leaks")
    lkCache.clear()
    expect(!lkCache.store(dummyImg, forKey: liveKey, lastKnownKey: lkKey, expectedEpoch: ep0, capturedAt: 1000.0, now: 1000.0),
           "Stale epoch store after clear() must be rejected for both live and last-known caches")
}

func testV1130AppSpecificRightClickContextMenu() {
    // 1. Display title cleaning (invisible bidi scalars, NBSP, whitespace) & path-aware truncation
    expect(DockContextMenuMath.cleanDisplayTitle("\u{200E}Nuevo\u{00A0}chat\u{200F}  ") == "Nuevo chat",
           "cleanDisplayTitle must strip invisible bidi marks and collapse NBSP/extra whitespace")
    expect(DockContextMenuMath.matchKey("Ouvrir l’élément récent…") == "ouvrir l'élément récent...",
           "matchKey must normalize smart apostrophes and ellipsis to ASCII")
    let longPath = "~/Documents/Workspaces/EnterpriseClientName/Microservices/MultiScreenDock"
    let truncPath = DockContextMenuMath.truncateRecentTitle(longPath, maxLength: 42)
    expect(truncPath.count <= 42 && truncPath.hasPrefix("~/") && truncPath.hasSuffix("MultiScreenDock") && truncPath.contains("…"),
           "Long filesystem paths in Open Recent must middle-truncate preserving root and folder name")
    let longTitle = String(repeating: "A", count: 80)
    expect(DockContextMenuMath.truncateEnd(longTitle, maxLength: 56).count == 56,
           "Long window titles must end-truncate to exact maxLength")

    // 2. Top-level File / Shell menu discovery across locales (and safe nil on apps without File/Shell)
    expect(DockContextMenuMath.selectPrimaryFileMenuIndex(from: ["File", "Edit", "View", "Window"]) == 0,
           "English File menu must match index 0")
    expect(DockContextMenuMath.selectPrimaryFileMenuIndex(from: ["Archivo", "Edición", "Visualización"]) == 0,
           "Spanish Archivo menu must match index 0")
    expect(DockContextMenuMath.selectPrimaryFileMenuIndex(from: ["Fichier", "Édition"]) == 0,
           "French Fichier menu must match index 0")
    expect(DockContextMenuMath.selectPrimaryFileMenuIndex(from: ["Ablage", "Bearbeiten"]) == 0,
           "German Ablage menu must match index 0")
    expect(DockContextMenuMath.selectPrimaryFileMenuIndex(from: ["Datei", "Bearbeiten"]) == 0,
           "German Electron Datei menu must match index 0")
    expect(DockContextMenuMath.selectPrimaryFileMenuIndex(from: ["Dosya", "Düzenle", "Görünüm"]) == 0,
           "Turkish Dosya menu must match index 0")
    expect(DockContextMenuMath.selectPrimaryFileMenuIndex(from: ["ファイル", "編集"]) == 0,
           "Japanese File menu must match index 0")
    expect(DockContextMenuMath.selectPrimaryFileMenuIndex(from: ["文件", "编辑"]) == 0,
           "Chinese File menu must match index 0")
    expect(DockContextMenuMath.selectPrimaryFileMenuIndex(from: ["Shell", "Edit", "View", "Window"], bundleID: "com.apple.Terminal") == 0,
           "Terminal Shell menu must match as fallback for terminal emulators")
    expect(DockContextMenuMath.selectPrimaryFileMenuIndex(from: ["Apple", "Terminal", "Shell", "Edit"], bundleID: "com.apple.Terminal", appName: "Terminal") == 2,
           "Terminal [Apple, Terminal, Shell, Edit] must skip app menu at idx 1 and pick Shell at idx 2 (Codex R2 P3-3)")
    expect(DockContextMenuMath.selectPrimaryFileMenuIndex(from: ["Session", "Edit", "View"], bundleID: "com.example.NotATerminal") == nil,
           "Non-terminal apps with a Session menu must NOT be misclassified as File menu (Codex P3-2)")
    expect(!DockContextMenuMath.isTerminalEmulator(bundleID: "com.vendor.terminal.helper"),
           "Unknown bundle IDs merely containing '.terminal' must not trigger Shell fallback (Codex R2 P3-3)")
    expect(DockContextMenuMath.selectPrimaryFileMenuIndex(from: ["MyApp", "File", "Edit"], appName: "MyApp") == 1,
           "2-prefix [App, File, Edit] hierarchy without Apple menu must still find File (Codex P3-2)")
    expect(DockContextMenuMath.selectPrimaryFileMenuIndex(from: ["Apple", "MyApp", "File", "Edit"], appName: "MyApp") == 2,
           "Standard [Apple, App, File, Edit] hierarchy must find File at index 2")
    expect(DockContextMenuMath.selectPrimaryFileMenuIndex(from: ["Shell", "File", "Edit"], bundleID: "com.apple.Terminal") == 1,
           "Standard File menu must take priority over Shell when both exist")
    expect(DockContextMenuMath.selectPrimaryFileMenuIndex(from: ["Edit", "View", "Window", "Help"]) == nil,
           "Apps without a File or Shell menu (e.g. Telegram/Tailscale) must return nil")

    func rawItem(_ idx: Int, _ title: String, en: Bool = true, sep: Bool = false, sub: Bool = false, cmd: String = "", mod: Int? = 0) -> DockContextMenuRawMenuItem {
        DockContextMenuRawMenuItem(index: idx, title: title, isEnabled: en, isSeparator: sep, hasSubmenu: sub, cmdChar: cmd, modifiersMask: mod)
    }

    // 3. VS Code File menu + Open Recent curation
    let vscodeFile: [DockContextMenuRawMenuItem] = [
        rawItem(0, "New Text File", cmd: "N", mod: 0),
        rawItem(1, "New File…", cmd: "N", mod: 6),
        rawItem(2, "New Window", cmd: "N", mod: 1),
        rawItem(3, "", sep: true),
        rawItem(4, "Open…", cmd: "O", mod: 0),
        rawItem(5, "Open Folder…"),
        rawItem(6, "Open Workspace from File…"),
        rawItem(7, "Open Recent", sub: true),
        rawItem(8, "", sep: true),
        rawItem(9, "Save", cmd: "S", mod: 0),
        rawItem(10, "Close Window", cmd: "W", mod: 1)
    ]
    let vscodeActions = DockContextMenuMath.curateCreationActions(vscodeFile)
    expect(vscodeActions.map(\.displayTitle) == ["New Window", "New Text File", "New File…"],
           "VS Code must prioritize New Window (⇧⌘N) above New Text File and omit Open/Save/Close")
    expect(vscodeActions.first?.keyEquivalent == "n" && vscodeActions.first?.modifierMaskRawValue == NSEvent.ModifierFlags([.command, .shift]).rawValue,
           "VS Code New Window must preserve ⇧⌘N shortcut flags")
    expect(DockContextMenuMath.isOpenRecentSubmenu(vscodeFile[7]),
           "VS Code Open Recent submenu must be detected")

    let vscodeRecents: [DockContextMenuRawMenuItem] = [
        rawItem(0, "Reopen Closed Editor", cmd: "T", mod: 1),
        rawItem(1, "", sep: true),
        rawItem(2, "~/Desktop/antigravity/MultiScreenDock"),
        rawItem(3, "~/Projects/my-web-app"),
        rawItem(4, "", sep: true),
        rawItem(5, "More…", cmd: "R", mod: 4),
        rawItem(6, "Clear Recently Opened")
    ]
    let curatedVSRecents = DockContextMenuMath.curateRecentItems(vscodeRecents)
    expect(curatedVSRecents.filter { !$0.isSeparator }.map(\.displayTitle) == [
        "Reopen Closed Editor",
        "~/Desktop/antigravity/MultiScreenDock",
        "~/Projects/my-web-app",
        "More…"
    ], "VS Code Open Recent must keep recent projects/More and strip Clear Recently Opened")
    expect(curatedVSRecents.last?.isSeparator == false && curatedVSRecents.first?.isSeparator == false,
           "Curated recent list must never start or end with a separator")

    // 4. Google Chrome File menu (ES & EN)
    let chromeFile: [DockContextMenuRawMenuItem] = [
        rawItem(0, "Nueva pestaña", cmd: "T", mod: 0),
        rawItem(1, "Nueva ventana", cmd: "N", mod: 0),
        rawItem(2, "Nueva ventana de Incógnito", cmd: "N", mod: 1),
        rawItem(3, "Volver a abrir pestaña cerrada", cmd: "T", mod: 1),
        rawItem(4, "Abrir archivo…", cmd: "O", mod: 0),
        rawItem(5, "Cerrar ventana", cmd: "W", mod: 0),
        rawItem(6, "Guardar página como…", cmd: "S", mod: 0),
        rawItem(7, "Compartir", sub: true),
        rawItem(8, "Imprimir…", cmd: "P", mod: 0)
    ]
    let chromeActions = DockContextMenuMath.curateCreationActions(chromeFile)
    expect(chromeActions.map(\.displayTitle) == ["Nueva ventana", "Nueva ventana de Incógnito", "Nueva pestaña"],
           "Google Chrome must rank Nueva ventana > Nueva ventana de Incógnito > Nueva pestaña and reject Open/Close/Save/Print")

    // 5. Sourcetree File menu + Open Recent (strips Clear Menu and trailing separator)
    let sourcetreeFile: [DockContextMenuRawMenuItem] = [
        rawItem(0, "New…", cmd: "N", mod: 0),
        rawItem(1, "Open…", cmd: "O", mod: 0),
        rawItem(2, "Open Recent", sub: true),
        rawItem(3, "Close", cmd: "W", mod: 0)
    ]
    let stActions = DockContextMenuMath.curateCreationActions(sourcetreeFile)
    expect(stActions.map(\.displayTitle) == ["New…"],
           "Sourcetree must surface New… (⌘N) and reject Open…/Close")
    let stRecents = DockContextMenuMath.curateRecentItems([
        rawItem(0, "backend-api"),
        rawItem(1, "ios-client"),
        rawItem(2, "", sep: true),
        rawItem(3, "Clear Menu")
    ])
    expect(stRecents.count == 2 && stRecents.map(\.displayTitle) == ["backend-api", "ios-client"],
           "Sourcetree Open Recent must strip Clear Menu and drop the dangling separator before it")

    // 6. Safari, Obsidian, WhatsApp, Preview & Activity Monitor edge cases
    let safariActions = DockContextMenuMath.curateCreationActions([
        rawItem(0, "Nueva ventana", cmd: "N", mod: 0),
        rawItem(1, "Nueva ventana privada", cmd: "N", mod: 1),
        rawItem(2, "Nueva pestaña", cmd: "T", mod: 0),
        rawItem(3, "Nueva pestaña al final", cmd: "T", mod: 2),
        rawItem(4, "Nuevo grupo de pestañas vacío", cmd: "N", mod: 4),
        rawItem(5, "Añadir al Dock…")
    ])
    expect(safariActions.map(\.displayTitle) == ["Nueva ventana", "Nueva ventana privada", "Nueva pestaña"],
           "Safari must keep core 3 actions and reject 'al final', 'grupo de pestañas', and 'Añadir al Dock'")

    let obsidianActions = DockContextMenuMath.curateCreationActions([
        rawItem(0, "Crear nota", cmd: "N", mod: 0),
        rawItem(1, "Nueva nota a la derecha", cmd: "N", mod: 1),
        rawItem(2, "Nueva pestaña", cmd: "T", mod: 0),
        rawItem(3, "Nueva ventana", cmd: "", mod: 0),
        rawItem(4, "Open Vault…"),
        rawItem(5, "Open Recent", sub: true)
    ])
    expect(obsidianActions.map(\.displayTitle) == ["Nueva ventana", "Crear nota", "Nueva pestaña"],
           "Obsidian must prioritize Nueva ventana (even without shortcut) and reject 'a la derecha' / Open Vault")

    let whatsappActions = DockContextMenuMath.curateCreationActions([
        rawItem(0, "\u{200E}Nuevo chat"),
        rawItem(1, "\u{200E}Nuevo grupo"),
        rawItem(2, "\u{200E}Nueva llamada grupal"),
        rawItem(3, "\u{200E}Bloquear aplicación")
    ])
    expect(whatsappActions.map(\.displayTitle) == ["Nuevo chat"],
           "WhatsApp must strip U+200E, keep Nuevo chat, and reject group/call/lock items")

    let previewActions = DockContextMenuMath.curateCreationActions([
        rawItem(0, "Nuevo a partir del portapapeles", cmd: "N", mod: 0),
        rawItem(1, "Abrir…", cmd: "O", mod: 0),
        rawItem(2, "Abrir recientes", sub: true)
    ])
    expect(previewActions.isEmpty,
           "Preview's 'from clipboard' and 'Open…' must not be surfaced as New Window actions")

    let activityMonitorActions = DockContextMenuMath.curateCreationActions([
        rawItem(0, "Cerrar"),
        rawItem(1, "Cerrar todo"),
        rawItem(2, "Ajustar página…"),
        rawItem(3, "Imprimir…")
    ])
    expect(activityMonitorActions.isEmpty,
           "Activity Monitor must produce zero creation actions")

    // 7. Empty / disabled-only Open Recent & max-cap separator hygiene
    let disabledOnlyRecents = DockContextMenuMath.curateRecentItems([
        rawItem(0, "No Recent Documents", en: false),
        rawItem(1, "", sep: true),
        rawItem(2, "Clear Menu", en: true)
    ])
    expect(disabledOnlyRecents.isEmpty,
           "Open Recent containing only disabled placeholders and Clear Menu must curate to empty")

    var manyRecents: [DockContextMenuRawMenuItem] = []
    for i in 0..<20 {
        if i == 12 {
            manyRecents.append(rawItem(i, "", sep: true))
        } else {
            manyRecents.append(rawItem(i, "Project \(i)"))
        }
    }
    let cappedRecents = DockContextMenuMath.curateRecentItems(manyRecents, maxItems: 12)
    expect(cappedRecents.filter { !$0.isSeparator }.count == 12 && cappedRecents.last?.isSeparator == false,
           "Capped recent list must contain exactly 12 actionable items with zero trailing separator")

    // 8. Multilingual (TR, DE, FR, IT, PT-BR, JA, ZH-Hans, ZH-Hant) + Codex P2-5 real-world AppKit/Safari/Chrome regressions
    let trActions = DockContextMenuMath.curateCreationActions([
        rawItem(0, "Yeni Pencere", cmd: "N", mod: 0),
        rawItem(1, "Yeni Gizli Pencere", cmd: "N", mod: 1)
    ])
    expect(trActions.map(\.displayTitle) == ["Yeni Pencere", "Yeni Gizli Pencere"],
           "Turkish New Window / New Private Window must be recognized and ranked")
    expect(DockContextMenuMath.isOpenRecentSubmenu(rawItem(0, "Son Kullanılanlar", sub: true)),
           "Turkish Open Recent submenu must be detected")
    expect(DockContextMenuMath.isOpenRecentSubmenu(rawItem(0, "Son Kullanılanı Aç", sub: true)),
           "Turkish AppKit real 'Son Kullanılanı Aç' must be detected (Codex R2 P1-1)")
    expect(DockContextMenuMath.isClearRecentAction("Menüyü Temizle"),
           "Turkish Menüyü Temizle must be stripped")
    expect(DockContextMenuMath.isClearRecentAction("Menüyü Boşalt"),
           "Turkish AppKit Menüyü Boşalt must be stripped (Codex P2-5)")
    expect(DockContextMenuMath.isClearRecentAction("清除選單"),
           "Traditional Chinese AppKit 清除選單 must be stripped (Codex P2-5)")
    // Codex R2 P2-5, R3 P2-1/P3-4 & R4 P2-3/P3-2: Audacity/HandBrake localized clear items + strict path/extension safety
    for clearCmd in [
        "Limpiar archivos recientes", "&Limpiar archivos recientes", "Limpiar ar&chivos recientes",
        "Effacer les fichiers récents", "&Effacer les fichiers récents", "Effa&cer les fichiers récents",
        "Cancella i file recenti", "&Cancella i file recenti",
        "Limpar arquivos recentes", "&Limpar arquivos recentes", "Limpar arquivos re&centes",
        "最近使ったファイルを消去(&C)", "最近使ったファイルを消去",
        "メニューをクリア", "Clear Recent Files/Folders",
        "Clear Recents", "Remove All", "Borrar historial"
    ] {
        expect(DockContextMenuMath.isClearRecentAction(clearCmd),
               "History-clearing action '\(clearCmd)' must be stripped (Codex R4 P2-3/P3-2)")
    }
    expect(!DockContextMenuMath.isOpenRecentSubmenu(rawItem(0, "Clear Recent Files", sub: true)),
           "Destructive submenu 'Clear Recent Files' must NOT be recognized as Open Recent (Codex R3 P2-1)")
    expect(!DockContextMenuMath.isOpenRecentSubmenu(rawItem(0, "Clear Recent Files/Folders", sub: true)),
           "Destructive submenu 'Clear Recent Files/Folders' must NOT be recognized as Open Recent (Codex R4 P3-2)")
    for safeRecent in [
        "~/Projects/clear-logs", "clear-report.pdf", "~/Clear History.md", "Clear History.pdf",
        "Clear History.mp3", "Clear History.code-workspace", "~/Projects/Remove All"
    ] {
        expect(!DockContextMenuMath.isClearRecentAction(safeRecent),
               "Real recent path/document '\(safeRecent)' must NOT be falsely stripped (Codex R4 P3-2)")
    }
    expect(DockContextMenuMath.isOpenRecentSubmenu(rawItem(0, "Ouvrir les fichiers récents", sub: true)),
           "Audacity FR 'Ouvrir les fichiers récents' must be detected")
    expect(DockContextMenuMath.isOpenRecentSubmenu(rawItem(0, "Ouvrir un flux récent", sub: true)),
           "VLC FR 'Ouvrir un flux récent' must be detected (Codex R5 P3-4)")
    expect(DockContextMenuMath.isOpenRecentSubmenu(rawItem(0, "Abrir Arquivo Recente", sub: true)),
           "VLC PT-BR 'Abrir Arquivo Recente' must be detected (Codex R5 P3-4)")
    expect(DockContextMenuMath.isOpenRecentSubmenu(rawItem(0, "Abrir Recente", sub: true)),
           "Portuguese AppKit singular Abrir Recente must be detected (Codex P2-5)")
    expect(DockContextMenuMath.isOpenRecentSubmenu(rawItem(0, "Ouvrir l’élément récent", sub: true)),
           "French Open Recent with curly apostrophe must be detected")
    expect(DockContextMenuMath.isOpenRecentSubmenu(rawItem(0, "Benutzte Dokumente", sub: true)),
           "German Open Recent must be detected")
    expect(DockContextMenuMath.isOpenRecentSubmenu(rawItem(0, "最近使った項目", sub: true)),
           "Japanese Open Recent must be detected")
    expect(DockContextMenuMath.isOpenRecentSubmenu(rawItem(0, "打开最近使用的文件", sub: true)),
           "Chinese Open Recent must be detected")
    expect(DockContextMenuMath.creationActionPriority(for: rawItem(0, "新規ウインドウ")) == 1,
           "Japanese New Window must rank Priority 1")
    expect(DockContextMenuMath.creationActionPriority(for: rawItem(0, "新建无痕式窗口")) == 2,
           "Chinese New Incognito Window must rank Priority 2")

    // Codex P2-5 & R2 P3-2: Real localized Chrome ZH-Hans/ZH-Hant/JA/PT-BR/DE, Safari PT-BR/FR/IT
    let chromeZH = DockContextMenuMath.curateCreationActions([
        rawItem(0, "新标签页", cmd: "T", mod: 0),
        rawItem(1, "打开新的窗口", cmd: "N", mod: 0),
        rawItem(2, "打开新的无痕式窗口", cmd: "N", mod: 1),
        rawItem(3, "打开文件…", cmd: "O", mod: 0)
    ])
    expect(chromeZH.map(\.displayTitle) == ["打开新的窗口", "打开新的无痕式窗口", "新标签页"],
           "Simplified Chinese Chrome must accept 打开新的窗口/无痕/新标签页 while rejecting 打开文件… (Codex R2 P3-2)")
    expect(DockContextMenuMath.creationActionPriority(for: rawItem(0, "新しいタブ", cmd: "T", mod: 0)) == 3,
           "Japanese Chrome 新しいタブ must be accepted (Codex R2 P3-2)")
    expect(DockContextMenuMath.creationActionPriority(for: rawItem(0, "新しいタブ(\u{FF06}C)", cmd: "T", mod: 0)) == 3,
           "Fullwidth ampersand CJK mnemonic 新しいタブ(＆C) must be stripped and accepted (Codex R4 P3-1)")
    expect(DockContextMenuMath.creationActionPriority(for: rawItem(0, "Nova guia", cmd: "T", mod: 0)) == 3,
           "Brazilian Portuguese Chrome Nova guia must be accepted (Codex R2 P3-2)")
    expect(DockContextMenuMath.creationActionPriority(for: rawItem(0, "Neues Inkognitofenster", cmd: "N", mod: 1)) == 2,
           "German Chrome Neues Inkognitofenster must rank Priority 2 (Codex R2 P3-2)")
    expect(DockContextMenuMath.creationActionPriority(for: rawItem(0, "開新視窗", cmd: "N", mod: 0)) == 1,
           "Traditional Chinese Chrome 開新視窗 must rank Priority 1 (Codex R2 P3-2)")
    expect(DockContextMenuMath.creationActionPriority(for: rawItem(0, "Nova Janela de Navegação Privada", cmd: "N", mod: 1)) == 2,
           "Brazilian Portuguese Safari Private Window must NOT be vetoed by Turkish 'aç' substring (Codex P2-5)")
    expect(DockContextMenuMath.creationActionPriority(for: rawItem(0, "Nouvel onglet", cmd: "T", mod: 0)) == 3,
           "French Safari/Chrome Nouvel onglet must be accepted (Codex P2-5)")
    expect(DockContextMenuMath.creationActionPriority(for: rawItem(0, "Nuovo pannello", cmd: "T", mod: 0)) == 3,
           "Italian Safari Nuovo pannello must be accepted (Codex P2-5)")
    // Codex R3 P3-5: PT-PT Novo separador, PT-BR Nova janela anônima, TR Yeni Özel Pencere
    expect(DockContextMenuMath.creationActionPriority(for: rawItem(0, "Novo separador", cmd: "T", mod: 0)) == 3,
           "PT-PT Novo separador must be accepted (Codex R3 P3-5)")
    expect(DockContextMenuMath.creationActionPriority(for: rawItem(0, "Nova janela anônima", cmd: "N", mod: 1)) == 2,
           "PT-BR Nova janela anônima must rank Priority 2 (Codex R3 P3-5)")
    expect(DockContextMenuMath.creationActionPriority(for: rawItem(0, "Yeni Özel Pencere", cmd: "N", mod: 1)) == 2,
           "TR Yeni Özel Pencere must rank Priority 2 (Codex R3 P3-5)")

    // Codex P2-5 & R3 P2-2: Synthetic destructive / conjugated / parenthetical / dash-annotated titles MUST be rejected!
    for dangerousTitle in [
        "New Private Key",
        "New File and Erase All Data",
        "New Document and Remove All",
        "New File (Deletes Original)",
        "New Document (Erases All Data)",
        "New Window – Deletes History",
        "New File — Overwrites Existing File",
        "New Document With Very Long Unsuspicious Title Prefix (Erases All Data)"
    ] {
        expect(DockContextMenuMath.creationActionPriority(for: rawItem(0, dangerousTitle)) == nil,
               "Dangerous creation title '\(dangerousTitle)' must be rejected before truncation (Codex R3 P2-2)")
    }

    // Codex R3 P3-1 & R4 P3-3: DockItem equality MUST independently distinguish runningAppPID AND runningAppLaunchDate
    let dummyAppIcon = NSImage(size: NSSize(width: 16, height: 16))
    let dummyURL = URL(fileURLWithPath: "/Applications/Test.app")
    let t1 = Date(timeIntervalSince1970: 1000)
    let t2 = Date(timeIntervalSince1970: 2000)
    let dItemBase = DockItem(id: "pinned-test", label: "Test", kind: .application(bundleID: "com.test", url: dummyURL), icon: dummyAppIcon, isRunning: true, isFrontmost: false, runningAppPID: 1001, runningAppLaunchDate: t1)
    let dItemDiffPID = DockItem(id: "pinned-test", label: "Test", kind: .application(bundleID: "com.test", url: dummyURL), icon: dummyAppIcon, isRunning: true, isFrontmost: false, runningAppPID: 1002, runningAppLaunchDate: t1)
    let dItemDiffDate = DockItem(id: "pinned-test", label: "Test", kind: .application(bundleID: "com.test", url: dummyURL), icon: dummyAppIcon, isRunning: true, isFrontmost: false, runningAppPID: 1001, runningAppLaunchDate: t2)
    expect(dItemBase != dItemDiffPID,
           "DockItem equality must detect runningAppPID-only changes (Codex R4 P3-3)")
    expect(dItemBase != dItemDiffDate,
           "DockItem equality must detect runningAppLaunchDate-only changes (Codex R4 P3-3)")

    // Codex R5 P2-1 / P3-1 / P3-2: Tri-state RunningApp InstanceResolution regression matrix
    let pApp = "/Applications/Editor.app"
    let pAppCopy = "/Applications/EditorBeta.app"
    let snapA = DockModelReader.IdentitySnapshot(pid: 20, bundleID: "com.ed", normalizedPath: pApp, launchDate: t1, isLive: true)
    let snapB = DockModelReader.IdentitySnapshot(pid: 21, bundleID: "com.ed", normalizedPath: pApp, launchDate: t2, isLive: true)
    let snapBDiffPath = DockModelReader.IdentitySnapshot(pid: 21, bundleID: "com.ed", normalizedPath: pAppCopy, launchDate: t2, isLive: true)
    expect(DockModelReader.classifyInstanceResolution(targetPID: 21, targetBundleID: "com.ed", targetNormalizedPath: pApp, targetLaunchDate: t2, candidates: [snapA, snapB]) == .ambiguous,
           "Two live instances at identical bundle path must classify as .ambiguous")
    expect(DockModelReader.classifyInstanceResolution(targetPID: 21, targetBundleID: "com.ed", targetNormalizedPath: pApp, targetLaunchDate: t2, candidates: [snapA]) == .unavailable,
           "Target B terminating mid-count leaving only A must classify as .unavailable (never .unique!) (Codex R5 P2-1)")
    expect(DockModelReader.classifyInstanceResolution(targetPID: 21, targetBundleID: "com.ed", targetNormalizedPath: pApp, targetLaunchDate: t2, candidates: []) == .unavailable,
           "Single instance B terminating mid-count must classify as .unavailable (Codex R5 P2-1)")
    expect(DockModelReader.classifyInstanceResolution(targetPID: 21, targetBundleID: "com.ed", targetNormalizedPath: pApp, targetLaunchDate: t1, candidates: [snapB]) == .unavailable,
           "Recycled PID with different launchDate must classify as .unavailable")
    expect(DockModelReader.classifyInstanceResolution(targetPID: 21, targetBundleID: "com.ed", targetNormalizedPath: pApp, targetLaunchDate: nil, candidates: [snapB]) == .unavailable,
           "Missing expected launchDate must NOT wildcard-match a non-nil live launchDate (Codex R5 P3-1)")
    expect(DockModelReader.classifyInstanceResolution(targetPID: 21, targetBundleID: "com.ed", targetNormalizedPath: pAppCopy, targetLaunchDate: t2, candidates: [snapA, snapBDiffPath]) == .unique,
           "Two live copies at distinct paths with same bundleID must classify as .unique for LaunchServices reopen (Codex R5 P3-2)")

    // 11. Edge-aware popup anchor positioning across Bottom, Left, and Right Docks (Codex P3-1)
    let visFrame = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let menuSz = NSSize(width: 240, height: 320)
    let bottomAnchor = DockContextMenuMath.computePopupTopLeftInScreen(
        tileScreenRect: NSRect(x: 680, y: 12, width: 48, height: 48),
        barScreenRect: NSRect(x: 400, y: 6, width: 640, height: 60),
        menuSize: menuSz,
        edge: .bottom,
        visibleFrame: visFrame
    )
    expect(bottomAnchor.y - menuSz.height >= 66 && bottomAnchor.y <= visFrame.maxY - 6,
           "Bottom Dock menu anchor must sit cleanly above the Dock bar without overlapping the tile")
    let leftAnchor = DockContextMenuMath.computePopupTopLeftInScreen(
        tileScreenRect: NSRect(x: 10, y: 420, width: 48, height: 48),
        barScreenRect: NSRect(x: 4, y: 200, width: 60, height: 500),
        menuSize: menuSz,
        edge: .left,
        visibleFrame: visFrame
    )
    expect(leftAnchor.x >= 68 && leftAnchor.x + menuSz.width <= visFrame.maxX - 6,
           "Left Dock menu anchor must open to the right of the Dock bar without overlapping the icon")
    let rightAnchor = DockContextMenuMath.computePopupTopLeftInScreen(
        tileScreenRect: NSRect(x: 1382, y: 420, width: 48, height: 48),
        barScreenRect: NSRect(x: 1376, y: 200, width: 60, height: 500),
        menuSize: menuSz,
        edge: .right,
        visibleFrame: visFrame
    )
    expect(rightAnchor.x + menuSz.width <= 1372 && rightAnchor.x >= visFrame.minX + 6,
           "Right Dock menu anchor must open to the left of the Dock bar without clipping off-screen")

    // Codex R2 P3-4: Tight screen (800x480) menu taller than visibleFrame must NEVER push topY above visibleFrame.maxY,
    // and RTL must anchor the top-right corner cleanly.
    let tinyFrame = NSRect(x: 0, y: 0, width: 800, height: 480)
    let tallMenuAnchor = DockContextMenuMath.computePopupTopLeftInScreen(
        tileScreenRect: NSRect(x: 380, y: 12, width: 48, height: 48),
        barScreenRect: NSRect(x: 200, y: 6, width: 400, height: 60),
        menuSize: NSSize(width: 240, height: 520),
        edge: .bottom,
        visibleFrame: tinyFrame
    )
    expect(tallMenuAnchor.y <= tinyFrame.maxY - 6,
           "Tall menu on short display must keep top edge strictly inside visibleFrame (Codex R2 P3-4)")
    let rtlLeftAnchor = DockContextMenuMath.computePopupTopLeftInScreen(
        tileScreenRect: NSRect(x: 10, y: 420, width: 48, height: 48),
        barScreenRect: NSRect(x: 4, y: 200, width: 60, height: 500),
        menuSize: menuSz,
        edge: .left,
        visibleFrame: visFrame,
        isRTL: true
    )
    expect(rtlLeftAnchor.x == leftAnchor.x + menuSz.width && rtlLeftAnchor.x <= visFrame.maxX - 6,
           "RTL layout must return the top-right anchor corner spanning the exact cleared menu rect (Codex R2 P3-4)")

    // Codex R2 P3-1: Strict CFBoolean decoding must reject non-boolean NSNumber(2)
    #if !APP_STORE
    expect(DockContextMenuIntrospector.decodeStrictCFBoolean(kCFBooleanTrue) == true,
           "CFBoolean true must decode to true")
    expect(DockContextMenuIntrospector.decodeStrictCFBoolean(kCFBooleanFalse) == false,
           "CFBoolean false must decode to false")
    expect(DockContextMenuIntrospector.decodeStrictCFBoolean(NSNumber(value: 2)) == nil,
           "Non-boolean NSNumber(2) must fail closed as nil (Codex R2 P3-1)")
    expect(!DockContextMenuIntrospector.hasUsableBudget(remainingSeconds: 0.001) && !DockContextMenuIntrospector.hasUsableBudget(remainingSeconds: 0.004) && DockContextMenuIntrospector.hasUsableBudget(remainingSeconds: 0.005),
           "prepareIPC budget threshold must abort cleanly below 5 ms (Codex R4 P3-3)")
    #endif

    // 9. Window curation ordering (focused -> visible -> minimized), empty fallback, and max cap
    let curatedWins = DockContextMenuMath.curateWindows([
        .init(index: 0, title: "Min A", isMinimized: true, isFocused: false),
        .init(index: 1, title: "Visible B", isMinimized: false, isFocused: false),
        .init(index: 2, title: "", isMinimized: false, isFocused: true),
        .init(index: 3, title: "Visible C", isMinimized: false, isFocused: false),
        .init(index: 4, title: "Min D", isMinimized: true, isFocused: false)
    ], appName: "Sourcetree")
    expect(curatedWins.map(\.displayTitle) == ["Sourcetree", "Visible B", "Visible C", "Min A", "Min D"],
           "curateWindows must order focused -> visible (AX order) -> minimized (AX order) and fall back empty title to appName")
    expect(curatedWins.first?.isFocused == true && curatedWins.last?.isMinimized == true,
           "curateWindows must preserve focused and minimized flags accurately")

    // 10. Shortcut parser safety
    let noCmdOnly = DockContextMenuMath.keyEquivalentSpec(cmdChar: "N", modifiersMask: 0x08)
    expect(noCmdOnly.keyEquivalent.isEmpty && noCmdOnly.modifierMaskRawValue == 0,
           "NoCommand bit (0x08) without other modifiers must return empty keyEquivalent")
    let ctrlOptCmd = DockContextMenuMath.keyEquivalentSpec(cmdChar: "T", modifiersMask: 0x06)
    expect(ctrlOptCmd.keyEquivalent == "t" && ctrlOptCmd.modifierMaskRawValue == NSEvent.ModifierFlags([.command, .option, .control]).rawValue,
           "Control+Option+Command shortcut must decode cleanly")
    let badChar = DockContextMenuMath.keyEquivalentSpec(cmdChar: "AB", modifiersMask: 0)
    expect(badChar.keyEquivalent.isEmpty,
           "Multi-character cmdChar must be rejected cleanly")
}

// MARK: - 33. v1.14.0 Opening Bounce Animation & Appearance Setting (Issue #16)

@MainActor
func testV1140OpeningBounceAnimationAndSettings() {
    // 1. Axis, sign, amplitude scaling/clamping, and Reduce Motion / disabled overrides
    let bottom36 = DockLaunchBounceMath.bounceSpec(edge: .bottom, iconSize: 36, isEnabled: true, reduceMotion: false)
    expect(bottom36 != nil && bottom36?.keyPath == "transform.translation.y" && bottom36?.amplitude == 16.0 && bottom36?.signedPeak == 16.0,
           "Bottom 36 pt Dock must bounce upward (+16 pt) along transform.translation.y")

    let left48 = DockLaunchBounceMath.bounceSpec(edge: .left, iconSize: 48, isEnabled: true, reduceMotion: false)
    expect(left48 != nil && left48?.keyPath == "transform.translation.x" && left48?.amplitude == 21.0 && left48?.signedPeak == 21.0,
           "Left 48 pt Dock must bounce inward (+21 pt) along transform.translation.x")

    let right64 = DockLaunchBounceMath.bounceSpec(edge: .right, iconSize: 64, isEnabled: true, reduceMotion: false)
    expect(right64 != nil && right64?.keyPath == "transform.translation.x" && right64?.amplitude == 24.0 && right64?.signedPeak == -24.0,
           "Right 64 pt Dock must clamp amplitude at 24 pt and bounce inward (-24 pt)")

    let small20 = DockLaunchBounceMath.bounceSpec(edge: .bottom, iconSize: 20, isEnabled: true, reduceMotion: false)
    expect(small20?.amplitude == 14.0,
           "Small 20 pt Dock must clamp bounce amplitude to minimum 14 pt")

    expect(DockLaunchBounceMath.bounceSpec(edge: .bottom, iconSize: 36, isEnabled: false, reduceMotion: false) == nil,
           "Disabled animateOpeningApplications must yield nil BounceSpec")
    expect(DockLaunchBounceMath.bounceSpec(edge: .bottom, iconSize: 36, isEnabled: true, reduceMotion: true) == nil,
           "macOS Reduce Motion must disable launch bounce")
    expect(DockLaunchBounceMath.bounceSpec(edge: .bottom, iconSize: 0, isEnabled: true, reduceMotion: false) == nil,
           "Non-positive icon size must yield nil BounceSpec")

    // 2. Keyframe geometry invariants & multi-monitor phase sync (Codex P3-02)
    if let spec = bottom36 {
        expect(spec.values.first == 0.0 && spec.values.last == 0.0,
               "Bounce keyframes must begin and end at rest 0.0")
        expect(spec.values.allSatisfy { $0 >= 0.0 },
               "Bottom bounce values must never undershoot below 0.0")
        expect(spec.keyTimes.first == 0.0 && spec.keyTimes.last == 1.0 && spec.keyTimes.count == spec.values.count,
               "Bounce keyTimes must match values count and span [0.0, 1.0]")
        let isStrictlyIncreasing = zip(spec.keyTimes, spec.keyTimes.dropFirst()).allSatisfy { $0 < $1 }
        expect(isStrictlyIncreasing,
               "Bounce keyTimes must be strictly increasing")
        let kf = DockLaunchBounceMath.makeKeyframeAnimation(spec: spec, startedAtMonotonic: 100.0, now: 100.286)
        expect(kf.keyPath == "transform.translation.y"
               && kf.calculationMode == .linear
               && (kf.timingFunctions?.count == spec.values.count - 1)
               && abs(kf.timeOffset - 0.286) < 0.001
               && kf.isRemovedOnCompletion
               && kf.fillMode == .removed,
               "CAKeyframeAnimation must use linear mode, Bezier timing functions, synchronized timeOffset, and non-sticky removal")
    }
    expect(abs(DockLaunchBounceMath.phaseTimeOffset(startedAtMonotonic: 10.0, now: 10.0 + 0.84 * 2.0 + 0.30, cycleDuration: 0.84) - 0.30) < 0.001,
           "phaseTimeOffset must wrap cleanly modulo cycleDuration for displays revealed mid-launch (Codex P3-02)")
    expect(DockLaunchBounceMath.phaseTimeOffset(startedAtMonotonic: 10.0, now: 9.5, cycleDuration: 0.84) == 0,
           "phaseTimeOffset must clamp non-positive elapsed time to 0")
    if let rSpec = right64 {
        expect(rSpec.values.allSatisfy { $0 <= 0.0 },
               "Right-edge bounce values must stay <= 0.0 (never clip into right screen edge)")
    }
    let settle = DockLaunchBounceMath.makeSettleAnimation(keyPath: "transform.translation.y", fromOffset: 12.0)
    expect(settle.keyPath == "transform.translation.y" && settle.isRemovedOnCompletion && settle.fillMode == .removed,
           "Settle animation must animate cleanly back to 0.0 and remove on completion")

    // 3. Eligibility rules (shouldStartLaunchBounce & shouldRunTapClickBounce)
    let safariKind: DockItemKind = .application(bundleID: "com.apple.Safari", url: URL(fileURLWithPath: "/Applications/Safari.app"))
    let folderKind: DockItemKind = .directoryOrFile(url: URL(fileURLWithPath: "/Users/test/Downloads"), isDirectory: true, stackConfig: nil)
    expect(DockLaunchBounceMath.shouldStartLaunchBounce(kind: safariKind, isAlreadyRunning: false, modifiers: [], isEnabled: true, reduceMotion: false),
           "Clicking a non-running app with setting enabled must start launch bounce")
    expect(DockLaunchBounceMath.shouldStartLaunchBounce(kind: safariKind, isAlreadyRunning: false, modifiers: [.option], isEnabled: true, reduceMotion: false),
           "Option-clicking a non-running app still launches it and must start launch bounce")
    expect(!DockLaunchBounceMath.shouldStartLaunchBounce(kind: safariKind, isAlreadyRunning: false, modifiers: [.command], isEnabled: true, reduceMotion: false),
           "Command-clicking a non-running app (Reveal in Finder) must NOT start launch bounce")
    expect(!DockLaunchBounceMath.shouldStartLaunchBounce(kind: safariKind, isAlreadyRunning: false, modifiers: [.control], isEnabled: true, reduceMotion: false),
           "Control-clicking a non-running app must NOT start launch bounce")
    expect(!DockLaunchBounceMath.shouldStartLaunchBounce(kind: safariKind, isAlreadyRunning: true, modifiers: [], isEnabled: true, reduceMotion: false),
           "Clicking an already-running app must NOT start multi-hop launch bounce")
    expect(!DockLaunchBounceMath.shouldStartLaunchBounce(kind: .finder, isAlreadyRunning: false, modifiers: [], isEnabled: true, reduceMotion: false),
           "Finder tile must not trigger multi-hop launch bounce")
    expect(!DockLaunchBounceMath.shouldStartLaunchBounce(kind: folderKind, isAlreadyRunning: false, modifiers: [], isEnabled: true, reduceMotion: false),
           "Folder stack tile must not trigger launch bounce")
    expect(!DockLaunchBounceMath.shouldStartLaunchBounce(kind: .trash(isFull: true), isAlreadyRunning: false, modifiers: [], isEnabled: true, reduceMotion: false),
           "Trash tile must not trigger launch bounce")
    expect(!DockLaunchBounceMath.shouldStartLaunchBounce(kind: safariKind, isAlreadyRunning: false, modifiers: [], isEnabled: false, reduceMotion: false),
           "Setting disabled must suppress launch bounce")
    expect(!DockLaunchBounceMath.shouldStartLaunchBounce(kind: safariKind, isAlreadyRunning: false, modifiers: [], isEnabled: true, reduceMotion: true),
           "Reduce Motion must suppress launch bounce")

    expect(!DockLaunchBounceMath.shouldRunTapClickBounce(willStartLaunchBounce: true, isNonRunningAppLaunch: true, isAnimateOpeningEnabled: true, reduceMotion: false),
           "Tap clickBounce must be suppressed when launchBounce starts so animations never collide")
    expect(!DockLaunchBounceMath.shouldRunTapClickBounce(willStartLaunchBounce: false, isNonRunningAppLaunch: true, isAnimateOpeningEnabled: false, reduceMotion: false),
           "Disabled opening animation must keep non-running app launch clicks completely still")
    expect(!DockLaunchBounceMath.shouldRunTapClickBounce(willStartLaunchBounce: false, isNonRunningAppLaunch: false, isAnimateOpeningEnabled: true, reduceMotion: true),
           "Reduce Motion must suppress tap clickBounce too")
    expect(DockLaunchBounceMath.shouldRunTapClickBounce(willStartLaunchBounce: false, isNonRunningAppLaunch: false, isAnimateOpeningEnabled: false, reduceMotion: false),
           "Already-running apps / folders / Trash keep crisp tap feedback when Reduce Motion is off")

    // 4. Headroom math, settle preservation during 40 ms refreshAll (Codex P2-01), full icon+badge bounds sweep (all 3 edges, step 1 pt), & drag freeze (Codex P1-01)
    expect(DockLaunchBounceMath.canMutatePanelGeometry(isDragDestinationActive: false, isFolderStackDraggingFile: false),
           "Panel geometry mutation allowed when no drag session is active")
    expect(!DockLaunchBounceMath.canMutatePanelGeometry(isDragDestinationActive: true, isFolderStackDraggingFile: false),
           "Panel geometry & bounce layers must stay frozen during Finder CoreDrag (Codex P1-01)")
    expect(!DockLaunchBounceMath.canMutatePanelGeometry(isDragDestinationActive: false, isFolderStackDraggingFile: true),
           "Panel geometry & bounce layers must stay frozen during FolderStack outgoing drag (Codex P1-01)")
    let dragPanelRect = NSRect(x: 500, y: 0, width: 300, height: 60)
    expect(DockLaunchBounceMath.shouldKeepDragFreezeAlive(pressedMouseButtons: 1, pointerInScreen: NSPoint(x: 650, y: 30), panelFrame: dragPanelRect),
           "Holding mouse button while slowly crossing separator must keep CoreDrag freeze alive (Codex P1-01)")
    expect(!DockLaunchBounceMath.shouldKeepDragFreezeAlive(pressedMouseButtons: 0, pointerInScreen: NSPoint(x: 650, y: 30), panelFrame: dragPanelRect),
           "Releasing mouse button must end CoreDrag freeze promptly")
    expect(!DockLaunchBounceMath.shouldKeepDragFreezeAlive(pressedMouseButtons: 1, pointerInScreen: NSPoint(x: 650, y: 200), panelFrame: dragPanelRect),
           "Dragging far outside Dock neighborhood must release CoreDrag freeze")

    // Live DockBarPanel structural freeze test during CoreDrag: opening an extra app mid-drag must NOT mutate
    // currentItems, currentBarSize, or window frame until endDragDestinationAndResync() runs (Codex P1-01).
    if let testScreen = NSScreen.main ?? NSScreen.screens.first {
        let dragPanel = DockBarPanel(screen: testScreen)
        defer { dragPanel.tearDown(); dragPanel.close() }
        let testIcon = NSImage(size: NSSize(width: 32, height: 32))
        let baseItems: [DockItem] = [
            DockItem(id: "finder", label: "Finder", kind: .finder, icon: testIcon, isRunning: true, isFrontmost: false),
            DockItem(id: "pinned-safari-0", label: "Safari", kind: .application(bundleID: "com.apple.Safari", url: URL(fileURLWithPath: "/Applications/Safari.app")), icon: testIcon, isRunning: false, isFrontmost: false),
            DockItem(id: "sep-others", label: "", kind: .separator, icon: NSImage(), isRunning: false, isFrontmost: false),
            DockItem(id: "other-downloads", label: "Downloads", kind: .directoryOrFile(url: URL(fileURLWithPath: "/tmp"), isDirectory: true), icon: testIcon, isRunning: false, isFrontmost: false),
            DockItem(id: "trash", label: "Trash", kind: .trash(isFull: false), icon: testIcon, isRunning: false, isFrontmost: false)
        ]
        dragPanel.updateContentAndGeometry(items: baseItems, on: testScreen, forceLayout: true)
        let preDragBarSize = dragPanel.currentBarSize
        let preDragWindowFrame = dragPanel.frame
        let preDragItemCount = dragPanel.currentItems.count

        // Enter Finder drag session and deliver a structural refresh adding an unpinned running app
        dragPanel.beginDragDestination(at: NSPoint(x: 20, y: 20))
        var expandedItems = baseItems
        expandedItems.insert(
            DockItem(id: "running-999-extra", label: "ExtraApp", kind: .application(bundleID: "com.example.extra", url: URL(fileURLWithPath: "/Applications/Extra.app")), icon: testIcon, isRunning: true, isFrontmost: true, runningAppPID: 999),
            at: 2
        )
        dragPanel.updateContentAndGeometry(items: expandedItems, on: testScreen, forceLayout: false)
        expect(dragPanel.currentItems.count == preDragItemCount
               && dragPanel.currentBarSize == preDragBarSize
               && dragPanel.frame == preDragWindowFrame,
               "updateContentAndGeometry during active CoreDrag must freeze items, barSize, and window frame (Codex P1-01)")

        // End drag session -> deferred structural update reconciles cleanly
        dragPanel.endDragDestinationAndResync()
        expect(dragPanel.currentItems.count == expandedItems.count && dragPanel.currentBarSize.width > preDragBarSize.width,
               "Ending CoreDrag must replay the deferred structural update cleanly (Codex P1-01)")

        // Codex P2-R3-03: Deferred structural update during drag must SURVIVE AutoHide conceal() and be replayed on next reveal()!
        var thirdItems = expandedItems
        thirdItems.insert(
            DockItem(id: "running-1000-second", label: "SecondApp", kind: .application(bundleID: "com.example.second", url: URL(fileURLWithPath: "/Applications/Second.app")), icon: testIcon, isRunning: true, isFrontmost: false, runningAppPID: 1000),
            at: 3
        )
        dragPanel.reveal(animated: false, on: testScreen)
        dragPanel.beginDragDestination(at: NSPoint(x: 20, y: 20))
        expect(dragPanel.hasActivePopup,
               "Active drag destination must also report hasActivePopup==true so AutoHide never conceals mid-drag (Codex P2-R3-03)")
        dragPanel.updateContentAndGeometry(items: thirdItems, on: testScreen, forceLayout: false)
        expect(dragPanel.currentItems.count == expandedItems.count,
               "Third structural update must remain deferred while drag is active")
        // Simulate external conceal (e.g. multi-monitor FolderStack drag from another screen while this panel conceals)
        dragPanel.conceal(animated: false)
        // Next reveal() must consume the preserved deferred update instead of showing stale items!
        dragPanel.reveal(animated: false, on: testScreen)
        expect(dragPanel.currentItems.count == thirdItems.count,
               "Deferred structural update must survive conceal() and replay on next reveal() (Codex P2-R3-03)")
        dragPanel.conceal(animated: false)

        // Codex P2-04 & P3-05: verify DockTileView cancels all 3 keys (clickBounce, launchBounce, launchBounceSettle)
        // on BOTH icon AND badge layers when Reduce Motion activates, while preserving clickBounce when only
        // animateOpeningApplications is disabled.
        let sampleTile = DockTileView(item: baseItems[1], iconSize: 36)
        let dummyClick = CABasicAnimation(keyPath: "transform.translation.y")
        dummyClick.fromValue = 0.0
        dummyClick.toValue = 7.0
        dummyClick.duration = 0.5
        let dummyLaunch = DockLaunchBounceMath.makeKeyframeAnimation(spec: bottom36!)
        let dummySettle = DockLaunchBounceMath.makeSettleAnimation(keyPath: "transform.translation.y", fromOffset: 10.0)
        sampleTile.installBounceAnimationForTesting(dummyClick, forKey: "clickBounce")
        sampleTile.installBounceAnimationForTesting(dummyLaunch, forKey: "launchBounce")
        sampleTile.installBounceAnimationForTesting(dummySettle, forKey: "launchBounceSettle")
        sampleTile.cancelLaunchBounceAnimationsImmediately()
        let afterDisableClick = sampleTile.hasBounceAnimation(forKey: "clickBounce")
        let afterDisableLaunch = sampleTile.hasBounceAnimation(forKey: "launchBounce")
        let afterDisableSettle = sampleTile.hasBounceAnimation(forKey: "launchBounceSettle")
        expect(!afterDisableLaunch.icon && !afterDisableLaunch.badge
               && !afterDisableSettle.icon && !afterDisableSettle.badge
               && afterDisableClick.icon && afterDisableClick.badge,
               "Disabling opening animation must cancel launchBounce & launchBounceSettle on icon+badge while keeping clickBounce (Codex P3-05)")

        // Fresh tile with ALL 3 keys active on BOTH icon and badge -> cancelAllBounceAnimationsImmediately removes all 6!
        let reduceTile = DockTileView(item: baseItems[1], iconSize: 36)
        reduceTile.installBounceAnimationForTesting(dummyClick, forKey: "clickBounce")
        reduceTile.installBounceAnimationForTesting(dummyLaunch, forKey: "launchBounce")
        reduceTile.installBounceAnimationForTesting(dummySettle, forKey: "launchBounceSettle")
        reduceTile.cancelAllBounceAnimationsImmediately()
        let rClick = reduceTile.hasBounceAnimation(forKey: "clickBounce")
        let rLaunch = reduceTile.hasBounceAnimation(forKey: "launchBounce")
        let rSettle = reduceTile.hasBounceAnimation(forKey: "launchBounceSettle")
        expect(!rClick.icon && !rClick.badge && !rLaunch.icon && !rLaunch.badge && !rSettle.icon && !rSettle.badge,
               "Reduce Motion immediate cancellation must remove ALL 3 keys (clickBounce, launchBounce, launchBounceSettle) on icon and badge (Codex P2-04)")
    }

    let resDuringActive = DockLaunchBounceMath.resolveHeadroom(activeBounceMaxAmplitude: 24, remainingSettleDuration: 0, remainingSettleAmplitude: 0, reduceMotion: false)
    expect(resDuringActive.shouldExpand && resDuringActive.amplitude == 24 && resDuringActive.collapseAfterSeconds == nil,
           "Active bounce must keep headroom expanded without scheduling collapse")
    // Simulates didLaunch at t=0ms followed by debounced refreshAll() at t=40ms (130 ms settle still remaining!)
    let resAt40msSettle = DockLaunchBounceMath.resolveHeadroom(activeBounceMaxAmplitude: 0, remainingSettleDuration: 0.130, remainingSettleAmplitude: 24, reduceMotion: false)
    expect(resAt40msSettle.shouldExpand && resAt40msSettle.amplitude == 24 && resAt40msSettle.collapseAfterSeconds == 0.130,
           "Debounced refreshAll() at t=40ms must preserve full settle headroom until landing completes (Codex P2-01)")
    let resAfterSettleDone = DockLaunchBounceMath.resolveHeadroom(activeBounceMaxAmplitude: 0, remainingSettleDuration: 0, remainingSettleAmplitude: 0, reduceMotion: false)
    expect(!resAfterSettleDone.shouldExpand && resAfterSettleDone.amplitude == 0,
           "Headroom must collapse cleanly once settle finishes")
    let resReduceMotionMidSettle = DockLaunchBounceMath.resolveHeadroom(activeBounceMaxAmplitude: 0, remainingSettleDuration: 0.10, remainingSettleAmplitude: 24, reduceMotion: true)
    expect(!resReduceMotionMidSettle.shouldExpand && resReduceMotionMidSettle.amplitude == 0,
           "Enabling Reduce Motion mid-settle must cancel headroom expansion immediately (Codex P3-01)")

    expect(DockLaunchBounceMath.effectiveTopHeadroom(idleTopHeadroom: 3, waveTopHeadroom: 40, isWaveExpanded: false, isLaunchBounceActive: false, bounceAmplitude: 0) == 3,
           "Idle Dock without wave or bounce must preserve tight 3 pt headroom (Issue #9)")
    expect(DockLaunchBounceMath.effectiveTopHeadroom(idleTopHeadroom: 3, waveTopHeadroom: 40, isWaveExpanded: true, isLaunchBounceActive: false, bounceAmplitude: 0) == 40,
           "Wave-only Dock must preserve exact 40 pt headroom")
    let bounceOnlyHeadroom = DockLaunchBounceMath.effectiveTopHeadroom(idleTopHeadroom: 3, waveTopHeadroom: 40, isWaveExpanded: false, isLaunchBounceActive: true, bounceAmplitude: 24)
    expect(bounceOnlyHeadroom == 30,
           "Bounce-only Dock must expand top headroom to amp+6 (30 pt) so icon apex & badge never clip")
    let waveAndBounceHeadroom = DockLaunchBounceMath.effectiveTopHeadroom(idleTopHeadroom: 3, waveTopHeadroom: 40, isWaveExpanded: true, isLaunchBounceActive: true, bounceAmplitude: 24)
    expect(waveAndBounceHeadroom == 64,
           "Simultaneous hover wave + launch bounce must stack headroom (64 pt) for zero clipping")

    // Sweep EVERY integer baseIconSize (14...80) across Bottom, Left, Right with and without max 1.42x wave magnification:
    // verify BOTH the bouncing icon apex AND its actual orientation-specific notification badge stay strictly inside [0, crossThickness] (0.0 pt clip!)
    var allBoundsUnclipped = true
    for baseSizeInt in 14...80 {
        let baseSize = CGFloat(baseSizeInt)
        let amp = DockLaunchBounceMath.bounceAmplitude(iconSize: baseSize, isEnabled: true, reduceMotion: false)
        let barH = baseSize + 16.0
        for waveOn in [false, true] {
            let magIcon = waveOn ? min(76.0, baseSize * 1.42) : baseSize
            let liftY: CGFloat = waveOn ? 3.5 : 0.0
            let hr = DockLaunchBounceMath.effectiveTopHeadroom(
                idleTopHeadroom: 3,
                waveTopHeadroom: 40,
                isWaveExpanded: waveOn,
                isLaunchBounceActive: true,
                bounceAmplitude: amp
            )
            let crossThickness = barH + hr
            let slotW = magIcon + 5.0
            // Bottom edge: tile.y=1, icon=(pad, 9+liftY, magIcon, magIcon), bounce +amp along Y
            let bottomIconFrame = NSRect(x: 2.5, y: 9.0 + liftY, width: magIcon, height: magIcon)
            let bottomBadge = DockBadgeLayoutMath.badgeLayout(forIconFrame: bottomIconFrame, badgeText: "99+").frame
            if 1.0 + bottomIconFrame.maxY + amp > crossThickness || 1.0 + bottomBadge.maxY + amp > crossThickness {
                allBoundsUnclipped = false
            }
            // Left edge: tile.x=1, icon=(9+liftY, pad, magIcon, magIcon), bounce +amp along X
            let leftIconFrame = NSRect(x: 9.0 + liftY, y: (slotW - magIcon) / 2.0, width: magIcon, height: magIcon)
            let leftBadge = DockBadgeLayoutMath.badgeLayout(forIconFrame: leftIconFrame, badgeText: "99+").frame
            if 1.0 + leftIconFrame.maxX + amp > crossThickness || 1.0 + leftBadge.maxX + amp > crossThickness {
                allBoundsUnclipped = false
            }
            // Right edge: rightBarMaxX=hr+barH, tileW=magIcon+liftY+14, tileMinX=rightBarMaxX-1-tileW, icon=(5, pad, magIcon, magIcon), bounce -amp along X
            let rightTileMinX = (hr + barH) - 1.0 - (magIcon + liftY + 14.0)
            let rightIconFrame = NSRect(x: 5.0, y: (slotW - magIcon) / 2.0, width: magIcon, height: magIcon)
            let rightBadge = DockBadgeLayoutMath.badgeLayout(forIconFrame: rightIconFrame, badgeText: "99+").frame
            if rightTileMinX + rightIconFrame.minX - amp < 0 || rightTileMinX + rightBadge.minX - amp < 0 {
                allBoundsUnclipped = false
            }
        }
    }
    expect(allBoundsUnclipped,
           "Across every integer size 14..80 pt, all 3 edges (Bottom/Left/Right), and wave ON/OFF, icon apex & orientation-specific badge must never clip (Codex P2-01)")

    let screenRect = NSRect(x: 0, y: 0, width: 1920, height: 1080)
    let barSz = NSSize(width: 520, height: 64)
    let margin: CGFloat = 6
    for edge in [DockScreenEdge.bottom, .left, .right] {
        let idleWin = DockLayoutMath.panelWindowFrame(screenFrame: screenRect, barSize: barSz, edge: edge, margin: margin, topHeadroom: 3, sideHeadroom: 4)
        let bounceWin = DockLayoutMath.panelWindowFrame(screenFrame: screenRect, barSize: barSz, edge: edge, margin: margin, topHeadroom: bounceOnlyHeadroom, sideHeadroom: 4)
        switch edge {
        case .bottom:
            expect(idleWin.minY + margin == bounceWin.minY + margin && idleWin.minX == bounceWin.minX,
                   "Bottom Dock capsule anchor must stay invariant (0.0 pt jump) during bounce headroom expansion")
        case .left:
            expect(idleWin.minX + margin == bounceWin.minX + margin && idleWin.minY == bounceWin.minY,
                   "Left Dock capsule anchor must stay invariant (0.0 pt jump) during bounce headroom expansion")
        case .right:
            expect(idleWin.minX + 3 == bounceWin.minX + bounceOnlyHeadroom && idleWin.minY == bounceWin.minY,
                   "Right Dock capsule anchor must stay invariant (0.0 pt jump) during bounce headroom expansion")
        }
    }

    // 5. Presentation-translated hit-testing at bounce apex vs Issue #9 transparent headroom click-through (Codex P2-03)
    // Left Dock, 56 pt icon, capsule x=0..72, rest icon x=10..66, bounce +24 pt -> presented icon x=34..90
    let leftBarFrame = NSRect(x: 0, y: 100, width: 72, height: 400)
    let restIconRect = NSRect(x: 10, y: 260, width: 56, height: 56)
    let apexPresentedRect = DockLaunchBounceMath.presentationTranslatedRect(
        baseRect: restIconRect,
        translationX: 24,
        translationY: 0,
        maxAmplitude: 24
    )
    expect(apexPresentedRect == NSRect(x: 34, y: 260, width: 56, height: 56),
           "Left-edge apex presentation rect must shift right by +24 pt")
    expect(DockLayoutMath.isPointInsideInteractiveDock(
        pointInSliding: NSPoint(x: 80, y: 288),
        barFrame: leftBarFrame,
        magnifiedIconFrames: [apexPresentedRect],
        edge: .left,
        edgeMargin: 6,
        isWaveActive: true
    ), "Pointer at x=80 over mid-air bouncing icon apex must hit the interactive Dock (Codex P2-03)")
    expect(!DockLayoutMath.isPointInsideInteractiveDock(
        pointInSliding: NSPoint(x: 80, y: 140),
        barFrame: leftBarFrame,
        magnifiedIconFrames: [apexPresentedRect],
        edge: .left,
        edgeMargin: 6,
        isWaveActive: true
    ), "Pointer at x=80 in empty transparent headroom beside a non-bouncing icon must stay click-through (Issue #9)")
    expect(!DockLayoutMath.isPointInsideInteractiveDock(
        pointInSliding: NSPoint(x: 80, y: 288),
        barFrame: leftBarFrame,
        magnifiedIconFrames: [restIconRect],
        edge: .left,
        edgeMargin: 6,
        isWaveActive: true
    ), "When bouncing icon returns to rest (x=10..66), x=80 in transparent headroom must return to click-through")

    // Stationary-pointer ignoresMouseEvents evolution across rest -> apex -> rest without any mouseMoved event (Codex P2-03)
    let stationaryPt = NSPoint(x: 80, y: 288)
    let insideAtRest1 = DockLayoutMath.isPointInsideInteractiveDock(pointInSliding: stationaryPt, barFrame: leftBarFrame, magnifiedIconFrames: [restIconRect], edge: .left, edgeMargin: 6, isWaveActive: true)
    let insideAtApex = DockLayoutMath.isPointInsideInteractiveDock(pointInSliding: stationaryPt, barFrame: leftBarFrame, magnifiedIconFrames: [apexPresentedRect], edge: .left, edgeMargin: 6, isWaveActive: true)
    let insideAtRest2 = DockLayoutMath.isPointInsideInteractiveDock(pointInSliding: stationaryPt, barFrame: leftBarFrame, magnifiedIconFrames: [restIconRect], edge: .left, edgeMargin: 6, isWaveActive: true)
    let ignoreAtRest1 = DockLaunchBounceMath.shouldPanelIgnoreMouseEvents(isRevealed: true, isModalContextMenuOpen: false, isDragActive: false, isWindowExpanded: true, pointerInPanelFrame: true, isInsideInteractiveDock: insideAtRest1)
    let ignoreAtApex = DockLaunchBounceMath.shouldPanelIgnoreMouseEvents(isRevealed: true, isModalContextMenuOpen: false, isDragActive: false, isWindowExpanded: true, pointerInPanelFrame: true, isInsideInteractiveDock: insideAtApex)
    let ignoreAtRest2 = DockLaunchBounceMath.shouldPanelIgnoreMouseEvents(isRevealed: true, isModalContextMenuOpen: false, isDragActive: false, isWindowExpanded: true, pointerInPanelFrame: true, isInsideInteractiveDock: insideAtRest2)
    expect(ignoreAtRest1 == true && ignoreAtApex == false && ignoreAtRest2 == true,
           "Stationary pointer at x=80 must transition ignoresMouseEvents true (rest) -> false (apex) -> true (rest) (Codex P2-03)")

    // Codex P2-R3-04: AutoHide keep-alive must stay true when pointer rests on a presented bouncing/magnified icon
    // protruding beyond the static keepAliveZone (1920x1080, 54 pt base, 76 pt magnified, 24 pt bounce, 6 pt margin, Y=115 vs static maxY=114).
    let staticKeepAlive54 = DockLayoutMath.keepAliveZone(screenFrame: screenRect, barSize: NSSize(width: 520, height: 70), bottomMargin: 6, edge: .bottom)
    let pointerAboveStaticKeepAlive = NSPoint(x: 960, y: staticKeepAlive54.maxY + 1.0)
    let presentedApexInScreen = NSRect(x: 922, y: 6 + 1 + 9 + 3.5 + 24, width: 76, height: 76) // maxY = 119.5 > 115
    let presentedRestInScreen = NSRect(x: 922, y: 6 + 1 + 9 + 3.5, width: 76, height: 76) // maxY = 95.5 < 115
    expect(!staticKeepAlive54.contains(pointerAboveStaticKeepAlive)
           && DockLaunchBounceMath.isPointerInsideAutoHideKeepAlive(
               pointerInScreen: pointerAboveStaticKeepAlive,
               staticKeepAliveZone: staticKeepAlive54,
               presentedInteractiveIconRectsInScreen: [presentedApexInScreen],
               hasActivePopup: false
           )
           && !DockLaunchBounceMath.isPointerInsideAutoHideKeepAlive(
               pointerInScreen: pointerAboveStaticKeepAlive,
               staticKeepAliveZone: staticKeepAlive54,
               presentedInteractiveIconRectsInScreen: [presentedRestInScreen],
               hasActivePopup: false
           ),
           "AutoHide keep-alive must cover live presented bouncing+magnified icon apex above static keepAliveZone (Codex P2-R3-04)")

    // 6. Launch identity matching (Cryptex/System alias OK, side-by-side copies strictly isolated)
    let safariID = DockLaunchBounceMath.LaunchIdentity(bundleID: "com.apple.Safari", url: URL(fileURLWithPath: "/Applications/Safari.app"))
    let cryptexSafariURL = URL(fileURLWithPath: "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app")
    expect(DockLaunchBounceMath.matches(identity: safariID, bundleID: "com.apple.Safari", url: cryptexSafariURL),
           "Safari in /Applications must match macOS Cryptex /System/.../Safari.app alias")
    let xcodeID = DockLaunchBounceMath.LaunchIdentity(bundleID: "com.apple.dt.Xcode", url: URL(fileURLWithPath: "/Applications/Xcode.app"))
    let xcodeBetaURL = URL(fileURLWithPath: "/Applications/Xcode-beta.app")
    expect(!DockLaunchBounceMath.matches(identity: xcodeID, bundleID: "com.apple.dt.Xcode", url: xcodeBetaURL),
           "Distinct copies (Xcode.app vs Xcode-beta.app) must NEVER cross-bounce")
    expect(!DockLaunchBounceMath.matches(identity: xcodeID, kind: .finder),
           "Non-application DockItemKind must never match a launch identity")
    expect(DockLaunchBounceMath.matches(identity: xcodeID, bundleID: "com.apple.dt.Xcode", url: nil),
           "URL-less workspace stop notification must match identity by bundleID when unambiguous")

    // 7. Completion & workspace transition decisions
    expect(!DockLaunchBounceMath.shouldContinueBounceAfterOpenCompletion(errorPresent: true, isFinishedLaunching: false, isActive: false, isTerminated: false),
           "Launch error must stop bounce immediately")
    expect(!DockLaunchBounceMath.shouldContinueBounceAfterOpenCompletion(errorPresent: false, isFinishedLaunching: true, isActive: false, isTerminated: false),
           "Already finished launch must stop bounce immediately")
    expect(!DockLaunchBounceMath.shouldContinueBounceAfterOpenCompletion(errorPresent: false, isFinishedLaunching: false, isActive: true, isTerminated: false),
           "Already active app must stop bounce immediately")
    expect(!DockLaunchBounceMath.shouldContinueBounceAfterOpenCompletion(errorPresent: false, isFinishedLaunching: false, isActive: false, isTerminated: true),
           "Terminated app must stop bounce immediately")
    expect(DockLaunchBounceMath.shouldContinueBounceAfterOpenCompletion(errorPresent: false, isFinishedLaunching: false, isActive: false, isTerminated: false),
           "Spawned app with isFinishedLaunching==false must continue bouncing until didLaunch/didActivate")
    expect(!DockLaunchBounceMath.shouldContinueBounceAfterOpenCompletion(errorPresent: false, isFinishedLaunching: nil, isActive: nil, isTerminated: nil),
           "Missing runningApp metadata on completion must fail safe and stop bouncing")

    // 8. Coordinator lifecycle: deduplication, concurrent launches, strict PID isolation (Codex P2-02), expiration, stopAll
    let coord = DockLaunchBounceCoordinator(maxDuration: 4.5, scheduleTimeout: false)
    var changeCount = 0
    coord.onChange = { changeCount += 1 }

    let appAURL = URL(fileURLWithPath: "/Applications/AppAlpha.app")
    let appBURL = URL(fileURLWithPath: "/Applications/AppBeta.app")
    let kindA: DockItemKind = .application(bundleID: "com.example.alpha", url: appAURL)
    let kindB: DockItemKind = .application(bundleID: "com.example.beta", url: appBURL)

    let tokA = coord.beginLaunch(bundleID: "com.example.alpha", url: appAURL, now: 100.0)
    expect(coord.activeCount == 1 && coord.activeToken(for: kindA) == tokA && changeCount == 1,
           "beginLaunch must register active bounce and notify onChange")
    let tokADup = coord.beginLaunch(bundleID: "com.example.alpha", url: appAURL, now: 100.4)
    expect(tokADup == tokA && coord.activeCount == 1 && changeCount == 1,
           "Repeated click on already-bouncing app must reuse token without resetting animation")

    let tokB = coord.beginLaunch(bundleID: "com.example.beta", url: appBURL, now: 100.5)
    expect(tokB != tokA && coord.activeCount == 2 && coord.activeToken(for: kindB) == tokB,
           "Two concurrent app launches must bounce independently")

    // App A spawns but hasn't finished launching yet -> records PID 4242 and keeps bouncing
    coord.handleOpenCompletion(token: tokA, errorPresent: false, runningPID: 4242, isFinishedLaunching: false, isActive: false, isTerminated: false)
    expect(coord.activeToken(for: kindA) == tokA && coord.activeCount == 2,
           "Spawning openCompletion (isFinishedLaunching==false) must keep bounce alive and record PID")

    // Codex P2-02 Adversarial Case 1: Late termination from older PID 101 at SAME path must NOT cancel launching PID 4242!
    coord.handleWorkspaceAppEvent(pid: 101, bundleID: "com.example.alpha", url: appAURL, isFinishedLaunching: false, isActive: false, isTerminated: true)
    expect(coord.activeToken(for: kindA) == tokA && coord.activeCount == 2,
           "Late didTerminate of different PID 101 at identical path must NOT cancel launching PID 4242 (Codex P2-02)")

    // Codex P2-02 Per-tile PID isolation: an unpinned sibling instance tile running-101-... must NOT bounce for launching PID 4242
    expect(coord.activeToken(for: kindA, itemID: "running-101-/Applications/AppAlpha.app", runningAppPID: 101) == nil,
           "Unpinned running tile for sibling PID 101 must NOT bounce alongside launching PID 4242 (Codex P2-02)")
    expect(coord.activeToken(for: kindA, itemID: "running-4242-/Applications/AppAlpha.app", runningAppPID: 4242) == tokA,
           "Unpinned running tile matching launching PID 4242 must match active bounce")
    expect(coord.activeToken(for: kindA, itemID: "pinned-alpha-0", runningAppPID: 101) == nil,
           "Pinned tile bound to distinct already-running PID 101 must NOT bounce for launching PID 4242")

    // Stale/unknown token cannot stop App A or App B
    coord.handleOpenCompletion(token: 99999, errorPresent: true, runningPID: nil, isFinishedLaunching: nil, isActive: nil, isTerminated: nil)
    expect(coord.activeCount == 2,
           "Stale completion token must be ignored")

    // Workspace event matching PID 4242 (even with nil URL/bundleID) stops ONLY App A
    coord.handleWorkspaceAppEvent(pid: 4242, bundleID: nil, url: nil, isFinishedLaunching: true, isActive: false, isTerminated: false)
    expect(coord.activeToken(for: kindA) == nil && coord.activeToken(for: kindB) == tokB && coord.activeCount == 1,
           "didLaunch matching App A PID must stop ONLY App A while App B continues bouncing")

    // Codex P2-02 Adversarial Case 2: Two distinct copies sharing same bundleID; URL-less didLaunch for copy 1 (PID 501)
    // must stop ONLY copy 1 (or neither when PID is nil & ambiguous), NEVER copy 2 (PID 502)!
    let copy1URL = URL(fileURLWithPath: "/Applications/Editor.app")
    let copy2URL = URL(fileURLWithPath: "/Applications/Editor Beta.app")
    let copy1Kind: DockItemKind = .application(bundleID: "com.example.editor", url: copy1URL)
    let copy2Kind: DockItemKind = .application(bundleID: "com.example.editor", url: copy2URL)
    let tokCopy1 = coord.beginLaunch(bundleID: "com.example.editor", url: copy1URL, initialPID: 501, now: 101.0)
    let tokCopy2 = coord.beginLaunch(bundleID: "com.example.editor", url: copy2URL, initialPID: 502, now: 101.1)
    // Ambiguous URL-less & PID-less didLaunch must NOT cancel both copies
    coord.handleWorkspaceAppEvent(pid: nil, bundleID: "com.example.editor", url: nil, isFinishedLaunching: true, isActive: false, isTerminated: false)
    expect(coord.activeToken(for: copy1Kind) == tokCopy1 && coord.activeToken(for: copy2Kind) == tokCopy2,
           "Ambiguous URL-less/PID-less notification must NOT cancel two copies sharing bundleID (Codex P2-02)")
    // URL-less didLaunch WITH PID 501 stops ONLY copy 1 while copy 2 keeps bouncing
    coord.handleWorkspaceAppEvent(pid: 501, bundleID: "com.example.editor", url: nil, isFinishedLaunching: true, isActive: false, isTerminated: false)
    expect(coord.activeToken(for: copy1Kind) == nil && coord.activeToken(for: copy2Kind) == tokCopy2,
           "URL-less didLaunch for PID 501 must stop ONLY copy 1 and preserve copy 2 (PID 502) (Codex P2-02)")
    coord.handleWorkspaceAppEvent(pid: 502, bundleID: "com.example.editor", url: nil, isFinishedLaunching: true, isActive: false, isTerminated: false)
    expect(coord.activeToken(for: copy2Kind) == nil,
           "URL-less didLaunch for PID 502 must stop copy 2 cleanly")

    // Codex R2 P2-02 Adversarial Case A: Old instance terminating WITH isFinishedLaunching==true must NOT cancel
    // a newly clicked PID-less launch at the same bundle path!
    let launchWallNow = Date(timeIntervalSince1970: 2_000_000)
    let tokFresh = coord.beginLaunch(bundleID: "com.example.gamma", url: URL(fileURLWithPath: "/Applications/Gamma.app"), initialPID: nil, now: 102.0, wallClockNow: launchWallNow)
    coord.handleWorkspaceAppEvent(
        pid: 801,
        bundleID: "com.example.gamma",
        url: URL(fileURLWithPath: "/Applications/Gamma.app"),
        launchDate: launchWallNow.addingTimeInterval(-30.0),
        isFinishedLaunching: true,
        isActive: false,
        isTerminated: true
    )
    expect(coord.activeToken(for: .application(bundleID: "com.example.gamma", url: URL(fileURLWithPath: "/Applications/Gamma.app"))) == tokFresh,
           "Terminating older instance (even with isFinishedLaunching==true) must NOT cancel fresh PID-less launch (Codex R2 P2-02A)")
    coord.handleWorkspaceAppEvent(pid: 802, bundleID: "com.example.gamma", url: URL(fileURLWithPath: "/Applications/Gamma.app"), launchDate: launchWallNow, isFinishedLaunching: true, isActive: false, isTerminated: false)

    // Codex R2 P2-02 Adversarial Case B: Two distinct PIDs (101 & 202) launching at IDENTICAL bundle path stay isolated!
    let samePathURL = URL(fileURLWithPath: "/Applications/MultiInst.app")
    let samePathKind: DockItemKind = .application(bundleID: "com.example.multi", url: samePathURL)
    let tok101 = coord.beginLaunch(bundleID: "com.example.multi", url: samePathURL, initialPID: 101, now: 102.2)
    let tok202 = coord.beginLaunch(bundleID: "com.example.multi", url: samePathURL, initialPID: 202, now: 102.3)
    expect(tok101 != tok202
           && coord.activeToken(for: samePathKind, itemID: "running-101-/Applications/MultiInst.app", runningAppPID: 101) == tok101
           && coord.activeToken(for: samePathKind, itemID: "running-202-/Applications/MultiInst.app", runningAppPID: 202) == tok202,
           "Two distinct launching PIDs at identical bundle path must receive independent tokens (Codex R2 P2-02B)")
    coord.handleWorkspaceAppEvent(pid: 101, bundleID: "com.example.multi", url: samePathURL, isFinishedLaunching: true, isActive: false, isTerminated: false)
    expect(coord.activeToken(for: samePathKind, itemID: "running-101-/Applications/MultiInst.app", runningAppPID: 101) == nil
           && coord.activeToken(for: samePathKind, itemID: "running-202-/Applications/MultiInst.app", runningAppPID: 202) == tok202,
           "Completing PID 101 must leave sibling PID 202 at identical path bouncing (Codex R2 P2-02B)")
    coord.handleWorkspaceAppEvent(pid: 202, bundleID: "com.example.multi", url: samePathURL, isFinishedLaunching: true, isActive: false, isTerminated: false)

    // Codex R2 P2-02 Adversarial Case C: Two PID-less copies sharing bundleID must NOT both be pruned by URL-less snapshot in periodicTick!
    let tokNoPID1 = coord.beginLaunch(bundleID: "com.example.editor", url: copy1URL, initialPID: nil, now: 102.5, wallClockNow: launchWallNow)
    let tokNoPID2 = coord.beginLaunch(bundleID: "com.example.editor", url: copy2URL, initialPID: nil, now: 102.6, wallClockNow: launchWallNow)
    coord.pruneFinishedUsingSnapshots([
        .init(pid: 901, bundleID: "com.example.editor", bundleURL: nil, launchDate: launchWallNow, isFinishedLaunching: true, isActive: false, isTerminated: false)
    ], now: 103.0)
    expect(coord.activeToken(for: copy1Kind) == tokNoPID1 && coord.activeToken(for: copy2Kind) == tokNoPID2,
           "periodicTick snapshot with nil bundleURL must NOT cancel two PID-less copies sharing bundleID (Codex R2 P2-02C)")
    // Snapshot with explicit copy1URL prunes ONLY copy 1 while copy 2 remains active
    coord.pruneFinishedUsingSnapshots([
        .init(pid: 901, bundleID: "com.example.editor", bundleURL: copy1URL, launchDate: launchWallNow, isFinishedLaunching: true, isActive: false, isTerminated: false)
    ], now: 103.1)
    expect(coord.activeToken(for: copy1Kind) == nil && coord.activeToken(for: copy2Kind) == tokNoPID2,
           "periodicTick snapshot with explicit copy1URL must prune ONLY copy 1 (Codex R2 P2-02C)")
    coord.pruneFinishedUsingSnapshots([
        .init(pid: 902, bundleID: "com.example.editor", bundleURL: copy2URL, launchDate: launchWallNow, isFinishedLaunching: true, isActive: false, isTerminated: false)
    ], now: 103.2)
    expect(coord.activeToken(for: copy2Kind) == nil,
           "periodicTick snapshot with explicit copy2URL must prune copy 2 cleanly")

    // Codex R3 P2-R3-01: Click (PID nil -> T1), willLaunch PID 101 adopts T1, willLaunch PID 202 creates T2,
    // then openCompletion(token: T1, runningPID: 202) must NOT delete or overwrite PID 101!
    let r3Coord = DockLaunchBounceCoordinator(maxDuration: 4.5, scheduleTimeout: false)
    let raceURL = URL(fileURLWithPath: "/Applications/RaceApp.app")
    let raceKind: DockItemKind = .application(bundleID: "com.example.race", url: raceURL)
    let r3T1 = r3Coord.beginLaunch(bundleID: "com.example.race", url: raceURL, initialPID: nil, now: 10.0)
    let r3Adopt101 = r3Coord.beginLaunch(bundleID: "com.example.race", url: raceURL, initialPID: 101, now: 10.05)
    let r3T2 = r3Coord.beginLaunch(bundleID: "com.example.race", url: raceURL, initialPID: 202, now: 10.10)
    expect(r3Adopt101 == r3T1 && r3T2 != r3T1 && r3Coord.activeCount == 2,
           "willLaunch 101 must adopt T1 while willLaunch 202 allocates independent T2")
    // Variant 1: completion for T1 returns PID 202 with isFinishedLaunching==false -> must NOT duplicate PID 202 or overwrite 101
    r3Coord.handleOpenCompletion(token: r3T1, errorPresent: false, runningPID: 202, isFinishedLaunching: false, isActive: false, isTerminated: false)
    expect(r3Coord.activeToken(for: raceKind, itemID: "running-101-/Applications/RaceApp.app", runningAppPID: 101) == r3T1
           && r3Coord.activeToken(for: raceKind, itemID: "running-202-/Applications/RaceApp.app", runningAppPID: 202) == r3T2,
           "openCompletion(T1, pid=202, finished=false) must preserve T1->101 and T2->202 without duplicate PID (Codex P2-R3-01)")
    // Variant 2: completion for T1 returns PID 202 with isFinishedLaunching==true -> cancels ONLY T2 (202), leaving T1 (101) alive!
    r3Coord.handleOpenCompletion(token: r3T1, errorPresent: false, runningPID: 202, isFinishedLaunching: true, isActive: false, isTerminated: false)
    r3Coord.handleWorkspaceAppEvent(pid: 202, bundleID: "com.example.race", url: raceURL, isFinishedLaunching: true, isActive: false, isTerminated: false)
    expect(r3Coord.activeCount == 1
           && r3Coord.activeToken(for: raceKind, itemID: "running-101-/Applications/RaceApp.app", runningAppPID: 101) == r3T1,
           "openCompletion(T1, pid=202, finished=true) followed by didLaunch(202) must keep PID 101 bouncing (Codex P2-R3-01)")
    r3Coord.stopAll()

    // Codex R3 P2-R3-02: Ambiguous URL/PID events must NEVER cancel two competing launches!
    // Case 1: Two known PIDs at identical path + termination event with pid == -1 and launchDate == nil
    let p1 = r3Coord.beginLaunch(bundleID: "com.example.race", url: raceURL, initialPID: 301, now: 20.0)
    let p2 = r3Coord.beginLaunch(bundleID: "com.example.race", url: raceURL, initialPID: 302, now: 20.1)
    r3Coord.handleWorkspaceAppEvent(pid: -1, bundleID: "com.example.race", url: raceURL, launchDate: nil, isFinishedLaunching: false, isActive: false, isTerminated: true)
    expect(r3Coord.activeCount == 2
           && r3Coord.activeToken(for: raceKind, itemID: "running-301-/Applications/RaceApp.app", runningAppPID: 301) == p1
           && r3Coord.activeToken(for: raceKind, itemID: "running-302-/Applications/RaceApp.app", runningAppPID: 302) == p2,
           "Ambiguous didTerminate with pid=-1 and nil launchDate must NOT cancel two known PIDs at identical path (Codex P2-R3-02)")
    r3Coord.stopAll()

    // Case 2 & 3: Two copies with identical filename & bundleID at distinct paths + ONE AppTranslocation event/snapshot
    let dupA = URL(fileURLWithPath: "/Applications/Twin.app")
    let dupB = URL(fileURLWithPath: "/Users/test/Desktop/Twin.app")
    let translocURL = URL(fileURLWithPath: "/private/var/folders/xx/yy/T/AppTranslocation/1234/d/Twin.app")
    let dupAKind: DockItemKind = .application(bundleID: "com.example.twin", url: dupA)
    let dupBKind: DockItemKind = .application(bundleID: "com.example.twin", url: dupB)
    let tDupA = r3Coord.beginLaunch(bundleID: "com.example.twin", url: dupA, initialPID: nil, now: 30.0)
    let tDupB = r3Coord.beginLaunch(bundleID: "com.example.twin", url: dupB, initialPID: nil, now: 30.1)
    r3Coord.handleWorkspaceAppEvent(pid: nil, bundleID: "com.example.twin", url: translocURL, isFinishedLaunching: true, isActive: false, isTerminated: false)
    expect(r3Coord.activeCount == 2 && r3Coord.activeToken(for: dupAKind) == tDupA && r3Coord.activeToken(for: dupBKind) == tDupB,
           "Ambiguous AppTranslocation didLaunch must NOT cancel two distinct copies sharing name & bundleID (Codex P2-R3-02)")
    r3Coord.pruneFinishedUsingSnapshots([
        .init(pid: 0, bundleID: "com.example.twin", bundleURL: translocURL, isFinishedLaunching: true, isActive: false, isTerminated: false)
    ], now: 30.5)
    expect(r3Coord.activeCount == 2 && r3Coord.activeToken(for: dupAKind) == tDupA && r3Coord.activeToken(for: dupBKind) == tDupB,
           "Ambiguous AppTranslocation snapshot in periodicTick must NOT cancel two distinct copies (Codex P2-R3-02)")
    r3Coord.stopAll()

    // Codex R4 P2-R4-01 Full lifecycle sequences (willLaunch -> openCompletion -> didLaunch -> didActivate/snapshot)
    // Repro A1: Click A (T1), Click B (T2), translocated willLaunch(202), openCompletion(T2, pid=202, finished=true), didLaunch(202) -> A alive, B stopped!
    let r4Coord = DockLaunchBounceCoordinator(maxDuration: 4.5, scheduleTimeout: false)
    let r4A1 = r4Coord.beginLaunch(bundleID: "com.example.twin", url: dupA, initialPID: nil, now: 40.0)
    let r4B1 = r4Coord.beginLaunch(bundleID: "com.example.twin", url: dupB, initialPID: nil, now: 40.1)
    _ = r4Coord.beginLaunch(bundleID: "com.example.twin", url: translocURL, initialPID: 202, now: 40.2)
    r4Coord.handleOpenCompletion(token: r4B1, errorPresent: false, runningPID: 202, isFinishedLaunching: true, isActive: false, isTerminated: false, now: 40.3)
    r4Coord.handleWorkspaceAppEvent(pid: 202, bundleID: "com.example.twin", url: translocURL, isFinishedLaunching: true, isActive: false, isTerminated: false, now: 40.35)
    r4Coord.handleWorkspaceAppEvent(pid: 202, bundleID: "com.example.twin", url: translocURL, isFinishedLaunching: true, isActive: true, isTerminated: false, now: 40.40)
    r4Coord.pruneFinishedUsingSnapshots([
        .init(pid: 202, bundleID: "com.example.twin", bundleURL: translocURL, isFinishedLaunching: true, isActive: true, isTerminated: false)
    ], now: 40.8)
    expect(r4Coord.activeCount == 1 && r4Coord.activeToken(for: dupAKind) == r4A1 && r4Coord.activeToken(for: dupBKind) == nil,
           "Translocated B finishing (finished=true) + didLaunch + didActivate + snapshot must leave Copy A alive (Codex P2-R4-01 Repro A/B)")
    r4Coord.stopAll()

    // Repro A2: Same sequence with finished=false -> openCompletion merges shell into B, didLaunch(202) stops ONLY B, didActivate(202) leaves A alive!
    let r4A2 = r4Coord.beginLaunch(bundleID: "com.example.twin", url: dupA, initialPID: nil, now: 50.0)
    let r4B2 = r4Coord.beginLaunch(bundleID: "com.example.twin", url: dupB, initialPID: nil, now: 50.1)
    _ = r4Coord.beginLaunch(bundleID: "com.example.twin", url: translocURL, initialPID: 202, now: 50.2)
    r4Coord.handleOpenCompletion(token: r4B2, errorPresent: false, runningPID: 202, isFinishedLaunching: false, isActive: false, isTerminated: false, now: 50.3)
    r4Coord.handleWorkspaceAppEvent(pid: 202, bundleID: "com.example.twin", url: translocURL, isFinishedLaunching: true, isActive: false, isTerminated: false, now: 50.5)
    r4Coord.handleWorkspaceAppEvent(pid: 202, bundleID: "com.example.twin", url: translocURL, isFinishedLaunching: true, isActive: true, isTerminated: false, now: 50.6)
    expect(r4Coord.activeCount == 1 && r4Coord.activeToken(for: dupAKind) == r4A2 && r4Coord.activeToken(for: dupBKind) == nil,
           "Translocated B (finished=false) -> didLaunch(202) -> didActivate(202) must stop ONLY B and keep Copy A alive (Codex P2-R4-01)")
    r4Coord.stopAll()

    // Repro A3 (Reverse arrival order: didLaunch(202) arrives BEFORE openCompletion(T2, pid=202, finished=false)):
    let r4A3 = r4Coord.beginLaunch(bundleID: "com.example.twin", url: dupA, initialPID: nil, now: 60.0)
    let r4B3 = r4Coord.beginLaunch(bundleID: "com.example.twin", url: dupB, initialPID: nil, now: 60.1)
    _ = r4Coord.beginLaunch(bundleID: "com.example.twin", url: translocURL, initialPID: 202, now: 60.2)
    r4Coord.handleWorkspaceAppEvent(pid: 202, bundleID: "com.example.twin", url: translocURL, isFinishedLaunching: true, isActive: false, isTerminated: false, now: 60.25)
    r4Coord.handleOpenCompletion(token: r4B3, errorPresent: false, runningPID: 202, isFinishedLaunching: false, isActive: false, isTerminated: false, now: 60.30)
    expect(r4Coord.activeCount == 1 && r4Coord.activeToken(for: dupAKind) == r4A3 && r4Coord.activeToken(for: dupBKind) == nil,
           "Reverse arrival order (didLaunch before openCompletion) must stop B cleanly via tombstone while preserving A (Codex P2-R4-01)")
    r4Coord.stopAll()

    // Repro Tile Assignment: Single external translocated launch must NOT animate two distinct pinned Twin.app copies,
    // while a single pinned Safari.app + Cryptex launch DOES animate Safari cleanly!
    _ = r4Coord.beginLaunch(bundleID: "com.example.twin", url: translocURL, initialPID: 303, now: 70.0)
    let twoTwinTiles: [DockLaunchBounceCoordinator.TileDescriptor] = [
        .init(index: 0, identity: DockLaunchBounceMath.LaunchIdentity(bundleID: "com.example.twin", url: dupA), itemID: "pinned-twin-0", runningAppPID: nil),
        .init(index: 1, identity: DockLaunchBounceMath.LaunchIdentity(bundleID: "com.example.twin", url: dupB), itemID: "pinned-twin-1", runningAppPID: nil)
    ]
    expect(r4Coord.resolveActiveBounces(forTiles: twoTwinTiles).isEmpty,
           "External ambiguous AppTranslocation launch must NOT bounce two distinct pinned copies sharing name & bundleID (Codex P2-R4-01)")
    // Codex R5 P2: After DockModelReader.buildItems() runs AppInstanceMatcher.preferredIndex and infers
    // PID 303 onto BOTH pinned Twin copies ([303, 303]), ambiguous AppTranslocation still must NOT bounce both!
    let twoTwinTilesAfterRefresh: [DockLaunchBounceCoordinator.TileDescriptor] = [
        .init(index: 0, identity: DockLaunchBounceMath.LaunchIdentity(bundleID: "com.example.twin", url: dupA), itemID: "pinned-twin-0", runningAppPID: 303),
        .init(index: 1, identity: DockLaunchBounceMath.LaunchIdentity(bundleID: "com.example.twin", url: dupB), itemID: "pinned-twin-1", runningAppPID: 303)
    ]
    expect(r4Coord.resolveActiveBounces(forTiles: twoTwinTilesAfterRefresh).isEmpty,
           "After AppInstanceMatcher assigns inferred PID [303, 303] to both pinned Twin copies, translocated bounce must remain suppressed (Codex R5 P2)")
    r4Coord.stopAll()

    // Exact-path launch of Copy B with PID 303 MUST bounce ONLY tile 1 even if tile 0 also inferred PID 303!
    let tokExactB303 = r4Coord.beginLaunch(bundleID: "com.example.twin", url: dupB, initialPID: 303, now: 75.0)
    let exactBAssigned = r4Coord.resolveActiveBounces(forTiles: twoTwinTilesAfterRefresh)
    expect(exactBAssigned.count == 1 && exactBAssigned[1]?.token == tokExactB303 && exactBAssigned[0] == nil,
           "Exact-path launch of Copy B (PID 303) must bounce ONLY Copy B tile even when both tiles carry inferred PID 303 (Codex R5 P2)")
    r4Coord.stopAll()

    // Codex R5 P3: Click Copy A followed by translocated willLaunch with invalid PID -1 must not leak a second ghost bounce
    let tokP3A = r4Coord.beginLaunch(bundleID: "com.example.twin", url: dupA, initialPID: nil, now: 78.0)
    let tokP3Will = r4Coord.beginLaunch(bundleID: "com.example.twin", url: translocURL, initialPID: -1, now: 78.05)
    r4Coord.handleOpenCompletion(token: tokP3A, errorPresent: false, runningPID: 303, isFinishedLaunching: true, isActive: false, isTerminated: false, now: 78.10)
    r4Coord.handleWorkspaceAppEvent(pid: 303, bundleID: "com.example.twin", url: translocURL, isFinishedLaunching: true, isActive: false, isTerminated: false, now: 78.15)
    expect(tokP3Will == tokP3A && r4Coord.activeCount == 0,
           "Translocated willLaunch with invalid PID -1 must reuse pending unique click and leave 0 residual bounces after completion (Codex R5 P3)")
    r4Coord.stopAll()

    let tokSafariCryptex = r4Coord.beginLaunch(bundleID: "com.apple.Safari", url: cryptexSafariURL, initialPID: 404, now: 80.0)
    let safariTiles: [DockLaunchBounceCoordinator.TileDescriptor] = [
        .init(index: 0, identity: safariID, itemID: "pinned-safari-0", runningAppPID: 404)
    ]
    expect(r4Coord.resolveActiveBounces(forTiles: safariTiles)[0]?.token == tokSafariCryptex,
           "Single unambiguous Cryptex Safari launch must still match pinned /Applications/Safari.app tile (even after PID 404 refresh)")
    r4Coord.stopAll()

    // Prune before deadline keeps App B; prune at deadline clears App B
    coord.pruneExpiredOrFinished(now: 104.0)
    expect(coord.activeToken(for: kindB) == tokB,
           "pruneExpiredOrFinished before deadline must keep active launch")
    coord.pruneExpiredOrFinished(now: 105.0)
    expect(!coord.hasActiveBounces && coord.activeToken(for: kindB) == nil,
           "pruneExpiredOrFinished at/after deadline must guarantee bounded bounce termination")

    // stopAll clears everything and is idempotent
    _ = coord.beginLaunch(bundleID: "com.example.alpha", url: appAURL, now: 200.0)
    let beforeStopAll = changeCount
    coord.stopAll()
    coord.stopAll()
    expect(!coord.hasActiveBounces && changeCount == beforeStopAll + 1,
           "stopAll must clear active bounces and fire onChange exactly once")

    // 9. Settings persistence & default=true in isolated suite
    let suiteName = "io.github.fgomsan.MultiScreenDock.tests.v1140.\(UUID().uuidString)"
    if let suite = UserDefaults(suiteName: suiteName) {
        defer { suite.removePersistentDomain(forName: suiteName) }
        let s = DockSettings(defaults: suite)
        var settingsChanged = 0
        s.onChange = { settingsChanged += 1 }
        expect(s.animateOpeningApplications == true,
               "animateOpeningApplications must default to true matching native macOS Dock")
        s.animateOpeningApplications = false
        expect(s.animateOpeningApplications == false && settingsChanged == 1,
               "Setting animateOpeningApplications=false must persist and trigger onChange")
        let sReloaded = DockSettings(defaults: suite)
        expect(sReloaded.animateOpeningApplications == false,
               "animateOpeningApplications must persist across DockSettings reloads")
    } else {
        expect(false, "Failed to allocate isolated UserDefaults suite for v1.14.0 tests")
    }

    // 10. All 8 languages localized using side-effect-free L10n.overrideLanguageForTesting & measured against actual checkbox width (Codex P3-04)
    let prevOverride = L10n.overrideLanguageForTesting
    defer { L10n.overrideLanguageForTesting = prevOverride }
    let checkboxTextBudget = PreferencesWindowController.fixedWidth - 36 - 32 - 24 // 508 pt usable text width inside card checkbox
    let checkboxFont = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    var localizedLabels = Set<String>()
    for lang in AppLanguage.allCases where lang != .system {
        L10n.overrideLanguageForTesting = lang
        let title = L10n.animateOpeningApplications
        let renderedWidth = ceil((title as NSString).size(withAttributes: [.font: checkboxFont]).width)
        expect(!title.isEmpty && renderedWidth <= checkboxTextBudget,
               "L10n.animateOpeningApplications for \(lang.rawValue) ('\(title)', \(renderedWidth) pt) must fit inside Preferences checkbox (\(checkboxTextBudget) pt)")
        localizedLabels.insert(title)
    }
    expect(localizedLabels.count == 8,
           "All 8 languages must provide distinct translations for L10n.animateOpeningApplications")
}

// MARK: - v1.14.1 SMAppService Launch at Login Recovery Tests

func testV1141LoginItemRecoveryStateMachineAndLocalization() {
    let build2731 = "macOS-27.3.1-26D100"
    let build2740 = "macOS-27.4.0-26E200"

    // 1. P3-01: Locale-independent OS build identifier (live & pure composition)
    let liveOSBuild = DockSettings.currentOSBuildIdentifier()
    expect(liveOSBuild.hasPrefix("macOS-") && !liveOSBuild.contains("Version") && !liveOSBuild.contains("Versión") && !liveOSBuild.contains("Build"),
           "currentOSBuildIdentifier() ('\(liveOSBuild)') must be locale-independent (macOS-X.Y.Z-BUILD)")
    expect(LoginItemRecoveryEvaluator.composeOSBuildIdentifier(major: 27, minor: 3, patch: 1, kernelBuild: " 26D100 ") == "macOS-27.3.1-26D100",
           "composeOSBuildIdentifier must trim kernel build cleanly")
    expect(LoginItemRecoveryEvaluator.composeOSBuildIdentifier(major: 27, minor: 3, patch: 1, kernelBuild: "") == "macOS-27.3.1",
           "composeOSBuildIdentifier must fall back cleanly when kernel build is empty")

    // 2. Non-.app bundle must never bootstrap, register, or prompt
    for status in [LoginItemServiceStatus.notRegistered, .enabled, .requiresApproval, .notFound] {
        let d = LoginItemRecoveryEvaluator.evaluateStartup(
            isRunningFromAppBundle: false,
            storedIntent: .unset,
            currentStatus: status,
            currentOSBuild: build2731,
            lastPromptedOSBuild: nil
        )
        expect(d.intentToPersist == nil && d.action == .noAction,
               "Non-.app bundle must skip intent inference and recovery for status \(status)")
    }

    // 3. P2-05: Tri-state intent (.unset / .enabled / .disabled)
    let unsetEnabled = LoginItemRecoveryEvaluator.evaluateStartup(
        isRunningFromAppBundle: true,
        storedIntent: .unset,
        currentStatus: .enabled,
        currentOSBuild: build2731,
        lastPromptedOSBuild: nil
    )
    expect(unsetEnabled.intentToPersist == .enabled && unsetEnabled.action == .noAction,
           ".unset with .enabled must infer and persist .enabled silently")

    for nonEnabledStatus in [LoginItemServiceStatus.notRegistered, .requiresApproval, .notFound] {
        let d = LoginItemRecoveryEvaluator.evaluateStartup(
            isRunningFromAppBundle: true,
            storedIntent: .unset,
            currentStatus: nonEnabledStatus,
            currentOSBuild: build2731,
            lastPromptedOSBuild: nil
        )
        expect(d.intentToPersist == nil && d.action == .noAction,
               ".unset with \(nonEnabledStatus) must stay .unset (not lock to .disabled) so future System Settings opt-in can be inferred")
    }

    // 4. .disabled must NEVER register or prompt under any status
    for status in [LoginItemServiceStatus.notRegistered, .enabled, .requiresApproval, .notFound] {
        let d = LoginItemRecoveryEvaluator.evaluateStartup(
            isRunningFromAppBundle: true,
            storedIntent: .disabled,
            currentStatus: status,
            currentOSBuild: build2731,
            lastPromptedOSBuild: nil
        )
        expect(d.intentToPersist == nil && d.action == .noAction,
               ".disabled must never act or prompt for status \(status)")
    }

    // 5. .enabled startup transitions & once-per-OS-build throttling
    expect(
        LoginItemRecoveryEvaluator.evaluateStartup(
            isRunningFromAppBundle: true,
            storedIntent: .enabled,
            currentStatus: .enabled,
            currentOSBuild: build2731,
            lastPromptedOSBuild: nil
        ).action == .noAction,
        ".enabled intent with .enabled status must take no action"
    )
    expect(
        LoginItemRecoveryEvaluator.evaluateStartup(
            isRunningFromAppBundle: true,
            storedIntent: .enabled,
            currentStatus: .notFound,
            currentOSBuild: build2731,
            lastPromptedOSBuild: nil
        ).action == .noAction,
        ".enabled intent with .notFound must not show a false-positive approval prompt"
    )
    expect(
        LoginItemRecoveryEvaluator.evaluateStartup(
            isRunningFromAppBundle: true,
            storedIntent: .enabled,
            currentStatus: .notRegistered,
            currentOSBuild: build2731,
            lastPromptedOSBuild: nil
        ).action == .attemptSilentRegister,
        ".enabled intent with .notRegistered must attempt silent re-registration"
    )
    expect(
        LoginItemRecoveryEvaluator.evaluateStartup(
            isRunningFromAppBundle: true,
            storedIntent: .enabled,
            currentStatus: .requiresApproval,
            currentOSBuild: build2731,
            lastPromptedOSBuild: nil
        ).action == .schedulePrompt(.requiresApproval),
        ".enabled intent with .requiresApproval must schedule a .requiresApproval prompt once per OS build"
    )
    expect(
        LoginItemRecoveryEvaluator.evaluateStartup(
            isRunningFromAppBundle: true,
            storedIntent: .enabled,
            currentStatus: .requiresApproval,
            currentOSBuild: build2731,
            lastPromptedOSBuild: build2731
        ).action == .suppressedAlreadyPromptedForOSBuild(.requiresApproval),
        ".requiresApproval on same OS build must be suppressed"
    )
    expect(
        LoginItemRecoveryEvaluator.evaluateStartup(
            isRunningFromAppBundle: true,
            storedIntent: .enabled,
            currentStatus: .requiresApproval,
            currentOSBuild: build2740,
            lastPromptedOSBuild: build2731
        ).action == .schedulePrompt(.requiresApproval),
        ".requiresApproval on a new OS build must schedule one prompt"
    )
    expect(
        LoginItemRecoveryEvaluator.evaluateStartup(
            isRunningFromAppBundle: true,
            storedIntent: .enabled,
            currentStatus: .requiresApproval,
            currentOSBuild: "   ",
            lastPromptedOSBuild: nil
        ).action == .suppressedAlreadyPromptedForOSBuild(.requiresApproval),
        "Empty/whitespace OS build string must not trigger unthrottled prompts"
    )

    // 6. P2-02: Post-silent-registration cleanly separates .enabled, .notFound, .requiresApproval & real registration errors
    expect(
        LoginItemRecoveryEvaluator.evaluateAfterSilentRegisterAttempt(
            didThrowError: false,
            errorDescription: nil,
            postAttemptStatus: .enabled,
            currentOSBuild: build2731,
            lastPromptedOSBuild: nil
        ) == .recoveredSilently,
        "Successful silent register resulting in .enabled must return .recoveredSilently"
    )
    expect(
        LoginItemRecoveryEvaluator.evaluateAfterSilentRegisterAttempt(
            didThrowError: true,
            errorDescription: "Service missing",
            postAttemptStatus: .notFound,
            currentOSBuild: build2731,
            lastPromptedOSBuild: nil
        ) == .serviceNotFound,
        "Post-attempt .notFound must return .serviceNotFound and NEVER ask user to approve a non-existent entry"
    )
    expect(
        LoginItemRecoveryEvaluator.evaluateAfterSilentRegisterAttempt(
            didThrowError: false,
            errorDescription: nil,
            postAttemptStatus: .requiresApproval,
            currentOSBuild: build2731,
            lastPromptedOSBuild: nil
        ) == .schedulePrompt(.requiresApproval),
        "Post-attempt .requiresApproval must schedule .requiresApproval prompt"
    )
    expect(
        LoginItemRecoveryEvaluator.evaluateAfterSilentRegisterAttempt(
            didThrowError: true,
            errorDescription: "Invalid code signature",
            postAttemptStatus: .notRegistered,
            currentOSBuild: build2731,
            lastPromptedOSBuild: nil
        ) == .schedulePrompt(.registrationFailed(errorDescription: "Invalid code signature")),
        "Thrown register() error leaving .notRegistered must preserve errorDescription and use .registrationFailed (not .requiresApproval)"
    )
    expect(
        LoginItemRecoveryEvaluator.evaluateAfterSilentRegisterAttempt(
            didThrowError: false,
            errorDescription: nil,
            postAttemptStatus: .notRegistered,
            currentOSBuild: build2731,
            lastPromptedOSBuild: nil
        ) == .schedulePrompt(.registrationFailed(errorDescription: nil)),
        "Non-throwing register() leaving .notRegistered must use .registrationFailed(errorDescription: nil)"
    )
    expect(
        LoginItemRecoveryEvaluator.evaluateAfterSilentRegisterAttempt(
            didThrowError: true,
            errorDescription: "Denied",
            postAttemptStatus: .notRegistered,
            currentOSBuild: build2731,
            lastPromptedOSBuild: build2731
        ) == .suppressedAlreadyPromptedForOSBuild(.registrationFailed(errorDescription: "Denied")),
        "Failed silent register on an already-prompted OS build must be suppressed"
    )

    // 7. P1-02 & R2-P2-02: Display state mapping (surfaces .recoveryPending for cancel, and .enabled when active legacy LaunchAgent remains on disk)
    expect(LoginItemRecoveryEvaluator.resolveDisplayState(intent: .unset, status: .notRegistered) == .off, "unset + notRegistered -> .off")
    expect(LoginItemRecoveryEvaluator.resolveDisplayState(intent: .disabled, status: .notRegistered) == .off, "disabled + notRegistered -> .off")
    expect(LoginItemRecoveryEvaluator.resolveDisplayState(intent: .enabled, status: .enabled) == .enabled, "enabled + enabled -> .enabled")
    expect(LoginItemRecoveryEvaluator.resolveDisplayState(intent: .enabled, status: .requiresApproval) == .requiresApproval, "enabled + requiresApproval -> .requiresApproval")
    expect(LoginItemRecoveryEvaluator.resolveDisplayState(intent: .enabled, status: .notRegistered) == .recoveryPending, "enabled + notRegistered -> .recoveryPending")
    expect(LoginItemRecoveryEvaluator.resolveDisplayState(intent: .enabled, status: .notFound) == .recoveryPending, "enabled + notFound -> .recoveryPending")
    expect(LoginItemRecoveryEvaluator.resolveDisplayState(intent: .unset, status: .notRegistered, legacyStatus: .enabled) == .enabled,
           "Active legacy LaunchAgent on disk must report .enabled in UI instead of falsely showing OFF (R2-P2-02)")
    expect(LoginItemRecoveryEvaluator.resolveDisplayState(intent: .disabled, status: .notRegistered, legacyStatus: .enabled) == .enabled,
           "If legacy LaunchAgent failed removal and stays .enabled, UI must still report .enabled rather than lying OFF (R2-P2-02)")

    // 8. P3-03 & R2-P3-03: Single-screen launch opens Preferences on manual launch, suppresses on modern OR legacy login auto-launch
    expect(
        LoginItemRecoveryEvaluator.shouldOpenPreferencesOnSingleScreenLaunch(
            screenCount: 1,
            statusBeforeStartupRecovery: .notRegistered,
            hadEnabledLegacyAgentBeforeRecovery: false
        ) == true,
        "1-display manual launch where SMAppService was .notRegistered before recovery must open Preferences even if silent recovery succeeds"
    )
    expect(
        LoginItemRecoveryEvaluator.shouldOpenPreferencesOnSingleScreenLaunch(
            screenCount: 1,
            statusBeforeStartupRecovery: .notRegistered,
            hadEnabledLegacyAgentBeforeRecovery: true
        ) == false,
        "1-display auto-launch via an .enabled legacy LaunchAgent on migration boot must NOT pop Preferences and steal focus (R2-P3-03)"
    )
    expect(
        LoginItemRecoveryEvaluator.shouldOpenPreferencesOnSingleScreenLaunch(
            screenCount: 1,
            statusBeforeStartupRecovery: .requiresApproval,
            hadEnabledLegacyAgentBeforeRecovery: false
        ) == true,
        "1-display manual launch where SMAppService was .requiresApproval must open Preferences"
    )
    expect(
        LoginItemRecoveryEvaluator.shouldOpenPreferencesOnSingleScreenLaunch(
            screenCount: 1,
            statusBeforeStartupRecovery: .enabled,
            hadEnabledLegacyAgentBeforeRecovery: false
        ) == false,
        "1-display auto-launch where SMAppService was already .enabled must NOT steal focus by opening Preferences"
    )
    expect(
        LoginItemRecoveryEvaluator.shouldOpenPreferencesOnSingleScreenLaunch(
            screenCount: 2,
            statusBeforeStartupRecovery: .notRegistered,
            hadEnabledLegacyAgentBeforeRecovery: false
        ) == false,
        "Multi-display launch must not auto-open Preferences"
    )

    // 9. End-to-end DockSettings tests (P1-01: legacyLaunchAgentURL: nil so real ~/Library/LaunchAgents is NEVER touched)
    let suiteName = "io.github.fgomsan.MultiScreenDock.tests.v1141.\(UUID().uuidString)"
    if let suite = UserDefaults(suiteName: suiteName) {
        defer { suite.removePersistentDomain(forName: suiteName) }

        let settings = DockSettings(defaults: suite, legacyLaunchAgentURL: nil)
        expect(settings.launchAtLoginIntent == .unset,
               "Fresh UserDefaults must start with .unset tri-state intent")

        // 9a. P2-05: First launch with .notRegistered stays .unset, then later System Settings opt-in (.enabled) auto-infers .enabled!
        let firstUnset = settings.recoverLaunchAtLoginIfNeeded(
            isAppBundle: true,
            osBuild: build2731,
            statusProvider: { .notRegistered },
            registerHandler: { expect(false, "Must not register while .unset") },
            alertPresenter: { _, _ in expect(false, "Must not prompt while .unset") }
        )
        expect(firstUnset == .noActionNeeded && settings.launchAtLoginIntent == .unset,
               "First launch seeing .notRegistered must keep .unset")

        let laterSystemOptIn = settings.recoverLaunchAtLoginIfNeeded(
            isAppBundle: true,
            osBuild: build2731,
            statusProvider: { .enabled },
            registerHandler: { expect(false, "Already .enabled, must not register") },
            alertPresenter: { _, _ in expect(false, "Already .enabled, must not prompt") }
        )
        expect(laterSystemOptIn == .noActionNeeded && settings.launchAtLoginIntent == .enabled,
               "Later opt-in via System Settings (.enabled) must automatically promote .unset -> .enabled")

        // 9b. Seamless silent recovery after macOS update drops registration
        var simStatus: LoginItemServiceStatus = .notRegistered
        var regCalls = 0
        let silentRec = settings.recoverLaunchAtLoginIfNeeded(
            isAppBundle: true,
            osBuild: build2731,
            statusProvider: { simStatus },
            registerHandler: {
                regCalls += 1
                simStatus = .enabled
            },
            alertPresenter: { _, _ in expect(false, "Silent recovery must not prompt") }
        )
        expect(silentRec == .recoveredSilently && regCalls == 1 && simStatus == .enabled,
               "Dropped Login Item must recover silently in 1 register call with 0 alerts")

        // 9c. P2-03: Deferred 500 ms race revalidation (captured closure — deterministic, no sleep)
        var pendingWork: (() -> Void)?
        var shownReasons: [LoginItemAlertReason] = []
        var capturedActions: LoginItemAlertActions?

        // Race 1: App exits before 500 ms -> OS build MUST NOT be burned!
        simStatus = .requiresApproval
        let race1Outcome = settings.recoverLaunchAtLoginIfNeeded(
            isAppBundle: true,
            osBuild: build2731,
            statusProvider: { simStatus },
            registerHandler: { expect(false, "Must not register on .requiresApproval") },
            scheduleDeferredPrompt: { work in pendingWork = work },
            alertPresenter: { reason, actions in
                shownReasons.append(reason)
                capturedActions = actions
            }
        )
        expect(race1Outcome == .scheduledPrompt(.requiresApproval) && settings.lastLoginItemRecoveryPromptOSBuild == nil && pendingWork != nil,
               "Scheduling deferred prompt must NOT prematurely record OS build before presentation")

        // Race 2: Status becomes .enabled during the 500 ms delay -> alert skipped AND OS build NOT burned!
        simStatus = .enabled
        pendingWork?()
        expect(shownReasons.isEmpty && settings.lastLoginItemRecoveryPromptOSBuild == nil,
               "Transitioning to .enabled during 500 ms window must cancel alert without burning OS build slot")

        // Race 3: User turns Launch at Login OFF during the 500 ms delay -> alert skipped AND OS build NOT burned!
        simStatus = .requiresApproval
        pendingWork = nil
        _ = settings.recoverLaunchAtLoginIfNeeded(
            isAppBundle: true,
            osBuild: build2731,
            statusProvider: { simStatus },
            registerHandler: { expect(false, "Must not register") },
            scheduleDeferredPrompt: { work in pendingWork = work },
            alertPresenter: { reason, _ in shownReasons.append(reason) }
        )
        settings.launchAtLoginIntent = .disabled
        pendingWork?()
        expect(shownReasons.isEmpty && settings.lastLoginItemRecoveryPromptOSBuild == nil,
               "Disabling Launch at Login during 500 ms window must cancel alert without burning OS build slot")

        // Race 4: Status drops from .requiresApproval to .notRegistered during 500 ms window -> do not show approval prompt for unregistered entry!
        settings.launchAtLoginIntent = .enabled
        simStatus = .requiresApproval
        pendingWork = nil
        _ = settings.recoverLaunchAtLoginIfNeeded(
            isAppBundle: true,
            osBuild: build2731,
            statusProvider: { simStatus },
            registerHandler: { expect(false, "Must not register") },
            scheduleDeferredPrompt: { work in pendingWork = work },
            alertPresenter: { reason, _ in shownReasons.append(reason) }
        )
        simStatus = .notRegistered
        pendingWork?()
        expect(shownReasons.isEmpty && settings.lastLoginItemRecoveryPromptOSBuild == nil,
               "Dropping from .requiresApproval to .notRegistered during 500 ms must abort approval alert")

        // Race 5 & R2-P2-03: Keep Off when unregister() FAILS must NOT swallow the error!
        enum UnregErr: LocalizedError {
            case busy
            var errorDescription: String? { "BackgroundTaskManagement busy" }
        }
        simStatus = .requiresApproval
        pendingWork = nil
        var keepOffErrors: [Error] = []
        var uiRefreshCalls = 0
        settings.onLaunchAtLoginStateChange = { uiRefreshCalls += 1 }
        _ = settings.recoverLaunchAtLoginIfNeeded(
            isAppBundle: true,
            osBuild: build2731,
            statusProvider: { simStatus },
            registerHandler: { expect(false, "Must not register") },
            unregisterHandler: { throw UnregErr.busy },
            scheduleDeferredPrompt: { work in pendingWork = work },
            alertPresenter: { reason, actions in
                shownReasons.append(reason)
                capturedActions = actions
            },
            keepOffErrorHandler: { err in keepOffErrors.append(err) }
        )
        pendingWork?()
        expect(shownReasons == [.requiresApproval] && settings.lastLoginItemRecoveryPromptOSBuild == build2731,
               "Valid deferred presentation must record OS build at presentation time and show .requiresApproval alert")
        capturedActions?.keepOff()
        expect(settings.launchAtLoginIntent == .disabled && keepOffErrors.count == 1 && uiRefreshCalls == 1,
               "Keep Off when unregister() fails must persist .disabled, surface the error (NOT swallow it), and refresh UI (R2-P2-03)")
        if let opErr = keepOffErrors.first as? LoginItemOperationError,
           case .disableIncomplete(let detail) = opErr {
            expect(detail == "BackgroundTaskManagement busy",
                   "Keep Off disable error must preserve underlying unregister failure detail (R2-P2-03)")
        } else {
            expect(false, "Expected LoginItemOperationError.disableIncomplete from failed Keep Off")
        }

        // R2-P2-03b: Keep Off when unregister() does not throw yet service stays .enabled (e.g. re-enabled while alert was open)
        settings.launchAtLoginIntent = .enabled
        settings.lastLoginItemRecoveryPromptOSBuild = nil
        simStatus = .requiresApproval
        pendingWork = nil
        keepOffErrors.removeAll()
        _ = settings.recoverLaunchAtLoginIfNeeded(
            isAppBundle: true,
            osBuild: build2731,
            statusProvider: { simStatus },
            registerHandler: { expect(false, "Must not register") },
            unregisterHandler: { /* no throw, yet status stays .enabled */ },
            scheduleDeferredPrompt: { work in pendingWork = work },
            alertPresenter: { _, actions in capturedActions = actions },
            keepOffErrorHandler: { err in keepOffErrors.append(err) }
        )
        pendingWork?()
        // User re-enabled in System Settings while alert was visible, then clicked Keep Off
        simStatus = .enabled
        capturedActions?.keepOff()
        expect(settings.launchAtLoginIntent == .disabled && keepOffErrors.count == 1,
               "Keep Off must verify effective post-unregister status and surface error if service remains .enabled (R2-P2-03)")

        // P2-01: Keep Off when unregister() succeeds -> permanently sets .disabled, unregisters, refreshes UI, never prompts even on newer OS build!
        settings.launchAtLoginIntent = .enabled
        settings.lastLoginItemRecoveryPromptOSBuild = nil
        simStatus = .requiresApproval
        pendingWork = nil
        keepOffErrors.removeAll()
        var unregCalls = 0
        _ = settings.recoverLaunchAtLoginIfNeeded(
            isAppBundle: true,
            osBuild: build2731,
            statusProvider: { simStatus },
            registerHandler: { expect(false, "Must not register") },
            unregisterHandler: {
                unregCalls += 1
                simStatus = .notRegistered
            },
            scheduleDeferredPrompt: { work in pendingWork = work },
            alertPresenter: { _, actions in capturedActions = actions },
            keepOffErrorHandler: { err in keepOffErrors.append(err) }
        )
        pendingWork?()
        capturedActions?.keepOff()
        expect(settings.launchAtLoginIntent == .disabled && unregCalls == 1 && keepOffErrors.isEmpty,
               "Successful Keep Off must persist .disabled, unregister .requiresApproval, and report 0 errors")

        let afterKeepOffNewBuild = settings.recoverLaunchAtLoginIfNeeded(
            isAppBundle: true,
            osBuild: build2740,
            statusProvider: { .requiresApproval },
            registerHandler: { expect(false, "Must never register after Keep Off") },
            alertPresenter: { _, _ in expect(false, "Must never prompt again after Keep Off even on new OS build") }
        )
        expect(afterKeepOffNewBuild == .noActionNeeded,
               "After Keep Off, voluntary revocation must be respected across future macOS builds")

        // 9d. P1-02 & R2-P3-01: Failed manual enable MUST NOT persist .enabled AND non-throwing failure MUST surface feedback via errorHandler!
        enum MockSMError: LocalizedError {
            case invalidSignature
            var errorDescription: String? { "Invalid bundle signature" }
        }
        var capturedErrors: [Error] = []
        let manualFailThrow = settings.setLaunchAtLogin(
            true,
            statusProvider: { .notRegistered },
            registerHandler: { throw MockSMError.invalidSignature },
            unregisterHandler: { expect(false, "Must not unregister on ON") },
            openSettingsHandler: { expect(false, "Must not open settings on .notRegistered failure") },
            errorHandler: { capturedErrors.append($0) }
        )
        expect(!manualFailThrow && capturedErrors.count == 1 && settings.launchAtLoginIntent == .disabled && settings.launchAtLoginDisplayState(statusProvider: { .notRegistered }) == .off,
               "Failed manual enable (thrown error leaving .notRegistered) must NOT persist .enabled or create pending state")

        capturedErrors.removeAll()
        let manualFailSilentNotReg = settings.setLaunchAtLogin(
            true,
            statusProvider: { .notRegistered },
            registerHandler: { /* no throw, yet status stayed .notRegistered */ },
            unregisterHandler: { expect(false, "Must not unregister on ON") },
            openSettingsHandler: { expect(false, "Must not open settings when still .notRegistered") },
            errorHandler: { capturedErrors.append($0) }
        )
        expect(!manualFailSilentNotReg && settings.launchAtLoginIntent == .disabled && (capturedErrors.first as? LoginItemOperationError) == .registrationNotConfirmed,
               "Non-throwing manual enable staying .notRegistered must report .registrationNotConfirmed via errorHandler (R2-P3-01)")

        capturedErrors.removeAll()
        let manualFailSilentNotFound = settings.setLaunchAtLogin(
            true,
            statusProvider: { .notFound },
            registerHandler: { /* no throw, yet status stayed .notFound */ },
            unregisterHandler: { expect(false, "Must not unregister on ON") },
            openSettingsHandler: { expect(false, "Must not open settings when .notFound") },
            errorHandler: { capturedErrors.append($0) }
        )
        expect(!manualFailSilentNotFound && settings.launchAtLoginIntent == .disabled && (capturedErrors.first as? LoginItemOperationError) == .serviceNotFound,
               "Non-throwing manual enable staying .notFound must report .serviceNotFound via errorHandler (R2-P3-01)")

        // 9e. P1-02 & R2-P3-02: Confirmed enable -> failed recovery -> Retry button works AND Cancel via toggle OFF works!
        var liveToggleStatus: LoginItemServiceStatus = .notRegistered
        let manualSuccess = settings.setLaunchAtLogin(
            true,
            statusProvider: { liveToggleStatus },
            registerHandler: { liveToggleStatus = .enabled },
            unregisterHandler: { expect(false, "Must not unregister on ON") },
            openSettingsHandler: { expect(false, "Must not open settings when already .enabled") },
            errorHandler: { _ in expect(false, "No error expected") }
        )
        expect(manualSuccess && settings.launchAtLoginIntent == .enabled && settings.launchAtLoginDisplayState(statusProvider: { liveToggleStatus }) == .enabled,
               "Confirmed manual enable must persist .enabled and display .enabled")

        // Simulate macOS dropping registration + first startup attempt throwing error, then Retry button succeeding!
        liveToggleStatus = .notRegistered
        var attemptCount = 0
        var failedDeferred: (() -> Void)?
        var failedShownReason: LoginItemAlertReason?
        var failedActions: LoginItemAlertActions?
        let failedStartup = settings.recoverLaunchAtLoginIfNeeded(
            isAppBundle: true,
            osBuild: build2740,
            statusProvider: { liveToggleStatus },
            registerHandler: {
                attemptCount += 1
                if attemptCount == 1 {
                    throw MockSMError.invalidSignature
                }
                liveToggleStatus = .enabled
            },
            scheduleDeferredPrompt: { work in failedDeferred = work },
            alertPresenter: { reason, actions in
                failedShownReason = reason
                failedActions = actions
            },
            retryErrorHandler: { _ in expect(false, "Second attempt (Retry) should succeed") }
        )
        expect(failedStartup == .scheduledPrompt(.registrationFailed(errorDescription: "Invalid bundle signature")),
               "Failed startup recovery must schedule .registrationFailed with preserved errorDescription")
        failedDeferred?()
        expect(failedShownReason == .registrationFailed(errorDescription: "Invalid bundle signature") && settings.lastLoginItemRecoveryPromptOSBuild == build2740,
               "Deferred .registrationFailed alert must preserve real error description and record new OS build")
        expect(settings.launchAtLoginDisplayState(statusProvider: { liveToggleStatus }) == .recoveryPending,
               "Failed recovery with stored .enabled intent must surface .recoveryPending in UI so user can cancel")

        // User clicks "Try Again" on the failed-recovery alert (R2-P3-02)
        failedActions?.retry()
        expect(attemptCount == 2 && liveToggleStatus == .enabled && settings.launchAtLoginDisplayState(statusProvider: { liveToggleStatus }) == .enabled,
               "Try Again action on failed-recovery alert must retry registration and restore .enabled (R2-P3-02)")

        // Now drop again and verify user can cancel .recoveryPending directly via toggle OFF
        liveToggleStatus = .notRegistered
        let cancelPending = settings.setLaunchAtLogin(
            false,
            statusProvider: { liveToggleStatus },
            registerHandler: { expect(false, "Must not register on cancel") },
            unregisterHandler: { expect(false, "Must not call unregister when already .notRegistered") },
            openSettingsHandler: { expect(false, "Must not open settings on cancel") },
            errorHandler: { _ in expect(false, "No error expected on cancel") }
        )
        expect(cancelPending && settings.launchAtLoginIntent == .disabled && settings.launchAtLoginDisplayState(statusProvider: { liveToggleStatus }) == .off,
               "Turning OFF a .recoveryPending item must cancel recovery, persist .disabled, and display .off")

        // Reload from UserDefaults suite to confirm persistence
        let reloaded = DockSettings(defaults: suite, legacyLaunchAgentURL: nil)
        expect(reloaded.launchAtLoginIntent == .disabled && reloaded.lastLoginItemRecoveryPromptOSBuild == build2740,
               "Tri-state intent and prompted OS build must persist across DockSettings reloads")
    } else {
        expect(false, "Failed to allocate isolated UserDefaults suite for v1.14.1 tests")
    }

    // 10. P1-01, P2-04, R2-P2-01 & R2-P2-02: Isolated temp-directory legacy LaunchAgent tests (zero access to ~/Library/LaunchAgents)
    let fm = FileManager.default
    let tempDir = fm.temporaryDirectory.appendingPathComponent("msd_legacy_test_\(UUID().uuidString)", isDirectory: true)
    let legacySuiteName = "io.github.fgomsan.MultiScreenDock.tests.v1141.legacy.\(UUID().uuidString)"
    if (try? fm.createDirectory(at: tempDir, withIntermediateDirectories: true)) != nil,
       let legacySuite = UserDefaults(suiteName: legacySuiteName) {
        defer {
            try? fm.removeItem(at: tempDir)
            legacySuite.removePersistentDomain(forName: legacySuiteName)
        }

        let fakePlist = tempDir.appendingPathComponent("io.github.fgomsan.multiscreendock.plist")

        // 10a. R2-P2-01: Revoked / disabled / indeterminate legacy plist when .unset MUST NOT infer .enabled or call register()!
        for revokedLegacyStatus in [LoginItemServiceStatus.requiresApproval, .notRegistered, .notFound] {
            try? Data("<plist/>".utf8).write(to: fakePlist)
            let sRevoked = DockSettings(defaults: legacySuite, legacyLaunchAgentURL: fakePlist)
            sRevoked.launchAtLoginIntent = .unset
            var revokedRegCalls = 0
            let revokedOutcome = sRevoked.recoverLaunchAtLoginIfNeeded(
                isAppBundle: true,
                osBuild: build2731,
                statusProvider: { .notRegistered },
                legacyStatusProvider: { _ in revokedLegacyStatus },
                registerHandler: { revokedRegCalls += 1 },
                alertPresenter: { _, _ in expect(false, "Must not prompt for revoked legacy plist") }
            )
            expect(revokedOutcome == .noActionNeeded && sRevoked.launchAtLoginIntent == .unset && revokedRegCalls == 0,
                   "Legacy plist with status \(revokedLegacyStatus) must NEVER infer .enabled or call register() (R2-P2-01)")
        }

        // 10b. P2-04: Explicit .disabled + legacy plist -> removes stale plist, keeps .disabled, 0 register calls!
        try? Data("<plist/>".utf8).write(to: fakePlist)
        let sDisabled = DockSettings(defaults: legacySuite, legacyLaunchAgentURL: fakePlist)
        sDisabled.launchAtLoginIntent = .disabled
        var disabledRegCalls = 0
        let disabledMigrOutcome = sDisabled.recoverLaunchAtLoginIfNeeded(
            isAppBundle: true,
            osBuild: build2731,
            statusProvider: { .notRegistered },
            legacyStatusProvider: { _ in .enabled },
            registerHandler: { disabledRegCalls += 1 },
            alertPresenter: { _, _ in expect(false, "Must not prompt when explicitly .disabled") }
        )
        expect(disabledMigrOutcome == .noActionNeeded && sDisabled.launchAtLoginIntent == .disabled && disabledRegCalls == 0 && !fm.fileExists(atPath: fakePlist.path),
               "Legacy plist cleanup must respect explicit .disabled intent and make 0 register calls (P2-04)")

        // 10c. R2-P2-02: Working legacy plist (.enabled) + modern .notFound -> PRESERVES legacy plist intact!
        try? Data("<plist/>".utf8).write(to: fakePlist)
        let sNotFound = DockSettings(defaults: legacySuite, legacyLaunchAgentURL: fakePlist)
        sNotFound.launchAtLoginIntent = .unset
        let notFoundOutcome = sNotFound.recoverLaunchAtLoginIfNeeded(
            isAppBundle: true,
            osBuild: build2731,
            statusProvider: { .notFound },
            legacyStatusProvider: { _ in .enabled },
            registerHandler: { expect(false, "Must not register when modern service is .notFound") },
            alertPresenter: { _, _ in expect(false, "Must not prompt on .notFound") }
        )
        expect(notFoundOutcome == .serviceNotFound && fm.fileExists(atPath: fakePlist.path) && sNotFound.launchAtLoginIntent == .unset,
               "Migration when modern service is .notFound must PRESERVE working legacy plist intact (R2-P2-02)")

        // 10d. R2-P2-02: Working legacy plist (.enabled) + failing register() -> PRESERVES legacy plist intact & makes only 1 register call!
        try? Data("<plist/>".utf8).write(to: fakePlist)
        let sFailMigr = DockSettings(defaults: legacySuite, legacyLaunchAgentURL: fakePlist)
        sFailMigr.launchAtLoginIntent = .unset
        var failMigrRegCalls = 0
        enum MigrErr: LocalizedError {
            case denied
            var errorDescription: String? { "Registration denied" }
        }
        let failMigrOutcome = sFailMigr.recoverLaunchAtLoginIfNeeded(
            isAppBundle: true,
            osBuild: build2731,
            statusProvider: { .notRegistered },
            legacyStatusProvider: { _ in .enabled },
            registerHandler: {
                failMigrRegCalls += 1
                expect(fm.fileExists(atPath: fakePlist.path),
                       "Legacy plist MUST still exist on disk while attempting modern register() (R2-P2-02)")
                throw MigrErr.denied
            },
            alertPresenter: { _, _ in }
        )
        expect(failMigrOutcome == .legacyMigrationIncompletePreservedLegacy(errorDescription: "Registration denied")
               && failMigrRegCalls == 1
               && fm.fileExists(atPath: fakePlist.path)
               && sFailMigr.launchAtLoginIntent == .unset,
               "Failed migration register() must preserve working legacy plist intact with 1 register call (R2-P2-02)")

        // 10e. R2-P2-02: Working legacy plist (.enabled) + succeeding register() -> registers FIRST, THEN deletes legacy plist & persists .enabled!
        try? Data("<plist/>".utf8).write(to: fakePlist)
        let sOkMigr = DockSettings(defaults: legacySuite, legacyLaunchAgentURL: fakePlist)
        sOkMigr.launchAtLoginIntent = .unset
        var modernMigrStatus: LoginItemServiceStatus = .notRegistered
        var plistExistedDuringRegister = false
        let okMigrOutcome = sOkMigr.recoverLaunchAtLoginIfNeeded(
            isAppBundle: true,
            osBuild: build2731,
            statusProvider: { modernMigrStatus },
            legacyStatusProvider: { _ in .enabled },
            registerHandler: {
                plistExistedDuringRegister = fm.fileExists(atPath: fakePlist.path)
                modernMigrStatus = .enabled
            },
            alertPresenter: { _, _ in expect(false, "Silent migration success must not prompt") }
        )
        expect(okMigrOutcome == .recoveredSilently
               && plistExistedDuringRegister
               && !fm.fileExists(atPath: fakePlist.path)
               && sOkMigr.launchAtLoginIntent == .enabled,
               "Successful legacy migration must register modern FIRST, then persist .enabled and remove legacy plist (R2-P2-02)")

        // 10e2. R3-P2-01 & R4-P2-01: Working legacy plist (.enabled) + modern .requiresApproval MUST preserve legacy plist AND suppress false "disabled" alert!
        try? Data("<plist/>".utf8).write(to: fakePlist)
        let sReqInit = DockSettings(defaults: legacySuite, legacyLaunchAgentURL: fakePlist)
        sReqInit.launchAtLoginIntent = .unset
        sReqInit.lastLoginItemRecoveryPromptOSBuild = nil
        let reqInitOutcome = sReqInit.recoverLaunchAtLoginIfNeeded(
            isAppBundle: true,
            osBuild: build2731,
            statusProvider: { .requiresApproval },
            legacyStatusProvider: { _ in .enabled },
            registerHandler: { expect(false, "Already .requiresApproval, must not register") },
            scheduleDeferredPrompt: { _ in expect(false, "Must NOT schedule false 'disabled' alert while legacy agent is .enabled (R4-P2-01)") },
            alertPresenter: { _, _ in expect(false, "Must NOT present false 'disabled' alert while legacy agent is .enabled (R4-P2-01)") }
        )
        expect(reqInitOutcome == .legacyAgentActiveAwaitingModernApproval
               && fm.fileExists(atPath: fakePlist.path)
               && sReqInit.launchAtLoginIntent == .enabled
               && sReqInit.hasPendingLegacyCleanup == true,
               "Initial modern .requiresApproval with active legacy plist must preserve legacy, mark pending cleanup, and suppress false 'disabled' alert (R3-P2-01, R4-P2-01)")

        // Defense-in-depth & R5-P2-01: Full deferred callback with late legacy .enabled detection during the 500 ms window
        // must suppress the false alert, arm hasPendingLegacyCleanup = true, and subsequently delete the legacy plist once modern becomes .enabled!
        try? Data("<plist/>".utf8).write(to: fakePlist)
        let sLateLegacy = DockSettings(defaults: legacySuite, legacyLaunchAgentURL: fakePlist)
        sLateLegacy.launchAtLoginIntent = .enabled
        sLateLegacy.lastLoginItemRecoveryPromptOSBuild = nil
        var lateModernStatus: LoginItemServiceStatus = .requiresApproval
        var lateLegacyStatus: LoginItemServiceStatus = .notFound
        var lateDeferredCallback: (() -> Void)?
        let lateStartOutcome = sLateLegacy.recoverLaunchAtLoginIfNeeded(
            isAppBundle: true,
            osBuild: build2731,
            statusProvider: { lateModernStatus },
            legacyStatusProvider: { _ in lateLegacyStatus },
            registerHandler: { expect(false, "Already .requiresApproval, must not register") },
            scheduleDeferredPrompt: { work in lateDeferredCallback = work },
            alertPresenter: { _, _ in expect(false, "Late legacy .enabled during 500 ms delay must suppress generic 'disabled' alert (R5-P2-01)") }
        )
        expect(lateStartOutcome == .scheduledPrompt(.requiresApproval) && lateDeferredCallback != nil,
               "Initial startup with legacy .notFound and modern .requiresApproval schedules deferred revalidation")

        // During 500 ms window, legacy agent transitions to .enabled!
        lateLegacyStatus = .enabled
        lateDeferredCallback?()
        expect(sLateLegacy.hasPendingLegacyCleanup == true
               && sLateLegacy.lastLoginItemRecoveryPromptOSBuild == nil
               && fm.fileExists(atPath: fakePlist.path),
               "Deferred callback detecting late legacy .enabled must suppress alert, preserve plist, and arm hasPendingLegacyCleanup (R5-P2-01)")

        // Later, user approves modern in System Settings without ever opening Preferences -> periodic tick cleans up legacy plist!
        lateModernStatus = .enabled
        let lateCleaned = sLateLegacy.reconcilePendingLegacyCleanupIfModernEnabled(
            force: false,
            now: 500.0,
            statusProvider: { lateModernStatus }
        )
        expect(lateCleaned == .removed
               && !fm.fileExists(atPath: fakePlist.path)
               && sLateLegacy.hasPendingLegacyCleanup == false,
               "Periodic reconciliation after late legacy detection must delete legacy plist once modern becomes .enabled (R5-P2-01)")

        // R5-P3-01: Progressive backoff (5 s -> 15 s -> 60 s) runs BEFORE fileExists/statusProvider on non-forced ticks, while force:true always executes!
        try? Data("<plist/>".utf8).write(to: fakePlist)
        let sBackoff = DockSettings(defaults: legacySuite, legacyLaunchAgentURL: fakePlist)
        sBackoff.launchAtLoginIntent = .enabled
        var statusQueries = 0
        let bo1 = sBackoff.reconcilePendingLegacyCleanupIfModernEnabled(
            force: false,
            now: 100.0,
            statusProvider: { statusQueries += 1; return .requiresApproval }
        )
        expect(bo1 == .preservedAwaitingModernEnabled && statusQueries == 1,
               "First non-forced check queries status and sets 5s backoff (R5-P3-01)")
        let bo2Throttled = sBackoff.reconcilePendingLegacyCleanupIfModernEnabled(
            force: false,
            now: 104.0,
            statusProvider: { statusQueries += 1; return .requiresApproval }
        )
        expect(bo2Throttled == .throttled && statusQueries == 1,
               "Non-forced tick within 5s window must return .throttled BEFORE calling statusProvider (R5-P3-01)")
        let bo3SecondStep = sBackoff.reconcilePendingLegacyCleanupIfModernEnabled(
            force: false,
            now: 106.0,
            statusProvider: { statusQueries += 1; return .requiresApproval }
        )
        expect(bo3SecondStep == .preservedAwaitingModernEnabled && statusQueries == 2,
               "Tick at +6s executes and advances backoff to 15s (R5-P3-01)")
        let bo4Throttled15 = sBackoff.reconcilePendingLegacyCleanupIfModernEnabled(
            force: false,
            now: 118.0,
            statusProvider: { statusQueries += 1; return .requiresApproval }
        )
        expect(bo4Throttled15 == .throttled && statusQueries == 2,
               "Tick within 15s backoff window must throttle BEFORE querying statusProvider (R5-P3-01)")
        let bo5ThirdStep = sBackoff.reconcilePendingLegacyCleanupIfModernEnabled(
            force: false,
            now: 122.0,
            statusProvider: { statusQueries += 1; return .requiresApproval }
        )
        expect(bo5ThirdStep == .preservedAwaitingModernEnabled && statusQueries == 3,
               "Tick past 15s executes and advances backoff to 60s (R5-P3-01)")
        let bo6Throttled60 = sBackoff.reconcilePendingLegacyCleanupIfModernEnabled(
            force: false,
            now: 170.0,
            statusProvider: { statusQueries += 1; return .requiresApproval }
        )
        expect(bo6Throttled60 == .throttled && statusQueries == 3,
               "Tick within 60s backoff window must throttle BEFORE querying statusProvider (R5-P3-01)")
        let bo7Forced = sBackoff.reconcilePendingLegacyCleanupIfModernEnabled(
            force: true,
            now: 171.0,
            statusProvider: { statusQueries += 1; return .enabled }
        )
        expect(bo7Forced == .removed && statusQueries == 4 && !fm.fileExists(atPath: fakePlist.path),
               "force:true (e.g. windowDidBecomeKey) must bypass backoff immediately and remove legacy plist (R5-P3-01)")

        try? Data("<plist/>".utf8).write(to: fakePlist)
        let sReqPost = DockSettings(defaults: legacySuite, legacyLaunchAgentURL: fakePlist)
        sReqPost.launchAtLoginIntent = .unset
        sReqPost.lastLoginItemRecoveryPromptOSBuild = nil
        var postReqStatus: LoginItemServiceStatus = .notRegistered
        let reqPostOutcome = sReqPost.recoverLaunchAtLoginIfNeeded(
            isAppBundle: true,
            osBuild: build2731,
            statusProvider: { postReqStatus },
            legacyStatusProvider: { _ in .enabled },
            registerHandler: { postReqStatus = .requiresApproval },
            scheduleDeferredPrompt: { _ in expect(false, "Must NOT schedule false 'disabled' alert while legacy agent is .enabled (R4-P2-01)") },
            alertPresenter: { _, _ in expect(false, "Must NOT present false 'disabled' alert while legacy agent is .enabled (R4-P2-01)") }
        )
        expect(reqPostOutcome == .legacyAgentActiveAwaitingModernApproval
               && fm.fileExists(atPath: fakePlist.path)
               && sReqPost.launchAtLoginIntent == .enabled
               && sReqPost.hasPendingLegacyCleanup == true,
               "Post-register modern .requiresApproval with active legacy plist must preserve legacy and suppress false alert (R3-P2-01, R4-P2-01)")

        // R4-P2-02: Reconciling before user approves keeps legacy plist; once modern flips to .enabled, reconciliation deletes legacy plist immediately BEFORE next reboot!
        let recBeforeApprove = sReqPost.reconcilePendingLegacyCleanupIfModernEnabled(
            force: true,
            now: 200.0,
            statusProvider: { .requiresApproval }
        )
        expect(recBeforeApprove == .preservedAwaitingModernEnabled && fm.fileExists(atPath: fakePlist.path) && sReqPost.hasPendingLegacyCleanup == true,
               "Reconciliation while modern is still .requiresApproval must preserve legacy plist (R4-P2-02)")

        let recAfterApprove = sReqPost.reconcilePendingLegacyCleanupIfModernEnabled(
            force: false,
            now: 206.0,
            statusProvider: { .enabled }
        )
        expect(recAfterApprove == .removed && !fm.fileExists(atPath: fakePlist.path) && sReqPost.hasPendingLegacyCleanup == false,
               "Reconciliation as soon as modern becomes .enabled must delete legacy plist immediately before next reboot (R4-P2-02)")

        // Manual setLaunchAtLogin(true) resulting in .requiresApproval (with and without exception) must ALSO preserve legacy plist & mark pending cleanup!
        try? Data("<plist/>".utf8).write(to: fakePlist)
        var manualReqOpened = 0
        let manualReqOk = sReqPost.setLaunchAtLogin(
            true,
            statusProvider: { .requiresApproval },
            registerHandler: { /* succeeds, status .requiresApproval */ },
            openSettingsHandler: { manualReqOpened += 1 },
            errorHandler: { _ in expect(false, "No error expected") }
        )
        expect(manualReqOk && manualReqOpened == 1 && fm.fileExists(atPath: fakePlist.path) && sReqPost.hasPendingLegacyCleanup == true,
               "Manual enable resulting in .requiresApproval must preserve working legacy plist and track pending cleanup (R3-P2-01, R4-P2-02)")

        let manualReqThrowOk = sReqPost.setLaunchAtLogin(
            true,
            statusProvider: { .requiresApproval },
            registerHandler: { throw MigrErr.denied },
            openSettingsHandler: { manualReqOpened += 1 },
            errorHandler: { _ in expect(false, "requiresApproval handled by opening settings") }
        )
        expect(manualReqThrowOk && manualReqOpened == 2 && fm.fileExists(atPath: fakePlist.path),
               "Manual enable throwing with status .requiresApproval must NOT delete working legacy plist (R3-P2-01)")

        // 10f. R4-P3-02, R4-P2-02 & R3-P2-02: Deterministic injected removal failure (zero dependency on chmod 0555) + explicit notice + subsequent retry!
        enum MockFSRemovalError: LocalizedError {
            case permissionDenied
            var errorDescription: String? { "Injected EPERM removing legacy plist" }
        }
        var shouldFailRemoval = true
        let deterministicRemover: (URL) throws -> Void = { url in
            if shouldFailRemoval {
                throw MockFSRemovalError.permissionDenied
            }
            try fm.removeItem(at: url)
        }

        // 10f1. Automatic migration: modern register() succeeds (.enabled) YET legacy removal fails -> returns .recoveredWithPendingLegacyCleanup + tracks state!
        try? Data("<plist/>".utf8).write(to: fakePlist)
        let sDet = DockSettings(
            defaults: legacySuite,
            legacyLaunchAgentURL: fakePlist,
            legacyLaunchAgentRemover: deterministicRemover
        )
        sDet.launchAtLoginIntent = .unset
        var detMigrStatus: LoginItemServiceStatus = .notRegistered
        let detMigrOutcome = sDet.recoverLaunchAtLoginIfNeeded(
            isAppBundle: true,
            osBuild: build2731,
            statusProvider: { detMigrStatus },
            legacyStatusProvider: { _ in .enabled },
            registerHandler: { detMigrStatus = .enabled },
            alertPresenter: { _, _ in expect(false, "Pending legacy cleanup on startup must stay non-spammy without modal alert") }
        )
        expect(detMigrOutcome == .recoveredWithPendingLegacyCleanup(errorDescription: "Injected EPERM removing legacy plist")
               && sDet.launchAtLoginIntent == .enabled
               && sDet.hasPendingLegacyCleanup == true
               && sDet.lastLegacyCleanupErrorDescription == "Injected EPERM removing legacy plist"
               && fm.fileExists(atPath: fakePlist.path),
               "Deterministic failed legacy cleanup during automatic migration must return .recoveredWithPendingLegacyCleanup (R3-P2-02, R4-P3-02)")

        // 10f2. Non-forced periodic reconciliation respects progressive backoff (5s) after a failure, then succeeds cleanly when failure clears!
        let throttledFail = sDet.reconcilePendingLegacyCleanupIfModernEnabled(
            force: false,
            now: 1000.0,
            statusProvider: { .enabled }
        )
        expect(throttledFail == .failed("Injected EPERM removing legacy plist"),
               "First reconciliation tick records failure at t=1000")
        let throttledSkip = sDet.reconcilePendingLegacyCleanupIfModernEnabled(
            force: false,
            now: 1004.0,
            statusProvider: { .enabled }
        )
        expect(throttledSkip == .throttled,
               "Repeated periodic tick within backoff window must throttle cleanly without hammering disk")

        // Retry succeeds once error clears and backoff elapses!
        shouldFailRemoval = false
        let retriedOK = sDet.reconcilePendingLegacyCleanupIfModernEnabled(
            force: false,
            now: 1010.0,
            statusProvider: { .enabled }
        )
        expect(retriedOK == .removed
               && !fm.fileExists(atPath: fakePlist.path)
               && sDet.hasPendingLegacyCleanup == false
               && sDet.lastLegacyCleanupErrorDescription == nil,
               "Subsequent retry after failure clears must delete legacy plist and clear pending cleanup state (R4-P2-02, R4-P3-02)")

        // R5-P3-02: No-op remover leaving plist on disk must NOT leak hardcoded English synthetic text into localized error messages!
        try? Data("<plist/>".utf8).write(to: fakePlist)
        let sNoOpRemover = DockSettings(
            defaults: legacySuite,
            legacyLaunchAgentURL: fakePlist,
            legacyLaunchAgentRemover: { _ in /* intentionally does not delete */ }
        )
        var noOpErrors: [Error] = []
        _ = sNoOpRemover.setLaunchAtLogin(
            true,
            statusProvider: { .enabled },
            registerHandler: {},
            errorHandler: { noOpErrors.append($0) }
        )
        expect((noOpErrors.first as? LoginItemOperationError) == .legacyCleanupPending(underlyingDetail: nil),
               "Synthetic still-present removal failure must omit hardcoded English detail text (R5-P3-02)")
        expect(DockSettings.alertTitle(for: LoginItemOperationError.legacyCleanupPending(underlyingDetail: nil)) == L10n.loginItemLegacyCleanupTitle,
               "alertTitle(for: .legacyCleanupPending) must use dedicated non-contradictory title instead of 'Could Not Update Login Item' (R5-P3-02)")
        try? fm.removeItem(at: fakePlist)

        // 10f3. Manual setLaunchAtLogin(true) reaching .enabled with failed legacy cleanup MUST surface non-fatal .legacyCleanupPending notice (NOT silently lump with .removed)!
        shouldFailRemoval = true
        try? Data("<plist/>".utf8).write(to: fakePlist)
        var manualCleanupErrors: [Error] = []
        let manualCleanupRes = sDet.setLaunchAtLogin(
            true,
            statusProvider: { .enabled },
            registerHandler: {},
            errorHandler: { manualCleanupErrors.append($0) }
        )
        expect(manualCleanupRes == true
               && sDet.launchAtLoginIntent == .enabled
               && sDet.hasPendingLegacyCleanup == true
               && manualCleanupErrors.count == 1
               && (manualCleanupErrors.first as? LoginItemOperationError) == .legacyCleanupPending(underlyingDetail: "Injected EPERM removing legacy plist"),
               "Manual enable reaching .enabled with failed legacy cleanup must surface LoginItemOperationError.legacyCleanupPending explicitly (R4-P2-02)")

        // 10f4. Manual setLaunchAtLogin(false) when legacy removal fails MUST return false, surface .disableIncomplete, and display .enabled while legacy stays active!
        var disableErrors: [Error] = []
        let disableResult = sDet.setLaunchAtLogin(
            false,
            statusProvider: { .notRegistered },
            unregisterHandler: { expect(false, "Modern is .notRegistered") },
            errorHandler: { disableErrors.append($0) }
        )
        expect(!disableResult && disableErrors.count == 1 && sDet.launchAtLoginIntent == .disabled && fm.fileExists(atPath: fakePlist.path),
               "Deterministic failed legacy removal during disable must return false and surface error (R2-P2-02, R4-P3-02)")
        expect(sDet.launchAtLoginDisplayState(statusProvider: { .notRegistered }, legacyStatusProvider: { _ in .enabled }) == .enabled,
               "While unremovable active legacy plist stays on disk, display state must honestly report .enabled (R2-P2-02)")

        // Forced reconciliation once permission is restored cleans up stale plist under .disabled intent too!
        shouldFailRemoval = false
        let cleanupAfterDisable = sDet.reconcilePendingLegacyCleanupIfModernEnabled(
            force: true,
            statusProvider: { .notRegistered }
        )
        expect(cleanupAfterDisable == .removed && !fm.fileExists(atPath: fakePlist.path) && sDet.hasPendingLegacyCleanup == false,
               "Forced reconciliation under .disabled must remove legacy plist once failure clears (R4-P2-02, R4-P3-02)")

        // 10g. R3-P3-01 & R4-P3-01: Idempotent unregister() requires postStatus == .notRegistered (NOT .notFound or .enabled)!
        let sIdem = DockSettings(defaults: legacySuite, legacyLaunchAgentURL: nil)
        sIdem.launchAtLoginIntent = .enabled
        var raceStatus: LoginItemServiceStatus = .enabled
        let jobNotFoundErr = NSError(domain: "SMAppServiceErrorDomain", code: Int(kSMErrorJobNotFound), userInfo: nil)
        var idemErrors: [Error] = []
        let idemOK = sIdem.setLaunchAtLogin(
            false,
            statusProvider: { raceStatus },
            unregisterHandler: {
                raceStatus = .notRegistered
                throw jobNotFoundErr
            },
            errorHandler: { idemErrors.append($0) }
        )
        expect(idemOK && idemErrors.isEmpty && sIdem.launchAtLoginIntent == .disabled,
               "kSMErrorJobNotFound + postStatus == .notRegistered must succeed idempotently with 0 alerts (R3-P3-01, R4-P3-01)")

        raceStatus = .enabled
        let posixNoEntErr = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT), userInfo: nil)
        let idemPosixOK = sIdem.setLaunchAtLogin(
            false,
            statusProvider: { raceStatus },
            unregisterHandler: {
                raceStatus = .notRegistered
                throw posixNoEntErr
            },
            errorHandler: { idemErrors.append($0) }
        )
        expect(idemPosixOK && idemErrors.isEmpty,
               "POSIX ENOENT + postStatus == .notRegistered must succeed idempotently (R3-P3-01, R4-P3-01)")

        // R4-P3-01: ENOENT or kSMErrorJobNotFound followed by indeterminate .notFound MUST NOT be treated as idempotent success!
        var indeterminateStatus: LoginItemServiceStatus = .enabled
        var indeterminateErrors: [Error] = []
        let enoentNotFoundOK = sIdem.setLaunchAtLogin(
            false,
            statusProvider: { indeterminateStatus },
            unregisterHandler: {
                indeterminateStatus = .notFound
                throw posixNoEntErr
            },
            errorHandler: { indeterminateErrors.append($0) }
        )
        expect(!enoentNotFoundOK && indeterminateErrors.count == 1,
               "POSIX ENOENT followed by indeterminate .notFound must NOT be treated as idempotent success (R4-P3-01)")

        indeterminateStatus = .enabled
        indeterminateErrors.removeAll()
        let jobNotFoundIndeterminateOK = sIdem.setLaunchAtLogin(
            false,
            statusProvider: { indeterminateStatus },
            unregisterHandler: {
                indeterminateStatus = .notFound
                throw jobNotFoundErr
            },
            errorHandler: { indeterminateErrors.append($0) }
        )
        expect(!jobNotFoundIndeterminateOK && indeterminateErrors.count == 1,
               "kSMErrorJobNotFound followed by indeterminate .notFound must NOT be treated as idempotent success (R4-P3-01)")

        // Counter-check: kSMErrorJobNotFound MUST still report error if modern status remains .enabled!
        let stuckErrorsBox = NSMutableArray()
        let stuckOK = sIdem.setLaunchAtLogin(
            false,
            statusProvider: { .enabled },
            unregisterHandler: { throw jobNotFoundErr },
            errorHandler: { stuckErrorsBox.add($0) }
        )
        expect(!stuckOK && stuckErrorsBox.count == 1,
               "kSMErrorJobNotFound must still surface error if modern status remains .enabled (R3-P3-01)")
    } else {
        expect(false, "Failed to create isolated temp directory for legacy migration tests")
    }

    // 11. P3-02, P2-01, R2-P3-02 & R4-P2-02: All 8 languages localized, neutral phrasing, exact ES/PT terminology, retry UX & checkbox width budgets
    let prevOverride = L10n.overrideLanguageForTesting
    defer { L10n.overrideLanguageForTesting = prevOverride }
    let checkboxTextBudget = PreferencesWindowController.fixedWidth - 36 - 32 - 24 // 508 pt
    let checkboxFont = NSFont.systemFont(ofSize: NSFont.systemFontSize)

    var pendingBadges = Set<String>()
    var approvalTitles = Set<String>()
    var approvalMessages = Set<String>()
    var failedTitles = Set<String>()
    var failedMessages = Set<String>()
    var retryBtns = Set<String>()
    var registerUnconfirmedMsgs = Set<String>()
    var disableIncompleteMsgs = Set<String>()
    var legacyCleanupTitles = Set<String>()
    var legacyCleanupPendingMsgs = Set<String>()
    var openBtns = Set<String>()
    var keepOffBtns = Set<String>()
    var laterBtns = Set<String>()

    for lang in AppLanguage.allCases where lang != .system {
        L10n.overrideLanguageForTesting = lang
        let pendingBadge = L10n.loginItemRecoveryPendingBadge
        let appTitle = L10n.loginItemRecoveryRequiresApprovalTitle
        let appMsg = L10n.loginItemRecoveryRequiresApprovalMessage
        let failTitle = L10n.loginItemRecoveryFailedTitle
        let failMsg = L10n.loginItemRecoveryFailedMessage
        let retryBtn = L10n.loginItemRetryBtn
        let regUnconfirmed = L10n.loginItemRegisterUnconfirmedMessage
        let disIncomplete = L10n.loginItemDisableIncompleteMessage
        let legacyCleanupTitle = L10n.loginItemLegacyCleanupTitle
        let legacyCleanupMsg = L10n.loginItemLegacyCleanupPendingMessage
        let openBtn = L10n.openLoginItemsSettingsBtn
        let keepOffBtn = L10n.loginItemKeepOffBtn
        let laterBtn = L10n.laterButton

        expect(!pendingBadge.isEmpty && !appTitle.isEmpty && !appMsg.isEmpty && !failTitle.isEmpty && !failMsg.isEmpty
               && !retryBtn.isEmpty && !regUnconfirmed.isEmpty && !disIncomplete.isEmpty && !legacyCleanupTitle.isEmpty && !legacyCleanupMsg.isEmpty
               && !openBtn.isEmpty && !keepOffBtn.isEmpty && !laterBtn.isEmpty,
               "All Launch at Login recovery strings must be non-empty for \(lang.rawValue)")
        expect(legacyCleanupTitle != L10n.loginItemErrorTitle,
               "Legacy cleanup title for \(lang.rawValue) must be distinct from generic error title (R5-P3-02)")
        expect(appMsg.contains("MultiScreenDock") && failMsg.contains("MultiScreenDock") && regUnconfirmed.contains("MultiScreenDock") && legacyCleanupMsg.contains("MultiScreenDock"),
               "Recovery and error messages for \(lang.rawValue) must reference MultiScreenDock")

        // Verify neutral phrasing (no false blame on macOS update)
        let lowerApp = appMsg.lowercased()
        expect(!lowerApp.contains("update") && !lowerApp.contains("actualización") && !lowerApp.contains("mise à jour") && !lowerApp.contains("aktualisierung") && !lowerApp.contains("atualização") && !lowerApp.contains("aggiornamento") && !lowerApp.contains("アップデート") && !lowerApp.contains("更新"),
               "Approval message for \(lang.rawValue) must be neutral and not falsely blame a macOS update (P2-01)")

        // R2-P3-02: Failed message must reference the Try Again button text directly
        expect(failMsg.contains(retryBtn),
               "Failed recovery message for \(lang.rawValue) must match the '\(retryBtn)' retry action cleanly (R2-P3-02)")

        if lang == .es {
            expect(appMsg.contains("al iniciar sesión") && !appMsg.contains("arrancar") && failMsg.contains("al iniciar sesión"),
                   "Spanish strings must use 'al iniciar sesión' (P3-02)")
        }
        if lang == .pt {
            expect(appMsg.contains("Itens de Início de Sessão") && disIncomplete.contains("Itens de Início de Sessão") && openBtn.contains("Itens de Início de Sessão"),
                   "Portuguese strings must use official 'Itens de Início de Sessão' terminology (P3-02)")
        }

        pendingBadges.insert(pendingBadge)
        approvalTitles.insert(appTitle)
        approvalMessages.insert(appMsg)
        failedTitles.insert(failTitle)
        failedMessages.insert(failMsg)
        retryBtns.insert(retryBtn)
        registerUnconfirmedMsgs.insert(regUnconfirmed)
        disableIncompleteMsgs.insert(disIncomplete)
        legacyCleanupTitles.insert(legacyCleanupTitle)
        legacyCleanupPendingMsgs.insert(legacyCleanupMsg)
        openBtns.insert(openBtn)
        keepOffBtns.insert(keepOffBtn)
        laterBtns.insert(laterBtn)

        for state in [LaunchAtLoginDisplayState.requiresApproval, .recoveryPending] {
            let title = DockSettings.launchAtLoginControlTitle(for: state)
            let renderedWidth = ceil((title as NSString).size(withAttributes: [.font: checkboxFont]).width)
            expect(renderedWidth <= checkboxTextBudget,
                   "Launch at Login checkbox (\(state)) for \(lang.rawValue) ('\(title)', \(renderedWidth) pt) must fit inside \(checkboxTextBudget) pt")
        }
    }
    expect(pendingBadges.count == 8, "All 8 languages must have distinct loginItemRecoveryPendingBadge translations")
    expect(approvalTitles.count == 8, "All 8 languages must have distinct loginItemRecoveryRequiresApprovalTitle translations")
    expect(approvalMessages.count == 8, "All 8 languages must have distinct loginItemRecoveryRequiresApprovalMessage translations")
    expect(failedTitles.count == 8, "All 8 languages must have distinct loginItemRecoveryFailedTitle translations")
    expect(failedMessages.count == 8, "All 8 languages must have distinct loginItemRecoveryFailedMessage translations")
    expect(retryBtns.count == 8, "All 8 languages must have distinct loginItemRetryBtn translations")
    expect(registerUnconfirmedMsgs.count == 8, "All 8 languages must have distinct loginItemRegisterUnconfirmedMessage translations")
    expect(disableIncompleteMsgs.count == 8, "All 8 languages must have distinct loginItemDisableIncompleteMessage translations")
    expect(legacyCleanupTitles.count == 8, "All 8 languages must have distinct loginItemLegacyCleanupTitle translations")
    expect(legacyCleanupPendingMsgs.count == 8, "All 8 languages must have distinct loginItemLegacyCleanupPendingMessage translations")
    expect(openBtns.count == 8, "All 8 languages must have distinct openLoginItemsSettingsBtn translations")
    expect(keepOffBtns.count == 8, "All 8 languages must have distinct loginItemKeepOffBtn translations")
    expect(laterBtns.count == 8, "All 8 languages must have distinct laterButton translations")
}

@main
struct TestRunner {
    @MainActor
    static func main() {
        testIconSizingNeverOverflowsDisplay()
        testTriggerZoneStrictlyInsideKeepAliveZone()
        testAppInstanceMatcherURLPriority()
        testDockFileDataURLParsing()
        testIdenticalMonitorsRuntimeKeyDisambiguation()
        testStructuralSignatureInPlaceStateChanges()
        testStackedDisplayGeometryDetection()
        testSettingsBoundsValidationInIsolatedSuite()
        testLocalizationAndLanguageDetectionSideEffectFree()
        testApplicationClickReopenAndHiddenSemantics()
        testTwinMonitorPersistentDisambiguation()
        testUpdateCheckerAndFeedbackHelpers()
        testFolderStackSortStyleGeometryAndDirectoryReader()
        testContinuousCosineWaveMagnificationAndFocalLock()
        testFanStackHitTestingFirstMouseAndDragLifecycleOnStackedMonitors()
        testSmartAutoHideWindowOverlapAndQuartzCoordinateConversion()
        testLightDarkAppearanceAndFullscreenDisplayDetection()
        testDockPositionLeftRightBottomGeometryAndNativeDockOverlap()
        testMacAppStoreMenuComplianceAndSandboxFallbackApps()
        testDockSpacerTilesParsingAndLayout()
        testSecondaryMenuBarGeometryAndPreferencesWindowIntegration()
        testV161AuditHardeningAndWindowSpaceReservation()
        testIssue9ClickThroughAndNoShrinkingLoop()
        testV170PerDisplayDockPosition()
        testV180MenuBarPersistenceAndNotificationBadges()
        testV190WindowCyclingAndFolderStackSymlinksAliases()
        testV1100CascadingListHoverPlacementAndSafeTriangle()
        testV1110DynamicListSizingInternalDropValidationAndSettings()
        testV1120WindowPreviewsMatchingLayoutCorridorCacheAndSettings()
        testV1121StaleProcessLivenessAndAccessibilityGuidance()
        testV1122PreviewDeduplicationAndMinimizedThumbnails()
        testV1130AppSpecificRightClickContextMenu()
        testV1140OpeningBounceAnimationAndSettings()
        testV1141LoginItemRecoveryStateMachineAndLocalization()

        print("MultiScreenDock Tests: \(passedTests) passed, \(failedTests) failed.")
        if failedTests > 0 {
            Foundation.exit(1)
        }
    }
}
