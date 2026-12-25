import Cocoa
import QuartzCore

// MARK: - Pure Launch Bounce Physics, Matching, Headroom & Drag-Freeze Math (Direct + Mac App Store)

enum DockLaunchBounceMath {
    static let defaultMaxBounceDuration: TimeInterval = 5.0
    static let cycleDuration: CFTimeInterval = 0.84
    static let maxRepeatCount: Float = 6.0
    static let settleDuration: CFTimeInterval = 0.14
    static let headroomCollapseGrace: TimeInterval = 0.03
    static let dragExitDebounceDuration: TimeInterval = 0.08
    static let passthroughSyncInterval: TimeInterval = 1.0 / 30.0

    struct LaunchIdentity: Equatable {
        let normalizedPath: String
        let bundleID: String?
        let appFileName: String

        init(bundleID: String?, url: URL) {
            self.normalizedPath = AppInstanceMatcher.normalizedPath(url)
            let trimmed = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines)
            self.bundleID = (trimmed?.isEmpty == false) ? trimmed : nil
            self.appFileName = url.lastPathComponent
        }

        init(normalizedPath: String, bundleID: String?, appFileName: String) {
            self.normalizedPath = normalizedPath
            let trimmed = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines)
            self.bundleID = (trimmed?.isEmpty == false) ? trimmed : nil
            self.appFileName = appFileName
        }
    }

    struct RunningAppSnapshot: Equatable {
        let pid: pid_t
        let bundleID: String?
        let bundleURL: URL?
        let launchDate: Date?
        let isFinishedLaunching: Bool
        let isActive: Bool
        let isTerminated: Bool

        init(
            pid: pid_t,
            bundleID: String?,
            bundleURL: URL?,
            launchDate: Date? = nil,
            isFinishedLaunching: Bool,
            isActive: Bool,
            isTerminated: Bool
        ) {
            self.pid = pid
            self.bundleID = bundleID
            self.bundleURL = bundleURL
            self.launchDate = launchDate
            self.isFinishedLaunching = isFinishedLaunching
            self.isActive = isActive
            self.isTerminated = isTerminated
        }
    }

    struct BounceSpec: Equatable {
        let keyPath: String
        let amplitude: CGFloat
        let signedPeak: CGFloat
        let values: [CGFloat]
        let keyTimes: [Double]
        let cycleDuration: CFTimeInterval
        let repeatCount: Float
    }

    /// Pure headroom/settle state helper so panel headroom is never collapsed prematurely
    /// by a debounced `refreshAll()` while a mid-air landing settle animation is still running.
    struct HeadroomResolution: Equatable {
        let shouldExpand: Bool
        let amplitude: CGFloat
        let collapseAfterSeconds: TimeInterval?
    }

    static func resolveHeadroom(
        activeBounceMaxAmplitude: CGFloat,
        remainingSettleDuration: TimeInterval,
        remainingSettleAmplitude: CGFloat,
        reduceMotion: Bool
    ) -> HeadroomResolution {
        if reduceMotion {
            return HeadroomResolution(shouldExpand: false, amplitude: 0, collapseAfterSeconds: nil)
        }
        if activeBounceMaxAmplitude > 0 {
            let amp = max(activeBounceMaxAmplitude, remainingSettleAmplitude)
            return HeadroomResolution(shouldExpand: true, amplitude: amp, collapseAfterSeconds: nil)
        }
        if remainingSettleDuration > 0, remainingSettleAmplitude > 0 {
            return HeadroomResolution(
                shouldExpand: true,
                amplitude: remainingSettleAmplitude,
                collapseAfterSeconds: remainingSettleDuration
            )
        }
        return HeadroomResolution(shouldExpand: false, amplitude: 0, collapseAfterSeconds: nil)
    }

    static func canMutatePanelGeometry(
        isDragDestinationActive: Bool,
        isFolderStackDraggingFile: Bool
    ) -> Bool {
        !isDragDestinationActive && !isFolderStackDraggingFile
    }

    /// Keeps the CoreDrag geometry freeze alive while a mouse button is physically held down near the Dock
    /// (e.g., dragging slowly across a separator or spacer between tiles), and releases it immediately once
    /// the drag button is released or the pointer leaves the Dock neighborhood.
    static func shouldKeepDragFreezeAlive(
        pressedMouseButtons: UInt,
        pointerInScreen: NSPoint,
        panelFrame: NSRect
    ) -> Bool {
        guard pressedMouseButtons != 0 else { return false }
        return panelFrame.insetBy(dx: -24.0, dy: -24.0).contains(pointerInScreen)
    }

    /// Unified Auto-Hide keep-alive check consulting both the static keep-alive zone AND live
    /// presented icon rects (bouncing / magnified) so Auto-Hide never conceals a Dock while the
    /// pointer rests on a visually presented icon protruding beyond the static strip (Codex P2-R3-04).
    static func isPointerInsideAutoHideKeepAlive(
        pointerInScreen: NSPoint,
        staticKeepAliveZone: NSRect,
        presentedInteractiveIconRectsInScreen: [NSRect],
        hasActivePopup: Bool
    ) -> Bool {
        if hasActivePopup || staticKeepAliveZone.contains(pointerInScreen) {
            return true
        }
        return presentedInteractiveIconRectsInScreen.contains { $0.contains(pointerInScreen) }
    }

    /// Pure passthrough state transition used both on pointer moves and during stationary-pointer
    /// 30 Hz bounce/settle ticks so clicks at the mid-air icon apex hit the Dock while transparent
    /// headroom returns to click-through the moment the icon descends (Issue #9).
    static func shouldPanelIgnoreMouseEvents(
        isRevealed: Bool,
        isModalContextMenuOpen: Bool,
        isDragActive: Bool,
        isWindowExpanded: Bool,
        pointerInPanelFrame: Bool,
        isInsideInteractiveDock: Bool
    ) -> Bool {
        guard isRevealed else { return true }
        if isModalContextMenuOpen || isDragActive { return false }
        if !isWindowExpanded { return false }
        guard pointerInPanelFrame else { return true }
        return !isInsideInteractiveDock
    }

    static func isSystemOrTranslocatedPath(_ normalizedPath: String) -> Bool {
        normalizedPath.hasPrefix("/System/") || normalizedPath.contains("/AppTranslocation/")
    }

    /// Matches a launch identity against another precomputed identity (avoids redundant symlink resolution).
    static func matches(identity: LaunchIdentity, other: LaunchIdentity) -> Bool {
        if other.normalizedPath == identity.normalizedPath {
            return true
        }
        if let expectedBID = identity.bundleID,
           let otherBID = other.bundleID,
           expectedBID == otherBID,
           !identity.appFileName.isEmpty,
           other.appFileName == identity.appFileName,
           (isSystemOrTranslocatedPath(other.normalizedPath) || isSystemOrTranslocatedPath(identity.normalizedPath)) {
            return true
        }
        return false
    }

    static func matches(identity: LaunchIdentity, bundleID: String?, url: URL?) -> Bool {
        if let url {
            let other = LaunchIdentity(bundleID: bundleID, url: url)
            return matches(identity: identity, other: other)
        }
        guard let expectedBID = identity.bundleID,
              let otherBID = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !otherBID.isEmpty else {
            return false
        }
        return expectedBID == otherBID
    }

    static func matches(identity: LaunchIdentity, kind: DockItemKind) -> Bool {
        guard case .application(let bid, let url) = kind else { return false }
        return matches(identity: identity, bundleID: bid, url: url)
    }

    static func shouldStartLaunchBounce(
        kind: DockItemKind,
        isAlreadyRunning: Bool,
        modifiers: NSEvent.ModifierFlags,
        isEnabled: Bool,
        reduceMotion: Bool
    ) -> Bool {
        guard isEnabled, !reduceMotion, !isAlreadyRunning else { return false }
        guard case .application = kind else { return false }
        if modifiers.contains(.command) || modifiers.contains(.control) {
            return false
        }
        return true
    }

    static func shouldRunTapClickBounce(
        willStartLaunchBounce: Bool,
        isNonRunningAppLaunch: Bool,
        isAnimateOpeningEnabled: Bool,
        reduceMotion: Bool
    ) -> Bool {
        if reduceMotion || willStartLaunchBounce {
            return false
        }
        if isNonRunningAppLaunch && !isAnimateOpeningEnabled {
            return false
        }
        return true
    }

    static func bounceAmplitude(iconSize: CGFloat, isEnabled: Bool, reduceMotion: Bool) -> CGFloat {
        guard isEnabled, !reduceMotion, iconSize > 0 else { return 0 }
        return round(min(max(iconSize * 0.44, 14.0), 24.0))
    }

    static func bounceSpec(
        edge: DockScreenEdge,
        iconSize: CGFloat,
        isEnabled: Bool,
        reduceMotion: Bool
    ) -> BounceSpec? {
        let amp = bounceAmplitude(iconSize: iconSize, isEnabled: isEnabled, reduceMotion: reduceMotion)
        guard amp > 0 else { return nil }
        let keyPath = edge.isVertical ? "transform.translation.x" : "transform.translation.y"
        let signedPeak: CGFloat = (edge == .right) ? -amp : amp
        let rebound = signedPeak * 0.14
        return BounceSpec(
            keyPath: keyPath,
            amplitude: amp,
            signedPeak: signedPeak,
            values: [0.0, signedPeak, 0.0, rebound, 0.0, 0.0],
            keyTimes: [0.0, 0.34, 0.68, 0.80, 0.90, 1.0],
            cycleDuration: cycleDuration,
            repeatCount: maxRepeatCount
        )
    }

    /// Computes phase timeOffset so secondary monitors revealed mid-launch (or rebuilt mid-launch)
    /// animate in exact millisecond phase lock with monitors that started at `startedAtMonotonic`.
    static func phaseTimeOffset(
        startedAtMonotonic: TimeInterval,
        now: TimeInterval,
        cycleDuration: CFTimeInterval = cycleDuration
    ) -> CFTimeInterval {
        guard now > startedAtMonotonic, cycleDuration > 0 else { return 0 }
        let elapsed = now - startedAtMonotonic
        return elapsed.truncatingRemainder(dividingBy: cycleDuration)
    }

    /// Translates `baseRect` by the active CoreAnimation presentation layer offset clamped to `maxAmplitude`,
    /// ensuring clicks on the mid-air icon hit the tile while transparent headroom stays click-through.
    static func presentationTranslatedRect(
        baseRect: NSRect,
        translationX: CGFloat,
        translationY: CGFloat,
        maxAmplitude: CGFloat
    ) -> NSRect {
        let limit = max(0, maxAmplitude)
        let dx = translationX.isFinite ? min(max(translationX, -limit), limit) : 0
        let dy = translationY.isFinite ? min(max(translationY, -limit), limit) : 0
        return baseRect.offsetBy(dx: dx, dy: dy)
    }

    /// Ensures the Dock panel expands transparent headroom above/inward from the glass capsule while an app
    /// icon bounces (or settles) so neither the icon apex nor its notification badge is ever clipped by
    /// `masksToBounds`, while keeping the idle panel tightly sized (`idleTopHeadroom`) when inactive.
    static func effectiveTopHeadroom(
        idleTopHeadroom: CGFloat,
        waveTopHeadroom: CGFloat,
        isWaveExpanded: Bool,
        isLaunchBounceActive: Bool,
        bounceAmplitude: CGFloat
    ) -> CGFloat {
        let safeAmp = max(0, ceil(bounceAmplitude))
        if isWaveExpanded && isLaunchBounceActive && safeAmp > 0 {
            return waveTopHeadroom + safeAmp
        }
        if isWaveExpanded {
            return waveTopHeadroom
        }
        if isLaunchBounceActive && safeAmp > 0 {
            return max(idleTopHeadroom, safeAmp + 6.0)
        }
        return idleTopHeadroom
    }

    static func shouldContinueBounceAfterOpenCompletion(
        errorPresent: Bool,
        isFinishedLaunching: Bool?,
        isActive: Bool?,
        isTerminated: Bool?
    ) -> Bool {
        if errorPresent { return false }
        if isTerminated == true { return false }
        if isFinishedLaunching == true || isActive == true { return false }
        return isFinishedLaunching == false
    }

    static func shouldStopBounceOnWorkspaceEvent(
        isFinishedLaunching: Bool,
        isActive: Bool,
        isTerminated: Bool
    ) -> Bool {
        isFinishedLaunching || isActive || isTerminated
    }

    /// Creates a gravity-eased CoreAnimation keyframe hop using per-segment Bezier timing functions
    /// and linear calculation mode (so values never overshoot below the Dock floor `0.0`).
    static func makeKeyframeAnimation(
        spec: BounceSpec,
        startedAtMonotonic: TimeInterval? = nil,
        now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> CAKeyframeAnimation {
        let anim = CAKeyframeAnimation(keyPath: spec.keyPath)
        anim.values = spec.values.map { NSNumber(value: Double($0)) }
        anim.keyTimes = spec.keyTimes.map { NSNumber(value: $0) }
        anim.calculationMode = .linear
        anim.timingFunctions = [
            CAMediaTimingFunction(controlPoints: 0.18, 0.89, 0.32, 1.0),
            CAMediaTimingFunction(controlPoints: 0.68, 0.0, 0.82, 0.11),
            CAMediaTimingFunction(controlPoints: 0.25, 0.85, 0.40, 1.0),
            CAMediaTimingFunction(controlPoints: 0.60, 0.0, 0.75, 0.15),
            CAMediaTimingFunction(name: .linear)
        ]
        anim.duration = spec.cycleDuration
        anim.repeatCount = spec.repeatCount
        if let startedAtMonotonic {
            anim.timeOffset = phaseTimeOffset(
                startedAtMonotonic: startedAtMonotonic,
                now: now,
                cycleDuration: spec.cycleDuration
            )
        }
        anim.isRemovedOnCompletion = true
        anim.fillMode = .removed
        return anim
    }

    static func makeSettleAnimation(keyPath: String, fromOffset: CGFloat) -> CABasicAnimation {
        let settle = CABasicAnimation(keyPath: keyPath)
        settle.fromValue = fromOffset
        settle.toValue = 0.0
        settle.duration = settleDuration
        settle.timingFunction = CAMediaTimingFunction(controlPoints: 0.55, 0.0, 0.85, 0.25)
        settle.isRemovedOnCompletion = true
        settle.fillMode = .removed
        return settle
    }
}

// MARK: - Centralized Launch Bounce State Coordinator (MainActor, Per-Instance PID-Safe, Multi-Monitor Synchronized)

@MainActor
final class DockLaunchBounceCoordinator {
    struct ActiveBounce: Equatable {
        let token: UInt64
        let identity: DockLaunchBounceMath.LaunchIdentity
        var launchedPID: pid_t?
        let startedAtMonotonic: TimeInterval
        let startedAtWallClock: Date
        let deadlineMonotonic: TimeInterval
    }

    static let shared = DockLaunchBounceCoordinator()

    private let maxDuration: TimeInterval
    private let scheduleTimeout: Bool
    private var activeByToken: [UInt64: ActiveBounce] = [:]
    private var timeoutItems: [UInt64: DispatchWorkItem] = [:]
    private var resolvedPIDsUntilMonotonic: [pid_t: TimeInterval] = [:]
    private var nextToken: UInt64 = 0

    var onChange: (() -> Void)?

    var hasActiveBounces: Bool { !activeByToken.isEmpty }
    var activeCount: Int { activeByToken.count }

    init(
        maxDuration: TimeInterval = DockLaunchBounceMath.defaultMaxBounceDuration,
        scheduleTimeout: Bool = true
    ) {
        self.maxDuration = max(0.25, maxDuration)
        self.scheduleTimeout = scheduleTimeout
    }

    private func pruneResolvedPIDTombstones(now: TimeInterval) {
        guard !resolvedPIDsUntilMonotonic.isEmpty else { return }
        resolvedPIDsUntilMonotonic = resolvedPIDsUntilMonotonic.filter { $0.value > now }
    }

    private func recordResolvedPID(_ pid: pid_t?, now: TimeInterval) {
        guard let pid, pid > 0 else { return }
        pruneResolvedPIDTombstones(now: now)
        resolvedPIDsUntilMonotonic[pid] = now + maxDuration + 2.0
    }

    private func isPIDRecentlyResolved(_ pid: pid_t?, now: TimeInterval) -> Bool {
        guard let pid, pid > 0 else { return false }
        guard let expiry = resolvedPIDsUntilMonotonic[pid] else { return false }
        if now >= expiry {
            resolvedPIDsUntilMonotonic.removeValue(forKey: pid)
            return false
        }
        return true
    }

    @discardableResult
    func beginLaunch(
        bundleID: String?,
        url: URL,
        initialPID: pid_t? = nil,
        now: TimeInterval = ProcessInfo.processInfo.systemUptime,
        wallClockNow: Date = Date()
    ) -> UInt64 {
        pruneResolvedPIDTombstones(now: now)
        let identity = DockLaunchBounceMath.LaunchIdentity(bundleID: bundleID, url: url)
        let validPID: pid_t? = (initialPID != nil && initialPID! > 0) ? initialPID : nil
        if let validPID {
            resolvedPIDsUntilMonotonic.removeValue(forKey: validPID)
        }

        // Hierarchical deduplication / adoption (Exact PID -> Unambiguous Exact Path -> Unambiguous Alias):
        // Never adopt or conflate two distinct copies sharing a filename/bundleID via an AppTranslocation alias (Codex P2-R4-01).
        if let validPID {
            if let exactPIDEntry = activeByToken.values.first(where: { $0.launchedPID == validPID }) {
                return exactPIDEntry.token
            }
            let exactPending = activeByToken.values
                .filter { $0.launchedPID == nil && $0.identity.normalizedPath == identity.normalizedPath }
                .sorted { $0.startedAtMonotonic < $1.startedAtMonotonic }
            if exactPending.count == 1 {
                var updated = exactPending[0]
                updated.launchedPID = validPID
                activeByToken[updated.token] = updated
                return updated.token
            }
            if exactPending.isEmpty {
                let aliasPending = activeByToken.values
                    .filter { $0.launchedPID == nil && DockLaunchBounceMath.matches(identity: $0.identity, other: identity) }
                    .sorted { $0.startedAtMonotonic < $1.startedAtMonotonic }
                let totalAliasActive = activeByToken.values.filter {
                    DockLaunchBounceMath.matches(identity: $0.identity, other: identity)
                }.count
                if aliasPending.count == 1 && totalAliasActive == 1 {
                    var updated = aliasPending[0]
                    updated.launchedPID = validPID
                    activeByToken[updated.token] = updated
                    return updated.token
                }
            }
        } else {
            if let exactExisting = activeByToken.values
                .filter({ $0.identity.normalizedPath == identity.normalizedPath })
                .sorted(by: { $0.startedAtMonotonic < $1.startedAtMonotonic })
                .first {
                return exactExisting.token
            }
            // If a caller supplied an explicit invalid PID (e.g. willLaunch with pid == -1) on a
            // System/AppTranslocation URL that already aliases a pending click, reuse the unique match
            // instead of spawning a dangling PID-less translocated shell entry (Codex R5 P3).
            if let rawPID = initialPID, rawPID <= 0,
               DockLaunchBounceMath.isSystemOrTranslocatedPath(identity.normalizedPath) {
                let aliasMatches = activeByToken.values
                    .filter { DockLaunchBounceMath.matches(identity: $0.identity, other: identity) }
                    .sorted { $0.startedAtMonotonic < $1.startedAtMonotonic }
                if aliasMatches.count == 1 {
                    return aliasMatches[0].token
                }
            }
        }

        nextToken &+= 1
        let token = nextToken
        activeByToken[token] = ActiveBounce(
            token: token,
            identity: identity,
            launchedPID: validPID,
            startedAtMonotonic: now,
            startedAtWallClock: wallClockNow,
            deadlineMonotonic: now + maxDuration
        )

        if scheduleTimeout {
            timeoutItems[token]?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.timeoutItems.removeValue(forKey: token)
                guard self.activeByToken.removeValue(forKey: token) != nil else { return }
                self.onChange?()
            }
            timeoutItems[token] = work
            DispatchQueue.main.asyncAfter(deadline: .now() + maxDuration, execute: work)
        }

        onChange?()
        return token
    }

    func handleOpenCompletion(
        token: UInt64,
        errorPresent: Bool,
        runningPID: pid_t?,
        isFinishedLaunching: Bool?,
        isActive: Bool?,
        isTerminated: Bool?,
        now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) {
        pruneResolvedPIDTombstones(now: now)
        let validPID: pid_t? = (runningPID != nil && runningPID! > 0) ? runningPID : nil

        // If `token` was already adopted by a concrete PID (e.g. 101 via willLaunch) and openCompletion
        // reports a DIFFERENT valid PID (e.g. 202), route to the entry actually owning `validPID`
        // rather than cancelling or overwriting PID 101 (Codex P2-R3-01).
        if let validPID,
           let tokenEntry = activeByToken[token],
           let boundPID = tokenEntry.launchedPID, boundPID > 0,
           boundPID != validPID {
            if let matchingOwner = activeByToken.values.first(where: { $0.launchedPID == validPID }) {
                if !DockLaunchBounceMath.shouldContinueBounceAfterOpenCompletion(
                    errorPresent: errorPresent,
                    isFinishedLaunching: isFinishedLaunching,
                    isActive: isActive,
                    isTerminated: isTerminated
                ) {
                    recordResolvedPID(validPID, now: now)
                    removeEntry(forToken: matchingOwner.token)
                }
            }
            return
        }

        guard var entry = activeByToken[token] else {
            return
        }

        let shouldContinue = DockLaunchBounceMath.shouldContinueBounceAfterOpenCompletion(
            errorPresent: errorPresent,
            isFinishedLaunching: isFinishedLaunching,
            isActive: isActive,
            isTerminated: isTerminated
        )

        // If `validPID` ALREADY completed via `didLaunch`/`didActivate` while `openCompletion` was in flight,
        // stop `token` immediately rather than leaving a dangling bounce (order-independent P2-R4-01).
        if shouldContinue && isPIDRecentlyResolved(validPID, now: now) {
            removeEntry(forToken: token)
            return
        }

        if shouldContinue {
            if let pid = validPID {
                // If an ambiguous AppTranslocation `willLaunch` created a separate shell entry owning `pid`
                // (whose normalizedPath is a System/Translocated alias of `entry`), merge that shell into `token`
                // so `token` cleanly owns `pid` with zero duplicate PID entries (Codex P2-R4-01).
                var removedDuplicate = false
                for (otherToken, otherEntry) in activeByToken where otherToken != token && otherEntry.launchedPID == pid {
                    if DockLaunchBounceMath.isSystemOrTranslocatedPath(otherEntry.identity.normalizedPath),
                       DockLaunchBounceMath.matches(identity: entry.identity, other: otherEntry.identity) {
                        timeoutItems[otherToken]?.cancel()
                        timeoutItems.removeValue(forKey: otherToken)
                        activeByToken.removeValue(forKey: otherToken)
                        removedDuplicate = true
                    }
                }
                let stillOwnedElsewhere = activeByToken.values.contains { $0.token != token && $0.launchedPID == pid }
                if !stillOwnedElsewhere && entry.launchedPID == nil {
                    entry.launchedPID = pid
                    activeByToken[token] = entry
                }
                if removedDuplicate {
                    onChange?()
                }
            }
            return
        }

        // Launch finished or failed: record resolved PID tombstone and remove both `token` and any
        // matching translocated shell entry owning `validPID` (Codex P2-R4-01).
        let effectivePID = validPID ?? entry.launchedPID
        recordResolvedPID(effectivePID, now: now)
        var tokensToRemove: [UInt64] = [token]
        if let pid = validPID {
            for (otherToken, otherEntry) in activeByToken where otherToken != token && otherEntry.launchedPID == pid {
                tokensToRemove.append(otherToken)
            }
        }
        var removedAny = false
        for tok in tokensToRemove {
            timeoutItems[tok]?.cancel()
            timeoutItems.removeValue(forKey: tok)
            if activeByToken.removeValue(forKey: tok) != nil {
                removedAny = true
            }
        }
        if removedAny {
            onChange?()
        }
    }

    /// Shared 4-tier hierarchical resolver (Exact PID -> Unambiguous Exact Path -> Unambiguous Alias -> Unambiguous URL-less BundleID)
    /// used identically by `handleWorkspaceAppEvent` and `pruneFinishedUsingSnapshots` so a single ambiguous
    /// event/snapshot (PID -1, AppTranslocation alias, URL-less bundleID, or a recently resolved PID's follow-up
    /// `didActivate`/snapshot) can never cancel a sibling launch (Codex P2-R3-02 & P2-R4-01).
    private func resolveUnambiguousTokens(
        pid: pid_t?,
        bundleID: String?,
        url: URL?,
        launchDate: Date?,
        isTerminated: Bool,
        now: TimeInterval,
        totalRunningWithSameBundleID: Int? = nil
    ) -> [UInt64] {
        let validEventPID: pid_t? = (pid != nil && pid! > 0) ? pid : nil

        // Tier 1: Exact PID match is always strictly authoritative.
        if let eventPID = validEventPID {
            let exactPIDTokens = activeByToken.values
                .filter { $0.launchedPID == eventPID }
                .map(\.token)
            if !exactPIDTokens.isEmpty {
                return exactPIDTokens
            }
            // If this concrete PID already resolved an earlier launch bounce, ignore subsequent
            // `didActivate` or periodic snapshots for that same PID so it can never fall back to
            // cancel an unrelated sibling pending launch via alias/bundleID (Codex P2-R4-01 Repro B).
            if isPIDRecentlyResolved(eventPID, now: now) {
                return []
            }
        }

        // Filter candidates for path/alias/bundleID fallback:
        // - If event has a concrete PID, NEVER touch entries bound to a different concrete PID.
        // - Ignore older pre-existing instances terminating or already running before this launch started.
        let eligible: [ActiveBounce] = activeByToken.values.filter { entry in
            if let eventPID = validEventPID, let boundPID = entry.launchedPID, boundPID > 0, boundPID != eventPID {
                return false
            }
            if let eventLaunch = launchDate,
               eventLaunch < entry.startedAtWallClock.addingTimeInterval(-1.0) {
                return false
            }
            return true
        }
        guard !eligible.isEmpty else { return [] }

        if let url {
            let eventIdentity = DockLaunchBounceMath.LaunchIdentity(bundleID: bundleID, url: url)

            // Tier 2: Exact normalized bundle path (only when unambiguous!).
            let exactPathMatches = eligible.filter { $0.identity.normalizedPath == eventIdentity.normalizedPath }
            if !exactPathMatches.isEmpty {
                if exactPathMatches.count == 1 {
                    let only = exactPathMatches[0]
                    let totalAtPath = activeByToken.values.filter { $0.identity.normalizedPath == eventIdentity.normalizedPath }.count
                    if validEventPID != nil || totalAtPath == 1 {
                        return [only.token]
                    }
                }
                return []
            }

            // Tier 3: System/Cryptex/AppTranslocation alias match (only when globally unambiguous!).
            let aliasMatches = eligible.filter { DockLaunchBounceMath.matches(identity: $0.identity, other: eventIdentity) }
            if aliasMatches.count == 1 {
                let totalAlias = activeByToken.values.filter { DockLaunchBounceMath.matches(identity: $0.identity, other: eventIdentity) }.count
                if totalAlias == 1 {
                    return [aliasMatches[0].token]
                }
            }
            return []
        }

        // Tier 4: URL-less bundleID fallback (only when globally unambiguous across active & running apps!).
        let trimmedBID = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let eventBID = trimmedBID, !eventBID.isEmpty else { return [] }
        let totalActiveWithBID = activeByToken.values.filter { $0.identity.bundleID == eventBID }.count
        guard totalActiveWithBID == 1 else { return [] }
        if let runningCount = totalRunningWithSameBundleID, runningCount != 1 {
            return []
        }
        let bidMatches = eligible.filter { $0.identity.bundleID == eventBID }
        return bidMatches.count == 1 ? [bidMatches[0].token] : []
    }

    func handleWorkspaceAppEvent(
        pid: pid_t?,
        bundleID: String?,
        url: URL?,
        launchDate: Date? = nil,
        isFinishedLaunching: Bool,
        isActive: Bool,
        isTerminated: Bool,
        now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) {
        pruneResolvedPIDTombstones(now: now)
        guard !activeByToken.isEmpty else { return }
        guard DockLaunchBounceMath.shouldStopBounceOnWorkspaceEvent(
            isFinishedLaunching: isFinishedLaunching,
            isActive: isActive,
            isTerminated: isTerminated
        ) else {
            return
        }

        let tokensToRemove = resolveUnambiguousTokens(
            pid: pid,
            bundleID: bundleID,
            url: url,
            launchDate: launchDate,
            isTerminated: isTerminated,
            now: now
        )
        guard !tokensToRemove.isEmpty else { return }
        if let pid, pid > 0 {
            recordResolvedPID(pid, now: now)
        }
        for token in tokensToRemove {
            if let entryPID = activeByToken[token]?.launchedPID {
                recordResolvedPID(entryPID, now: now)
            }
            timeoutItems[token]?.cancel()
            timeoutItems.removeValue(forKey: token)
            activeByToken.removeValue(forKey: token)
        }
        onChange?()
    }

    /// Belt-and-suspenders periodic reconciliation using the exact same 4-tier unambiguous resolver
    /// as `handleWorkspaceAppEvent` so `periodicTick()` can never cross-cancel sibling copies.
    func pruneFinishedUsingSnapshots(
        _ runningApps: [DockLaunchBounceMath.RunningAppSnapshot],
        now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) {
        pruneResolvedPIDTombstones(now: now)
        guard !activeByToken.isEmpty else { return }
        let runningByPID: [pid_t: DockLaunchBounceMath.RunningAppSnapshot] = Dictionary(
            uniqueKeysWithValues: runningApps.compactMap { $0.pid > 0 ? ($0.pid, $0) : nil }
        )

        var runningBundleIDCounts: [String: Int] = [:]
        for snap in runningApps {
            if let bid = snap.bundleID?.trimmingCharacters(in: .whitespacesAndNewlines), !bid.isEmpty {
                runningBundleIDCounts[bid, default: 0] += 1
            }
        }

        var tokensToRemove = Set<UInt64>()

        // 1. Deadline expiration & direct PID-bound liveness/completion checks
        for (token, entry) in activeByToken {
            if now >= entry.deadlineMonotonic {
                tokensToRemove.insert(token)
                continue
            }
            if let expectedPID = entry.launchedPID, expectedPID > 0 {
                if let snap = runningByPID[expectedPID] {
                    if snap.isFinishedLaunching || snap.isActive || snap.isTerminated {
                        tokensToRemove.insert(token)
                        recordResolvedPID(expectedPID, now: now)
                    }
                } else {
                    // Tracked PID vanished before posting didTerminate.
                    tokensToRemove.insert(token)
                    recordResolvedPID(expectedPID, now: now)
                }
            }
        }

        // 2. Unambiguous snapshot reconciliation for remaining PID-less entries via shared 4-tier resolver
        for snap in runningApps where snap.isFinishedLaunching || snap.isActive {
            let trimmedBID = snap.bundleID?.trimmingCharacters(in: .whitespacesAndNewlines)
            let runningCount = (trimmedBID?.isEmpty == false) ? runningBundleIDCounts[trimmedBID!] : nil
            let matched = resolveUnambiguousTokens(
                pid: snap.pid,
                bundleID: snap.bundleID,
                url: snap.bundleURL,
                launchDate: snap.launchDate,
                isTerminated: snap.isTerminated,
                now: now,
                totalRunningWithSameBundleID: runningCount
            )
            for tok in matched {
                tokensToRemove.insert(tok)
                if snap.pid > 0 {
                    recordResolvedPID(snap.pid, now: now)
                }
            }
        }

        guard !tokensToRemove.isEmpty else { return }
        for token in tokensToRemove {
            if let entryPID = activeByToken[token]?.launchedPID {
                recordResolvedPID(entryPID, now: now)
            }
            timeoutItems[token]?.cancel()
            timeoutItems.removeValue(forKey: token)
            activeByToken.removeValue(forKey: token)
        }
        onChange?()
    }

    func pruneExpiredOrFinished(
        now: TimeInterval = ProcessInfo.processInfo.systemUptime,
        isEntryFinished: ((ActiveBounce) -> Bool)? = nil
    ) {
        pruneResolvedPIDTombstones(now: now)
        guard !activeByToken.isEmpty else { return }
        var removedAny = false
        for (token, entry) in activeByToken {
            if now >= entry.deadlineMonotonic || (isEntryFinished?(entry) == true) {
                if let entryPID = entry.launchedPID {
                    recordResolvedPID(entryPID, now: now)
                }
                timeoutItems[token]?.cancel()
                timeoutItems.removeValue(forKey: token)
                activeByToken.removeValue(forKey: token)
                removedAny = true
            }
        }
        if removedAny {
            onChange?()
        }
    }

    func stopAll() {
        resolvedPIDsUntilMonotonic.removeAll()
        guard !activeByToken.isEmpty || !timeoutItems.isEmpty else { return }
        timeoutItems.values.forEach { $0.cancel() }
        timeoutItems.removeAll()
        activeByToken.removeAll()
        onChange?()
    }

    struct TileDescriptor {
        let index: Int
        let identity: DockLaunchBounceMath.LaunchIdentity?
        let itemID: String
        let runningAppPID: pid_t?
    }

    /// Resolves active bounces across all tiles on a Dock panel hierarchically
    /// (Exact PID -> Exact Normalized Path -> Unambiguous Single-Path Alias) so an external
    /// AppTranslocation launch can never animate two distinct pinned copies sharing name & bundleID (Codex P2-R4-01).
    func resolveActiveBounces(forTiles tiles: [TileDescriptor]) -> [Int: ActiveBounce] {
        guard !activeByToken.isEmpty, !tiles.isEmpty else { return [:] }
        var assigned: [Int: ActiveBounce] = [:]
        let orderedBounces = activeByToken.values.sorted { $0.startedAtMonotonic < $1.startedAtMonotonic }

        for entry in orderedBounces {
            // Tier 1: Exact PID match — disambiguate when AppInstanceMatcher inferred the same PID
            // onto two distinct pinned copies via an AppTranslocation alias (Codex R5 P2).
            if let launchPID = entry.launchedPID, launchPID > 0 {
                let pidTiles = tiles.filter { $0.runningAppPID == launchPID }
                if !pidTiles.isEmpty {
                    let exactPathPIDTiles = pidTiles.filter { $0.identity?.normalizedPath == entry.identity.normalizedPath }
                    if !exactPathPIDTiles.isEmpty {
                        for t in exactPathPIDTiles where assigned[t.index] == nil {
                            assigned[t.index] = entry
                        }
                        continue
                    }
                    let explicitRunningPIDTiles = pidTiles.filter { $0.itemID.hasPrefix("running-") }
                    if !explicitRunningPIDTiles.isEmpty {
                        for t in explicitRunningPIDTiles where assigned[t.index] == nil {
                            assigned[t.index] = entry
                        }
                        continue
                    }
                    let distinctPIDPaths = Set(pidTiles.compactMap { $0.identity?.normalizedPath })
                    if distinctPIDPaths.count == 1 {
                        for t in pidTiles where assigned[t.index] == nil {
                            assigned[t.index] = entry
                        }
                    }
                    continue
                }
            }

            // Eligible tiles that don't belong to a conflicting concrete PID
            let eligibleTiles = tiles.filter { tile in
                guard tile.identity != nil else { return false }
                if tile.itemID.hasPrefix("running-") {
                    guard let tilePID = tile.runningAppPID, tilePID > 0,
                          let launchPID = entry.launchedPID, launchPID > 0,
                          tilePID == launchPID else {
                        return false
                    }
                    return true
                }
                if let tilePID = tile.runningAppPID, tilePID > 0,
                   let launchPID = entry.launchedPID, launchPID > 0,
                   tilePID != launchPID {
                    return false
                }
                return true
            }

            // Tier 2: Exact normalized bundle path
            let exactTiles = eligibleTiles.filter { $0.identity?.normalizedPath == entry.identity.normalizedPath }
            if !exactTiles.isEmpty {
                for t in exactTiles where assigned[t.index] == nil {
                    assigned[t.index] = entry
                }
                continue
            }

            // Tier 3: System/Cryptex/AppTranslocation alias ONLY when all matching tiles represent one unique path
            let aliasTiles = eligibleTiles.filter { tile in
                guard let tileID = tile.identity else { return false }
                return DockLaunchBounceMath.matches(identity: entry.identity, other: tileID)
            }
            let distinctAliasPaths = Set(aliasTiles.compactMap { $0.identity?.normalizedPath })
            if distinctAliasPaths.count == 1 {
                for t in aliasTiles where assigned[t.index] == nil {
                    assigned[t.index] = entry
                }
            }
        }
        return assigned
    }

    /// Resolves the active bounce matching a tile using its precomputed identity and per-instance PID
    /// so distinct instances of the same executable stay isolated.
    func activeBounce(
        forIdentity identity: DockLaunchBounceMath.LaunchIdentity?,
        itemID: String,
        runningAppPID: pid_t?
    ) -> ActiveBounce? {
        guard !activeByToken.isEmpty, let identity else { return nil }
        let matching = activeByToken.values
            .filter { DockLaunchBounceMath.matches(identity: $0.identity, other: identity) }
            .sorted { $0.startedAtMonotonic < $1.startedAtMonotonic }
        guard !matching.isEmpty else { return nil }

        if itemID.hasPrefix("running-") {
            guard let tilePID = runningAppPID, tilePID > 0 else { return nil }
            return matching.first { $0.launchedPID == tilePID }
        }

        if let tilePID = runningAppPID, tilePID > 0 {
            if let exact = matching.first(where: { $0.launchedPID == tilePID }) {
                return exact
            }
            return matching.first(where: { $0.launchedPID == nil })
        }

        return matching.first
    }

    func activeToken(
        for kind: DockItemKind,
        itemID: String = "",
        runningAppPID: pid_t? = nil
    ) -> UInt64? {
        guard case .application(let bid, let url) = kind else { return nil }
        let identity = DockLaunchBounceMath.LaunchIdentity(bundleID: bid, url: url)
        return activeBounce(forIdentity: identity, itemID: itemID, runningAppPID: runningAppPID)?.token
    }

    private func removeEntry(forToken token: UInt64) {
        timeoutItems[token]?.cancel()
        timeoutItems.removeValue(forKey: token)
        if activeByToken.removeValue(forKey: token) != nil {
            onChange?()
        }
    }
}
