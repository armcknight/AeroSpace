import AppKit
import Common

extension Workspace {
    @MainActor
    func layoutWorkspace() async throws { // todo revisit API
        if isEffectivelyEmpty { return }
        let rect = workspaceMonitorInfo.visibleRectPaddedByOuterGaps
        // If monitors are aligned vertically and the monitor below has smaller width, then macOS may not allow the
        // window on the upper monitor to take full width. rect.height - 1 resolves this problem
        // But I also faced this problem in monitors horizontal configuration. ¯\_(ツ)_/¯
        let context = LayoutContext(self)
        try await layoutRecursive(rect.topLeftCorner, width: rect.width, height: rect.height - 1, virtual: rect, context)
        try await applyStaggeredAccordionStacking(context.staggeredStacks.groups)
    }
}

extension TreeNode {
    @MainActor
    fileprivate func layoutRecursive(_ point: Point, width: CGFloat, height: CGFloat, virtual: Rect, _ context: LayoutContext) async throws {
        let physicalRect = Rect(topLeftX: point.x, topLeftY: point.y, width: width, height: height)
        switch nodeCases {
            case .monitor(let it):
                try await it.getWorkspacesContainerOrCreate().getVisibleWorkspaceOrCreate(parent: it)
                    .layoutRecursive(point, width: width, height: height, virtual: virtual, context)
            case .workspacesContainer: die()
            case .workspace(let workspace):
                lastAppliedLayoutPhysicalRect = physicalRect
                lastAppliedLayoutVirtualRect = virtual
                try await workspace.rootTilingContainer.layoutRecursive(point, width: width, height: height, virtual: virtual, context)
                try await workspace.floatingWindowsContainer.layoutRecursive(point, width: width, height: height, virtual: virtual, context)
            case .floatingWindowsContainer(let container):
                let windows = container.children.filterIsInstance(of: Window.self)
                // todo make it parallel among different workspaces. Get rid of 'try await'
                let cm = CancellationMode.cancellable
                let rects = try await windows.mapConcurrentlyOnMain(cm) { try await $0.getAxRect(cm) } // Probably not idempotent
                for (window, windowRect) in zip(windows, rects) {
                    window.lastAppliedLayoutPhysicalRect = nil
                    window.lastAppliedLayoutVirtualRect = nil
                    window.layoutFloatingWindow(context, windowRect)
                }
            case .window(let window):
                if window.windowId != currentlyManipulatedWithMouseWindowId {
                    lastAppliedLayoutVirtualRect = virtual
                    if window.isFullscreen && window == context.workspace.rootTilingContainer.mostRecentWindowRecursive {
                        lastAppliedLayoutPhysicalRect = nil
                        window.layoutFullscreen(context)
                    } else {
                        lastAppliedLayoutPhysicalRect = physicalRect
                        window.isFullscreen = false
                        window.setAxFrame(point, CGSize(width: width, height: height))
                    }
                }
            case .tilingContainer(let container):
                lastAppliedLayoutPhysicalRect = physicalRect
                lastAppliedLayoutVirtualRect = virtual
                switch container.layout {
                    case .tiles:
                        try await container.layoutTiles(point, width: width, height: height, virtual: virtual, context)
                    case .accordion:
                        try await container.layoutAccordion(point, width: width, height: height, virtual: virtual, context)
                }
            case .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer,
                 .macosPopupWindowsContainer, .macosHiddenAppsWindowsContainer:
                return // Nothing to do for weirdos
        }
    }
}

private struct LayoutContext {
    let workspace: Workspace
    let resolvedGaps: ResolvedGaps
    /// Staggered accordions found during the layout, to stack after it
    let staggeredStacks: StaggeredStacks

    @MainActor
    init(_ workspace: Workspace) {
        self.workspace = workspace
        self.resolvedGaps = ResolvedGaps(gaps: config.gaps, monitor: workspace.workspaceMonitorInfo)
        self.staggeredStacks = StaggeredStacks()
    }
}

extension Window {
    @MainActor
    fileprivate func layoutFloatingWindow(_ context: LayoutContext, _ windowRect: Rect?) {
        let workspace = context.workspace
        let currentMonitor = windowRect?.center.monitorApproximation
        if let currentMonitor, let windowRect, workspace != currentMonitor.visibleWorkspace {
            let windowTopLeftCorner = windowRect.topLeftCorner
            let xProportion = (windowTopLeftCorner.x - currentMonitor.visibleRect.topLeftX) / currentMonitor.visibleRect.width
            let yProportion = (windowTopLeftCorner.y - currentMonitor.visibleRect.topLeftY) / currentMonitor.visibleRect.height

            let workspaceRect = workspace.workspaceMonitorInfo.visibleRect
            var newX = workspaceRect.topLeftX + xProportion * workspaceRect.width
            var newY = workspaceRect.topLeftY + yProportion * workspaceRect.height

            let windowWidth = windowRect.width
            let windowHeight = windowRect.height
            newX = newX.coerce(in: workspaceRect.minX ... max(workspaceRect.minX, workspaceRect.maxX - windowWidth))
            newY = newY.coerce(in: workspaceRect.minY ... max(workspaceRect.minY, workspaceRect.maxY - windowHeight))

            setAxFrame(Point(x: newX, y: newY), nil)
        }
        if isFullscreen {
            layoutFullscreen(context)
            isFullscreen = false
        }
    }

    @MainActor
    fileprivate func layoutFullscreen(_ context: LayoutContext) {
        let monitorRect = noOuterGapsInFullscreen
            ? context.workspace.workspaceMonitorInfo.visibleRect
            : context.workspace.workspaceMonitorInfo.visibleRectPaddedByOuterGaps
        setAxFrame(monitorRect.topLeftCorner, CGSize(width: monitorRect.width, height: monitorRect.height))
    }
}

extension TilingContainer {
    @MainActor
    fileprivate func layoutTiles(_ point: Point, width: CGFloat, height: CGFloat, virtual: Rect, _ context: LayoutContext) async throws {
        var point = point
        var virtualPoint = virtual.topLeftCorner

        let inhabitedChildren = inhabitedChildren

        guard let delta = ((orientation == .h ? width : height) - CGFloat(inhabitedChildren.sumOfDouble { $0.getWeight(orientation) }))
            .div(inhabitedChildren.count) else { return }

        let lastIndex = inhabitedChildren.indices.last
        for (i, child) in inhabitedChildren.enumerated() {
            child.setWeight(orientation, child.getWeight(orientation) + delta)
            let rawGap = context.resolvedGaps.inner.get(orientation).toDouble()
            // Gaps. Consider 4 cases:
            // 1. Multiple children. Layout first child
            // 2. Multiple children. Layout last child
            // 3. Multiple children. Layout child in the middle
            // 4. Single child   let rawGap = gaps.inner.get(orientation).toDouble()
            let gap = rawGap - (i == 0 ? rawGap / 2 : 0) - (i == lastIndex ? rawGap / 2 : 0)
            try await child.layoutRecursive(
                i == 0 ? point : point.addingOffset(orientation, rawGap / 2),
                width: orientation == .h ? child.hWeight - gap : width,
                height: orientation == .v ? child.vWeight - gap : height,
                virtual: Rect(
                    topLeftX: virtualPoint.x,
                    topLeftY: virtualPoint.y,
                    width: orientation == .h ? child.hWeight : width,
                    height: orientation == .v ? child.vWeight : height,
                ),
                context,
            )
            virtualPoint = orientation == .h ? virtualPoint.addingXOffset(child.hWeight) : virtualPoint.addingYOffset(child.vWeight)
            point = orientation == .h ? point.addingXOffset(child.hWeight) : point.addingYOffset(child.vWeight)
        }
    }

    @MainActor
    fileprivate func layoutAccordion(_ point: Point, width: CGFloat, height: CGFloat, virtual: Rect, _ context: LayoutContext) async throws {
        if config.accordionStagger != .neighbors {
            try await layoutStaggeredAccordion(point, width: width, height: height, virtual: virtual, context)
            return
        }
        let inhabitedChildren = inhabitedChildren

        guard let mruIndex: Int = mostRecentInhabitedChild?.ownIndex(in: .inhabitedOnly) else { return }
        for (index, child) in inhabitedChildren.enumerated() {
            let padding = CGFloat(config.accordionPadding)
            let (lPadding, rPadding): (CGFloat, CGFloat) = switch index {
                case 0 where inhabitedChildren.count == 1: (0, 0)
                case 0:                                    (0, padding)
                case inhabitedChildren.indices.last:       (padding, 0)
                case mruIndex - 1:                         (0, 2 * padding)
                case mruIndex + 1:                         (2 * padding, 0)
                default:                                   (padding, padding)
            }
            switch orientation {
                case .h:
                    try await child.layoutRecursive(
                        point + Point(x: lPadding, y: 0),
                        width: width - rPadding - lPadding,
                        height: height,
                        virtual: virtual,
                        context,
                    )
                case .v:
                    try await child.layoutRecursive(
                        point + Point(x: 0, y: lPadding),
                        width: width,
                        height: height - lPadding - rPadding,
                        virtual: virtual,
                        context,
                    )
            }
        }
    }

    /// `accordion-stagger = 'all'` or `'diagonal'`: every window has the same
    /// size, and each window is offset by `padding` from the one before it, so
    /// each window shows an edge. `all` offsets along the accordion's
    /// orientation, `diagonal` along both axes. The padding shrinks when the
    /// offsets would take more than half of the container.
    ///
    /// The children are a circular list, rotated so that the most recent child
    /// gets the last slot (the front) and the others follow it in their cyclic
    /// order, from the back. Thus the focused window is on top, as macOS wants,
    /// and the order of the windows stays the same.
    @MainActor
    private func layoutStaggeredAccordion(_ point: Point, width: CGFloat, height: CGFloat, virtual: Rect, _ context: LayoutContext) async throws {
        let inhabitedChildren = inhabitedChildren
        guard let mruIndex: Int = mostRecentInhabitedChild?.ownIndex(in: .inhabitedOnly) else { return }
        let backToFront = Array(inhabitedChildren[(mruIndex + 1)...] + inhabitedChildren[...mruIndex])
        let steps = CGFloat(max(backToFront.count - 1, 0))
        let diagonal = config.accordionStagger == .diagonal
        let moveX = diagonal || orientation == .h
        let moveY = diagonal || orientation == .v
        var padding = CGFloat(config.accordionPadding)
        if steps > 0 {
            if moveX { padding = min(padding, width / 2 / steps) }
            if moveY { padding = min(padding, height / 2 / steps) }
        }
        let total = padding * steps
        for (index, child) in backToFront.enumerated() {
            let offset = padding * CGFloat(index)
            try await child.layoutRecursive(
                point + Point(x: moveX ? offset : 0, y: moveY ? offset : 0),
                width: moveX ? width - total : width,
                height: moveY ? height - total : height,
                virtual: virtual,
                context,
            )
        }
        context.staggeredStacks.groups.append((self, backToFront.flatMap(\.allLeafWindowsRecursive)))
    }
}

/// The windows of each staggered accordion, from the first (back) to the last (front)
@MainActor
private final class StaggeredStacks {
    var groups: [(container: TilingContainer, windows: [Window])] = []
}

/// The back-to-front window order that was last applied to a staggered accordion
private let appliedStaggeredOrderKey = TreeNodeLocal<[OpaqueWindowId]>()

/// In a staggered accordion each window is offset from the one before it, so
/// its edge (and title bar) is visible only if the windows after it are in
/// front of it. Raise the windows from back to front when the order is
/// different from the one that was last applied to the accordion.
///
/// - The z-order on screen is not used as feedback: when macOS doesn't do the
///   order exactly, the raises would repeat on each refresh, and each raise
///   starts a new refresh.
/// - The raises always run to the end. A raise can change the focused window
///   of the active app, and only the last raise (the most recent window) puts
///   the focus where it should be.
/// - The accordions that contain the focused window are done last, and the
///   focused window is always the last one raised. The focus changes that
///   the raises cause are ignored for a short time
///   (`ignoreFocusChangesOfStaggeredAccordionRestack`). Inner accordions come before
///   outer ones in `groups`, so the outer order wins, and it agrees with the
///   inner one.
@MainActor
private func applyStaggeredAccordionStacking(_ groups: [(container: TilingContainer, windows: [Window])]) async throws {
    if groups.isEmpty || serverArgs.isReadOnly { return }
    let focused = globalFocus.windowOrNil
    let ordered = groups.filter { !$0.windows.contains { $0 == focused } } + groups.filter { $0.windows.contains { $0 == focused } }
    var raised: [MacWindow] = []
    for (container, group) in ordered {
        let order = group.map(\.windowId)
        if container.getUserData(key: appliedStaggeredOrderKey) == order { continue }
        container.putUserData(key: appliedStaggeredOrderKey, data: order)
        raised += group.compactMap { $0 as? MacWindow }
    }
    if raised.isEmpty { return }
    // The focused window must be raised last, also when it isn't in an accordion
    if let focused = focused as? MacWindow, raised.last != focused { raised.append(focused) }
    ignoreFocusChangesOfStaggeredAccordionRestack(focus: focused?.windowId, raised: raised.map(\.windowId).toSet())
    for window in raised {
        try await window.macApp.raiseAxWindow(window.windowId, .nonCancellable)
    }
}
