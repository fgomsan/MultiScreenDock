import Cocoa
import ApplicationServices

enum DockWindowOverlapDetector {
    struct StandardWindowInfo {
        let pid: pid_t
        let rectInAppKit: NSRect
    }

    static let ignoredOwnerNames: Set<String> = [
        "Window Server",
        "Dock",
        "Control Center",
        "NotificationCenter",
        "Notification Center",
        "SystemUIServer",
        "Spotlight",
        "loginwindow",
        "Wallpaper",
        // Screen-dimming utility whose full-screen layer-0 overlay covers inactive displays.
        "Monocle"
    ]

    /// Extracts an AppKit-coordinate rect from a `CGWindowListCopyWindowInfo` dictionary if it
    /// represents a visible, standard (layer 0) non-ignored application window.
    static func standardWindowRectInAppKit(
        from entry: [String: Any],
        ownPID: pid_t = ProcessInfo.processInfo.processIdentifier,
        primaryScreenHeight: CGFloat
    ) -> NSRect? {
        standardWindowInfoInAppKit(from: entry, ownPID: ownPID, primaryScreenHeight: primaryScreenHeight)?.rectInAppKit
    }

    static func standardWindowInfoInAppKit(
        from entry: [String: Any],
        ownPID: pid_t = ProcessInfo.processInfo.processIdentifier,
        primaryScreenHeight: CGFloat
    ) -> StandardWindowInfo? {
        guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0 else { return nil }
        let pid = (entry[kCGWindowOwnerPID as String] as? pid_t) ?? 0
        if pid == ownPID { return nil }
        if let alpha = entry[kCGWindowAlpha as String] as? Double, alpha <= 0.05 { return nil }
        if let onScreen = entry[kCGWindowIsOnscreen as String] as? Bool, !onScreen { return nil }
        if let ownerName = entry[kCGWindowOwnerName as String] as? String,
           ignoredOwnerNames.contains(ownerName) {
            return nil
        }
        guard let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
              let cgRect = CGRect(dictionaryRepresentation: boundsDict),
              cgRect.width >= 80,
              cgRect.height >= 60 else {
            return nil
        }
        let rect = DockLayoutMath.quartzRectToAppKit(cgRect, primaryScreenHeight: primaryScreenHeight)
        return StandardWindowInfo(pid: pid, rectInAppKit: rect)
    }

    /// Queries on-screen standard application windows (layer 0) using public CoreGraphics metadata
    /// (`CGWindowListCopyWindowInfo`, which requires zero Accessibility or Screen Recording permissions)
    /// and converts their bounds into AppKit global screen coordinates.
    static func currentStandardWindowRectsInAppKit(screens: [NSScreen] = NSScreen.screens) -> [NSRect] {
        currentStandardWindowsInAppKit(screens: screens).map { $0.rectInAppKit }
    }

    static func currentStandardWindowsInAppKit(screens: [NSScreen] = NSScreen.screens) -> [StandardWindowInfo] {
        guard let primary = screens.first(where: { $0.frame.origin == .zero }) ?? screens.first else { return [] }
        let primaryHeight = primary.frame.height
        let ownPID = ProcessInfo.processInfo.processIdentifier

        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return []
        }

        return infoList.compactMap {
            standardWindowInfoInAppKit(from: $0, ownPID: ownPID, primaryScreenHeight: primaryHeight)
        }
    }
}

final class MultiScreenController {
    static let shared = MultiScreenController()

    private struct ScreenAutoHideContext {
        let screen: NSScreen
        let runtimeKey: String
        let hasBelow: Bool
    }

    private var panelsByScreenKey: [String: DockBarPanel] = [:]
    private var hintsByScreenKey: [String: EdgeHintPanel] = [:]
    private var menuBarsByScreenKey: [String: SecondaryMenuBarPanel] = [:]
    private var cachedAutoHideScreens: [ScreenAutoHideContext] = []
    private var smartOverlappedScreenKeys: Set<String> = []
    private var fullscreenSuppressedScreenKeys: Set<String> = []
    private var axFullscreenCache: [String: (isFullscreen: Bool, checkedAt: CFAbsoluteTime)] = [:]
    private var axFullscreenPendingKeys: Set<String> = []
    private var axFullscreenGeneration: UInt64 = 0

    private var revealWorkItems: [String: DispatchWorkItem] = [:]
    private var hideWorkItems: [String: DispatchWorkItem] = [:]
    private var trailingMouseEval: DispatchWorkItem?

    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var pollTimer: Timer?
    private var clockTimer: Timer?
    private var isScreensAsleep: Bool = false
    private var workspaceDebounceWorkItem: DispatchWorkItem?
    private var isImmediateQuitRefreshScheduled = false
    private var runningAppsObservation: NSKeyValueObservation?
    private var exitWatchSourcesByPID: [pid_t: DispatchSourceProcess] = [:]
    private var exitWatchTimeoutsByPID: [pid_t: DispatchWorkItem] = [:]
    private var lastNativeInsetsSignature: String = ""
    private var lastRunningAppsSignature: String = ""
    private var lastKnownAccessibilityTrusted: Bool = LiveAppMenuIntrospector.isAccessibilityTrusted
    private var lastMouseEvalTime: CFAbsoluteTime = 0

    private init() {}

    deinit {
        runningAppsObservation?.invalidate()
        for timeout in exitWatchTimeoutsByPID.values { timeout.cancel() }
        exitWatchTimeoutsByPID.removeAll()
        for src in exitWatchSourcesByPID.values { src.cancel() }
        exitWatchSourcesByPID.removeAll()
    }

    func start() {
        DockSettings.shared.migrateLegacyDisabledScreenKeysIfNeeded()
        DockSettings.shared.onChange = { [weak self] in
            DockWindowSpaceReserver.shared.invalidatePendingAdjustments()
            self?.cancelAllPendingTransitions()
            if !DockSettings.shared.animateOpeningApplications {
                MainActor.assumeIsolated {
                    DockLaunchBounceCoordinator.shared.stopAll()
                }
            }
            DockBadgeReader.shared.refreshIfNeeded(force: true)
            self?.refreshAll(forceLayout: true)
        }
        DockBadgeReader.shared.onSnapshotChange = { [weak self] in
            self?.refreshAll(forceLayout: false)
        }
        MainActor.assumeIsolated {
            DockLaunchBounceCoordinator.shared.onChange = { [weak self] in
                self?.syncLaunchBounceAnimations()
            }
        }

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleScreenChange), name: NSApplication.didChangeScreenParametersNotification, object: nil)

        let wsnc = NSWorkspace.shared.notificationCenter
        wsnc.addObserver(self, selector: #selector(handleWillLaunchApplication(_:)), name: NSWorkspace.willLaunchApplicationNotification, object: nil)
        let wsEvents: [NSNotification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification
        ]
        for name in wsEvents {
            wsnc.addObserver(self, selector: #selector(handleWorkspaceEvent(_:)), name: name, object: nil)
        }
        wsnc.addObserver(self, selector: #selector(handleActiveSpaceDidChange), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        wsnc.addObserver(self, selector: #selector(handleScreensDidSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        wsnc.addObserver(self, selector: #selector(handleScreensDidWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        wsnc.addObserver(self, selector: #selector(handleAccessibilityDisplayOptionsChanged), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)

        runningAppsObservation = NSWorkspace.shared.observe(\.runningApplications, options: []) { [weak self] _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, !self.isScreensAsleep else { return }
                    let currentSig = DockModelReader.shared.liveRegularAppsSignature()
                    guard currentSig != self.lastRunningAppsSignature else { return }
                    self.lastRunningAppsSignature = currentSig
                    self.scheduleImmediateQuitRefresh()
                }
            }
        }

        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleSystemAppearanceChange),
            name: NSNotification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil
        )

        refreshAll(forceLayout: true)
        DockBadgeReader.shared.refreshIfNeeded(force: true)

        let timer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            self?.periodicTick()
        }
        timer.tolerance = 0.25
        pollTimer = timer

        let cTimer = Timer.scheduledTimer(withTimeInterval: 15.0, repeats: true) { [weak self] _ in
            self?.clockTick()
        }
        cTimer.tolerance = 5.0
        clockTimer = cTimer
    }

    private func syncMouseMonitors(shouldListen: Bool) {
        if shouldListen {
            guard globalMouseMonitor == nil, localMouseMonitor == nil else { return }
            let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]

            globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
                self?.throttledMouseCheck()
            }

            localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
                self?.throttledMouseCheck()
                return event
            }
        } else {
            trailingMouseEval?.cancel()
            trailingMouseEval = nil
            if let g = globalMouseMonitor {
                NSEvent.removeMonitor(g)
                globalMouseMonitor = nil
            }
            if let l = localMouseMonitor {
                NSEvent.removeMonitor(l)
                localMouseMonitor = nil
            }
        }
    }

    private func isScreenAutoHiding(key: String) -> Bool {
        switch DockSettings.shared.visibilityMode {
        case .alwaysVisible:
            return false
        case .autoHide:
            return true
        case .smartAutoHide:
            return smartOverlappedScreenKeys.contains(key)
        }
    }

    func refreshMouseMonitorState() {
        let anyActiveHover = panelsByScreenKey.values.contains { $0.isRevealed && $0.needsActiveHoverTracking }
        syncMouseMonitors(shouldListen: !isScreensAsleep && (!cachedAutoHideScreens.isEmpty || anyActiveHover))
    }

    func syncMousePassthroughNow() {
        syncRevealedPanelsMousePassthrough(at: NSEvent.mouseLocation)
    }

    private func syncRevealedPanelsMousePassthrough(at mousePos: NSPoint) {
        for panel in panelsByScreenKey.values where panel.isRevealed {
            panel.syncMousePassthrough(at: mousePos)
        }
    }

    private func throttledMouseCheck() {
        let mousePos = NSEvent.mouseLocation
        // Zero-latency click-through sync so transparent Dock headroom never swallows clicks on adjacent window controls
        syncRevealedPanelsMousePassthrough(at: mousePos)

        guard !cachedAutoHideScreens.isEmpty else { return }
        let now = CFAbsoluteTimeGetCurrent()
        let elapsed = now - lastMouseEvalTime
        if elapsed < 0.016 {
            trailingMouseEval?.cancel()
            let remaining = max(0.004, 0.016 - elapsed)
            let work = DispatchWorkItem { [weak self] in
                guard let self = self else { return }
                self.trailingMouseEval = nil
                self.lastMouseEvalTime = CFAbsoluteTimeGetCurrent()
                let pos = NSEvent.mouseLocation
                self.syncRevealedPanelsMousePassthrough(at: pos)
                self.evaluateAutoHideState(at: pos)
            }
            trailingMouseEval = work
            DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: work)
            return
        }
        trailingMouseEval?.cancel()
        trailingMouseEval = nil
        lastMouseEvalTime = now
        evaluateAutoHideState(at: mousePos)
    }

    @MainActor
    @objc private func handleScreenChange() {
        axFullscreenGeneration &+= 1
        axFullscreenCache.removeAll()
        axFullscreenPendingKeys.removeAll()
        DockWindowSpaceReserver.shared.invalidatePendingAdjustments()
        HoverBubbleController.shared.hide()
        WindowPreviewController.shared.dismiss(animated: false)
        WindowPreviewController.shared.clearCache()
        cancelAllPendingTransitions()
        refreshAll(forceLayout: true)
    }

    @MainActor
    func syncLaunchBounceAnimations() {
        for panel in panelsByScreenKey.values {
            panel.syncLaunchBounceAnimations()
        }
    }

    @MainActor
    @objc private func handleWillLaunchApplication(_ note: Notification) {
        guard !isScreensAsleep,
              DockSettings.shared.animateOpeningApplications,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.processIdentifier > 0,
              app.activationPolicy == .regular,
              !app.isFinishedLaunching,
              !app.isTerminated,
              let appURL = app.bundleURL else {
            return
        }
        let matchesRevealed = panelsByScreenKey.values.contains { panel in
            panel.isRevealed && panel.containsApplicationTile(bundleID: app.bundleIdentifier, url: appURL)
        }
        guard matchesRevealed else { return }
        DockLaunchBounceCoordinator.shared.beginLaunch(
            bundleID: app.bundleIdentifier,
            url: appURL,
            initialPID: app.processIdentifier
        )
    }

    @MainActor
    @objc private func handleAccessibilityDisplayOptionsChanged() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            DockLaunchBounceCoordinator.shared.stopAll()
            // Always resync panels even if coordinator was already empty so in-flight 140 ms
            // settle or tap animations are cancelled immediately when Reduce Motion turns on.
            syncLaunchBounceAnimations()
        } else {
            syncLaunchBounceAnimations()
        }
    }

    @MainActor
    @objc private func handleActiveSpaceDidChange() {
        axFullscreenGeneration &+= 1
        axFullscreenCache.removeAll()
        axFullscreenPendingKeys.removeAll()
        WindowPreviewController.shared.dismiss(animated: false)
        handleWorkspaceEvent(nil)
    }

    @MainActor
    private func scheduleImmediateQuitRefresh() {
        workspaceDebounceWorkItem?.cancel()
        workspaceDebounceWorkItem = nil
        guard !isImmediateQuitRefreshScheduled else { return }
        isImmediateQuitRefreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isImmediateQuitRefreshScheduled = false
                guard !self.isScreensAsleep else { return }
                DockBadgeReader.shared.refreshIfNeeded()
                self.refreshAll(forceLayout: false)
            }
        }
    }

    @MainActor
    func watchProcessExit(pid: pid_t, app: NSRunningApplication? = nil) {
        guard pid > 0 else { return }
        cancelExitWatch(for: pid)
        if app?.isTerminated == true || (Darwin.kill(pid, 0) != 0 && errno == ESRCH) {
            scheduleImmediateQuitRefresh()
            return
        }
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.cancelExitWatch(for: pid)
                self.scheduleImmediateQuitRefresh()
                // Brief follow-up only if NSWorkspace.runningApplications lags behind kernel NOTE_EXIT.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, !self.isScreensAsleep else { return }
                        let currentSig = DockModelReader.shared.liveRegularAppsSignature()
                        guard currentSig != self.lastRunningAppsSignature else { return }
                        self.scheduleImmediateQuitRefresh()
                    }
                }
            }
        }
        let timeout = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.cancelExitWatch(for: pid)
            }
        }
        exitWatchSourcesByPID[pid] = source
        exitWatchTimeoutsByPID[pid] = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 15.0, execute: timeout)
        source.resume()
    }

    private func cancelExitWatch(for pid: pid_t) {
        exitWatchTimeoutsByPID.removeValue(forKey: pid)?.cancel()
        if let src = exitWatchSourcesByPID.removeValue(forKey: pid) {
            src.cancel()
        }
    }

    @MainActor
    @objc private func handleWorkspaceEvent(_ note: Notification?) {
        var didTerminateNow = false
        if let note,
           let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           (note.name == NSWorkspace.didLaunchApplicationNotification
            || note.name == NSWorkspace.didActivateApplicationNotification
            || note.name == NSWorkspace.didTerminateApplicationNotification) {
            let isTerminated = (note.name == NSWorkspace.didTerminateApplicationNotification) || app.isTerminated
            let isFinished = (note.name == NSWorkspace.didLaunchApplicationNotification) || app.isFinishedLaunching
            let isActive = (note.name == NSWorkspace.didActivateApplicationNotification) || app.isActive
            if isTerminated {
                didTerminateNow = true
                cancelExitWatch(for: app.processIdentifier)
            }
            DockLaunchBounceCoordinator.shared.handleWorkspaceAppEvent(
                pid: app.processIdentifier,
                bundleID: app.bundleIdentifier,
                url: app.bundleURL,
                launchDate: app.launchDate,
                isFinishedLaunching: isFinished,
                isActive: isActive,
                isTerminated: isTerminated
            )
        }
        workspaceDebounceWorkItem?.cancel()
        if didTerminateNow {
            scheduleImmediateQuitRefresh()
            return
        }
        let work = DispatchWorkItem { [weak self] in
            DockBadgeReader.shared.refreshIfNeeded()
            self?.refreshAll(forceLayout: false)
        }
        workspaceDebounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04, execute: work)
    }

    @MainActor
    @objc private func handleScreensDidSleep() {
        isScreensAsleep = true
        DockLaunchBounceCoordinator.shared.stopAll()
        WindowPreviewController.shared.setSuspended(true)
        syncMouseMonitors(shouldListen: false)
    }

    @MainActor
    @objc private func handleScreensDidWake() {
        isScreensAsleep = false
        WindowPreviewController.shared.setSuspended(false)
        clockTick()
        DockBadgeReader.shared.refreshIfNeeded(force: true)
        refreshAll(forceLayout: true)
    }

    private func clockTick() {
        guard !isScreensAsleep, !menuBarsByScreenKey.isEmpty else { return }
        for bar in menuBarsByScreenKey.values where bar.isVisible {
            bar.updateClockOnly()
        }
    }

    @objc private func handleSystemAppearanceChange() {
        refreshAll(forceLayout: false)
    }

    private func triggerWindowSpaceReservationIfNeeded(screens: [NSScreen]) {
        let settings = DockSettings.shared
        guard settings.visibilityMode == .alwaysVisible,
              settings.reserveDockSpaceForWindows else {
            return
        }
        let avoidOverlap = settings.avoidNativeDockOverlap
        var specs: [DockWindowSpaceReserver.ScreenReservationSpec] = []
        for screen in screens where settings.isScreenEnabled(screen) {
            let screenEdge = settings.effectiveDockEdge(for: screen, among: screens)
            let suppressedByNative = avoidOverlap && DockLayoutMath.isNativeDockVisible(
                on: screenEdge,
                screenFrame: screen.frame,
                visibleFrame: screen.visibleFrame
            )
            if suppressedByNative { continue }
            let key = settings.runtimeScreenKey(for: screen)
            let thickness = panelsByScreenKey[key]?.currentDockThickness ?? max(44.0, settings.iconSize + 18.0)
            var usableVisible = screen.visibleFrame
            if let menuBar = menuBarsByScreenKey[key], menuBar.isVisible {
                let topLimit = min(usableVisible.maxY, menuBar.frame.minY)
                if topLimit > usableVisible.minY + 200 {
                    usableVisible.size.height = topLimit - usableVisible.minY
                }
            }
            specs.append(.init(frame: screen.frame, visibleFrame: usableVisible, thickness: thickness, edge: screenEdge))
        }
        guard !specs.isEmpty else { return }
        DockWindowSpaceReserver.shared.adjustFrontmostWindowIfNeeded(
            screens: screens,
            eligibleSpecs: specs,
            bottomMargin: settings.bottomMargin
        )
    }

    private func periodicTick() {
        guard !isScreensAsleep else { return }

        MainActor.assumeIsolated {
            if DockLaunchBounceCoordinator.shared.hasActiveBounces {
                let snapshots: [DockLaunchBounceMath.RunningAppSnapshot] = NSWorkspace.shared.runningApplications.map { app in
                    DockLaunchBounceMath.RunningAppSnapshot(
                        pid: app.processIdentifier,
                        bundleID: app.bundleIdentifier,
                        bundleURL: app.bundleURL,
                        launchDate: app.launchDate,
                        isFinishedLaunching: app.isFinishedLaunching,
                        isActive: app.isActive,
                        isTerminated: app.isTerminated
                    )
                }
                DockLaunchBounceCoordinator.shared.pruneFinishedUsingSnapshots(snapshots)
            }
        }

        let settings = DockSettings.shared
        if settings.hasPendingLegacyCleanup {
            if settings.reconcilePendingLegacyCleanupIfModernEnabled() == .removed {
                PreferencesWindowController.shared.refreshIfVisible()
            }
        }
        let screens = NSScreen.screens
        let hasAnyEnabledScreen = screens.contains { settings.isScreenEnabled($0) }

        let currentAXTrusted = LiveAppMenuIntrospector.isAccessibilityTrusted
        if currentAXTrusted != lastKnownAccessibilityTrusted {
            lastKnownAccessibilityTrusted = currentAXTrusted
            if currentAXTrusted {
                DockBadgeReader.shared.refreshIfNeeded(force: true)
            } else {
                DockBadgeReader.shared.clear()
            }
            PreferencesWindowController.shared.refreshIfVisible()
            refreshAll(forceLayout: false)
            return
        }

        let plistChanged = hasAnyEnabledScreen && DockModelReader.shared.checkPlistChangedAndReloadIfNeeded()
        let sig = computeNativeInsetsSignature()
        let runningSig = hasAnyEnabledScreen ? DockModelReader.shared.liveRegularAppsSignature() : ""
        if plistChanged || sig != lastNativeInsetsSignature || (hasAnyEnabledScreen && runningSig != lastRunningAppsSignature) {
            lastNativeInsetsSignature = sig
            lastRunningAppsSignature = runningSig
            DockBadgeReader.shared.refreshIfNeeded()
            refreshAll(forceLayout: plistChanged)
            return
        }

        // Skip expensive CGWindowListCopyWindowInfo polling when no display is enabled
        guard hasAnyEnabledScreen else { return }

        DockBadgeReader.shared.refreshIfNeeded()

        let mode = settings.visibilityMode
        if mode == .alwaysVisible && settings.reserveDockSpaceForWindows {
            triggerWindowSpaceReservationIfNeeded(screens: screens)
        }

        if mode == .smartAutoHide || !settings.showOverFullScreen {
            let windows = DockWindowOverlapDetector.currentStandardWindowsInAppKit(screens: screens)
            let windowRects = windows.map { $0.rectInAppKit }
            let currentFullscreen = settings.showOverFullScreen
                ? Set<String>()
                : computeFullscreenScreenKeys(screens: screens, windows: windows)
            let currentOverlapped = (mode == .smartAutoHide)
                ? computeCurrentSmartOverlappedKeys(screens: screens, windowRects: windowRects)
                : Set<String>()
            if currentFullscreen != fullscreenSuppressedScreenKeys || currentOverlapped != smartOverlappedScreenKeys {
                refreshAll(forceLayout: false)
                return
            }
        }

        // Self-heal passthrough state after cursor warps or external drag completions
        syncRevealedPanelsMousePassthrough(at: NSEvent.mouseLocation)

        if !cachedAutoHideScreens.isEmpty {
            evaluateAutoHideState(at: NSEvent.mouseLocation)
        }
    }

    private func computeFullscreenScreenKeys(
        screens: [NSScreen] = NSScreen.screens,
        windows: [DockWindowOverlapDetector.StandardWindowInfo]? = nil
    ) -> Set<String> {
        let settings = DockSettings.shared
        guard !settings.showOverFullScreen else { return [] }
        let allWindows = windows ?? DockWindowOverlapDetector.currentStandardWindowsInAppKit(screens: screens)
        guard !allWindows.isEmpty else { return [] }

        let primaryHeight = (screens.first(where: { $0.frame.origin == .zero }) ?? screens.first)?.frame.height ?? 1080.0
        let now = CFAbsoluteTimeGetCurrent()
        var fullscreenKeys = Set<String>()

        for screen in screens where settings.isScreenEnabled(screen) {
            let fillingWindows = allWindows.filter {
                DockLayoutMath.doesAnyWindowFillScreen(screenFrame: screen.frame, windowRectsInAppKit: [$0.rectInAppKit])
            }
            guard !fillingWindows.isEmpty else { continue }

            let key = settings.runtimeScreenKey(for: screen)
            let hasNativeTopMenuBar = SecondaryMenuBarLayoutMath.isNativeTopMenuBarVisible(
                screenFrame: screen.frame,
                visibleFrame: screen.visibleFrame
            )
            // When macOS shows a native top menu bar on this screen, a normal maximized window stops 20+ pt
            // below screenFrame.maxY, so filling 100% of screenFrame unambiguously indicates a fullscreen app.
            if hasNativeTopMenuBar {
                fullscreenKeys.insert(key)
                continue
            }

            // On secondary displays without a native top menu bar (visibleFrame == screenFrame, e.g. when
            // "Displays have separate Spaces" is off), a normal maximized/Filled window also covers 100% of
            // screenFrame. Verify AXFullScreen / borderless subrole asynchronously so normal maximized windows
            // (e.g. Chrome Fill) do NOT falsely hide the Dock or secondary menu bar.
            guard LiveAppMenuIntrospector.isAccessibilityTrusted else {
                // Without Accessibility (e.g. sandboxed MAS build), keep the Dock visible on topInset==0 secondary
                // displays unless the window actually runs in a separate fullscreen space.
                continue
            }

            let pid = fillingWindows[0].pid
            let cacheKey = "\(key)|\(pid)"
            if let cached = axFullscreenCache[cacheKey], (now - cached.checkedAt) < 1.2 {
                if cached.isFullscreen {
                    fullscreenKeys.insert(key)
                }
                continue
            }

            // Preserve last known state while async check refreshes; default to false for first sighting so
            // normal maximizing never flickers the Dock off.
            if axFullscreenCache[cacheKey]?.isFullscreen == true {
                fullscreenKeys.insert(key)
            }
            scheduleAsyncFullscreenCheck(cacheKey: cacheKey, pid: pid, screenFrame: screen.frame, primaryHeight: primaryHeight)
        }
        return fullscreenKeys
    }

    private func scheduleAsyncFullscreenCheck(cacheKey: String, pid: pid_t, screenFrame: NSRect, primaryHeight: CGFloat) {
        guard pid > 0, !axFullscreenPendingKeys.contains(cacheKey) else { return }
        axFullscreenPendingKeys.insert(cacheKey)
        let capturedGeneration = axFullscreenGeneration

        LiveAppMenuIntrospector.axQueue.async { [weak self] in
            let appElem = AXUIElementCreateApplication(pid)
            LiveAppMenuIntrospector.applyTimeout(appElem, seconds: 0.25)

            func inspectWindow(_ winElem: AXUIElement) -> (matchesScreen: Bool, isFullscreen: Bool) {
                LiveAppMenuIntrospector.applyTimeout(winElem, seconds: 0.2)
                var minRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(winElem, kAXMinimizedAttribute as CFString, &minRef) == .success,
                   ((minRef as? NSNumber)?.boolValue == true) {
                    return (false, false)
                }
                var posRef: CFTypeRef?
                var sizeRef: CFTypeRef?
                guard AXUIElementCopyAttributeValue(winElem, kAXPositionAttribute as CFString, &posRef) == .success,
                      AXUIElementCopyAttributeValue(winElem, kAXSizeAttribute as CFString, &sizeRef) == .success,
                      let posVal = posRef, CFGetTypeID(posVal) == AXValueGetTypeID(),
                      let sizeVal = sizeRef, CFGetTypeID(sizeVal) == AXValueGetTypeID() else {
                    return (false, false)
                }
                var cgPos = CGPoint.zero
                var cgSize = CGSize.zero
                guard AXValueGetValue(unsafeBitCast(posVal, to: AXValue.self), .cgPoint, &cgPos),
                      AXValueGetValue(unsafeBitCast(sizeVal, to: AXValue.self), .cgSize, &cgSize) else {
                    return (false, false)
                }
                let akRect = DockLayoutMath.quartzRectToAppKit(CGRect(origin: cgPos, size: cgSize), primaryScreenHeight: primaryHeight)
                guard DockLayoutMath.doesAnyWindowFillScreen(screenFrame: screenFrame, windowRectsInAppKit: [akRect]) else {
                    return (false, false)
                }
                var fsRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(winElem, "AXFullScreen" as CFString, &fsRef) == .success,
                   ((fsRef as? NSNumber)?.boolValue == true) {
                    return (true, true)
                }
                var subroleRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(winElem, kAXSubroleAttribute as CFString, &subroleRef) == .success,
                   let subrole = subroleRef as? String,
                   subrole != (kAXStandardWindowSubrole as String) {
                    return (true, true)
                }
                return (true, false)
            }

            var isActuallyFullscreen = false
            var resolvedFromActiveWindow = false

            // Prioritize focused/main window on the active Space before scanning all kAXWindowsAttribute
            for attr in [kAXFocusedWindowAttribute as CFString, kAXMainWindowAttribute as CFString] {
                var wRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(appElem, attr, &wRef) == .success,
                   let winElem = LiveAppMenuIntrospector.asAXElement(wRef) {
                    let result = inspectWindow(winElem)
                    if result.matchesScreen {
                        isActuallyFullscreen = result.isFullscreen
                        resolvedFromActiveWindow = true
                        break
                    }
                }
            }

            if !resolvedFromActiveWindow {
                var sawMatchingFullscreen = false
                var sawMatchingStandard = false
                var windowsRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(appElem, kAXWindowsAttribute as CFString, &windowsRef) == .success,
                   let axWindows = windowsRef as? [AXUIElement] {
                    for winElem in axWindows.prefix(12) {
                        let result = inspectWindow(winElem)
                        guard result.matchesScreen else { continue }
                        if result.isFullscreen {
                            sawMatchingFullscreen = true
                        } else {
                            sawMatchingStandard = true
                        }
                    }
                }
                // Treat ambiguous cross-Space matches (both a standard maximized window and a fullscreen window
                // on another Space matching screenFrame) as non-fullscreen so we never falsely hide the Dock.
                isActuallyFullscreen = sawMatchingFullscreen && !sawMatchingStandard
            }

            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.axFullscreenPendingKeys.remove(cacheKey)
                guard self.axFullscreenGeneration == capturedGeneration else { return }
                let prev = self.axFullscreenCache[cacheKey]?.isFullscreen
                self.axFullscreenCache[cacheKey] = (isFullscreen: isActuallyFullscreen, checkedAt: CFAbsoluteTimeGetCurrent())
                if prev != isActuallyFullscreen {
                    self.refreshAll(forceLayout: false)
                }
            }
        }
    }

    private func computeCurrentSmartOverlappedKeys(
        screens: [NSScreen] = NSScreen.screens,
        windowRects: [NSRect]? = nil
    ) -> Set<String> {
        let settings = DockSettings.shared
        let rects = windowRects ?? DockWindowOverlapDetector.currentStandardWindowRectsInAppKit(screens: screens)
        guard !rects.isEmpty else { return [] }
        var overlapped = Set<String>()
        for screen in screens where settings.isScreenEnabled(screen) {
            let key = settings.runtimeScreenKey(for: screen)
            guard let panel = panelsByScreenKey[key] else { continue }
            if DockLayoutMath.doesAnyWindowOverlapDock(dockZone: panel.dodgeZone(on: screen), windowRectsInAppKit: rects) {
                overlapped.insert(key)
            }
        }
        return overlapped
    }

    private func computeNativeInsetsSignature() -> String {
        let screens = NSScreen.screens
        let settings = DockSettings.shared
        let edgeRaw = settings.effectiveDockEdge().rawValue
        let screensSig = screens.map { s in
            let insetBottom = Int(round(s.visibleFrame.minY - s.frame.minY))
            let insetLeft = Int(round(s.visibleFrame.minX - s.frame.minX))
            let insetRight = Int(round(s.frame.maxX - s.visibleFrame.maxX))
            let sEdge = settings.effectiveDockEdge(for: s, among: screens).rawValue
            return "\(settings.runtimeScreenKey(for: s)):\(sEdge):\(insetBottom),\(insetLeft),\(insetRight)"
        }.joined(separator: "|")
        return "\(edgeRaw)#\(screensSig)"
    }

    func statusCounts() -> (enabled: Int, visibleNow: Int, total: Int) {
        let screens = NSScreen.screens
        let enabled = screens.filter { DockSettings.shared.isScreenEnabled($0) }.count
        let visibleNow = panelsByScreenKey.values.filter { $0.isRevealed }.count
        return (enabled, visibleNow, screens.count)
    }

    private func cancelPendingTransitions(for key: String) {
        revealWorkItems[key]?.cancel()
        revealWorkItems.removeValue(forKey: key)
        hideWorkItems[key]?.cancel()
        hideWorkItems.removeValue(forKey: key)
    }

    private func cancelAllPendingTransitions() {
        trailingMouseEval?.cancel()
        trailingMouseEval = nil
        revealWorkItems.values.forEach { $0.cancel() }
        revealWorkItems.removeAll()
        hideWorkItems.values.forEach { $0.cancel() }
        hideWorkItems.removeAll()
    }

    // MARK: - Main Layout & Visibility Refresh

    func refreshAll(forceLayout: Bool) {
        let screens = NSScreen.screens
        let allFrames = screens.map { $0.frame }
        let settings = DockSettings.shared
        let mode = settings.visibilityMode
        let avoidOverlap = settings.avoidNativeDockOverlap

        struct ScreenPlan {
            let screen: NSScreen
            let key: String
            let eligible: Bool
            let menuBarEligible: Bool
            let hasBelow: Bool
        }

        let needWindowScan = (mode == .smartAutoHide) || !settings.showOverFullScreen
        let hasAnyEnabledScreen = screens.contains { settings.isScreenEnabled($0) }
        let standardWindows = (needWindowScan && hasAnyEnabledScreen)
            ? DockWindowOverlapDetector.currentStandardWindowsInAppKit(screens: screens)
            : []
        let windowRects = standardWindows.map { $0.rectInAppKit }
        fullscreenSuppressedScreenKeys = settings.showOverFullScreen
            ? []
            : computeFullscreenScreenKeys(screens: screens, windows: standardWindows)

        let plans: [ScreenPlan] = screens.map { screen in
            let key = settings.runtimeScreenKey(for: screen)
            let enabled = settings.isScreenEnabled(screen)
            let screenEdge = settings.effectiveDockEdge(for: screen, among: screens)
            let suppressedByNativeDock = avoidOverlap && DockLayoutMath.isNativeDockVisible(
                on: screenEdge,
                screenFrame: screen.frame,
                visibleFrame: screen.visibleFrame
            )
            let suppressedByFullscreen = !settings.showOverFullScreen && fullscreenSuppressedScreenKeys.contains(key)
            let hasBelow = DockLayoutMath.hasAdjacentMonitor(on: screenEdge, targetFrame: screen.frame, among: allFrames)
            // Secondary top menu bar eligibility is decoupled from the Dock edge and automatically yields
            // whenever macOS is already displaying a native top menu bar on that screen.
            let nativeTopBarVisible = SecondaryMenuBarLayoutMath.isNativeTopMenuBarVisible(
                screenFrame: screen.frame,
                visibleFrame: screen.visibleFrame
            )
            let menuBarEligible = settings.showSecondaryMenuBar && enabled && !suppressedByFullscreen && !nativeTopBarVisible
            return ScreenPlan(
                screen: screen,
                key: key,
                eligible: enabled && !suppressedByNativeDock && !suppressedByFullscreen,
                menuBarEligible: menuBarEligible,
                hasBelow: hasBelow
            )
        }

        let activeKeys = Set(plans.map { $0.key })
        let eligiblePlans = plans.filter { $0.eligible }

        // Only enumerate Dock items & running apps when at least one display will actually render a bar
        let items: [DockItem] = eligiblePlans.isEmpty
            ? []
            : DockModelReader.shared.buildItems(
                includeUnpinnedRunning: settings.showRunningUnpinned,
                badgeSnapshot: DockBadgeReader.shared.currentSnapshot
            )
        let mousePos = NSEvent.mouseLocation

        for plan in plans {
            let screen = plan.screen
            let key = plan.key

            if plan.menuBarEligible {
                let menuBar: SecondaryMenuBarPanel
                if let existingBar = menuBarsByScreenKey[key] {
                    menuBar = existingBar
                } else {
                    menuBar = SecondaryMenuBarPanel(screen: screen)
                    menuBarsByScreenKey[key] = menuBar
                }
                menuBar.updateContentAndGeometry(on: screen)
                if !menuBar.isVisible {
                    menuBar.orderFrontRegardless()
                }
            } else if let existingBar = menuBarsByScreenKey.removeValue(forKey: key) {
                existingBar.orderOut(nil)
                existingBar.close()
            }

            if !plan.eligible {
                cancelPendingTransitions(for: key)
                panelsByScreenKey[key]?.conceal(animated: false)
                hintsByScreenKey[key]?.orderOut(nil)
                continue
            }

            let panel: DockBarPanel
            if let existing = panelsByScreenKey[key] {
                panel = existing
            } else {
                panel = DockBarPanel(screen: screen)
                panelsByScreenKey[key] = panel
            }
            panel.updateContentAndGeometry(items: items, on: screen, forceLayout: forceLayout)
        }

        if mode == .smartAutoHide && !eligiblePlans.isEmpty {
            smartOverlappedScreenKeys = computeCurrentSmartOverlappedKeys(screens: screens, windowRects: windowRects)
        } else {
            smartOverlappedScreenKeys.removeAll()
        }

        cachedAutoHideScreens = eligiblePlans
            .filter { plan in
                mode == .autoHide || (mode == .smartAutoHide && smartOverlappedScreenKeys.contains(plan.key))
            }
            .map { ScreenAutoHideContext(screen: $0.screen, runtimeKey: $0.key, hasBelow: $0.hasBelow) }

        refreshMouseMonitorState()

        for plan in eligiblePlans {
            let screen = plan.screen
            let key = plan.key
            guard let panel = panelsByScreenKey[key] else { continue }

            if !isScreenAutoHiding(key: key) {
                cancelPendingTransitions(for: key)
                hintsByScreenKey[key]?.orderOut(nil)
                if !panel.isRevealed {
                    panel.reveal(animated: true, on: screen)
                }
            } else {
                updateHintVisibility(for: screen, key: key, dockRevealed: panel.isRevealed)
                let inKeepAlive = panel.isPointerInsideKeepAlive(at: mousePos, on: screen)
                let inTrigger = panel.triggerZone(on: screen, hasScreenBelow: plan.hasBelow).contains(mousePos)

                if panel.isRevealed {
                    if !inKeepAlive {
                        scheduleHideIfNeeded(for: key, screen: screen, panel: panel)
                    }
                } else if inTrigger {
                    scheduleRevealIfNeeded(for: key, screen: screen, panel: panel, hasBelow: plan.hasBelow)
                }
            }
        }

        // Limpiar monitores desconectados (siempre pasar por tearDown() para liberar event monitors y timer 120 Hz)
        for (key, panel) in panelsByScreenKey where !activeKeys.contains(key) {
            cancelPendingTransitions(for: key)
            panel.tearDown()
            panel.orderOut(nil)
            panel.close()
            panelsByScreenKey.removeValue(forKey: key)
        }
        for (key, hint) in hintsByScreenKey where !activeKeys.contains(key) {
            hint.orderOut(nil)
            hint.close()
            hintsByScreenKey.removeValue(forKey: key)
        }
        for (key, menuBar) in menuBarsByScreenKey where !activeKeys.contains(key) {
            menuBar.orderOut(nil)
            menuBar.close()
            menuBarsByScreenKey.removeValue(forKey: key)
        }

        syncRevealedPanelsMousePassthrough(at: NSEvent.mouseLocation)
        triggerWindowSpaceReservationIfNeeded(screens: screens)
        PreferencesWindowController.shared.refreshIfVisible()
        lastNativeInsetsSignature = computeNativeInsetsSignature()
        lastRunningAppsSignature = hasAnyEnabledScreen ? DockModelReader.shared.liveRegularAppsSignature() : ""
        lastKnownAccessibilityTrusted = LiveAppMenuIntrospector.isAccessibilityTrusted
    }

    // MARK: - Real-Time Auto-Hide State Machine

    func evaluateAutoHideNow() {
        guard !cachedAutoHideScreens.isEmpty else { return }
        evaluateAutoHideState(at: NSEvent.mouseLocation)
    }

    private func evaluateAutoHideState(at mousePos: NSPoint) {
        guard !cachedAutoHideScreens.isEmpty else { return }

        for ctx in cachedAutoHideScreens {
            let key = ctx.runtimeKey
            let screen = ctx.screen
            guard let panel = panelsByScreenKey[key] else { continue }

            if panel.isRevealed {
                revealWorkItems[key]?.cancel()
                revealWorkItems.removeValue(forKey: key)

                let insideKeepAlive = panel.isPointerInsideKeepAlive(at: mousePos, on: screen)
                if insideKeepAlive {
                    if let pendingHide = hideWorkItems[key] {
                        pendingHide.cancel()
                        hideWorkItems.removeValue(forKey: key)
                    }
                } else {
                    scheduleHideIfNeeded(for: key, screen: screen, panel: panel)
                }
            } else {
                hideWorkItems[key]?.cancel()
                hideWorkItems.removeValue(forKey: key)

                let insideTrigger = panel.triggerZone(on: screen, hasScreenBelow: ctx.hasBelow).contains(mousePos)
                if insideTrigger {
                    scheduleRevealIfNeeded(for: key, screen: screen, panel: panel, hasBelow: ctx.hasBelow)
                } else if let pendingReveal = revealWorkItems[key] {
                    pendingReveal.cancel()
                    revealWorkItems.removeValue(forKey: key)
                }
            }
        }
    }

    private func scheduleRevealIfNeeded(for key: String, screen: NSScreen, panel: DockBarPanel, hasBelow: Bool) {
        guard revealWorkItems[key] == nil else { return }

        let resp = DockSettings.shared.responsiveness
        let dwell = hasBelow ? resp.stackedEdgeDwell : resp.bottomEdgeDwell

        let work = DispatchWorkItem { [weak self, weak panel] in
            guard let self = self, let panel = panel else { return }
            self.revealWorkItems.removeValue(forKey: key)

            guard self.isScreenAutoHiding(key: key),
                  DockSettings.shared.isScreenEnabled(screen) else { return }

            let currentMouse = NSEvent.mouseLocation
            let stillInTrigger = panel.triggerZone(on: screen, hasScreenBelow: hasBelow).contains(currentMouse)
            guard stillInTrigger else { return }

            self.updateHintVisibility(for: screen, key: key, dockRevealed: true)
            panel.reveal(animated: true, on: screen)
        }

        revealWorkItems[key] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + dwell, execute: work)
    }

    private func scheduleHideIfNeeded(for key: String, screen: NSScreen, panel: DockBarPanel) {
        guard hideWorkItems[key] == nil else { return }

        let delay = DockSettings.shared.responsiveness.hideDelay

        let work = DispatchWorkItem { [weak self, weak panel] in
            guard let self = self, let panel = panel else { return }
            self.hideWorkItems.removeValue(forKey: key)

            guard self.isScreenAutoHiding(key: key) else { return }

            let currentMouse = NSEvent.mouseLocation
            if panel.isPointerInsideKeepAlive(at: currentMouse, on: screen) {
                return
            }

            panel.conceal(animated: true) { [weak self] in
                self?.updateHintVisibility(for: screen, key: key, dockRevealed: false)
            }
        }

        hideWorkItems[key] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func updateHintVisibility(for screen: NSScreen, key: String, dockRevealed: Bool) {
        let shouldShowHint = isScreenAutoHiding(key: key)
            && DockSettings.shared.showHiddenHintPill
            && !dockRevealed
            && DockSettings.shared.isScreenEnabled(screen)

        if shouldShowHint {
            let hint: EdgeHintPanel
            if let existing = hintsByScreenKey[key] {
                hint = existing
            } else {
                hint = EdgeHintPanel(screen: screen)
                hintsByScreenKey[key] = hint
            }
            hint.updatePosition(on: screen, edge: DockSettings.shared.effectiveDockEdge(for: screen))
            if !hint.isVisible {
                hint.alphaValue = 0.0
                hint.orderFrontRegardless()
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.20
                    hint.animator().alphaValue = 1.0
                }
            }
        } else {
            hintsByScreenKey[key]?.orderOut(nil)
        }
    }
}
