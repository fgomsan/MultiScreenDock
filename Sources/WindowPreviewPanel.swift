import Cocoa
import QuartzCore
import ApplicationServices
#if !APP_STORE
import ScreenCaptureKit
#endif

// MARK: - Pure Data Models & Testable Layout / Matching Engine (Issue #14 · v1.12.0)

struct WindowPreviewDescriptor: Equatable, Sendable {
    let id: String
    let pid: pid_t
    let windowID: CGWindowID
    let title: String
    let frameQuartz: CGRect
    let isMinimized: Bool
    let isFocused: Bool
    let screenIndex: Int?
    let canRaise: Bool
    let canClose: Bool
    let canMinimize: Bool

    var aspectRatio: CGFloat {
        guard frameQuartz.width > 1, frameQuartz.height > 1 else { return 16.0 / 10.0 }
        let raw = frameQuartz.width / frameQuartz.height
        return min(max(raw, 0.55), 2.6)
    }
}

struct WindowPreviewAXRawEntry: Equatable, Sendable {
    let index: Int
    let title: String
    let frameQuartz: CGRect
    let isMinimized: Bool
    let isFocused: Bool
    let canClose: Bool
    let canMinimize: Bool
}

struct WindowPreviewCGRawEntry: Equatable, Sendable {
    let windowID: CGWindowID
    let title: String
    let frameQuartz: CGRect
    let isOnScreen: Bool
    let layer: Int
}

struct WindowPreviewPopoverLayout: Equatable, Sendable {
    let windowFrame: NSRect
    let cardFrames: [NSRect]
    let contentSize: NSSize
    let scrollViewportFrame: NSRect
    let footerFrame: NSRect?
    let needsScroll: Bool
    let isVerticalStack: Bool
    let cardSize: NSSize
}

enum WindowPreviewMath {
    static let maxPreviewWindows = 12

    // Thumbnail card geometry (when Screen Recording live thumbnails are active)
    static let thumbCardWidth: CGFloat = 224.0
    static let thumbCardHeight: CGFloat = 178.0
    static let thumbImageInset: CGFloat = 8.0
    static let thumbImageHeight: CGFloat = 126.0

    // Compact title card geometry (Accessibility-only fallback without Screen Recording)
    static let compactCardWidth: CGFloat = 248.0
    static let compactCardHeight: CGFloat = 56.0

    static let cardGap: CGFloat = 10.0
    static let containerPadding: CGFloat = 12.0
    static let footerHeight: CGFloat = 26.0
    static let footerGap: CGFloat = 8.0
    static let anchorGap: CGFloat = 10.0
    static let screenMargin: CGFloat = 12.0

    static func sanitizeTitle(_ raw: String?, appName: String) -> String {
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? appName : trimmed
    }

    static func frameL1Distance(_ a: CGRect, _ b: CGRect) -> CGFloat {
        abs(a.origin.x - b.origin.x)
            + abs(a.origin.y - b.origin.y)
            + abs(a.size.width - b.size.width)
            + abs(a.size.height - b.size.height)
    }

    /// Computes a deterministic 1-based display index for a Quartz window rect against AppKit screen frames.
    static func displayIndex(
        forQuartzFrame quartzFrame: CGRect,
        screenFramesAppKit: [NSRect],
        primaryScreenHeight: CGFloat
    ) -> Int? {
        guard !screenFramesAppKit.isEmpty,
              quartzFrame.width >= 40,
              quartzFrame.height >= 40 else {
            return nil
        }
        let akRect = DockLayoutMath.quartzRectToAppKit(quartzFrame, primaryScreenHeight: primaryScreenHeight)
        let center = NSPoint(x: akRect.midX, y: akRect.midY)
        if let idx = screenFramesAppKit.firstIndex(where: { $0.contains(center) }) {
            return idx + 1
        }
        var bestIdx: Int?
        var bestArea: CGFloat = 0
        for (idx, sf) in screenFramesAppKit.enumerated() {
            let inter = akRect.intersection(sf)
            if !inter.isNull {
                let area = inter.width * inter.height
                if area > bestArea {
                    bestArea = area
                    bestIdx = idx + 1
                }
            }
        }
        return bestIdx
    }

    /// Computes crisp capture pixel dimensions matching a window's real aspect ratio inside max bounds
    /// so `SCScreenshotManager` never stretches or adds black letterbox bars.
    static func capturePixelSize(forWindowFrame frame: CGRect, maxPixelWidth: Int = 448, maxPixelHeight: Int = 280) -> (width: Int, height: Int) {
        let w = max(1.0, frame.width)
        let h = max(1.0, frame.height)
        let scale = min(CGFloat(maxPixelWidth) / w, CGFloat(maxPixelHeight) / h)
        let outW = max(64, min(maxPixelWidth, Int(round(w * scale))))
        let outH = max(64, min(maxPixelHeight, Int(round(h * scale))))
        return (outW, outH)
    }

    /// Deterministically pairs `AXUIElement` windows with CoreGraphics / `ScreenCaptureKit` windows
    /// using 100% public metadata (frame proximity + unique exact title matching — zero private SPI and
    /// zero indiscriminate fallback) so a thumbnail can never be bound to a different window's Close/Minimize action.
    static func mergeWindows(
        pid: pid_t,
        appName: String,
        axWindows: [WindowPreviewAXRawEntry],
        cgWindows: [WindowPreviewCGRawEntry],
        screenFramesAppKit: [NSRect],
        primaryScreenHeight: CGFloat,
        maxCount: Int = maxPreviewWindows
    ) -> (descriptors: [WindowPreviewDescriptor], matchedAXIndicesByDescriptorID: [String: Int]) {
        let validCG = cgWindows.filter {
            $0.layer == 0 && $0.frameQuartz.width >= 80 && $0.frameQuartz.height >= 60
        }

        struct Pair {
            let axIdx: Int
            let cgIdx: Int
            let score: Int
            let dist: CGFloat
        }

        var pairs: [Pair] = []
        let axTitleCounts = Dictionary(grouping: axWindows.map { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }, by: { $0 }).mapValues(\.count)
        let cgTitleCounts = Dictionary(grouping: validCG.map { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }, by: { $0 }).mapValues(\.count)

        for (ai, ax) in axWindows.enumerated() {
            let axNormTitle = ax.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            for (ci, cg) in validCG.enumerated() {
                let cgNormTitle = cg.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let dist = frameL1Distance(ax.frameQuartz, cg.frameQuartz)
                let sameTitle = !axNormTitle.isEmpty && axNormTitle == cgNormTitle
                let conflictingDistinctTitles = !axNormTitle.isEmpty && !cgNormTitle.isEmpty && axNormTitle != cgNormTitle

                // Never pair two windows whose non-empty titles explicitly contradict each other,
                // even if they swapped identical frames between CG and AX snapshots.
                if conflictingDistinctTitles {
                    continue
                }

                if sameTitle && dist <= 8.0 {
                    pairs.append(Pair(axIdx: ai, cgIdx: ci, score: 1000 - Int(dist), dist: dist))
                } else if sameTitle && (axTitleCounts[axNormTitle] == 1) && (cgTitleCounts[cgNormTitle] == 1) {
                    pairs.append(Pair(axIdx: ai, cgIdx: ci, score: 800, dist: dist))
                } else if (axNormTitle.isEmpty || cgNormTitle.isEmpty) && !ax.isMinimized && dist <= 16.0 {
                    pairs.append(Pair(axIdx: ai, cgIdx: ci, score: 600 - Int(dist), dist: dist))
                }
            }
        }

        // Strict mutual-unique-best matching (100% permutation-invariant, zero greedy cascade or index tie-breaking):
        // A pair (ax, cg) is accepted IF AND ONLY IF `cg` is the strictly unique top-scoring partner for `ax`
        // AND `ax` is the strictly unique top-scoring partner for `cg` across all valid candidates.
        // Whenever any endpoint ties for first place or loses its top partner, it stays unpaired rather than
        // falling down to ambiguous lower-scoring candidates.
        var bestScoreForAX: [Int: Int] = [:]
        var bestScoreForCG: [Int: Int] = [:]
        for p in pairs {
            bestScoreForAX[p.axIdx] = max(bestScoreForAX[p.axIdx] ?? Int.min, p.score)
            bestScoreForCG[p.cgIdx] = max(bestScoreForCG[p.cgIdx] ?? Int.min, p.score)
        }
        var axBestCounts: [Int: Int] = [:]
        var cgBestCounts: [Int: Int] = [:]
        for p in pairs {
            if p.score == bestScoreForAX[p.axIdx] {
                axBestCounts[p.axIdx, default: 0] += 1
            }
            if p.score == bestScoreForCG[p.cgIdx] {
                cgBestCounts[p.cgIdx, default: 0] += 1
            }
        }

        var usedAX = Set<Int>()
        var usedCG = Set<Int>()
        var axToCG: [Int: Int] = [:]

        for p in pairs {
            guard p.score == bestScoreForAX[p.axIdx],
                  p.score == bestScoreForCG[p.cgIdx],
                  axBestCounts[p.axIdx] == 1,
                  cgBestCounts[p.cgIdx] == 1 else {
                continue
            }
            usedAX.insert(p.axIdx)
            usedCG.insert(p.cgIdx)
            axToCG[p.axIdx] = p.cgIdx
        }

        // Intentionally NO blind single-remaining fallback: if AX enumeration timed out early or
        // frames/titles disagree, keep the AX entry thumbnail-less and the CG entry action-less
        // rather than risking a thumbnail of Window B triggering Close on Window A.

        struct SortableRecord {
            let descriptor: WindowPreviewDescriptor
            let axOriginalIndex: Int?
            let orderRank: Int
        }

        var records: [SortableRecord] = []

        for (ai, ax) in axWindows.enumerated() {
            let matchedCG = axToCG[ai].map { validCG[$0] }
            let winID = matchedCG?.windowID ?? 0
            let chosenFrame = (ax.frameQuartz.width >= 80 && ax.frameQuartz.height >= 60)
                ? ax.frameQuartz
                : (matchedCG?.frameQuartz ?? ax.frameQuartz)
            let rawTitle = !ax.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? ax.title
                : (matchedCG?.title ?? "")
            let title = sanitizeTitle(rawTitle, appName: appName)
            let stableID: String = (winID > 0)
                ? "cg:\(winID)"
                : "ax:\(ax.index)|\(WindowCyclerMath.stableKey(title: title, position: chosenFrame.origin, size: chosenFrame.size))"
            let dispIdx = ax.isMinimized
                ? nil
                : displayIndex(forQuartzFrame: chosenFrame, screenFramesAppKit: screenFramesAppKit, primaryScreenHeight: primaryScreenHeight)
            let desc = WindowPreviewDescriptor(
                id: stableID,
                pid: pid,
                windowID: winID,
                title: title,
                frameQuartz: chosenFrame,
                isMinimized: ax.isMinimized,
                isFocused: ax.isFocused,
                screenIndex: dispIdx,
                canRaise: true,
                canClose: ax.canClose,
                canMinimize: ax.canMinimize
            )
            records.append(SortableRecord(descriptor: desc, axOriginalIndex: ax.index, orderRank: ai))
        }

        // Include remaining on-screen CG / SC windows (e.g., when Accessibility is disabled or on another Space)
        for (ci, cg) in validCG.enumerated() where !usedCG.contains(ci) {
            let trimmedTitle = cg.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !axWindows.isEmpty && !cg.isOnScreen && trimmedTitle.isEmpty {
                continue
            }
            let title = sanitizeTitle(cg.title, appName: appName)
            let dispIdx = displayIndex(forQuartzFrame: cg.frameQuartz, screenFramesAppKit: screenFramesAppKit, primaryScreenHeight: primaryScreenHeight)
            let desc = WindowPreviewDescriptor(
                id: "cg:\(cg.windowID)",
                pid: pid,
                windowID: cg.windowID,
                title: title,
                frameQuartz: cg.frameQuartz,
                isMinimized: false,
                isFocused: false,
                screenIndex: dispIdx,
                canRaise: false,
                canClose: false,
                canMinimize: false
            )
            records.append(SortableRecord(descriptor: desc, axOriginalIndex: nil, orderRank: axWindows.count + ci))
        }

        records.sort { lhs, rhs in
            if lhs.descriptor.isFocused != rhs.descriptor.isFocused {
                return lhs.descriptor.isFocused
            }
            if lhs.descriptor.isMinimized != rhs.descriptor.isMinimized {
                return !lhs.descriptor.isMinimized
            }
            return lhs.orderRank < rhs.orderRank
        }

        let limited = Array(records.prefix(max(1, maxCount)))
        var matchedMap: [String: Int] = [:]
        for rec in limited {
            if let idx = rec.axOriginalIndex {
                matchedMap[rec.descriptor.id] = idx
            }
        }
        return (limited.map(\.descriptor), matchedMap)
    }

    /// Computes exact popover window geometry, card frames, optional scroll viewport (accounting for classic
    /// non-overlay scrollbar thickness so titles and controls are never clipped), and optional permission footer,
    /// strictly clamped inside `screenVisibleFrame`.
    static func computePopoverLayout(
        cardCount: Int,
        useThumbnailCards: Bool,
        hasFooterHint: Bool,
        anchorScreenRect: NSRect,
        dockBarScreenRect: NSRect,
        screenVisibleFrame: NSRect,
        edge: DockScreenEdge,
        legacyScrollerThickness: CGFloat = 0.0
    ) -> WindowPreviewPopoverLayout {
        let count = max(1, min(cardCount, maxPreviewWindows))
        let isVertical = edge.isVertical
        let cardSize = useThumbnailCards
            ? NSSize(width: thumbCardWidth, height: thumbCardHeight)
            : NSSize(width: compactCardWidth, height: compactCardHeight)

        let maxPanelW = max(cardSize.width + containerPadding * 2, screenVisibleFrame.width - screenMargin * 2)
        let maxPanelH = max(cardSize.height + containerPadding * 2, screenVisibleFrame.height - screenMargin * 2)
        let footerExtra: CGFloat = hasFooterHint ? (footerHeight + footerGap) : 0.0
        let scrollerPad = max(0.0, legacyScrollerThickness)

        let contentSize: NSSize
        var cardFrames: [NSRect] = []
        cardFrames.reserveCapacity(count)

        if !isVertical {
            let totalW = CGFloat(count) * cardSize.width + CGFloat(count - 1) * cardGap
            contentSize = NSSize(width: totalW, height: cardSize.height)
            for i in 0..<count {
                let x = CGFloat(i) * (cardSize.width + cardGap)
                cardFrames.append(NSRect(x: x, y: 0, width: cardSize.width, height: cardSize.height))
            }
        } else {
            let totalH = CGFloat(count) * cardSize.height + CGFloat(count - 1) * cardGap
            contentSize = NSSize(width: cardSize.width, height: totalH)
            for i in 0..<count {
                let y = CGFloat(i) * (cardSize.height + cardGap)
                cardFrames.append(NSRect(x: 0, y: y, width: cardSize.width, height: cardSize.height))
            }
        }

        let baseIdealW = contentSize.width + containerPadding * 2
        let baseIdealH = contentSize.height + containerPadding * 2 + footerExtra
        let needsScroll = (!isVertical && baseIdealW > maxPanelW + 0.5)
            || (isVertical && baseIdealH > maxPanelH + 0.5)

        // When scrolling is needed and macOS uses classic ("Always") scrollbars, reserve the scroller
        // thickness on the cross axis so horizontal scrollbars never clip bottom labels and vertical
        // scrollbars never clip right-side close/minimize buttons.
        let idealPanelW = baseIdealW + ((needsScroll && isVertical) ? scrollerPad : 0.0)
        let idealPanelH = baseIdealH + ((needsScroll && !isVertical) ? scrollerPad : 0.0)

        let panelW = min(idealPanelW, maxPanelW)
        let panelH = min(idealPanelH, maxPanelH)

        let viewportW = max(1, panelW - containerPadding * 2)
        let viewportH = max(1, panelH - containerPadding * 2 - footerExtra)

        let footerFrame: NSRect? = hasFooterHint
            ? NSRect(x: containerPadding, y: containerPadding, width: viewportW, height: footerHeight)
            : nil
        let scrollViewportFrame = NSRect(
            x: containerPadding,
            y: containerPadding + footerExtra,
            width: viewportW,
            height: viewportH
        )

        var originX: CGFloat
        var originY: CGFloat
        switch edge {
        case .bottom:
            originX = round(anchorScreenRect.midX - panelW / 2.0)
            let anchorTop = max(anchorScreenRect.maxY, dockBarScreenRect.maxY)
            originY = round(anchorTop + anchorGap)
        case .left:
            let anchorRight = max(anchorScreenRect.maxX, dockBarScreenRect.maxX)
            originX = round(anchorRight + anchorGap)
            originY = round(anchorScreenRect.midY - panelH / 2.0)
        case .right:
            let anchorLeft = min(anchorScreenRect.minX, dockBarScreenRect.minX)
            originX = round(anchorLeft - panelW - anchorGap)
            originY = round(anchorScreenRect.midY - panelH / 2.0)
        }

        let minX = screenVisibleFrame.minX + screenMargin
        let maxX = max(minX, screenVisibleFrame.maxX - panelW - screenMargin)
        let minY = screenVisibleFrame.minY + screenMargin
        let maxY = max(minY, screenVisibleFrame.maxY - panelH - screenMargin)

        originX = min(max(originX, minX), maxX)
        originY = min(max(originY, minY), maxY)

        return WindowPreviewPopoverLayout(
            windowFrame: NSRect(x: originX, y: originY, width: panelW, height: panelH),
            cardFrames: cardFrames,
            contentSize: contentSize,
            scrollViewportFrame: scrollViewportFrame,
            footerFrame: footerFrame,
            needsScroll: needsScroll,
            isVerticalStack: isVertical,
            cardSize: cardSize
        )
    }

    /// Returns true while the pointer is inside the preview popover, the anchor Dock icon,
    /// or the trapezoidal safe-corridor strictly between the facing edges of the anchor icon and the popover.
    /// Adjacent Dock tiles (e.g., Trash, closed apps, folders) sit outside the trapezoid and dismiss cleanly.
    static func isPointInKeepAliveCorridor(
        point: NSPoint,
        anchorRect: NSRect,
        popoverRect: NSRect,
        edge: DockScreenEdge
    ) -> Bool {
        if popoverRect.insetBy(dx: -8, dy: -8).contains(point) {
            return true
        }
        if anchorRect.insetBy(dx: -6, dy: -6).contains(point) {
            return true
        }
        switch edge {
        case .bottom:
            let startY = anchorRect.maxY - 2.0
            let endY = popoverRect.minY + 4.0
            guard endY > startY, point.y >= startY, point.y <= endY else { return false }
            let t = min(max((point.y - startY) / (endY - startY), 0.0), 1.0)
            let minX = (anchorRect.minX - 8.0) + ((popoverRect.minX - 8.0) - (anchorRect.minX - 8.0)) * t
            let maxX = (anchorRect.maxX + 8.0) + ((popoverRect.maxX + 8.0) - (anchorRect.maxX + 8.0)) * t
            return point.x >= minX && point.x <= maxX

        case .left:
            let startX = anchorRect.maxX - 2.0
            let endX = popoverRect.minX + 4.0
            guard endX > startX, point.x >= startX, point.x <= endX else { return false }
            let t = min(max((point.x - startX) / (endX - startX), 0.0), 1.0)
            let minY = (anchorRect.minY - 8.0) + ((popoverRect.minY - 8.0) - (anchorRect.minY - 8.0)) * t
            let maxY = (anchorRect.maxY + 8.0) + ((popoverRect.maxY + 8.0) - (anchorRect.maxY + 8.0)) * t
            return point.y >= minY && point.y <= maxY

        case .right:
            let startX = anchorRect.minX + 2.0
            let endX = popoverRect.maxX - 4.0
            guard startX > endX, point.x >= endX, point.x <= startX else { return false }
            let t = min(max((startX - point.x) / (startX - endX), 0.0), 1.0)
            let minY = (anchorRect.minY - 8.0) + ((popoverRect.minY - 8.0) - (anchorRect.minY - 8.0)) * t
            let maxY = (anchorRect.maxY + 8.0) + ((popoverRect.maxY + 8.0) - (anchorRect.maxY + 8.0)) * t
            return point.y >= minY && point.y <= maxY
        }
    }
}

// MARK: - Thumbnail Cache (Bounded TTL, Epoch-Guarded, Thread-Safe)

final class WindowPreviewThumbnailCache: @unchecked Sendable {
    private struct Entry {
        let image: NSImage
        let storedAt: CFAbsoluteTime
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var epoch: UInt64 = 0
    private let ttl: CFAbsoluteTime
    private let maxEntries: Int

    init(ttl: CFAbsoluteTime = 1.5, maxEntries: Int = 32) {
        self.ttl = ttl
        self.maxEntries = maxEntries
    }

    static func cacheKey(windowID: CGWindowID, frame: CGRect) -> String {
        "\(windowID)|\(Int(round(frame.width)))x\(Int(round(frame.height)))"
    }

    func currentEpoch() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return epoch
    }

    func image(forKey key: String, now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()) -> NSImage? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[key] else { return nil }
        if (now - entry.storedAt) > ttl {
            entries.removeValue(forKey: key)
            return nil
        }
        return entry.image
    }

    @discardableResult
    func store(_ image: NSImage, forKey key: String, expectedEpoch: UInt64? = nil, now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let expected = expectedEpoch, epoch != expected {
            return false
        }
        entries[key] = Entry(image: image, storedAt: now)
        if entries.count > maxEntries {
            let expiredKeys = entries.filter { (now - $0.value.storedAt) > ttl }.map(\.key)
            for k in expiredKeys { entries.removeValue(forKey: k) }
            while entries.count > maxEntries {
                if let oldest = entries.min(by: { $0.value.storedAt < $1.value.storedAt })?.key {
                    entries.removeValue(forKey: oldest)
                } else {
                    break
                }
            }
        }
        return true
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        epoch &+= 1
        entries.removeAll()
    }
}

/// Thread-safe monotonic token box for cancelling in-flight background enumeration and capture tasks.
final class WindowPreviewTokenBox: @unchecked Sendable {
    private let lock = NSLock()
    private var token: UInt64 = 0

    func advance() -> UInt64 {
        lock.lock()
        token &+= 1
        let next = token
        lock.unlock()
        return next
    }

    func invalidate() {
        lock.lock()
        token &+= 1
        lock.unlock()
    }

    func isCurrent(_ candidate: UInt64) -> Bool {
        lock.lock()
        let ok = (token == candidate)
        lock.unlock()
        return ok
    }
}

// MARK: - Window Preview Controller & Native Popover UI

#if APP_STORE

/// Strict Mac App Store / App Sandbox no-op stub: zero ScreenCaptureKit linkage and zero Screen Recording symbols.
@MainActor
final class WindowPreviewController {
    static let shared = WindowPreviewController()
    private init() {}

    var isVisible: Bool { false }
    var hasScreenRecordingPermission: Bool { false }
    func isVisibleFor(barPanel: DockBarPanel, itemID: String) -> Bool { false }
    func setSuspended(_ suspended: Bool) {}
    func requestPermissionsIfNeeded() {}
    func handleHoverOnTile(_ tile: DockTileView, in barPanel: DockBarPanel) {}
    func handlePointerMoved(at screenPoint: NSPoint, in barPanel: DockBarPanel) {}
    func handlePointerExitedBar(_ barPanel: DockBarPanel) {}
    func cancelPendingHover(for barPanel: DockBarPanel? = nil) {}
    func dismiss(animated: Bool = true) {}
    func clearCache() {}
}

#else

@MainActor
private final class WindowPreviewFirstMouseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
private final class WindowPreviewScrollView: NSScrollView {
    var translateVerticalWheelToHorizontal = false

    override func scrollWheel(with event: NSEvent) {
        if translateVerticalWheelToHorizontal,
           abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX),
           let doc = documentView {
            let clipBounds = contentView.bounds
            let maxX = max(0, doc.frame.width - clipBounds.width)
            if maxX > 0.5 {
                let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : (event.scrollingDeltaY * 18.0)
                let targetX = min(max(0, clipBounds.origin.x - delta), maxX)
                contentView.scroll(to: NSPoint(x: targetX, y: clipBounds.origin.y))
                reflectScrolledClipView(contentView)
                return
            }
        }
        super.scrollWheel(with: event)
    }
}

@MainActor
private final class WindowPreviewFlippedView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class WindowPreviewCardView: NSView {
    let descriptor: WindowPreviewDescriptor
    private let useThumbnailStyle: Bool
    private let onActivate: (WindowPreviewDescriptor) -> Void
    private let onClose: (WindowPreviewDescriptor) -> Void
    private let onMinimize: (WindowPreviewDescriptor) -> Void

    private let thumbStage = NSView()
    private let thumbImageView = NSImageView()
    private let placeholderIconView = NSImageView()
    private let cornerIconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private var closeButton: WindowPreviewFirstMouseButton?
    private var minimizeButton: WindowPreviewFirstMouseButton?
    private var trackingArea: NSTrackingArea?
    private var isHovered = false

    init(
        frame: NSRect,
        descriptor: WindowPreviewDescriptor,
        appName: String,
        appIcon: NSImage,
        thumbnail: NSImage?,
        useThumbnailStyle: Bool,
        showDisplayBadge: Bool,
        onActivate: @escaping (WindowPreviewDescriptor) -> Void,
        onClose: @escaping (WindowPreviewDescriptor) -> Void,
        onMinimize: @escaping (WindowPreviewDescriptor) -> Void
    ) {
        self.descriptor = descriptor
        self.useThumbnailStyle = useThumbnailStyle
        self.onActivate = onActivate
        self.onClose = onClose
        self.onMinimize = onMinimize
        super.init(frame: frame)

        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.75

        var subParts: [String] = [appName]
        if descriptor.isMinimized {
            subParts.append(L10n.windowPreviewMinimizedBadge)
        } else if showDisplayBadge, let dispIdx = descriptor.screenIndex {
            subParts.append(L10n.windowPreviewDisplayBadge(dispIdx))
        }
        let subtitleText = subParts.joined(separator: " · ")

        titleLabel.stringValue = descriptor.title
        titleLabel.font = NSFont.systemFont(ofSize: 12.0, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1

        subtitleLabel.stringValue = subtitleText
        subtitleLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.maximumNumberOfLines = 1

        if useThumbnailStyle {
            let inset = WindowPreviewMath.thumbImageInset
            let stageW = frame.width - inset * 2
            let stageH = WindowPreviewMath.thumbImageHeight
            let stageY = frame.height - inset - stageH

            thumbStage.frame = NSRect(x: inset, y: stageY, width: stageW, height: stageH)
            thumbStage.wantsLayer = true
            thumbStage.layer?.cornerRadius = 7
            thumbStage.layer?.cornerCurve = .continuous
            thumbStage.layer?.masksToBounds = true
            thumbStage.layer?.borderWidth = 0.5
            addSubview(thumbStage)

            thumbImageView.frame = thumbStage.bounds
            thumbImageView.imageScaling = .scaleProportionallyUpOrDown
            thumbImageView.imageAlignment = .alignCenter
            thumbImageView.unregisterDraggedTypes()
            thumbStage.addSubview(thumbImageView)

            let phSize: CGFloat = 44
            placeholderIconView.frame = NSRect(
                x: round((stageW - phSize) / 2.0),
                y: round((stageH - phSize) / 2.0),
                width: phSize,
                height: phSize
            )
            placeholderIconView.image = appIcon
            placeholderIconView.imageScaling = .scaleProportionallyUpOrDown
            placeholderIconView.unregisterDraggedTypes()
            thumbStage.addSubview(placeholderIconView)

            cornerIconView.frame = NSRect(x: 6, y: 6, width: 20, height: 20)
            cornerIconView.image = appIcon
            cornerIconView.imageScaling = .scaleProportionallyUpOrDown
            cornerIconView.wantsLayer = true
            cornerIconView.layer?.shadowColor = NSColor.black.cgColor
            cornerIconView.layer?.shadowOpacity = 0.35
            cornerIconView.layer?.shadowRadius = 2.0
            cornerIconView.layer?.shadowOffset = CGSize(width: 0, height: -1)
            cornerIconView.unregisterDraggedTypes()
            thumbStage.addSubview(cornerIconView)

            titleLabel.frame = NSRect(x: inset + 2, y: 21, width: frame.width - (inset + 2) * 2, height: 16)
            subtitleLabel.frame = NSRect(x: inset + 2, y: 6, width: frame.width - (inset + 2) * 2, height: 14)
            addSubview(titleLabel)
            addSubview(subtitleLabel)

            setThumbnail(thumbnail)
        } else {
            let iconSz: CGFloat = 30
            cornerIconView.frame = NSRect(x: 11, y: round((frame.height - iconSz) / 2.0), width: iconSz, height: iconSz)
            cornerIconView.image = appIcon
            cornerIconView.imageScaling = .scaleProportionallyUpOrDown
            cornerIconView.unregisterDraggedTypes()
            addSubview(cornerIconView)

            let textX: CGFloat = 50
            let rightReserve: CGFloat = (descriptor.canClose || descriptor.canMinimize) ? 46 : 12
            let textW = max(60, frame.width - textX - rightReserve)
            titleLabel.frame = NSRect(x: textX, y: 28, width: textW, height: 17)
            subtitleLabel.frame = NSRect(x: textX, y: 11, width: textW, height: 14)
            addSubview(titleLabel)
            addSubview(subtitleLabel)
        }

        setupActionButtons()
        updateColors()

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(descriptor.title) — \(subtitleText)")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let localPt = superview != nil ? convert(point, from: superview) : point
        guard bounds.contains(localPt) else { return nil }
        if let closeBtn = closeButton, !closeBtn.isHidden, closeBtn.frame.contains(localPt) {
            return closeBtn
        }
        if let minBtn = minimizeButton, !minBtn.isHidden, minBtn.frame.contains(localPt) {
            return minBtn
        }
        // Route clicks anywhere over image/text/stage straight to the card so first-click in a
        // non-activating panel is never swallowed by child NSImageView or NSTextField views.
        return self
    }

    func clearSensitiveContent() {
        thumbImageView.image = nil
        placeholderIconView.image = nil
        cornerIconView.image = nil
        titleLabel.stringValue = ""
        subtitleLabel.stringValue = ""
    }

    private func setupActionButtons() {
        let btnSize: CGFloat = 19
        var rightX = frame.width - 8 - btnSize
        let btnY: CGFloat = useThumbnailStyle ? (frame.height - 12 - btnSize) : round((frame.height - btnSize) / 2.0)

        if descriptor.canClose {
            let btn = makeOverlayActionButton(
                frame: NSRect(x: rightX, y: btnY, width: btnSize, height: btnSize),
                symbolName: "xmark",
                accessibilityTitle: L10n.windowPreviewCloseAction,
                action: #selector(handleCloseClick)
            )
            addSubview(btn)
            closeButton = btn
            rightX -= (btnSize + 4)
        }

        if descriptor.canMinimize {
            let symbol = descriptor.isMinimized ? "arrow.up.left.and.arrow.down.right" : "minus"
            let btn = makeOverlayActionButton(
                frame: NSRect(x: rightX, y: btnY, width: btnSize, height: btnSize),
                symbolName: symbol,
                accessibilityTitle: L10n.windowPreviewMinimizeAction,
                action: #selector(handleMinimizeClick)
            )
            addSubview(btn)
            minimizeButton = btn
        }
    }

    private func makeOverlayActionButton(
        frame: NSRect,
        symbolName: String,
        accessibilityTitle: String,
        action: Selector
    ) -> WindowPreviewFirstMouseButton {
        let btn = WindowPreviewFirstMouseButton(frame: frame)
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.cornerRadius = frame.width / 2.0
        btn.layer?.masksToBounds = true
        btn.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.58).cgColor
        btn.layer?.borderWidth = 0.5
        btn.layer?.borderColor = NSColor.white.withAlphaComponent(0.28).cgColor
        if let sym = NSImage(systemSymbolName: symbolName, accessibilityDescription: accessibilityTitle) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .bold)
            let styled = sym.withSymbolConfiguration(cfg) ?? sym
            styled.isTemplate = true
            btn.image = styled
            btn.contentTintColor = .white
        } else {
            btn.title = (symbolName == "xmark") ? "×" : "−"
        }
        btn.toolTip = accessibilityTitle
        btn.target = self
        btn.action = action
        btn.isHidden = true
        return btn
    }

    func setThumbnail(_ image: NSImage?) {
        guard useThumbnailStyle else { return }
        if let image = image {
            thumbImageView.image = image
            thumbImageView.isHidden = false
            placeholderIconView.isHidden = true
            cornerIconView.isHidden = false
        } else {
            thumbImageView.image = nil
            thumbImageView.isHidden = true
            placeholderIconView.isHidden = false
            cornerIconView.isHidden = true
        }
    }

    private func updateColors() {
        let isDark = DockThemePalette.current.isDark
        if isHovered {
            layer?.backgroundColor = (isDark
                ? NSColor.white.withAlphaComponent(0.14)
                : NSColor.black.withAlphaComponent(0.08)).cgColor
            layer?.borderColor = (isDark
                ? NSColor.white.withAlphaComponent(0.32)
                : NSColor.black.withAlphaComponent(0.22)).cgColor
        } else if descriptor.isFocused {
            layer?.backgroundColor = (isDark
                ? NSColor.white.withAlphaComponent(0.08)
                : NSColor.black.withAlphaComponent(0.045)).cgColor
            layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.55).cgColor
        } else {
            layer?.backgroundColor = (isDark
                ? NSColor.white.withAlphaComponent(0.04)
                : NSColor.black.withAlphaComponent(0.025)).cgColor
            layer?.borderColor = (isDark
                ? NSColor.white.withAlphaComponent(0.12)
                : NSColor.black.withAlphaComponent(0.09)).cgColor
        }

        if useThumbnailStyle {
            thumbStage.layer?.backgroundColor = (isDark
                ? NSColor.black.withAlphaComponent(0.30)
                : NSColor.black.withAlphaComponent(0.06)).cgColor
            thumbStage.layer?.borderColor = (isDark
                ? NSColor.white.withAlphaComponent(0.10)
                : NSColor.black.withAlphaComponent(0.08)).cgColor
        }

        closeButton?.isHidden = !isHovered
        minimizeButton?.isHidden = !isHovered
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

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateColors()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateColors()
    }

    override func mouseDown(with event: NSEvent) {
        onActivate(descriptor)
    }

    override func accessibilityPerformPress() -> Bool {
        onActivate(descriptor)
        return true
    }

    @objc private func handleCloseClick() {
        onClose(descriptor)
    }

    @objc private func handleMinimizeClick() {
        onMinimize(descriptor)
    }
}

@MainActor
private final class WindowPreviewPopoverPanel: NSPanel {
    let effectView = NSVisualEffectView()
    let scrollView = WindowPreviewScrollView()
    let documentContainer = WindowPreviewFlippedView()
    var cardViewsByID: [String: WindowPreviewCardView] = [:]
    var footerButton: WindowPreviewFirstMouseButton?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 248, height: 196),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovable = false
        acceptsMouseMovedEvents = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 3)

        let root = NSView(frame: NSRect(x: 0, y: 0, width: 248, height: 196))
        root.wantsLayer = true
        root.layer?.masksToBounds = false
        contentView = root

        effectView.frame = root.bounds
        effectView.autoresizingMask = [.width, .height]
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 16
        effectView.layer?.cornerCurve = .continuous
        effectView.layer?.masksToBounds = true
        effectView.layer?.borderWidth = 0.85
        root.addSubview(effectView)

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.autohidesScrollers = true
        scrollView.documentView = documentContainer
        effectView.addSubview(scrollView)

        applyAppearanceAndCollectionBehavior()
    }

    func applyAppearanceAndCollectionBehavior() {
        let palette = DockThemePalette.current
        appearance = palette.nsAppearance
        effectView.appearance = palette.nsAppearance
        effectView.material = palette.barMaterial
        effectView.layer?.borderColor = palette.barBorderColor.cgColor

        var behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if DockSettings.shared.showOverFullScreen {
            behavior.insert(.fullScreenAuxiliary)
        }
        collectionBehavior = behavior
    }

    func purgeRenderedCards() {
        for card in cardViewsByID.values {
            card.clearSensitiveContent()
        }
        documentContainer.subviews.forEach { $0.removeFromSuperview() }
        cardViewsByID.removeAll()
        footerButton?.removeFromSuperview()
        footerButton = nil
    }
}

private struct SendableAXElement: @unchecked Sendable {
    let element: AXUIElement
}

// MARK: - Isolated Background Worker (AX Enumeration & ScreenCaptureKit)

private enum WindowPreviewCaptureWorker {
    struct CaptureTarget: Sendable {
        let windowID: CGWindowID
        let descID: String
        let cacheKey: String
    }

    static func readCGWindowsSynchronously(forPID pid: pid_t) -> [WindowPreviewCGRawEntry] {
        guard let infoList = CGWindowListCopyWindowInfo(
            [.excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return []
        }
        var results: [WindowPreviewCGRawEntry] = []
        for entry in infoList {
            guard let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t, ownerPID == pid else { continue }
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            if let alpha = entry[kCGWindowAlpha as String] as? Double, alpha <= 0.05 { continue }
            guard let winNum = entry[kCGWindowNumber as String] as? UInt32, winNum > 0 else { continue }
            guard let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: boundsDict),
                  rect.width >= 80,
                  rect.height >= 60 else {
                continue
            }
            let title = (entry[kCGWindowName as String] as? String) ?? ""
            let isOnScreen = (entry[kCGWindowIsOnscreen as String] as? Bool) ?? false
            results.append(WindowPreviewCGRawEntry(
                windowID: CGWindowID(winNum),
                title: title,
                frameQuartz: rect,
                isOnScreen: isOnScreen,
                layer: layer
            ))
        }
        return results
    }

    static func readAXWindowsSynchronously(
        forPID pid: pid_t,
        token: UInt64,
        tokenBox: WindowPreviewTokenBox
    ) -> (entries: [WindowPreviewAXRawEntry], elementsByIndex: [Int: AXUIElement]) {
        let deadline = CFAbsoluteTimeGetCurrent() + 0.25
        let appElem = AXUIElementCreateApplication(pid)
        LiveAppMenuIntrospector.applyTimeout(appElem, seconds: 0.15)

        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElem, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let axWindows = windowsRef as? [AXUIElement] else {
            return ([], [:])
        }

        var focusedElem: AXUIElement?
        for attr in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            var ref: CFTypeRef?
            if AXUIElementCopyAttributeValue(appElem, attr as CFString, &ref) == .success,
               let elem = LiveAppMenuIntrospector.asAXElement(ref) {
                focusedElem = elem
                break
            }
        }

        var entries: [WindowPreviewAXRawEntry] = []
        var elementsByIndex: [Int: AXUIElement] = [:]

        for (idx, win) in axWindows.prefix(24).enumerated() {
            if !tokenBox.isCurrent(token) || CFAbsoluteTimeGetCurrent() >= deadline {
                break
            }
            LiveAppMenuIntrospector.applyTimeout(win, seconds: 0.08)

            var roleRef: CFTypeRef?
            let roleErr = AXUIElementCopyAttributeValue(win, kAXRoleAttribute as CFString, &roleRef)
            if roleErr == .cannotComplete { break }
            let role = (roleErr == .success) ? (roleRef as? String) : nil

            var subroleRef: CFTypeRef?
            let subroleErr = AXUIElementCopyAttributeValue(win, kAXSubroleAttribute as CFString, &subroleRef)
            if subroleErr == .cannotComplete { break }
            let subrole = (subroleErr == .success) ? (subroleRef as? String) : nil

            guard WindowCyclerMath.isCycleableWindow(role: role, subrole: subrole) else {
                continue
            }

            var minRef: CFTypeRef?
            let isMin = (AXUIElementCopyAttributeValue(win, kAXMinimizedAttribute as CFString, &minRef) == .success)
                && ((minRef as? NSNumber)?.boolValue == true)

            var titleRef: CFTypeRef?
            let titleErr = AXUIElementCopyAttributeValue(win, kAXTitleAttribute as CFString, &titleRef)
            if titleErr == .cannotComplete { break }
            let title = (titleErr == .success) ? ((titleRef as? String) ?? "") : ""

            var pos = CGPoint.zero
            var posRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(win, kAXPositionAttribute as CFString, &posRef) == .success,
               let posVal = posRef, CFGetTypeID(posVal) == AXValueGetTypeID() {
                AXValueGetValue(unsafeBitCast(posVal, to: AXValue.self), .cgPoint, &pos)
            }

            var size = CGSize.zero
            var sizeRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(win, kAXSizeAttribute as CFString, &sizeRef) == .success,
               let sizeVal = sizeRef, CFGetTypeID(sizeVal) == AXValueGetTypeID() {
                AXValueGetValue(unsafeBitCast(sizeVal, to: AXValue.self), .cgSize, &size)
            }

            if !isMin && (size.width < 80 || size.height < 60) {
                continue
            }

            var closeRef: CFTypeRef?
            let hasClose = AXUIElementCopyAttributeValue(win, kAXCloseButtonAttribute as CFString, &closeRef) == .success
                && LiveAppMenuIntrospector.asAXElement(closeRef) != nil

            var minBtnRef: CFTypeRef?
            let hasMinBtn = AXUIElementCopyAttributeValue(win, kAXMinimizeButtonAttribute as CFString, &minBtnRef) == .success
                && LiveAppMenuIntrospector.asAXElement(minBtnRef) != nil

            let isFocused = focusedElem.map { CFEqual($0, win) } ?? false

            entries.append(WindowPreviewAXRawEntry(
                index: idx,
                title: title,
                frameQuartz: CGRect(origin: pos, size: size),
                isMinimized: isMin,
                isFocused: isFocused,
                canClose: hasClose,
                canMinimize: hasMinBtn || isMin
            ))
            elementsByIndex[idx] = win
        }

        return (entries, elementsByIndex)
    }

    enum AXWindowPresence: Equatable, Sendable {
        case present
        case absent
        case unknown
    }

    static func queryAXWindowPresence(_ target: AXUIElement, inPID pid: pid_t) -> AXWindowPresence {
        if let app = NSRunningApplication(processIdentifier: pid), app.isTerminated {
            return .absent
        }
        let appElem = AXUIElementCreateApplication(pid)
        LiveAppMenuIntrospector.applyTimeout(appElem, seconds: 0.15)
        var windowsRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(appElem, kAXWindowsAttribute as CFString, &windowsRef)
        guard err == .success, let axWindows = windowsRef as? [AXUIElement] else {
            return .unknown
        }
        return axWindows.contains { CFEqual($0, target) } ? .present : .absent
    }

    @available(macOS 14.0, *)
    static func captureThumbnails(
        targets: [CaptureTarget],
        pid: pid_t,
        sessionToken: UInt64,
        sessionTokenBox: WindowPreviewTokenBox,
        captureToken: UInt64,
        captureTokenBox: WindowPreviewTokenBox,
        cache: WindowPreviewThumbnailCache,
        cacheEpoch: UInt64,
        onThumbnail: @MainActor @escaping (String, NSImage, UInt64, UInt64) -> Void
    ) async {
        guard !Task.isCancelled,
              sessionTokenBox.isCurrent(sessionToken),
              captureTokenBox.isCurrent(captureToken),
              CGPreflightScreenCaptureAccess() else {
            return
        }
        do {
            let shareable = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
            guard !Task.isCancelled,
                  sessionTokenBox.isCurrent(sessionToken),
                  captureTokenBox.isCurrent(captureToken) else { return }

            let scWindowsByID = Dictionary(
                uniqueKeysWithValues: shareable.windows
                    .filter { $0.owningApplication?.processID == pid && $0.windowLayer == 0 }
                    .map { ($0.windowID, $0) }
            )

            await withTaskGroup(of: (String, String, CGImage?).self) { group in
                var inFlight = 0
                for target in targets {
                    guard !Task.isCancelled,
                          sessionTokenBox.isCurrent(sessionToken),
                          captureTokenBox.isCurrent(captureToken),
                          let scWin = scWindowsByID[target.windowID] else {
                        continue
                    }
                    if inFlight >= 6 {
                        if let (descID, cacheKey, cgImg) = await group.next() {
                            inFlight -= 1
                            if !Task.isCancelled,
                               sessionTokenBox.isCurrent(sessionToken),
                               captureTokenBox.isCurrent(captureToken),
                               let cgImg = cgImg {
                                await deliverCapturedImage(
                                    cgImg,
                                    descID: descID,
                                    cacheKey: cacheKey,
                                    sessionToken: sessionToken,
                                    sessionTokenBox: sessionTokenBox,
                                    captureToken: captureToken,
                                    captureTokenBox: captureTokenBox,
                                    cache: cache,
                                    cacheEpoch: cacheEpoch,
                                    onThumbnail: onThumbnail
                                )
                            }
                        }
                    }
                    guard !Task.isCancelled,
                          sessionTokenBox.isCurrent(sessionToken),
                          captureTokenBox.isCurrent(captureToken) else {
                        group.cancelAll()
                        return
                    }
                    inFlight += 1
                    let px = WindowPreviewMath.capturePixelSize(forWindowFrame: scWin.frame)
                    group.addTask {
                        guard !Task.isCancelled else { return (target.descID, target.cacheKey, nil) }
                        let filter = SCContentFilter(desktopIndependentWindow: scWin)
                        let cfg = SCStreamConfiguration()
                        cfg.width = px.width
                        cfg.height = px.height
                        cfg.showsCursor = false
                        cfg.scalesToFit = true
                        cfg.shouldBeOpaque = false
                        let cgImg = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
                        return (target.descID, target.cacheKey, cgImg)
                    }
                }
                for await (descID, cacheKey, cgImg) in group {
                    guard !Task.isCancelled,
                          sessionTokenBox.isCurrent(sessionToken),
                          captureTokenBox.isCurrent(captureToken) else {
                        group.cancelAll()
                        return
                    }
                    if let cgImg = cgImg {
                        await deliverCapturedImage(
                            cgImg,
                            descID: descID,
                            cacheKey: cacheKey,
                            sessionToken: sessionToken,
                            sessionTokenBox: sessionTokenBox,
                            captureToken: captureToken,
                            captureTokenBox: captureTokenBox,
                            cache: cache,
                            cacheEpoch: cacheEpoch,
                            onThumbnail: onThumbnail
                        )
                    }
                }
            }
        } catch {
            // Permission revoked or transient WindowServer error: keep clean placeholder cards without surfacing errors.
        }
    }

    @available(macOS 14.0, *)
    private static func deliverCapturedImage(
        _ cgImage: CGImage,
        descID: String,
        cacheKey: String,
        sessionToken: UInt64,
        sessionTokenBox: WindowPreviewTokenBox,
        captureToken: UInt64,
        captureTokenBox: WindowPreviewTokenBox,
        cache: WindowPreviewThumbnailCache,
        cacheEpoch: UInt64,
        onThumbnail: @MainActor @escaping (String, NSImage, UInt64, UInt64) -> Void
    ) async {
        guard !Task.isCancelled,
              sessionTokenBox.isCurrent(sessionToken),
              captureTokenBox.isCurrent(captureToken) else { return }
        let nsImage = NSImage(
            cgImage: cgImage,
            size: NSSize(width: CGFloat(cgImage.width) / 2.0, height: CGFloat(cgImage.height) / 2.0)
        )
        // Atomically guard cache store against intervening clearCache() / disable / sleep
        guard cache.store(nsImage, forKey: cacheKey, expectedEpoch: cacheEpoch) else { return }
        await onThumbnail(descID, nsImage, sessionToken, captureToken)
    }
}

@MainActor
final class WindowPreviewController {
    static let shared = WindowPreviewController()

    private struct ActiveSession {
        let sessionToken: UInt64
        let itemID: String
        let pid: pid_t
        let appName: String
        let appBundleURL: URL?
        let appIcon: NSImage
        weak var barPanel: DockBarPanel?
        weak var screen: NSScreen?
        let edge: DockScreenEdge
        let anchorScreenRect: NSRect
        let dockBarScreenRect: NSRect
        let useThumbnailCards: Bool
        let footerKind: FooterHintKind?
        var descriptors: [WindowPreviewDescriptor]
        var axElementsByID: [String: AXUIElement]
        var sessionThumbnailsByID: [String: NSImage]
    }

    private enum FooterHintKind {
        case enableScreenRecording
        case enableAccessibility
    }

    // Separate token boxes so cancelling a pending hover fetch for App B never cancels
    // an already-presented active session for App A (and vice versa).
    private let fetchTokenBox = WindowPreviewTokenBox()
    private let sessionTokenBox = WindowPreviewTokenBox()
    private let captureTokenBox = WindowPreviewTokenBox()
    private let thumbnailCache = WindowPreviewThumbnailCache()
    private let panel = WindowPreviewPopoverPanel()

    private var activeSession: ActiveSession?
    private var activeCaptureTask: Task<Void, Never>?
    private var hoverDwellWorkItem: DispatchWorkItem?
    private var pendingHoverKey: String?
    private weak var pendingHoverBarPanel: DockBarPanel?
    private var dismissGraceWorkItem: DispatchWorkItem?
    private var isSuspended = false
    private var isDismissing = false

    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var globalMoveMonitor: Any?
    private var localMoveMonitor: Any?

    private let openDwellDelay: TimeInterval = 0.22
    private let switchDwellDelay: TimeInterval = 0.08
    private let dismissGraceDelay: TimeInterval = 0.22

    private init() {}

    var isVisible: Bool {
        panel.isVisible && activeSession != nil
    }

    var hasScreenRecordingPermission: Bool {
        CGPreflightScreenCaptureAccess()
    }

    func isVisibleFor(barPanel: DockBarPanel, itemID: String) -> Bool {
        guard isVisible, let session = activeSession else { return false }
        return session.barPanel === barPanel && session.itemID == itemID
    }

    func setSuspended(_ suspended: Bool) {
        isSuspended = suspended
        if suspended {
            dismiss(animated: false)
            clearCache()
        }
    }

    /// Requests Accessibility and (on macOS 14+) Screen Recording permissions ONLY when the user explicitly opts in.
    func requestPermissionsIfNeeded() {
        guard !DockSettings.effectiveIsSandboxed, !DockSettings.effectiveIsAppStoreBuild else { return }
        if !LiveAppMenuIntrospector.isAccessibilityTrusted {
            LiveAppMenuIntrospector.promptForAccessibilityTrust()
        }
        if #available(macOS 14.0, *), !CGPreflightScreenCaptureAccess() {
            _ = CGRequestScreenCaptureAccess()
        }
    }

    func clearCache() {
        captureTokenBox.invalidate()
        activeCaptureTask?.cancel()
        activeCaptureTask = nil
        thumbnailCache.clear()
        if var liveSession = activeSession {
            liveSession.sessionThumbnailsByID.removeAll()
            activeSession = liveSession
        }
        if isVisible {
            for card in panel.cardViewsByID.values {
                card.setThumbnail(nil)
            }
        } else {
            panel.purgeRenderedCards()
        }
    }

    func cancelPendingHover(for barPanel: DockBarPanel? = nil) {
        if let barPanel = barPanel, let pendingPanel = pendingHoverBarPanel, pendingPanel !== barPanel {
            return
        }
        hoverDwellWorkItem?.cancel()
        hoverDwellWorkItem = nil
        pendingHoverKey = nil
        pendingHoverBarPanel = nil
        fetchTokenBox.invalidate()
    }

    func handleHoverOnTile(_ tile: DockTileView, in barPanel: DockBarPanel) {
        guard !isSuspended,
              !isDismissing,
              DockSettings.shared.showWindowPreviewsOnHover,
              !DockSettings.effectiveIsSandboxed,
              !DockSettings.effectiveIsAppStoreBuild,
              barPanel.isRevealed,
              !barPanel.isContextMenuOpen,
              !barPanel.isFolderStackOpen,
              !FolderStackController.shared.isVisible,
              !FolderStackController.shared.isDraggingFile else {
            cancelPendingHover(for: barPanel)
            if isVisible && !isDismissing { dismiss(animated: false) }
            return
        }

        // Only preview running applications and Finder
        guard let targetApp = resolveRunningTarget(for: tile.item) else {
            cancelPendingHover(for: barPanel)
            if isVisible && activeSession?.barPanel === barPanel {
                scheduleDismissGrace()
            }
            return
        }

        let targetKey = "\(ObjectIdentifier(barPanel).hashValue)|\(tile.item.id)|\(targetApp.processIdentifier)"
        if let session = activeSession,
           session.barPanel === barPanel,
           session.itemID == tile.item.id,
           session.pid == targetApp.processIdentifier {
            cancelDismissGrace()
            cancelPendingHover(for: barPanel)
            return
        }
        if pendingHoverKey == targetKey {
            return
        }

        cancelPendingHover(for: barPanel)
        pendingHoverKey = targetKey
        pendingHoverBarPanel = barPanel

        let dwell = (isVisible && activeSession?.barPanel === barPanel) ? switchDwellDelay : openDwellDelay
        let itemSnapshot = tile.item
        let pid = targetApp.processIdentifier
        let bundleURL = targetApp.bundleURL

        let work = DispatchWorkItem { [weak self, weak barPanel] in
            MainActor.assumeIsolated {
                guard let self = self,
                      let barPanel = barPanel,
                      self.pendingHoverKey == targetKey else {
                    return
                }
                self.hoverDwellWorkItem = nil

                guard !self.isSuspended,
                      !self.isDismissing,
                      DockSettings.shared.showWindowPreviewsOnHover,
                      barPanel.isRevealed,
                      barPanel.isVisible,
                      !barPanel.isContextMenuOpen,
                      !barPanel.isFolderStackOpen,
                      !FolderStackController.shared.isVisible,
                      !FolderStackController.shared.isDraggingFile else {
                    self.pendingHoverKey = nil
                    self.pendingHoverBarPanel = nil
                    return
                }

                // Use the Dock's own bezel-mapped hit-testing so a pointer pressed against the
                // physical screen edge still passes validation reliably.
                let livePt = NSEvent.mouseLocation
                guard let liveTile = barPanel.hoveredTile(atScreenPoint: livePt),
                      liveTile.item.id == itemSnapshot.id else {
                    self.pendingHoverKey = nil
                    self.pendingHoverBarPanel = nil
                    return
                }

                guard let liveApp = NSRunningApplication(processIdentifier: pid),
                      !liveApp.isTerminated else {
                    self.pendingHoverKey = nil
                    self.pendingHoverBarPanel = nil
                    return
                }

                let rectInWin = liveTile.convert(liveTile.bounds, to: nil)
                let anchorScreenRect = barPanel.convertToScreen(rectInWin)
                let dockBarScreenRect = barPanel.visibleBarScreenRect()

                self.fetchAndPresent(
                    item: itemSnapshot,
                    targetKey: targetKey,
                    pid: pid,
                    bundleURL: bundleURL ?? liveApp.bundleURL,
                    anchorScreenRect: anchorScreenRect,
                    dockBarScreenRect: dockBarScreenRect,
                    barPanel: barPanel
                )
            }
        }
        hoverDwellWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + dwell, execute: work)
    }

    func handlePointerMoved(at screenPoint: NSPoint, in barPanel: DockBarPanel) {
        guard let session = activeSession, session.barPanel === barPanel else { return }
        if let hovered = barPanel.hoveredTile(atScreenPoint: screenPoint), hovered.item.id != session.itemID {
            scheduleDismissGrace()
            return
        }
        if WindowPreviewMath.isPointInKeepAliveCorridor(
            point: screenPoint,
            anchorRect: session.anchorScreenRect,
            popoverRect: panel.frame,
            edge: session.edge
        ) {
            cancelDismissGrace()
        } else {
            scheduleDismissGrace()
        }
    }

    func handlePointerExitedBar(_ barPanel: DockBarPanel) {
        cancelPendingHover(for: barPanel)
        guard let session = activeSession, session.barPanel === barPanel else { return }
        let mousePt = NSEvent.mouseLocation
        if WindowPreviewMath.isPointInKeepAliveCorridor(
            point: mousePt,
            anchorRect: session.anchorScreenRect,
            popoverRect: panel.frame,
            edge: session.edge
        ) {
            cancelDismissGrace()
        } else {
            scheduleDismissGrace()
        }
    }

    func dismiss(animated: Bool = true) {
        guard !isDismissing else { return }
        isDismissing = true
        defer { isDismissing = false }

        fetchTokenBox.invalidate()
        captureTokenBox.invalidate()
        let dismissToken = sessionTokenBox.advance()
        activeCaptureTask?.cancel()
        activeCaptureTask = nil
        cancelPendingHover()
        cancelDismissGrace()
        removeInteractionMonitors()

        let previousBar = activeSession?.barPanel
        activeSession = nil

        if let bar = previousBar {
            // Setting `isWindowPreviewOpen = false` triggers `syncMousePassthrough()`, which is guarded
            // by `isDismissing` so it can never re-arm a hover dwell during sleep/dismiss.
            bar.isWindowPreviewOpen = false
        }
        // Re-assert cancellation after bar state sync
        hoverDwellWorkItem?.cancel()
        hoverDwellWorkItem = nil
        pendingHoverKey = nil
        pendingHoverBarPanel = nil

        guard panel.isVisible else {
            panel.purgeRenderedCards()
            MultiScreenController.shared.evaluateAutoHideNow()
            return
        }

        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.10
                panel.animator().alphaValue = 0.0
            }, completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self = self,
                          self.activeSession == nil,
                          self.sessionTokenBox.isCurrent(dismissToken) else {
                        return
                    }
                    self.panel.orderOut(nil)
                    self.panel.alphaValue = 1.0
                    self.panel.purgeRenderedCards()
                    MultiScreenController.shared.evaluateAutoHideNow()
                }
            })
        } else {
            panel.orderOut(nil)
            panel.alphaValue = 1.0
            panel.purgeRenderedCards()
            MultiScreenController.shared.evaluateAutoHideNow()
        }
    }

    // MARK: - Target Resolution & Async Enumeration

    private func resolveRunningTarget(for item: DockItem) -> NSRunningApplication? {
        switch item.kind {
        case .finder:
            return NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder")
                .first { !$0.isTerminated }
        case .application(let bundleID, let url):
            guard item.isRunning else { return nil }
            return DockModelReader.findRunningApplication(bundleID: bundleID, url: url)
        case .directoryOrFile, .separator, .spacer, .trash:
            return nil
        }
    }

    private func fetchAndPresent(
        item: DockItem,
        targetKey: String,
        pid: pid_t,
        bundleURL: URL?,
        anchorScreenRect: NSRect,
        dockBarScreenRect: NSRect,
        barPanel: DockBarPanel
    ) {
        let fetchToken = fetchTokenBox.advance()
        let tokenBox = fetchTokenBox
        let screens = NSScreen.screens
        let screenFrames = screens.map(\.frame)
        let primaryHeight = (screens.first(where: { $0.frame.origin == .zero }) ?? screens.first)?.frame.height ?? 1080.0
        let axTrusted = LiveAppMenuIntrospector.isAccessibilityTrusted
        let srGranted: Bool
        if #available(macOS 14.0, *) {
            srGranted = CGPreflightScreenCaptureAccess()
        } else {
            srGranted = false
        }

        let cgEntries = WindowPreviewCaptureWorker.readCGWindowsSynchronously(forPID: pid)

        LiveAppMenuIntrospector.axQueue.async { [weak self, weak barPanel] in
            guard tokenBox.isCurrent(fetchToken) else { return }

            let axResult: (entries: [WindowPreviewAXRawEntry], elementsByIndex: [Int: AXUIElement])
            if axTrusted {
                axResult = WindowPreviewCaptureWorker.readAXWindowsSynchronously(
                    forPID: pid,
                    token: fetchToken,
                    tokenBox: tokenBox
                )
            } else {
                axResult = ([], [:])
            }

            guard tokenBox.isCurrent(fetchToken) else { return }

            let merged = WindowPreviewMath.mergeWindows(
                pid: pid,
                appName: item.label,
                axWindows: axResult.entries,
                cgWindows: cgEntries,
                screenFramesAppKit: screenFrames,
                primaryScreenHeight: primaryHeight
            )

            var axByID: [String: SendableAXElement] = [:]
            for (descID, axIdx) in merged.matchedAXIndicesByDescriptorID {
                if let elem = axResult.elementsByIndex[axIdx] {
                    axByID[descID] = SendableAXElement(element: elem)
                }
            }
            let capturedAXByID = axByID

            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self = self,
                          self.fetchTokenBox.isCurrent(fetchToken),
                          self.pendingHoverKey == targetKey,
                          !self.isSuspended,
                          !self.isDismissing,
                          DockSettings.shared.showWindowPreviewsOnHover,
                          let barPanel = barPanel,
                          barPanel.isRevealed,
                          barPanel.isVisible,
                          !barPanel.isContextMenuOpen,
                          !barPanel.isFolderStackOpen,
                          !FolderStackController.shared.isVisible,
                          !FolderStackController.shared.isDraggingFile else {
                        return
                    }

                    self.pendingHoverKey = nil
                    self.pendingHoverBarPanel = nil

                    // Re-verify the pointer is STILL on the exact hovered Dock tile (bezel-mapped) so
                    // leaving the tile while AX was enumerating never pops up a stray preview.
                    let livePt = NSEvent.mouseLocation
                    guard let liveTile = barPanel.hoveredTile(atScreenPoint: livePt),
                          liveTile.item.id == item.id else {
                        return
                    }

                    guard !merged.descriptors.isEmpty else {
                        if self.isVisible && self.activeSession?.barPanel === barPanel {
                            self.dismiss(animated: false)
                        }
                        return
                    }

                    let useThumbnails = srGranted && merged.descriptors.contains(where: { $0.windowID > 0 })
                    let footerKind: FooterHintKind?
                    if !srGranted {
                        if #available(macOS 14.0, *) {
                            footerKind = .enableScreenRecording
                        } else {
                            footerKind = axTrusted ? nil : .enableAccessibility
                        }
                    } else if !axTrusted {
                        footerKind = .enableAccessibility
                    } else {
                        footerKind = nil
                    }

                    let liveRectInWin = liveTile.convert(liveTile.bounds, to: nil)
                    let liveAnchorScreenRect = barPanel.convertToScreen(liveRectInWin)
                    let liveDockBarRect = barPanel.visibleBarScreenRect()
                    let sessionToken = self.sessionTokenBox.advance()

                    let session = ActiveSession(
                        sessionToken: sessionToken,
                        itemID: item.id,
                        pid: pid,
                        appName: item.label,
                        appBundleURL: bundleURL,
                        appIcon: item.icon,
                        barPanel: barPanel,
                        screen: barPanel.assignedScreen ?? barPanel.screen ?? NSScreen.main,
                        edge: barPanel.currentEdge,
                        anchorScreenRect: liveAnchorScreenRect,
                        dockBarScreenRect: liveDockBarRect,
                        useThumbnailCards: useThumbnails,
                        footerKind: footerKind,
                        descriptors: merged.descriptors,
                        axElementsByID: capturedAXByID.mapValues(\.element),
                        sessionThumbnailsByID: [:]
                    )

                    self.presentSession(session)

                    if useThumbnails {
                        self.captureLiveThumbnailsAsync(for: merged.descriptors, pid: pid, sessionToken: sessionToken)
                    }
                }
            }
        }
    }

    // MARK: - Live ScreenCaptureKit Thumbnails (macOS 14+, strictly gated behind CGPreflightScreenCaptureAccess)

    private func captureLiveThumbnailsAsync(for descriptors: [WindowPreviewDescriptor], pid: pid_t, sessionToken: UInt64) {
        captureTokenBox.invalidate()
        activeCaptureTask?.cancel()
        activeCaptureTask = nil
        guard #available(macOS 14.0, *),
              !isSuspended,
              DockSettings.shared.showWindowPreviewsOnHover,
              CGPreflightScreenCaptureAccess() else {
            return
        }

        var targets: [WindowPreviewCaptureWorker.CaptureTarget] = []
        let existingSessionThumbs = activeSession?.sessionThumbnailsByID ?? [:]
        for desc in descriptors where desc.windowID > 0 && !desc.isMinimized {
            if existingSessionThumbs[desc.id] != nil {
                continue
            }
            let key = WindowPreviewThumbnailCache.cacheKey(windowID: desc.windowID, frame: desc.frameQuartz)
            if let cached = thumbnailCache.image(forKey: key) {
                activeSession?.sessionThumbnailsByID[desc.id] = cached
                panel.cardViewsByID[desc.id]?.setThumbnail(cached)
            } else {
                targets.append(.init(windowID: desc.windowID, descID: desc.id, cacheKey: key))
            }
        }
        guard !targets.isEmpty else { return }

        let tokenBox = sessionTokenBox
        let capBox = captureTokenBox
        let captureToken = capBox.advance()
        let cache = thumbnailCache
        let cacheEpoch = cache.currentEpoch()

        activeCaptureTask = Task.detached(priority: .userInitiated) { [weak self] in
            await WindowPreviewCaptureWorker.captureThumbnails(
                targets: targets,
                pid: pid,
                sessionToken: sessionToken,
                sessionTokenBox: tokenBox,
                captureToken: captureToken,
                captureTokenBox: capBox,
                cache: cache,
                cacheEpoch: cacheEpoch
            ) { descID, nsImage, deliveredSessionToken, deliveredCaptureToken in
                guard !Task.isCancelled,
                      let self = self,
                      !self.isSuspended,
                      self.isVisible,
                      self.captureTokenBox.isCurrent(deliveredCaptureToken),
                      var liveSession = self.activeSession,
                      liveSession.sessionToken == deliveredSessionToken,
                      let liveDesc = liveSession.descriptors.first(where: { $0.id == descID }),
                      !liveDesc.isMinimized else {
                    return
                }
                liveSession.sessionThumbnailsByID[descID] = nsImage
                self.activeSession = liveSession
                self.panel.cardViewsByID[descID]?.setThumbnail(nsImage)
            }
        }
    }

    // MARK: - Popover Presentation & Layout

    private func presentSession(_ session: ActiveSession) {
        let previousBar = activeSession?.barPanel
        let switchedAppOrBar = (activeSession?.itemID != session.itemID)
            || (activeSession?.pid != session.pid)
            || (previousBar !== session.barPanel)

        if let prev = previousBar, prev !== session.barPanel {
            prev.isWindowPreviewOpen = false
        }

        let wasVisible = panel.isVisible
        activeSession = session
        session.barPanel?.isWindowPreviewOpen = true
        HoverBubbleController.shared.hide()

        rebuildPanelContents(for: session, resetScrollOrigin: switchedAppOrBar || !wasVisible)

        if !wasVisible {
            panel.alphaValue = 0.0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1.0
            }
        } else {
            panel.alphaValue = 1.0
            panel.orderFrontRegardless()
        }

        installInteractionMonitors()
        cancelDismissGrace()
    }

    private func rebuildPanelContents(for session: ActiveSession, resetScrollOrigin: Bool) {
        panel.applyAppearanceAndCollectionBehavior()
        let visibleFrame = (session.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let legacyThickness: CGFloat = (NSScroller.preferredScrollerStyle == .legacy)
            ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
            : 0.0
        let layout = WindowPreviewMath.computePopoverLayout(
            cardCount: session.descriptors.count,
            useThumbnailCards: session.useThumbnailCards,
            hasFooterHint: session.footerKind != nil,
            anchorScreenRect: session.anchorScreenRect,
            dockBarScreenRect: session.dockBarScreenRect,
            screenVisibleFrame: visibleFrame,
            edge: session.edge,
            legacyScrollerThickness: legacyThickness
        )

        let savedScrollOrigin = resetScrollOrigin ? NSPoint.zero : panel.scrollView.contentView.bounds.origin

        panel.setFrame(layout.windowFrame, display: false)
        panel.contentView?.frame = NSRect(origin: .zero, size: layout.windowFrame.size)
        panel.effectView.frame = NSRect(origin: .zero, size: layout.windowFrame.size)

        panel.purgeRenderedCards()

        panel.scrollView.frame = layout.scrollViewportFrame
        panel.scrollView.hasHorizontalScroller = layout.needsScroll && !layout.isVerticalStack
        panel.scrollView.hasVerticalScroller = layout.needsScroll && layout.isVerticalStack
        panel.scrollView.translateVerticalWheelToHorizontal = !layout.isVerticalStack
        panel.documentContainer.frame = NSRect(origin: .zero, size: layout.contentSize)

        let showDisplayBadge = NSScreen.screens.count > 1

        for (idx, desc) in session.descriptors.enumerated() where idx < layout.cardFrames.count {
            let cachedThumb: NSImage?
            if session.useThumbnailCards && desc.windowID > 0 && !desc.isMinimized {
                if let inSession = session.sessionThumbnailsByID[desc.id] {
                    cachedThumb = inSession
                } else {
                    let key = WindowPreviewThumbnailCache.cacheKey(windowID: desc.windowID, frame: desc.frameQuartz)
                    cachedThumb = thumbnailCache.image(forKey: key)
                }
            } else {
                cachedThumb = nil
            }

            let card = WindowPreviewCardView(
                frame: layout.cardFrames[idx],
                descriptor: desc,
                appName: session.appName,
                appIcon: session.appIcon,
                thumbnail: cachedThumb,
                useThumbnailStyle: session.useThumbnailCards,
                showDisplayBadge: showDisplayBadge,
                onActivate: { [weak self] target in
                    self?.activateWindow(target)
                },
                onClose: { [weak self] target in
                    self?.closeWindow(target)
                },
                onMinimize: { [weak self] target in
                    self?.toggleMinimizeWindow(target)
                }
            )
            panel.documentContainer.addSubview(card)
            panel.cardViewsByID[desc.id] = card
        }

        if let footerRect = layout.footerFrame, let kind = session.footerKind {
            let title = (kind == .enableScreenRecording)
                ? L10n.windowPreviewEnableThumbnailsHint
                : L10n.windowPreviewEnableAccessibilityHint
            let btn = WindowPreviewFirstMouseButton(title: title, target: self, action: #selector(handleFooterHintClick))
            btn.isBordered = false
            btn.font = NSFont.systemFont(ofSize: 11.0, weight: .medium)
            btn.contentTintColor = .secondaryLabelColor
            btn.alignment = .center
            btn.frame = footerRect
            btn.wantsLayer = true
            btn.layer?.cornerRadius = 7
            btn.layer?.backgroundColor = (DockThemePalette.current.isDark
                ? NSColor.white.withAlphaComponent(0.06)
                : NSColor.black.withAlphaComponent(0.045)).cgColor
            panel.effectView.addSubview(btn)
            panel.footerButton = btn
        }

        let maxScrollX = max(0, layout.contentSize.width - panel.scrollView.contentView.bounds.width)
        let maxScrollY = max(0, layout.contentSize.height - panel.scrollView.contentView.bounds.height)
        let clampedOrigin = NSPoint(
            x: min(max(0, savedScrollOrigin.x), maxScrollX),
            y: min(max(0, savedScrollOrigin.y), maxScrollY)
        )
        panel.scrollView.contentView.scroll(to: clampedOrigin)
        panel.scrollView.reflectScrolledClipView(panel.scrollView.contentView)

        panel.displayIfNeeded()
    }

    @objc private func handleFooterHintClick() {
        let kind = activeSession?.footerKind
        dismiss(animated: false)
        guard let kind = kind else { return }
        switch kind {
        case .enableScreenRecording:
            if #available(macOS 14.0, *) {
                _ = CGRequestScreenCaptureAccess()
            }
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        case .enableAccessibility:
            LiveAppMenuIntrospector.promptForAccessibilityTrust(featureName: L10n.showWindowPreviewsOnHover)
        }
    }

    // MARK: - Window Actions (Focus / Verified Close / Verified Minimize)

    private func activateWindow(_ descriptor: WindowPreviewDescriptor) {
        guard let session = activeSession else {
            dismiss(animated: false)
            return
        }
        let pid = session.pid
        let bundleURL = session.appBundleURL
        let axElem = session.axElementsByID[descriptor.id]
        dismiss(animated: false)

        guard let runningApp = NSRunningApplication(processIdentifier: pid), !runningApp.isTerminated else {
            return
        }
        if runningApp.isHidden {
            runningApp.unhide()
        }

        let bringAppForeground: (@escaping @Sendable () -> Void) -> Void = { onActivated in
            if let url = bundleURL ?? runningApp.bundleURL {
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.activates = true
                cfg.createsNewApplicationInstance = false
                NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, _ in
                    onActivated()
                }
            } else {
                if #available(macOS 14.0, *) {
                    _ = runningApp.activate()
                } else {
                    _ = runningApp.activate(options: [.activateIgnoringOtherApps])
                }
                onActivated()
            }
        }

        guard let axElem = axElem, LiveAppMenuIntrospector.isAccessibilityTrusted else {
            bringAppForeground {}
            return
        }
        let axHandle = SendableAXElement(element: axElem)

        LiveAppMenuIntrospector.axQueue.async {
            let axWin = axHandle.element
            LiveAppMenuIntrospector.applyTimeout(axWin, seconds: 0.2)
            var minRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(axWin, kAXMinimizedAttribute as CFString, &minRef) == .success,
               ((minRef as? NSNumber)?.boolValue == true) {
                _ = AXUIElementSetAttributeValue(axWin, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            }
            _ = AXUIElementPerformAction(axWin, kAXRaiseAction as CFString)
            _ = AXUIElementSetAttributeValue(axWin, kAXMainAttribute as CFString, kCFBooleanTrue)
            _ = AXUIElementSetAttributeValue(axWin, kAXFocusedAttribute as CFString, kCFBooleanTrue)

            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    bringAppForeground {
                        LiveAppMenuIntrospector.axQueue.asyncAfter(deadline: .now() + 0.04) {
                            let targetWin = axHandle.element
                            LiveAppMenuIntrospector.applyTimeout(targetWin, seconds: 0.15)
                            _ = AXUIElementPerformAction(targetWin, kAXRaiseAction as CFString)
                            _ = AXUIElementSetAttributeValue(targetWin, kAXMainAttribute as CFString, kCFBooleanTrue)
                            _ = AXUIElementSetAttributeValue(targetWin, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                        }
                    }
                }
            }
        }
    }

    private func closeWindow(_ descriptor: WindowPreviewDescriptor) {
        guard let session = activeSession,
              let axWin = session.axElementsByID[descriptor.id],
              LiveAppMenuIntrospector.isAccessibilityTrusted else {
            return
        }
        let capturedToken = session.sessionToken
        let pid = session.pid
        let bundleURL = session.appBundleURL
        let tokenBox = sessionTokenBox
        let axHandle = SendableAXElement(element: axWin)

        LiveAppMenuIntrospector.axQueue.async { [weak self] in
            let targetWin = axHandle.element
            LiveAppMenuIntrospector.applyTimeout(targetWin, seconds: 0.2)
            var closeRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(targetWin, kAXCloseButtonAttribute as CFString, &closeRef) == .success,
                  let closeBtn = LiveAppMenuIntrospector.asAXElement(closeRef) else {
                return
            }
            LiveAppMenuIntrospector.applyTimeout(closeBtn, seconds: 0.15)
            guard AXUIElementPerformAction(closeBtn, kAXPressAction as CFString) == .success else {
                return
            }

            // Wait briefly and verify with explicit tri-state presence whether the window actually closed.
            LiveAppMenuIntrospector.axQueue.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                guard tokenBox.isCurrent(capturedToken) else { return }
                let presence = WindowPreviewCaptureWorker.queryAXWindowPresence(axHandle.element, inPID: pid)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self = self,
                              var liveSession = self.activeSession,
                              liveSession.sessionToken == capturedToken else {
                            return
                        }
                        switch presence {
                        case .absent:
                            self.captureTokenBox.invalidate()
                            self.activeCaptureTask?.cancel()
                            self.activeCaptureTask = nil
                            liveSession.descriptors.removeAll { $0.id == descriptor.id }
                            liveSession.axElementsByID.removeValue(forKey: descriptor.id)
                            liveSession.sessionThumbnailsByID.removeValue(forKey: descriptor.id)
                            if liveSession.descriptors.isEmpty {
                                self.dismiss(animated: true)
                            } else {
                                self.activeSession = liveSession
                                self.rebuildPanelContents(for: liveSession, resetScrollOrigin: false)
                                if liveSession.useThumbnailCards {
                                    self.captureLiveThumbnailsAsync(
                                        for: liveSession.descriptors,
                                        pid: liveSession.pid,
                                        sessionToken: liveSession.sessionToken
                                    )
                                }
                            }
                        case .present:
                            // Window stayed open (e.g., unsaved-document confirmation sheet): surface the app
                            // so the user can interact with the prompt instead of showing a falsely removed card.
                            self.dismiss(animated: false)
                            if let url = bundleURL ?? NSRunningApplication(processIdentifier: pid)?.bundleURL {
                                let cfg = NSWorkspace.OpenConfiguration()
                                cfg.activates = true
                                cfg.createsNewApplicationInstance = false
                                NSWorkspace.shared.openApplication(at: url, configuration: cfg, completionHandler: nil)
                            }
                        case .unknown:
                            // AX enumeration failed/timed out: do NOT assume the window closed or mutate UI.
                            break
                        }
                    }
                }
            }
        }
    }

    private func toggleMinimizeWindow(_ descriptor: WindowPreviewDescriptor) {
        guard let session = activeSession,
              let axWin = session.axElementsByID[descriptor.id],
              LiveAppMenuIntrospector.isAccessibilityTrusted else {
            return
        }
        let capturedToken = session.sessionToken
        let tokenBox = sessionTokenBox
        let targetMinimized = !descriptor.isMinimized
        let axHandle = SendableAXElement(element: axWin)

        LiveAppMenuIntrospector.axQueue.async { [weak self] in
            let targetWin = axHandle.element
            LiveAppMenuIntrospector.applyTimeout(targetWin, seconds: 0.2)
            let err = AXUIElementSetAttributeValue(
                targetWin,
                kAXMinimizedAttribute as CFString,
                targetMinimized ? kCFBooleanTrue : kCFBooleanFalse
            )
            guard err == .success else { return }
            if !targetMinimized {
                _ = AXUIElementPerformAction(targetWin, kAXRaiseAction as CFString)
            }
            // Re-read the actual AXMinimized state; if readback fails, keep existing UI untouched rather than fabricating success.
            var verifyRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(targetWin, kAXMinimizedAttribute as CFString, &verifyRef) == .success,
                  let num = verifyRef as? NSNumber else {
                return
            }
            let actualMinimized = num.boolValue
            guard tokenBox.isCurrent(capturedToken) else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self = self,
                          var liveSession = self.activeSession,
                          liveSession.sessionToken == capturedToken,
                          let idx = liveSession.descriptors.firstIndex(where: { $0.id == descriptor.id }) else {
                        return
                    }
                    let old = liveSession.descriptors[idx]
                    liveSession.descriptors[idx] = WindowPreviewDescriptor(
                        id: old.id,
                        pid: old.pid,
                        windowID: old.windowID,
                        title: old.title,
                        frameQuartz: old.frameQuartz,
                        isMinimized: actualMinimized,
                        isFocused: actualMinimized ? false : old.isFocused,
                        screenIndex: actualMinimized ? nil : old.screenIndex,
                        canRaise: old.canRaise,
                        canClose: old.canClose,
                        canMinimize: old.canMinimize
                    )
                    if actualMinimized {
                        self.captureTokenBox.invalidate()
                        self.activeCaptureTask?.cancel()
                        self.activeCaptureTask = nil
                        liveSession.sessionThumbnailsByID.removeValue(forKey: old.id)
                    }
                    self.activeSession = liveSession
                    self.rebuildPanelContents(for: liveSession, resetScrollOrigin: false)
                    if liveSession.useThumbnailCards {
                        self.captureLiveThumbnailsAsync(
                            for: liveSession.descriptors,
                            pid: liveSession.pid,
                            sessionToken: liveSession.sessionToken
                        )
                    }
                }
            }
        }
    }

    // MARK: - Outside Click & Pointer Exit Monitors (Zero Keystroke Monitoring)

    private func scheduleDismissGrace() {
        guard dismissGraceWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self = self else { return }
                self.dismissGraceWorkItem = nil
                guard let session = self.activeSession else { return }
                let pt = NSEvent.mouseLocation
                // If pointer moved onto a different Dock tile (e.g. Trash, folder, closed app),
                // dismiss regardless of corridor geometry.
                if let bar = session.barPanel,
                   let hovered = bar.hoveredTile(atScreenPoint: pt),
                   hovered.item.id != session.itemID {
                    self.dismiss(animated: true)
                    return
                }
                if WindowPreviewMath.isPointInKeepAliveCorridor(
                    point: pt,
                    anchorRect: session.anchorScreenRect,
                    popoverRect: self.panel.frame,
                    edge: session.edge
                ) {
                    return
                }
                self.dismiss(animated: true)
            }
        }
        dismissGraceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + dismissGraceDelay, execute: work)
    }

    private func cancelDismissGrace() {
        dismissGraceWorkItem?.cancel()
        dismissGraceWorkItem = nil
    }

    private func installInteractionMonitors() {
        removeInteractionMonitors()
        let clickMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let moveMask: NSEvent.EventTypeMask = [.mouseMoved]

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: clickMask) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self = self, self.isVisible else { return }
                let pt = NSEvent.mouseLocation
                if !self.panel.frame.contains(pt) {
                    self.dismiss(animated: false)
                }
            }
        }

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: clickMask) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self = self, self.isVisible else { return }
                if event.window !== self.panel {
                    self.dismiss(animated: false)
                }
            }
            return event
        }

        globalMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: moveMask) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.evaluateLivePointerKeepAlive()
            }
        }

        localMoveMonitor = NSEvent.addLocalMonitorForEvents(matching: moveMask) { [weak self] event in
            MainActor.assumeIsolated {
                self?.evaluateLivePointerKeepAlive()
            }
            return event
        }
    }

    private func evaluateLivePointerKeepAlive() {
        guard let session = activeSession, isVisible else { return }
        let pt = NSEvent.mouseLocation
        if let bar = session.barPanel,
           let hovered = bar.hoveredTile(atScreenPoint: pt),
           hovered.item.id != session.itemID {
            scheduleDismissGrace()
            return
        }
        if WindowPreviewMath.isPointInKeepAliveCorridor(
            point: pt,
            anchorRect: session.anchorScreenRect,
            popoverRect: panel.frame,
            edge: session.edge
        ) {
            cancelDismissGrace()
            return
        }
        scheduleDismissGrace()
    }

    private func removeInteractionMonitors() {
        if let m = globalMouseMonitor { NSEvent.removeMonitor(m); globalMouseMonitor = nil }
        if let m = localMouseMonitor { NSEvent.removeMonitor(m); localMouseMonitor = nil }
        if let m = globalMoveMonitor { NSEvent.removeMonitor(m); globalMoveMonitor = nil }
        if let m = localMoveMonitor { NSEvent.removeMonitor(m); localMoveMonitor = nil }
    }
}

#endif
