import AppKit
import Common

@MainActor
private var moveWithMouseTask: Task<(), any Error>? = nil

func movedObs(_: AXObserver, ax: AXUIElement, notif: CFString, _: UnsafeMutableRawPointer?) {
    let nativeWindowId = ax.containingNativeWindowId().valueOrNil()
    let notif = notif as String
    let pid = axTaskLocalAppThreadToken.orDie().pid
    Task.startUnstructured { @MainActor in
        guard let token: RunSessionGuard = .isServerEnabled else { return }
        guard let nativeWindowId,
              let window = Window.get(byNativeId: nativeWindowId, pid: pid),
              try await isManipulatedWithMouse(window)
        else {
            if let nativeWindowId, let window = Window.get(byNativeId: nativeWindowId, pid: pid),
               isResizedByAnotherApp(window)
            {
                resizeByAnotherApp(window, notif, token)
            } else {
                scheduleCancellableCompleteRefreshSession(.ax(notif))
            }
            return
        }
        moveWithMouseTask?.cancel()
        moveWithMouseTask = Task.startUnstructured {
            try checkCancellation(.cancellable)
            try await runLightSession(.ax(notif), token) {
                try await moveWithMouse(window)
            }
        }
    }
}

@MainActor
private func moveWithMouse(_ window: Window) async throws { // todo cover with tests
    resetClosedWindowsCache()
    switch window.windowParentCases {
        case .floatingWindowsContainer:
            try await moveFloatingWindow(window)
        case .macosFullscreenWindowsContainer, .macosMinimizedWindowsContainer, .macosPopupWindowsContainer, .macosHiddenAppsWindowsContainer:
            return // Unconventional windows can't be moved with mouse
        case .tilingContainer:
            moveTilingWindow(window)
        case nil: return
    }
}

@MainActor
private func moveFloatingWindow(_ window: Window) async throws {
    guard let targetWorkspace = try await window.getCenter(.cancellable)?.monitorApproximation.visibleWorkspace else { return }
    guard let parent = window.parent else { return }
    if targetWorkspace != parent {
        window.bindAsFloatingWindow(to: targetWorkspace)
    }
}

@MainActor
private func moveTilingWindow(_ window: Window) {
    noAwait {
        guard isLeftMouseButtonDown else { return } // The mouse was released while runLightSession was awaiting. The drag is already finished
        currentlyManipulatedWithMouseWindowId = window.windowId
        window.lastAppliedLayoutPhysicalRect = nil
        let mouseLocation = mouseLocation
        let targetWorkspace = mouseLocation.monitorApproximation.visibleWorkspace
        let swapTarget = mouseLocation
            .findWindowRecursively(in: targetWorkspace.rootTilingContainer, virtual: false, fullscreenCoversAll: false)?
            .takeIf { $0 != window }
        if targetWorkspace != window.nodeWorkspace { // Move window to a different monitor
            let parent: TilingContainer
            let index: Int
            if let swapTarget,
               let (_parent, _index) = swapTarget.nearestAliveTilingParent(),
               let targetRect = swapTarget.lastAppliedLayoutPhysicalRect
            {
                parent = _parent
                index = mouseLocation.getProjection(_parent.orientation) >= targetRect.center.getProjection(_parent.orientation)
                    ? _index + 1
                    : _index
            } else {
                parent = targetWorkspace.rootTilingContainer
                index = 0
            }
            window.bind(to: parent, adaptiveWeight: WEIGHT_AUTO, index: index)
        } else if let swapTarget {
            let (node, targetNode) = mouseSwapNodes(window, swapTarget)
            swapNodes(mruDominant: node, targetNode)
        }
    }
}

/// With `accordion-cascade` = `all` or `diagonal`, a window that is dragged out
/// of its cascading accordion onto a window outside it moves the whole
/// accordion: the accordion and the target's accordion (or the target window,
/// when it isn't in one) change places. Thus an accordion never gets the
/// windows of another one.
@MainActor
func mouseSwapNodes(_ window: Window, _ target: Window) -> (TreeNode, TreeNode) {
    if config.accordionCascade == .neighbors { return (window, target) }
    let node = window.cascadingAccordionOrSelf
    let targetNode = target.cascadingAccordionOrSelf
    if node.parentsWithSelf.contains(targetNode) || targetNode.parentsWithSelf.contains(node) {
        return (window, target) // The same accordion, or one inside the other
    }
    return (node, targetNode)
}

extension Window {
    /// The window's accordion, if it is in one that isn't the root container, else the window
    @MainActor
    fileprivate var cascadingAccordionOrSelf: TreeNode {
        guard let parent = parent as? TilingContainer, parent.layout == .accordion, !parent.isRootContainer else { return self }
        return parent
    }
}

@MainActor
func swapWindows(mruDominant window1: Window, _ window2: Window) {
    swapNodes(mruDominant: window1, window2)
}

@MainActor
func swapNodes(mruDominant node1: TreeNode, _ node2: TreeNode) {
    if node1 == node2 { return }

    let binding2 = node2.unbindFromParent()
    let binding1 = node1.unbindFromParent()

    node2.bind(to: binding1.parent, adaptiveWeight: binding1.adaptiveWeight, index: binding1.index)
    node1.bind(to: binding2.parent, adaptiveWeight: binding2.adaptiveWeight, index: binding2.index)
}

extension Point {
    @MainActor
    func findWindowRecursively(
        in tree: TilingContainer,
        virtual: Bool,
        fullscreenCoversAll: Bool,
    ) -> Window? {
        if fullscreenCoversAll {
            if let window = tree.mostRecentWindowRecursive, window.isFullscreen {
                return window
            }
        }
        return _findWindowRecursively(in: tree, virtual: virtual)
    }

    @MainActor
    private func _findWindowRecursively(in tree: TilingContainer, virtual: Bool) -> Window? {
        let point = self
        let target: TreeNode? = switch tree.layout {
            case .tiles:
                tree.inhabitedChildren.first(where: {
                    (virtual ? $0.lastAppliedLayoutVirtualRect : $0.lastAppliedLayoutPhysicalRect)?.contains(point) == true
                })
            case .accordion:
                tree.mostRecentInhabitedChild
        }
        guard let target else { return nil }
        return switch target.tilingTreeNodeCasesOrDie() {
            case .window(let window): window
            case .tilingContainer(let container): _findWindowRecursively(in: container, virtual: virtual)
        }
    }
}
