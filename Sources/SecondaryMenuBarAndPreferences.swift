import Cocoa
import ApplicationServices

// MARK: - Secondary Top Menu Bar Geometry Math

enum SecondaryMenuBarLayoutMath {
    static let defaultBarHeight: CGFloat = 28.0

    /// Returns the top-edge frame for the secondary menu bar on `screenFrame`, expanding if needed for a hardware notch.
    static func menuBarFrame(
        screenFrame: NSRect,
        height: CGFloat = defaultBarHeight,
        safeAreaTopInset: CGFloat = 0.0
    ) -> NSRect {
        let clampedH = min(max(max(height, safeAreaTopInset), 22.0), 44.0)
        return NSRect(
            x: screenFrame.minX,
            y: screenFrame.maxY - clampedH,
            width: screenFrame.width,
            height: clampedH
        )
    }

    /// Detects whether macOS is currently reserving top menu bar space on a screen (`frame.maxY - visibleFrame.maxY >= 20`).
    static func isNativeTopMenuBarVisible(screenFrame: NSRect, visibleFrame: NSRect) -> Bool {
        let topInset = screenFrame.maxY - visibleFrame.maxY
        return topInset >= 20.0
    }

    /// Returns the safe left and right content spans on a display (accounting for a centered camera notch if present).
    static func usableTopSpans(
        screenFrame: NSRect,
        safeAreaTopInset: CGFloat,
        auxiliaryLeftWidth: CGFloat,
        auxiliaryRightWidth: CGFloat
    ) -> (leftMaxX: CGFloat, rightMinX: CGFloat) {
        if safeAreaTopInset > 0, auxiliaryLeftWidth > 60, auxiliaryRightWidth > 60 {
            return (leftMaxX: auxiliaryLeftWidth, rightMinX: max(auxiliaryLeftWidth, screenFrame.width - auxiliaryRightWidth))
        }
        return (leftMaxX: screenFrame.width, rightMinX: 0)
    }
}

// MARK: - Always-Visible Dock Window Space Reservation Math (Issue #8 / #9)

enum DockWindowSpaceMath {
    /// Computes an idempotent AppKit-coordinate window frame when a large/maximized window intrudes
    /// underneath an Always Visible MultiScreenDock panel on `edge`.
    /// Uses screen-bound maximums (never subtracting `delta` repeatedly from the current size), so even if an app
    /// resists moving its origin, the window can never enter a shrinking loop.
    static func clampedWindowRect(
        windowAppKitRect: NSRect,
        screenFrame: NSRect,
        visibleFrame: NSRect? = nil,
        dockThickness: CGFloat,
        edge: DockScreenEdge,
        margin: CGFloat
    ) -> NSRect? {
        guard dockThickness > 0, windowAppKitRect.width >= 200, windowAppKitRect.height >= 200 else {
            return nil
        }
        // Only act on windows whose center belongs to this display
        let center = NSPoint(x: windowAppKitRect.midX, y: windowAppKitRect.midY)
        guard screenFrame.contains(center) else { return nil }

        let clearance = dockThickness + max(0, margin) + 4.0
        var adjusted = windowAppKitRect

        switch edge {
        case .bottom:
            let minAllowedY = screenFrame.minY + clearance
            guard windowAppKitRect.minY < minAllowedY - 1.0 else { return nil }
            // Only adjust large/maximized windows (spanning at least 55% of screen height)
            guard windowAppKitRect.height >= screenFrame.height * 0.55 else { return nil }
            let topLimit = min(screenFrame.maxY, visibleFrame?.maxY ?? windowAppKitRect.maxY)
            let maxAllowedH = floor(topLimit - minAllowedY)
            guard maxAllowedH >= 200 else { return nil }
            let newH = min(round(windowAppKitRect.height), maxAllowedH)
            adjusted.origin.y = round(minAllowedY)
            adjusted.size.height = newH

        case .left:
            let minAllowedX = screenFrame.minX + clearance
            guard windowAppKitRect.minX < minAllowedX - 1.0 else { return nil }
            guard windowAppKitRect.width >= screenFrame.width * 0.55 else { return nil }
            let maxAllowedW = floor(screenFrame.maxX - minAllowedX)
            guard maxAllowedW >= 240 else { return nil }
            let newW = min(round(windowAppKitRect.width), maxAllowedW)
            adjusted.origin.x = round(minAllowedX)
            adjusted.size.width = newW

        case .right:
            let maxAllowedRight = screenFrame.maxX - clearance
            guard windowAppKitRect.maxX > maxAllowedRight + 1.0 else { return nil }
            guard windowAppKitRect.width >= screenFrame.width * 0.55 else { return nil }
            let anchoredMinX = max(screenFrame.minX, windowAppKitRect.minX)
            let anchoredRoom = floor(maxAllowedRight - anchoredMinX)
            if anchoredRoom >= 240 {
                // Keep minX anchored so wide offset windows trim cleanly without teleporting to screen.minX
                let newW = min(round(windowAppKitRect.width), anchoredRoom)
                adjusted.origin.x = round(anchoredMinX)
                adjusted.size.width = newW
            } else {
                let maxAllowedW = floor(maxAllowedRight - screenFrame.minX)
                guard maxAllowedW >= 240 else { return nil }
                let newW = min(round(windowAppKitRect.width), maxAllowedW)
                let newX = max(screenFrame.minX, maxAllowedRight - newW)
                adjusted.origin.x = round(newX)
                adjusted.size.width = newW
            }
        }

        if abs(adjusted.origin.x - windowAppKitRect.origin.x) < 1.0
            && abs(adjusted.origin.y - windowAppKitRect.origin.y) < 1.0
            && abs(adjusted.size.width - windowAppKitRect.size.width) < 1.0
            && abs(adjusted.size.height - windowAppKitRect.size.height) < 1.0 {
            return nil
        }

        return adjusted
    }

    /// Returns true ONLY when the post-write window rectangle actually cleared the Dock edge AND stayed safely
    /// within `screenFrame` (and below `visibleFrame.maxY` on `.bottom` so title bars never slide under the menu bar).
    static func didWindowSettleSafely(
        after: NSRect,
        target: NSRect,
        screenFrame: NSRect,
        edge: DockScreenEdge,
        visibleFrame: NSRect? = nil
    ) -> Bool {
        switch edge {
        case .left:
            return after.minX >= target.minX - 4.0 && after.maxX <= screenFrame.maxX + 4.0
        case .right:
            return after.maxX <= target.maxX + 4.0 && after.minX >= screenFrame.minX - 4.0
        case .bottom:
            let topLimit = (visibleFrame ?? screenFrame).maxY
            return after.minY >= target.minY - 4.0 && after.maxY <= topLimit + 4.0
        }
    }
}

// MARK: - Live AXUIElement Menu Tree Reader (Async, Bounded Timeout, Zero Force-Casts)

enum LiveAppMenuIntrospector {
    struct MenuNode {
        let title: String
        let isEnabled: Bool
        let isSeparator: Bool
        let isChecked: Bool
        let shortcutDisplay: String
        let axElement: AXUIElement?
        let hasSubmenu: Bool
    }

    static let axQueue = DispatchQueue(label: "io.github.fgomsan.MultiScreenDock.ax", qos: .userInitiated)
    private static let axTimeoutSeconds: Float = 0.25

    // Shared cache across all secondary menu bars so 4 extra monitors do 1 IPC read per PID, not 4.
    private static let cacheLock = NSLock()
    private static var cachedPID: pid_t = 0
    private static var cachedMenus: [(title: String, element: AXUIElement)] = []
    private static var cachedTimestamp: CFAbsoluteTime = 0

    private static var isShowingAccessibilityAlert = false

    static var isAccessibilityTrusted: Bool {
        guard !DockSettings.effectiveIsSandboxed && !DockSettings.effectiveIsAppStoreBuild else { return false }
        return AXIsProcessTrusted()
    }

    static func openAccessibilitySystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func promptForAccessibilityTrust(featureName: String? = nil) {
        guard !DockSettings.effectiveIsSandboxed && !DockSettings.effectiveIsAppStoreBuild else { return }
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        let trustedNow = AXIsProcessTrustedWithOptions(options)
        guard !trustedNow, let feature = featureName else { return }

        DispatchQueue.main.async {
            guard !isShowingAccessibilityAlert, !isAccessibilityTrusted else { return }
            isShowingAccessibilityAlert = true
            defer { isShowingAccessibilityAlert = false }

            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = L10n.accessibilityRequiredTitle
            alert.informativeText = L10n.accessibilityRequiredMessage(feature)
            alert.addButton(withTitle: L10n.openAccessibilitySettings)
            alert.addButton(withTitle: L10n.laterButton)
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                openAccessibilitySystemSettings()
            }
        }
    }

    static func asAXElement(_ ref: CFTypeRef?) -> AXUIElement? {
        guard let ref = ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(ref, to: AXUIElement.self)
    }

    static func applyTimeout(_ element: AXUIElement, seconds: Float = axTimeoutSeconds) {
        AXUIElementSetMessagingTimeout(element, seconds)
    }

    static func formatShortcut(cmdChar: String, modifiersMask: Int?) -> String {
        let clean = cmdChar.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "" }
        // kAXMenuItemCmdModifiersAttribute bitmask: 0x01=Shift, 0x02=Option, 0x04=Control, 0x08=NoCommand
        let mask = modifiersMask ?? 0
        var prefix = ""
        if (mask & 0x04) != 0 { prefix += "⌃" }
        if (mask & 0x02) != 0 { prefix += "⌥" }
        if (mask & 0x01) != 0 { prefix += "⇧" }
        if (mask & 0x08) == 0 { prefix += "⌘" }
        return "\(prefix)\(clean)"
    }

    /// Returns cached top-level menus immediately if fresh (< 2.5s) for `pid`.
    static func cachedTopLevelMenus(for pid: pid_t) -> [(title: String, element: AXUIElement)]? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if cachedPID == pid && (CFAbsoluteTimeGetCurrent() - cachedTimestamp) < 2.5 {
            return cachedMenus
        }
        return nil
    }

    /// Asynchronously reads top-level menu bar items (File, Edit, View...) for `pid` on a dedicated serial queue
    /// with a strict 0.25 s IPC timeout so a hung app can never freeze MultiScreenDock's main thread.
    static func fetchTopLevelMenusAsync(
        for pid: pid_t,
        maxItems: Int = 14,
        completion: @escaping (pid_t, [(title: String, element: AXUIElement)]) -> Void
    ) {
        guard isAccessibilityTrusted else {
            DispatchQueue.main.async { completion(pid, []) }
            return
        }
        if let fresh = cachedTopLevelMenus(for: pid) {
            DispatchQueue.main.async { completion(pid, fresh) }
            return
        }
        axQueue.async {
            if let fresh = cachedTopLevelMenus(for: pid) {
                DispatchQueue.main.async { completion(pid, fresh) }
                return
            }
            let menus = readTopLevelMenusSyncOnAXQueue(for: pid, maxItems: maxItems)
            cacheLock.lock()
            cachedPID = pid
            cachedMenus = menus
            cachedTimestamp = CFAbsoluteTimeGetCurrent()
            cacheLock.unlock()
            DispatchQueue.main.async {
                completion(pid, menus)
            }
        }
    }

    private static func readTopLevelMenusSyncOnAXQueue(for pid: pid_t, maxItems: Int) -> [(title: String, element: AXUIElement)] {
        let appElem = AXUIElementCreateApplication(pid)
        applyTimeout(appElem)
        var menuBarRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElem, kAXMenuBarAttribute as CFString, &menuBarRef) == .success,
              let menuBarElem = asAXElement(menuBarRef) else {
            return []
        }
        applyTimeout(menuBarElem)
        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(menuBarElem, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else {
            return []
        }

        var result: [(title: String, element: AXUIElement)] = []
        // Index 0 is the Apple menu () and Index 1 is the bold application menu; start at index 2 (File, Edit, View...)
        for (idx, child) in children.enumerated() where idx >= 2 {
            applyTimeout(child)
            var titleRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(child, kAXTitleAttribute as CFString, &titleRef) == .success,
               let title = titleRef as? String {
                let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty {
                    result.append((title: clean, element: child))
                    if result.count >= maxItems { break }
                }
            }
        }
        return result
    }

    /// Reads direct children of an AXMenuBarItem or AXMenuItem (1 level deep; nested submenus load lazily via NSMenuDelegate).
    static func readDirectMenuItems(under containerItem: AXUIElement, maxItems: Int = 50) -> [MenuNode] {
        applyTimeout(containerItem)
        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(containerItem, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let menus = childrenRef as? [AXUIElement],
              let submenu = menus.first else {
            return []
        }
        applyTimeout(submenu)
        var itemsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(submenu, kAXChildrenAttribute as CFString, &itemsRef) == .success,
              let items = itemsRef as? [AXUIElement] else {
            return []
        }

        var nodes: [MenuNode] = []
        for item in items.prefix(maxItems) {
            applyTimeout(item)
            var titleRef: CFTypeRef?
            let hasTitle = AXUIElementCopyAttributeValue(item, kAXTitleAttribute as CFString, &titleRef) == .success
            let title = (titleRef as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            var roleRef: CFTypeRef?
            let role = (AXUIElementCopyAttributeValue(item, kAXRoleAttribute as CFString, &roleRef) == .success)
                ? (roleRef as? String ?? "")
                : ""

            if !hasTitle || title.isEmpty || role == "AXSeparator" {
                nodes.append(MenuNode(
                    title: "",
                    isEnabled: false,
                    isSeparator: true,
                    isChecked: false,
                    shortcutDisplay: "",
                    axElement: nil,
                    hasSubmenu: false
                ))
                continue
            }

            var enabledRef: CFTypeRef?
            let isEnabled: Bool
            if AXUIElementCopyAttributeValue(item, kAXEnabledAttribute as CFString, &enabledRef) == .success,
               let b = enabledRef as? Bool {
                isEnabled = b
            } else {
                isEnabled = true
            }

            var markRef: CFTypeRef?
            let markStr = (AXUIElementCopyAttributeValue(item, kAXMenuItemMarkCharAttribute as CFString, &markRef) == .success)
                ? ((markRef as? String) ?? "")
                : ""
            let isChecked = !markStr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

            var cmdCharRef: CFTypeRef?
            let cmdChar = (AXUIElementCopyAttributeValue(item, kAXMenuItemCmdCharAttribute as CFString, &cmdCharRef) == .success)
                ? ((cmdCharRef as? String) ?? "")
                : ""
            var modRef: CFTypeRef?
            let modMask: Int? = (AXUIElementCopyAttributeValue(item, kAXMenuItemCmdModifiersAttribute as CFString, &modRef) == .success)
                ? (modRef as? Int)
                : nil

            var subChildrenRef: CFTypeRef?
            let hasSubmenu: Bool
            if AXUIElementCopyAttributeValue(item, kAXChildrenAttribute as CFString, &subChildrenRef) == .success,
               let subChildren = subChildrenRef as? [AXUIElement],
               !subChildren.isEmpty {
                hasSubmenu = true
            } else {
                hasSubmenu = false
            }

            nodes.append(MenuNode(
                title: title,
                isEnabled: isEnabled,
                isSeparator: false,
                isChecked: isChecked,
                shortcutDisplay: formatShortcut(cmdChar: cmdChar, modifiersMask: modMask),
                axElement: item,
                hasSubmenu: hasSubmenu
            ))
        }
        return nodes
    }

    static func performPressAsync(on element: AXUIElement, targetPID: pid_t) {
        if targetPID > 0, let app = NSRunningApplication(processIdentifier: targetPID), !app.isTerminated {
            _ = app.activate(options: [])
        }
        axQueue.async {
            applyTimeout(element, seconds: 0.35)
            _ = AXUIElementPerformAction(element, kAXPressAction as CFString)
        }
    }
}

// MARK: - Always-Visible Dock Window Space Reserver (Issue #8 / #9)

final class DockWindowSpaceReserver {
    static let shared = DockWindowSpaceReserver()

    struct ScreenReservationSpec {
        let frame: NSRect
        let visibleFrame: NSRect
        let thickness: CGFloat
        let edge: DockScreenEdge
    }

    private let stateLock = NSLock()
    private var configGeneration: UInt64 = 0
    private var isJobInFlight: Bool = false

    // Accessed strictly on LiveAppMenuIntrospector.axQueue
    private var lastAdjustmentSignature: String = ""
    private var lastAdjustmentTime: CFAbsoluteTime = 0
    private var failedAttemptsByKey: [String: CFAbsoluteTime] = [:]
    private var lastSuccessByWinHash: [UInt: (preKey: String, at: CFAbsoluteTime)] = [:]

    private init() {}

    func invalidatePendingAdjustments() {
        stateLock.lock()
        configGeneration &+= 1
        stateLock.unlock()
    }

    private func currentGeneration() -> UInt64 {
        stateLock.lock()
        defer { stateLock.unlock() }
        return configGeneration
    }

    private static func windowKey(pid: pid_t, winHash: UInt, rect: NSRect, edge: DockScreenEdge) -> String {
        "\(pid)|\(winHash)|\(Int(round(rect.origin.x)))|\(Int(round(rect.origin.y)))|\(Int(round(rect.width)))|\(Int(round(rect.height)))|\(edge.rawValue)"
    }

    private static func isAnyMouseButtonDown() -> Bool {
        CGEventSource.buttonState(.combinedSessionState, button: .left)
            || CGEventSource.buttonState(.combinedSessionState, button: .right)
    }

    private static func readAXWindowRect(_ winElem: AXUIElement) -> (pos: CGPoint, size: CGSize)? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(winElem, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(winElem, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef, CFGetTypeID(posVal) == AXValueGetTypeID(),
              let sizeVal = sizeRef, CFGetTypeID(sizeVal) == AXValueGetTypeID() else {
            return nil
        }
        var cgPos = CGPoint.zero
        var cgSize = CGSize.zero
        guard AXValueGetValue(unsafeBitCast(posVal, to: AXValue.self), .cgPoint, &cgPos),
              AXValueGetValue(unsafeBitCast(sizeVal, to: AXValue.self), .cgSize, &cgSize) else {
            return nil
        }
        return (cgPos, cgSize)
    }

    private static func writeAXWindowFrame(
        winElem: AXUIElement,
        targetPos: CGPoint,
        targetSize: CGSize,
        needsShrink: Bool,
        needsMove: Bool,
        primaryHeight: CGFloat,
        clampedAppKit: NSRect,
        screenFrame: NSRect,
        visibleFrame: NSRect,
        edge: DockScreenEdge
    ) -> (settled: Bool, afterAppKit: NSRect?) {
        var qPos = targetPos
        var qSize = targetSize

        if needsShrink {
            guard let axSize = AXValueCreate(.cgSize, &qSize),
                  AXUIElementSetAttributeValue(winElem, kAXSizeAttribute as CFString, axSize) == .success else {
                // Do not move a full-width window off-screen if the app refused to shrink it first
                return (false, readAXWindowRect(winElem).map {
                    DockLayoutMath.quartzRectToAppKit(CGRect(origin: $0.pos, size: $0.size), primaryScreenHeight: primaryHeight)
                })
            }
        }
        if needsMove {
            if let axPos = AXValueCreate(.cgPoint, &qPos) {
                _ = AXUIElementSetAttributeValue(winElem, kAXPositionAttribute as CFString, axPos)
            }
        }
        if needsShrink && needsMove {
            if let axSize = AXValueCreate(.cgSize, &qSize) {
                _ = AXUIElementSetAttributeValue(winElem, kAXSizeAttribute as CFString, axSize)
            }
        }

        // Brief settle on background axQueue so async Chromium/WindowServer layout commits before verification
        Thread.sleep(forTimeInterval: 0.04)

        guard let after = readAXWindowRect(winElem) else {
            return (false, nil)
        }
        let afterAppKit = DockLayoutMath.quartzRectToAppKit(
            CGRect(origin: after.pos, size: after.size),
            primaryScreenHeight: primaryHeight
        )
        let ok = DockWindowSpaceMath.didWindowSettleSafely(
            after: afterAppKit,
            target: clampedAppKit,
            screenFrame: screenFrame,
            edge: edge,
            visibleFrame: visibleFrame
        )
        return (ok, afterAppKit)
    }

    private static func rollbackAXWindowFrame(winElem: AXUIElement, originalPos: CGPoint, originalSize: CGSize) {
        var pos = originalPos
        var size = originalSize
        if let axPos = AXValueCreate(.cgPoint, &pos) {
            _ = AXUIElementSetAttributeValue(winElem, kAXPositionAttribute as CFString, axPos)
        }
        if let axSize = AXValueCreate(.cgSize, &size) {
            _ = AXUIElementSetAttributeValue(winElem, kAXSizeAttribute as CFString, axSize)
        }
    }

    func adjustFrontmostWindowIfNeeded(
        screens: [NSScreen],
        eligibleSpecs: [ScreenReservationSpec],
        bottomMargin: CGFloat
    ) {
        guard !DockSettings.effectiveIsSandboxed,
              !DockSettings.effectiveIsAppStoreBuild,
              DockSettings.shared.visibilityMode == .alwaysVisible,
              DockSettings.shared.reserveDockSpaceForWindows,
              LiveAppMenuIntrospector.isAccessibilityTrusted,
              NSEvent.pressedMouseButtons == 0,
              !eligibleSpecs.isEmpty,
              let frontApp = NSWorkspace.shared.frontmostApplication,
              frontApp.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            return
        }

        // Coalesce queued AX checks so a slow app never stacks redundant reservation closures
        stateLock.lock()
        if isJobInFlight {
            stateLock.unlock()
            return
        }
        isJobInFlight = true
        let capturedGeneration = configGeneration
        stateLock.unlock()

        let pid = frontApp.processIdentifier
        let primaryHeight = screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? screens.first?.frame.height
            ?? 1080.0
        let voiceOverEnabled = NSWorkspace.shared.isVoiceOverEnabled
        let screenSpecs = eligibleSpecs

        LiveAppMenuIntrospector.axQueue.async { [weak self] in
            guard let self = self else { return }
            defer {
                self.stateLock.lock()
                self.isJobInFlight = false
                self.stateLock.unlock()
            }

            guard self.currentGeneration() == capturedGeneration,
                  !Self.isAnyMouseButtonDown() else {
                return
            }

            let appElem = AXUIElementCreateApplication(pid)
            LiveAppMenuIntrospector.applyTimeout(appElem, seconds: 0.25)

            var winRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(appElem, kAXFocusedWindowAttribute as CFString, &winRef) == .success,
                  let winElem = LiveAppMenuIntrospector.asAXElement(winRef) else {
                return
            }
            LiveAppMenuIntrospector.applyTimeout(winElem, seconds: 0.25)

            // Skip native macOS fullscreen spaces
            var fsRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(winElem, "AXFullScreen" as CFString, &fsRef) == .success,
               ((fsRef as? NSNumber)?.boolValue == true) {
                return
            }

            // Strictly require a readable AXStandardWindow subrole so sheets/dialogs/popovers are never touched
            var subroleRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(winElem, kAXSubroleAttribute as CFString, &subroleRef) == .success,
                  let subrole = subroleRef as? String,
                  subrole == (kAXStandardWindowSubrole as String) else {
                return
            }

            guard let current = Self.readAXWindowRect(winElem) else { return }
            let quartzRect = CGRect(origin: current.pos, size: current.size)
            let appKitRect = DockLayoutMath.quartzRectToAppKit(quartzRect, primaryScreenHeight: primaryHeight)

            let now = CFAbsoluteTimeGetCurrent()
            let winHash = CFHash(winElem)

            for spec in screenSpecs {
                let edge = spec.edge
                let preKey = Self.windowKey(pid: pid, winHash: winHash, rect: appKitRect, edge: edge)
                if let failedAt = self.failedAttemptsByKey[preKey], (now - failedAt) < 15.0 {
                    continue
                }

                // Detect async snapback: if the exact same window & pre-rect reappeared within 5 s of a prior write, back off cleanly
                if let prevSuccess = self.lastSuccessByWinHash[winHash],
                   prevSuccess.preKey == preKey,
                   (now - prevSuccess.at) < 5.0 {
                    self.recordBackoff(keys: [preKey], now: now)
                    return
                }

                guard let clamped = DockWindowSpaceMath.clampedWindowRect(
                    windowAppKitRect: appKitRect,
                    screenFrame: spec.frame,
                    visibleFrame: spec.visibleFrame,
                    dockThickness: spec.thickness,
                    edge: edge,
                    margin: bottomMargin
                ) else {
                    continue
                }

                let sig = Self.windowKey(pid: pid, winHash: winHash, rect: clamped, edge: edge)
                if sig == self.lastAdjustmentSignature && (now - self.lastAdjustmentTime) < 0.8 {
                    return
                }

                // Re-verify gesture & configuration state right before mutating window geometry
                guard self.currentGeneration() == capturedGeneration,
                      !Self.isAnyMouseButtonDown() else {
                    return
                }

                self.lastAdjustmentSignature = sig
                self.lastAdjustmentTime = now

                let newQuartzPos = CGPoint(
                    x: clamped.origin.x,
                    y: primaryHeight - clamped.maxY
                )
                let newQuartzSize = CGSize(width: clamped.width, height: clamped.height)
                let needsShrink = (clamped.width < appKitRect.width - 0.5) || (clamped.height < appKitRect.height - 0.5)
                let needsMove = abs(newQuartzPos.x - current.pos.x) >= 0.5 || abs(newQuartzPos.y - current.pos.y) >= 0.5

                // Phase 1: Standard Size -> Position -> Size WITHOUT touching AXEnhancedUserInterface
                var outcome = Self.writeAXWindowFrame(
                    winElem: winElem,
                    targetPos: newQuartzPos,
                    targetSize: newQuartzSize,
                    needsShrink: needsShrink,
                    needsMove: needsMove,
                    primaryHeight: primaryHeight,
                    clampedAppKit: clamped,
                    screenFrame: spec.frame,
                    visibleFrame: spec.visibleFrame,
                    edge: edge
                )

                #if !APP_STORE
                // Phase 2 (Direct/Homebrew fallback only): If a Chromium/Electron app rejected AXPosition because
                // AXEnhancedUserInterface is active (and VoiceOver is NOT enabled), temporarily disable it, retry once,
                // and reliably restore it before leaving. Re-verify cancellation & mouse drag before mutating again.
                if !outcome.settled && needsMove && !voiceOverEnabled
                    && self.currentGeneration() == capturedGeneration
                    && !Self.isAnyMouseButtonDown() {
                    let enhancedAttr = "AXEnhancedUserInterface" as CFString
                    var enhancedUIRef: CFTypeRef?
                    let hadEnhancedUI = (AXUIElementCopyAttributeValue(appElem, enhancedAttr, &enhancedUIRef) == .success)
                        && ((enhancedUIRef as? NSNumber)?.boolValue == true)
                    if hadEnhancedUI && AXUIElementSetAttributeValue(appElem, enhancedAttr, kCFBooleanFalse) == .success {
                        if self.currentGeneration() == capturedGeneration && !Self.isAnyMouseButtonDown() {
                            outcome = Self.writeAXWindowFrame(
                                winElem: winElem,
                                targetPos: newQuartzPos,
                                targetSize: newQuartzSize,
                                needsShrink: needsShrink,
                                needsMove: needsMove,
                                primaryHeight: primaryHeight,
                                clampedAppKit: clamped,
                                screenFrame: spec.frame,
                                visibleFrame: spec.visibleFrame,
                                edge: edge
                            )
                        }
                        LiveAppMenuIntrospector.applyTimeout(appElem, seconds: 0.5)
                        if AXUIElementSetAttributeValue(appElem, enhancedAttr, kCFBooleanTrue) != .success {
                            _ = AXUIElementSetAttributeValue(appElem, enhancedAttr, kCFBooleanTrue)
                        }
                        LiveAppMenuIntrospector.applyTimeout(appElem, seconds: 0.25)
                    }
                }
                #endif

                if outcome.settled {
                    if self.lastSuccessByWinHash.count > 32 {
                        self.lastSuccessByWinHash = self.lastSuccessByWinHash.filter { (now - $0.value.at) < 10.0 }
                    }
                    self.lastSuccessByWinHash[winHash] = (preKey: preKey, at: now)
                } else {
                    // Only roll back if the user has not begun dragging/changing settings and the window still reflects our write
                    if self.currentGeneration() == capturedGeneration,
                       !Self.isAnyMouseButtonDown(),
                       let liveNow = Self.readAXWindowRect(winElem) {
                        let liveAppKit = DockLayoutMath.quartzRectToAppKit(
                            CGRect(origin: liveNow.pos, size: liveNow.size),
                            primaryScreenHeight: primaryHeight
                        )
                        let changedFromOriginal = abs(liveNow.pos.x - current.pos.x) >= 1.0
                            || abs(liveNow.pos.y - current.pos.y) >= 1.0
                            || abs(liveNow.size.width - current.size.width) >= 1.0
                            || abs(liveNow.size.height - current.size.height) >= 1.0
                        let matchesOurWrite: Bool
                        if let afterAK = outcome.afterAppKit {
                            matchesOurWrite = abs(liveAppKit.origin.x - afterAK.origin.x) < 4.0
                                && abs(liveAppKit.origin.y - afterAK.origin.y) < 4.0
                                && abs(liveAppKit.width - afterAK.width) < 4.0
                                && abs(liveAppKit.height - afterAK.height) < 4.0
                        } else {
                            matchesOurWrite = false
                        }
                        if changedFromOriginal && matchesOurWrite {
                            Self.rollbackAXWindowFrame(winElem: winElem, originalPos: current.pos, originalSize: current.size)
                        }
                    }
                    var backoffKeys = [preKey]
                    if let afterAppKit = outcome.afterAppKit {
                        backoffKeys.append(Self.windowKey(pid: pid, winHash: winHash, rect: afterAppKit, edge: edge))
                    }
                    if let rolledBack = Self.readAXWindowRect(winElem) {
                        let rbAppKit = DockLayoutMath.quartzRectToAppKit(
                            CGRect(origin: rolledBack.pos, size: rolledBack.size),
                            primaryScreenHeight: primaryHeight
                        )
                        backoffKeys.append(Self.windowKey(pid: pid, winHash: winHash, rect: rbAppKit, edge: edge))
                    }
                    self.recordBackoff(keys: backoffKeys, now: now)
                }
                return
            }
        }
    }

    private func recordBackoff(keys: [String], now: CFAbsoluteTime) {
        if failedAttemptsByKey.count > 32 {
            failedAttemptsByKey = failedAttemptsByKey.filter { (now - $0.value) < 15.0 }
        }
        for k in keys {
            failedAttemptsByKey[k] = now
        }
    }
}

// MARK: - Secondary Top Menu Bar Panel (Non-Activating Frosted Glass Top Bar)

final class SecondaryMenuBarPanel: NSPanel, NSMenuDelegate {
    private let effectView = NSVisualEffectView()
    private let bottomBorder = NSView()
    private let msdButton = NSButton()
    private let activeAppButton = NSButton()
    private let menusContainer = NSView()
    private let rightContainer = NSView()
    private let displayNameLabel = NSTextField(labelWithString: "")
    private let prefsButton = NSButton()
    private let clockLabel = NSTextField(labelWithString: "")

    private var currentFrontmostPID: pid_t = 0
    private var topLevelAXMenus: [(title: String, element: AXUIElement)] = []
    private var overflowAXMenus: [(title: String, element: AXUIElement)] = []
    private var lazySubmenuSources: [ObjectIdentifier: AXUIElement] = [:]
    private var lastMenusMaxWidth: CGFloat = 0
    private var lastBarHeight: CGFloat = SecondaryMenuBarLayoutMath.defaultBarHeight

    private static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale.current
        f.dateFormat = DateFormatter.dateFormat(fromTemplate: "EEEdMMMjm", options: 0, locale: Locale.current) ?? "EEE d MMM  HH:mm"
        return f
    }()

    init(screen: NSScreen) {
        let rect = SecondaryMenuBarLayoutMath.menuBarFrame(
            screenFrame: screen.frame,
            safeAreaTopInset: screen.safeAreaInsets.top
        )
        super.init(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        // Stay below macOS native .mainMenuWindow so it never covers a system menu bar
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)))
        applyCollectionBehavior()

        let root = NSView(frame: NSRect(x: 0, y: 0, width: rect.width, height: rect.height))
        root.wantsLayer = true
        contentView = root

        effectView.frame = root.bounds
        effectView.autoresizingMask = [.width, .height]
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        root.addSubview(effectView)

        bottomBorder.frame = NSRect(x: 0, y: 0, width: rect.width, height: 1)
        bottomBorder.autoresizingMask = [.width, .maxYMargin]
        bottomBorder.wantsLayer = true
        effectView.addSubview(bottomBorder)

        // Left: MultiScreenDock button
        msdButton.bezelStyle = .recessed
        msdButton.isBordered = false
        msdButton.imagePosition = .imageOnly
        if let icon = NSImage(systemSymbolName: "dock.rectangle", accessibilityDescription: "MultiScreenDock") {
            icon.isTemplate = true
            msdButton.image = icon
        } else {
            msdButton.title = "Dock+"
        }
        msdButton.target = self
        msdButton.action = #selector(openMultiScreenDockMenu(_:))
        effectView.addSubview(msdButton)

        // Active Frontmost App button (icon + bold name)
        activeAppButton.bezelStyle = .recessed
        activeAppButton.isBordered = false
        activeAppButton.imagePosition = .imageLeading
        activeAppButton.font = NSFont.systemFont(ofSize: 13, weight: .bold)
        activeAppButton.target = self
        activeAppButton.action = #selector(openActiveAppMenu(_:))
        effectView.addSubview(activeAppButton)

        effectView.addSubview(menusContainer)
        effectView.addSubview(rightContainer)

        displayNameLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        displayNameLabel.textColor = .secondaryLabelColor
        rightContainer.addSubview(displayNameLabel)

        prefsButton.bezelStyle = .recessed
        prefsButton.isBordered = false
        prefsButton.imagePosition = .imageOnly
        if let gear = NSImage(systemSymbolName: "gearshape", accessibilityDescription: L10n.openPreferencesWindow) {
            gear.isTemplate = true
            prefsButton.image = gear
        } else {
            prefsButton.title = "⚙"
        }
        prefsButton.toolTip = L10n.openPreferencesWindow
        prefsButton.target = self
        prefsButton.action = #selector(openPreferences(_:))
        rightContainer.addSubview(prefsButton)

        clockLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)
        clockLabel.textColor = .labelColor
        rightContainer.addSubview(clockLabel)

        updateContentAndGeometry(on: screen)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func applyCollectionBehavior() {
        var behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if DockSettings.shared.showOverFullScreen {
            behavior.insert(.fullScreenAuxiliary)
        }
        collectionBehavior = behavior
    }

    /// Lightweight clock-only update invoked by the minute timer without touching AX or rebuilding menu buttons.
    func updateClockOnly() {
        let newClock = Self.clockFormatter.string(from: Date())
        guard clockLabel.stringValue != newClock else { return }
        clockLabel.stringValue = newClock
        clockLabel.sizeToFit()
        let H = frame.height
        let clockW = ceil(clockLabel.frame.width)
        let dispW = ceil(displayNameLabel.frame.width)
        let rightW = min(frame.width, dispW + 14 + 26 + 10 + clockW + 14)
        rightContainer.frame = NSRect(x: max(0, frame.width - rightW), y: 0, width: rightW, height: H)
        var rx: CGFloat = 0
        displayNameLabel.frame = NSRect(x: rx, y: round((H - displayNameLabel.frame.height) / 2), width: dispW, height: displayNameLabel.frame.height)
        rx += dispW + 12
        prefsButton.frame = NSRect(x: rx, y: 2, width: 26, height: H - 4)
        rx += 26 + 8
        clockLabel.frame = NSRect(x: rx, y: round((H - clockLabel.frame.height) / 2), width: clockW, height: clockLabel.frame.height)
    }

    func updateContentAndGeometry(on screen: NSScreen) {
        applyCollectionBehavior()
        let palette = DockThemePalette.current
        appearance = palette.nsAppearance
        effectView.appearance = palette.nsAppearance
        effectView.material = palette.barMaterial
        bottomBorder.layer?.backgroundColor = palette.barBorderColor.cgColor

        let safeTop = screen.safeAreaInsets.top
        let targetFrame = SecondaryMenuBarLayoutMath.menuBarFrame(
            screenFrame: screen.frame,
            safeAreaTopInset: safeTop
        )
        if frame != targetFrame {
            setFrame(targetFrame, display: true)
        }

        let H = targetFrame.height
        lastBarHeight = H
        msdButton.frame = NSRect(x: 10, y: 2, width: 28, height: H - 4)

        let frontApp = NSWorkspace.shared.frontmostApplication
        let appName = frontApp?.localizedName ?? "Finder"
        activeAppButton.title = " \(appName)"
        if let icon = frontApp?.icon {
            let smallIcon = (icon.copy() as? NSImage) ?? icon
            smallIcon.size = NSSize(width: 16, height: 16)
            activeAppButton.image = smallIcon
        }
        activeAppButton.sizeToFit()
        let appBtnW = min(max(ceil(activeAppButton.frame.width) + 12, 70), 210)
        activeAppButton.frame = NSRect(x: 42, y: 2, width: appBtnW, height: H - 4)

        // Right container layout (clamped safely for narrow screens & hardware notch)
        let spans = SecondaryMenuBarLayoutMath.usableTopSpans(
            screenFrame: screen.frame,
            safeAreaTopInset: safeTop,
            auxiliaryLeftWidth: screen.auxiliaryTopLeftArea?.width ?? 0,
            auxiliaryRightWidth: screen.auxiliaryTopRightArea?.width ?? 0
        )

        clockLabel.stringValue = Self.clockFormatter.string(from: Date())
        clockLabel.sizeToFit()
        displayNameLabel.stringValue = screen.localizedName
        displayNameLabel.sizeToFit()

        let clockW = ceil(clockLabel.frame.width)
        let showDispName = (spans.rightMinX == 0 || (targetFrame.width - spans.rightMinX) > (clockW + 140)) && targetFrame.width >= 900
        displayNameLabel.isHidden = !showDispName
        let dispW = showDispName ? min(ceil(displayNameLabel.frame.width), 180) : 0
        let rightW = min(targetFrame.width, (showDispName ? (dispW + 12) : 0) + 26 + 8 + clockW + 14)
        let rightOriginX = max(0, targetFrame.width - rightW)
        rightContainer.frame = NSRect(x: rightOriginX, y: 0, width: rightW, height: H)

        var rx: CGFloat = 0
        if showDispName {
            displayNameLabel.frame = NSRect(x: rx, y: round((H - displayNameLabel.frame.height) / 2), width: dispW, height: displayNameLabel.frame.height)
            rx += dispW + 12
        }
        prefsButton.frame = NSRect(x: rx, y: 2, width: 26, height: H - 4)
        rx += 26 + 8
        clockLabel.frame = NSRect(x: rx, y: round((H - clockLabel.frame.height) / 2), width: clockW, height: clockLabel.frame.height)

        // Middle menus area (respects notch left safe area as well as right container)
        let menusStartX = activeAppButton.frame.maxX + 8
        let menusRightLimit = min(rightOriginX - 12, spans.leftMaxX - 8)
        let menusMaxW = max(0, menusRightLimit - menusStartX)
        lastMenusMaxWidth = menusMaxW
        menusContainer.frame = NSRect(x: menusStartX, y: 0, width: menusMaxW, height: H)

        let pid = frontApp?.processIdentifier ?? 0
        currentFrontmostPID = pid

        if pid > 0 && LiveAppMenuIntrospector.isAccessibilityTrusted {
            if let cached = LiveAppMenuIntrospector.cachedTopLevelMenus(for: pid) {
                renderMenuButtons(menus: cached, maxWidth: menusMaxW, barHeight: H)
            } else {
                // Render switcher immediately, then populate AX menus asynchronously without blocking main thread
                renderMenuButtons(menus: [], maxWidth: menusMaxW, barHeight: H)
                LiveAppMenuIntrospector.fetchTopLevelMenusAsync(for: pid) { [weak self] fetchedPID, menus in
                    guard let self = self, self.currentFrontmostPID == fetchedPID else { return }
                    self.renderMenuButtons(menus: menus, maxWidth: self.lastMenusMaxWidth, barHeight: self.lastBarHeight)
                }
            }
        } else {
            renderMenuButtons(menus: [], maxWidth: menusMaxW, barHeight: H)
        }
    }

    private func renderMenuButtons(menus: [(title: String, element: AXUIElement)], maxWidth: CGFloat, barHeight: CGFloat) {
        menusContainer.subviews.forEach { $0.removeFromSuperview() }
        topLevelAXMenus = menus
        overflowAXMenus.removeAll()
        guard maxWidth > 80 else { return }

        var cursorX: CGFloat = 0
        let overflowReserve: CGFloat = 34

        for (idx, entry) in menus.enumerated() {
            let btn = NSButton(title: entry.title, target: self, action: #selector(handleTopLevelAXMenuClick(_:)))
            btn.bezelStyle = .recessed
            btn.isBordered = false
            btn.font = NSFont.systemFont(ofSize: 13, weight: .regular)
            btn.tag = idx
            btn.sizeToFit()
            let bw = ceil(btn.frame.width) + 12
            let remaining = menus.count - idx
            let limit = (remaining > 1) ? (maxWidth - overflowReserve) : maxWidth
            if cursorX + bw > limit {
                overflowAXMenus = Array(menus[idx...])
                break
            }
            btn.frame = NSRect(x: cursorX, y: 2, width: bw, height: barHeight - 4)
            menusContainer.addSubview(btn)
            cursorX += bw + 2
        }

        if !overflowAXMenus.isEmpty && cursorX + 28 <= maxWidth {
            let moreBtn = NSButton(title: "»", target: self, action: #selector(handleOverflowMenusClick(_:)))
            moreBtn.bezelStyle = .recessed
            moreBtn.isBordered = false
            moreBtn.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
            moreBtn.frame = NSRect(x: cursorX, y: 2, width: 28, height: barHeight - 4)
            menusContainer.addSubview(moreBtn)
            cursorX += 32
        }

        // Quick Running Apps switcher pill if there's room
        let switchBtn = NSButton(title: "\(L10n.menuBarSwitchApp) ▾", target: self, action: #selector(openActiveAppMenu(_:)))
        switchBtn.bezelStyle = .recessed
        switchBtn.isBordered = false
        switchBtn.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        switchBtn.sizeToFit()
        let sw = ceil(switchBtn.frame.width) + 12
        if cursorX + sw <= maxWidth {
            switchBtn.frame = NSRect(x: cursorX + 4, y: 2, width: sw, height: barHeight - 4)
            menusContainer.addSubview(switchBtn)
        }
    }

    /// Correct downward menu anchor for a flipped `NSButton` (places menu cleanly below the bar, never into an upper display).
    private func popupAnchorBelow(_ sender: NSButton) -> NSPoint {
        NSPoint(x: sender.bounds.minX, y: sender.bounds.maxY + 4)
    }

    @objc private func openMultiScreenDockMenu(_ sender: NSButton) {
        guard let menu = AppDelegate.shared?.buildFreshSettingsMenu(includeShortcuts: false) else { return }
        menu.popUp(positioning: nil, at: popupAnchorBelow(sender), in: sender)
    }

    @objc private func openPreferences(_ sender: Any?) {
        PreferencesWindowController.shared.showWindow()
    }

    @objc private func openActiveAppMenu(_ sender: NSButton) {
        let menu = NSMenu(title: L10n.menuBarSwitchApp)
        let running = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && DockModelReader.isLiveRunningApplication($0)
        }
        for app in running {
            let title = app.localizedName ?? app.bundleIdentifier ?? "App"
            let item = NSMenuItem(title: title, action: #selector(activateRunningAppFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = app
            if let icon = app.icon {
                let copy = (icon.copy() as? NSImage) ?? icon
                copy.size = NSSize(width: 16, height: 16)
                item.image = copy
            }
            item.state = app.isActive ? .on : .off
            menu.addItem(item)
        }

        if !DockSettings.effectiveIsSandboxed && !DockSettings.effectiveIsAppStoreBuild && !LiveAppMenuIntrospector.isAccessibilityTrusted {
            menu.addItem(.separator())
            let enableAXItem = NSMenuItem(
                title: L10n.menuBarEnableLiveMenus,
                action: #selector(enableLiveAXMenusPrompt),
                keyEquivalent: ""
            )
            enableAXItem.target = self
            menu.addItem(enableAXItem)
        }

        menu.addItem(.separator())
        let prefsItem = NSMenuItem(title: L10n.openPreferencesWindow, action: #selector(openPreferences(_:)), keyEquivalent: ",")
        prefsItem.target = self
        menu.addItem(prefsItem)

        menu.popUp(positioning: nil, at: popupAnchorBelow(sender), in: sender)
    }

    @objc private func activateRunningAppFromMenu(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? NSRunningApplication else { return }
        app.activate(options: [.activateAllWindows])
    }

    @objc private func enableLiveAXMenusPrompt() {
        LiveAppMenuIntrospector.promptForAccessibilityTrust(featureName: L10n.showSecondaryMenuBar)
    }

    @objc private func handleTopLevelAXMenuClick(_ sender: NSButton) {
        let idx = sender.tag
        guard idx >= 0, idx < topLevelAXMenus.count else { return }
        let entry = topLevelAXMenus[idx]
        let expectedPID = currentFrontmostPID

        // Read direct children on AX serial queue with strict timeout so a hung app cannot freeze the main thread
        LiveAppMenuIntrospector.axQueue.async { [weak self] in
            let nodes = LiveAppMenuIntrospector.readDirectMenuItems(under: entry.element)
            DispatchQueue.main.async {
                guard let self = self, self.currentFrontmostPID == expectedPID else { return }
                if nodes.isEmpty {
                    LiveAppMenuIntrospector.performPressAsync(on: entry.element, targetPID: expectedPID)
                    return
                }
                self.lazySubmenuSources.removeAll()
                let popup = self.buildNSMenu(from: nodes, title: entry.title)
                popup.popUp(positioning: nil, at: self.popupAnchorBelow(sender), in: sender)
            }
        }
    }

    @objc private func handleOverflowMenusClick(_ sender: NSButton) {
        guard !overflowAXMenus.isEmpty else { return }
        lazySubmenuSources.removeAll()
        let menu = NSMenu(title: L10n.menuBarMoreItems)
        menu.autoenablesItems = false
        for entry in overflowAXMenus {
            let item = NSMenuItem(title: entry.title, action: nil, keyEquivalent: "")
            let sub = NSMenu(title: entry.title)
            sub.autoenablesItems = false
            sub.delegate = self
            lazySubmenuSources[ObjectIdentifier(sub)] = entry.element
            item.submenu = sub
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: popupAnchorBelow(sender), in: sender)
    }

    private func buildNSMenu(from nodes: [LiveAppMenuIntrospector.MenuNode], title: String) -> NSMenu {
        let menu = NSMenu(title: title)
        menu.autoenablesItems = false
        populate(menu: menu, with: nodes)
        return menu
    }

    private func populate(menu: NSMenu, with nodes: [LiveAppMenuIntrospector.MenuNode]) {
        menu.removeAllItems()
        for node in nodes {
            if node.isSeparator {
                menu.addItem(.separator())
                continue
            }
            let displayTitle = node.shortcutDisplay.isEmpty ? node.title : "\(node.title)   (\(node.shortcutDisplay))"
            let item = NSMenuItem(title: displayTitle, action: nil, keyEquivalent: "")
            item.state = node.isChecked ? .on : .off
            if node.hasSubmenu, let ax = node.axElement {
                // Lazy-load nested submenus of arbitrary depth when hovered/opened via NSMenuDelegate
                let sub = NSMenu(title: node.title)
                sub.autoenablesItems = false
                sub.delegate = self
                lazySubmenuSources[ObjectIdentifier(sub)] = ax
                item.submenu = sub
                item.isEnabled = node.isEnabled
            } else {
                item.isEnabled = node.isEnabled && (node.axElement != nil)
                if node.isEnabled, let ax = node.axElement {
                    item.target = self
                    item.action = #selector(triggerAXMenuItem(_:))
                    item.representedObject = ax
                }
            }
            menu.addItem(item)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let sourceAX = lazySubmenuSources[ObjectIdentifier(menu)], menu.items.isEmpty else { return }
        let nodes = LiveAppMenuIntrospector.readDirectMenuItems(under: sourceAX)
        populate(menu: menu, with: nodes)
    }

    @objc private func triggerAXMenuItem(_ sender: NSMenuItem) {
        guard let elem = LiveAppMenuIntrospector.asAXElement(sender.representedObject as AnyObject?) else { return }
        LiveAppMenuIntrospector.performPressAsync(on: elem, targetPID: currentFrontmostPID)
    }
}

// MARK: - Persistent Floating Preferences Window (⌘,)

private class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Card container that dynamically updates its CGColor border and background whenever macOS switches Light ↔ Dark Mode.
private final class DynamicCardView: FlippedView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        refreshLayerColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshLayerColors()
    }

    func refreshLayerColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            self.layer?.borderColor = NSColor.separatorColor.cgColor
            self.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        }
    }
}

final class PreferencesWindowController: NSObject, NSWindowDelegate {
    static let shared = PreferencesWindowController()

    static let fixedWidth: CGFloat = 600

    private var window: NSWindow?
    private var scrollView: NSScrollView!
    private var rootContent: FlippedView!
    private var cardViews: [DynamicCardView] = []

    private var visHeaderLabel: NSTextField!
    private var respRowLabel: NSTextField!
    private var visibilityPopup: NSPopUpButton!
    private var responsivenessPopup: NSPopUpButton!
    private var hintPillCheckbox: NSButton!
    private var secondaryMenuBarCheckbox: NSButton!
    private var reserveSpaceCheckbox: NSButton?

    private var layoutHeaderLabel: NSTextField!
    private var posRowLabel: NSTextField!
    private var sizeRowLabel: NSTextField!
    private var appRowLabel: NSTextField!
    private var stackRowLabel: NSTextField!
    private var positionPopup: NSPopUpButton!
    private var iconSizeSlider: NSSlider!
    private var iconSizeValueLabel: NSTextField!
    private var appearancePopup: NSPopUpButton!
    private var stackStylePopup: NSPopUpButton!
    private var hoverOpensStacksCheckbox: NSButton!
    private var hoverMagCheckbox: NSButton!
    private var animateOpeningCheckbox: NSButton!
    private var unpinnedCheckbox: NSButton!
    private var fullScreenCheckbox: NSButton!
    private var notificationBadgesCheckbox: NSButton?
    private var windowPreviewsCheckbox: NSButton?

    private var displaysCardView: DynamicCardView!
    private var displaysHeaderLabel: NSTextField!
    private var displaysContainerView: FlippedView!
    private var nativeCardView: DynamicCardView!
    private var nativeHeaderLabel: NSTextField!
    private var langRowLabel: NSTextField!
    private var authorizeDockButton: NSButton?
    private var syncNowButton: NSButton!
    private var quitAppButton: NSButton!

    private var skipPrimaryCheckbox: NSButton!
    private var avoidOverlapCheckbox: NSButton!
    private var nativeAutohideCheckbox: NSButton!
    private var launchAtLoginCheckbox: NSButton!
    private var showMenuBarIconCheckbox: NSButton!
    private var languagePopup: NSPopUpButton!

    private var isAdjustingIconSlider = false
    private var sliderCommitWorkItem: DispatchWorkItem?

    private override init() {
        super.init()
    }

    var isWindowVisible: Bool {
        window?.isVisible ?? false
    }

    func showWindow() {
        if window == nil {
            buildWindow()
        }
        reloadControlStates()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func refreshIfVisible() {
        guard isWindowVisible, !isAdjustingIconSlider else { return }
        reloadControlStates()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        DockSettings.shared.reconcilePendingLegacyCleanupIfModernEnabled(force: true)
        if !isAdjustingIconSlider {
            reloadControlStates()
        }
    }

    private func makeCardContainer(frame: NSRect, title: String) -> (card: DynamicCardView, header: NSTextField) {
        let card = DynamicCardView(frame: frame)
        cardViews.append(card)

        let header = NSTextField(labelWithString: title)
        header.font = NSFont.systemFont(ofSize: 13.5, weight: .bold)
        header.textColor = .labelColor
        header.frame = NSRect(x: 16, y: 12, width: frame.width - 32, height: 18)
        card.addSubview(header)
        return (card, header)
    }

    @discardableResult
    private func addLabeledPopupRow(to card: FlippedView, y: CGFloat, labelText: String, popup: NSPopUpButton) -> NSTextField {
        let lbl = NSTextField(labelWithString: labelText)
        lbl.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        lbl.textColor = .labelColor
        lbl.lineBreakMode = .byTruncatingTail
        lbl.frame = NSRect(x: 16, y: y + 4, width: 235, height: 18)
        card.addSubview(lbl)

        popup.frame = NSRect(x: 256, y: y, width: card.frame.width - 272, height: 26)
        card.addSubview(popup)
        return lbl
    }

    private func buildWindow() {
        let winW = Self.fixedWidth
        let initialH: CGFloat = 720
        let rect = NSRect(x: 0, y: 0, width: winW, height: initialH)
        let win = NSWindow(
            contentRect: rect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = L10n.preferencesWindowTitle
        win.isReleasedWhenClosed = false
        win.minSize = NSSize(width: winW, height: 420)
        win.maxSize = NSSize(width: winW, height: 1200)

        let sv = NSScrollView(frame: rect)
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = false
        sv.autohidesScrollers = true
        sv.borderType = .noBorder
        sv.drawsBackground = false
        sv.autoresizingMask = [.width, .height]
        scrollView = sv

        rootContent = FlippedView(frame: rect)
        cardViews.removeAll()
        let cardW = winW - 36
        var cursorY: CGFloat = 16

        let showReserveOption = !DockSettings.effectiveIsSandboxed && !DockSettings.effectiveIsAppStoreBuild

        // 1. Visibility & Extra Bars Card
        let visH: CGFloat = showReserveOption ? 178 : 152
        let (visCard, visHeader) = makeCardContainer(
            frame: NSRect(x: 18, y: cursorY, width: cardW, height: visH),
            title: L10n.prefSectionVisibility
        )
        visHeaderLabel = visHeader
        visibilityPopup = NSPopUpButton(frame: NSRect(x: 16, y: 36, width: cardW - 32, height: 26), pullsDown: false)
        visibilityPopup.target = self
        visibilityPopup.action = #selector(onVisibilityModeChanged(_:))
        visCard.addSubview(visibilityPopup)

        responsivenessPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        responsivenessPopup.target = self
        responsivenessPopup.action = #selector(onResponsivenessChanged(_:))
        respRowLabel = addLabeledPopupRow(to: visCard, y: 68, labelText: L10n.responsivenessMenu, popup: responsivenessPopup)

        hintPillCheckbox = NSButton(checkboxWithTitle: L10n.showHintPill, target: self, action: #selector(onHintPillToggled(_:)))
        hintPillCheckbox.frame = NSRect(x: 16, y: 98, width: cardW - 32, height: 20)
        visCard.addSubview(hintPillCheckbox)

        secondaryMenuBarCheckbox = NSButton(checkboxWithTitle: L10n.showSecondaryMenuBar, target: self, action: #selector(onSecondaryMenuBarToggled(_:)))
        secondaryMenuBarCheckbox.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        secondaryMenuBarCheckbox.frame = NSRect(x: 16, y: 122, width: cardW - 32, height: 20)
        visCard.addSubview(secondaryMenuBarCheckbox)

        if showReserveOption {
            let reserveCb = NSButton(checkboxWithTitle: L10n.reserveDockSpaceForWindows, target: self, action: #selector(onReserveSpaceToggled(_:)))
            reserveCb.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
            reserveCb.frame = NSRect(x: 16, y: 147, width: cardW - 32, height: 20)
            visCard.addSubview(reserveCb)
            reserveSpaceCheckbox = reserveCb
        }

        rootContent.addSubview(visCard)
        cursorY += visH + 12

        // 2. Position, Size & Appearance Card
        let layoutH: CGFloat = showReserveOption ? 324 : 278
        let (layoutCard, layoutHeader) = makeCardContainer(
            frame: NSRect(x: 18, y: cursorY, width: cardW, height: layoutH),
            title: L10n.prefSectionLayoutAndTheme
        )
        layoutHeaderLabel = layoutHeader
        positionPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        positionPopup.target = self
        positionPopup.action = #selector(onPositionChanged(_:))
        posRowLabel = addLabeledPopupRow(to: layoutCard, y: 36, labelText: L10n.positionMenu, popup: positionPopup)

        let sizeLbl = NSTextField(labelWithString: L10n.iconSizeMenu)
        sizeLbl.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        sizeLbl.frame = NSRect(x: 16, y: 72, width: 235, height: 18)
        layoutCard.addSubview(sizeLbl)
        sizeRowLabel = sizeLbl

        iconSizeSlider = NSSlider(value: 36, minValue: 20, maxValue: 64, target: self, action: #selector(onIconSizeSliderChanged(_:)))
        iconSizeSlider.isContinuous = true
        iconSizeSlider.frame = NSRect(x: 256, y: 70, width: cardW - 332, height: 22)
        layoutCard.addSubview(iconSizeSlider)

        iconSizeValueLabel = NSTextField(labelWithString: "36 pt")
        iconSizeValueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
        iconSizeValueLabel.alignment = .right
        iconSizeValueLabel.frame = NSRect(x: cardW - 70, y: 72, width: 54, height: 18)
        layoutCard.addSubview(iconSizeValueLabel)

        appearancePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        appearancePopup.target = self
        appearancePopup.action = #selector(onAppearanceChanged(_:))
        appRowLabel = addLabeledPopupRow(to: layoutCard, y: 98, labelText: L10n.appearanceMenu, popup: appearancePopup)

        stackStylePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        stackStylePopup.target = self
        stackStylePopup.action = #selector(onStackStyleChanged(_:))
        stackRowLabel = addLabeledPopupRow(to: layoutCard, y: 128, labelText: L10n.stackStyleMenu, popup: stackStylePopup)

        hoverOpensStacksCheckbox = NSButton(checkboxWithTitle: L10n.stackHoverOpensRoot, target: self, action: #selector(onHoverOpensStacksToggled(_:)))
        hoverOpensStacksCheckbox.frame = NSRect(x: 16, y: 158, width: cardW - 32, height: 20)
        layoutCard.addSubview(hoverOpensStacksCheckbox)

        hoverMagCheckbox = NSButton(checkboxWithTitle: L10n.hoverMagnification, target: self, action: #selector(onHoverMagToggled(_:)))
        hoverMagCheckbox.frame = NSRect(x: 16, y: 181, width: cardW - 32, height: 20)
        layoutCard.addSubview(hoverMagCheckbox)

        animateOpeningCheckbox = NSButton(checkboxWithTitle: L10n.animateOpeningApplications, target: self, action: #selector(onAnimateOpeningToggled(_:)))
        animateOpeningCheckbox.frame = NSRect(x: 16, y: 204, width: cardW - 32, height: 20)
        layoutCard.addSubview(animateOpeningCheckbox)

        unpinnedCheckbox = NSButton(checkboxWithTitle: L10n.showUnpinnedApps, target: self, action: #selector(onUnpinnedToggled(_:)))
        unpinnedCheckbox.frame = NSRect(x: 16, y: 227, width: cardW - 32, height: 20)
        layoutCard.addSubview(unpinnedCheckbox)

        fullScreenCheckbox = NSButton(checkboxWithTitle: L10n.keepOverFullScreen, target: self, action: #selector(onFullScreenToggled(_:)))
        fullScreenCheckbox.frame = NSRect(x: 16, y: 250, width: cardW - 32, height: 20)
        layoutCard.addSubview(fullScreenCheckbox)

        if showReserveOption {
            let badgesCb = NSButton(checkboxWithTitle: L10n.showNotificationBadges, target: self, action: #selector(onNotificationBadgesToggled(_:)))
            badgesCb.frame = NSRect(x: 16, y: 273, width: cardW - 32, height: 20)
            layoutCard.addSubview(badgesCb)
            notificationBadgesCheckbox = badgesCb

            let previewsCb = NSButton(checkboxWithTitle: L10n.showWindowPreviewsOnHover, target: self, action: #selector(onWindowPreviewsToggled(_:)))
            previewsCb.frame = NSRect(x: 16, y: 296, width: cardW - 32, height: 20)
            layoutCard.addSubview(previewsCb)
            windowPreviewsCheckbox = previewsCb
        }

        rootContent.addSubview(layoutCard)
        cursorY += layoutH + 12

        // 3. Connected Displays Card (dynamic height adjusted in reloadControlStates)
        let dispH: CGFloat = 76
        let (dispCard, dispHeader) = makeCardContainer(
            frame: NSRect(x: 18, y: cursorY, width: cardW, height: dispH),
            title: L10n.prefSectionDisplays
        )
        displaysCardView = dispCard
        displaysHeaderLabel = dispHeader
        displaysContainerView = FlippedView(frame: NSRect(x: 16, y: 36, width: cardW - 32, height: 28))
        dispCard.addSubview(displaysContainerView)
        rootContent.addSubview(dispCard)
        cursorY += dispH + 12

        // 4. Native macOS Dock & System Integration Card
        let showAuthorizeBtn = DockSettings.effectiveIsSandboxed
        let nativeH: CGFloat = showAuthorizeBtn ? 255 : 219
        let (natCard, natHeader) = makeCardContainer(
            frame: NSRect(x: 18, y: cursorY, width: cardW, height: nativeH),
            title: L10n.prefSectionNativeIntegration
        )
        nativeCardView = natCard
        nativeHeaderLabel = natHeader

        skipPrimaryCheckbox = NSButton(checkboxWithTitle: L10n.skipPrimaryDisplay, target: self, action: #selector(onSkipPrimaryToggled(_:)))
        skipPrimaryCheckbox.frame = NSRect(x: 16, y: 36, width: cardW - 32, height: 20)
        natCard.addSubview(skipPrimaryCheckbox)

        avoidOverlapCheckbox = NSButton(checkboxWithTitle: L10n.avoidOverlap, target: self, action: #selector(onAvoidOverlapToggled(_:)))
        avoidOverlapCheckbox.frame = NSRect(x: 16, y: 59, width: cardW - 32, height: 20)
        natCard.addSubview(avoidOverlapCheckbox)

        nativeAutohideCheckbox = NSButton(checkboxWithTitle: L10n.hideNativeDock, target: self, action: #selector(onNativeAutohideToggled(_:)))
        nativeAutohideCheckbox.frame = NSRect(x: 16, y: 82, width: cardW - 32, height: 20)
        natCard.addSubview(nativeAutohideCheckbox)

        launchAtLoginCheckbox = NSButton(checkboxWithTitle: L10n.launchAtLogin, target: self, action: #selector(onLaunchAtLoginToggled(_:)))
        launchAtLoginCheckbox.frame = NSRect(x: 16, y: 105, width: cardW - 32, height: 20)
        natCard.addSubview(launchAtLoginCheckbox)

        showMenuBarIconCheckbox = NSButton(checkboxWithTitle: L10n.showMenuBarIcon, target: self, action: #selector(onShowMenuBarIconToggled(_:)))
        showMenuBarIconCheckbox.frame = NSRect(x: 16, y: 128, width: cardW - 32, height: 20)
        natCard.addSubview(showMenuBarIconCheckbox)

        languagePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        languagePopup.target = self
        languagePopup.action = #selector(onLanguageChanged(_:))
        langRowLabel = addLabeledPopupRow(to: natCard, y: 152, labelText: L10n.languageMenu, popup: languagePopup)

        var btnY: CGFloat = 183
        if showAuthorizeBtn {
            let authBtn = NSButton(title: L10n.authorizeNativeDockSync, target: self, action: #selector(onAuthorizeDockClicked))
            authBtn.bezelStyle = .rounded
            authBtn.frame = NSRect(x: 14, y: btnY, width: cardW - 28, height: 28)
            natCard.addSubview(authBtn)
            authorizeDockButton = authBtn
            btnY += 34
        }

        let syncBtn = NSButton(title: L10n.syncNow, target: self, action: #selector(onSyncNowClicked))
        syncBtn.bezelStyle = .rounded
        syncBtn.frame = NSRect(x: 14, y: btnY, width: 310, height: 28)
        natCard.addSubview(syncBtn)
        syncNowButton = syncBtn

        let quitBtn = NSButton(title: L10n.quitApp, target: self, action: #selector(onQuitClicked))
        quitBtn.bezelStyle = .rounded
        quitBtn.frame = NSRect(x: 332, y: btnY, width: cardW - 346, height: 28)
        natCard.addSubview(quitBtn)
        quitAppButton = quitBtn

        rootContent.addSubview(natCard)

        sv.documentView = rootContent
        win.contentView = sv
        win.center()
        win.delegate = self
        self.window = win
    }

    private func layoutFooterButtons() {
        let cardW = nativeCardView.frame.width
        syncNowButton.sizeToFit()
        quitAppButton.sizeToFit()
        let syncW = min(max(ceil(syncNowButton.frame.width) + 20, 220), cardW - 180)
        let quitW = min(max(ceil(quitAppButton.frame.width) + 20, 150), cardW - syncW - 36)
        let y = syncNowButton.frame.origin.y
        syncNowButton.frame = NSRect(x: 14, y: y, width: syncW, height: 28)
        quitAppButton.frame = NSRect(x: 14 + syncW + 10, y: y, width: quitW, height: 28)
    }

    func reloadControlStates() {
        guard let win = window else { return }
        let s = DockSettings.shared
        win.title = L10n.preferencesWindowTitle

        for card in cardViews {
            card.refreshLayerColors()
        }

        visHeaderLabel.stringValue = L10n.prefSectionVisibility
        respRowLabel.stringValue = L10n.responsivenessMenu
        layoutHeaderLabel.stringValue = L10n.prefSectionLayoutAndTheme
        posRowLabel.stringValue = L10n.positionMenu
        sizeRowLabel.stringValue = L10n.iconSizeMenu
        appRowLabel.stringValue = L10n.appearanceMenu
        stackRowLabel.stringValue = L10n.stackStyleMenu
        displaysHeaderLabel.stringValue = L10n.prefSectionDisplays
        nativeHeaderLabel.stringValue = L10n.prefSectionNativeIntegration
        langRowLabel.stringValue = L10n.languageMenu
        authorizeDockButton?.title = L10n.authorizeNativeDockSync
        syncNowButton.title = L10n.syncNow
        quitAppButton.title = L10n.quitApp
        layoutFooterButtons()

        // Visibility Mode
        visibilityPopup.removeAllItems()
        let visItems: [(String, DockVisibilityMode)] = [
            (L10n.modeAutoHide, .autoHide),
            (L10n.modeSmartAutoHide, .smartAutoHide),
            (L10n.modeAlwaysVisible, .alwaysVisible)
        ]
        for (idx, item) in visItems.enumerated() {
            visibilityPopup.addItem(withTitle: item.0)
            visibilityPopup.item(at: idx)?.representedObject = item.1.rawValue
            if s.visibilityMode == item.1 {
                visibilityPopup.selectItem(at: idx)
            }
        }

        // Responsiveness
        responsivenessPopup.removeAllItems()
        let respItems: [(String, AutoHideResponsiveness)] = [
            (L10n.respFast, .fast),
            (L10n.respBalanced, .balanced),
            (L10n.respRelaxed, .relaxed)
        ]
        for (idx, item) in respItems.enumerated() {
            responsivenessPopup.addItem(withTitle: item.0)
            responsivenessPopup.item(at: idx)?.representedObject = item.1.rawValue
            if s.responsiveness == item.1 {
                responsivenessPopup.selectItem(at: idx)
            }
        }

        hintPillCheckbox.title = L10n.showHintPill
        hintPillCheckbox.state = s.showHiddenHintPill ? .on : .off

        secondaryMenuBarCheckbox.title = L10n.showSecondaryMenuBar
        secondaryMenuBarCheckbox.state = s.showSecondaryMenuBar ? .on : .off

        if let reserveCb = reserveSpaceCheckbox {
            reserveCb.title = L10n.reserveDockSpaceForWindows
            reserveCb.state = s.reserveDockSpaceForWindows ? .on : .off
            reserveCb.isEnabled = (s.visibilityMode == .alwaysVisible)
        }

        // Position
        positionPopup.removeAllItems()
        let posItems: [(String, DockPositionPreference)] = [
            (L10n.positionSystemAuto, .system),
            (L10n.positionBottom, .bottom),
            (L10n.positionLeft, .left),
            (L10n.positionRight, .right)
        ]
        for (idx, item) in posItems.enumerated() {
            positionPopup.addItem(withTitle: item.0)
            positionPopup.item(at: idx)?.representedObject = item.1.rawValue
            if s.dockPosition == item.1 {
                positionPopup.selectItem(at: idx)
            }
        }

        iconSizeSlider.doubleValue = Double(s.iconSize)
        iconSizeValueLabel.stringValue = "\(Int(round(s.iconSize))) pt"

        // Appearance
        appearancePopup.removeAllItems()
        let appItems: [(String, DockAppearanceMode)] = [
            (L10n.appearanceSystemAuto, .system),
            (L10n.appearanceLight, .light),
            (L10n.appearanceDark, .dark)
        ]
        for (idx, item) in appItems.enumerated() {
            appearancePopup.addItem(withTitle: item.0)
            appearancePopup.item(at: idx)?.representedObject = item.1.rawValue
            if s.appearanceMode == item.1 {
                appearancePopup.selectItem(at: idx)
            }
        }

        // Folder Stack Style
        stackStylePopup.removeAllItems()
        let stackItems: [(String, FolderStackStylePreference)] = [
            (L10n.stackStyleDockDefault, .dockDefault),
            (L10n.stackStyleFan, .fan),
            (L10n.stackStyleGrid, .grid),
            (L10n.stackStyleList, .list)
        ]
        for (idx, item) in stackItems.enumerated() {
            stackStylePopup.addItem(withTitle: item.0)
            stackStylePopup.item(at: idx)?.representedObject = item.1.rawValue
            if s.folderStackStyle == item.1 {
                stackStylePopup.selectItem(at: idx)
            }
        }

        hoverOpensStacksCheckbox.title = L10n.stackHoverOpensRoot
        hoverOpensStacksCheckbox.state = s.hoverOpensFolderStacks ? .on : .off

        hoverMagCheckbox.title = L10n.hoverMagnification
        hoverMagCheckbox.state = s.hoverMagnification ? .on : .off

        animateOpeningCheckbox.title = L10n.animateOpeningApplications
        animateOpeningCheckbox.state = s.animateOpeningApplications ? .on : .off

        unpinnedCheckbox.title = L10n.showUnpinnedApps
        unpinnedCheckbox.state = s.showRunningUnpinned ? .on : .off

        fullScreenCheckbox.title = L10n.keepOverFullScreen
        fullScreenCheckbox.state = s.showOverFullScreen ? .on : .off

        if let badgesCb = notificationBadgesCheckbox {
            badgesCb.title = L10n.showNotificationBadges
            badgesCb.state = (s.showNotificationBadges && LiveAppMenuIntrospector.isAccessibilityTrusted) ? .on : .off
        }

        if let previewsCb = windowPreviewsCheckbox {
            previewsCb.title = L10n.showWindowPreviewsOnHover
            previewsCb.state = s.showWindowPreviewsOnHover ? .on : .off
        }

        // Displays list (deterministic top-down frame layout with per-display Dock position selector)
        displaysContainerView.subviews.forEach { $0.removeFromSuperview() }
        let screens = NSScreen.screens
        let rowHeight: CGFloat = 28
        let containerW = displaysContainerView.frame.width
        let posPopupW: CGFloat = 132
        let cbWidth = max(180, containerW - posPopupW - 10)
        let perScreenChoices: [(title: String, raw: String)] = [
            (L10n.positionFollowGlobal, ""),
            (L10n.positionBottom, DockScreenEdge.bottom.rawValue),
            (L10n.positionLeft, DockScreenEdge.left.rawValue),
            (L10n.positionRight, DockScreenEdge.right.rawValue)
        ]

        for (idx, screen) in screens.enumerated() {
            let rowY = CGFloat(idx) * rowHeight
            let w = Int(screen.frame.width)
            let h = Int(screen.frame.height)
            let pTag = s.isPrimaryDisplay(screen) ? " (\(L10n.primaryBadge))" : ""
            let isEnabled = s.isScreenEnabled(screen)
            let cb = NSButton(
                checkboxWithTitle: "\(idx + 1). \(screen.localizedName) — \(w)×\(h)\(pTag)",
                target: self,
                action: #selector(onScreenCheckboxToggled(_:))
            )
            cb.tag = idx
            cb.state = isEnabled ? .on : .off
            cb.lineBreakMode = .byTruncatingMiddle
            cb.frame = NSRect(x: 0, y: rowY + 4, width: cbWidth, height: 20)
            displaysContainerView.addSubview(cb)

            let posPop = NSPopUpButton(frame: NSRect(x: containerW - posPopupW, y: rowY + 3, width: posPopupW, height: 22), pullsDown: false)
            posPop.controlSize = .small
            posPop.font = NSFont.systemFont(ofSize: 11.5)
            posPop.tag = idx
            posPop.target = self
            posPop.action = #selector(onPerScreenPositionChanged(_:))
            posPop.isEnabled = isEnabled
            let currentOverrideRaw = s.dockPositionOverride(for: screen, among: screens)?.rawValue ?? ""
            for (cIdx, choice) in perScreenChoices.enumerated() {
                posPop.addItem(withTitle: choice.title)
                posPop.item(at: cIdx)?.representedObject = choice.raw
                if choice.raw == currentOverrideRaw {
                    posPop.selectItem(at: cIdx)
                }
            }
            displaysContainerView.addSubview(posPop)
        }
        let rowsTotalH = max(28, CGFloat(screens.count) * rowHeight)
        displaysContainerView.frame.size.height = rowsTotalH
        let newDispCardH = 36 + rowsTotalH + 10
        displaysCardView.frame.size.height = newDispCardH
        nativeCardView.frame.origin.y = displaysCardView.frame.maxY + 12

        let totalNeededH = nativeCardView.frame.maxY + 16
        rootContent.frame = NSRect(x: 0, y: 0, width: Self.fixedWidth, height: totalNeededH)

        // Clamp window height cleanly to the current screen's visibleFrame; NSScrollView scrolls if needed
        let visibleH = (win.screen ?? NSScreen.main)?.visibleFrame.height ?? 900
        let maxContentH = max(420, visibleH - 96)
        let targetContentH = min(totalNeededH, maxContentH)
        let currentContentH = win.contentRect(forFrameRect: win.frame).height
        if abs(currentContentH - targetContentH) > 1 {
            var winFrame = win.frame
            let oldTop = winFrame.maxY
            winFrame.size.height = win.frameRect(forContentRect: NSRect(x: 0, y: 0, width: Self.fixedWidth, height: targetContentH)).height
            winFrame.origin.y = max((win.screen ?? NSScreen.main)?.visibleFrame.minY ?? 0, oldTop - winFrame.size.height)
            win.setFrame(winFrame, display: true)
        }

        // Native Dock & System
        skipPrimaryCheckbox.title = L10n.skipPrimaryDisplay
        skipPrimaryCheckbox.state = s.skipPrimaryDisplay ? .on : .off

        avoidOverlapCheckbox.title = L10n.avoidOverlap
        avoidOverlapCheckbox.state = s.avoidNativeDockOverlap ? .on : .off

        nativeAutohideCheckbox.title = L10n.hideNativeDock
        nativeAutohideCheckbox.state = s.isNativeDockAutohideEnabled ? .on : .off

        let loginDisplayState = s.launchAtLoginDisplayState()
        launchAtLoginCheckbox.title = DockSettings.launchAtLoginControlTitle(for: loginDisplayState)
        launchAtLoginCheckbox.state = (loginDisplayState != .off) ? .on : .off

        showMenuBarIconCheckbox.title = L10n.showMenuBarIcon
        showMenuBarIconCheckbox.state = s.showMenuBarIcon ? .on : .off

        // Language
        languagePopup.removeAllItems()
        let autoTitle = L10n.languageSystemAuto(L10n.systemDetectedLanguage.nativeDisplayName)
        languagePopup.addItem(withTitle: autoTitle)
        languagePopup.item(at: 0)?.representedObject = AppLanguage.system.rawValue
        if s.appLanguage == .system {
            languagePopup.selectItem(at: 0)
        }
        for lang in AppLanguage.allCases where lang != .system {
            languagePopup.addItem(withTitle: lang.nativeDisplayName)
            let idx = languagePopup.numberOfItems - 1
            languagePopup.item(at: idx)?.representedObject = lang.rawValue
            if s.appLanguage == lang {
                languagePopup.selectItem(at: idx)
            }
        }
    }

    // MARK: - Control Actions

    @objc private func onVisibilityModeChanged(_ sender: NSPopUpButton) {
        if let raw = sender.selectedItem?.representedObject as? String,
           let mode = DockVisibilityMode(rawValue: raw) {
            DockSettings.shared.visibilityMode = mode
            reloadControlStates()
        }
    }

    @objc private func onResponsivenessChanged(_ sender: NSPopUpButton) {
        if let raw = sender.selectedItem?.representedObject as? String,
           let val = AutoHideResponsiveness(rawValue: raw) {
            DockSettings.shared.responsiveness = val
        }
    }

    @objc private func onHintPillToggled(_ sender: NSButton) {
        DockSettings.shared.showHiddenHintPill = (sender.state == .on)
    }

    @objc private func onSecondaryMenuBarToggled(_ sender: NSButton) {
        DockSettings.shared.showSecondaryMenuBar = (sender.state == .on)
    }

    @objc private func onReserveSpaceToggled(_ sender: NSButton) {
        let enabled = (sender.state == .on)
        DockSettings.shared.reserveDockSpaceForWindows = enabled
        if enabled && !LiveAppMenuIntrospector.isAccessibilityTrusted {
            LiveAppMenuIntrospector.promptForAccessibilityTrust(featureName: L10n.reserveDockSpaceForWindows)
        }
    }

    @objc private func onPositionChanged(_ sender: NSPopUpButton) {
        if let raw = sender.selectedItem?.representedObject as? String,
           let pos = DockPositionPreference(rawValue: raw) {
            DockSettings.shared.dockPosition = pos
        }
    }

    @objc private func onIconSizeSliderChanged(_ sender: NSSlider) {
        let rounded = round(sender.doubleValue)
        iconSizeValueLabel.stringValue = "\(Int(rounded)) pt"
        isAdjustingIconSlider = true
        sliderCommitWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            DockSettings.shared.iconSize = CGFloat(rounded)
            self?.isAdjustingIconSlider = false
        }
        sliderCommitWorkItem = work
        let eventType = NSApp.currentEvent?.type
        if eventType == .leftMouseUp {
            DispatchQueue.main.async(execute: work)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
        }
    }

    @objc private func onAppearanceChanged(_ sender: NSPopUpButton) {
        if let raw = sender.selectedItem?.representedObject as? String,
           let mode = DockAppearanceMode(rawValue: raw) {
            DockSettings.shared.appearanceMode = mode
        }
    }

    @objc private func onStackStyleChanged(_ sender: NSPopUpButton) {
        if let raw = sender.selectedItem?.representedObject as? String,
           let pref = FolderStackStylePreference(rawValue: raw) {
            DockSettings.shared.folderStackStyle = pref
        }
    }

    @objc private func onHoverOpensStacksToggled(_ sender: NSButton) {
        DockSettings.shared.hoverOpensFolderStacks = (sender.state == .on)
    }

    @objc private func onHoverMagToggled(_ sender: NSButton) {
        DockSettings.shared.hoverMagnification = (sender.state == .on)
    }

    @objc private func onAnimateOpeningToggled(_ sender: NSButton) {
        DockSettings.shared.animateOpeningApplications = (sender.state == .on)
    }

    @objc private func onUnpinnedToggled(_ sender: NSButton) {
        DockSettings.shared.showRunningUnpinned = (sender.state == .on)
    }

    @objc private func onFullScreenToggled(_ sender: NSButton) {
        DockSettings.shared.showOverFullScreen = (sender.state == .on)
    }

    @objc private func onNotificationBadgesToggled(_ sender: NSButton) {
        let enabled = (sender.state == .on)
        DockSettings.shared.showNotificationBadges = enabled
        if enabled {
            if !LiveAppMenuIntrospector.isAccessibilityTrusted {
                LiveAppMenuIntrospector.promptForAccessibilityTrust(featureName: L10n.showNotificationBadges)
            } else {
                DockBadgeReader.shared.refreshIfNeeded(force: true)
            }
        } else {
            DockBadgeReader.shared.clear()
        }
        reloadControlStates()
    }

    @MainActor
    @objc private func onWindowPreviewsToggled(_ sender: NSButton) {
        let enabled = (sender.state == .on)
        DockSettings.shared.showWindowPreviewsOnHover = enabled
        if enabled {
            WindowPreviewController.shared.requestPermissionsIfNeeded()
        } else {
            WindowPreviewController.shared.dismiss(animated: false)
            WindowPreviewController.shared.clearCache()
        }
        reloadControlStates()
    }

    @objc private func onScreenCheckboxToggled(_ sender: NSButton) {
        let screens = NSScreen.screens
        guard sender.tag >= 0, sender.tag < screens.count else { return }
        DockSettings.shared.toggleScreen(screens[sender.tag])
        reloadControlStates()
    }

    @objc private func onPerScreenPositionChanged(_ sender: NSPopUpButton) {
        let screens = NSScreen.screens
        guard sender.tag >= 0, sender.tag < screens.count else { return }
        let raw = (sender.selectedItem?.representedObject as? String) ?? ""
        let edge = raw.isEmpty ? nil : DockScreenEdge(rawValue: raw)
        DockSettings.shared.setDockPositionOverride(edge, for: screens[sender.tag], among: screens)
    }

    @objc private func onSkipPrimaryToggled(_ sender: NSButton) {
        DockSettings.shared.skipPrimaryDisplay = (sender.state == .on)
        reloadControlStates()
    }

    @objc private func onAvoidOverlapToggled(_ sender: NSButton) {
        DockSettings.shared.avoidNativeDockOverlap = (sender.state == .on)
    }

    @objc private func onNativeAutohideToggled(_ sender: NSButton) {
        DockSettings.shared.setNativeDockAutohide(sender.state == .on)
    }

    @objc private func onLaunchAtLoginToggled(_ sender: NSButton) {
        DockSettings.shared.setLaunchAtLogin(sender.state == .on)
        reloadControlStates()
    }

    @objc private func onShowMenuBarIconToggled(_ sender: NSButton) {
        DockSettings.shared.showMenuBarIcon = (sender.state == .on)
        reloadControlStates()
    }

    @objc private func onLanguageChanged(_ sender: NSPopUpButton) {
        if let raw = sender.selectedItem?.representedObject as? String,
           let lang = AppLanguage(rawValue: raw) {
            DockSettings.shared.appLanguage = lang
            reloadControlStates()
        }
    }

    @objc private func onAuthorizeDockClicked() {
        _ = DockModelReader.shared.promptToAuthorizeNativeDockPlist()
        MultiScreenController.shared.refreshAll(forceLayout: true)
    }

    @objc private func onSyncNowClicked() {
        DockModelReader.shared.reloadPlistCache(clearIcons: true)
        DockBadgeReader.shared.refreshIfNeeded(force: true)
        MultiScreenController.shared.refreshAll(forceLayout: true)
    }

    @objc private func onQuitClicked() {
        NSApp.terminate(nil)
    }
}

// MARK: - Live Notification Badge Reader via Public Accessibility (Direct / Homebrew Builds, Issue #10)

final class DockBadgeReader {
    static let shared = DockBadgeReader()

    private(set) var currentSnapshot: DockBadgeSnapshot = .empty
    var onSnapshotChange: (() -> Void)?

    private var isFetchInFlight = false
    private var pendingForceRefresh = false
    private var lastFetchTime: CFAbsoluteTime = 0
    private let minFetchInterval: CFAbsoluteTime = 1.5

    private init() {}

    func clear() {
        pendingForceRefresh = false
        lastFetchTime = 0
        guard currentSnapshot != .empty else { return }
        currentSnapshot = .empty
        onSnapshotChange?()
    }

    func refreshIfNeeded(force: Bool = false) {
        guard !DockSettings.effectiveIsSandboxed,
              !DockSettings.effectiveIsAppStoreBuild,
              DockSettings.shared.showNotificationBadges,
              LiveAppMenuIntrospector.isAccessibilityTrusted else {
            if currentSnapshot != .empty {
                clear()
            }
            return
        }

        let now = CFAbsoluteTimeGetCurrent()
        if isFetchInFlight {
            if force {
                pendingForceRefresh = true
            }
            return
        }
        guard force || (now - lastFetchTime) >= minFetchInterval else { return }

        guard let dockPID = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock")
            .first(where: { !$0.isTerminated })?.processIdentifier,
              dockPID > 0 else {
            return
        }

        isFetchInFlight = true
        lastFetchTime = now

        LiveAppMenuIntrospector.axQueue.async { [weak self] in
            let snapshot = Self.fetchBadgesSynchronously(dockPID: dockPID)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isFetchInFlight = false
                self.lastFetchTime = CFAbsoluteTimeGetCurrent()

                let stillAllowed = !DockSettings.effectiveIsSandboxed
                    && !DockSettings.effectiveIsAppStoreBuild
                    && DockSettings.shared.showNotificationBadges
                    && LiveAppMenuIntrospector.isAccessibilityTrusted
                let effectiveSnapshot = stillAllowed ? snapshot : .empty

                if effectiveSnapshot != self.currentSnapshot {
                    self.currentSnapshot = effectiveSnapshot
                    self.onSnapshotChange?()
                }
                if self.pendingForceRefresh {
                    self.pendingForceRefresh = false
                    self.refreshIfNeeded(force: true)
                }
            }
        }
    }

    private static func fetchBadgesSynchronously(dockPID: pid_t) -> DockBadgeSnapshot {
        let deadline = CFAbsoluteTimeGetCurrent() + 0.35
        let dockApp = AXUIElementCreateApplication(dockPID)
        LiveAppMenuIntrospector.applyTimeout(dockApp, seconds: 0.2)

        var childrenRef: CFTypeRef?
        let topErr = AXUIElementCopyAttributeValue(dockApp, kAXChildrenAttribute as CFString, &childrenRef)
        guard topErr == .success, let topChildren = childrenRef as? [AXUIElement] else {
            return .empty
        }

        var rawEntries: [DockBadgeMatcher.RawBadgeEntry] = []

        for child in topChildren.prefix(10) {
            if CFAbsoluteTimeGetCurrent() >= deadline { break }
            LiveAppMenuIntrospector.applyTimeout(child, seconds: 0.15)

            var roleRef: CFTypeRef?
            let roleErr = AXUIElementCopyAttributeValue(child, kAXRoleAttribute as CFString, &roleRef)
            if roleErr == .cannotComplete { break }
            guard roleErr == .success,
                  let role = roleRef as? String,
                  role == (kAXListRole as String) else {
                continue
            }

            var listItemsRef: CFTypeRef?
            let listErr = AXUIElementCopyAttributeValue(child, kAXChildrenAttribute as CFString, &listItemsRef)
            if listErr == .cannotComplete { break }
            guard listErr == .success, let dockItems = listItemsRef as? [AXUIElement] else {
                continue
            }

            for itemElem in dockItems.prefix(120) {
                if CFAbsoluteTimeGetCurrent() >= deadline { break }
                LiveAppMenuIntrospector.applyTimeout(itemElem, seconds: 0.1)

                var statusRef: CFTypeRef?
                let statusErr = AXUIElementCopyAttributeValue(itemElem, "AXStatusLabel" as CFString, &statusRef)
                if statusErr == .cannotComplete { break }
                let rawStatus = (statusErr == .success) ? (statusRef as? String) : nil

                // Only fetch URL/Title for items that actually carry a badge (avoiding extra IPC on idle tiles);
                // DockBadgeMatcher still prevents URL-backed badges from leaking via title fallback to duplicate copies.
                guard DockBadgeMatcher.normalizedBadgeText(rawStatus) != nil else {
                    continue
                }

                var itemURL: URL?
                var urlRef: CFTypeRef?
                let urlErr = AXUIElementCopyAttributeValue(itemElem, kAXURLAttribute as CFString, &urlRef)
                if urlErr == .cannotComplete { break }
                if urlErr == .success {
                    if let urlObj = urlRef as? URL, urlObj.isFileURL {
                        itemURL = urlObj
                    } else if let urlStr = urlRef as? String, let parsed = URL(string: urlStr), parsed.isFileURL {
                        itemURL = parsed
                    }
                }

                var titleStr: String?
                var titleRef: CFTypeRef?
                let titleErr = AXUIElementCopyAttributeValue(itemElem, kAXTitleAttribute as CFString, &titleRef)
                if titleErr == .cannotComplete { break }
                if titleErr == .success {
                    titleStr = titleRef as? String
                }

                rawEntries.append(.init(url: itemURL, title: titleStr, rawBadge: rawStatus))
            }
        }

        return DockBadgeMatcher.buildSnapshot(from: rawEntries)
    }
}
