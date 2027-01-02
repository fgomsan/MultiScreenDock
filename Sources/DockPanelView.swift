import Cocoa
import QuartzCore

// MARK: - Dynamic Light / Dark Dock Theme Palette

struct DockThemePalette {
    let isDark: Bool

    static var current: DockThemePalette {
        DockThemePalette(isDark: DockSettings.shared.isEffectiveDarkAppearance())
    }

    var nsAppearance: NSAppearance? {
        NSAppearance(named: isDark ? .darkAqua : .aqua)
    }

    var barMaterial: NSVisualEffectView.Material {
        isDark ? .hudWindow : .menu
    }

    var barBorderColor: NSColor {
        isDark
            ? NSColor.white.withAlphaComponent(0.24)
            : NSColor.black.withAlphaComponent(0.16)
    }

    var separatorColor: NSColor {
        isDark
            ? NSColor.white.withAlphaComponent(0.24)
            : NSColor.black.withAlphaComponent(0.20)
    }

    func runningDotColor(isFrontmost: Bool) -> NSColor {
        if isDark {
            return NSColor.white.withAlphaComponent(isFrontmost ? 0.96 : 0.62)
        } else {
            return NSColor.black.withAlphaComponent(isFrontmost ? 0.82 : 0.48)
        }
    }
}

// MARK: - Subtle Bottom Edge Hint Pill (for Auto-Hide Mode)

final class EdgeHintPanel: NSPanel {
    private static let longSpan: CGFloat = 120
    private static let shortSpan: CGFloat = 12

    private let outerTrack = NSView()
    private let innerPill = NSView()

    init(screen: NSScreen) {
        let rect = NSRect(
            x: round(screen.frame.midX - Self.longSpan / 2),
            y: round(screen.frame.minY + 2),
            width: Self.longSpan,
            height: Self.shortSpan
        )
        super.init(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)))
        applyCollectionBehavior()

        let root = NSView(frame: NSRect(x: 0, y: 0, width: Self.longSpan, height: Self.shortSpan))
        root.wantsLayer = true
        root.layer?.masksToBounds = false
        contentView = root

        // Cápsula exterior suave para mantener legibilidad discreta sobre fondos claros
        outerTrack.wantsLayer = true
        outerTrack.layer?.cornerRadius = 2.25
        outerTrack.layer?.cornerCurve = .continuous
        outerTrack.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.30).cgColor
        outerTrack.layer?.shadowColor = NSColor.black.cgColor
        outerTrack.layer?.shadowOpacity = 0.24
        outerTrack.layer?.shadowRadius = 2.0
        outerTrack.layer?.shadowOffset = CGSize(width: 0, height: -0.5)
        root.addSubview(outerTrack)

        // Núcleo interior translúcido equilibrado (visible pero discreto)
        innerPill.wantsLayer = true
        innerPill.layer?.cornerRadius = 1.5
        innerPill.layer?.cornerCurve = .continuous
        innerPill.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.54).cgColor
        outerTrack.addSubview(innerPill)

        updatePosition(on: screen)
    }

    func applyCollectionBehavior() {
        var behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if DockSettings.shared.showOverFullScreen {
            behavior.insert(.fullScreenAuxiliary)
        }
        collectionBehavior = behavior
    }

    func updatePosition(on screen: NSScreen, edge: DockScreenEdge? = nil) {
        applyCollectionBehavior()
        let resolvedEdge = edge ?? DockSettings.shared.effectiveDockEdge(for: screen)
        let target: NSRect
        let outerFrame: NSRect
        switch resolvedEdge {
        case .bottom:
            target = NSRect(
                x: round(screen.frame.midX - Self.longSpan / 2),
                y: round(screen.frame.minY + 2),
                width: Self.longSpan,
                height: Self.shortSpan
            )
            outerFrame = NSRect(x: 6, y: 3, width: Self.longSpan - 12, height: 4.5)
        case .left:
            target = NSRect(
                x: round(screen.frame.minX + 2),
                y: round(screen.frame.midY - Self.longSpan / 2),
                width: Self.shortSpan,
                height: Self.longSpan
            )
            outerFrame = NSRect(x: 3, y: 6, width: 4.5, height: Self.longSpan - 12)
        case .right:
            target = NSRect(
                x: round(screen.frame.maxX - Self.shortSpan - 2),
                y: round(screen.frame.midY - Self.longSpan / 2),
                width: Self.shortSpan,
                height: Self.longSpan
            )
            outerFrame = NSRect(x: 4.5, y: 6, width: 4.5, height: Self.longSpan - 12)
        }
        contentView?.frame = NSRect(origin: .zero, size: target.size)
        outerTrack.frame = outerFrame
        innerPill.frame = NSRect(x: 0.75, y: 0.75, width: outerFrame.width - 1.5, height: outerFrame.height - 1.5)
        if frame != target {
            setFrame(target, display: true)
        }
    }
}

// MARK: - Floating Label Bubble (macOS Dock Style)

final class HoverBubbleController {
    static let shared = HoverBubbleController()

    private let panel: NSPanel
    private let labelField: NSTextField
    private let effectView: NSVisualEffectView
    private var lastShownText: String = ""
    private var cachedSize: NSSize = .zero

    private init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 120, height: 28),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 2)
        panel.ignoresMouseEvents = true

        effectView = NSVisualEffectView(frame: panel.contentView!.bounds)
        effectView.autoresizingMask = [.width, .height]
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 8
        effectView.layer?.cornerCurve = .continuous
        effectView.layer?.masksToBounds = true
        effectView.layer?.borderWidth = 0.75

        labelField = NSTextField(labelWithString: "")
        labelField.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        labelField.textColor = .labelColor
        labelField.alignment = .center
        labelField.lineBreakMode = .byTruncatingTail

        effectView.addSubview(labelField)
        panel.contentView?.addSubview(effectView)
        applyAppearanceAndCollectionBehavior()
    }

    func applyAppearanceAndCollectionBehavior() {
        let palette = DockThemePalette.current
        panel.appearance = palette.nsAppearance
        effectView.appearance = palette.nsAppearance
        effectView.material = palette.barMaterial
        effectView.layer?.borderColor = palette.barBorderColor.cgColor

        var behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if DockSettings.shared.showOverFullScreen {
            behavior.insert(.fullScreenAuxiliary)
        }
        panel.collectionBehavior = behavior
    }

    func show(
        text: String,
        above screenRect: NSRect,
        on screen: NSScreen?,
        edge: DockScreenEdge = DockSettings.shared.effectiveDockEdge()
    ) {
        guard !text.isEmpty else {
            hide()
            return
        }
        applyAppearanceAndCollectionBehavior()

        let textChanged = (text != lastShownText) || cachedSize == .zero
        if textChanged {
            lastShownText = text
            labelField.stringValue = text
            labelField.sizeToFit()

            let padX: CGFloat = 11
            let padY: CGFloat = 4.5
            let width = min(max(ceil(labelField.frame.width) + padX * 2, 46), 300)
            let height = ceil(labelField.frame.height + padY * 2)
            cachedSize = NSSize(width: width, height: height)

            labelField.frame = NSRect(
                x: padX,
                y: padY,
                width: width - padX * 2,
                height: labelField.frame.height
            )
        }

        let width = cachedSize.width
        let height = cachedSize.height
        var originX: CGFloat
        var originY: CGFloat

        switch edge {
        case .bottom:
            originX = round(screenRect.midX - width / 2)
            originY = round(screenRect.maxY + 8)
        case .left:
            originX = round(screenRect.maxX + 10)
            originY = round(screenRect.midY - height / 2)
        case .right:
            originX = round(screenRect.minX - width - 10)
            originY = round(screenRect.midY - height / 2)
        }

        if let screenFrame = screen?.frame {
            originX = max(screenFrame.minX + 8, min(originX, screenFrame.maxX - width - 8))
            originY = max(screenFrame.minY + 8, min(originY, screenFrame.maxY - height - 8))
        }
        let targetFrame = NSRect(x: originX, y: originY, width: width, height: height)

        if panel.frame != targetFrame || textChanged {
            panel.setFrame(targetFrame, display: textChanged)
        }
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    func hide() {
        if panel.isVisible {
            panel.orderOut(nil)
        }
    }
}

// MARK: - Notification Badge Geometry Math

enum DockBadgeLayoutMath {
    struct BadgeLayout: Equatable {
        let frame: NSRect
        let fontSize: CGFloat
        let cornerRadius: CGFloat
    }

    /// Computes a crisp top-right macOS-style notification badge pill anchored to `iconFrame`,
    /// scaling smoothly across idle icon sizes (20–64 pt) and 120 Hz cosine hover magnification.
    static func badgeLayout(forIconFrame iconFrame: NSRect, badgeText: String) -> BadgeLayout {
        let iconSide = max(16.0, min(iconFrame.width, iconFrame.height))
        let badgeH = round(min(max(iconSide * 0.36, 14.0), 26.0))
        var fontSize = round(badgeH * 0.62 * 2.0) / 2.0

        let badgeW: CGFloat
        if badgeText.count <= 1 {
            badgeW = badgeH
        } else {
            let maxW = max(badgeH, round(iconSide * 0.92))
            let padX = round(badgeH * 0.24)
            var measured = ceil((badgeText as NSString).size(withAttributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .bold)
            ]).width)
            // Shrink font gently if needed so abbreviated labels like "99k+" always fit without clipping even at 20-28 pt icon sizes
            while measured + padX * 2.0 > maxW && fontSize > 7.0 {
                fontSize -= 0.5
                measured = ceil((badgeText as NSString).size(withAttributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .bold)
                ]).width)
            }
            badgeW = min(max(badgeH, measured + padX * 2.0), maxW)
        }

        let inset = round(iconSide * 0.02)
        let rightX = iconFrame.maxX - inset
        let topY = iconFrame.maxY - inset
        let frame = NSRect(
            x: round(rightX - badgeW),
            y: round(topY - badgeH),
            width: badgeW,
            height: badgeH
        )
        return BadgeLayout(frame: frame, fontSize: fontSize, cornerRadius: badgeH / 2.0)
    }
}

// MARK: - Individual Dock Tile View


// MARK: - Window Cycling on Frontmost App Click (PR #13 · Direct / Homebrew Builds)
//
// Reproduces the native Dock behaviour where clicking the icon of the already-frontmost app
// cycles focus to that app's next window (including windows on other desktops or minimized).
// Shift-click cycles backwards. Runs asynchronously on the serial AX queue with strict timeouts
// and is gated off on Mac App Store / App Sandbox builds.

enum WindowCyclerMath {
    struct WindowCandidate: Equatable {
        let index: Int
        let stableKey: String
        let tieBreaker: UInt
    }

    static func isCycleableWindow(role: String?, subrole: String?) -> Bool {
        guard role == (kAXWindowRole as String) else { return false }
        return subrole == nil
            || subrole == (kAXStandardWindowSubrole as String)
            || subrole == (kAXDialogSubrole as String)
    }

    static func stableKey(title: String?, position: CGPoint, size: CGSize) -> String {
        let cleanTitle = title ?? ""
        return String(format: "%@|%.0f|%.0f|%.0f|%.0f", cleanTitle, position.x, position.y, size.width, size.height)
    }

    /// Returns the indices of `candidates` ordered deterministically by `(stableKey, tieBreaker)`,
    /// avoiding repeated AX IPC calls during sorting and preventing ping-ponging between identical frames.
    static func sortedIndices(for candidates: [WindowCandidate]) -> [Int] {
        candidates.sorted { lhs, rhs in
            if lhs.stableKey != rhs.stableKey {
                return lhs.stableKey < rhs.stableKey
            }
            if lhs.tieBreaker != rhs.tieBreaker {
                return lhs.tieBreaker < rhs.tieBreaker
            }
            return lhs.index < rhs.index
        }.map { $0.index }
    }

    static func nextTargetPosition(count: Int, currentPosition: Int?, reverse: Bool) -> Int? {
        guard count >= 2 else { return nil }
        let step = reverse ? -1 : 1
        let nextPos: Int
        if let current = currentPosition, current >= 0 && current < count {
            nextPos = (current + step + count) % count
            if nextPos == current { return nil }
        } else {
            nextPos = reverse ? (count - 1) : 0
        }
        return nextPos
    }
}

enum WindowCycler {
    private static let maxInspectedWindows = 40
    private static let totalTraversalBudgetSeconds: CFAbsoluteTime = 0.30
    private static let generationLock = NSLock()
    private static var latestGeneration: UInt64 = 0

    private static func nextGeneration() -> UInt64 {
        generationLock.lock()
        defer { generationLock.unlock() }
        latestGeneration &+= 1
        return latestGeneration
    }

    private static func isCurrentGeneration(_ gen: UInt64) -> Bool {
        generationLock.lock()
        defer { generationLock.unlock() }
        return latestGeneration == gen
    }

    /// Returns true if an async window-cycle attempt was scheduled on the serial AX queue;
    /// if cycling does not raise another window (e.g. <2 windows or timeout) AND the app is still
    /// the active non-hidden target for the latest click, `fallbackOnMain` runs on the main thread.
    @discardableResult
    static func cycleWindowsAsync(
        of app: NSRunningApplication,
        reverse: Bool,
        fallbackOnMain: @escaping () -> Void
    ) -> Bool {
        guard app.isActive,
              !app.isHidden,
              !app.isTerminated,
              LiveAppMenuIntrospector.isAccessibilityTrusted else {
            return false
        }

        let pid = app.processIdentifier
        guard pid > 0 else { return false }
        let capturedGen = nextGeneration()

        LiveAppMenuIntrospector.axQueue.async { [weak app] in
            guard Self.isCurrentGeneration(capturedGen),
                  let liveApp = NSRunningApplication(processIdentifier: pid),
                  liveApp.isActive, !liveApp.isHidden, !liveApp.isTerminated else {
                return
            }
            let cycled = Self.cycleWindowsSynchronously(pid: pid, reverse: reverse, generation: capturedGen)
            if !cycled {
                DispatchQueue.main.async {
                    guard Self.isCurrentGeneration(capturedGen),
                          let app = app,
                          app.isActive, !app.isHidden, !app.isTerminated else {
                        return
                    }
                    fallbackOnMain()
                }
            }
        }
        return true
    }

    private static func cycleWindowsSynchronously(pid: pid_t, reverse: Bool, generation: UInt64) -> Bool {
        let deadline = CFAbsoluteTimeGetCurrent() + totalTraversalBudgetSeconds
        let appElem = AXUIElementCreateApplication(pid)
        LiveAppMenuIntrospector.applyTimeout(appElem, seconds: 0.15)

        var windowsRef: CFTypeRef?
        let winErr = AXUIElementCopyAttributeValue(appElem, kAXWindowsAttribute as CFString, &windowsRef)
        guard winErr == .success, let allWindows = windowsRef as? [AXUIElement] else {
            return false
        }

        var cycleable: [AXUIElement] = []
        var candidates: [WindowCyclerMath.WindowCandidate] = []
        cycleable.reserveCapacity(min(allWindows.count, maxInspectedWindows))
        candidates.reserveCapacity(min(allWindows.count, maxInspectedWindows))

        for win in allWindows.prefix(maxInspectedWindows) {
            if !isCurrentGeneration(generation) || CFAbsoluteTimeGetCurrent() >= deadline {
                return false
            }
            LiveAppMenuIntrospector.applyTimeout(win, seconds: 0.10)

            let roleResult = stringAttribute(win, kAXRoleAttribute)
            if roleResult.timedOut { return false }
            let subroleResult = stringAttribute(win, kAXSubroleAttribute)
            if subroleResult.timedOut { return false }

            guard WindowCyclerMath.isCycleableWindow(role: roleResult.value, subrole: subroleResult.value) else {
                continue
            }

            let titleResult = stringAttribute(win, kAXTitleAttribute)
            if titleResult.timedOut { return false }

            var pos = CGPoint.zero
            var posRef: CFTypeRef?
            let posErr = AXUIElementCopyAttributeValue(win, kAXPositionAttribute as CFString, &posRef)
            if posErr == .cannotComplete { return false }
            if posErr == .success, let posRef, CFGetTypeID(posRef) == AXValueGetTypeID() {
                AXValueGetValue(unsafeBitCast(posRef, to: AXValue.self), .cgPoint, &pos)
            }

            var size = CGSize.zero
            var sizeRef: CFTypeRef?
            let sizeErr = AXUIElementCopyAttributeValue(win, kAXSizeAttribute as CFString, &sizeRef)
            if sizeErr == .cannotComplete { return false }
            if sizeErr == .success, let sizeRef, CFGetTypeID(sizeRef) == AXValueGetTypeID() {
                AXValueGetValue(unsafeBitCast(sizeRef, to: AXValue.self), .cgSize, &size)
            }

            let idx = cycleable.count
            cycleable.append(win)
            candidates.append(.init(
                index: idx,
                stableKey: WindowCyclerMath.stableKey(title: titleResult.value, position: pos, size: size),
                tieBreaker: CFHash(win)
            ))
        }

        guard cycleable.count >= 2,
              isCurrentGeneration(generation),
              CFAbsoluteTimeGetCurrent() < deadline else {
            return false
        }

        let orderedIndices = WindowCyclerMath.sortedIndices(for: candidates)
        let ordered = orderedIndices.map { cycleable[$0] }

        let current = focusedWindow(of: appElem)
        let currentPos = current.flatMap { cur in ordered.firstIndex { CFEqual($0, cur) } }
        guard let nextPos = WindowCyclerMath.nextTargetPosition(
            count: ordered.count,
            currentPosition: currentPos,
            reverse: reverse
        ) else {
            return false
        }

        let target = ordered[nextPos]
        if let current, CFEqual(target, current) { return false }

        guard isCurrentGeneration(generation),
              CFAbsoluteTimeGetCurrent() < deadline,
              let liveApp = NSRunningApplication(processIdentifier: pid),
              liveApp.isActive, !liveApp.isHidden, !liveApp.isTerminated else {
            return false
        }

        LiveAppMenuIntrospector.applyTimeout(target, seconds: 0.15)
        if boolAttribute(target, kAXMinimizedAttribute) == true {
            let unminErr = AXUIElementSetAttributeValue(target, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            if unminErr != .success {
                return false
            }
        }
        let didRaise = AXUIElementPerformAction(target, kAXRaiseAction as CFString) == .success
        _ = AXUIElementSetAttributeValue(target, kAXMainAttribute as CFString, kCFBooleanTrue)
        let didFocus = AXUIElementSetAttributeValue(target, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
        return didRaise || didFocus
    }

    private static func focusedWindow(of appElem: AXUIElement) -> AXUIElement? {
        for attr in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            var ref: CFTypeRef?
            if AXUIElementCopyAttributeValue(appElem, attr as CFString, &ref) == .success,
               let elem = LiveAppMenuIntrospector.asAXElement(ref) {
                return elem
            }
        }
        return nil
    }

    private static func stringAttribute(_ elem: AXUIElement, _ attr: String) -> (value: String?, timedOut: Bool) {
        var ref: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(elem, attr as CFString, &ref)
        if err == .cannotComplete {
            return (nil, true)
        }
        guard err == .success else { return (nil, false) }
        return (ref as? String, false)
    }

    private static func boolAttribute(_ elem: AXUIElement, _ attr: String) -> Bool? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(elem, attr as CFString, &ref) == .success else { return nil }
        return (ref as? NSNumber)?.boolValue
    }
}

final class DockTileView: NSView {
    private(set) var item: DockItem
    private let iconSize: CGFloat
    private let tilePadX: CGFloat
    private let imageView = NSImageView()
    private let dotLayer = CALayer()
    private let badgeLayer = CALayer()
    private let badgeTextLayer = CATextLayer()
    private var lastBadgeText: String?
    private var lastBadgeFontSize: CGFloat = 0
    private var lastBadgeScale: CGFloat = 0
    private var lastBadgeTextHeight: CGFloat = 0
    private static let clickBounceAnimKey = "clickBounce"
    private static let launchBounceAnimKey = "launchBounce"
    private static let launchBounceSettleAnimKey = "launchBounceSettle"

    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private(set) var cachedLaunchIdentity: DockLaunchBounceMath.LaunchIdentity?
    private var activeLaunchBounceToken: UInt64?
    private var activeLaunchBounceEdge: DockScreenEdge = .bottom
    private var activeLaunchBounceAmplitude: CGFloat = 0
    private var activeLaunchBounceKeyPath: String = "transform.translation.y"
    private var settleDeadlineMonotonic: TimeInterval = 0
    private var settlePeakAmplitude: CGFloat = 0

    var isLaunchBouncing: Bool { activeLaunchBounceToken != nil }
    var isLaunchBounceSettling: Bool {
        settlePeakAmplitude > 0 && ProcessInfo.processInfo.systemUptime < settleDeadlineMonotonic
    }
    var currentLaunchBounceAmplitude: CGFloat {
        isLaunchBouncing ? activeLaunchBounceAmplitude : (isLaunchBounceSettling ? settlePeakAmplitude : 0)
    }

    private static func launchIdentity(for kind: DockItemKind) -> DockLaunchBounceMath.LaunchIdentity? {
        guard case .application(let bid, let url) = kind else { return nil }
        return DockLaunchBounceMath.LaunchIdentity(bundleID: bid, url: url)
    }

    init(item: DockItem, iconSize: CGFloat, tilePadX: CGFloat = 2.5) {
        self.item = item
        self.cachedLaunchIdentity = Self.launchIdentity(for: item.kind)
        self.iconSize = iconSize
        self.tilePadX = tilePadX
        let width = iconSize + tilePadX * 2
        let height = iconSize + 14
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))

        wantsLayer = true
        layer?.masksToBounds = false

        imageView.image = item.icon
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.isEditable = false
        // Critical on macOS: NSImageView registers NSFilenamesPboardType by default with isEditable=false,
        // which causes CoreDrag to hit-test imageView first and reject Finder file drags with NSDragOperationNone.
        imageView.unregisterDraggedTypes()
        imageView.setAccessibilityElement(false)
        imageView.frame = NSRect(x: tilePadX, y: 9, width: iconSize, height: iconSize)
        addSubview(imageView)

        dotLayer.bounds = CGRect(x: 0, y: 0, width: 4.5, height: 4.5)
        dotLayer.position = CGPoint(x: width / 2, y: 3.5)
        dotLayer.cornerRadius = 2.25
        updateRunningDot()
        layer?.addSublayer(dotLayer)

        configureBadgeLayers()
        layer?.addSublayer(badgeLayer)
        updateBadge(forIconFrame: imageView.frame)

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        updateAccessibilityAttributes()

        registerForDraggedTypes([
            .fileURL,
            NSPasteboard.PasteboardType("NSFilenamesPboardType")
        ])
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = superview != nil ? convert(point, from: superview) : point
        return bounds.contains(localPoint) ? self : nil
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Updates running/frontmost state, notification badge, or Trash icon in-place without tearing down animations or hover tracking.
    func update(item newItem: DockItem) {
        let oldKind = self.item.kind
        let oldBadge = self.item.badgeLabel
        self.item = newItem
        if oldKind != newItem.kind {
            cachedLaunchIdentity = Self.launchIdentity(for: newItem.kind)
            imageView.image = newItem.icon
        }
        updateRunningDot()
        if oldBadge != newItem.badgeLabel {
            updateBadge(forIconFrame: imageView.frame)
        }
        updateAccessibilityAttributes()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        badgeLayer.contentsScale = scale
        badgeTextLayer.contentsScale = scale
    }

    private func configureBadgeLayers() {
        let scale = NSScreen.main?.backingScaleFactor ?? 2.0
        badgeLayer.backgroundColor = NSColor(srgbRed: 1.0, green: 0.231, blue: 0.188, alpha: 1.0).cgColor
        badgeLayer.borderWidth = 0.5
        badgeLayer.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor
        badgeLayer.shadowColor = NSColor.black.cgColor
        badgeLayer.shadowOpacity = 0.34
        badgeLayer.shadowRadius = 2.0
        badgeLayer.shadowOffset = CGSize(width: 0, height: -1.0)
        badgeLayer.contentsScale = scale
        badgeLayer.zPosition = 5
        badgeLayer.isHidden = true

        badgeTextLayer.alignmentMode = .center
        badgeTextLayer.truncationMode = .end
        badgeTextLayer.isWrapped = false
        badgeTextLayer.contentsScale = scale
        badgeLayer.addSublayer(badgeTextLayer)
    }

    private func updateBadge(forIconFrame iconFrame: NSRect) {
        guard let badge = item.badgeLabel, !badge.isEmpty else {
            badgeLayer.isHidden = true
            lastBadgeText = nil
            return
        }
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let layout = DockBadgeLayoutMath.badgeLayout(forIconFrame: iconFrame, badgeText: badge)

        badgeLayer.isHidden = false
        if lastBadgeText != badge || abs(lastBadgeFontSize - layout.fontSize) > 0.05 || abs(lastBadgeScale - scale) > 0.05 {
            let font = NSFont.monospacedDigitSystemFont(ofSize: layout.fontSize, weight: .bold)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.white
            ]
            let attrStr = NSAttributedString(string: badge, attributes: attrs)
            let textSize = attrStr.size()
            badgeLayer.contentsScale = scale
            badgeTextLayer.contentsScale = scale
            badgeTextLayer.string = attrStr
            lastBadgeText = badge
            lastBadgeFontSize = layout.fontSize
            lastBadgeScale = scale
            lastBadgeTextHeight = ceil(textSize.height)
        }

        if badgeLayer.frame != layout.frame {
            badgeLayer.frame = layout.frame
        }
        if badgeLayer.cornerRadius != layout.cornerRadius {
            badgeLayer.cornerRadius = layout.cornerRadius
        }
        let textY = round((layout.frame.height - lastBadgeTextHeight) / 2.0)
        let textFrame = CGRect(x: 0, y: textY, width: layout.frame.width, height: lastBadgeTextHeight)
        if badgeTextLayer.frame != textFrame {
            badgeTextLayer.frame = textFrame
        }
    }

    private func updateAccessibilityAttributes() {
        setAccessibilityLabel(item.label)
        var parts: [String] = []
        if item.isRunning {
            parts.append(L10n.runningAccessibilityState)
        }
        if let badge = item.badgeLabel, !badge.isEmpty {
            parts.append(L10n.notificationBadgeAccessibilityValue(badge))
        }
        setAccessibilityValue(parts.isEmpty ? nil : parts.joined(separator: ", "))
    }

    override func accessibilityPerformPress() -> Bool {
        activateItem(withModifiers: [])
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    func updateRunningDot() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if item.isRunning {
            dotLayer.isHidden = false
            dotLayer.backgroundColor = DockThemePalette.current.runningDotColor(isFrontmost: item.isFrontmost).cgColor
        } else {
            dotLayer.isHidden = true
        }
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        (window as? DockBarPanel)?.handlePointerInWindow(event.locationInWindow)
    }

    override func mouseMoved(with event: NSEvent) {
        (window as? DockBarPanel)?.handlePointerInWindow(event.locationInWindow)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        if let barPanel = window as? DockBarPanel {
            let winPt = barPanel.convertPoint(fromScreen: NSEvent.mouseLocation)
            barPanel.handlePointerInWindow(winPt)
        }
    }

    func resetHoverVisuals() {
        isHovered = false
        let edge = (window as? DockBarPanel)?.currentEdge ?? .bottom
        let span = iconSize + tilePadX * 2
        applyWaveState(
            slotOriginX: edge.isVertical ? frame.origin.y : frame.origin.x,
            slotWidth: span,
            magIconSize: iconSize,
            liftY: 0,
            edge: edge,
            rightBarMaxX: (window as? DockBarPanel)?.currentBarRightEdgeX ?? (iconSize + 16)
        )
    }

    var liveIconFrameInSuperview: NSRect {
        NSRect(
            x: frame.origin.x + imageView.frame.origin.x,
            y: frame.origin.y + imageView.frame.origin.y,
            width: imageView.frame.width,
            height: imageView.frame.height
        )
    }

    /// Live visually presented icon rect in `itemsContainer`/`slidingContainer` coordinates,
    /// incorporating the active GPU bounce or settle presentation transform so mid-air clicks
    /// hit the animated icon while transparent headroom remains strictly click-through.
    var livePresentedIconFrameInSuperview: NSRect {
        let base = liveIconFrameInSuperview
        let maxAmp = currentLaunchBounceAmplitude
        guard maxAmp > 0, let pres = imageView.layer?.presentation() else {
            return base
        }
        return DockLaunchBounceMath.presentationTranslatedRect(
            baseRect: base,
            translationX: pres.transform.m41,
            translationY: pres.transform.m42,
            maxAmplitude: maxAmp
        )
    }

    /// Updates tile & icon geometry directly on the GPU compositor with implicit CoreAnimation disabled (0 ms latency).
    func applyWaveState(
        slotOriginX: CGFloat,
        slotWidth: CGFloat,
        magIconSize: CGFloat,
        liftY: CGFloat,
        edge: DockScreenEdge = .bottom,
        rightBarMaxX: CGFloat = 0
    ) {
        let targetFrame: NSRect
        let targetIconFrame: NSRect
        let dotPos: CGPoint

        switch edge {
        case .bottom:
            targetFrame = NSRect(
                x: slotOriginX,
                y: 1,
                width: slotWidth,
                height: magIconSize + liftY + 14
            )
            targetIconFrame = NSRect(
                x: (slotWidth - magIconSize) / 2.0,
                y: 9 + liftY,
                width: magIconSize,
                height: magIconSize
            )
            dotPos = CGPoint(x: slotWidth / 2.0, y: 3.5)

        case .left:
            targetFrame = NSRect(
                x: 1,
                y: slotOriginX,
                width: magIconSize + liftY + 14,
                height: slotWidth
            )
            targetIconFrame = NSRect(
                x: 9 + liftY,
                y: (slotWidth - magIconSize) / 2.0,
                width: magIconSize,
                height: magIconSize
            )
            dotPos = CGPoint(x: 3.5, y: slotWidth / 2.0)

        case .right:
            let tileW = magIconSize + liftY + 14
            targetFrame = NSRect(
                x: rightBarMaxX - 1 - tileW,
                y: slotOriginX,
                width: tileW,
                height: slotWidth
            )
            targetIconFrame = NSRect(
                x: 5,
                y: (slotWidth - magIconSize) / 2.0,
                width: magIconSize,
                height: magIconSize
            )
            dotPos = CGPoint(x: tileW - 3.5, y: slotWidth / 2.0)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if frame != targetFrame {
            frame = targetFrame
        }
        if imageView.frame != targetIconFrame {
            imageView.frame = targetIconFrame
        }
        dotLayer.position = dotPos
        if item.badgeLabel != nil {
            updateBadge(forIconFrame: targetIconFrame)
        } else if !badgeLayer.isHidden {
            badgeLayer.isHidden = true
        }
        CATransaction.commit()
    }

    @discardableResult
    func applyLaunchBounce(
        bounce: DockLaunchBounceCoordinator.ActiveBounce?,
        edge: DockScreenEdge,
        isEnabled: Bool,
        reduceMotion: Bool,
        now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> (isBouncing: Bool, amplitude: CGFloat, remainingSettleDuration: TimeInterval, remainingSettleAmplitude: CGFloat) {
        if reduceMotion {
            cancelAllBounceAnimationsImmediately()
            return (false, 0, 0, 0)
        }
        if !isEnabled {
            cancelLaunchBounceAnimationsImmediately()
            return (false, 0, 0, 0)
        }
        if let bounce,
           let spec = DockLaunchBounceMath.bounceSpec(
               edge: edge,
               iconSize: iconSize,
               isEnabled: isEnabled,
               reduceMotion: reduceMotion
           ) {
            if activeLaunchBounceToken == bounce.token,
               activeLaunchBounceEdge == edge,
               abs(activeLaunchBounceAmplitude - spec.amplitude) < 0.01,
               imageView.layer?.animation(forKey: Self.launchBounceAnimKey) != nil {
                return (true, spec.amplitude, 0, 0)
            }
            activeLaunchBounceToken = bounce.token
            activeLaunchBounceEdge = edge
            activeLaunchBounceAmplitude = spec.amplitude
            activeLaunchBounceKeyPath = spec.keyPath
            settleDeadlineMonotonic = 0
            settlePeakAmplitude = 0

            imageView.layer?.removeAnimation(forKey: Self.clickBounceAnimKey)
            badgeLayer.removeAnimation(forKey: Self.clickBounceAnimKey)
            imageView.layer?.removeAnimation(forKey: Self.launchBounceSettleAnimKey)
            badgeLayer.removeAnimation(forKey: Self.launchBounceSettleAnimKey)

            imageView.layer?.add(
                DockLaunchBounceMath.makeKeyframeAnimation(spec: spec, startedAtMonotonic: bounce.startedAtMonotonic, now: now),
                forKey: Self.launchBounceAnimKey
            )
            badgeLayer.add(
                DockLaunchBounceMath.makeKeyframeAnimation(spec: spec, startedAtMonotonic: bounce.startedAtMonotonic, now: now),
                forKey: Self.launchBounceAnimKey
            )
            return (true, spec.amplitude, 0, 0)
        }

        if activeLaunchBounceToken != nil {
            stopLaunchBounce(animated: true, now: now)
        }
        if let rem = remainingSettleRequirement(now: now) {
            return (false, 0, rem.duration, rem.amplitude)
        }
        return (false, 0, 0, 0)
    }

    func remainingSettleRequirement(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> (duration: TimeInterval, amplitude: CGFloat)? {
        guard settlePeakAmplitude > 0 else { return nil }
        let remaining = settleDeadlineMonotonic - now
        if remaining > 0.005,
           imageView.layer?.animation(forKey: Self.launchBounceSettleAnimKey) != nil {
            return (remaining, settlePeakAmplitude)
        }
        settleDeadlineMonotonic = 0
        settlePeakAmplitude = 0
        return nil
    }

    func hasBounceAnimation(forKey key: String) -> (icon: Bool, badge: Bool) {
        (imageView.layer?.animation(forKey: key) != nil, badgeLayer.animation(forKey: key) != nil)
    }

    func installBounceAnimationForTesting(_ anim: CAAnimation, forKey key: String) {
        imageView.layer?.add(anim, forKey: key)
        badgeLayer.add(anim, forKey: key)
    }

    /// Cancels only launch-bounce and settle animations while leaving normal click tap feedback intact
    /// (used when the user turns off "Animate opening applications" so clicks on already-running apps stay crisp).
    func cancelLaunchBounceAnimationsImmediately() {
        activeLaunchBounceToken = nil
        activeLaunchBounceAmplitude = 0
        settleDeadlineMonotonic = 0
        settlePeakAmplitude = 0
        imageView.layer?.removeAnimation(forKey: Self.launchBounceAnimKey)
        badgeLayer.removeAnimation(forKey: Self.launchBounceAnimKey)
        imageView.layer?.removeAnimation(forKey: Self.launchBounceSettleAnimKey)
        badgeLayer.removeAnimation(forKey: Self.launchBounceSettleAnimKey)
    }

    func cancelAllBounceAnimationsImmediately() {
        cancelLaunchBounceAnimationsImmediately()
        imageView.layer?.removeAnimation(forKey: Self.clickBounceAnimKey)
        badgeLayer.removeAnimation(forKey: Self.clickBounceAnimKey)
    }

    @discardableResult
    func stopLaunchBounce(animated: Bool, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard animated else {
            let hadAny = (activeLaunchBounceToken != nil) || (settlePeakAmplitude > 0)
            cancelAllBounceAnimationsImmediately()
            return hadAny
        }
        guard activeLaunchBounceToken != nil else { return false }
        let keyPath = activeLaunchBounceKeyPath
        let maxAmp = max(activeLaunchBounceAmplitude, 1.0)
        let rawOffset: CGFloat
        if let pres = imageView.layer?.presentation() {
            rawOffset = (keyPath == "transform.translation.x") ? pres.transform.m41 : pres.transform.m42
        } else {
            rawOffset = 0
        }

        activeLaunchBounceToken = nil
        activeLaunchBounceAmplitude = 0
        imageView.layer?.removeAnimation(forKey: Self.launchBounceAnimKey)
        badgeLayer.removeAnimation(forKey: Self.launchBounceAnimKey)
        imageView.layer?.removeAnimation(forKey: Self.launchBounceSettleAnimKey)
        badgeLayer.removeAnimation(forKey: Self.launchBounceSettleAnimKey)

        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
           rawOffset.isFinite,
           abs(rawOffset) > 0.5 {
            let clamped = min(max(rawOffset, -maxAmp), maxAmp)
            settlePeakAmplitude = max(abs(clamped), maxAmp)
            settleDeadlineMonotonic = now + DockLaunchBounceMath.settleDuration + DockLaunchBounceMath.headroomCollapseGrace
            imageView.layer?.add(
                DockLaunchBounceMath.makeSettleAnimation(keyPath: keyPath, fromOffset: clamped),
                forKey: Self.launchBounceSettleAnimKey
            )
            badgeLayer.add(
                DockLaunchBounceMath.makeSettleAnimation(keyPath: keyPath, fromOffset: clamped),
                forKey: Self.launchBounceSettleAnimKey
            )
            return true
        }
        settleDeadlineMonotonic = 0
        settlePeakAmplitude = 0
        return false
    }

    private func animateClickBounce() {
        guard !isLaunchBouncing,
              !isLaunchBounceSettling,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let layer = imageView.layer else { return }
        let edge = (window as? DockBarPanel)?.currentEdge ?? .bottom
        let keyPath = edge.isVertical ? "transform.translation.x" : "transform.translation.y"
        let delta: CGFloat = (edge == .right) ? -7.0 : 7.0
        let bounce = CABasicAnimation(keyPath: keyPath)
        bounce.fromValue = 0.0
        bounce.toValue = delta
        bounce.duration = 0.075
        bounce.autoreverses = true
        bounce.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(bounce, forKey: Self.clickBounceAnimKey)
        badgeLayer.add(bounce, forKey: Self.clickBounceAnimKey)
    }

    override func mouseDown(with event: NSEvent) {
        (window as? DockBarPanel)?.cancelPendingRootFolderHover()
        DockContextMenuController.shared.cancelPending()
        WindowPreviewController.shared.dismiss(animated: false)
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
            return
        }
        if FolderStackController.shared.isVisible {
            let barPanel = window as? DockBarPanel
            let isSameFolderTile: Bool
            if case .directoryOrFile(let url, let isDir, _) = item.kind, isDir {
                isSameFolderTile = FolderStackController.shared.isPresented(for: url, on: barPanel)
            } else {
                isSameFolderTile = false
            }
            if !isSameFolderTile {
                FolderStackController.shared.dismiss(animated: false)
            }
        }
        HoverBubbleController.shared.hide()
        activateItem(withModifiers: event.modifierFlags, allowTapFeedback: true)
    }

    override func rightMouseDown(with event: NSEvent) {
        (window as? DockBarPanel)?.cancelPendingRootFolderHover()
        DockContextMenuController.shared.cancelPending()
        HoverBubbleController.shared.hide()
        WindowPreviewController.shared.dismiss(animated: false)
        FolderStackController.shared.dismiss(animated: false)
        let barPanel = window as? DockBarPanel

        let runningApp: NSRunningApplication?
        let includeFileActions: Bool
        switch item.kind {
        case .finder:
            runningApp = DockModelReader.resolveRunningApplication(for: item)
            includeFileActions = false
        case .application:
            runningApp = DockModelReader.resolveRunningApplication(for: item)
            includeFileActions = true
        case .directoryOrFile, .trash, .separator, .spacer:
            runningApp = nil
            includeFileActions = false
        }

        if let barPanel,
           let runningApp,
           DockContextMenuController.shared.isEligibleForAsyncIntrospection(kind: item.kind, runningApp: runningApp) {
            DockContextMenuController.shared.fetchAndPresent(
                for: self,
                barPanel: barPanel,
                runningApp: runningApp,
                appName: item.label,
                includeFileActions: includeFileActions
            ) { [weak self] snapshot, liveRunningApp in
                guard let self else { return NSMenu() }
                return self.buildContextMenu(appSnapshot: snapshot, preResolvedRunningApp: .some(liveRunningApp))
            }
            return
        }

        barPanel?.isContextMenuOpen = true
        defer { barPanel?.isContextMenuOpen = false }
        let menu = buildContextMenu(appSnapshot: nil, preResolvedRunningApp: .some(runningApp))
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    // MARK: - Actions

    private func activateItem(withModifiers flags: NSEvent.ModifierFlags, allowTapFeedback: Bool = false) {
        let cleanMods = flags
            .intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])

        switch item.kind {
        case .finder:
            if allowTapFeedback { animateClickBounce() }
            openFinder(withModifiers: cleanMods)

        case .application(let bundleID, let url):
            let isExplicitRunningInstance = item.id.hasPrefix("running-")
            let running = DockModelReader.resolveRunningApplication(for: item)
            let expectedLaunchDate = running?.launchDate
            // If an explicit unpinned running instance (`running-<pid>-...`) has already terminated or had
            // its PID recycled, abort cleanly instead of relaunching or activating a sibling instance.
            if isExplicitRunningInstance && running == nil {
                MultiScreenController.shared.refreshAll(forceLayout: false)
                return
            }

            let isAnimateOpeningEnabled = DockSettings.shared.animateOpeningApplications
            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let willLaunchBounce = DockLaunchBounceMath.shouldStartLaunchBounce(
                kind: item.kind,
                isAlreadyRunning: running != nil,
                modifiers: cleanMods,
                isEnabled: isAnimateOpeningEnabled,
                reduceMotion: reduceMotion
            )
            let isNonRunningAppLaunch = (running == nil) && !cleanMods.contains(.command) && !cleanMods.contains(.control)
            if allowTapFeedback && DockLaunchBounceMath.shouldRunTapClickBounce(
                willStartLaunchBounce: willLaunchBounce,
                isNonRunningAppLaunch: isNonRunningAppLaunch,
                isAnimateOpeningEnabled: isAnimateOpeningEnabled,
                reduceMotion: reduceMotion
            ) {
                animateClickBounce()
            }

            let performStandardClick = { [weak running] in
                let action = DockLayoutMath.planApplicationClick(
                    plistURL: url,
                    runningBundleURL: running?.bundleURL,
                    isRunning: running != nil,
                    isActive: running?.isActive ?? false,
                    isHidden: running?.isHidden ?? false,
                    modifiers: cleanMods
                )

                switch action {
                case .revealInFinder(let targetURL):
                    NSWorkspace.shared.activateFileViewerSelecting([targetURL])

                case .hideRunningApp:
                    running?.hide()

                case .reopenAndActivate(let targetURL, let unhideFirst, let hidesOthers):
                    if let running {
                        switch DockModelReader.resolveInstanceState(for: running, expectedLaunchDate: expectedLaunchDate) {
                        case .unavailable:
                            // Process vanished or PID was recycled between resolution and click dispatch:
                            // abort cleanly rather than silently opening a sibling instance or relaunching.
                            MultiScreenController.shared.refreshAll(forceLayout: false)
                            return
                        case .ambiguous:
                            if unhideFirst {
                                running.unhide()
                            }
                            let activated: Bool
                            if #available(macOS 14.0, *) {
                                NSApp.yieldActivation(to: running)
                                activated = running.activate()
                            } else {
                                activated = running.activate(options: [.activateIgnoringOtherApps])
                            }
                            if activated && hidesOthers {
                                for other in NSWorkspace.shared.runningApplications
                                where other.activationPolicy == .regular && other != running && !other.isTerminated {
                                    other.hide()
                                }
                            }
                            return
                        case .unique:
                            break
                        }
                    } else if isExplicitRunningInstance {
                        MultiScreenController.shared.refreshAll(forceLayout: false)
                        return
                    }
                    if unhideFirst {
                        running?.unhide()
                    }
                    let launchBounceToken: UInt64?
                    if willLaunchBounce && running == nil {
                        launchBounceToken = DockLaunchBounceCoordinator.shared.beginLaunch(
                            bundleID: bundleID,
                            url: targetURL
                        )
                    } else {
                        launchBounceToken = nil
                    }
                    // Always route through LaunchServices (`openApplication`) with `createsNewApplicationInstance = false`
                    // rather than bare `NSRunningApplication.activate()`:
                    // 1) Sends `kAEReopenApplication` ('rapp') so apps that are running with closed (⌘W) or
                    //    minimized (⌘M) windows reopen/deminiaturize their window just like Apple's native Dock.
                    // 2) Grants full WindowServer foreground handoff from a `.nonactivatingPanel` LSUIElement on
                    //    macOS 14+, where cooperative `running.activate()` silently fails to unhide/foreground.
                    let config = NSWorkspace.OpenConfiguration()
                    config.activates = true
                    config.createsNewApplicationInstance = false
                    config.hidesOthers = hidesOthers
                    NSWorkspace.shared.openApplication(at: targetURL, configuration: config) { [weak running] launchedApp, err in
                        DispatchQueue.main.async {
                            if let token = launchBounceToken {
                                DockLaunchBounceCoordinator.shared.handleOpenCompletion(
                                    token: token,
                                    errorPresent: err != nil,
                                    runningPID: launchedApp?.processIdentifier,
                                    isFinishedLaunching: launchedApp?.isFinishedLaunching,
                                    isActive: launchedApp?.isActive,
                                    isTerminated: launchedApp?.isTerminated
                                )
                            }
                            guard err != nil else { return }
                            if let running = running, !running.isTerminated {
                                running.unhide()
                                _ = running.activate(options: [.activateAllWindows])
                            } else if !FileManager.default.fileExists(atPath: url.path) {
                                DockModelReader.shared.reloadPlistCache()
                                MultiScreenController.shared.refreshAll(forceLayout: true)
                            }
                        }
                    }
                }
            }

            // Clicking the already-frontmost app cycles to its next window; Shift-click cycles backwards.
            if let running, cleanMods.isSubset(of: [.shift]),
               WindowCycler.cycleWindowsAsync(
                   of: running,
                   reverse: cleanMods.contains(.shift),
                   fallbackOnMain: performStandardClick
               ) {
                return
            }
            performStandardClick()

        case .directoryOrFile(let url, let isDir, let stackCfg):
            if allowTapFeedback { animateClickBounce() }
            if cleanMods.contains(.command) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } else if isDir && !cleanMods.contains(.option) {
                presentFolderStack(url: url, stackConfig: stackCfg)
            } else {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                NSWorkspace.shared.open(url, configuration: config, completionHandler: nil)
            }

        case .trash:
            if allowTapFeedback { animateClickBounce() }
            openTrash()

        case .separator, .spacer:
            break
        }
    }

    private func openFinder(withModifiers cleanMods: NSEvent.ModifierFlags = []) {
        let finderApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
        if let finderApp = finderApp, finderApp.isActive && !finderApp.isHidden && cleanMods.contains(.option) {
            finderApp.hide()
            return
        }
        let performStandardFinderOpen = {
            if finderApp?.isHidden == true {
                finderApp?.unhide()
            }
            let finderURL = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            config.createsNewApplicationInstance = false
            config.hidesOthers = cleanMods.contains(.option)
            NSWorkspace.shared.openApplication(at: finderURL, configuration: config, completionHandler: nil)
        }
        if let finderApp, cleanMods.isSubset(of: [.shift]),
           WindowCycler.cycleWindowsAsync(
               of: finderApp,
               reverse: cleanMods.contains(.shift),
               fallbackOnMain: performStandardFinderOpen
           ) {
            return
        }
        performStandardFinderOpen()
    }

    private func openTrash() {
        if let trashURL = FileManager.default.urls(for: .trashDirectory, in: .userDomainMask).first {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.open(trashURL, configuration: config, completionHandler: nil)
        }
    }

    // MARK: - Context Menu

    private func buildContextMenu(
        appSnapshot: DockContextMenuSnapshot? = nil,
        preResolvedRunningApp: NSRunningApplication?? = nil
    ) -> NSMenu {
        let menu = NSMenu(title: item.label)
        menu.autoenablesItems = false

        let isSandboxed = DockSettings.effectiveIsSandboxed
        switch item.kind {
        case .finder:
            let finderApp: NSRunningApplication?
            if let pre = preResolvedRunningApp {
                finderApp = pre.flatMap { $0.isTerminated ? nil : $0 }
            } else {
                finderApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
            }
            if let snapshot = appSnapshot,
               let finderApp,
               DockContextMenuController.shared.populateAppSpecificSections(
                   into: menu,
                   snapshot: snapshot,
                   runningApp: finderApp,
                   appName: "Finder"
               ) {
                menu.addItem(.separator())
            }
            if !isSandboxed {
                let newWin = NSMenuItem(title: L10n.newFinderWindow, action: #selector(ctxNewFinderWindow), keyEquivalent: "")
                newWin.target = self
                menu.addItem(newWin)
            } else {
                let openItem = NSMenuItem(title: L10n.openApp("Finder"), action: #selector(ctxOpenPrimary), keyEquivalent: "")
                openItem.target = self
                menu.addItem(openItem)
            }

        case .application(let bundleID, let url):
            // Reuse the pre-resolved NSRunningApplication from rightMouseDown (even when nil) so we never
            // invoke findRunningApplication twice on the main thread.
            let running: NSRunningApplication?
            if let pre = preResolvedRunningApp {
                running = pre.flatMap { $0.isTerminated ? nil : $0 }
            } else {
                running = DockModelReader.findRunningApplication(bundleID: bundleID, url: url)
            }
            if let snapshot = appSnapshot,
               let running,
               DockContextMenuController.shared.populateAppSpecificSections(
                   into: menu,
                   snapshot: snapshot,
                   runningApp: running,
                   appName: item.label
               ) {
                menu.addItem(.separator())
            }

            let openItem = NSMenuItem(title: item.isRunning ? L10n.showApp(item.label) : L10n.openApp(item.label), action: #selector(ctxOpenPrimary), keyEquivalent: "")
            openItem.target = self
            menu.addItem(openItem)

            let reveal = NSMenuItem(title: L10n.showInFinder, action: #selector(ctxRevealInFinder), keyEquivalent: "")
            reveal.representedObject = url
            reveal.target = self
            menu.addItem(reveal)

            if let running {
                menu.addItem(.separator())
                let hideItem = NSMenuItem(title: running.isHidden ? L10n.showSingle : L10n.hideSingle, action: #selector(ctxToggleHideApp(_:)), keyEquivalent: "")
                hideItem.representedObject = running
                hideItem.target = self
                menu.addItem(hideItem)

                if !isSandboxed {
                    let quitItem = NSMenuItem(title: L10n.quitTargetApp(item.label), action: #selector(ctxQuitApp(_:)), keyEquivalent: "")
                    quitItem.representedObject = running
                    quitItem.target = self
                    menu.addItem(quitItem)
                }
            }

        case .directoryOrFile(let url, let isDir, _):
            if isDir {
                let stackItem = NSMenuItem(title: L10n.openFolderStack, action: #selector(ctxOpenFolderStack), keyEquivalent: "")
                stackItem.target = self
                menu.addItem(stackItem)

                let openFinderItem = NSMenuItem(title: L10n.openInFinder, action: #selector(ctxOpenDirectoryInFinder(_:)), keyEquivalent: "")
                openFinderItem.representedObject = url
                openFinderItem.target = self
                menu.addItem(openFinderItem)

                let reveal = NSMenuItem(title: L10n.showContainerInFinder, action: #selector(ctxRevealInFinder), keyEquivalent: "")
                reveal.representedObject = url
                reveal.target = self
                menu.addItem(reveal)

                menu.addItem(.separator())
                let styleSubmenu = NSMenu()
                let styleChoices: [(String, FolderStackStylePreference)] = [
                    (L10n.stackStyleDockDefault, .dockDefault),
                    (L10n.stackStyleFan, .fan),
                    (L10n.stackStyleGrid, .grid),
                    (L10n.stackStyleList, .list)
                ]
                for (title, pref) in styleChoices {
                    let sItem = NSMenuItem(title: title, action: #selector(ctxSelectFolderStackStyle(_:)), keyEquivalent: "")
                    sItem.target = self
                    sItem.representedObject = pref.rawValue
                    sItem.state = (DockSettings.shared.folderStackStyle == pref) ? .on : .off
                    styleSubmenu.addItem(sItem)
                }
                styleSubmenu.addItem(.separator())
                let hoverRootItem = NSMenuItem(title: L10n.stackHoverOpensRoot, action: #selector(ctxToggleHoverOpensFolderStacks), keyEquivalent: "")
                hoverRootItem.target = self
                hoverRootItem.state = DockSettings.shared.hoverOpensFolderStacks ? .on : .off
                styleSubmenu.addItem(hoverRootItem)
                let styleParent = NSMenuItem(title: L10n.stackStyleMenu, action: nil, keyEquivalent: "")
                styleParent.submenu = styleSubmenu
                menu.addItem(styleParent)
            } else {
                let openItem = NSMenuItem(title: L10n.openGeneric, action: #selector(ctxOpenPrimary), keyEquivalent: "")
                openItem.target = self
                menu.addItem(openItem)

                let reveal = NSMenuItem(title: L10n.showContainerInFinder, action: #selector(ctxRevealInFinder), keyEquivalent: "")
                reveal.representedObject = url
                reveal.target = self
                menu.addItem(reveal)
            }

        case .trash(let isFull):
            let openItem = NSMenuItem(title: L10n.openTrash, action: #selector(ctxOpenPrimary), keyEquivalent: "")
            openItem.target = self
            menu.addItem(openItem)

            if !isSandboxed {
                let emptyItem = NSMenuItem(title: L10n.emptyTrash, action: #selector(ctxEmptyTrash), keyEquivalent: "")
                emptyItem.target = self
                emptyItem.isEnabled = isFull
                menu.addItem(emptyItem)
            }

        case .separator, .spacer:
            break
        }

        if let settingsMenu = AppDelegate.shared?.buildFreshSettingsMenu(includeShortcuts: false) {
            menu.addItem(.separator())
            let subItem = NSMenuItem(title: L10n.dockSettingsSubmenu, action: nil, keyEquivalent: "")
            subItem.submenu = settingsMenu
            menu.addItem(subItem)
        }

        return menu
    }

    private func presentFolderStack(url: URL, stackConfig: DockFolderStackConfig?) {
        guard let barPanel = window as? DockBarPanel else {
            FolderStackController.shared.openInFinder(url)
            return
        }
        let rectInWin = convert(bounds, to: nil)
        let anchorScreenRect = barPanel.convertToScreen(rectInWin)
        FolderStackController.shared.toggleOrPresent(
            folderURL: url,
            title: item.label,
            dockConfig: stackConfig,
            anchorScreenRect: anchorScreenRect,
            on: barPanel.assignedScreen ?? barPanel.screen,
            barPanel: barPanel
        )
    }

    @objc private func ctxOpenPrimary() {
        activateItem(withModifiers: [])
    }

    @objc private func ctxOpenFolderStack() {
        if case .directoryOrFile(let url, let isDir, let stackCfg) = item.kind, isDir {
            presentFolderStack(url: url, stackConfig: stackCfg)
        }
    }

    @objc private func ctxOpenDirectoryInFinder(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL {
            FolderStackController.shared.openInFinder(url)
        }
    }

    @objc private func ctxSelectFolderStackStyle(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let pref = FolderStackStylePreference(rawValue: raw) {
            DockSettings.shared.folderStackStyle = pref
        }
    }

    @objc private func ctxToggleHoverOpensFolderStacks() {
        DockSettings.shared.hoverOpensFolderStacks.toggle()
    }

    @objc private func ctxNewFinderWindow() {
        let script = "tell application \"Finder\" to make new Finder window to home\ntell application \"Finder\" to activate"
        if let ascript = NSAppleScript(source: script) {
            var err: NSDictionary?
            ascript.executeAndReturnError(&err)
        }
    }

    @objc private func ctxRevealInFinder(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    @objc private func ctxToggleHideApp(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? NSRunningApplication else { return }
        let state = DockModelReader.resolveInstanceState(for: app, expectedLaunchDate: app.launchDate)
        switch state {
        case .unavailable:
            MultiScreenController.shared.refreshAll(forceLayout: false)
            return
        case .ambiguous:
            if app.isHidden {
                app.unhide()
                if #available(macOS 14.0, *) {
                    NSApp.yieldActivation(to: app)
                    _ = app.activate()
                } else {
                    _ = app.activate(options: [.activateIgnoringOtherApps])
                }
            } else {
                app.hide()
            }
        case .unique:
            if app.isHidden {
                app.unhide()
                if let appURL = app.bundleURL {
                    let config = NSWorkspace.OpenConfiguration()
                    config.activates = true
                    config.createsNewApplicationInstance = false
                    NSWorkspace.shared.openApplication(at: appURL, configuration: config, completionHandler: nil)
                } else {
                    _ = app.activate(options: [.activateAllWindows])
                }
            } else {
                app.hide()
            }
        }
    }

    @objc private func ctxQuitApp(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? NSRunningApplication else { return }
        let pid = app.processIdentifier
        app.terminate()
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                MultiScreenController.shared.watchProcessExit(pid: pid, app: app)
            }
        }
    }

    @objc private func ctxEmptyTrash() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.emptyTrashConfirmTitle
        alert.informativeText = L10n.emptyTrashConfirmMessage
        let emptyBtn = alert.addButton(withTitle: L10n.emptyTrashConfirmBtn)
        emptyBtn.hasDestructiveAction = true
        let cancelBtn = alert.addButton(withTitle: L10n.cancelBtn)
        cancelBtn.keyEquivalent = "\u{1b}"
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let script = "tell application \"Finder\" to empty trash"
        if let ascript = NSAppleScript(source: script) {
            var err: NSDictionary?
            ascript.executeAndReturnError(&err)
        }
    }

    // MARK: - Drag & Drop Support

    private func setDragTargetHighlight(_ active: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if active {
            imageView.layer?.cornerRadius = max(6, imageView.bounds.width * 0.18)
            imageView.layer?.borderWidth = 2.0
            imageView.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.9).cgColor
        } else {
            imageView.layer?.borderWidth = 0.0
            imageView.layer?.borderColor = nil
        }
        CATransaction.commit()
    }

    static func extractDraggedFileURLs(from pasteboard: NSPasteboard) -> [URL] {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            return urls
        }
        let legacyType = NSPasteboard.PasteboardType("NSFilenamesPboardType")
        if let paths = pasteboard.propertyList(forType: legacyType) as? [String], !paths.isEmpty {
            return paths.map { URL(fileURLWithPath: $0) }
        }
        return []
    }

    override func wantsPeriodicDraggingUpdates() -> Bool {
        false
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        true
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let mask = sender.draggingSourceOperationMask
        let barPanel = window as? DockBarPanel
        switch item.kind {
        case .application:
            guard !mask.isEmpty else { return [] }
            setDragTargetHighlight(true)
            barPanel?.beginDragDestination(at: sender.draggingLocation)
            return .generic
        case .trash:
            guard !DockSettings.effectiveIsSandboxed, !mask.isEmpty else { return [] }
            setDragTargetHighlight(true)
            barPanel?.beginDragDestination(at: sender.draggingLocation)
            if mask.contains(.move) { return .move }
            if mask.contains(.delete) { return .delete }
            return .generic
        case .directoryOrFile(_, let isDir, _) where isDir:
            guard !DockSettings.effectiveIsSandboxed else { return [] }
            if mask.contains(.move) {
                setDragTargetHighlight(true)
                barPanel?.beginDragDestination(at: sender.draggingLocation)
                return .move
            } else if mask.contains(.copy) {
                setDragTargetHighlight(true)
                barPanel?.beginDragDestination(at: sender.draggingLocation)
                return .copy
            }
            return []
        default:
            return []
        }
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let op = draggingEntered(sender)
        if !op.isEmpty {
            (window as? DockBarPanel)?.handlePointerInWindow(sender.draggingLocation)
        }
        return op
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        setDragTargetHighlight(false)
        (window as? DockBarPanel)?.scheduleDragDestinationEnd()
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        setDragTargetHighlight(false)
        (window as? DockBarPanel)?.endDragDestinationAndResync()
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let barPanel = window as? DockBarPanel
        setDragTargetHighlight(false)
        barPanel?.resetHoverAfterDrag()
        defer {
            barPanel?.endDragDestinationAndResync()
        }
        let mask = sender.draggingSourceOperationMask
        let urls = Self.extractDraggedFileURLs(from: sender.draggingPasteboard)
        guard !urls.isEmpty else {
            return false
        }

        switch item.kind {
        case .application(_, let appURL):
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: config) { _, err in
                if let err = err {
                    DispatchQueue.main.async {
                        Self.presentDragErrorAlert(title: L10n.dragOpenErrorTitle, details: [err.localizedDescription])
                    }
                }
            }
            return true

        case .directoryOrFile(let folderURL, let isDir, _) where isDir:
            let folderStd = folderURL.standardizedFileURL
            let actionable = urls.filter { fileURL in
                let srcStd = fileURL.standardizedFileURL
                return srcStd != folderStd && srcStd.deletingLastPathComponent() != folderStd
            }
            guard !actionable.isEmpty else { return false }

            let forceCopy = !mask.contains(.move) && mask.contains(.copy)
            let destVol = try? folderURL.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject

            DispatchQueue.global(qos: .userInitiated).async {
                var failures: [String] = []
                var anyCopied = false
                for fileURL in actionable {
                    let dest = folderURL.appendingPathComponent(fileURL.lastPathComponent)
                    let srcVol = try? fileURL.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
                    let crossVolume = (destVol != nil && srcVol != nil && destVol != srcVol)
                    let shouldCopy = forceCopy || crossVolume
                    if shouldCopy { anyCopied = true }
                    do {
                        if shouldCopy {
                            try FileManager.default.copyItem(at: fileURL, to: dest)
                        } else {
                            try FileManager.default.moveItem(at: fileURL, to: dest)
                        }
                    } catch {
                        failures.append("• \(fileURL.lastPathComponent): \(error.localizedDescription)")
                    }
                }
                if !failures.isEmpty {
                    let title = anyCopied ? L10n.dragCopyErrorTitle : L10n.dragMoveErrorTitle
                    DispatchQueue.main.async {
                        Self.presentDragErrorAlert(title: title, details: failures)
                    }
                }
            }
            return true

        case .trash:
            DispatchQueue.global(qos: .userInitiated).async {
                var failures: [String] = []
                for fileURL in urls {
                    do {
                        try FileManager.default.trashItem(at: fileURL, resultingItemURL: nil)
                    } catch {
                        failures.append("• \(fileURL.lastPathComponent): \(error.localizedDescription)")
                    }
                }
                if !failures.isEmpty {
                    DispatchQueue.main.async {
                        Self.presentDragErrorAlert(title: L10n.dragTrashErrorTitle, details: failures)
                    }
                }
            }
            return true

        default:
            return false
        }
    }

    static func presentDragErrorAlert(title: String, details: [String]) {
        NSSound.beep()
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = details.prefix(6).joined(separator: "\n")
        alert.addButton(withTitle: L10n.okBtn)
        alert.runModal()
    }
}

// MARK: - Pure Dock Layout & Auto-Hide Geometry Engine

enum DockLayoutMath {
    static func tilePadAndGap(for iconSize: CGFloat) -> (pad: CGFloat, gap: CGFloat) {
        if iconSize >= 34 {
            return (2.5, 2.0)
        } else {
            return (1.5, 1.0)
        }
    }

    static func spacerWidth(isSmall: Bool, baseIconSize: CGFloat, pad: CGFloat) -> CGFloat {
        let baseTileW = baseIconSize + pad * 2
        if isSmall {
            return max(12.0, round(baseTileW * 0.5))
        }
        return baseTileW
    }

    static func barSize(for items: [DockItem], iconSize: CGFloat) -> NSSize {
        let padX: CGFloat = 9
        let pg = tilePadAndGap(for: iconSize)
        var cursorX: CGFloat = padX
        var lastWasSlotWithGap = false
        for item in items {
            switch item.kind {
            case .separator:
                if lastWasSlotWithGap {
                    cursorX -= pg.gap
                }
                cursorX += 11
                lastWasSlotWithGap = false
            case .spacer(let isSmall):
                cursorX += spacerWidth(isSmall: isSmall, baseIconSize: iconSize, pad: pg.pad) + pg.gap
                lastWasSlotWithGap = true
            case .finder, .application, .directoryOrFile, .trash:
                cursorX += (iconSize + pg.pad * 2) + pg.gap
                lastWasSlotWithGap = true
            }
        }
        if lastWasSlotWithGap {
            cursorX -= pg.gap
        }
        let barWidth = max(60, cursorX + padX)
        let barHeight = iconSize + 16
        return NSSize(width: barWidth, height: barHeight)
    }

    /// Computes the largest icon size <= preferred whose rendered bar width fits within maxWidth,
    /// using the exact same `barSize(for:iconSize:)` calculation used during layout.
    static func computeEffectiveIconSize(items: [DockItem], preferred: CGFloat, maxWidth: CGFloat) -> CGFloat {
        guard items.contains(where: { $0.kind.isTile }) else { return preferred }
        if barSize(for: items, iconSize: preferred).width <= maxWidth {
            return preferred
        }

        var candidate = floor(preferred)
        while candidate > 20 {
            if barSize(for: items, iconSize: candidate).width <= maxWidth {
                return candidate
            }
            candidate -= 1
        }
        // Preserve 20 pt floor unless even 20 pt would overflow the display width
        if barSize(for: items, iconSize: 20).width <= maxWidth {
            return 20
        }
        candidate = 19
        while candidate > 14 {
            if barSize(for: items, iconSize: candidate).width <= maxWidth {
                return candidate
            }
            candidate -= 1
        }
        return 14
    }

    static func triggerZone(
        screenFrame: NSRect,
        barSize: NSSize,
        hasScreenBelow: Bool,
        edge: DockScreenEdge = .bottom
    ) -> NSRect {
        let thickness: CGFloat = hasScreenBelow ? 26.0 : 20.0
        switch edge {
        case .bottom:
            let minTriggerWidth = min(screenFrame.width - 24, screenFrame.width * 0.45)
            let width = max(60, min(screenFrame.width - 24, max(minTriggerWidth, barSize.width + 64)))
            return NSRect(
                x: round(screenFrame.midX - width / 2),
                y: screenFrame.minY,
                width: width,
                height: thickness
            )
        case .left:
            let minTriggerHeight = min(screenFrame.height - 24, screenFrame.height * 0.45)
            let height = max(60, min(screenFrame.height - 24, max(minTriggerHeight, barSize.width + 64)))
            return NSRect(
                x: screenFrame.minX,
                y: round(screenFrame.midY - height / 2),
                width: thickness,
                height: height
            )
        case .right:
            let minTriggerHeight = min(screenFrame.height - 24, screenFrame.height * 0.45)
            let height = max(60, min(screenFrame.height - 24, max(minTriggerHeight, barSize.width + 64)))
            return NSRect(
                x: screenFrame.maxX - thickness,
                y: round(screenFrame.midY - height / 2),
                width: thickness,
                height: height
            )
        }
    }

    /// Always forms a strict geometric superset of `triggerZone` so resting the pointer anywhere inside
    /// the edge trigger strip can never oscillate between reveal and hide.
    static func keepAliveZone(
        screenFrame: NSRect,
        barSize: NSSize,
        bottomMargin: CGFloat,
        edge: DockScreenEdge = .bottom
    ) -> NSRect {
        let maxTrigger = triggerZone(screenFrame: screenFrame, barSize: barSize, hasScreenBelow: true, edge: edge)
        switch edge {
        case .bottom:
            let barKeepWidth = min(screenFrame.width, max(maxTrigger.width + 16, barSize.width + 104))
            let barKeepHeight = max(maxTrigger.height + 12, bottomMargin + barSize.height + 38)
            let barKeep = NSRect(
                x: round(screenFrame.midX - barKeepWidth / 2),
                y: screenFrame.minY,
                width: barKeepWidth,
                height: barKeepHeight
            )
            return barKeep.union(maxTrigger)
        case .left:
            let barKeepHeight = min(screenFrame.height, max(maxTrigger.height + 16, barSize.width + 104))
            let barKeepWidth = max(maxTrigger.width + 12, bottomMargin + barSize.height + 38)
            let barKeep = NSRect(
                x: screenFrame.minX,
                y: round(screenFrame.midY - barKeepHeight / 2),
                width: barKeepWidth,
                height: barKeepHeight
            )
            return barKeep.union(maxTrigger)
        case .right:
            let barKeepHeight = min(screenFrame.height, max(maxTrigger.height + 16, barSize.width + 104))
            let barKeepWidth = max(maxTrigger.width + 12, bottomMargin + barSize.height + 38)
            let barKeep = NSRect(
                x: screenFrame.maxX - barKeepWidth,
                y: round(screenFrame.midY - barKeepHeight / 2),
                width: barKeepWidth,
                height: barKeepHeight
            )
            return barKeep.union(maxTrigger)
        }
    }

    /// Resting footprint of the Dock pill on `screenFrame` used by Smart Auto-Hide (`smartAutoHide`)
    /// to detect whether any standard user window overlaps the Dock area on that display.
    static func dockDodgeZone(
        screenFrame: NSRect,
        barSize: NSSize,
        bottomMargin: CGFloat,
        edge: DockScreenEdge = .bottom
    ) -> NSRect {
        switch edge {
        case .bottom:
            let width = min(screenFrame.width - 8, max(60, barSize.width + 8))
            let height = max(24, bottomMargin + barSize.height + 4)
            return NSRect(
                x: round(screenFrame.midX - width / 2),
                y: screenFrame.minY,
                width: width,
                height: height
            )
        case .left:
            let height = min(screenFrame.height - 8, max(60, barSize.width + 8))
            let width = max(24, bottomMargin + barSize.height + 4)
            return NSRect(
                x: screenFrame.minX,
                y: round(screenFrame.midY - height / 2),
                width: width,
                height: height
            )
        case .right:
            let height = min(screenFrame.height - 8, max(60, barSize.width + 8))
            let width = max(24, bottomMargin + barSize.height + 4)
            return NSRect(
                x: screenFrame.maxX - width,
                y: round(screenFrame.midY - height / 2),
                width: width,
                height: height
            )
        }
    }

    /// Returns true when Apple's native Dock is currently visible along `edge` on the given display
    /// (detected via `NSScreen.visibleFrame` inset relative to `NSScreen.frame`).
    static func isNativeDockVisible(on edge: DockScreenEdge, screenFrame: NSRect, visibleFrame: NSRect) -> Bool {
        switch edge {
        case .bottom:
            return (visibleFrame.minY - screenFrame.minY) > 10.0
        case .left:
            return (visibleFrame.minX - screenFrame.minX) > 10.0
        case .right:
            return (screenFrame.maxX - visibleFrame.maxX) > 10.0
        }
    }

    /// Returns true when another monitor in `screenFrames` shares `edge` with `targetFrame`.
    static func hasAdjacentMonitor(on edge: DockScreenEdge, targetFrame: NSRect, among screenFrames: [NSRect]) -> Bool {
        switch edge {
        case .bottom:
            return hasMonitorDirectlyBelow(targetFrame: targetFrame, among: screenFrames)
        case .left:
            for other in screenFrames where other != targetFrame {
                let horizontalTouch = abs(other.maxX - targetFrame.minX) <= 14.0
                let overlapY = min(targetFrame.maxY, other.maxY) - max(targetFrame.minY, other.minY)
                if horizontalTouch && overlapY > 40.0 {
                    return true
                }
            }
            return false
        case .right:
            for other in screenFrames where other != targetFrame {
                let horizontalTouch = abs(other.minX - targetFrame.maxX) <= 14.0
                let overlapY = min(targetFrame.maxY, other.maxY) - max(targetFrame.minY, other.minY)
                if horizontalTouch && overlapY > 40.0 {
                    return true
                }
            }
            return false
        }
    }

    /// Converts a CoreGraphics/Quartz global window rect (`kCGWindowBounds`, top-left origin on primary display)
    /// into AppKit global screen coordinates (`NSScreen.frame`, bottom-left origin on primary display).
    static func quartzRectToAppKit(_ quartzRect: CGRect, primaryScreenHeight: CGFloat) -> NSRect {
        NSRect(
            x: quartzRect.origin.x,
            y: primaryScreenHeight - (quartzRect.origin.y + quartzRect.size.height),
            width: quartzRect.size.width,
            height: quartzRect.size.height
        )
    }

    /// Returns true when any standard application window rect (in AppKit screen coordinates) intersects
    /// `dockZone` by at least 4×4 pt.
    static func doesAnyWindowOverlapDock(dockZone: NSRect, windowRectsInAppKit: [NSRect]) -> Bool {
        for winRect in windowRectsInAppKit {
            guard winRect.width >= 80, winRect.height >= 60 else { continue }
            let inter = dockZone.intersection(winRect)
            if !inter.isNull && inter.width >= 4.0 && inter.height >= 4.0 {
                return true
            }
        }
        return false
    }

    /// Returns true when any on-screen application window covers the entire display (`screenFrame` within 2 pt tolerance),
    /// indicating an active native Fullscreen Space or borderless fullscreen application on that display.
    static func doesAnyWindowFillScreen(screenFrame: NSRect, windowRectsInAppKit: [NSRect]) -> Bool {
        guard screenFrame.width > 0, screenFrame.height > 0 else { return false }
        for winRect in windowRectsInAppKit {
            if abs(winRect.minX - screenFrame.minX) <= 2.0
                && abs(winRect.minY - screenFrame.minY) <= 2.0
                && abs(winRect.width - screenFrame.width) <= 2.0
                && abs(winRect.height - screenFrame.height) <= 2.0 {
                return true
            }
        }
        return false
    }

    /// Computes the Dock panel's AppKit screen frame for a given headroom pair (`idle`: 3/4 pt tight to the glass capsule;
    /// `expanded`: 40/58 pt while hover magnification wave is active). Because the visible capsule anchor is invariant
    /// across tight and expanded frames on all 3 edges, toggling expansion causes 0.0 pt visual jump while keeping
    /// the idle window 100% clear of adjacent window Close buttons and 100% open to native Finder drag-and-drop.
    static func panelWindowFrame(
        screenFrame: NSRect,
        barSize: NSSize,
        edge: DockScreenEdge,
        margin: CGFloat,
        topHeadroom: CGFloat,
        sideHeadroom: CGFloat
    ) -> NSRect {
        let crossThickness = barSize.height + topHeadroom
        switch edge {
        case .bottom:
            let winWidth = min(screenFrame.width, barSize.width + sideHeadroom * 2)
            let winHeight = margin + crossThickness
            return NSRect(
                x: round(screenFrame.midX - winWidth / 2.0),
                y: round(screenFrame.minY),
                width: winWidth,
                height: winHeight
            )
        case .left:
            let winWidth = margin + crossThickness
            let winHeight = min(screenFrame.height, barSize.width + sideHeadroom * 2)
            return NSRect(
                x: round(screenFrame.minX),
                y: round(screenFrame.midY - winHeight / 2.0),
                width: winWidth,
                height: winHeight
            )
        case .right:
            let winWidth = margin + crossThickness
            let winHeight = min(screenFrame.height, barSize.width + sideHeadroom * 2)
            return NSRect(
                x: round(screenFrame.maxX - winWidth),
                y: round(screenFrame.midY - winHeight / 2.0),
                width: winWidth,
                height: winHeight
            )
        }
    }

    /// Maps a point in the physical bezel margin strip (between the monitor edge and `barFrame`) straight onto
    /// the bar's cross-axis centerline so Fitts's Law screen-edge clicks activate the exact icon at that slot.
    /// Returns `pointInSliding` unchanged when already inside `barFrame`, and `nil` outside both (including all
    /// desktop-facing transparent headroom).
    static func mappedHitPointForBezel(
        pointInSliding: NSPoint,
        barFrame: NSRect,
        edge: DockScreenEdge,
        edgeMargin: CGFloat
    ) -> NSPoint? {
        guard barFrame.width > 0, barFrame.height > 0 else { return nil }
        if barFrame.contains(pointInSliding) {
            return pointInSliding
        }
        let bezelPad = max(0, edgeMargin) + 1.0
        switch edge {
        case .bottom:
            let bezelRect = NSRect(x: barFrame.minX, y: barFrame.minY - bezelPad, width: barFrame.width, height: bezelPad + 1.0)
            if bezelRect.contains(pointInSliding) {
                return NSPoint(x: pointInSliding.x, y: barFrame.midY)
            }
        case .left:
            let bezelRect = NSRect(x: barFrame.minX - bezelPad, y: barFrame.minY, width: bezelPad + 1.0, height: barFrame.height)
            if bezelRect.contains(pointInSliding) {
                return NSPoint(x: barFrame.midX, y: pointInSliding.y)
            }
        case .right:
            let bezelRect = NSRect(x: barFrame.maxX - 1.0, y: barFrame.minY, width: bezelPad + 1.0, height: barFrame.height)
            if bezelRect.contains(pointInSliding) {
                return NSPoint(x: barFrame.midX, y: pointInSliding.y)
            }
        }
        return nil
    }

    /// Returns true when `pointInSliding` hits the visible Dock glass capsule (including the narrow bezel gap
    /// toward the physical screen edge for Fitts's Law edge clicking) or, while hover magnification is active,
    /// an actively magnified icon tile. Transparent headroom (`topHeadroom` / `maxWaveSideHeadroom`) on the
    /// desktop-facing side and ends never intercepts input so adjacent window controls (e.g. red Close traffic
    /// light beside a Left-edge Dock) remain 100% clickable.
    static func isPointInsideInteractiveDock(
        pointInSliding: NSPoint,
        barFrame: NSRect,
        magnifiedIconFrames: [NSRect],
        edge: DockScreenEdge,
        edgeMargin: CGFloat,
        isWaveActive: Bool
    ) -> Bool {
        if mappedHitPointForBezel(pointInSliding: pointInSliding, barFrame: barFrame, edge: edge, edgeMargin: edgeMargin) != nil {
            return true
        }
        if isWaveActive {
            for iconFrame in magnifiedIconFrames {
                if iconFrame.contains(pointInSliding) {
                    return true
                }
            }
        }
        return false
    }

    struct WaveSlotInput: Equatable {
        enum Kind: Equatable {
            case tile
            case separator
            case spacer(isSmall: Bool)
        }

        let kind: Kind

        init(kind: Kind) {
            self.kind = kind
        }

        init(isSeparator: Bool) {
            self.kind = isSeparator ? .separator : .tile
        }

        var isSeparator: Bool { kind == .separator }
        var isTile: Bool { kind == .tile }
    }

    struct WaveSlotFrame: Equatable {
        let tileOriginX: CGFloat
        let slotWidth: CGFloat
        let iconSize: CGFloat
        let liftY: CGFloat
        let weight: CGFloat
    }

    struct WaveLayoutResult: Equatable {
        let barOriginXInContainer: CGFloat
        let barWidth: CGFloat
        let slots: [WaveSlotFrame]
        let hoveredSlotIndex: Int?
    }

    /// Computes a continuous, real-time raised-cosine magnification wave matching Apple's macOS Dock.
    /// Uses piecewise-linear focal-point locking so the icon directly underneath `cursorXInContainer`
    /// never drifts sideways away from the pointer, even at the far left or right ends of the Dock.
    static func computeWaveLayout(
        slots: [WaveSlotInput],
        baseIconSize: CGFloat,
        containerWidth: CGFloat,
        cursorXInContainer: CGFloat?,
        envelope: CGFloat
    ) -> WaveLayoutResult {
        let padX: CGFloat = 9
        let pg = tilePadAndGap(for: baseIconSize)
        let baseTileW = baseIconSize + pg.pad * 2

        var restOrigins: [CGFloat] = []
        var restWidths: [CGFloat] = []
        restOrigins.reserveCapacity(slots.count)
        restWidths.reserveCapacity(slots.count)

        var rCursor: CGFloat = padX
        var rLastWasSlotWithGap = false
        for s in slots {
            switch s.kind {
            case .separator:
                if rLastWasSlotWithGap { rCursor -= pg.gap }
                restOrigins.append(rCursor)
                restWidths.append(11)
                rCursor += 11
                rLastWasSlotWithGap = false
            case .spacer(let isSmall):
                let spacerW = spacerWidth(isSmall: isSmall, baseIconSize: baseIconSize, pad: pg.pad)
                restOrigins.append(rCursor)
                restWidths.append(spacerW)
                rCursor += spacerW + pg.gap
                rLastWasSlotWithGap = true
            case .tile:
                restOrigins.append(rCursor)
                restWidths.append(baseTileW)
                rCursor += baseTileW + pg.gap
                rLastWasSlotWithGap = true
            }
        }
        if rLastWasSlotWithGap { rCursor -= pg.gap }
        let restBarWidth = max(60, rCursor + padX)
        let restBarOriginX = round((containerWidth - restBarWidth) / 2.0)

        let clampedEnv = min(max(envelope, 0.0), 1.0)
        guard let cursorX = cursorXInContainer else {
            let restSlots: [WaveSlotFrame] = slots.enumerated().map { idx, s in
                WaveSlotFrame(
                    tileOriginX: restOrigins[idx],
                    slotWidth: restWidths[idx],
                    iconSize: s.isTile ? baseIconSize : 0,
                    liftY: 0,
                    weight: 0
                )
            }
            return WaveLayoutResult(
                barOriginXInContainer: restBarOriginX,
                barWidth: restBarWidth,
                slots: restSlots,
                hoveredSlotIndex: nil
            )
        }

        let relCursorX = cursorX - restBarOriginX
        let pitch = baseTileW + pg.gap
        let influenceRadius = max(72.0, pitch * 2.45)
        let maxExtraScale: CGFloat = 0.42

        var expOrigins: [CGFloat] = []
        var expFrames: [WaveSlotFrame] = []
        expOrigins.reserveCapacity(slots.count)
        expFrames.reserveCapacity(slots.count)

        var eCursor: CGFloat = padX
        var eLastWasSlotWithGap = false

        for (idx, s) in slots.enumerated() {
            switch s.kind {
            case .separator:
                if eLastWasSlotWithGap { eCursor -= pg.gap }
                let frame = WaveSlotFrame(
                    tileOriginX: eCursor,
                    slotWidth: 11,
                    iconSize: 0,
                    liftY: 0,
                    weight: 0
                )
                expOrigins.append(eCursor)
                expFrames.append(frame)
                eCursor += 11
                eLastWasSlotWithGap = false
            case .spacer(let isSmall):
                let spacerW = spacerWidth(isSmall: isSmall, baseIconSize: baseIconSize, pad: pg.pad)
                let frame = WaveSlotFrame(
                    tileOriginX: eCursor,
                    slotWidth: spacerW,
                    iconSize: 0,
                    liftY: 0,
                    weight: 0
                )
                expOrigins.append(eCursor)
                expFrames.append(frame)
                eCursor += spacerW + pg.gap
                eLastWasSlotWithGap = true
            case .tile:
                let restCenter = restOrigins[idx] + restWidths[idx] * 0.5
                let dist = abs(relCursorX - restCenter) / influenceRadius
                let rawW: CGFloat = dist < 1.0 ? 0.5 * (1.0 + cos(.pi * dist)) : 0.0
                let w = rawW * clampedEnv
                let magIcon = min(76.0, baseIconSize * (1.0 + maxExtraScale * w))
                let slotW = magIcon + pg.pad * 2
                let lift = 3.5 * w
                let frame = WaveSlotFrame(
                    tileOriginX: eCursor,
                    slotWidth: slotW,
                    iconSize: magIcon,
                    liftY: lift,
                    weight: w
                )
                expOrigins.append(eCursor)
                expFrames.append(frame)
                eCursor += slotW + pg.gap
                eLastWasSlotWithGap = true
            }
        }
        if eLastWasSlotWithGap { eCursor -= pg.gap }
        let expandedBarWidth = max(60, eCursor + padX)

        // Piecewise-linear focal lock between rest landmarks and expanded landmarks
        let barOriginX: CGFloat
        if clampedEnv <= 0.0005 || slots.isEmpty {
            barOriginX = restBarOriginX
        } else {
            var restKnots: [CGFloat] = [0]
            var expKnots: [CGFloat] = [0]
            for idx in 0..<slots.count {
                restKnots.append(restOrigins[idx])
                expKnots.append(expOrigins[idx])
                restKnots.append(restOrigins[idx] + restWidths[idx])
                expKnots.append(expOrigins[idx] + expFrames[idx].slotWidth)
            }
            restKnots.append(restBarWidth)
            expKnots.append(expandedBarWidth)

            let c = min(max(relCursorX, 0), restBarWidth)
            var mappedExpX = c
            for k in 0..<(restKnots.count - 1) {
                let r0 = restKnots[k]
                let r1 = restKnots[k + 1]
                if c >= r0 && c <= r1 {
                    let span = r1 - r0
                    if span > 0.0001 {
                        let frac = (c - r0) / span
                        mappedExpX = expKnots[k] + frac * (expKnots[k + 1] - expKnots[k])
                    } else {
                        mappedExpX = expKnots[k]
                    }
                    break
                }
            }

            let rawBarOriginX = restBarOriginX + (c - mappedExpX)
            if expandedBarWidth <= containerWidth - 4 {
                barOriginX = min(max(rawBarOriginX, 2.0), containerWidth - expandedBarWidth - 2.0)
            } else {
                barOriginX = (containerWidth - expandedBarWidth) * 0.5
            }
        }

        // Determine hovered tile slot using rendered visual spans (eliminates 2 pt inter-tile flicker)
        var hoveredIdx: Int?
        let halfGap = max(1.5, pg.gap * 0.65)
        for (idx, s) in slots.enumerated() where s.isTile {
            let f = expFrames[idx]
            let left = barOriginX + f.tileOriginX - halfGap
            let right = barOriginX + f.tileOriginX + f.slotWidth + halfGap
            if cursorX >= left && cursorX <= right {
                hoveredIdx = idx
                break
            }
        }

        return WaveLayoutResult(
            barOriginXInContainer: barOriginX,
            barWidth: expandedBarWidth,
            slots: expFrames,
            hoveredSlotIndex: hoveredIdx
        )
    }

    /// Structural identity of the Dock bar layout (excluding transient running/frontmost dots or empty/full Trash icon).
    /// Allows `DockBarPanel` to update running indicators in-place without destroying views or interrupting animations.
    static func structuralSignature(for items: [DockItem]) -> [String] {
        items.map { item in
            switch item.kind {
            case .finder:
                return "finder|\(item.id)|\(item.label)"
            case .application(let bid, let url):
                return "app|\(item.id)|\(item.label)|\(bid ?? "")|\(url.path)"
            case .directoryOrFile(let url, let isDir, _):
                return "item|\(item.id)|\(item.label)|\(url.path)|\(isDir)"
            case .separator:
                return "sep|\(item.id)"
            case .spacer(let isSmall):
                return "spacer|\(item.id)|\(isSmall)"
            case .trash:
                return "trash|\(item.id)|\(item.label)"
            }
        }
    }

    static func hasMonitorDirectlyBelow(targetFrame: NSRect, among screenFrames: [NSRect]) -> Bool {
        for other in screenFrames where other != targetFrame {
            let verticalTouch = abs(other.maxY - targetFrame.minY) <= 14.0
            let overlapX = min(targetFrame.maxX, other.maxX) - max(targetFrame.minX, other.minX)
            if verticalTouch && overlapX > 40.0 {
                return true
            }
        }
        return false
    }

    enum ApplicationClickAction: Equatable {
        case revealInFinder(URL)
        case hideRunningApp
        case reopenAndActivate(url: URL, unhideFirst: Bool, hidesOthers: Bool)
    }

    /// Plans how clicking an application tile should dispatch to Finder / NSRunningApplication / LaunchServices
    /// so hidden (`⌘H`), minimized (`⌘M`), and closed-window (`⌘W`) running apps always reopen and foreground
    /// identically to Apple's native macOS Dock.
    static func planApplicationClick(
        plistURL: URL,
        runningBundleURL: URL?,
        isRunning: Bool,
        isActive: Bool,
        isHidden: Bool,
        modifiers: NSEvent.ModifierFlags
    ) -> ApplicationClickAction {
        let resolvedURL = runningBundleURL ?? plistURL
        if modifiers.contains(.command) {
            return .revealInFinder(resolvedURL)
        }
        let optionHeld = modifiers.contains(.option)
        if isRunning && isActive && !isHidden && optionHeld {
            return .hideRunningApp
        }
        return .reopenAndActivate(
            url: resolvedURL,
            unhideFirst: isRunning && isHidden,
            hidesOthers: optionHeld
        )
    }

    static func hasMonitorDirectlyAbove(targetFrame: NSRect, among screenFrames: [NSRect]) -> Bool {
        for other in screenFrames where other != targetFrame {
            let verticalTouch = abs(other.minY - targetFrame.maxY) <= 14.0
            let overlapX = min(targetFrame.maxX, other.maxX) - max(targetFrame.minX, other.minX)
            if verticalTouch && overlapX > 40.0 {
                return true
            }
        }
        return false
    }
}

final class ClippedPassthroughRootView: NSView {
    weak var slidingContainer: NSView?
    weak var barBackgroundView: NSView?
    weak var tilesContainerView: NSView?
    private var barTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = barTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        barTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        (window as? DockBarPanel)?.handlePointerInWindow(event.locationInWindow)
    }

    override func mouseMoved(with event: NSEvent) {
        (window as? DockBarPanel)?.handlePointerInWindow(event.locationInWindow)
    }

    override func mouseExited(with event: NSEvent) {
        if let barPanel = window as? DockBarPanel {
            let winPt = barPanel.convertPoint(fromScreen: NSEvent.mouseLocation)
            barPanel.handlePointerInWindow(winPt)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let sliding = slidingContainer else { return nil }
        let localPoint = superview != nil ? convert(point, from: superview) : point
        let ptInSliding = convert(localPoint, to: sliding)

        if let container = tilesContainerView {
            let ptInTiles = sliding.convert(ptInSliding, to: container)
            for sub in container.subviews {
                if let tile = sub as? DockTileView {
                    if tile.frame.contains(ptInTiles) {
                        return tile
                    }
                    if (tile.isLaunchBouncing || tile.isLaunchBounceSettling),
                       tile.livePresentedIconFrameInSuperview.contains(ptInTiles) {
                        return tile
                    }
                }
            }
        }
        if let bg = barBackgroundView {
            let edge = (window as? DockBarPanel)?.currentEdge ?? DockSettings.shared.effectiveDockEdge()
            let margin = DockSettings.shared.bottomMargin
            if let mapped = DockLayoutMath.mappedHitPointForBezel(
                pointInSliding: ptInSliding,
                barFrame: bg.frame,
                edge: edge,
                edgeMargin: margin
            ) {
                if mapped != ptInSliding, let container = tilesContainerView {
                    let mappedInTiles = sliding.convert(mapped, to: container)
                    for sub in container.subviews {
                        if sub is DockTileView, sub.frame.contains(mappedInTiles) {
                            return sub
                        }
                    }
                }
                return bg
            }
        }
        return nil
    }
}

final class DockBarPanel: NSPanel {
    private enum RenderedBarElement {
        case tile(DockTileView)
        case separator(NSView)
        case spacer
    }

    private var isPendingContextMenuFetch = false
    private var isContextMenuModalPresented = false

    var isContextMenuOpen: Bool {
        get { isPendingContextMenuFetch || isContextMenuModalPresented }
        set {
            let oldValue = isContextMenuOpen
            isContextMenuModalPresented = newValue
            if oldValue != isContextMenuOpen {
                syncMousePassthrough(at: NSEvent.mouseLocation)
            }
        }
    }

    func setPendingContextMenuFetch(_ pending: Bool) {
        let oldValue = isContextMenuOpen
        isPendingContextMenuFetch = pending
        if oldValue != isContextMenuOpen {
            syncMousePassthrough(at: NSEvent.mouseLocation)
        }
    }

    func transitionPendingContextMenuToModal() {
        let oldValue = isContextMenuOpen
        isPendingContextMenuFetch = false
        isContextMenuModalPresented = true
        if oldValue != isContextMenuOpen {
            syncMousePassthrough(at: NSEvent.mouseLocation)
        }
    }

    func finishModalContextMenu() {
        let oldValue = isContextMenuOpen
        isContextMenuModalPresented = false
        if oldValue != isContextMenuOpen {
            syncMousePassthrough(at: NSEvent.mouseLocation)
        }
    }
    var isFolderStackOpen = false {
        didSet {
            if oldValue != isFolderStackOpen {
                if isFolderStackOpen {
                    // Smoothly settle any active magnification wave so the clicked/hovered folder tile
                    // never freezes magnified or glitches when the stack later closes.
                    HoverBubbleController.shared.hide()
                    WindowPreviewController.shared.dismiss(animated: false)
                    isPointerHoveringBar = false
                    targetWaveEnvelope = 0.0
                    ensureEnvelopeTimerIfNeeded()
                } else {
                    cancelPendingRootFolderHover()
                }
                syncMousePassthrough(at: NSEvent.mouseLocation)
                MultiScreenController.shared.refreshMouseMonitorState()
            }
        }
    }
    var isWindowPreviewOpen = false {
        didSet {
            if oldValue != isWindowPreviewOpen {
                if isWindowPreviewOpen {
                    HoverBubbleController.shared.hide()
                }
                syncMousePassthrough(at: NSEvent.mouseLocation)
                MultiScreenController.shared.refreshMouseMonitorState()
            }
        }
    }
    var hasActivePopup: Bool { isContextMenuOpen || isFolderStackOpen || isWindowPreviewOpen || isDragDestinationActive }
    private var hasBlockingPopup: Bool { isContextMenuOpen || isFolderStackOpen }
    private var isDragDestinationActive = false
    private var isPointerHoveringBar = false
    private(set) weak var assignedScreen: NSScreen?
    private(set) var isRevealed = false
    private var animationToken: Int = 0

    var currentDockThickness: CGFloat {
        let bg = backgroundView.frame
        let measured = currentEdge.isVertical ? bg.width : bg.height
        return measured > 10 ? measured : max(44.0, lastEffectiveIconSize + 18.0)
    }

    deinit {
        cancelPendingRootFolderHover()
        launchBounceHeadroomCollapseWorkItem?.cancel()
        deferredDragEndWorkItem?.cancel()
        stopLaunchBouncePassthroughTimer()
        removeActiveHoverMonitors()
        stopEnvelopeTimer()
    }

    func tearDown() {
        cancelPendingRootFolderHover()
        deferredDragEndWorkItem?.cancel()
        deferredDragEndWorkItem = nil
        deferredContentUpdate = nil
        stopLaunchBouncePassthroughTimer()
        stopVisualLaunchBounces(animated: false, cancelClickTapToo: true)
        DockContextMenuController.shared.cancelPending(for: self)
        if isWindowPreviewOpen {
            WindowPreviewController.shared.dismiss(animated: false)
        } else {
            WindowPreviewController.shared.cancelPendingHover(for: self)
        }
        conceal(animated: false)
        removeActiveHoverMonitors()
        stopEnvelopeTimer()
    }

    func visibleBarScreenRect() -> NSRect {
        let rectInWin = slidingContainer.convert(backgroundView.frame, to: nil)
        return convertToScreen(rectInWin)
    }

    /// Resolves the hovered Dock tile using the same bezel-edge remapping as `ClippedPassthroughRootView.hitTest`,
    /// so pointers pressed flush against the physical bottom/left/right screen edge stay matched cleanly.
    func hoveredTile(atScreenPoint screenPoint: NSPoint) -> DockTileView? {
        guard isRevealed, isVisible else { return nil }
        let winPt = convertPoint(fromScreen: screenPoint)
        let ptInSliding = slidingContainer.convert(winPt, from: nil)
        let ptInTiles = slidingContainer.convert(ptInSliding, to: itemsContainer)
        for elem in renderedElements {
            if case .tile(let tileView) = elem, tileView.frame.contains(ptInTiles) {
                return tileView
            }
        }
        if let mapped = DockLayoutMath.mappedHitPointForBezel(
            pointInSliding: ptInSliding,
            barFrame: backgroundView.frame,
            edge: currentEdge,
            edgeMargin: DockSettings.shared.bottomMargin
        ), mapped != ptInSliding {
            let mappedInTiles = slidingContainer.convert(mapped, to: itemsContainer)
            for elem in renderedElements {
                if case .tile(let tileView) = elem, tileView.frame.contains(mappedInTiles) {
                    return tileView
                }
            }
        }
        return nil
    }

    private let maxWaveSideHeadroom: CGFloat = 58
    private let topHeadroom: CGFloat = 40
    private let idleSideHeadroom: CGFloat = 4
    private let idleTopHeadroom: CGFloat = 3

    private(set) var isWindowExpandedForWave: Bool = false
    private(set) var hasActiveLaunchBounce: Bool = false
    private var activeLaunchBounceAmplitude: CGFloat = 0
    private var launchBounceHeadroomCollapseWorkItem: DispatchWorkItem?
    private var launchBouncePassthroughTimer: Timer?
    private var deferredDragEndWorkItem: DispatchWorkItem?
    private var deferredContentUpdate: (items: [DockItem], screen: NSScreen, forceLayout: Bool)?
    private var needsDeferredWindowFrameSync: Bool = false
    private var isWindowExpanded: Bool { isWindowExpandedForWave || hasActiveLaunchBounce }
    private var canMutateGeometryNow: Bool {
        DockLaunchBounceMath.canMutatePanelGeometry(
            isDragDestinationActive: isDragDestinationActive,
            isFolderStackDraggingFile: FolderStackController.shared.isDraggingFile
        )
    }
    private var activeSideHeadroom: CGFloat { isWindowExpandedForWave ? maxWaveSideHeadroom : idleSideHeadroom }
    private var activeTopHeadroom: CGFloat {
        DockLaunchBounceMath.effectiveTopHeadroom(
            idleTopHeadroom: idleTopHeadroom,
            waveTopHeadroom: topHeadroom,
            isWaveExpanded: isWindowExpandedForWave,
            isLaunchBounceActive: hasActiveLaunchBounce,
            bounceAmplitude: activeLaunchBounceAmplitude
        )
    }
    var needsActiveHoverTracking: Bool { isWindowExpanded || isPointerHoveringBar || isFolderStackOpen || isWindowPreviewOpen }

    private func updateLaunchBouncePassthroughTimer() {
        let shouldRun = isRevealed && hasActiveLaunchBounce && canMutateGeometryNow
        if shouldRun {
            guard launchBouncePassthroughTimer == nil else { return }
            let timer = Timer(timeInterval: DockLaunchBounceMath.passthroughSyncInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.isRevealed, self.hasActiveLaunchBounce else {
                        self?.stopLaunchBouncePassthroughTimer()
                        return
                    }
                    guard self.canMutateGeometryNow else { return }
                    self.syncLaunchBouncePassthroughOnly(at: NSEvent.mouseLocation)
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            launchBouncePassthroughTimer = timer
        } else {
            stopLaunchBouncePassthroughTimer()
        }
    }

    /// Re-evaluates `ignoresMouseEvents` for a stationary pointer while a launch bounce or settle moves
    /// an icon through the expanded headroom — without triggering hover-wave bloom oscillation.
    private func syncLaunchBouncePassthroughOnly(at screenPoint: NSPoint) {
        guard isRevealed, isVisible, hasActiveLaunchBounce, canMutateGeometryNow else { return }
        let inFrame = frame.contains(screenPoint)
        let insideDock: Bool
        if inFrame {
            let winPt = convertPoint(fromScreen: screenPoint)
            let ptInSliding = slidingContainer.convert(winPt, from: nil)
            insideDock = evaluatePointerInSliding(ptInSliding).inside
        } else {
            insideDock = false
        }
        let shouldIgnore = DockLaunchBounceMath.shouldPanelIgnoreMouseEvents(
            isRevealed: isRevealed,
            isModalContextMenuOpen: isContextMenuModalPresented,
            isDragActive: !canMutateGeometryNow,
            isWindowExpanded: isWindowExpanded,
            pointerInPanelFrame: inFrame,
            isInsideInteractiveDock: insideDock
        )
        if ignoresMouseEvents != shouldIgnore {
            ignoresMouseEvents = shouldIgnore
        }
    }

    private func stopLaunchBouncePassthroughTimer() {
        launchBouncePassthroughTimer?.invalidate()
        launchBouncePassthroughTimer = nil
    }

    func containsApplicationTile(bundleID: String?, url: URL) -> Bool {
        let identity = DockLaunchBounceMath.LaunchIdentity(bundleID: bundleID, url: url)
        for elem in renderedElements {
            if case .tile(let tileView) = elem,
               let tileIdentity = tileView.cachedLaunchIdentity,
               DockLaunchBounceMath.matches(identity: identity, other: tileIdentity) {
                return true
            }
        }
        return false
    }

    func syncLaunchBounceAnimations() {
        guard isRevealed else {
            stopVisualLaunchBounces(animated: false, cancelClickTapToo: true)
            return
        }

        let isEnabled = DockSettings.shared.animateOpeningApplications
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            // Cancel all visual layer motion immediately even during an active drag; physical window
            // geometry remains safely frozen until the drag ends (Codex P2-04).
            stopVisualLaunchBounces(animated: false, cancelClickTapToo: true)
            return
        }
        if !isEnabled {
            // Stop launch bounce/settle immediately without cutting off normal clickBounce tap feedback
            // on already-running apps or folders (Codex P3-05).
            stopVisualLaunchBounces(animated: false, cancelClickTapToo: false)
            return
        }

        // Freeze BOTH panel geometry and new bounce layers during active CoreDrag or FolderStack drag
        // so drop targets never shift, clip, or cancel mid-drag (reconciled once drag finishes).
        guard canMutateGeometryNow else {
            needsDeferredWindowFrameSync = true
            return
        }

        let coordinator = DockLaunchBounceCoordinator.shared
        let now = ProcessInfo.processInfo.systemUptime

        var tileDescriptors: [DockLaunchBounceCoordinator.TileDescriptor] = []
        tileDescriptors.reserveCapacity(renderedElements.count)
        for (idx, elem) in renderedElements.enumerated() {
            if case .tile(let tileView) = elem {
                tileDescriptors.append(.init(
                    index: idx,
                    identity: tileView.cachedLaunchIdentity,
                    itemID: tileView.item.id,
                    runningAppPID: tileView.item.runningAppPID
                ))
            }
        }
        let assignedBounces = coordinator.resolveActiveBounces(forTiles: tileDescriptors)

        var maxActiveBounceAmp: CGFloat = 0
        var maxRemainingSettleDuration: TimeInterval = 0
        var maxRemainingSettleAmp: CGFloat = 0

        for (idx, elem) in renderedElements.enumerated() {
            if case .tile(let tileView) = elem {
                let activeBounce = assignedBounces[idx]
                let result = tileView.applyLaunchBounce(
                    bounce: activeBounce,
                    edge: currentEdge,
                    isEnabled: isEnabled,
                    reduceMotion: reduceMotion,
                    now: now
                )
                if result.isBouncing {
                    maxActiveBounceAmp = max(maxActiveBounceAmp, result.amplitude)
                }
                if result.remainingSettleDuration > 0 {
                    maxRemainingSettleDuration = max(maxRemainingSettleDuration, result.remainingSettleDuration)
                    maxRemainingSettleAmp = max(maxRemainingSettleAmp, result.remainingSettleAmplitude)
                }
            }
        }

        let resolution = DockLaunchBounceMath.resolveHeadroom(
            activeBounceMaxAmplitude: maxActiveBounceAmp,
            remainingSettleDuration: maxRemainingSettleDuration,
            remainingSettleAmplitude: maxRemainingSettleAmp,
            reduceMotion: reduceMotion
        )

        if resolution.shouldExpand {
            if let delay = resolution.collapseAfterSeconds {
                // Keep existing headroom intact through the full settle duration even if a 40 ms
                // debounced refreshAll() runs mid-settle!
                applyLaunchBounceHeadroom(active: true, amplitude: max(activeLaunchBounceAmplitude, resolution.amplitude))
                launchBounceHeadroomCollapseWorkItem?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.launchBounceHeadroomCollapseWorkItem = nil
                    self.syncLaunchBounceAnimations()
                }
                launchBounceHeadroomCollapseWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            } else {
                launchBounceHeadroomCollapseWorkItem?.cancel()
                launchBounceHeadroomCollapseWorkItem = nil
                applyLaunchBounceHeadroom(active: true, amplitude: resolution.amplitude)
            }
        } else {
            launchBounceHeadroomCollapseWorkItem?.cancel()
            launchBounceHeadroomCollapseWorkItem = nil
            applyLaunchBounceHeadroom(active: false, amplitude: 0)
        }
    }

    private func stopVisualLaunchBounces(animated: Bool, cancelClickTapToo: Bool = true) {
        launchBounceHeadroomCollapseWorkItem?.cancel()
        launchBounceHeadroomCollapseWorkItem = nil
        for elem in renderedElements {
            if case .tile(let tileView) = elem {
                if animated {
                    tileView.stopLaunchBounce(animated: true)
                } else if cancelClickTapToo {
                    tileView.cancelAllBounceAnimationsImmediately()
                } else {
                    tileView.cancelLaunchBounceAnimationsImmediately()
                }
            }
        }
        if !animated {
            applyLaunchBounceHeadroom(active: false, amplitude: 0)
        }
    }

    private func applyLaunchBounceHeadroom(active: Bool, amplitude: CGFloat) {
        // Guard BEFORE mutating logical state so logical headroom and physical window frame
        // never diverge during a CoreDrag / FolderStack drag session (except during conceal/tearDown).
        if isRevealed && !canMutateGeometryNow {
            needsDeferredWindowFrameSync = true
            updateLaunchBouncePassthroughTimer()
            return
        }
        let targetAmp = active ? amplitude : 0
        let changed = (hasActiveLaunchBounce != active) || (abs(activeLaunchBounceAmplitude - targetAmp) > 0.25)
        guard changed else {
            updateLaunchBouncePassthroughTimer()
            return
        }
        hasActiveLaunchBounce = active
        activeLaunchBounceAmplitude = targetAmp
        needsDeferredWindowFrameSync = false
        updateLaunchBouncePassthroughTimer()

        guard let screen = assignedScreen else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        positionWindowFrame(on: screen)
        if isRevealed && isVisible {
            slidingContainer.frame.origin = revealedSlidingOrigin()
        }
        renderCurrentWaveFrame()
        CATransaction.commit()
        if isRevealed && isVisible {
            syncMousePassthrough(at: NSEvent.mouseLocation)
        }
        MultiScreenController.shared.refreshMouseMonitorState()
    }

    private var rootFolderHoverWorkItem: DispatchWorkItem?
    private var pendingRootFolderHoverKey: String?

    func cancelPendingRootFolderHover() {
        rootFolderHoverWorkItem?.cancel()
        rootFolderHoverWorkItem = nil
        pendingRootFolderHoverKey = nil
        FolderStackController.shared.cancelPendingHoverPresentation(for: self)
    }

    private func folderTile(atScreenPoint screenPoint: NSPoint) -> (tile: DockTileView, url: URL, config: DockFolderStackConfig?)? {
        guard isRevealed, isVisible else { return nil }
        let winPt = convertPoint(fromScreen: screenPoint)
        for elem in renderedElements {
            if case .tile(let tileView) = elem,
               case .directoryOrFile(let url, let isDir, let stackCfg) = tileView.item.kind,
               isDir {
                let ptInTile = tileView.convert(winPt, from: nil)
                if tileView.bounds.contains(ptInTile) {
                    return (tileView, url, stackCfg)
                }
            }
        }
        return nil
    }

    private func evaluateRootFolderHover(at screenPoint: NSPoint, isSwitchingOpenStack: Bool) {
        guard isRevealed,
              !isContextMenuOpen,
              !isDragDestinationActive,
              !FolderStackController.shared.isDraggingFile else {
            cancelPendingRootFolderHover()
            return
        }
        guard isSwitchingOpenStack || DockSettings.shared.hoverOpensFolderStacks else {
            cancelPendingRootFolderHover()
            return
        }
        guard let hit = folderTile(atScreenPoint: screenPoint) else {
            cancelPendingRootFolderHover()
            return
        }
        if FolderStackController.shared.isPresented(for: hit.url, on: self) {
            cancelPendingRootFolderHover()
            return
        }
        let hoverKey = hit.url.standardizedFileURL.path
        if pendingRootFolderHoverKey == hoverKey {
            return
        }

        cancelPendingRootFolderHover()
        pendingRootFolderHoverKey = hoverKey
        let dwell: TimeInterval = isSwitchingOpenStack ? 0.11 : 0.24
        let targetTile = hit.tile
        let targetURL = hit.url
        let targetConfig = hit.config

        let work = DispatchWorkItem { [weak self, weak targetTile] in
            guard let self = self,
                  let targetTile = targetTile,
                  self.isRevealed,
                  !self.isContextMenuOpen,
                  !self.isDragDestinationActive,
                  !FolderStackController.shared.isDraggingFile else {
                return
            }
            self.rootFolderHoverWorkItem = nil

            let stillEnabled = isSwitchingOpenStack ? self.isFolderStackOpen : (DockSettings.shared.hoverOpensFolderStacks || self.isFolderStackOpen)
            guard stillEnabled else {
                self.pendingRootFolderHoverKey = nil
                return
            }

            let livePt = NSEvent.mouseLocation
            let liveWinPt = self.convertPoint(fromScreen: livePt)
            let ptInTile = targetTile.convert(liveWinPt, from: nil)
            guard targetTile.bounds.contains(ptInTile) else {
                self.pendingRootFolderHoverKey = nil
                return
            }

            let rectInWin = self.slidingContainer.convert(targetTile.liveIconFrameInSuperview, to: nil)
            let anchorScreenRect = self.convertToScreen(rectInWin)
            // Keep `pendingRootFolderHoverKey` active while async directory I/O runs so jittery pointer
            // moves inside this same tile never re-trigger duplicate reads; leaving the tile cancels it!
            FolderStackController.shared.presentFromHover(
                folderURL: targetURL,
                title: targetTile.item.label,
                dockConfig: targetConfig,
                anchorScreenRect: anchorScreenRect,
                on: self.assignedScreen ?? self.screen,
                barPanel: self,
                sourceTile: targetTile,
                isSwitchingOpenStack: isSwitchingOpenStack
            )
        }
        rootFolderHoverWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + dwell, execute: work)
    }

    private let slidingContainer = NSView()
    private let shadowCarrier = NSView()
    private let backgroundView = NSVisualEffectView()
    private let itemsContainer = NSView()

    private(set) var currentItems: [DockItem] = []
    private var renderedElements: [RenderedBarElement] = []
    private var cachedWaveSlotInputs: [DockLayoutMath.WaveSlotInput] = []
    private var lastStructuralSignature: [String] = []
    private var lastEffectiveIconSize: CGFloat = 0
    private(set) var currentBarSize: NSSize = NSSize(width: 400, height: 52)
    private(set) var currentEdge: DockScreenEdge = .bottom
    private var lastRenderedEdge: DockScreenEdge = .bottom
    var currentBarRightEdgeX: CGFloat { currentBarSize.height + activeTopHeadroom }

    private var waveEnvelope: CGFloat = 0.0
    private var targetWaveEnvelope: CGFloat = 0.0
    private var lastCursorXInContainer: CGFloat?
    private var envelopeTimer: Timer?
    private var lastEnvelopeTickTime: CFTimeInterval = 0
    private var activeHoverGlobalMonitor: Any?
    private var activeHoverLocalMonitor: Any?

    init(screen: NSScreen) {
        self.assignedScreen = screen
        super.init(
            contentRect: NSRect(x: screen.frame.midX - 200, y: screen.frame.minY, width: 400, height: 80),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isOpaque = false
        backgroundColor = .clear
        hasShadow = false // Sombra gestionada por CALayer dentro de slidingContainer para recortar limpio en monitores apilados
        hidesOnDeactivate = false
        isMovable = false
        ignoresMouseEvents = true
        acceptsMouseMovedEvents = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)))
        applyCollectionBehavior()

        let root = ClippedPassthroughRootView(frame: NSRect(x: 0, y: 0, width: 400, height: 80))
        root.wantsLayer = true
        root.layer?.masksToBounds = true // Evita que la animación invada jamás el monitor inferior
        root.slidingContainer = slidingContainer
        root.barBackgroundView = backgroundView
        root.tilesContainerView = itemsContainer
        contentView = root

        slidingContainer.wantsLayer = true
        slidingContainer.layer?.masksToBounds = false
        root.addSubview(slidingContainer)

        shadowCarrier.wantsLayer = true
        shadowCarrier.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.01).cgColor
        shadowCarrier.layer?.cornerRadius = 17
        shadowCarrier.layer?.cornerCurve = .continuous
        shadowCarrier.layer?.shadowColor = NSColor.black.cgColor
        shadowCarrier.layer?.shadowOpacity = 0.22
        shadowCarrier.layer?.shadowRadius = 7
        shadowCarrier.layer?.shadowOffset = CGSize(width: 0, height: -2.5)
        slidingContainer.addSubview(shadowCarrier)

        backgroundView.blendingMode = .behindWindow
        backgroundView.state = .active
        backgroundView.wantsLayer = true
        backgroundView.layer?.cornerRadius = 17
        backgroundView.layer?.cornerCurve = .continuous
        backgroundView.layer?.masksToBounds = true
        backgroundView.layer?.borderWidth = 0.8
        applyThemeAppearance()
        slidingContainer.addSubview(backgroundView)

        itemsContainer.wantsLayer = true
        itemsContainer.layer?.masksToBounds = false
        slidingContainer.addSubview(itemsContainer)
    }

    func applyThemeAppearance() {
        let palette = DockThemePalette.current
        appearance = palette.nsAppearance
        backgroundView.appearance = palette.nsAppearance
        backgroundView.material = palette.barMaterial
        backgroundView.layer?.borderColor = palette.barBorderColor.cgColor

        for elem in renderedElements {
            switch elem {
            case .separator(let sepView):
                sepView.layer?.backgroundColor = palette.separatorColor.cgColor
            case .tile(let tileView):
                tileView.updateRunningDot()
            case .spacer:
                break
            }
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        presentDockSettingsMenu(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        DockContextMenuController.shared.cancelPending()
        if event.modifierFlags.contains(.control) {
            presentDockSettingsMenu(with: event)
            return
        }
        super.mouseDown(with: event)
    }

    private func presentDockSettingsMenu(with event: NSEvent) {
        guard let settingsMenu = AppDelegate.shared?.buildFreshSettingsMenu(includeShortcuts: true),
              let targetView = contentView else { return }
        DockContextMenuController.shared.cancelPending()
        HoverBubbleController.shared.hide()
        WindowPreviewController.shared.dismiss(animated: false)
        isContextMenuOpen = true
        defer { isContextMenuOpen = false }
        NSMenu.popUpContextMenu(settingsMenu, with: event, for: targetView)
    }

    func applyCollectionBehavior() {
        var behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if DockSettings.shared.showOverFullScreen {
            behavior.insert(.fullScreenAuxiliary)
        }
        collectionBehavior = behavior
    }

    func updateContentAndGeometry(items: [DockItem], on screen: NSScreen, forceLayout: Bool = false) {
        // Defer ALL structural and geometric mutations while a Finder CoreDrag or FolderStack drag is
        // active so opening/closing another app mid-drag can never shift drop targets (e.g., Downloads <-> Trash).
        guard canMutateGeometryNow else {
            deferredContentUpdate = (items, screen, forceLayout || (deferredContentUpdate?.forceLayout == true))
            needsDeferredWindowFrameSync = true
            return
        }
        deferredContentUpdate = nil

        assignedScreen = screen
        currentEdge = DockSettings.shared.effectiveDockEdge(for: screen)
        applyCollectionBehavior()
        applyThemeAppearance()

        let preferredSize = DockSettings.shared.iconSize
        let maxBarSpan = (currentEdge.isVertical ? screen.frame.height : screen.frame.width) * 0.95
        let effectiveSize = computeEffectiveIconSize(items: items, preferred: preferredSize, maxWidth: maxBarSpan)
        let signature = DockLayoutMath.structuralSignature(for: items)

        let edgeChanged = (currentEdge != lastRenderedEdge)
        if edgeChanged {
            if isFolderStackOpen {
                FolderStackController.shared.dismiss(animated: false)
            }
            if isWindowPreviewOpen {
                WindowPreviewController.shared.dismiss(animated: false)
            }
            HoverBubbleController.shared.hide()
            stopVisualLaunchBounces(animated: false, cancelClickTapToo: true)
            isWindowExpandedForWave = false
            waveEnvelope = 0.0
            targetWaveEnvelope = 0.0
            lastCursorXInContainer = nil
            stopEnvelopeTimer()
            removeActiveHoverMonitors()
        }

        let needsStructuralRebuild = forceLayout
            || edgeChanged
            || signature != lastStructuralSignature
            || abs(effectiveSize - lastEffectiveIconSize) > 0.25

        if needsStructuralRebuild {
            currentItems = items
            lastStructuralSignature = signature
            lastEffectiveIconSize = effectiveSize
            lastRenderedEdge = currentEdge
            rebuildSubviews(items: items, iconSize: effectiveSize)
        } else if items != currentItems {
            currentItems = items
            updateTileStatesInPlace(items: items)
        }

        positionWindowFrame(on: screen)
        renderCurrentWaveFrame()

        if isRevealed {
            slidingContainer.frame.origin = revealedSlidingOrigin()
            slidingContainer.alphaValue = 1.0
            syncLaunchBounceAnimations()
            syncMousePassthrough(at: NSEvent.mouseLocation)
        }
    }

    private func revealedSlidingOrigin() -> NSPoint {
        let margin = DockSettings.shared.bottomMargin
        switch currentEdge {
        case .bottom:
            return NSPoint(x: 0, y: margin)
        case .left:
            return NSPoint(x: margin, y: 0)
        case .right:
            return NSPoint(x: 0, y: 0)
        }
    }

    private func hiddenSlidingOrigin() -> NSPoint {
        let margin = DockSettings.shared.bottomMargin
        switch currentEdge {
        case .bottom:
            return NSPoint(x: 0, y: -(currentBarSize.height + 10))
        case .left:
            return NSPoint(x: -(currentBarSize.height + 10), y: 0)
        case .right:
            return NSPoint(x: margin + currentBarSize.height + 10, y: 0)
        }
    }

    private func updateTileStatesInPlace(items: [DockItem]) {
        let nonSeparatorItems = items.filter { $0.kind.isTile }
        let tiles = renderedElements.compactMap { elem -> DockTileView? in
            if case .tile(let t) = elem { return t }
            return nil
        }
        guard tiles.count == nonSeparatorItems.count else {
            rebuildSubviews(items: items, iconSize: lastEffectiveIconSize)
            return
        }
        for (tile, item) in zip(tiles, nonSeparatorItems) {
            tile.update(item: item)
        }
    }

    // MARK: - 120 Hz Real-Time Cosine Magnification Wave & Precise Click-Through

    private func liveInteractiveIconFramesInSliding() -> [NSRect] {
        let waveActive = waveEnvelope > 0.01 && DockSettings.shared.hoverMagnification
        guard waveActive || hasActiveLaunchBounce else { return [] }
        var rects: [NSRect] = []
        rects.reserveCapacity(renderedElements.count)
        for elem in renderedElements {
            if case .tile(let tileView) = elem {
                if waveActive || tileView.isLaunchBouncing || tileView.isLaunchBounceSettling {
                    rects.append(tileView.livePresentedIconFrameInSuperview)
                }
            }
        }
        return rects
    }

    private func evaluatePointerInSliding(_ ptInSliding: NSPoint) -> (inside: Bool, cursorAlongAxis: CGFloat) {
        let hasProtrudingIcons = (waveEnvelope > 0.01 && DockSettings.shared.hoverMagnification) || hasActiveLaunchBounce
        let inside = DockLayoutMath.isPointInsideInteractiveDock(
            pointInSliding: ptInSliding,
            barFrame: backgroundView.frame,
            magnifiedIconFrames: hasProtrudingIcons ? liveInteractiveIconFramesInSliding() : [],
            edge: currentEdge,
            edgeMargin: DockSettings.shared.bottomMargin,
            isWaveActive: hasProtrudingIcons
        )
        switch currentEdge {
        case .bottom:
            return (inside, ptInSliding.x)
        case .left, .right:
            let containerSpan = max(slidingContainer.frame.height, currentBarSize.width)
            return (inside, containerSpan - ptInSliding.y)
        }
    }

    private func setWindowExpandedForWave(_ expanded: Bool) {
        guard isWindowExpandedForWave != expanded else { return }
        guard canMutateGeometryNow else {
            needsDeferredWindowFrameSync = true
            return
        }
        isWindowExpandedForWave = expanded
        guard let screen = assignedScreen else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        positionWindowFrame(on: screen)
        if isRevealed {
            slidingContainer.frame.origin = revealedSlidingOrigin()
        }
        renderCurrentWaveFrame()
        CATransaction.commit()
        MultiScreenController.shared.refreshMouseMonitorState()
    }

    /// Keeps the idle Dock panel tightly sized to the visible glass capsule with `ignoresMouseEvents = false`
    /// so Finder drag-and-drop (`CoreDrag`) to Trash/Downloads/Apps works natively on the first pixel while
    /// adjacent window controls (e.g. red Close button) sit completely outside the panel window.
    /// During the brief 90 ms wave settle or active launch bounce while expanded, transparent headroom passes clicks through immediately.
    func syncMousePassthrough(at screenPoint: NSPoint) {
        guard isRevealed, isVisible else {
            deferredDragEndWorkItem?.cancel()
            deferredDragEndWorkItem = nil
            isDragDestinationActive = false
            isPointerHoveringBar = false
            if !ignoresMouseEvents { ignoresMouseEvents = true }
            return
        }
        if isContextMenuModalPresented || isDragDestinationActive {
            if ignoresMouseEvents { ignoresMouseEvents = false }
            return
        }
        if FolderStackController.shared.isDraggingFile {
            if isWindowExpandedForWave {
                setWindowExpandedForWave(false)
            }
            if ignoresMouseEvents { ignoresMouseEvents = false }
            return
        }
        if needsDeferredWindowFrameSync || deferredContentUpdate != nil {
            reconcileDeferredUpdatesAfterDrag()
        }
        if !isWindowExpanded {
            // Tight idle window: always accept native clicks & Finder drops; only track hover inside the capsule
            if ignoresMouseEvents { ignoresMouseEvents = false }
            if frame.contains(screenPoint) {
                let winPt = convertPoint(fromScreen: screenPoint)
                let ptInSliding = slidingContainer.convert(winPt, from: nil)
                let eval = evaluatePointerInSliding(ptInSliding)
                if eval.inside {
                    if !hasBlockingPopup {
                        handlePointerInWindow(winPt, preEvaluated: eval)
                    } else if isFolderStackOpen && !isContextMenuOpen {
                        evaluateRootFolderHover(at: screenPoint, isSwitchingOpenStack: true)
                    }
                } else {
                    cancelPendingRootFolderHover()
                    if isWindowPreviewOpen {
                        WindowPreviewController.shared.handlePointerMoved(at: screenPoint, in: self)
                    } else {
                        WindowPreviewController.shared.cancelPendingHover(for: self)
                    }
                    if isPointerHoveringBar || targetWaveEnvelope > 0 {
                        handlePointerExitedBar()
                    }
                }
            } else {
                cancelPendingRootFolderHover()
                if isWindowPreviewOpen {
                    WindowPreviewController.shared.handlePointerMoved(at: screenPoint, in: self)
                } else {
                    WindowPreviewController.shared.cancelPendingHover(for: self)
                }
                if isPointerHoveringBar || targetWaveEnvelope > 0 {
                    handlePointerExitedBar()
                }
            }
            return
        }

        // Expanded for active magnification wave: exit and pass clicks through immediately when leaving capsule/icons
        if !frame.contains(screenPoint) {
            cancelPendingRootFolderHover()
            if isWindowPreviewOpen {
                WindowPreviewController.shared.handlePointerMoved(at: screenPoint, in: self)
            } else {
                WindowPreviewController.shared.cancelPendingHover(for: self)
            }
            if isPointerHoveringBar || targetWaveEnvelope > 0 {
                handlePointerExitedBar()
            } else if !ignoresMouseEvents {
                ignoresMouseEvents = true
            }
            return
        }
        let winPt = convertPoint(fromScreen: screenPoint)
        let ptInSliding = slidingContainer.convert(winPt, from: nil)
        let eval = evaluatePointerInSliding(ptInSliding)
        if eval.inside {
            if ignoresMouseEvents { ignoresMouseEvents = false }
            if !hasBlockingPopup {
                handlePointerInWindow(winPt, preEvaluated: eval)
            } else if isFolderStackOpen && !isContextMenuOpen {
                evaluateRootFolderHover(at: screenPoint, isSwitchingOpenStack: true)
            }
        } else {
            cancelPendingRootFolderHover()
            if isWindowPreviewOpen {
                WindowPreviewController.shared.handlePointerMoved(at: screenPoint, in: self)
            } else {
                WindowPreviewController.shared.cancelPendingHover(for: self)
            }
            if !ignoresMouseEvents { ignoresMouseEvents = true }
            if isPointerHoveringBar || targetWaveEnvelope > 0 {
                handlePointerExitedBar()
            }
        }
    }

    private func reconcileDeferredUpdatesAfterDrag() {
        guard canMutateGeometryNow else { return }
        if let pending = deferredContentUpdate {
            deferredContentUpdate = nil
            needsDeferredWindowFrameSync = false
            if isWindowExpandedForWave && targetWaveEnvelope == 0 && waveEnvelope <= 0.001 {
                setWindowExpandedForWave(false)
            }
            updateContentAndGeometry(items: pending.items, on: pending.screen, forceLayout: pending.forceLayout)
            return
        }
        if needsDeferredWindowFrameSync {
            needsDeferredWindowFrameSync = false
            if isWindowExpandedForWave && targetWaveEnvelope == 0 && waveEnvelope <= 0.001 {
                setWindowExpandedForWave(false)
            }
            if let screen = assignedScreen {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                positionWindowFrame(on: screen)
                if isRevealed {
                    slidingContainer.frame.origin = revealedSlidingOrigin()
                }
                renderCurrentWaveFrame()
                CATransaction.commit()
            }
            syncLaunchBounceAnimations()
        }
    }

    func beginDragDestination(at winPoint: NSPoint) {
        deferredDragEndWorkItem?.cancel()
        deferredDragEndWorkItem = nil
        isDragDestinationActive = true
        stopLaunchBouncePassthroughTimer()
        WindowPreviewController.shared.dismiss(animated: false)
        if ignoresMouseEvents { ignoresMouseEvents = false }
        // Do NOT resize/expand the NSPanel during a Finder CoreDrag session, which can bounce draggingExited.
        let ptInSliding = slidingContainer.convert(winPoint, from: nil)
        let eval = evaluatePointerInSliding(ptInSliding)
        isPointerHoveringBar = true
        lastCursorXInContainer = eval.cursorAlongAxis
        targetWaveEnvelope = 0.0
        waveEnvelope = 0.0
        stopEnvelopeTimer()
        renderCurrentWaveFrame()
    }

    /// Defers ending the CoreDrag freeze while the mouse button remains held down near the Dock
    /// (e.g., dragging slowly across a separator or spacer between tiles), and reconciles cleanly
    /// as soon as the button is released or the drag genuinely leaves the Dock neighborhood.
    func scheduleDragDestinationEnd() {
        deferredDragEndWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.deferredDragEndWorkItem = nil
            guard self.isDragDestinationActive else { return }
            if DockLaunchBounceMath.shouldKeepDragFreezeAlive(
                pressedMouseButtons: UInt(NSEvent.pressedMouseButtons),
                pointerInScreen: NSEvent.mouseLocation,
                panelFrame: self.frame
            ) {
                self.scheduleDragDestinationEnd()
                return
            }
            self.endDragDestinationAndResync()
        }
        deferredDragEndWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + DockLaunchBounceMath.dragExitDebounceDuration, execute: work)
    }

    func resetHoverAfterDrag() {
        deferredDragEndWorkItem?.cancel()
        deferredDragEndWorkItem = nil
        isPointerHoveringBar = false
        targetWaveEnvelope = 0.0
        waveEnvelope = 0.0
        lastCursorXInContainer = nil
        stopEnvelopeTimer()
        HoverBubbleController.shared.hide()
        // Wait for endDragDestinationAndResync() (after isDragDestinationActive=false) to shrink the panel safely.
        needsDeferredWindowFrameSync = true
        renderCurrentWaveFrame()
    }

    func endDragDestinationAndResync() {
        deferredDragEndWorkItem?.cancel()
        deferredDragEndWorkItem = nil
        isDragDestinationActive = false
        reconcileDeferredUpdatesAfterDrag()
        if isRevealed {
            syncLaunchBounceAnimations()
            if !isWindowExpanded {
                ignoresMouseEvents = false
            }
        }
        syncMousePassthrough(at: NSEvent.mouseLocation)
    }

    func handlePointerInWindow(_ winPoint: NSPoint, preEvaluated: (inside: Bool, cursorAlongAxis: CGFloat)? = nil) {
        guard isRevealed else { return }
        if isFolderStackOpen && !isContextMenuOpen {
            evaluateRootFolderHover(at: NSEvent.mouseLocation, isSwitchingOpenStack: true)
            return
        }
        guard !hasBlockingPopup else { return }
        if isDragDestinationActive {
            let ptInSliding = slidingContainer.convert(winPoint, from: nil)
            let eval = evaluatePointerInSliding(ptInSliding)
            isPointerHoveringBar = true
            lastCursorXInContainer = eval.cursorAlongAxis
            renderCurrentWaveFrame()
            return
        }

        let initialEval: (inside: Bool, cursorAlongAxis: CGFloat)
        if let pre = preEvaluated {
            initialEval = pre
        } else {
            let ptInSliding = slidingContainer.convert(winPoint, from: nil)
            initialEval = evaluatePointerInSliding(ptInSliding)
        }

        guard initialEval.inside else {
            handlePointerExitedBar()
            return
        }

        var cursorAlongAxis = initialEval.cursorAlongAxis
        if DockSettings.shared.hoverMagnification && !isWindowExpandedForWave {
            setWindowExpandedForWave(true)
            let expandedWinPt = convertPoint(fromScreen: NSEvent.mouseLocation)
            let expandedSlidingPt = slidingContainer.convert(expandedWinPt, from: nil)
            cursorAlongAxis = evaluatePointerInSliding(expandedSlidingPt).cursorAlongAxis
        }

        if ignoresMouseEvents { ignoresMouseEvents = false }
        isPointerHoveringBar = true
        lastCursorXInContainer = cursorAlongAxis
        targetWaveEnvelope = DockSettings.shared.hoverMagnification ? 1.0 : 0.0
        renderCurrentWaveFrame()
        ensureEnvelopeTimerIfNeeded()
        evaluateRootFolderHover(at: NSEvent.mouseLocation, isSwitchingOpenStack: false)
        MultiScreenController.shared.refreshMouseMonitorState()
    }

    func handlePointerExitedBar() {
        cancelPendingRootFolderHover()
        WindowPreviewController.shared.handlePointerExitedBar(self)
        removeActiveHoverMonitors()
        isPointerHoveringBar = false
        targetWaveEnvelope = 0.0
        HoverBubbleController.shared.hide()
        if waveEnvelope <= 0.001 {
            waveEnvelope = 0.0
            lastCursorXInContainer = nil
            stopEnvelopeTimer()
            setWindowExpandedForWave(false)
            if isRevealed {
                if !isWindowExpanded {
                    ignoresMouseEvents = false
                } else {
                    syncMousePassthrough(at: NSEvent.mouseLocation)
                }
            }
            renderCurrentWaveFrame()
            MultiScreenController.shared.refreshMouseMonitorState()
        } else {
            // While the expanded panel finishes its 90 ms settle, pass clicks in headroom through immediately
            if isWindowExpanded && !isContextMenuOpen && !isDragDestinationActive && !FolderStackController.shared.isDraggingFile {
                ignoresMouseEvents = true
            }
            ensureEnvelopeTimerIfNeeded()
        }
    }

    private func removeActiveHoverMonitors() {
        if let g = activeHoverGlobalMonitor {
            NSEvent.removeMonitor(g)
            activeHoverGlobalMonitor = nil
        }
        if let l = activeHoverLocalMonitor {
            NSEvent.removeMonitor(l)
            activeHoverLocalMonitor = nil
        }
    }

    private func ensureEnvelopeTimerIfNeeded() {
        guard abs(waveEnvelope - targetWaveEnvelope) > 0.002 else {
            waveEnvelope = targetWaveEnvelope
            if targetWaveEnvelope == 0 {
                lastCursorXInContainer = nil
            }
            stopEnvelopeTimer()
            return
        }
        guard envelopeTimer == nil else { return }
        lastEnvelopeTickTime = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            self?.tickWaveEnvelope()
        }
        RunLoop.main.add(timer, forMode: .common)
        envelopeTimer = timer
    }

    private func stopEnvelopeTimer() {
        envelopeTimer?.invalidate()
        envelopeTimer = nil
    }

    private func tickWaveEnvelope() {
        let now = CACurrentMediaTime()
        let dt = min(0.05, max(0.001, now - lastEnvelopeTickTime))
        lastEnvelopeTickTime = now

        // Verify pointer hasn't left the bar during fast cross-display flicks
        if targetWaveEnvelope > 0 {
            let liveWinPt = convertPoint(fromScreen: NSEvent.mouseLocation)
            let ptInSliding = slidingContainer.convert(liveWinPt, from: nil)
            let eval = evaluatePointerInSliding(ptInSliding)
            if eval.inside {
                lastCursorXInContainer = eval.cursorAlongAxis
            } else {
                isPointerHoveringBar = false
                targetWaveEnvelope = 0.0
                removeActiveHoverMonitors()
                if !isContextMenuOpen && !isDragDestinationActive && !FolderStackController.shared.isDraggingFile && !ignoresMouseEvents {
                    ignoresMouseEvents = true
                }
                HoverBubbleController.shared.hide()
            }
        }

        if waveEnvelope < targetWaveEnvelope {
            // Crisp 55 ms bloom on entry with exponential ease-out feel
            let step = CGFloat(dt / 0.055)
            waveEnvelope = min(targetWaveEnvelope, waveEnvelope + max(step, (targetWaveEnvelope - waveEnvelope) * 0.38))
        } else if waveEnvelope > targetWaveEnvelope {
            // Smooth 90 ms settle when leaving the bar
            let step = CGFloat(dt / 0.090)
            waveEnvelope = max(targetWaveEnvelope, waveEnvelope - max(step * 0.65, (waveEnvelope - targetWaveEnvelope) * 0.28))
        }

        if abs(waveEnvelope - targetWaveEnvelope) <= 0.003 {
            waveEnvelope = targetWaveEnvelope
            if targetWaveEnvelope == 0 {
                lastCursorXInContainer = nil
                stopEnvelopeTimer()
                setWindowExpandedForWave(false)
                if isRevealed {
                    if !isWindowExpanded {
                        ignoresMouseEvents = false
                    } else {
                        syncMousePassthrough(at: NSEvent.mouseLocation)
                    }
                }
                MultiScreenController.shared.refreshMouseMonitorState()
            } else {
                stopEnvelopeTimer()
            }
        }

        renderCurrentWaveFrame()
    }

    private func renderCurrentWaveFrame() {
        guard !renderedElements.isEmpty, lastEffectiveIconSize > 0 else { return }
        let containerSpan = max(
            currentEdge.isVertical ? slidingContainer.frame.height : slidingContainer.frame.width,
            currentBarSize.width
        )
        let effectiveCursorPos = (targetWaveEnvelope > 0 || waveEnvelope > 0.001 || isPointerHoveringBar)
            ? lastCursorXInContainer
            : nil

        let layout = DockLayoutMath.computeWaveLayout(
            slots: cachedWaveSlotInputs,
            baseIconSize: lastEffectiveIconSize,
            containerWidth: containerSpan,
            cursorXInContainer: effectiveCursorPos,
            envelope: DockSettings.shared.hoverMagnification ? waveEnvelope : 0.0
        )

        let bgFrame: NSRect
        switch currentEdge {
        case .bottom:
            bgFrame = NSRect(
                x: layout.barOriginXInContainer,
                y: 0,
                width: layout.barWidth,
                height: currentBarSize.height
            )
        case .left:
            let bgMinY = containerSpan - (layout.barOriginXInContainer + layout.barWidth)
            bgFrame = NSRect(
                x: 0,
                y: bgMinY,
                width: currentBarSize.height,
                height: layout.barWidth
            )
        case .right:
            let bgMinY = containerSpan - (layout.barOriginXInContainer + layout.barWidth)
            bgFrame = NSRect(
                x: activeTopHeadroom,
                y: bgMinY,
                width: currentBarSize.height,
                height: layout.barWidth
            )
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if backgroundView.frame != bgFrame {
            backgroundView.frame = bgFrame
            shadowCarrier.frame = bgFrame
            shadowCarrier.layer?.shadowPath = CGPath(
                roundedRect: shadowCarrier.bounds,
                cornerWidth: 17,
                cornerHeight: 17,
                transform: nil
            )
        }

        let sepLength = max(18, lastEffectiveIconSize - 4)
        for (idx, elem) in renderedElements.enumerated() where idx < layout.slots.count {
            let slot = layout.slots[idx]
            if currentEdge == .bottom {
                let x = layout.barOriginXInContainer + slot.tileOriginX
                switch elem {
                case .separator(let sepView):
                    sepView.frame = NSRect(x: x + 5.0, y: 10, width: 1, height: sepLength)
                case .spacer:
                    break
                case .tile(let tileView):
                    tileView.applyWaveState(
                        slotOriginX: x,
                        slotWidth: slot.slotWidth,
                        magIconSize: slot.iconSize,
                        liftY: slot.liftY,
                        edge: .bottom
                    )
                }
            } else {
                let slotY = containerSpan - (layout.barOriginXInContainer + slot.tileOriginX + slot.slotWidth)
                switch elem {
                case .separator(let sepView):
                    let sepX = (currentEdge == .left) ? 10.0 : (bgFrame.maxX - 10.0 - sepLength)
                    sepView.frame = NSRect(x: sepX, y: slotY + 5.0, width: sepLength, height: 1)
                case .spacer:
                    break
                case .tile(let tileView):
                    tileView.applyWaveState(
                        slotOriginX: slotY,
                        slotWidth: slot.slotWidth,
                        magIconSize: slot.iconSize,
                        liftY: slot.liftY,
                        edge: currentEdge,
                        rightBarMaxX: bgFrame.maxX
                    )
                }
            }
        }
        CATransaction.commit()

        if !hasBlockingPopup,
           !FolderStackController.shared.isVisible,
           isPointerHoveringBar,
           let hIdx = layout.hoveredSlotIndex,
           hIdx < renderedElements.count,
           case .tile(let hoveredTile) = renderedElements[hIdx] {
            if !isDragDestinationActive {
                WindowPreviewController.shared.handleHoverOnTile(hoveredTile, in: self)
            }
            if isWindowPreviewOpen {
                HoverBubbleController.shared.hide()
            } else {
                let rectInWin = slidingContainer.convert(hoveredTile.liveIconFrameInSuperview, to: nil)
                var screenRect = convertToScreen(rectInWin)
                if hoveredTile.isLaunchBouncing || hoveredTile.isLaunchBounceSettling {
                    let amp = ceil(hoveredTile.currentLaunchBounceAmplitude)
                    switch currentEdge {
                    case .bottom:
                        screenRect.size.height += amp
                    case .left:
                        screenRect.size.width += amp
                    case .right:
                        screenRect.origin.x -= amp
                        screenRect.size.width += amp
                    }
                }
                HoverBubbleController.shared.show(text: hoveredTile.item.label, above: screenRect, on: screen, edge: currentEdge)
            }
        } else {
            if isPointerHoveringBar {
                WindowPreviewController.shared.cancelPendingHover(for: self)
                if isWindowPreviewOpen {
                    WindowPreviewController.shared.handlePointerMoved(at: NSEvent.mouseLocation, in: self)
                }
            }
            HoverBubbleController.shared.hide()
        }
    }

    // MARK: - Animated Reveal & Conceal

    func reveal(animated: Bool, on screen: NSScreen) {
        animationToken &+= 1
        // Consume any deferred structural update preserved across a prior conceal() before sliding in (Codex P2-R3-03).
        if let pending = deferredContentUpdate, canMutateGeometryNow {
            deferredContentUpdate = nil
            needsDeferredWindowFrameSync = false
            updateContentAndGeometry(items: pending.items, on: screen, forceLayout: pending.forceLayout)
        }
        isRevealed = true
        isWindowExpandedForWave = false
        ignoresMouseEvents = false

        positionWindowFrame(on: screen)
        renderCurrentWaveFrame()
        syncLaunchBounceAnimations()

        let targetOrigin = revealedSlidingOrigin()
        let hiddenOrigin = hiddenSlidingOrigin()

        // If concealed half-way, animate smoothly from current slidingContainer origin; if fully ordered out, start from hiddenOrigin.
        if !isVisible {
            slidingContainer.frame.origin = animated ? hiddenOrigin : targetOrigin
            slidingContainer.alphaValue = animated ? 0.0 : 1.0
            orderFrontRegardless()
        }

        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.15
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.30, 1.0)
                slidingContainer.animator().frame.origin = targetOrigin
                slidingContainer.animator().alphaValue = 1.0
            }, completionHandler: { [weak self] in
                guard let self = self, self.isRevealed else { return }
                self.syncMousePassthrough(at: NSEvent.mouseLocation)
            })
        } else {
            slidingContainer.frame.origin = targetOrigin
            slidingContainer.alphaValue = 1.0
            syncMousePassthrough(at: NSEvent.mouseLocation)
        }
    }

    func conceal(animated: Bool, onConcealed: (() -> Void)? = nil) {
        cancelPendingRootFolderHover()
        DockContextMenuController.shared.cancelPending(for: self)
        if isWindowPreviewOpen {
            WindowPreviewController.shared.dismiss(animated: false)
        } else {
            WindowPreviewController.shared.cancelPendingHover(for: self)
        }
        if isFolderStackOpen && !FolderStackController.shared.isDraggingFile {
            FolderStackController.shared.dismiss(animated: false)
        }
        guard isRevealed || isVisible else {
            onConcealed?()
            return
        }
        animationToken &+= 1
        let token = animationToken
        isRevealed = false
        deferredDragEndWorkItem?.cancel()
        deferredDragEndWorkItem = nil
        isDragDestinationActive = false
        isPointerHoveringBar = false
        ignoresMouseEvents = true

        removeActiveHoverMonitors()
        stopEnvelopeTimer()
        waveEnvelope = 0.0
        targetWaveEnvelope = 0.0
        lastCursorXInContainer = nil
        let wasExpanded = isWindowExpanded
        // Preserve `deferredContentUpdate` across conceal() so any structural update deferred during a
        // drag (including multi-monitor FolderStack drags) is replayed cleanly on next reveal() or drag end;
        // only tearDown() discards it permanently (Codex P2-R3-03).
        stopLaunchBouncePassthroughTimer()
        stopVisualLaunchBounces(animated: false, cancelClickTapToo: true)
        if isWindowExpandedForWave {
            // Re-anchor window + slidingContainer atomically before starting the conceal slide
            // so the Dock bar never jumps 37-54 pt sideways on frame 1 of hiding!
            setWindowExpandedForWave(false)
        } else if !wasExpanded {
            renderCurrentWaveFrame()
        }
        if wasExpanded && isVisible {
            slidingContainer.frame.origin = revealedSlidingOrigin()
        }
        HoverBubbleController.shared.hide()

        let hiddenOrigin = hiddenSlidingOrigin()

        if !animated || !isVisible {
            slidingContainer.frame.origin = hiddenOrigin
            slidingContainer.alphaValue = 0.0
            orderOut(nil)
            onConcealed?()
            return
        }

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            slidingContainer.animator().frame.origin = hiddenOrigin
            slidingContainer.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            guard let self = self else { return }
            if self.animationToken == token && !self.isRevealed {
                self.orderOut(nil)
                onConcealed?()
            }
        })
    }

    // MARK: - Trigger & Keep-Alive Zones on Screen

    func triggerZone(on screen: NSScreen, hasScreenBelow: Bool) -> NSRect {
        DockLayoutMath.triggerZone(
            screenFrame: screen.frame,
            barSize: currentBarSize,
            hasScreenBelow: hasScreenBelow,
            edge: currentEdge
        )
    }

    func keepAliveZone(on screen: NSScreen) -> NSRect {
        DockLayoutMath.keepAliveZone(
            screenFrame: screen.frame,
            barSize: currentBarSize,
            bottomMargin: DockSettings.shared.bottomMargin,
            edge: currentEdge
        )
    }

    func presentedInteractiveIconScreenRects() -> [NSRect] {
        guard isRevealed, isVisible, (hasActiveLaunchBounce || isWindowExpandedForWave) else { return [] }
        return liveInteractiveIconFramesInSliding().map { rectInSliding in
            let rectInWin = slidingContainer.convert(rectInSliding, to: nil)
            return convertToScreen(rectInWin)
        }
    }

    func isPointerInsideKeepAlive(at screenPoint: NSPoint, on screen: NSScreen) -> Bool {
        DockLaunchBounceMath.isPointerInsideAutoHideKeepAlive(
            pointerInScreen: screenPoint,
            staticKeepAliveZone: keepAliveZone(on: screen),
            presentedInteractiveIconRectsInScreen: presentedInteractiveIconScreenRects(),
            hasActivePopup: hasActivePopup
        )
    }

    func dodgeZone(on screen: NSScreen) -> NSRect {
        DockLayoutMath.dockDodgeZone(
            screenFrame: screen.frame,
            barSize: currentBarSize,
            bottomMargin: DockSettings.shared.bottomMargin,
            edge: currentEdge
        )
    }

    // MARK: - Layout Calculations

    private func computeEffectiveIconSize(items: [DockItem], preferred: CGFloat, maxWidth: CGFloat) -> CGFloat {
        DockLayoutMath.computeEffectiveIconSize(items: items, preferred: preferred, maxWidth: maxWidth)
    }

    private func barSize(for items: [DockItem], iconSize: CGFloat) -> NSSize {
        DockLayoutMath.barSize(for: items, iconSize: iconSize)
    }

    private func rebuildSubviews(items: [DockItem], iconSize: CGFloat) {
        cancelPendingRootFolderHover()
        DockContextMenuController.shared.cancelPending(for: self)
        itemsContainer.subviews.forEach { $0.removeFromSuperview() }
        renderedElements.removeAll(keepingCapacity: true)
        cachedWaveSlotInputs.removeAll(keepingCapacity: true)

        let barSz = barSize(for: items, iconSize: iconSize)
        currentBarSize = barSz
        let pg = DockLayoutMath.tilePadAndGap(for: iconSize)

        var cursorX: CGFloat = 9
        var lastWasSlotWithGap = false
        for item in items {
            switch item.kind {
            case .separator:
                if lastWasSlotWithGap {
                    cursorX -= pg.gap
                }
                let sepView = NSView(frame: NSRect(
                    x: cursorX + 5.0,
                    y: 10,
                    width: 1,
                    height: max(18, iconSize - 4)
                ))
                sepView.wantsLayer = true
                sepView.layer?.backgroundColor = DockThemePalette.current.separatorColor.cgColor
                itemsContainer.addSubview(sepView)
                renderedElements.append(.separator(sepView))
                cachedWaveSlotInputs.append(.init(kind: .separator))
                cursorX += 11
                lastWasSlotWithGap = false
            case .spacer(let isSmall):
                renderedElements.append(.spacer)
                cachedWaveSlotInputs.append(.init(kind: .spacer(isSmall: isSmall)))
                cursorX += DockLayoutMath.spacerWidth(isSmall: isSmall, baseIconSize: iconSize, pad: pg.pad) + pg.gap
                lastWasSlotWithGap = true
            case .finder, .application, .directoryOrFile, .trash:
                let tile = DockTileView(item: item, iconSize: iconSize, tilePadX: pg.pad)
                tile.frame.origin = NSPoint(x: cursorX, y: 1)
                itemsContainer.addSubview(tile)
                renderedElements.append(.tile(tile))
                cachedWaveSlotInputs.append(.init(kind: .tile))
                cursorX += tile.frame.width + pg.gap
                lastWasSlotWithGap = true
            }
        }
    }

    private func positionWindowFrame(on screen: NSScreen) {
        let margin = DockSettings.shared.bottomMargin
        let targetFrame = DockLayoutMath.panelWindowFrame(
            screenFrame: screen.frame,
            barSize: currentBarSize,
            edge: currentEdge,
            margin: margin,
            topHeadroom: activeTopHeadroom,
            sideHeadroom: activeSideHeadroom
        )
        let crossThickness = currentBarSize.height + activeTopHeadroom

        switch currentEdge {
        case .bottom:
            slidingContainer.frame.size = NSSize(width: targetFrame.width, height: crossThickness)
            itemsContainer.frame = NSRect(x: 0, y: 0, width: targetFrame.width, height: crossThickness)
        case .left, .right:
            slidingContainer.frame.size = NSSize(width: crossThickness, height: targetFrame.height)
            itemsContainer.frame = NSRect(x: 0, y: 0, width: crossThickness, height: targetFrame.height)
        }
        if frame != targetFrame {
            setFrame(targetFrame, display: true)
        }
    }
}
