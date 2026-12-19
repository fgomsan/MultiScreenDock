import Cocoa
import QuartzCore
import QuickLookThumbnailing

// MARK: - Pure Data Model & Testable Layout/Sort Engine

struct FolderStackEntry: Equatable {
    let url: URL
    let displayName: String
    let isSubfolder: Bool
    let resolvedFolderURL: URL?
    let dateAdded: Date
    let dateModified: Date
    let dateCreated: Date
    let kindDescription: String
    let fileSize: Int64?

    var navigationTargetURL: URL {
        resolvedFolderURL ?? url
    }

    init(
        url: URL,
        displayName: String,
        isSubfolder: Bool,
        resolvedFolderURL: URL? = nil,
        dateAdded: Date,
        dateModified: Date,
        dateCreated: Date,
        kindDescription: String,
        fileSize: Int64?
    ) {
        self.url = url
        self.displayName = displayName
        self.isSubfolder = isSubfolder
        self.resolvedFolderURL = resolvedFolderURL
        self.dateAdded = dateAdded
        self.dateModified = dateModified
        self.dateCreated = dateCreated
        self.kindDescription = kindDescription
        self.fileSize = fileSize
    }
}

enum CascadeHorizontalDirection: Equatable {
    case right
    case left

    var opposite: CascadeHorizontalDirection {
        self == .right ? .left : .right
    }
}

struct CascadeChildPlacement: Equatable {
    let windowFrame: NSRect
    let cardFrame: NSRect
    let direction: CascadeHorizontalDirection
}

struct DynamicListCardMetrics: Equatable {
    let cardWidth: CGFloat
    let cardHeight: CGFloat
    let contentHeight: CGFloat
    let visibleBodyHeight: CGFloat
    let needsScroll: Bool
}

final class FolderStackCancellationBox {
    private let lock = NSLock()
    private var latestToken: Int = 0

    func advance() -> Int {
        lock.lock()
        latestToken &+= 1
        let token = latestToken
        lock.unlock()
        return token
    }

    func invalidate() {
        lock.lock()
        latestToken &+= 1
        lock.unlock()
    }

    func isCurrent(_ token: Int) -> Bool {
        lock.lock()
        let current = (latestToken == token)
        lock.unlock()
        return current
    }
}

enum FolderStackEngine {
    static let maxFanVisibleItems = 8
    static let maxPopoverRenderedItems = 200
    static let maxNavigationDepth = 16
    static let minVisibleAncestorStrip: CGFloat = 48.0

    // Native-density List Stack metrics (v1.11.0 dynamic resizing)
    static let listRowHeight: CGFloat = 24.0
    static let listPadY: CGFloat = 6.0
    static let listIconSize: CGFloat = 16.0
    static let listRootHeaderHeight: CGFloat = 36.0
    static let listChildHeaderHeight: CGFloat = 30.0
    static let listFooterHeight: CGFloat = 30.0
    static let listMinRootWidth: CGFloat = 248.0
    static let listMinChildWidth: CGFloat = 206.0
    static let listMaxWidthCap: CGFloat = 680.0

    static func initialCascadeDirection(for dockEdge: DockScreenEdge) -> CascadeHorizontalDirection {
        dockEdge == .right ? .left : .right
    }

    /// Dynamically sizes a List Folder Stack card (root or cascading child) to fit its actual items and
    /// full filenames without unnecessary scrolling or truncation — matching Apple's native Dock List view
    /// while strictly respecting the physical dimensions of `screenBounds`.
    static func computeDynamicListCardSize(
        entries: [FolderStackEntry],
        titleText: String,
        isRoot: Bool,
        isUnreadable: Bool,
        headerHeight: CGFloat,
        footerHeight: CGFloat,
        screenBounds: NSRect,
        dockEdge: DockScreenEdge = .left,
        anchorScreenRect: NSRect = .zero,
        measureTextWidth: ((String, NSFont) -> CGFloat)? = nil
    ) -> DynamicListCardMetrics {
        let measurer: (String, NSFont) -> CGFloat = measureTextWidth ?? { text, font in
            (text as NSString).size(withAttributes: [.font: font]).width
        }

        let headerFont = NSFont.systemFont(ofSize: isRoot ? 13.0 : 12.0, weight: .semibold)
        let rowFont = NSFont.systemFont(ofSize: 12.5, weight: .regular)

        // Physical display bounds always take precedence over visual minimums so cards never overflow tiny screens
        let physicalMaxW = max(120.0, floor(screenBounds.width - 12.0))
        let minW = min(isRoot ? listMinRootWidth : listMinChildWidth, physicalMaxW)
        let maxW = max(minW, min(listMaxWidthCap, min(physicalMaxW, floor(screenBounds.width * 0.48))))

        let fullVerticalBudget = max(80.0, floor(screenBounds.height - 16.0))
        let availableMaxCardH: CGFloat
        if isRoot && dockEdge == .bottom && !anchorScreenRect.isEmpty {
            let roomAboveDock = floor(screenBounds.maxY - (anchorScreenRect.maxY + 8.0) - 8.0)
            availableMaxCardH = roomAboveDock >= 80.0
                ? min(fullVerticalBudget, roomAboveDock)
                : fullVerticalBudget
        } else {
            availableMaxCardH = fullVerticalBudget
        }
        let maxBodyH = max(32.0, availableMaxCardH - headerHeight - footerHeight)

        let headerChrome: CGFloat = isRoot ? 118.0 : 54.0
        let headerNeededW = ceil(measurer(titleText, headerFont)) + headerChrome

        if isUnreadable {
            let contentH: CGFloat = 96.0
            let visBodyH = min(contentH, maxBodyH)
            let desiredMinW = min(240.0, physicalMaxW)
            let cardW = round(min(maxW, max(desiredMinW, max(minW, headerNeededW))))
            return DynamicListCardMetrics(
                cardWidth: cardW,
                cardHeight: min(availableMaxCardH, headerHeight + visBodyH + footerHeight),
                contentHeight: contentH,
                visibleBodyHeight: visBodyH,
                needsScroll: contentH > visBodyH + 0.5
            )
        }

        let rendered = entries.prefix(maxPopoverRenderedItems)
        if rendered.isEmpty {
            let contentH: CGFloat = 58.0
            let visBodyH = min(contentH, maxBodyH)
            let desiredMinW = min(220.0, physicalMaxW)
            let cardW = round(min(maxW, max(desiredMinW, max(minW, headerNeededW))))
            return DynamicListCardMetrics(
                cardWidth: cardW,
                cardHeight: min(availableMaxCardH, headerHeight + visBodyH + footerHeight),
                contentHeight: contentH,
                visibleBodyHeight: visBodyH,
                needsScroll: contentH > visBodyH + 0.5
            )
        }

        let contentH = listPadY * 2 + CGFloat(rendered.count) * listRowHeight
        let visBodyH = min(contentH, maxBodyH)
        let needsScroll = contentH > visBodyH + 0.5
        let scrollGutter: CGFloat = needsScroll ? 14.0 : 0.0

        var maxRowNeededW: CGFloat = 0
        for entry in rendered {
            // 6+6 outer row inset + 30 left icon/gap + (24 chevron | 10 right pad) + 8 breathing room
            let rowChrome: CGFloat = entry.isSubfolder ? 68.0 : 54.0
            let needed = ceil(measurer(entry.displayName, rowFont)) + rowChrome + scrollGutter
            if needed > maxRowNeededW {
                maxRowNeededW = needed
            }
        }

        let cardW = round(min(maxW, max(minW, max(headerNeededW, maxRowNeededW))))
        return DynamicListCardMetrics(
            cardWidth: cardW,
            cardHeight: min(availableMaxCardH, headerHeight + visBodyH + footerHeight),
            contentHeight: contentH,
            visibleBodyHeight: visBodyH,
            needsScroll: needsScroll
        )
    }

    /// Pre-resolved metadata for a dragged source file so `draggingUpdated` at 60-120 Hz performs
    /// zero filesystem/symlink resolution on the main thread.
    struct ResolvedDragSource {
        let url: URL
        let standardizedURL: URL
        let parentRealURL: URL
        let isSymlink: Bool
        let realURL: URL
        let volumeID: NSObject?

        init(
            url: URL,
            standardizedURL: URL,
            parentRealURL: URL,
            isSymlink: Bool,
            realURL: URL,
            volumeID: NSObject?
        ) {
            self.url = url
            self.standardizedURL = standardizedURL
            self.parentRealURL = parentRealURL
            self.isSymlink = isSymlink
            self.realURL = realURL
            self.volumeID = volumeID
        }

        init(url: URL) {
            self.url = url
            let std = url.standardizedFileURL
            self.standardizedURL = std
            self.parentRealURL = std.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
            let vals = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .volumeIdentifierKey])
            let symlink = vals?.isSymbolicLink == true
            self.isSymlink = symlink
            self.realURL = symlink ? std : std.resolvingSymlinksInPath().standardizedFileURL
            self.volumeID = vals?.volumeIdentifier as? NSObject
        }
    }

    struct ResolvedDropDestination {
        let url: URL
        let standardizedURL: URL
        let realURL: URL
        let volumeID: NSObject?

        init(url: URL, standardizedURL: URL, realURL: URL, volumeID: NSObject?) {
            self.url = url
            self.standardizedURL = standardizedURL
            self.realURL = realURL
            self.volumeID = volumeID
        }

        init(url: URL) {
            self.url = url
            let std = url.standardizedFileURL
            self.standardizedURL = std
            self.realURL = std.resolvingSymlinksInPath().standardizedFileURL
            self.volumeID = try? url.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        }
    }

    /// Filters dragged file URLs to those that can safely be moved/copied into `destFolderURL`.
    /// Preserves symlink identity for the final path component (moving `/B/link -> /A/doc` into `/A`
    /// is allowed and moves the link itself), while rejecting no-op same-parent drops and rejecting
    /// dropping a real directory onto itself or into any of its own descendants (including via symlinks).
    static func actionableDropURLs(
        from resolvedSources: [ResolvedDragSource],
        into destination: ResolvedDropDestination
    ) -> [ResolvedDragSource] {
        let destStd = destination.standardizedURL
        let destReal = destination.realURL
        let destRealPrefix = destReal.path.hasSuffix("/") ? destReal.path : destReal.path + "/"

        return resolvedSources.filter { src in
            guard src.url.isFileURL else { return false }
            // Exact path self-drop or direct parent no-op (comparing resolved parent directory)
            if src.standardizedURL == destStd { return false }
            if src.standardizedURL.deletingLastPathComponent() == destStd { return false }
            if src.parentRealURL == destReal { return false }

            // For real (non-symlink) directories, forbid dropping into self or any descendant
            if !src.isSymlink {
                if src.realURL == destReal { return false }
                let srcRealPrefix = src.realURL.path.hasSuffix("/") ? src.realURL.path : src.realURL.path + "/"
                if destReal.path.hasPrefix(srcRealPrefix) || destRealPrefix == srcRealPrefix {
                    return false
                }
            }
            return true
        }
    }

    static func actionableDropURLs(from sourceURLs: [URL], intoDestinationFolder destFolderURL: URL) -> [URL] {
        let sources = sourceURLs.map { ResolvedDragSource(url: $0) }
        let dest = ResolvedDropDestination(url: destFolderURL)
        return actionableDropURLs(from: sources, into: dest).map { $0.url }
    }

    /// Returns true if hovering a subfolder while dragging may spring-load it open for navigation.
    /// Unlike `actionableDropURLs`, this ALLOWS spring-loading the folder that directly contains
    /// a dragged file (so the user can navigate back into `A` and drill into `A/C`), while still
    /// forbidding spring-loading into a dragged real directory itself or its descendants.
    static func canSpringLoad(
        sources resolvedSources: [ResolvedDragSource],
        into destination: ResolvedDropDestination
    ) -> Bool {
        guard !resolvedSources.isEmpty else { return false }
        let destStd = destination.standardizedURL
        let destReal = destination.realURL
        let destRealPrefix = destReal.path.hasSuffix("/") ? destReal.path : destReal.path + "/"

        for src in resolvedSources {
            guard src.url.isFileURL else { continue }
            if src.standardizedURL == destStd { return false }
            if !src.isSymlink {
                if src.realURL == destReal { return false }
                let srcRealPrefix = src.realURL.path.hasSuffix("/") ? src.realURL.path : src.realURL.path + "/"
                if destReal.path.hasPrefix(srcRealPrefix) || destRealPrefix == srcRealPrefix {
                    return false
                }
            }
        }
        return true
    }

    static func canSpringLoad(sourceURLs: [URL], intoSubfolder targetFolderURL: URL) -> Bool {
        canSpringLoad(
            sources: sourceURLs.map { ResolvedDragSource(url: $0) },
            into: ResolvedDropDestination(url: targetFolderURL)
        )
    }

    /// Single source of truth for negotiating an `NSDragOperation` that obeys both AppKit's
    /// `draggingSourceOperationMask` intersection contract and cross-volume copy semantics.
    static func negotiatedDropOperation(
        sourceMask: NSDragOperation,
        optionHeld: Bool,
        isCrossVolume: Bool
    ) -> NSDragOperation {
        let wantsCopy = optionHeld || isCrossVolume || (!sourceMask.contains(.move) && sourceMask.contains(.copy))
        if wantsCopy {
            return sourceMask.contains(.copy) ? .copy : []
        }
        if sourceMask.contains(.move) {
            return .move
        }
        if sourceMask.contains(.copy) {
            return .copy
        }
        return []
    }

    /// Negotiates ONE uniform `NSDragOperation` for an entire batch of actionable sources into `destination`.
    /// If ANY file in the batch originates on another volume, the entire batch negotiates `.copy` (never
    /// announcing `.copy` while executing `moveItem` on same-volume items in the same drop!).
    static func negotiateBatchDropOperation(
        actionableSources: [ResolvedDragSource],
        destination: ResolvedDropDestination,
        sourceMask: NSDragOperation,
        optionHeld: Bool
    ) -> NSDragOperation {
        guard !actionableSources.isEmpty else { return [] }
        let anyCrossVolume: Bool
        if let destVol = destination.volumeID {
            anyCrossVolume = actionableSources.contains { src in
                guard let srcVol = src.volumeID else { return false }
                return srcVol != destVol
            }
        } else {
            anyCrossVolume = false
        }
        return negotiatedDropOperation(
            sourceMask: sourceMask,
            optionHeld: optionHeld,
            isCrossVolume: anyCrossVolume
        )
    }

    /// Computes screen-space placement for a cascading child List panel beside `parentCardFrame`,
    /// aligned horizontally with `anchorRowFrame` so sliding straight across enters item 0 cleanly.
    /// Automatically flips direction (`right <-> left`) when approaching the display border, preserves
    /// cumulative accessible strips on open ancestors (compressing dynamic width down to `minDynamicWidth`
    /// when needed on narrow displays), recomputes final facing direction after placement, and clamps
    /// the full `windowFrame` (including `shadowPad`) strictly inside `screenFrame`.
    static func cascadeChildPlacement(
        parentCardFrame: NSRect,
        anchorRowFrame: NSRect,
        childCardSize: NSSize,
        childHeaderHeight: CGFloat,
        shadowPad: CGFloat = 0.0,
        preferredDirection: CascadeHorizontalDirection,
        screenFrame: NSRect,
        ancestorCardFrames: [NSRect] = [],
        minDynamicWidth: CGFloat? = nil
    ) -> CascadeChildPlacement {
        let gap: CGFloat = 2.0
        let edgeMargin: CGFloat = 6.0

        func solveForWidth(_ requestedCardW: CGFloat) -> (cardX: CGFloat, cardW: CGFloat, cardY: CGFloat, obscured: Int, cappedMinStrip: CGFloat, distToIdeal: CGFloat) {
            let maxPhysicalCardW = max(80.0, floor(screenFrame.width - shadowPad * 2))
            let cardW = min(requestedCardW, maxPhysicalCardW)
            let totalWindowW = cardW + shadowPad * 2
            let totalWindowH = childCardSize.height + shadowPad * 2
            let marginX = min(edgeMargin, max(0, floor((screenFrame.width - totalWindowW) / 2)))
            let marginY = min(edgeMargin, max(0, floor((screenFrame.height - totalWindowH) / 2)))

            let minWindowX = screenFrame.minX + marginX
            let maxWindowX = max(minWindowX, screenFrame.maxX - marginX - totalWindowW)
            let minCardX = minWindowX + shadowPad
            let maxCardX = maxWindowX + shadowPad

            let minWindowY = screenFrame.minY + marginY
            let maxWindowY = max(minWindowY, screenFrame.maxY - marginY - totalWindowH)
            let minCardY = minWindowY + shadowPad
            let maxCardY = maxWindowY + shadowPad

            let idealCardMaxY = anchorRowFrame.maxY + childHeaderHeight + 6.0
            let rawCardY = idealCardMaxY - childCardSize.height
            let clampedCardY = round(min(max(rawCardY, minCardY), maxCardY))

            let rightX = parentCardFrame.maxX + gap
            let leftX = parentCardFrame.minX - gap - cardW
            let rightFits = rightX <= maxCardX + 0.5
            let leftFits = leftX >= minCardX - 0.5

            let rawCardX: CGFloat
            switch preferredDirection {
            case .right:
                if rightFits {
                    rawCardX = rightX
                } else if leftFits {
                    rawCardX = leftX
                } else {
                    let roomRight = screenFrame.maxX - parentCardFrame.maxX
                    let roomLeft = parentCardFrame.minX - screenFrame.minX
                    rawCardX = (roomLeft > roomRight) ? leftX : rightX
                }
            case .left:
                if leftFits {
                    rawCardX = leftX
                } else if rightFits {
                    rawCardX = rightX
                } else {
                    let roomRight = screenFrame.maxX - parentCardFrame.maxX
                    let roomLeft = parentCardFrame.minX - screenFrame.minX
                    rawCardX = (roomRight > roomLeft) ? rightX : leftX
                }
            }

            var clampedCardX = round(min(max(rawCardX, minCardX), maxCardX))

            if ancestorCardFrames.isEmpty {
                return (clampedCardX, cardW, clampedCardY, 0, minVisibleAncestorStrip, abs(clampedCardX - rawCardX))
            }

            let strip = minVisibleAncestorStrip
            let attachMinX = max(minCardX, round(parentCardFrame.minX - gap - cardW))
            let attachMaxX = min(maxCardX, round(parentCardFrame.maxX + gap))

            func subtractInterval(_ segments: [(CGFloat, CGFloat)], cutStart: CGFloat, cutEnd: CGFloat) -> [(CGFloat, CGFloat)] {
                var next: [(CGFloat, CGFloat)] = []
                for (a, b) in segments {
                    if cutEnd <= a || cutStart >= b {
                        next.append((a, b))
                    } else {
                        if cutStart > a { next.append((a, cutStart)) }
                        if cutEnd < b { next.append((cutEnd, b)) }
                    }
                }
                return next
            }

            func cumulativeExposedStrip(ofIndex idx: Int, adding child: NSRect) -> CGFloat {
                let anc = ancestorCardFrames[idx]
                var visibleSegments: [(CGFloat, CGFloat)] = [(anc.minX, anc.maxX)]
                if idx + 1 < ancestorCardFrames.count {
                    for higher in ancestorCardFrames[(idx + 1)...] {
                        if higher.maxY > anc.minY + 4.0 && higher.minY < anc.maxY - 4.0 {
                            visibleSegments = subtractInterval(visibleSegments, cutStart: higher.minX, cutEnd: higher.maxX)
                        }
                    }
                }
                if child.maxY > anc.minY + 4.0 && child.minY < anc.maxY - 4.0 {
                    visibleSegments = subtractInterval(visibleSegments, cutStart: child.minX, cutEnd: child.maxX)
                }
                return visibleSegments.map { $0.1 - $0.0 }.max() ?? 0
            }

            func evaluation(for candidateX: CGFloat) -> (obscured: Int, cappedMinStrip: CGFloat, distToIdeal: CGFloat) {
                let rect = NSRect(x: candidateX, y: clampedCardY, width: cardW, height: childCardSize.height)
                var obscured = 0
                var minExp = CGFloat.greatestFiniteMagnitude
                for idx in 0..<ancestorCardFrames.count {
                    let exp = cumulativeExposedStrip(ofIndex: idx, adding: rect)
                    if exp < strip - 0.5 {
                        obscured += 1
                    }
                    minExp = min(minExp, exp)
                }
                return (obscured, min(minExp, strip), abs(candidateX - rawCardX))
            }

            if attachMinX <= attachMaxX {
                clampedCardX = min(max(clampedCardX, attachMinX), attachMaxX)
            }

            let initialEval = evaluation(for: clampedCardX)
            var bestX = clampedCardX
            var bestEval = initialEval

            if initialEval.obscured > 0 && attachMinX <= attachMaxX {
                var rawCandidates: [CGFloat] = [
                    clampedCardX,
                    parentCardFrame.minX + strip,
                    parentCardFrame.maxX - strip - cardW,
                    attachMinX,
                    attachMaxX
                ]
                for anc in ancestorCardFrames {
                    rawCandidates.append(anc.minX + strip)
                    rawCandidates.append(anc.maxX - strip - cardW)
                    rawCandidates.append(anc.maxX + gap)
                    rawCandidates.append(anc.minX - gap - cardW)
                }

                for raw in rawCandidates {
                    let candX = round(min(max(raw, minCardX), maxCardX))
                    guard candX >= attachMinX - 0.5 && candX <= attachMaxX + 0.5 else { continue }
                    let ev = evaluation(for: candX)
                    let better: Bool
                    if ev.obscured != bestEval.obscured {
                        better = ev.obscured < bestEval.obscured
                    } else if abs(ev.cappedMinStrip - bestEval.cappedMinStrip) > 0.5 {
                        better = ev.cappedMinStrip > bestEval.cappedMinStrip
                    } else {
                        better = ev.distToIdeal < bestEval.distToIdeal - 0.5
                    }
                    if better {
                        bestX = candX
                        bestEval = ev
                    }
                }
            }
            return (bestX, cardW, clampedCardY, bestEval.obscured, bestEval.cappedMinStrip, bestEval.distToIdeal)
        }

        var chosen = solveForWidth(childCardSize.width)

        // If dynamic width obscures an ancestor on a narrow monitor, compress width down toward
        // `minDynamicWidth` (preferring the widest width that minimizes obscured ancestors).
        if chosen.obscured > 0, let minW = minDynamicWidth, childCardSize.width > minW + 1.0 {
            let roomRight = floor((screenFrame.maxX - edgeMargin - shadowPad) - (parentCardFrame.maxX + gap))
            let roomLeft = floor((parentCardFrame.minX - gap) - (screenFrame.minX + edgeMargin + shadowPad))
            var widthCandidates: [CGFloat] = [
                roomRight,
                roomLeft,
                round((childCardSize.width + minW) * 0.5),
                minW
            ]
            // Prefer wider cards first among equally good obscured counts
            widthCandidates = Array(Set(widthCandidates.map { round(min(childCardSize.width, max(minW, $0))) }))
                .filter { $0 < childCardSize.width - 0.5 }
                .sorted(by: >)

            for candW in widthCandidates {
                let alt = solveForWidth(candW)
                let better: Bool
                if alt.obscured != chosen.obscured {
                    better = alt.obscured < chosen.obscured
                } else if alt.obscured > 0 && abs(alt.cappedMinStrip - chosen.cappedMinStrip) > 1.0 {
                    better = alt.cappedMinStrip > chosen.cappedMinStrip
                } else {
                    better = false
                }
                if better {
                    chosen = alt
                }
            }
        }

        let cardFrame = NSRect(x: chosen.cardX, y: chosen.cardY, width: chosen.cardW, height: childCardSize.height)
        let windowFrame = NSRect(
            x: cardFrame.minX - shadowPad,
            y: cardFrame.minY - shadowPad,
            width: chosen.cardW + shadowPad * 2,
            height: childCardSize.height + shadowPad * 2
        )
        // Recompute actual facing direction AFTER any collision nudging so the diagonal safe triangle
        // always targets the real edge between parent and child!
        let finalDirection: CascadeHorizontalDirection
        if cardFrame.minX >= parentCardFrame.maxX - 1.0 {
            finalDirection = .right
        } else if cardFrame.maxX <= parentCardFrame.minX + 1.0 {
            finalDirection = .left
        } else {
            finalDirection = (cardFrame.midX >= parentCardFrame.midX) ? .right : .left
        }
        return CascadeChildPlacement(windowFrame: windowFrame, cardFrame: cardFrame, direction: finalDirection)
    }

    /// Classic diagonal safe-triangle test so moving diagonally from an active parent row toward its open
    /// cascading child panel never prematurely switches to a neighboring folder row.
    /// If `previousPoint` is provided and the pointer reversed horizontally away from the child card,
    /// immediately returns `false` so backtracking stays snappy.
    static func isPointInCascadeSafeTriangle(
        point: NSPoint,
        anchorMousePoint: NSPoint,
        childCardFrame: NSRect,
        childDirection: CascadeHorizontalDirection,
        previousPoint: NSPoint? = nil
    ) -> Bool {
        let edgeX = (childDirection == .right) ? childCardFrame.minX : childCardFrame.maxX
        // Only treat movement heading horizontally toward the child card edge as being in the safe corridor
        if childDirection == .right {
            guard point.x >= anchorMousePoint.x - 2.0 && point.x <= edgeX + 4.0 else { return false }
            if let prev = previousPoint, point.x < prev.x - 1.5 { return false }
        } else {
            guard point.x <= anchorMousePoint.x + 2.0 && point.x >= edgeX - 4.0 else { return false }
            if let prev = previousPoint, point.x > prev.x + 1.5 { return false }
        }
        let v1 = anchorMousePoint
        let v2 = NSPoint(x: edgeX, y: childCardFrame.maxY + 12.0)
        let v3 = NSPoint(x: edgeX, y: childCardFrame.minY - 12.0)
        return isPointInTriangle(point, v1, v2, v3)
    }

    private static func isPointInTriangle(_ p: NSPoint, _ a: NSPoint, _ b: NSPoint, _ c: NSPoint) -> Bool {
        func sign(_ p1: NSPoint, _ p2: NSPoint, _ p3: NSPoint) -> CGFloat {
            (p1.x - p3.x) * (p2.y - p3.y) - (p2.x - p3.x) * (p1.y - p3.y)
        }
        let d1 = sign(p, a, b)
        let d2 = sign(p, b, c)
        let d3 = sign(p, c, a)
        let hasNeg = (d1 < 0) || (d2 < 0) || (d3 < 0)
        let hasPos = (d1 > 0) || (d2 > 0) || (d3 > 0)
        return !(hasNeg && hasPos)
    }

    static func sortEntries(_ entries: [FolderStackEntry], by order: DockStackSortOrder) -> [FolderStackEntry] {
        entries.sorted { a, b in
            switch order {
            case .name:
                let cmp = a.displayName.localizedStandardCompare(b.displayName)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return a.url.path < b.url.path

            case .dateAdded:
                if a.dateAdded != b.dateAdded { return a.dateAdded > b.dateAdded }
                if a.dateModified != b.dateModified { return a.dateModified > b.dateModified }
                return a.displayName.localizedStandardCompare(b.displayName) == .orderedAscending

            case .dateModified:
                if a.dateModified != b.dateModified { return a.dateModified > b.dateModified }
                return a.displayName.localizedStandardCompare(b.displayName) == .orderedAscending

            case .dateCreated:
                if a.dateCreated != b.dateCreated { return a.dateCreated > b.dateCreated }
                return a.displayName.localizedStandardCompare(b.displayName) == .orderedAscending

            case .kind:
                let kindCmp = a.kindDescription.localizedStandardCompare(b.kindDescription)
                if kindCmp != .orderedSame { return kindCmp == .orderedAscending }
                return a.displayName.localizedStandardCompare(b.displayName) == .orderedAscending
            }
        }
    }

    /// Resolves whether to display as `.fan`, `.grid`, or `.list`.
    static func resolveEffectiveStyle(
        preference: FolderStackStylePreference,
        dockConfig: DockFolderStackConfig?,
        itemCount: Int,
        isSubfolder: Bool
    ) -> DockStackStyle {
        let baseStyle: DockStackStyle
        switch preference {
        case .dockDefault:
            baseStyle = dockConfig?.style ?? .automatic
        case .fan:
            baseStyle = .fan
        case .grid:
            baseStyle = .grid
        case .list:
            baseStyle = .list
        }

        // Empty folders or subfolder drill-downs always use a card view (Grid or List) with header/back navigation
        if itemCount == 0 {
            return baseStyle == .list ? .list : .grid
        }
        if isSubfolder && (baseStyle == .fan || baseStyle == .automatic) {
            return .grid
        }

        switch baseStyle {
        case .automatic:
            return itemCount <= 7 ? .fan : .grid
        case .fan:
            return .fan
        case .grid:
            return .grid
        case .list:
            return .list
        }
    }

    /// Computes curved icon center X positions (in screen coordinates) and Y offsets for Fan mode,
    /// curving gently rightward when space permits and leftward near a display's right border so neither
    /// the icon nor its left-side label pill ever clips off-screen.
    static func computeFanIconCenters(
        rowCount: Int,
        anchorMidX: CGFloat,
        baseY: CGFloat,
        screenMinX: CGFloat,
        screenMaxX: CGFloat,
        iconSize: CGFloat = 50,
        maxLabelPillWidth: CGFloat = 224
    ) -> [NSPoint] {
        guard rowCount > 0 else { return [] }
        let halfIcon = iconSize / 2.0
        let minAllowedCenterX = screenMinX + maxLabelPillWidth + 18 + halfIcon
        let maxAllowedCenterX = screenMaxX - halfIcon - 14

        let clampedBaseX: CGFloat
        if minAllowedCenterX <= maxAllowedCenterX {
            clampedBaseX = min(max(anchorMidX, minAllowedCenterX), maxAllowedCenterX)
        } else {
            clampedBaseX = min(max(anchorMidX, screenMinX + halfIcon + 12), screenMaxX - halfIcon - 12)
        }

        let roomRight = screenMaxX - (clampedBaseX + halfIcon)
        let direction: CGFloat = (roomRight >= 46) ? 1.0 : -1.0
        let maxCurve: CGFloat = min(28.0, max(10.0, (direction > 0 ? roomRight - 14 : (clampedBaseX - screenMinX) - 40)))
        let stepY: CGFloat = 56.0

        return (0..<rowCount).map { idx in
            let t = rowCount > 1 ? CGFloat(idx) / CGFloat(rowCount - 1) : 0
            let dx = sin(t * .pi * 0.58) * maxCurve * direction
            let rawX = clampedBaseX + dx
            let finalX = min(max(rawX, screenMinX + halfIcon + 12), screenMaxX - halfIcon - 12)
            let finalY = baseY + CGFloat(idx) * stepY
            return NSPoint(x: round(finalX), y: round(finalY))
        }
    }

    /// Resolves whether `url` represents a navigable subfolder — including UNIX symlinks (`ln -s`)
    /// and Finder aliases pointing to a readable, non-package directory — without triggering UI or
    /// mounting unmounted network volumes (`[.withoutUI, .withoutMounting]`).
    static func resolveNavigableSubfolderURL(
        for url: URL,
        resourceValues vals: URLResourceValues? = nil
    ) -> URL? {
        let info = vals ?? (try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isAliasFileKey]))
        let isSymlink = info?.isSymbolicLink ?? false
        let isAlias = info?.isAliasFile ?? false

        if !isSymlink && !isAlias {
            let isDir = info?.isDirectory ?? false
            let isPkg = info?.isPackage ?? false
            return (isDir && !isPkg) ? url : nil
        }

        // Resolve both UNIX symlinks and Finder alias files through URL(resolvingAliasFileAt:options:)
        // with [.withoutUI, .withoutMounting] so automount/network targets never trigger mounts or dialogs.
        guard let resolvedTarget = try? URL(
            resolvingAliasFileAt: url,
            options: [.withoutUI, .withoutMounting]
        ) else {
            return nil
        }
        let resolved = resolvedTarget.standardizedFileURL

        guard resolved.isFileURL else { return nil }
        var isDirObj: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDirObj),
              isDirObj.boolValue,
              FileManager.default.isReadableFile(atPath: resolved.path) else {
            return nil
        }
        let targetVals = try? resolved.resourceValues(forKeys: [.isPackageKey])
        guard targetVals?.isPackage != true else { return nil }
        return resolved
    }

    static func canDrillIntoSubfolder(currentDepth: Int, maxDepth: Int = maxNavigationDepth) -> Bool {
        currentDepth < maxDepth
    }

    static func readDirectoryEntries(at folderURL: URL, sortOrder: DockStackSortOrder) throws -> [FolderStackEntry] {
        let keys: [URLResourceKey] = [
            .localizedNameKey,
            .isDirectoryKey,
            .isPackageKey,
            .isSymbolicLinkKey,
            .isAliasFileKey,
            .isHiddenKey,
            .addedToDirectoryDateKey,
            .contentModificationDateKey,
            .creationDateKey,
            .localizedTypeDescriptionKey,
            .fileSizeKey
        ]
        let urls = try FileManager.default.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        )

        var entries: [FolderStackEntry] = []
        entries.reserveCapacity(urls.count)

        for u in urls {
            let name = u.lastPathComponent
            if name.hasPrefix(".") { continue }
            let vals = try? u.resourceValues(forKeys: Set(keys))
            if vals?.isHidden == true { continue }

            let resolvedSubfolder = resolveNavigableSubfolderURL(for: u, resourceValues: vals)
            let isSubfolder = (resolvedSubfolder != nil)
            let displayName = vals?.localizedName ?? name
            let modDate = vals?.contentModificationDate ?? .distantPast
            let createDate = vals?.creationDate ?? modDate
            let addedDate = vals?.addedToDirectoryDate ?? modDate
            let kindDesc = vals?.localizedTypeDescription ?? ""
            let size = vals?.fileSize.map { Int64($0) }

            entries.append(FolderStackEntry(
                url: u,
                displayName: displayName,
                isSubfolder: isSubfolder,
                resolvedFolderURL: (resolvedSubfolder != u) ? resolvedSubfolder : nil,
                dateAdded: addedDate,
                dateModified: modDate,
                dateCreated: createDate,
                kindDescription: kindDesc,
                fileSize: size
            ))
        }

        return sortEntries(entries, by: sortOrder)
    }
}

// MARK: - Fast Workspace Icon + Async QuickLook Thumbnail Cache

final class StackThumbnailProvider {
    static let shared = StackThumbnailProvider()

    private let cache = NSCache<NSString, NSImage>()
    private var inFlight = Set<String>()
    private let lock = NSLock()

    private init() {
        cache.countLimit = 240
    }

    func immediateIcon(for entry: FolderStackEntry) -> NSImage {
        let key = cacheKey(for: entry)
        if let cached = cache.object(forKey: key as NSString) {
            return cached
        }
        let icon = NSWorkspace.shared.icon(forFile: entry.url.path)
        icon.size = NSSize(width: 64, height: 64)
        return icon
    }

    func requestThumbnailIfHelpful(
        for entry: FolderStackEntry,
        pixelSize: CGFloat = 64,
        scale: CGFloat = 2.0,
        completion: @escaping (NSImage) -> Void
    ) {
        guard !entry.isSubfolder else { return }
        let key = cacheKey(for: entry)
        if let cached = cache.object(forKey: key as NSString) {
            completion(cached)
            return
        }

        lock.lock()
        if inFlight.contains(key) {
            lock.unlock()
            return
        }
        inFlight.insert(key)
        lock.unlock()

        let req = QLThumbnailGenerator.Request(
            fileAt: entry.url,
            size: CGSize(width: pixelSize, height: pixelSize),
            scale: max(1.0, scale),
            representationTypes: .thumbnail
        )
        QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { [weak self] rep, _ in
            guard let self = self else { return }
            self.lock.lock()
            self.inFlight.remove(key)
            self.lock.unlock()

            guard let cgImg = rep?.cgImage else { return }
            let nsImg = NSImage(cgImage: cgImg, size: NSSize(width: pixelSize, height: pixelSize))
            self.cache.setObject(nsImg, forKey: key as NSString)
            DispatchQueue.main.async {
                completion(nsImg)
            }
        }
    }

    private func cacheKey(for entry: FolderStackEntry) -> String {
        let ts = Int64(entry.dateModified.timeIntervalSince1970)
        return "\(entry.url.path)#\(ts)"
    }
}

// MARK: - Interactive Item Tile / Row Supporting Click, ⌘-Click, and File Drag-Out

final class DraggableStackItemControl: NSView, NSDraggingSource {
    let entry: FolderStackEntry?
    var onActivate: ((NSEvent.ModifierFlags) -> Void)?

    private var mouseDownPoint: NSPoint?
    private var mouseDownEvent: NSEvent?
    private var didStartDrag = false
    private var trackingArea: NSTrackingArea?
    var onHoverChange: ((Bool) -> Void)?

    init(entry: FolderStackEntry?, frame: NSRect) {
        self.entry = entry
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    /// Always return `self` rather than internal `NSImageView` / `NSTextField` / `NSVisualEffectView` subviews,
    /// ensuring `acceptsFirstMouse == true` on non-activating panels and preventing `NSControl` cell tracking
    /// from swallowing `mouseDragged` events when dragging by the icon or filename pill.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01 else { return nil }
        return frame.contains(point) ? self : nil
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
        onHoverChange?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChange?(false)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            super.mouseDown(with: event)
            return
        }
        guard let win = window else { return }

        let start = convert(event.locationInWindow, from: nil)
        mouseDownPoint = start
        mouseDownEvent = event
        didStartDrag = false

        while true {
            guard let next = win.nextEvent(
                matching: [.leftMouseDragged, .leftMouseUp],
                until: .distantFuture,
                inMode: .eventTracking,
                dequeue: true
            ) else { break }

            let cur = convert(next.locationInWindow, from: nil)

            if next.type == .leftMouseUp {
                if !didStartDrag && bounds.contains(cur) {
                    onActivate?(next.modifierFlags)
                }
                mouseDownPoint = nil
                mouseDownEvent = nil
                break
            }

            if next.type == .leftMouseDragged, let entry = entry {
                let dist = hypot(cur.x - start.x, cur.y - start.y)
                if dist >= 4.0 {
                    didStartDrag = true
                    mouseDownPoint = nil
                    mouseDownEvent = nil
                    initiateFileDragSession(for: entry, initialEvent: event, anchorInSelf: start)
                    break
                }
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag,
              let entry = entry,
              let start = mouseDownPoint else { return }
        let cur = convert(event.locationInWindow, from: nil)
        let dist = hypot(cur.x - start.x, cur.y - start.y)
        guard dist >= 4.0 else { return }

        didStartDrag = true
        let initial = mouseDownEvent ?? event
        mouseDownPoint = nil
        mouseDownEvent = nil
        initiateFileDragSession(for: entry, initialEvent: initial, anchorInSelf: start)
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            mouseDownPoint = nil
            mouseDownEvent = nil
        }
        guard !didStartDrag else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) {
            onActivate?(event.modifierFlags)
        }
    }

    private func initiateFileDragSession(for entry: FolderStackEntry, initialEvent: NSEvent, anchorInSelf: NSPoint) {
        let fileURL = entry.url.standardizedFileURL
        let dragItem = NSDraggingItem(pasteboardWriter: fileURL as NSURL)
        let icon = StackThumbnailProvider.shared.immediateIcon(for: entry)
        let side = max(16.0, min(48.0, min(bounds.width, bounds.height)))
        let clampedX = min(max(0.0, anchorInSelf.x - side * 0.5), max(0.0, bounds.width - side))
        let clampedY = min(max(0.0, anchorInSelf.y - side * 0.5), max(0.0, bounds.height - side))
        let dragFrame = NSRect(x: clampedX, y: clampedY, width: side, height: side)
        dragItem.setDraggingFrame(dragFrame, contents: icon)

        onHoverChange?(false)
        FolderStackController.shared.prepareForOutgoingFileDrag(
            sourceURLs: [fileURL],
            sourcePanel: window as? FolderStackPanel
        )
        let session = beginDraggingSession(with: [dragItem], event: initialEvent, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy, .move, .link, .generic]
    }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        FolderStackController.shared.didBeginOutgoingFileDrag(at: screenPoint)
    }

    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        FolderStackController.shared.handleOutgoingFileDragMoved(to: screenPoint)
        MultiScreenController.shared.syncMousePassthroughNow()
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        FolderStackController.shared.didEndOutgoingFileDrag()
        MultiScreenController.shared.syncMousePassthroughNow()
    }
}

// MARK: - Drag-Destination HUD Card View (Supports Spring-Loaded Cascade Drop Within MultiScreenDock)

private final class FolderStackDropCardView: NSVisualEffectView {
    let depth: Int
    let folderURL: URL
    weak var scrollView: NSScrollView?
    var rowViews: [DraggableStackItemControl] = []

    var onDragHoverUpdate: ((_ depth: Int, _ folderURL: URL, _ hoveredSubfolderRow: DraggableStackItemControl?, _ sender: NSDraggingInfo) -> NSDragOperation)?
    var onDragHoverExit: ((_ depth: Int) -> Void)?
    var onDragPerformDrop: ((_ depth: Int, _ folderURL: URL, _ targetSubfolderRow: DraggableStackItemControl?, _ sender: NSDraggingInfo) -> Bool)?

    private var isCardDropHighlighted = false

    init(frame: NSRect, depth: Int, folderURL: URL, acceptsDrops: Bool) {
        self.depth = depth
        self.folderURL = folderURL
        super.init(frame: frame)
        if acceptsDrops {
            registerForDraggedTypes([.fileURL])
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setCardDropHighlight(_ highlighted: Bool) {
        guard isCardDropHighlighted != highlighted else { return }
        isCardDropHighlighted = highlighted
        layer?.borderWidth = highlighted ? 2.0 : 0.85
        layer?.borderColor = highlighted
            ? NSColor.controlAccentColor.withAlphaComponent(0.95).cgColor
            : NSColor.white.withAlphaComponent(0.24).cgColor
    }

    private func subfolderRow(atWindowPoint winPt: NSPoint) -> DraggableStackItemControl? {
        if let sv = scrollView {
            let ptInClip = sv.contentView.convert(winPt, from: nil)
            guard sv.contentView.bounds.contains(ptInClip) else { return nil }
        }
        for row in rowViews {
            guard let entry = row.entry, entry.isSubfolder else { continue }
            let ptInRow = row.convert(winPt, from: nil)
            if row.bounds.contains(ptInRow) {
                return row
            }
        }
        return nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard FolderStackController.isInternalFolderDropSupported else { return [] }
        let row = subfolderRow(atWindowPoint: sender.draggingLocation)
        return onDragHoverUpdate?(depth, folderURL, row, sender) ?? []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard FolderStackController.isInternalFolderDropSupported else { return [] }
        let row = subfolderRow(atWindowPoint: sender.draggingLocation)
        return onDragHoverUpdate?(depth, folderURL, row, sender) ?? []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        setCardDropHighlight(false)
        onDragHoverExit?(depth)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard FolderStackController.isInternalFolderDropSupported else { return false }
        let row = subfolderRow(atWindowPoint: sender.draggingLocation)
        let op = onDragHoverUpdate?(depth, folderURL, row, sender) ?? []
        return !op.isEmpty
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard FolderStackController.isInternalFolderDropSupported else { return false }
        setCardDropHighlight(false)
        let row = subfolderRow(atWindowPoint: sender.draggingLocation)
        return onDragPerformDrop?(depth, folderURL, row, sender) ?? false
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        setCardDropHighlight(false)
        onDragHoverExit?(depth)
    }
}

// MARK: - Fan Pass-Through Root View (Clicks on Empty Space Dismiss Cleanly)

final class FanPassthroughRootView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = superview != nil ? convert(point, from: superview) : point
        guard bounds.contains(localPoint) else { return nil }
        for sub in subviews.reversed() {
            if let hit = sub.hitTest(localPoint) {
                return hit
            }
        }
        return nil
    }
}

private final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

private final class FolderActionButton: NSButton {
    var folderURL: URL?
}

// MARK: - Non-Activating Key-Capable Panel (Supports Escape Without Stealing Active App)

final class FolderStackPanel: NSPanel {
    var onEscapePressed: (() -> Void)?

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        acceptsMouseMovedEvents = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 3)
        var behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if DockSettings.shared.showOverFullScreen {
            behavior.insert(.fullScreenAuxiliary)
        }
        collectionBehavior = behavior
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func hitInteractiveView(atWindowPoint winPt: NSPoint) -> NSView? {
        guard let root = contentView else { return nil }
        let ptInRootSuper = root.superview != nil ? root.superview!.convert(winPt, from: nil) : winPt
        return root.hitTest(ptInRootSuper)
    }

    override func cancelOperation(_ sender: Any?) {
        onEscapePressed?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onEscapePressed?()
            return
        }
        super.keyDown(with: event)
    }
}

// MARK: - Central Folder Stack Controller

final class FolderStackController {
    static let shared = FolderStackController()

    /// Mac App Store sandbox only carries `files.user-selected.read-only`, so internal move/copy drops
    /// into arbitrary folders are strictly disabled in sandboxed/MAS builds (matching `DockTileView`).
    static var isInternalFolderDropSupported: Bool {
        !DockSettings.effectiveIsSandboxed && !DockSettings.effectiveIsAppStoreBuild
    }

    enum RootPresentationTrigger {
        case click
        case hoverSwitch
        case hoverOpen
    }

    private struct PendingRootLoad {
        let token: Int
        let folderURL: URL
        weak var barPanel: DockBarPanel?
        weak var sourceTile: DockTileView?
        var trigger: RootPresentationTrigger
    }

    private enum CascadeExpandTrigger {
        case hover
        case click
        case springLoad
    }

    private struct PendingCascadeLoad {
        let token: Int
        let sessionGeneration: Int
        let parentDepth: Int
        let sourceEntryURL: URL
        var trigger: CascadeExpandTrigger
    }

    private final class CascadeLevel {
        let depth: Int
        let panel: FolderStackPanel
        let folderURL: URL
        let sourceEntryURL: URL
        let cardFrameInScreen: NSRect
        let direction: CascadeHorizontalDirection
        var expandedEntryURL: URL?
        var rowViewsByEntryURL: [URL: DraggableStackItemControl] = [:]
        var scrollObserver: NSObjectProtocol?
        var lastScrollOriginY: CGFloat = 0

        init(
            depth: Int,
            panel: FolderStackPanel,
            folderURL: URL,
            sourceEntryURL: URL,
            cardFrameInScreen: NSRect,
            direction: CascadeHorizontalDirection
        ) {
            self.depth = depth
            self.panel = panel
            self.folderURL = folderURL
            self.sourceEntryURL = sourceEntryURL
            self.cardFrameInScreen = cardFrameInScreen
            self.direction = direction
        }
    }

    private static var roundedMaskCache: [Int: NSImage] = [:]

    private static func roundedMaskImage(cornerRadius: CGFloat) -> NSImage {
        let key = Int(round(cornerRadius))
        if let cached = roundedMaskCache[key] {
            return cached
        }
        let edge = cornerRadius * 2 + 2
        let size = NSSize(width: edge, height: edge)
        let img = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            return true
        }
        img.capInsets = NSEdgeInsets(top: cornerRadius, left: cornerRadius, bottom: cornerRadius, right: cornerRadius)
        img.resizingMode = .stretch
        roundedMaskCache[key] = img
        return img
    }

    private var panel: FolderStackPanel?
    private weak var activeBarPanel: DockBarPanel?
    private(set) var rootFolderURL: URL?
    private var navigationStack: [(url: URL, title: String)] = []
    private var currentDockConfig: DockFolderStackConfig?
    private var currentAnchorScreenRect: NSRect = .zero
    private weak var currentScreen: NSScreen?
    private var sessionStyleOverride: DockStackStyle?
    private(set) var isDraggingFile = false
    private(set) var isExternalFadeActive = false
    private var didConfirmDragSessionStart = false
    private var dragSourcePanel: FolderStackPanel?
    private var detachedDragSourcePanels: [FolderStackPanel] = []
    private var draggedSourceURLs: [URL] = []
    private var dragSessionNonce: Int = 0
    private var cachedDragSequenceNumber: Int?
    private var cachedPasteboardURLs: [URL] = []
    private var cachedResolvedSources: [FolderStackEngine.ResolvedDragSource]?
    private var cachedResolvedDestinations: [URL: FolderStackEngine.ResolvedDropDestination] = [:]
    private var pendingDestResolutions: Set<URL> = []
    private var dragOutsideFadeWorkItem: DispatchWorkItem?
    private var springLoadWorkItem: DispatchWorkItem?
    private var springLoadTarget: (depth: Int, url: URL?)?
    private var activeDragDropHighlightRow: (depth: Int, url: URL)?
    private weak var activeDragDropHighlightCard: FolderStackDropCardView?
    private var isFanSession = false
    private var pendingRootLoad: PendingRootLoad?

    // Cascading List hover state (depth 0 = root `panel`, depth 1..N = `cascadeLevels`)
    private var isInListCascadeMode = false
    private var sessionGeneration: Int = 0
    private var rootCardFrameInScreen: NSRect = .zero
    private var rootCascadeDirection: CascadeHorizontalDirection = .right
    private var rootExpandedEntryURL: URL?
    private var rootRowViewsByEntryURL: [URL: DraggableStackItemControl] = [:]
    private var rootScrollObserver: NSObjectProtocol?
    private var rootLastScrollOriginY: CGFloat = 0
    private var cascadeLevels: [CascadeLevel] = []
    private var cascadeHoverWorkItem: DispatchWorkItem?
    private var pendingHoverTarget: (depth: Int, url: URL)?
    private var pendingCascadeLoad: PendingCascadeLoad?
    private var safeAnchorPoint: NSPoint?
    private var safeAnchorDepth: Int?
    private var safeAnchorTimestamp: CFAbsoluteTime = 0
    private var lastCascadeHoverMousePoint: NSPoint?

    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var workspaceObserversInstalled = false
    private let ioQueue = DispatchQueue(label: "io.github.fgomsan.MultiScreenDock.folderstack.io", qos: .userInitiated)
    private let directoryCancellation = FolderStackCancellationBox()
    private let cascadeCancellation = FolderStackCancellationBox()

    private init() {}

    private var allOpenPanels: [FolderStackPanel] {
        var result: [FolderStackPanel] = []
        if let root = panel {
            result.append(root)
        }
        result.append(contentsOf: cascadeLevels.map { $0.panel })
        return result
    }

    var isVisible: Bool {
        panel?.isVisible == true && !isExternalFadeActive
    }

    func isPresented(for folderURL: URL, on barPanel: DockBarPanel?) -> Bool {
        guard isVisible else { return false }
        return rootFolderURL?.standardizedFileURL == folderURL.standardizedFileURL && activeBarPanel === barPanel
    }

    /// Keeps all stack panels and their `DraggableStackItemControl` (`NSDraggingSource`) alive in memory and
    /// attached to valid `NSWindow`s for the full duration of a drag. In List/Grid card views, panels remain
    /// visible and interactive for spring-loaded internal drops within MultiScreenDock, and automatically fade
    /// out once the pointer drags outside the stack toward Finder or another app/monitor.
    func prepareForOutgoingFileDrag(sourceURLs: [URL] = [], sourcePanel: FolderStackPanel? = nil) {
        isDraggingFile = true
        isExternalFadeActive = false
        didConfirmDragSessionStart = false
        dragSessionNonce &+= 1
        let capturedNonce = dragSessionNonce
        draggedSourceURLs = sourceURLs
        cachedDragSequenceNumber = nil
        cachedPasteboardURLs = sourceURLs
        cachedResolvedSources = nil
        cachedResolvedDestinations.removeAll()
        pendingDestResolutions.removeAll()
        dragSourcePanel = sourcePanel
        cancelPendingCascadeHover()
        cancelSpringLoadTimer()
        dragOutsideFadeWorkItem?.cancel()
        dragOutsideFadeWorkItem = nil
        cascadeCancellation.invalidate()
        pendingCascadeLoad = nil
        removeClickOutsideMonitors()

        if Self.isInternalFolderDropSupported && !sourceURLs.isEmpty {
            let destsToWarm = allVisibleDropCandidateURLs()
            ioQueue.async { [weak self] in
                let resolvedSources = sourceURLs.map { FolderStackEngine.ResolvedDragSource(url: $0) }
                var resolvedDests: [URL: FolderStackEngine.ResolvedDropDestination] = [:]
                for u in destsToWarm {
                    resolvedDests[u] = FolderStackEngine.ResolvedDropDestination(url: u)
                }
                DispatchQueue.main.async {
                    guard let self = self, self.isDraggingFile, self.dragSessionNonce == capturedNonce else { return }
                    self.cachedResolvedSources = resolvedSources
                    for (k, v) in resolvedDests {
                        self.cachedResolvedDestinations[k] = v
                    }
                }
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self = self, self.isDraggingFile, self.dragSessionNonce == capturedNonce, !self.didConfirmDragSessionStart else { return }
            // Safety recovery if AppKit aborted drag startup before `willBeginAt`
            self.isDraggingFile = false
            self.isExternalFadeActive = false
            self.dragSourcePanel = nil
            self.draggedSourceURLs.removeAll()
            self.clearDragMetadataCache()
            self.closeDetachedDragSourcePanels()
            self.dismiss(animated: false)
        }
    }

    private func allVisibleDropCandidateURLs() -> [URL] {
        var urls: [URL] = []
        if let root = navigationStack.last?.url ?? rootFolderURL {
            urls.append(root)
        }
        for level in cascadeLevels {
            urls.append(level.folderURL)
        }
        return urls
    }

    private func clearDragMetadataCache() {
        cachedDragSequenceNumber = nil
        cachedPasteboardURLs.removeAll()
        cachedResolvedSources = nil
        cachedResolvedDestinations.removeAll()
        pendingDestResolutions.removeAll()
    }

    func didBeginOutgoingFileDrag(at screenPoint: NSPoint = NSEvent.mouseLocation) {
        isDraggingFile = true
        didConfirmDragSessionStart = true
        if isFanSession || !Self.isInternalFolderDropSupported {
            // Fan view has no folder drop cards, and sandboxed MAS builds cannot move/copy into folders;
            // fade out immediately so external targets underneath accept the drag seamlessly.
            fadePanelsOutForExternalDrag()
            return
        }
        // Direct/Homebrew List & Grid card views: keep stack panels visible and interactive so user can
        // drag & spring-load across nested folders inside MultiScreenDock!
        handleOutgoingFileDragMoved(to: screenPoint)
    }

    func handleOutgoingFileDragMoved(to screenPoint: NSPoint) {
        guard isDraggingFile, !isExternalFadeActive else { return }

        let margin: CGFloat = 32.0
        let insideAnyStackPanel = allOpenPanels.contains { win in
            win.isVisible && win.frame.insetBy(dx: -margin, dy: -margin).contains(screenPoint)
        }
        let insideDockBar = activeBarPanel?.frame.insetBy(dx: -12.0, dy: -12.0).contains(screenPoint) == true

        if insideAnyStackPanel || insideDockBar {
            dragOutsideFadeWorkItem?.cancel()
            dragOutsideFadeWorkItem = nil
            return
        }

        // Pointer left all open stack panels (and Dock bar): after brief 180 ms grace for fast diagonal moves,
        // fade the stack out so windows underneath (Finder, Chrome, Slack, etc.) can accept the drop cleanly.
        guard dragOutsideFadeWorkItem == nil else { return }
        let capturedSession = sessionGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self = self,
                  self.isDraggingFile,
                  !self.isExternalFadeActive,
                  self.sessionGeneration == capturedSession else {
                return
            }
            self.dragOutsideFadeWorkItem = nil
            let livePt = NSEvent.mouseLocation
            let stillInside = self.allOpenPanels.contains { win in
                win.isVisible && win.frame.insetBy(dx: -margin, dy: -margin).contains(livePt)
            } || (self.activeBarPanel?.frame.insetBy(dx: -12.0, dy: -12.0).contains(livePt) == true)
            if !stillInside {
                self.fadePanelsOutForExternalDrag()
            }
        }
        dragOutsideFadeWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    private func fadePanelsOutForExternalDrag() {
        guard !isExternalFadeActive else { return }
        isExternalFadeActive = true
        cancelSpringLoadTimer()
        clearInternalDragDropHighlights()
        cascadeCancellation.invalidate()
        pendingCascadeLoad = nil

        let panels = allOpenPanels
        guard !panels.isEmpty else { return }
        for win in panels {
            win.ignoresMouseEvents = true
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.10
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            for win in panels {
                win.animator().alphaValue = 0.0
            }
        }
    }

    func didEndOutgoingFileDrag() {
        isDraggingFile = false
        isExternalFadeActive = false
        didConfirmDragSessionStart = false
        dragSessionNonce &+= 1
        dragOutsideFadeWorkItem?.cancel()
        dragOutsideFadeWorkItem = nil
        cancelSpringLoadTimer()
        clearInternalDragDropHighlights()
        clearDragMetadataCache()
        dragSourcePanel = nil
        draggedSourceURLs.removeAll()
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.closeDetachedDragSourcePanels()
            self.dismiss(animated: false)
        }
    }

    private func closeDetachedDragSourcePanels() {
        guard !detachedDragSourcePanels.isEmpty else { return }
        let panels = detachedDragSourcePanels
        detachedDragSourcePanels.removeAll()
        for win in panels {
            win.orderOut(nil)
            win.close()
        }
    }

    private func cancelSpringLoadTimer() {
        springLoadWorkItem?.cancel()
        springLoadWorkItem = nil
        springLoadTarget = nil
    }

    private func clearInternalDragDropHighlights() {
        activeDragDropHighlightCard?.setCardDropHighlight(false)
        activeDragDropHighlightCard = nil
        if let prev = activeDragDropHighlightRow {
            activeDragDropHighlightRow = nil
            refreshRowHighlights(atDepth: prev.depth)
        }
    }

    func toggleOrPresent(
        folderURL: URL,
        title: String,
        dockConfig: DockFolderStackConfig?,
        anchorScreenRect: NSRect,
        on screen: NSScreen?,
        barPanel: DockBarPanel?
    ) {
        if isPresented(for: folderURL, on: barPanel) {
            dismiss(animated: true)
            return
        }
        presentFolder(
            folderURL: folderURL,
            title: title,
            dockConfig: dockConfig,
            anchorScreenRect: anchorScreenRect,
            on: screen,
            barPanel: barPanel,
            sourceTile: nil,
            trigger: .click,
            animateInitialReveal: true
        )
    }

    /// Non-toggling presentation triggered by hovering a root folder tile on the Dock bar
    /// (either when switching between pinned folders while a stack is open, or when
    /// `hoverOpensFolderStacks` is enabled). Never steals focus to Finder if reading fails.
    func presentFromHover(
        folderURL: URL,
        title: String,
        dockConfig: DockFolderStackConfig?,
        anchorScreenRect: NSRect,
        on screen: NSScreen?,
        barPanel: DockBarPanel?,
        sourceTile: DockTileView? = nil,
        isSwitchingOpenStack: Bool = false
    ) {
        guard !isDraggingFile else { return }
        if isPresented(for: folderURL, on: barPanel) {
            return
        }
        presentFolder(
            folderURL: folderURL,
            title: title,
            dockConfig: dockConfig,
            anchorScreenRect: anchorScreenRect,
            on: screen,
            barPanel: barPanel,
            sourceTile: sourceTile,
            trigger: isSwitchingOpenStack ? .hoverSwitch : .hoverOpen,
            animateInitialReveal: !isVisible
        )
    }

    /// Cancels an in-flight hover-initiated directory enumeration for `barPanel` (never cancelling click loads).
    func cancelPendingHoverPresentation(for barPanel: DockBarPanel) {
        guard let pending = pendingRootLoad,
              pending.trigger != .click,
              pending.barPanel === barPanel else {
            return
        }
        pendingRootLoad = nil
        directoryCancellation.invalidate()
    }

    private func presentFolder(
        folderURL: URL,
        title: String,
        dockConfig: DockFolderStackConfig?,
        anchorScreenRect: NSRect,
        on screen: NSScreen?,
        barPanel: DockBarPanel?,
        sourceTile: DockTileView?,
        trigger: RootPresentationTrigger,
        animateInitialReveal: Bool
    ) {
        let stdFolderURL = folderURL.standardizedFileURL

        // Deduplicate identical in-flight root read (upgrading hover -> click if user clicked mid-load)
        if var existing = pendingRootLoad,
           existing.folderURL.standardizedFileURL == stdFolderURL,
           existing.barPanel === barPanel {
            if trigger == .click && existing.trigger != .click {
                existing.trigger = .click
                pendingRootLoad = existing
            }
            return
        }

        // Enumerate directory on a background queue with cancellation token so huge/network folders never freeze the main thread
        let cfg = dockConfig ?? DockFolderStackConfig.parse(from: [:], folderURL: folderURL)
        let cancelBox = directoryCancellation
        let token = cancelBox.advance()
        pendingRootLoad = PendingRootLoad(
            token: token,
            folderURL: stdFolderURL,
            barPanel: barPanel,
            sourceTile: sourceTile,
            trigger: trigger
        )

        ioQueue.async { [weak self] in
            guard cancelBox.isCurrent(token) else { return }
            let result: Result<[FolderStackEntry], Error> = Result {
                try FolderStackEngine.readDirectoryEntries(at: folderURL, sortOrder: cfg.sortOrder)
            }
            DispatchQueue.main.async {
                guard let self = self,
                      !self.isDraggingFile,
                      cancelBox.isCurrent(token),
                      let activeLoad = self.pendingRootLoad,
                      activeLoad.token == token else {
                    return
                }
                self.pendingRootLoad = nil
                let effectiveTrigger = activeLoad.trigger

                // Revalidate hover intent, bar state, setting, and live cursor inside originating tile!
                if effectiveTrigger != .click {
                    guard let bar = activeLoad.barPanel,
                          bar.isRevealed,
                          !bar.isContextMenuOpen else {
                        return
                    }
                    if effectiveTrigger == .hoverSwitch {
                        guard bar.isFolderStackOpen else { return }
                    } else {
                        guard DockSettings.shared.hoverOpensFolderStacks || bar.isFolderStackOpen else { return }
                    }
                    if let tile = activeLoad.sourceTile {
                        let liveWinPt = bar.convertPoint(fromScreen: NSEvent.mouseLocation)
                        let ptInTile = tile.convert(liveWinPt, from: nil)
                        guard tile.bounds.contains(ptInTile) else { return }
                    }
                }

                switch result {
                case .failure:
                    if effectiveTrigger == .click {
                        self.dismiss(animated: false)
                        self.openInFinder(folderURL)
                    }
                    // On hover failure: never activate Finder or steal focus; leave existing stack/Dock intact!
                case .success(let entries):
                    self.dismiss(animated: false)
                    self.installWorkspaceObserversIfNeeded()

                    self.activeBarPanel = barPanel
                    barPanel?.isFolderStackOpen = true
                    self.rootFolderURL = folderURL
                    self.navigationStack = [(url: folderURL, title: title)]
                    self.currentDockConfig = cfg
                    self.currentAnchorScreenRect = anchorScreenRect
                    self.currentScreen = screen ?? NSScreen.main
                    self.sessionStyleOverride = nil

                    self.renderCurrentFolder(preloadedEntries: entries, animated: animateInitialReveal)
                    self.installClickOutsideMonitors()
                }
            }
        }
    }

    func dismiss(animated: Bool) {
        guard !isDraggingFile else { return }
        sessionGeneration &+= 1
        pendingRootLoad = nil
        directoryCancellation.invalidate()
        cascadeCancellation.invalidate()
        cancelPendingCascadeHover()
        cancelSpringLoadTimer()
        clearInternalDragDropHighlights()
        dragOutsideFadeWorkItem?.cancel()
        dragOutsideFadeWorkItem = nil
        pendingCascadeLoad = nil
        clearSafeTriangleState()
        isInListCascadeMode = false
        isFanSession = false
        rootExpandedEntryURL = nil
        rootRowViewsByEntryURL.removeAll()
        removeRootScrollObserver()
        removeClickOutsideMonitors()
        if let bar = activeBarPanel {
            bar.isFolderStackOpen = false
        }
        activeBarPanel = nil
        rootFolderURL = nil
        navigationStack.removeAll()
        sessionStyleOverride = nil
        closeDetachedDragSourcePanels()

        let childPanels = cascadeLevels.map { level -> FolderStackPanel in
            if let obs = level.scrollObserver {
                NotificationCenter.default.removeObserver(obs)
                level.scrollObserver = nil
            }
            return level.panel
        }
        cascadeLevels.removeAll()

        let existing = panel
        panel = nil

        var windowsToClose: [FolderStackPanel] = []
        if let existing = existing {
            windowsToClose.append(existing)
        }
        windowsToClose.append(contentsOf: childPanels)

        guard !windowsToClose.isEmpty else {
            MultiScreenController.shared.evaluateAutoHideNow()
            return
        }

        if animated && windowsToClose.contains(where: { $0.isVisible }) {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.13
                ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                for win in windowsToClose {
                    win.animator().alphaValue = 0.0
                }
            }, completionHandler: {
                for win in windowsToClose {
                    win.orderOut(nil)
                    win.close()
                }
                MultiScreenController.shared.evaluateAutoHideNow()
            })
        } else {
            for win in windowsToClose {
                win.orderOut(nil)
                win.close()
            }
            MultiScreenController.shared.evaluateAutoHideNow()
        }
    }

    private func cancelPendingCascadeHover() {
        cascadeHoverWorkItem?.cancel()
        cascadeHoverWorkItem = nil
        pendingHoverTarget = nil
    }

    private func clearSafeTriangleState() {
        safeAnchorPoint = nil
        safeAnchorDepth = nil
        safeAnchorTimestamp = 0
        lastCascadeHoverMousePoint = nil
    }

    private func removeRootScrollObserver() {
        if let obs = rootScrollObserver {
            NotificationCenter.default.removeObserver(obs)
            rootScrollObserver = nil
        }
        rootLastScrollOriginY = 0
    }

    private func closeCascadeLevels(deeperThan maxKeptDepth: Int, invalidateLoads: Bool = true) {
        cancelPendingCascadeHover()
        if invalidateLoads {
            cascadeCancellation.invalidate()
            pendingCascadeLoad = nil
        }
        if let anchorDepth = safeAnchorDepth, anchorDepth >= maxKeptDepth {
            clearSafeTriangleState()
        }
        if let hl = activeDragDropHighlightRow, hl.depth > maxKeptDepth {
            activeDragDropHighlightRow = nil
        }
        if let hlCard = activeDragDropHighlightCard, hlCard.depth > maxKeptDepth {
            hlCard.setCardDropHighlight(false)
            activeDragDropHighlightCard = nil
        }
        var kept: [CascadeLevel] = []
        for level in cascadeLevels {
            if level.depth > maxKeptDepth {
                if let obs = level.scrollObserver {
                    NotificationCenter.default.removeObserver(obs)
                    level.scrollObserver = nil
                }
                if isDraggingFile && level.panel === dragSourcePanel {
                    // Preserve the originating NSDraggingSource panel alive (hidden & mouse-transparent)
                    // until AppKit calls `draggingSession(_:endedAt:operation:)`.
                    level.panel.ignoresMouseEvents = true
                    level.panel.alphaValue = 0.0
                    level.panel.orderOut(nil)
                    if !detachedDragSourcePanels.contains(where: { $0 === level.panel }) {
                        detachedDragSourcePanels.append(level.panel)
                    }
                } else {
                    level.panel.orderOut(nil)
                    level.panel.close()
                }
            } else {
                kept.append(level)
            }
        }
        cascadeLevels = kept

        if maxKeptDepth == 0 {
            rootExpandedEntryURL = nil
            refreshRowHighlights(atDepth: 0)
        } else {
            for level in cascadeLevels where level.depth >= maxKeptDepth {
                level.expandedEntryURL = nil
                refreshRowHighlights(atDepth: level.depth)
            }
        }
    }

    // MARK: - Rendering Modes (Fan / Grid / List)

    private func renderCurrentFolder(preloadedEntries: [FolderStackEntry]? = nil, animated: Bool) {
        guard let current = navigationStack.last,
              let screen = currentScreen ?? NSScreen.main else {
            dismiss(animated: false)
            return
        }

        let sortOrder = currentDockConfig?.sortOrder ?? .name
        guard let entries = preloadedEntries else {
            let targetURL = current.url
            let cancelBox = directoryCancellation
            let token = cancelBox.advance()
            ioQueue.async { [weak self] in
                guard cancelBox.isCurrent(token) else { return }
                let result: Result<[FolderStackEntry], Error> = Result {
                    try FolderStackEngine.readDirectoryEntries(at: targetURL, sortOrder: sortOrder)
                }
                DispatchQueue.main.async {
                    guard let self = self, cancelBox.isCurrent(token) else { return }
                    switch result {
                    case .failure:
                        self.dismiss(animated: false)
                        self.openInFinder(targetURL)
                    case .success(let loaded):
                        self.renderCurrentFolder(preloadedEntries: loaded, animated: animated)
                    }
                }
            }
            return
        }

        let isSubfolder = navigationStack.count > 1
        let effectiveStyle: DockStackStyle
        if let override = sessionStyleOverride {
            effectiveStyle = (entries.isEmpty && override == .fan) ? .grid : override
        } else {
            effectiveStyle = FolderStackEngine.resolveEffectiveStyle(
                preference: DockSettings.shared.folderStackStyle,
                dockConfig: currentDockConfig,
                itemCount: entries.count,
                isSubfolder: isSubfolder
            )
        }

        let dockEdge = activeBarPanel?.currentEdge ?? DockSettings.shared.effectiveDockEdge()
        let finalStyle: DockStackStyle = (dockEdge.isVertical && effectiveStyle == .fan) ? .grid : effectiveStyle

        switch finalStyle {
        case .fan:
            isFanSession = true
            isInListCascadeMode = false
            removeRootScrollObserver()
            closeCascadeLevels(deeperThan: 0)
            presentFanWindow(entries: entries, folderURL: current.url, on: screen, animated: animated)
        case .grid, .automatic:
            isFanSession = false
            isInListCascadeMode = false
            closeCascadeLevels(deeperThan: 0)
            presentCardWindow(entries: entries, folderTitle: current.title, folderURL: current.url, style: .grid, on: screen, animated: animated)
        case .list:
            isFanSession = false
            isInListCascadeMode = true
            closeCascadeLevels(deeperThan: 0)
            presentCardWindow(entries: entries, folderTitle: current.title, folderURL: current.url, style: .list, on: screen, animated: animated)
        }
    }

    // MARK: - 1. Fan Mode Presentation

    private func presentFanWindow(
        entries: [FolderStackEntry],
        folderURL: URL,
        on screen: NSScreen,
        animated: Bool
    ) {
        let visibleSlice = Array(entries.prefix(FolderStackEngine.maxFanVisibleItems))
        let remainingCount = max(0, entries.count - visibleSlice.count)
        let totalRows = visibleSlice.count + 1 // +1 top cap ("Open in Finder" / "N More in Finder…")

        let baseY = currentAnchorScreenRect.maxY + 14
        let iconSize: CGFloat = 50
        let centers = FolderStackEngine.computeFanIconCenters(
            rowCount: totalRows,
            anchorMidX: currentAnchorScreenRect.midX,
            baseY: baseY,
            screenMinX: screen.frame.minX,
            screenMaxX: screen.frame.maxX,
            iconSize: iconSize
        )

        // Compute bounding rect of all fan rows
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
        unionRect.origin.x = max(screen.frame.minX + 4, unionRect.origin.x)

        let root = FanPassthroughRootView(frame: NSRect(origin: .zero, size: unionRect.size))
        root.wantsLayer = true

        let backingScale = screen.backingScaleFactor

        for (idx, center) in centers.enumerated() {
            let isCapRow = (idx == visibleSlice.count)
            let localCenter = NSPoint(x: center.x - unionRect.minX, y: center.y - unionRect.minY)

            if !isCapRow {
                let entry = visibleSlice[idx]
                let rowView = buildFanItemRow(
                    entry: entry,
                    localIconCenter: localCenter,
                    iconSize: iconSize,
                    backingScale: backingScale
                )
                root.addSubview(rowView)
            } else {
                let capTitle = remainingCount > 0 ? L10n.stackMoreInFinder(remainingCount) : L10n.openInFinder
                let capView = buildFanCapRow(
                    title: capTitle,
                    folderURL: folderURL,
                    hasOverflow: remainingCount > 0,
                    localIconCenter: localCenter,
                    iconSize: iconSize
                )
                root.addSubview(capView)
            }
        }

        showInPanel(rootView: root, frame: unionRect, hasShadow: false, animated: animated)
    }

    private func buildFanItemRow(
        entry: FolderStackEntry,
        localIconCenter: NSPoint,
        iconSize: CGFloat,
        backingScale: CGFloat
    ) -> NSView {
        let labelField = NSTextField(labelWithString: entry.displayName)
        labelField.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        labelField.textColor = .white
        labelField.lineBreakMode = .byTruncatingMiddle
        labelField.sizeToFit()

        let pillPadX: CGFloat = 11
        let pillWidth = min(220, max(44, ceil(labelField.frame.width) + pillPadX * 2))
        let pillHeight: CGFloat = 24
        let gap: CGFloat = 10
        let totalW = pillWidth + gap + iconSize + 8
        let totalH = iconSize + 8

        let rowOrigin = NSPoint(
            x: round(localIconCenter.x - iconSize / 2 - gap - pillWidth),
            y: round(localIconCenter.y - totalH / 2)
        )
        let control = DraggableStackItemControl(
            entry: entry,
            frame: NSRect(origin: rowOrigin, size: NSSize(width: totalW, height: totalH))
        )

        let pill = NSVisualEffectView(frame: NSRect(
            x: 0,
            y: round((totalH - pillHeight) / 2),
            width: pillWidth,
            height: pillHeight
        ))
        pill.appearance = NSAppearance(named: .darkAqua)
        pill.material = .hudWindow
        pill.blendingMode = .behindWindow
        pill.state = .active
        pill.wantsLayer = true
        pill.layer?.cornerRadius = pillHeight / 2
        pill.layer?.cornerCurve = .continuous
        pill.layer?.masksToBounds = true
        pill.layer?.borderWidth = 0.75
        pill.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor

        labelField.frame = NSRect(
            x: pillPadX,
            y: round((pillHeight - labelField.frame.height) / 2),
            width: pillWidth - pillPadX * 2,
            height: labelField.frame.height
        )
        pill.addSubview(labelField)
        control.addSubview(pill)

        let iconOrigin = NSPoint(x: pillWidth + gap, y: round((totalH - iconSize) / 2))
        let imgView = NSImageView(frame: NSRect(origin: iconOrigin, size: NSSize(width: iconSize, height: iconSize)))
        imgView.imageScaling = .scaleProportionallyUpOrDown
        imgView.wantsLayer = true
        imgView.layer?.shadowColor = NSColor.black.cgColor
        imgView.layer?.shadowOpacity = 0.35
        imgView.layer?.shadowRadius = 4
        imgView.layer?.shadowOffset = CGSize(width: 0, height: -1.5)
        imgView.image = StackThumbnailProvider.shared.immediateIcon(for: entry)
        control.addSubview(imgView)

        StackThumbnailProvider.shared.requestThumbnailIfHelpful(for: entry, pixelSize: 64, scale: backingScale) { [weak imgView] thumb in
            imgView?.image = thumb
        }

        control.onHoverChange = { [weak imgView, weak pill] hovered in
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.10
                let s: CGFloat = hovered ? 1.12 : 1.0
                let newSz = iconSize * s
                let d = (newSz - iconSize) / 2
                imgView?.animator().frame = NSRect(
                    x: iconOrigin.x - d,
                    y: iconOrigin.y - d,
                    width: newSz,
                    height: newSz
                )
                pill?.layer?.borderColor = NSColor.white.withAlphaComponent(hovered ? 0.48 : 0.22).cgColor
            }
        }

        control.onActivate = { [weak self] flags in
            self?.handleEntryClick(entry, modifiers: flags)
        }

        return control
    }

    private func buildFanCapRow(
        title: String,
        folderURL: URL,
        hasOverflow: Bool,
        localIconCenter: NSPoint,
        iconSize: CGFloat
    ) -> NSView {
        let labelField = NSTextField(labelWithString: title)
        labelField.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        labelField.textColor = .white
        labelField.sizeToFit()

        let pillPadX: CGFloat = 12
        let pillWidth = min(230, ceil(labelField.frame.width) + pillPadX * 2)
        let pillHeight: CGFloat = 25
        let discSize: CGFloat = 42
        let gap: CGFloat = 10
        let totalW = pillWidth + gap + iconSize + 8
        let totalH = iconSize + 8

        let rowOrigin = NSPoint(
            x: round(localIconCenter.x - iconSize / 2 - gap - pillWidth),
            y: round(localIconCenter.y - totalH / 2)
        )
        let control = DraggableStackItemControl(
            entry: nil,
            frame: NSRect(origin: rowOrigin, size: NSSize(width: totalW, height: totalH))
        )

        let pill = NSVisualEffectView(frame: NSRect(
            x: 0,
            y: round((totalH - pillHeight) / 2),
            width: pillWidth,
            height: pillHeight
        ))
        pill.appearance = NSAppearance(named: .darkAqua)
        pill.material = .hudWindow
        pill.blendingMode = .behindWindow
        pill.state = .active
        pill.wantsLayer = true
        pill.layer?.cornerRadius = pillHeight / 2
        pill.layer?.cornerCurve = .continuous
        pill.layer?.masksToBounds = true
        pill.layer?.borderWidth = 0.75
        pill.layer?.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor

        labelField.frame = NSRect(
            x: pillPadX,
            y: round((pillHeight - labelField.frame.height) / 2),
            width: pillWidth - pillPadX * 2,
            height: labelField.frame.height
        )
        pill.addSubview(labelField)
        control.addSubview(pill)

        let discOrigin = NSPoint(
            x: pillWidth + gap + round((iconSize - discSize) / 2),
            y: round((totalH - discSize) / 2)
        )
        let disc = NSVisualEffectView(frame: NSRect(origin: discOrigin, size: NSSize(width: discSize, height: discSize)))
        disc.appearance = NSAppearance(named: .darkAqua)
        disc.material = .hudWindow
        disc.blendingMode = .behindWindow
        disc.state = .active
        disc.wantsLayer = true
        disc.layer?.cornerRadius = discSize / 2
        disc.layer?.masksToBounds = true
        disc.layer?.borderWidth = 0.85
        disc.layer?.borderColor = NSColor.white.withAlphaComponent(0.28).cgColor

        let symName = hasOverflow ? "square.grid.2x2" : "arrow.up.forward"
        if let sym = NSImage(systemSymbolName: symName, accessibilityDescription: title) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
            let symView = NSImageView(frame: NSRect(x: 9, y: 9, width: 24, height: 24))
            symView.image = sym.withSymbolConfiguration(cfg)
            symView.contentTintColor = .white
            disc.addSubview(symView)
        }
        control.addSubview(disc)

        control.onHoverChange = { [weak disc, weak pill] hovered in
            disc?.layer?.borderColor = NSColor.white.withAlphaComponent(hovered ? 0.55 : 0.28).cgColor
            pill?.layer?.borderColor = NSColor.white.withAlphaComponent(hovered ? 0.55 : 0.24).cgColor
        }

        control.onActivate = { [weak self] flags in
            guard let self = self else { return }
            if hasOverflow && !flags.contains(.option) && !flags.contains(.command) {
                // Smoothly expand right into the scrollable Grid view when clicking "N More…" (⌥-click opens Finder directly)
                self.sessionStyleOverride = .grid
                self.renderCurrentFolder(animated: false)
            } else {
                self.dismiss(animated: true)
                self.openInFinder(folderURL)
            }
        }

        return control
    }

    // MARK: - 2. Grid & List HUD Card Presentation

    private func effectiveScreenBounds(for screen: NSScreen) -> NSRect {
        let vis = screen.visibleFrame
        return (vis.width > 120 && vis.height > 120) ? vis : screen.frame
    }

    private func presentCardWindow(
        entries: [FolderStackEntry],
        folderTitle: String,
        folderURL: URL,
        style: DockStackStyle,
        on screen: NSScreen,
        animated: Bool
    ) {
        removeRootScrollObserver()
        let bounds = effectiveScreenBounds(for: screen)
        let dockEdge = activeBarPanel?.currentEdge ?? DockSettings.shared.effectiveDockEdge()
        let isListStyle = (style == .list)
        let headerH: CGFloat = isListStyle ? FolderStackEngine.listRootHeaderHeight : 40
        let renderedEntries = Array(entries.prefix(FolderStackEngine.maxPopoverRenderedItems))
        let overflowCount = max(0, entries.count - renderedEntries.count)
        let footerH: CGFloat = overflowCount > 0 ? (isListStyle ? FolderStackEngine.listFooterHeight : 34) : 0

        let cardWidth: CGFloat
        let contentHeight: CGFloat
        let visibleBodyH: CGFloat
        let cardHeight: CGFloat

        let documentView = FlippedDocumentView()
        let backingScale = screen.backingScaleFactor
        var orderedRows: [DraggableStackItemControl] = []

        if isListStyle {
            let metrics = FolderStackEngine.computeDynamicListCardSize(
                entries: entries,
                titleText: "\(folderTitle) (\(entries.count))",
                isRoot: true,
                isUnreadable: false,
                headerHeight: headerH,
                footerHeight: footerH,
                screenBounds: bounds,
                dockEdge: dockEdge,
                anchorScreenRect: currentAnchorScreenRect
            )
            cardWidth = metrics.cardWidth
            contentHeight = metrics.contentHeight
            visibleBodyH = metrics.visibleBodyHeight
            cardHeight = metrics.cardHeight
            documentView.frame = NSRect(x: 0, y: 0, width: cardWidth, height: contentHeight)
            rootRowViewsByEntryURL.removeAll()

            if entries.isEmpty {
                let emptyLabel = NSTextField(labelWithString: L10n.stackEmptyFolder)
                emptyLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
                emptyLabel.textColor = NSColor.white.withAlphaComponent(0.65)
                emptyLabel.alignment = .center
                emptyLabel.frame = NSRect(x: 14, y: 19, width: cardWidth - 28, height: 20)
                documentView.addSubview(emptyLabel)
            } else {
                let rowH = FolderStackEngine.listRowHeight
                let padY = FolderStackEngine.listPadY
                let rowRightInset: CGFloat = metrics.needsScroll ? 14.0 : 6.0
                for (idx, entry) in renderedEntries.enumerated() {
                    let rowFrame = NSRect(
                        x: 6,
                        y: padY + CGFloat(idx) * rowH,
                        width: cardWidth - 6 - rowRightInset,
                        height: rowH
                    )
                    let row = buildListRow(entry: entry, frame: rowFrame, depth: 0, requestThumb: idx < 45, backingScale: backingScale)
                    rootRowViewsByEntryURL[entry.url] = row
                    orderedRows.append(row)
                    documentView.addSubview(row)
                }
            }
        } else {
            let maxBodyHeight = min(460, max(200, floor(bounds.height * 0.62)))
            if entries.isEmpty {
                cardWidth = 300
                contentHeight = 96
                documentView.frame = NSRect(x: 0, y: 0, width: cardWidth, height: contentHeight)
                let emptyLabel = NSTextField(labelWithString: L10n.stackEmptyFolder)
                emptyLabel.font = NSFont.systemFont(ofSize: 13, weight: .regular)
                emptyLabel.textColor = NSColor.white.withAlphaComponent(0.65)
                emptyLabel.alignment = .center
                emptyLabel.frame = NSRect(x: 16, y: 36, width: cardWidth - 32, height: 22)
                documentView.addSubview(emptyLabel)
            } else {
                let cols = renderedEntries.count <= 3 ? max(2, renderedEntries.count) : (renderedEntries.count <= 6 ? 3 : 4)
                let cellW: CGFloat = 104
                let cellH: CGFloat = 94
                let padX: CGFloat = 12
                let padY: CGFloat = 10
                cardWidth = padX * 2 + CGFloat(cols) * cellW
                let rows = Int(ceil(Double(renderedEntries.count) / Double(cols)))
                contentHeight = padY * 2 + CGFloat(rows) * cellH
                documentView.frame = NSRect(x: 0, y: 0, width: cardWidth, height: contentHeight)

                for (idx, entry) in renderedEntries.enumerated() {
                    let col = idx % cols
                    let row = idx / cols
                    let cellFrame = NSRect(
                        x: padX + CGFloat(col) * cellW,
                        y: padY + CGFloat(row) * cellH,
                        width: cellW,
                        height: cellH
                    )
                    let cell = buildGridCell(entry: entry, frame: cellFrame, requestThumb: idx < 40, backingScale: backingScale)
                    orderedRows.append(cell)
                    documentView.addSubview(cell)
                }
            }
            visibleBodyH = min(contentHeight, maxBodyHeight)
            cardHeight = headerH + visibleBodyH + footerH
        }

        let totalW = cardWidth
        let totalH = cardHeight

        var winOriginX: CGFloat
        var winOriginY: CGFloat
        switch dockEdge {
        case .bottom:
            winOriginX = round(currentAnchorScreenRect.midX - totalW / 2)
            winOriginY = round(currentAnchorScreenRect.maxY + 8)
        case .left:
            winOriginX = round(currentAnchorScreenRect.maxX + 8)
            winOriginY = round(currentAnchorScreenRect.midY - totalH / 2)
        case .right:
            winOriginX = round(currentAnchorScreenRect.minX - totalW - 8)
            winOriginY = round(currentAnchorScreenRect.midY - totalH / 2)
        }
        let minX = bounds.minX + 6
        let maxX = max(minX, bounds.maxX - totalW - 6)
        let minY = bounds.minY + 6
        let maxY = max(minY, bounds.maxY - totalH - 6)
        winOriginX = max(minX, min(winOriginX, maxX))
        winOriginY = max(minY, min(winOriginY, maxY))
        let winFrame = NSRect(x: winOriginX, y: winOriginY, width: totalW, height: totalH)

        if isListStyle {
            rootCardFrameInScreen = winFrame
            rootCascadeDirection = FolderStackEngine.initialCascadeDirection(for: dockEdge)
            rootExpandedEntryURL = nil
        }

        let card = FolderStackDropCardView(
            frame: NSRect(origin: .zero, size: winFrame.size),
            depth: 0,
            folderURL: folderURL,
            acceptsDrops: Self.isInternalFolderDropSupported
        )
        card.appearance = NSAppearance(named: .darkAqua)
        card.material = .hudWindow
        card.blendingMode = .behindWindow
        card.state = .active
        let cornerR: CGFloat = isListStyle ? 14 : 18
        card.maskImage = Self.roundedMaskImage(cornerRadius: cornerR)
        card.wantsLayer = true
        card.layer?.cornerRadius = cornerR
        card.layer?.cornerCurve = .continuous
        card.layer?.masksToBounds = true
        card.layer?.borderWidth = 0.85
        card.layer?.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor

        // Header Bar (top of card)
        let headerY = cardHeight - headerH
        let headerView = buildCardHeader(
            title: folderTitle,
            totalCount: entries.count,
            folderURL: folderURL,
            activeStyle: style,
            width: cardWidth,
            height: headerH
        )
        headerView.frame.origin = NSPoint(x: 0, y: headerY)
        card.addSubview(headerView)

        let divider = NSView(frame: NSRect(x: 10, y: headerY, width: cardWidth - 20, height: 0.75))
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
        card.addSubview(divider)

        // Scrollable Body
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: footerH, width: cardWidth, height: visibleBodyH))
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = contentHeight > visibleBodyH + 0.5
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.documentView = documentView
        card.addSubview(scrollView)
        card.scrollView = scrollView
        card.rowViews = orderedRows
        wireDropHandlers(on: card, atDepth: 0)
        documentView.scroll(.zero)

        if isListStyle && contentHeight > visibleBodyH + 0.5 {
            let clipView = scrollView.contentView
            clipView.postsBoundsChangedNotifications = true
            rootLastScrollOriginY = clipView.bounds.origin.y
            rootScrollObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: clipView,
                queue: .main
            ) { [weak self, weak clipView] _ in
                guard let self = self, let clipView = clipView, self.isInListCascadeMode, !self.isDraggingFile else { return }
                let newY = clipView.bounds.origin.y
                if abs(newY - self.rootLastScrollOriginY) > 0.5 {
                    self.rootLastScrollOriginY = newY
                    self.clearSafeTriangleState()
                    self.closeCascadeLevels(deeperThan: 0)
                }
            }
        }

        // Optional Overflow Footer ("N More in Finder…")
        if overflowCount > 0 {
            let footDiv = NSView(frame: NSRect(x: 10, y: footerH - 0.75, width: cardWidth - 20, height: 0.75))
            footDiv.wantsLayer = true
            footDiv.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
            card.addSubview(footDiv)

            let moreBtn = FolderActionButton(title: L10n.stackMoreInFinder(overflowCount), target: self, action: #selector(openSpecificFolderFromButton(_:)))
            moreBtn.folderURL = folderURL
            moreBtn.isBordered = false
            moreBtn.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
            moreBtn.contentTintColor = NSColor.white.withAlphaComponent(0.88)
            moreBtn.frame = NSRect(x: 10, y: 3, width: cardWidth - 20, height: footerH - 6)
            card.addSubview(moreBtn)
        }

        showInPanel(rootView: card, frame: winFrame, hasShadow: true, animated: animated)
    }

    // MARK: - 2b. Native Cascading Hover Child List Panels (Issue #12 Follow-up · v1.10.0)

    private func cardFrame(atDepth depth: Int) -> NSRect? {
        if depth == 0 { return rootCardFrameInScreen }
        return cascadeLevels.first(where: { $0.depth == depth })?.cardFrameInScreen
    }

    private func ancestorCardFrames(upToDepth maxDepth: Int) -> [NSRect] {
        var frames: [NSRect] = []
        if maxDepth >= 0 && !rootCardFrameInScreen.isEmpty {
            frames.append(rootCardFrameInScreen)
        }
        for level in cascadeLevels where level.depth <= maxDepth {
            frames.append(level.cardFrameInScreen)
        }
        return frames
    }

    private func panelAtDepth(_ depth: Int) -> FolderStackPanel? {
        if depth == 0 { return panel }
        return cascadeLevels.first(where: { $0.depth == depth })?.panel
    }

    private func cascadeDirection(atDepth depth: Int) -> CascadeHorizontalDirection {
        if depth == 0 { return rootCascadeDirection }
        return cascadeLevels.first(where: { $0.depth == depth })?.direction ?? rootCascadeDirection
    }

    private func expandedEntryURL(atDepth depth: Int) -> URL? {
        if depth == 0 { return rootExpandedEntryURL }
        return cascadeLevels.first(where: { $0.depth == depth })?.expandedEntryURL
    }

    private func setExpandedEntryURL(_ url: URL?, atDepth depth: Int) {
        if depth == 0 {
            rootExpandedEntryURL = url
        } else if let level = cascadeLevels.first(where: { $0.depth == depth }) {
            level.expandedEntryURL = url
        }
        refreshRowHighlights(atDepth: depth)
    }

    private func visibleScreenRect(for row: DraggableStackItemControl) -> NSRect? {
        guard let win = row.window, win.isVisible else { return nil }
        if let clipView = row.enclosingScrollView?.contentView {
            let rowInClip = row.convert(row.bounds, to: clipView)
            let visiblePart = rowInClip.intersection(clipView.bounds)
            guard !visiblePart.isNull && visiblePart.height >= 4.0 && visiblePart.width >= 4.0 else {
                return nil
            }
            let rectInWin = clipView.convert(visiblePart, to: nil)
            return win.convertToScreen(rectInWin)
        }
        let rectInWin = row.convert(row.bounds, to: nil)
        return win.convertToScreen(rectInWin)
    }

    private func isPointerInsideRow(
        _ row: DraggableStackItemControl,
        expectedPanel: FolderStackPanel,
        atDepth depth: Int
    ) -> Bool {
        guard let win = row.window, win === expectedPanel, win.isVisible else { return false }
        let liveMouse = NSEvent.mouseLocation
        if cascadeLevels.contains(where: { $0.depth > depth && $0.cardFrameInScreen.contains(liveMouse) }) {
            return false
        }
        guard let visRect = visibleScreenRect(for: row) else { return false }
        return visRect.contains(liveMouse)
    }

    private func refreshRowHighlights(atDepth depth: Int, hoveredURL: URL? = nil) {
        let map: [URL: DraggableStackItemControl]
        let expanded: URL?
        if depth == 0 {
            map = rootRowViewsByEntryURL
            expanded = rootExpandedEntryURL
        } else if let level = cascadeLevels.first(where: { $0.depth == depth }) {
            map = level.rowViewsByEntryURL
            expanded = level.expandedEntryURL
        } else {
            return
        }

        let dropTargetURL = (activeDragDropHighlightRow?.depth == depth) ? activeDragDropHighlightRow?.url : nil
        for (url, row) in map {
            if url == dropTargetURL {
                row.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.75).cgColor
                row.layer?.borderWidth = 1.25
                row.layer?.borderColor = NSColor.white.withAlphaComponent(0.75).cgColor
            } else if url == expanded {
                row.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.55).cgColor
                row.layer?.borderWidth = 0
                row.layer?.borderColor = nil
            } else if url == hoveredURL {
                row.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.16).cgColor
                row.layer?.borderWidth = 0
                row.layer?.borderColor = nil
            } else {
                row.layer?.backgroundColor = NSColor.clear.cgColor
                row.layer?.borderWidth = 0
                row.layer?.borderColor = nil
            }
        }
    }

    private func handleCascadeRowHover(
        entry: FolderStackEntry,
        row: DraggableStackItemControl,
        depth: Int,
        hovered: Bool
    ) {
        guard isInListCascadeMode, !isDraggingFile else {
            row.layer?.backgroundColor = hovered
                ? NSColor.white.withAlphaComponent(0.15).cgColor
                : NSColor.clear.cgColor
            return
        }

        let currentExpanded = expandedEntryURL(atDepth: depth)
        if !hovered {
            if let pending = pendingHoverTarget, pending.depth == depth && pending.url == entry.url {
                cancelPendingCascadeHover()
            }
            if entry.url == currentExpanded {
                // Record pointer location as user exits the expanded parent row to build the diagonal safe triangle
                let pt = NSEvent.mouseLocation
                safeAnchorPoint = pt
                safeAnchorDepth = depth
                safeAnchorTimestamp = CFAbsoluteTimeGetCurrent()
                lastCascadeHoverMousePoint = pt
                row.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.55).cgColor
            } else {
                row.layer?.backgroundColor = NSColor.clear.cgColor
            }
            return
        }

        guard let expectedPanel = panelAtDepth(depth), row.window === expectedPanel else { return }
        let capturedSession = sessionGeneration

        // Hovered a row at `depth`
        refreshRowHighlights(atDepth: depth, hoveredURL: entry.url)

        // If hovering the already-expanded row at `depth`:
        // keep its direct child (`depth + 1`) open, and collapse any deeper descendants (`> depth + 1`)
        // once the pointer dwells on this exact parent row!
        if entry.isSubfolder && entry.url == currentExpanded {
            cancelPendingCascadeHover()
            if cascadeLevels.contains(where: { $0.depth > depth + 1 }) {
                pendingHoverTarget = (depth: depth, url: entry.url)
                let work = DispatchWorkItem { [weak self, weak row, weak expectedPanel] in
                    guard let self = self,
                          let row = row,
                          let expectedPanel = expectedPanel,
                          self.isInListCascadeMode,
                          !self.isDraggingFile,
                          self.sessionGeneration == capturedSession,
                          self.panelAtDepth(depth) === expectedPanel,
                          self.expandedEntryURL(atDepth: depth) == entry.url,
                          self.isPointerInsideRow(row, expectedPanel: expectedPanel, atDepth: depth) else {
                        return
                    }
                    self.pendingHoverTarget = nil
                    self.cascadeHoverWorkItem = nil
                    self.closeCascadeLevels(deeperThan: depth + 1)
                }
                cascadeHoverWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
            }
            return
        }

        // Check diagonal safe-triangle grace corridor if there is an open direct child at `depth + 1`
        let mouseNow = NSEvent.mouseLocation
        let prevPt = (safeAnchorDepth == depth) ? lastCascadeHoverMousePoint : nil
        var dwellDelay: TimeInterval = 0.14
        if let directChild = cascadeLevels.first(where: { $0.depth == depth + 1 }),
           safeAnchorDepth == depth,
           let anchorPt = safeAnchorPoint,
           (CFAbsoluteTimeGetCurrent() - safeAnchorTimestamp) < 0.35,
           FolderStackEngine.isPointInCascadeSafeTriangle(
               point: mouseNow,
               anchorMousePoint: anchorPt,
               childCardFrame: directChild.cardFrameInScreen,
               childDirection: directChild.direction,
               previousPoint: prevPt
           ) {
            // Pointer is crossing diagonally toward the open child card; grant extra grace before switching
            dwellDelay = 0.28
        }
        if safeAnchorDepth == depth {
            lastCascadeHoverMousePoint = mouseNow
        }

        cancelPendingCascadeHover()
        pendingHoverTarget = (depth: depth, url: entry.url)
        let work = DispatchWorkItem { [weak self, weak row, weak expectedPanel] in
            guard let self = self,
                  let row = row,
                  let expectedPanel = expectedPanel,
                  self.isInListCascadeMode,
                  !self.isDraggingFile,
                  self.sessionGeneration == capturedSession,
                  self.panelAtDepth(depth) === expectedPanel,
                  self.isPointerInsideRow(row, expectedPanel: expectedPanel, atDepth: depth) else {
                return
            }
            self.pendingHoverTarget = nil
            self.cascadeHoverWorkItem = nil

            if entry.isSubfolder && FolderStackEngine.canDrillIntoSubfolder(currentDepth: depth + 1) {
                self.expandCascadeChild(for: entry, fromRow: row, parentDepth: depth, trigger: .hover)
            } else {
                // Non-subfolder row (or max depth reached): close all open descendant panels deeper than `depth`
                self.closeCascadeLevels(deeperThan: depth)
            }
        }
        cascadeHoverWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + dwellDelay, execute: work)
    }

    private func expandCascadeChild(
        for entry: FolderStackEntry,
        fromRow row: DraggableStackItemControl?,
        parentDepth: Int,
        trigger: CascadeExpandTrigger
    ) {
        let dragAllowed = (trigger == .springLoad && isDraggingFile && !isExternalFadeActive)
        guard isInListCascadeMode,
              (!isDraggingFile || dragAllowed),
              FolderStackEngine.canDrillIntoSubfolder(currentDepth: parentDepth + 1),
              let expectedParentPanel = panelAtDepth(parentDepth),
              let parentCard = cardFrame(atDepth: parentDepth),
              let screen = currentScreen ?? panel?.screen ?? NSScreen.main else {
            return
        }

        let targetURL = entry.navigationTargetURL
        let childDepth = parentDepth + 1
        let sortOrder = currentDockConfig?.sortOrder ?? .name

        // Already showing this exact entry at childDepth -> just prune deeper levels
        if let existing = cascadeLevels.first(where: { $0.depth == childDepth }),
           existing.sourceEntryURL == entry.url {
            closeCascadeLevels(deeperThan: childDepth)
            return
        }

        // Deduplicate identical in-flight read (upgrading hover -> click if the user clicked while loading)
        if var pending = pendingCascadeLoad,
           pending.sessionGeneration == sessionGeneration,
           pending.parentDepth == parentDepth,
           pending.sourceEntryURL == entry.url {
            if trigger == .click && pending.trigger != .click {
                pending.trigger = .click
                pendingCascadeLoad = pending
            }
            return
        }

        let fallbackRowScreenRect: NSRect
        if let row = row, let liveRect = visibleScreenRect(for: row) {
            fallbackRowScreenRect = liveRect
        } else {
            fallbackRowScreenRect = NSRect(x: parentCard.minX, y: parentCard.maxY - 40, width: parentCard.width, height: FolderStackEngine.listRowHeight)
        }

        let preferredDir = cascadeDirection(atDepth: parentDepth)
        let capturedSession = sessionGeneration
        let cancelBox = cascadeCancellation
        let token = cancelBox.advance()
        pendingCascadeLoad = PendingCascadeLoad(
            token: token,
            sessionGeneration: capturedSession,
            parentDepth: parentDepth,
            sourceEntryURL: entry.url,
            trigger: trigger
        )

        ioQueue.async { [weak self, weak row, weak expectedParentPanel] in
            guard cancelBox.isCurrent(token) else { return }
            let result: Result<[FolderStackEntry], Error> = Result {
                try FolderStackEngine.readDirectoryEntries(at: targetURL, sortOrder: sortOrder)
            }
            DispatchQueue.main.async {
                guard let self = self,
                      self.isInListCascadeMode,
                      self.sessionGeneration == capturedSession,
                      cancelBox.isCurrent(token),
                      let activeLoad = self.pendingCascadeLoad,
                      activeLoad.token == token,
                      let expectedParentPanel = expectedParentPanel,
                      self.panelAtDepth(parentDepth) === expectedParentPanel else {
                    return
                }
                let effectiveTrigger = activeLoad.trigger
                let stillAllowed = (effectiveTrigger == .springLoad)
                    ? (self.isDraggingFile && !self.isExternalFadeActive)
                    : !self.isDraggingFile
                guard stillAllowed else { return }
                self.pendingCascadeLoad = nil

                // Recompute live visible row coordinates (scroll may have shifted or hidden the row during I/O)
                let liveAnchorRowRect: NSRect
                if let row = row {
                    guard let liveRect = self.visibleScreenRect(for: row) else { return }
                    if (effectiveTrigger == .hover || effectiveTrigger == .springLoad)
                        && !self.isPointerInsideRow(row, expectedPanel: expectedParentPanel, atDepth: parentDepth) {
                        return
                    }
                    liveAnchorRowRect = liveRect
                } else {
                    if effectiveTrigger != .click { return }
                    liveAnchorRowRect = fallbackRowScreenRect
                }

                switch result {
                case .failure:
                    if effectiveTrigger == .click {
                        self.dismiss(animated: true)
                        self.openInFinder(targetURL)
                    } else if effectiveTrigger == .hover {
                        self.closeCascadeLevels(deeperThan: parentDepth, invalidateLoads: false)
                        self.setExpandedEntryURL(entry.url, atDepth: parentDepth)
                        self.presentCascadeChildPanel(
                            entries: [],
                            folderTitle: entry.displayName,
                            folderURL: targetURL,
                            sourceEntryURL: entry.url,
                            childDepth: childDepth,
                            parentCardFrame: parentCard,
                            anchorRowFrame: liveAnchorRowRect,
                            preferredDirection: preferredDir,
                            on: screen,
                            isUnreadable: true
                        )
                    }
                case .success(let entries):
                    self.closeCascadeLevels(deeperThan: parentDepth, invalidateLoads: false)
                    self.setExpandedEntryURL(entry.url, atDepth: parentDepth)
                    self.presentCascadeChildPanel(
                        entries: entries,
                        folderTitle: entry.displayName,
                        folderURL: targetURL,
                        sourceEntryURL: entry.url,
                        childDepth: childDepth,
                        parentCardFrame: parentCard,
                        anchorRowFrame: liveAnchorRowRect,
                        preferredDirection: preferredDir,
                        on: screen,
                        isUnreadable: false
                    )
                }
            }
        }
    }

    private func presentCascadeChildPanel(
        entries: [FolderStackEntry],
        folderTitle: String,
        folderURL: URL,
        sourceEntryURL: URL,
        childDepth: Int,
        parentCardFrame: NSRect,
        anchorRowFrame: NSRect,
        preferredDirection: CascadeHorizontalDirection,
        on screen: NSScreen,
        isUnreadable: Bool = false
    ) {
        let bounds = effectiveScreenBounds(for: screen)
        let headerH: CGFloat = FolderStackEngine.listChildHeaderHeight
        let renderedEntries = isUnreadable ? [] : Array(entries.prefix(FolderStackEngine.maxPopoverRenderedItems))
        let overflowCount = isUnreadable ? 0 : max(0, entries.count - renderedEntries.count)
        let footerH: CGFloat = overflowCount > 0 ? FolderStackEngine.listFooterHeight : 0
        let headerTitleText = isUnreadable ? folderTitle : "\(folderTitle) (\(entries.count))"

        let metrics = FolderStackEngine.computeDynamicListCardSize(
            entries: isUnreadable ? [] : entries,
            titleText: headerTitleText,
            isRoot: false,
            isUnreadable: isUnreadable,
            headerHeight: headerH,
            footerHeight: footerH,
            screenBounds: bounds
        )

        let contentHeight = metrics.contentHeight
        let visibleBodyH = metrics.visibleBodyHeight
        let cardHeight = metrics.cardHeight

        // Compute placement BEFORE building views so any narrow-screen width compression
        // (preserving ancestor strips) is applied cleanly to the header, rows, and card frame!
        let ancestors = ancestorCardFrames(upToDepth: childDepth - 1)
        let placement = FolderStackEngine.cascadeChildPlacement(
            parentCardFrame: parentCardFrame,
            anchorRowFrame: anchorRowFrame,
            childCardSize: NSSize(width: metrics.cardWidth, height: cardHeight),
            childHeaderHeight: headerH,
            shadowPad: 0,
            preferredDirection: preferredDirection,
            screenFrame: bounds,
            ancestorCardFrames: ancestors,
            minDynamicWidth: min(FolderStackEngine.listMinChildWidth, metrics.cardWidth)
        )
        let cardWidth = placement.cardFrame.width

        let documentView = FlippedDocumentView()
        let backingScale = screen.backingScaleFactor
        var rowMap: [URL: DraggableStackItemControl] = [:]
        var orderedRows: [DraggableStackItemControl] = []

        if isUnreadable {
            documentView.frame = NSRect(x: 0, y: 0, width: cardWidth, height: contentHeight)
            if let lockSym = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil) {
                let lockView = NSImageView(frame: NSRect(x: round((cardWidth - 18) / 2), y: 12, width: 18, height: 18))
                lockView.image = lockSym.withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
                lockView.contentTintColor = NSColor.white.withAlphaComponent(0.68)
                documentView.addSubview(lockView)
            }
            let msgLabel = NSTextField(labelWithString: L10n.stackUnreadableFolder)
            msgLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
            msgLabel.textColor = NSColor.white.withAlphaComponent(0.75)
            msgLabel.alignment = .center
            msgLabel.lineBreakMode = .byTruncatingTail
            msgLabel.frame = NSRect(x: 12, y: 36, width: cardWidth - 24, height: 18)
            documentView.addSubview(msgLabel)

            let openFallbackBtn = FolderActionButton(title: L10n.openInFinder, target: self, action: #selector(openSpecificFolderFromButton(_:)))
            openFallbackBtn.folderURL = folderURL
            openFallbackBtn.bezelStyle = .rounded
            openFallbackBtn.controlSize = .small
            openFallbackBtn.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
            openFallbackBtn.frame = NSRect(x: round((cardWidth - 136) / 2), y: 62, width: 136, height: 24)
            documentView.addSubview(openFallbackBtn)
        } else if entries.isEmpty {
            documentView.frame = NSRect(x: 0, y: 0, width: cardWidth, height: contentHeight)
            let emptyLabel = NSTextField(labelWithString: L10n.stackEmptyFolder)
            emptyLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
            emptyLabel.textColor = NSColor.white.withAlphaComponent(0.65)
            emptyLabel.alignment = .center
            emptyLabel.frame = NSRect(x: 12, y: 19, width: cardWidth - 24, height: 20)
            documentView.addSubview(emptyLabel)
        } else {
            let rowH = FolderStackEngine.listRowHeight
            let padY = FolderStackEngine.listPadY
            let rowRightInset: CGFloat = metrics.needsScroll ? 14.0 : 6.0
            documentView.frame = NSRect(x: 0, y: 0, width: cardWidth, height: contentHeight)

            for (idx, entry) in renderedEntries.enumerated() {
                let rowFrame = NSRect(
                    x: 6,
                    y: padY + CGFloat(idx) * rowH,
                    width: cardWidth - 6 - rowRightInset,
                    height: rowH
                )
                let row = buildListRow(entry: entry, frame: rowFrame, depth: childDepth, requestThumb: idx < 45, backingScale: backingScale)
                rowMap[entry.url] = row
                orderedRows.append(row)
                documentView.addSubview(row)
            }
        }

        let card = FolderStackDropCardView(
            frame: NSRect(origin: .zero, size: placement.windowFrame.size),
            depth: childDepth,
            folderURL: folderURL,
            acceptsDrops: Self.isInternalFolderDropSupported
        )
        card.appearance = NSAppearance(named: .darkAqua)
        card.material = .hudWindow
        card.blendingMode = .behindWindow
        card.state = .active
        card.maskImage = Self.roundedMaskImage(cornerRadius: 13)
        card.wantsLayer = true
        card.layer?.cornerRadius = 13
        card.layer?.cornerCurve = .continuous
        card.layer?.masksToBounds = true
        card.layer?.borderWidth = 0.85
        card.layer?.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor

        // Sleek Child Header: Folder title + count + Open-in-Finder button
        let headerY = cardHeight - headerH
        let header = NSView(frame: NSRect(x: 0, y: headerY, width: cardWidth, height: headerH))

        let openBtn = FolderActionButton(frame: NSRect(x: cardWidth - 30, y: round((headerH - 24) / 2), width: 24, height: 24))
        openBtn.folderURL = folderURL
        openBtn.isBordered = false
        openBtn.toolTip = L10n.openInFinder
        if let sym = NSImage(systemSymbolName: "arrow.up.forward.square", accessibilityDescription: L10n.openInFinder) {
            openBtn.image = sym.withSymbolConfiguration(.init(pointSize: 12.5, weight: .medium))
            openBtn.contentTintColor = NSColor.white.withAlphaComponent(0.85)
        }
        openBtn.target = self
        openBtn.action = #selector(openSpecificFolderFromButton(_:))
        header.addSubview(openBtn)

        let titleField = NSTextField(labelWithString: headerTitleText)
        titleField.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        titleField.textColor = .white
        titleField.lineBreakMode = .byTruncatingMiddle
        titleField.frame = NSRect(x: 11, y: round((headerH - 16) / 2), width: max(60, cardWidth - 44), height: 16)
        header.addSubview(titleField)
        card.addSubview(header)

        let divider = NSView(frame: NSRect(x: 10, y: headerY, width: cardWidth - 20, height: 0.75))
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
        card.addSubview(divider)

        let scrollView = NSScrollView(frame: NSRect(x: 0, y: footerH, width: cardWidth, height: visibleBodyH))
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = metrics.needsScroll
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.documentView = documentView
        card.addSubview(scrollView)
        card.scrollView = scrollView
        card.rowViews = orderedRows
        wireDropHandlers(on: card, atDepth: childDepth)
        documentView.scroll(.zero)

        if overflowCount > 0 {
            let footDiv = NSView(frame: NSRect(x: 10, y: footerH - 0.75, width: cardWidth - 20, height: 0.75))
            footDiv.wantsLayer = true
            footDiv.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
            card.addSubview(footDiv)

            let moreBtn = FolderActionButton(title: L10n.stackMoreInFinder(overflowCount), target: self, action: #selector(openSpecificFolderFromButton(_:)))
            moreBtn.folderURL = folderURL
            moreBtn.isBordered = false
            moreBtn.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
            moreBtn.contentTintColor = NSColor.white.withAlphaComponent(0.88)
            moreBtn.frame = NSRect(x: 10, y: 3, width: cardWidth - 20, height: footerH - 6)
            card.addSubview(moreBtn)
        }

        let childPanel = FolderStackPanel(contentRect: placement.windowFrame)
        childPanel.hasShadow = true
        childPanel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 3 + childDepth)
        childPanel.contentView = card
        childPanel.onEscapePressed = { [weak self] in
            self?.dismiss(animated: true)
        }

        let levelObj = CascadeLevel(
            depth: childDepth,
            panel: childPanel,
            folderURL: folderURL,
            sourceEntryURL: sourceEntryURL,
            cardFrameInScreen: placement.cardFrame,
            direction: placement.direction
        )
        levelObj.rowViewsByEntryURL = rowMap

        if metrics.needsScroll {
            let clipView = scrollView.contentView
            clipView.postsBoundsChangedNotifications = true
            levelObj.lastScrollOriginY = clipView.bounds.origin.y
            levelObj.scrollObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: clipView,
                queue: .main
            ) { [weak self, weak clipView, weak levelObj] _ in
                guard let self = self,
                      let clipView = clipView,
                      let levelObj = levelObj,
                      self.isInListCascadeMode,
                      !self.isDraggingFile else {
                    return
                }
                let newY = clipView.bounds.origin.y
                if abs(newY - levelObj.lastScrollOriginY) > 0.5 {
                    levelObj.lastScrollOriginY = newY
                    self.clearSafeTriangleState()
                    self.closeCascadeLevels(deeperThan: childDepth)
                }
            }
        }

        cascadeLevels.append(levelObj)

        childPanel.alphaValue = 0.0
        childPanel.orderFrontRegardless()
        childPanel.invalidateShadow()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.09
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            childPanel.animator().alphaValue = 1.0
        }
    }

    // MARK: - 2c. Spring-Loaded Internal Drag & Drop Within Folder Stacks (v1.11.0)

    private func wireDropHandlers(on card: FolderStackDropCardView, atDepth depth: Int) {
        card.onDragHoverUpdate = { [weak self, weak card] d, cardFolderURL, hoveredRow, sender in
            guard let self = self, let card = card else { return [] }
            return self.handleCardDragHoverUpdate(
                card: card,
                depth: d,
                cardFolderURL: cardFolderURL,
                hoveredSubfolderRow: hoveredRow,
                sender: sender
            )
        }
        card.onDragHoverExit = { [weak self] d in
            self?.handleCardDragHoverExit(depth: d)
        }
        card.onDragPerformDrop = { [weak self] d, cardFolderURL, targetRow, sender in
            guard let self = self else { return false }
            return self.handleCardDragPerformDrop(
                depth: d,
                cardFolderURL: cardFolderURL,
                targetSubfolderRow: targetRow,
                sender: sender
            )
        }
    }

    private func ensureDragSourcesCached(from sender: NSDraggingInfo) -> [URL] {
        let seq = sender.draggingSequenceNumber
        if cachedDragSequenceNumber == seq {
            return cachedPasteboardURLs
        }

        // First callback of our own internal drag (already pre-warmed in `prepareForOutgoingFileDrag`):
        // bind `seq` without discarding the in-flight pre-warm!
        if cachedDragSequenceNumber == nil && isDraggingFile && !draggedSourceURLs.isEmpty {
            cachedDragSequenceNumber = seq
            cachedPasteboardURLs = draggedSourceURLs
            return draggedSourceURLs
        }

        // New or consecutive external drag session: strictly invalidate all prior session metadata and callbacks
        dragSessionNonce &+= 1
        let capturedNonce = dragSessionNonce
        cachedDragSequenceNumber = seq
        cachedResolvedSources = nil
        cachedResolvedDestinations.removeAll()
        pendingDestResolutions.removeAll()

        let urls = DockTileView.extractDraggedFileURLs(from: sender.draggingPasteboard)
        cachedPasteboardURLs = urls
        if !urls.isEmpty {
            ioQueue.async { [weak self] in
                let resolved = urls.map { FolderStackEngine.ResolvedDragSource(url: $0) }
                DispatchQueue.main.async {
                    guard let self = self,
                          self.dragSessionNonce == capturedNonce,
                          self.cachedDragSequenceNumber == seq else {
                        return
                    }
                    self.cachedResolvedSources = resolved
                }
            }
        }
        return urls
    }

    private func ensureDestinationResolutionScheduled(for destFolderURL: URL) {
        guard cachedResolvedDestinations[destFolderURL] == nil,
              !pendingDestResolutions.contains(destFolderURL) else {
            return
        }
        pendingDestResolutions.insert(destFolderURL)
        let capturedNonce = dragSessionNonce
        ioQueue.async { [weak self] in
            let resolved = FolderStackEngine.ResolvedDropDestination(url: destFolderURL)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.pendingDestResolutions.remove(destFolderURL)
                guard self.dragSessionNonce == capturedNonce else { return }
                self.cachedResolvedDestinations[destFolderURL] = resolved
            }
        }
    }

    private func handleCardDragHoverUpdate(
        card: FolderStackDropCardView,
        depth: Int,
        cardFolderURL: URL,
        hoveredSubfolderRow: DraggableStackItemControl?,
        sender: NSDraggingInfo
    ) -> NSDragOperation {
        guard Self.isInternalFolderDropSupported, !isExternalFadeActive else { return [] }
        dragOutsideFadeWorkItem?.cancel()
        dragOutsideFadeWorkItem = nil

        // Zero-I/O cached source extraction (never re-reads pasteboard or syscalls at 60-120 Hz)
        let urls = ensureDragSourcesCached(from: sender)
        guard !urls.isEmpty else {
            clearInternalDragDropHighlights()
            cancelSpringLoadTimer()
            return []
        }

        let targetEntry = hoveredSubfolderRow?.entry
        let destFolderURL = (targetEntry?.isSubfolder == true) ? targetEntry!.navigationTargetURL : cardFolderURL
        ensureDestinationResolutionScheduled(for: destFolderURL)

        // Never provisionally assume same-volume or accept a drop before real symlink/volume metadata arrives;
        // return `[]` for the ~1 ms while `ioQueue` populates the cache so the next tick negotiates accurately.
        guard let resolvedSources = cachedResolvedSources,
              let resolvedDest = cachedResolvedDestinations[destFolderURL] else {
            clearInternalDragDropHighlights()
            return []
        }

        let actionable = FolderStackEngine.actionableDropURLs(from: resolvedSources, into: resolvedDest)
        let canSpringLoadHere = FolderStackEngine.canSpringLoad(sources: resolvedSources, into: resolvedDest)
        let negotiatedOp = FolderStackEngine.negotiateBatchDropOperation(
            actionableSources: actionable,
            destination: resolvedDest,
            sourceMask: sender.draggingSourceOperationMask,
            optionHeld: NSEvent.modifierFlags.contains(.option)
        )

        // Update crisp visual drop feedback ONLY when an actual batch drop operation is negotiated
        if !negotiatedOp.isEmpty {
            if let rowEntry = targetEntry, rowEntry.isSubfolder {
                if activeDragDropHighlightCard !== nil {
                    activeDragDropHighlightCard?.setCardDropHighlight(false)
                    activeDragDropHighlightCard = nil
                }
                if activeDragDropHighlightRow?.depth != depth || activeDragDropHighlightRow?.url != rowEntry.url {
                    let prevDepth = activeDragDropHighlightRow?.depth
                    activeDragDropHighlightRow = (depth: depth, url: rowEntry.url)
                    if let prevDepth = prevDepth, prevDepth != depth {
                        refreshRowHighlights(atDepth: prevDepth)
                    }
                    refreshRowHighlights(atDepth: depth)
                }
            } else {
                if let prev = activeDragDropHighlightRow {
                    activeDragDropHighlightRow = nil
                    refreshRowHighlights(atDepth: prev.depth)
                }
                if activeDragDropHighlightCard !== card {
                    activeDragDropHighlightCard?.setCardDropHighlight(false)
                    activeDragDropHighlightCard = card
                }
                card.setCardDropHighlight(true)
            }
        } else {
            clearInternalDragDropHighlights()
        }

        // Spring-loading in cascading List mode (decoupled from direct drop acceptance so dragging back
        // over the file's own parent folder `A` STILL spring-loads `A` open to navigate into `A/C`).
        if isInListCascadeMode {
            let capturedSession = sessionGeneration
            if let row = hoveredSubfolderRow, let rowEntry = targetEntry, rowEntry.isSubfolder, canSpringLoadHere {
                let alreadyTargeted = (springLoadTarget?.depth == depth && springLoadTarget?.url == rowEntry.url)
                if !alreadyTargeted {
                    cancelSpringLoadTimer()
                    springLoadTarget = (depth: depth, url: rowEntry.url)
                    let expectedPanel = panelAtDepth(depth)
                    let work = DispatchWorkItem { [weak self, weak row, weak expectedPanel] in
                        guard let self = self,
                              let row = row,
                              let expectedPanel = expectedPanel,
                              self.isInListCascadeMode,
                              self.isDraggingFile,
                              !self.isExternalFadeActive,
                              self.sessionGeneration == capturedSession,
                              self.panelAtDepth(depth) === expectedPanel,
                              self.isPointerInsideRow(row, expectedPanel: expectedPanel, atDepth: depth) else {
                            return
                        }
                        self.springLoadWorkItem = nil
                        self.springLoadTarget = nil
                        if FolderStackEngine.canDrillIntoSubfolder(currentDepth: depth + 1) {
                            self.expandCascadeChild(for: rowEntry, fromRow: row, parentDepth: depth, trigger: .springLoad)
                        }
                    }
                    springLoadWorkItem = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.38, execute: work)
                }
            } else if cascadeLevels.contains(where: { $0.depth > depth }) {
                // Dragging over a non-subfolder area of an ancestor card: prune deeper levels after 420 ms
                let alreadyPruning = (springLoadTarget?.depth == depth && springLoadTarget?.url == nil)
                if !alreadyPruning {
                    cancelSpringLoadTimer()
                    springLoadTarget = (depth: depth, url: nil)
                    let expectedPanel = panelAtDepth(depth)
                    let work = DispatchWorkItem { [weak self, weak expectedPanel] in
                        guard let self = self,
                              let expectedPanel = expectedPanel,
                              self.isInListCascadeMode,
                              self.isDraggingFile,
                              !self.isExternalFadeActive,
                              self.sessionGeneration == capturedSession,
                              self.panelAtDepth(depth) === expectedPanel,
                              expectedPanel.frame.contains(NSEvent.mouseLocation) else {
                            return
                        }
                        self.springLoadWorkItem = nil
                        self.springLoadTarget = nil
                        self.closeCascadeLevels(deeperThan: depth)
                    }
                    springLoadWorkItem = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.42, execute: work)
                }
            } else {
                cancelSpringLoadTimer()
            }
        }

        return negotiatedOp
    }

    private func handleCardDragHoverExit(depth: Int) {
        if springLoadTarget?.depth == depth {
            cancelSpringLoadTimer()
        }
        if activeDragDropHighlightCard?.depth == depth {
            activeDragDropHighlightCard?.setCardDropHighlight(false)
            activeDragDropHighlightCard = nil
        }
        if activeDragDropHighlightRow?.depth == depth {
            activeDragDropHighlightRow = nil
            refreshRowHighlights(atDepth: depth)
        }
    }

    private func handleCardDragPerformDrop(
        depth: Int,
        cardFolderURL: URL,
        targetSubfolderRow: DraggableStackItemControl?,
        sender: NSDraggingInfo
    ) -> Bool {
        guard Self.isInternalFolderDropSupported else { return false }
        cancelSpringLoadTimer()
        clearInternalDragDropHighlights()

        let urls = ensureDragSourcesCached(from: sender)
        guard !urls.isEmpty else { return false }

        let destFolderURL: URL
        if let rowEntry = targetSubfolderRow?.entry, rowEntry.isSubfolder {
            destFolderURL = rowEntry.navigationTargetURL
        } else {
            destFolderURL = cardFolderURL
        }

        let sourceMask = sender.draggingSourceOperationMask
        let optionHeld = NSEvent.modifierFlags.contains(.option)

        // Require resolved metadata and lock ONE uniform batch operation matching what was negotiated
        guard let resolvedSources = cachedResolvedSources,
              let resolvedDest = cachedResolvedDestinations[destFolderURL] else {
            return false
        }
        let cachedActionable = FolderStackEngine.actionableDropURLs(from: resolvedSources, into: resolvedDest)
        let acceptedBatchOp = FolderStackEngine.negotiateBatchDropOperation(
            actionableSources: cachedActionable,
            destination: resolvedDest,
            sourceMask: sourceMask,
            optionHeld: optionHeld
        )
        guard !acceptedBatchOp.isEmpty else { return false }

        ioQueue.async {
            // Authoritative revalidation off the main thread, executing the SINGLE uniform batch operation
            // (so an announced `.copy` NEVER performs `moveItem` on any file in a mixed-volume batch!)
            let freshSources = urls.map { FolderStackEngine.ResolvedDragSource(url: $0) }
            let freshDest = FolderStackEngine.ResolvedDropDestination(url: destFolderURL)
            let actionable = FolderStackEngine.actionableDropURLs(from: freshSources, into: freshDest)
            let freshBatchOp = FolderStackEngine.negotiateBatchDropOperation(
                actionableSources: actionable,
                destination: freshDest,
                sourceMask: sourceMask,
                optionHeld: optionHeld
            )
            guard !freshBatchOp.isEmpty else { return }
            // Never silently turn an announced `.copy` into `.move` (or an announced `.move` into an unpermitted op)
            let shouldCopy = (acceptedBatchOp == .copy || freshBatchOp == .copy)
            if shouldCopy && !sourceMask.contains(.copy) { return }
            if !shouldCopy && !sourceMask.contains(.move) { return }

            var failures: [String] = []
            for src in actionable {
                let dest = destFolderURL.appendingPathComponent(src.url.lastPathComponent)
                do {
                    if shouldCopy {
                        try FileManager.default.copyItem(at: src.url, to: dest)
                    } else {
                        try FileManager.default.moveItem(at: src.url, to: dest)
                    }
                } catch {
                    failures.append("• \(src.url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            if !failures.isEmpty {
                let title = shouldCopy ? L10n.dragCopyErrorTitle : L10n.dragMoveErrorTitle
                DispatchQueue.main.async {
                    DockTileView.presentDragErrorAlert(title: title, details: failures)
                }
            }
        }

        if !isDraggingFile {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                self?.dismiss(animated: true)
            }
        }
        return true
    }

    private func buildCardHeader(
        title: String,
        totalCount: Int,
        folderURL: URL,
        activeStyle: DockStackStyle,
        width: CGFloat,
        height: CGFloat
    ) -> NSView {
        let header = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        var leftX: CGFloat = 12
        let btnY = round((height - 26) / 2)

        if navigationStack.count > 1 {
            let backBtn = NSButton(frame: NSRect(x: 8, y: btnY, width: 28, height: 26))
            backBtn.bezelStyle = .recessed
            backBtn.isBordered = false
            backBtn.toolTip = L10n.stackBackBtn
            if let chev = NSImage(systemSymbolName: "chevron.backward", accessibilityDescription: L10n.stackBackBtn) {
                backBtn.image = chev.withSymbolConfiguration(.init(pointSize: 13, weight: .semibold))
                backBtn.contentTintColor = .white
            } else {
                backBtn.title = "‹"
            }
            backBtn.target = self
            backBtn.action = #selector(navigateBackInStack)
            header.addSubview(backBtn)
            leftX = 36
        }

        // Right controls: Grid | List | Open in Finder
        let openBtn = NSButton(frame: NSRect(x: width - 36, y: btnY, width: 26, height: 26))
        openBtn.isBordered = false
        openBtn.toolTip = L10n.openInFinder
        if let sym = NSImage(systemSymbolName: "arrow.up.forward.square", accessibilityDescription: L10n.openInFinder) {
            openBtn.image = sym.withSymbolConfiguration(.init(pointSize: 13.5, weight: .medium))
            openBtn.contentTintColor = NSColor.white.withAlphaComponent(0.88)
        }
        openBtn.target = self
        openBtn.action = #selector(openActiveFolderInFinder)
        header.addSubview(openBtn)

        let listBtn = NSButton(frame: NSRect(x: width - 64, y: btnY, width: 26, height: 26))
        listBtn.isBordered = false
        listBtn.toolTip = L10n.stackStyleList
        if let sym = NSImage(systemSymbolName: "list.bullet", accessibilityDescription: L10n.stackStyleList) {
            listBtn.image = sym.withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
            listBtn.contentTintColor = NSColor.white.withAlphaComponent(activeStyle == .list ? 1.0 : 0.48)
        }
        listBtn.target = self
        listBtn.action = #selector(switchSessionToList)
        header.addSubview(listBtn)

        let gridBtn = NSButton(frame: NSRect(x: width - 90, y: btnY, width: 26, height: 26))
        gridBtn.isBordered = false
        gridBtn.toolTip = L10n.stackStyleGrid
        if let sym = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: L10n.stackStyleGrid) {
            gridBtn.image = sym.withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
            gridBtn.contentTintColor = NSColor.white.withAlphaComponent(activeStyle == .grid ? 1.0 : 0.48)
        }
        gridBtn.target = self
        gridBtn.action = #selector(switchSessionToGrid)
        header.addSubview(gridBtn)

        let titleField = NSTextField(labelWithString: "\(title) (\(totalCount))")
        titleField.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        titleField.textColor = .white
        titleField.lineBreakMode = .byTruncatingMiddle
        titleField.frame = NSRect(x: leftX, y: round((height - 19) / 2), width: max(60, (width - 96) - leftX), height: 19)
        header.addSubview(titleField)

        return header
    }

    private func buildGridCell(
        entry: FolderStackEntry,
        frame: NSRect,
        requestThumb: Bool,
        backingScale: CGFloat
    ) -> DraggableStackItemControl {
        let cell = DraggableStackItemControl(entry: entry, frame: frame)
        cell.layer?.cornerRadius = 10
        cell.layer?.cornerCurve = .continuous

        let iconSz: CGFloat = 50
        let imgView = NSImageView(frame: NSRect(
            x: round((frame.width - iconSz) / 2),
            y: 8,
            width: iconSz,
            height: iconSz
        ))
        imgView.imageScaling = .scaleProportionallyUpOrDown
        imgView.image = StackThumbnailProvider.shared.immediateIcon(for: entry)
        cell.addSubview(imgView)

        if requestThumb {
            StackThumbnailProvider.shared.requestThumbnailIfHelpful(for: entry, pixelSize: 64, scale: backingScale) { [weak imgView] thumb in
                imgView?.image = thumb
            }
        }

        let nameField = NSTextField(wrappingLabelWithString: entry.displayName)
        nameField.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        nameField.textColor = .white
        nameField.alignment = .center
        nameField.maximumNumberOfLines = 2
        nameField.cell?.truncatesLastVisibleLine = true
        nameField.cell?.lineBreakMode = .byTruncatingMiddle
        nameField.frame = NSRect(x: 5, y: 61, width: frame.width - 10, height: 29)
        cell.addSubview(nameField)
        cell.toolTip = entry.displayName

        cell.onHoverChange = { [weak cell] hovered in
            cell?.layer?.backgroundColor = hovered
                ? NSColor.white.withAlphaComponent(0.14).cgColor
                : NSColor.clear.cgColor
        }
        cell.onActivate = { [weak self] flags in
            self?.handleEntryClick(entry, modifiers: flags)
        }
        return cell
    }

    private func buildListRow(
        entry: FolderStackEntry,
        frame: NSRect,
        depth: Int = 0,
        requestThumb: Bool,
        backingScale: CGFloat
    ) -> DraggableStackItemControl {
        let row = DraggableStackItemControl(entry: entry, frame: frame)
        row.layer?.cornerRadius = 5
        row.layer?.cornerCurve = .continuous

        let iconSz = FolderStackEngine.listIconSize
        let imgView = NSImageView(frame: NSRect(
            x: 7,
            y: round((frame.height - iconSz) / 2),
            width: iconSz,
            height: iconSz
        ))
        imgView.imageScaling = .scaleProportionallyUpOrDown
        imgView.image = StackThumbnailProvider.shared.immediateIcon(for: entry)
        row.addSubview(imgView)

        if requestThumb {
            StackThumbnailProvider.shared.requestThumbnailIfHelpful(for: entry, pixelSize: 24, scale: backingScale) { [weak imgView] thumb in
                imgView?.image = thumb
            }
        }

        let rightMargin: CGFloat = entry.isSubfolder ? 22 : 8
        let nameField = NSTextField(labelWithString: entry.displayName)
        nameField.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        nameField.textColor = .white
        nameField.lineBreakMode = .byTruncatingMiddle
        nameField.frame = NSRect(
            x: 29,
            y: round((frame.height - 16) / 2),
            width: max(40, frame.width - 29 - rightMargin),
            height: 16
        )
        row.addSubview(nameField)

        if entry.isSubfolder,
           let chev = NSImage(systemSymbolName: "chevron.forward", accessibilityDescription: nil) {
            let chevView = NSImageView(frame: NSRect(
                x: frame.width - 17,
                y: round((frame.height - 12) / 2),
                width: 10,
                height: 12
            ))
            chevView.image = chev.withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
            chevView.contentTintColor = NSColor.white.withAlphaComponent(0.58)
            row.addSubview(chevView)
        }

        row.onHoverChange = { [weak self, weak row] hovered in
            guard let self = self, let row = row else { return }
            self.handleCascadeRowHover(entry: entry, row: row, depth: depth, hovered: hovered)
        }
        row.onActivate = { [weak self, weak row] flags in
            self?.handleEntryClick(entry, modifiers: flags, fromListRow: row, listDepth: depth)
        }
        return row
    }

    // MARK: - Window Hosting & Actions

    private func showInPanel(rootView: NSView, frame: NSRect, hasShadow: Bool, animated: Bool) {
        if let existing = panel {
            existing.ignoresMouseEvents = false
            existing.hasShadow = hasShadow
            existing.contentView = rootView
            existing.setFrame(frame, display: true, animate: false)
            existing.alphaValue = 1.0
            existing.makeKeyAndOrderFront(nil)
            if hasShadow {
                existing.invalidateShadow()
            }
            return
        }

        let newPanel = FolderStackPanel(contentRect: frame)
        newPanel.hasShadow = hasShadow
        newPanel.contentView = rootView
        newPanel.onEscapePressed = { [weak self] in
            self?.dismiss(animated: true)
        }
        panel = newPanel

        if animated {
            let startFrame = frame.offsetBy(dx: 0, dy: -8)
            newPanel.setFrame(startFrame, display: false)
            newPanel.alphaValue = 0.0
            newPanel.makeKeyAndOrderFront(nil)
            if hasShadow {
                newPanel.invalidateShadow()
            }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.20, 0.92, 0.25, 1.0)
                newPanel.animator().setFrame(frame, display: true)
                newPanel.animator().alphaValue = 1.0
            }
        } else {
            newPanel.alphaValue = 1.0
            newPanel.makeKeyAndOrderFront(nil)
            if hasShadow {
                newPanel.invalidateShadow()
            }
        }
    }

    private func handleEntryClick(
        _ entry: FolderStackEntry,
        modifiers: NSEvent.ModifierFlags,
        fromListRow listRow: DraggableStackItemControl? = nil,
        listDepth: Int? = nil
    ) {
        let clean = modifiers.intersection(.deviceIndependentFlagsMask)
        if clean.contains(.command) {
            dismiss(animated: true)
            NSWorkspace.shared.activateFileViewerSelecting([entry.url])
            return
        }

        if let depth = listDepth, isInListCascadeMode, entry.isSubfolder && !clean.contains(.option) {
            // In cascading List mode: clicking an unexpanded folder opens its cascade panel immediately (0 ms)
            // (and falls back to Finder if unreadable), whereas clicking an already-expanded folder (or hitting
            // max depth) opens that folder directly in Finder — matching Apple's native Dock List view!
            let alreadyExpanded = (expandedEntryURL(atDepth: depth) == entry.url)
                && cascadeLevels.contains(where: { $0.depth == depth + 1 && $0.sourceEntryURL == entry.url })
            if !alreadyExpanded && FolderStackEngine.canDrillIntoSubfolder(currentDepth: depth + 1) {
                cancelPendingCascadeHover()
                expandCascadeChild(for: entry, fromRow: listRow, parentDepth: depth, trigger: .click)
                return
            }
            dismiss(animated: true)
            openInFinder(entry.navigationTargetURL)
            return
        }

        if entry.isSubfolder && !clean.contains(.option),
           FolderStackEngine.canDrillIntoSubfolder(currentDepth: navigationStack.count) {
            // Drill into subfolder (including resolved symlink/Finder alias targets) inside Grid/Fan popover;
            // ⌥-click or hitting maxNavigationDepth opens the folder directly in Finder.
            navigationStack.append((url: entry.navigationTargetURL, title: entry.displayName))
            renderCurrentFolder(animated: false)
            return
        }

        dismiss(animated: true)
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open(entry.isSubfolder ? entry.navigationTargetURL : entry.url, configuration: config, completionHandler: nil)
    }

    @objc private func navigateBackInStack() {
        guard navigationStack.count > 1 else { return }
        navigationStack.removeLast()
        renderCurrentFolder(animated: false)
    }

    @objc private func switchSessionToGrid() {
        closeCascadeLevels(deeperThan: 0)
        sessionStyleOverride = .grid
        renderCurrentFolder(animated: false)
    }

    @objc private func switchSessionToList() {
        closeCascadeLevels(deeperThan: 0)
        sessionStyleOverride = .list
        renderCurrentFolder(animated: false)
    }

    @objc private func openSpecificFolderFromButton(_ sender: FolderActionButton) {
        guard let target = sender.folderURL ?? navigationStack.last?.url ?? rootFolderURL else { return }
        dismiss(animated: true)
        openInFinder(target)
    }

    @objc private func openActiveFolderInFinder() {
        guard let target = navigationStack.last?.url ?? rootFolderURL else { return }
        dismiss(animated: true)
        openInFinder(target)
    }

    func openInFinder(_ url: URL) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open(url, configuration: config, completionHandler: nil)
    }

    // MARK: - Click-Outside & Workspace Dismissal Monitors

    private func installClickOutsideMonitors() {
        removeClickOutsideMonitors()
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            self?.handlePotentialOutsideClick()
        }

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            guard let self = self, !self.isDraggingFile, self.panel != nil else { return event }
            if let hitWin = self.allOpenPanels.first(where: { $0 === event.window }) {
                // In Fan mode, clicking transparent empty area where hitTest == nil should dismiss immediately
                if hitWin.hitInteractiveView(atWindowPoint: event.locationInWindow) == nil {
                    self.dismiss(animated: true)
                }
                return event
            }
            // If clicking an interactive tile on the Dock bar (e.g. toggling the opening folder tile), let DockTileView handle it;
            // clicking transparent headroom over an adjacent window must dismiss the stack immediately.
            if let barWin = self.activeBarPanel, event.window === barWin {
                if barWin.contentView?.hitTest(event.locationInWindow) == nil {
                    self.dismiss(animated: true)
                }
                return event
            }
            self.dismiss(animated: true)
            return event
        }
    }

    private func handlePotentialOutsideClick() {
        guard !isDraggingFile else { return }
        let openPanels = allOpenPanels.filter { $0.isVisible }
        guard !openPanels.isEmpty else { return }
        let pt = NSEvent.mouseLocation
        for win in openPanels where win.frame.contains(pt) {
            let winPt = win.convertPoint(fromScreen: pt)
            if win.hitInteractiveView(atWindowPoint: winPt) != nil {
                return
            }
        }
        dismiss(animated: true)
    }

    private func removeClickOutsideMonitors() {
        if let g = globalMouseMonitor {
            NSEvent.removeMonitor(g)
            globalMouseMonitor = nil
        }
        if let l = localMouseMonitor {
            NSEvent.removeMonitor(l)
            localMouseMonitor = nil
        }
    }

    private func installWorkspaceObserversIfNeeded() {
        guard !workspaceObserversInstalled else { return }
        workspaceObserversInstalled = true

        let wsnc = NSWorkspace.shared.notificationCenter
        wsnc.addObserver(self, selector: #selector(dismissFromSystemEvent), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        wsnc.addObserver(self, selector: #selector(dismissFromSystemEvent), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(dismissFromSystemEvent), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    @objc private func dismissFromSystemEvent() {
        if isVisible {
            dismiss(animated: false)
        }
    }
}
