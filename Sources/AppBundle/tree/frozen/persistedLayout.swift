import AppKit
import Common

/// `restore-layout-after-restart`: the layout of all workspaces (the trees, the floating windows and the visible
/// workspaces) is saved to a file after each refresh session, and restored once at startup. At startup, AeroSpace
/// puts every window on the visible workspace of its monitor, so without the file the workspaces are lost on each
/// restart. macOS keeps window ids while the apps run, so the windows can be found again.
struct PersistedLayout: Codable {
    let monitors: [FrozenMonitor]
    let focusedWorkspace: String

    var windowIds: [OpaqueWindowId] {
        monitors.flatMap { $0.workspaces }.flatMap { $0.rootTilingNode.windowIds + $0.floatingWindows.map(\.id) }
    }
}

extension FrozenContainer {
    var windowIds: [OpaqueWindowId] {
        children.flatMap {
            switch $0 {
                case .window(let w): [w.id]
                case .container(let c): c.windowIds
            }
        }
    }
}

var persistedLayoutUrl: URL {
    let stateHome = ProcessInfo.processInfo.environment["XDG_STATE_HOME"].map { URL(filePath: $0) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/state")
    return stateHome.appending(path: "aerospace/layout.json")
}

/// The saved layout must not be replaced before it is restored: at startup, all windows are on the visible workspaces
@MainActor private var isPersistedLayoutRestored = false
@MainActor private var lastPersistedLayout: Data? = nil

@MainActor func persistLayoutIfChanged() {
    if !config.restoreLayoutAfterRestart || !isPersistedLayoutRestored || isUnitTest || serverArgs.isReadOnly { return }
    let monitors = Monitor.all.sortedBy { $0.info.rect.topLeftCorner.vectorLength }.map(FrozenMonitor.init)
    // All windows look closed while the screen is locked (see closedWindowsCache). Keep the last layout
    if !monitors.contains(where: { $0.workspaces.contains { !$0.rootTilingNode.windowIds.isEmpty || !$0.floatingWindows.isEmpty } }) {
        return
    }
    let layout = PersistedLayout(monitors: monitors, focusedWorkspace: globalFocus.workspace.name)
    guard let data = try? JSONEncoder().encode(layout), data != lastPersistedLayout else { return }
    let url = persistedLayoutUrl
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    if (try? data.write(to: url, options: .atomic)) != nil {
        lastPersistedLayout = data
    }
}

/// Restore the saved layout. Runs once at startup, after all windows are registered.
/// - Returns: whether a saved layout was restored
@MainActor func restorePersistedLayout() async throws -> Bool {
    defer { isPersistedLayoutRestored = true }
    guard config.restoreLayoutAfterRestart,
          let data = try? Data(contentsOf: persistedLayoutUrl),
          let layout = try? JSONDecoder().decode(PersistedLayout.self, from: data)
    else { return false }
    return try await restore(layout)
}

/// Put each window that still exists back on its workspace, at its place in the tree. Windows that no longer exist
/// are skipped, and their places go to the windows that are left. Windows that are not in the layout stay where
/// they are.
@MainActor func restore(_ layout: PersistedLayout) async throws -> Bool {
    // Look the windows up before any root is unbound
    var windows: [OpaqueWindowId: Window] = [:]
    for id in layout.windowIds {
        windows[id] = Window.get(byId: id)
    }
    if windows.isEmpty { return false }
    let topLeftCornerToMonitorInfo = globalUnsortedMonitorInfos.grouped { $0.rect.topLeftCorner }

    for monitor in layout.monitors {
        let monitorInfo = topLeftCornerToMonitorInfo[monitor.topLeftCorner]?.singleOrNil()
        for frozenWorkspace in monitor.workspaces {
            let workspace = Workspace.get(byName: frozenWorkspace.name)
            _ = monitorInfo?.bindWorkspace(workspace)
            for frozenWindow in frozenWorkspace.floatingWindows {
                windows[frozenWindow.id]?.bindAsFloatingWindow(to: workspace)
            }
            if !frozenWorkspace.rootTilingNode.windowIds.contains(where: { windows[$0] != nil }) { continue }
            let prevRoot = workspace.rootTilingContainer // Keep prevRoot in a variable, so that it isn't garbage collected too early
            let potentialOrphans = prevRoot.allLeafWindowsRecursive
            prevRoot.unbindFromParent()
            restoreTreeSkippingMissingWindows(frozenWorkspace.rootTilingNode, parent: workspace, index: INDEX_BIND_LAST, windows)
            for window in (potentialOrphans - workspace.rootTilingContainer.allLeafWindowsRecursive) {
                try await window.relayoutWindow(on: workspace, .cancellable, forceTile: true)
            }
        }
        _ = monitorInfo?.setVisibleWorkspace(Workspace.get(byName: monitor.visibleWorkspace))
    }
    _ = Workspace.get(byName: layout.focusedWorkspace).focusWorkspace()
    return true
}

/// Like `restoreTreeRecursive` of closedWindowsCache, but a window that doesn't exist is skipped instead of stopping
/// the restore, and a container without any existing window isn't created
@discardableResult
@MainActor
private func restoreTreeSkippingMissingWindows(
    _ frozenContainer: FrozenContainer,
    parent: NonLeafTreeNodeObject,
    index: Int,
    _ windows: [OpaqueWindowId: Window],
) -> TilingContainer? {
    if !frozenContainer.windowIds.contains(where: { windows[$0] != nil }) { return nil }
    let container = TilingContainer(
        parent: parent,
        adaptiveWeight: frozenContainer.weight,
        frozenContainer.orientation,
        frozenContainer.layout,
        index: index,
    )
    var mostRecentChild: TreeNode? = nil
    var childIndex = 0
    for (frozenIndex, child) in frozenContainer.children.enumerated() {
        let node: TreeNode?
        switch child {
            case .window(let frozenWindow):
                let window = windows[frozenWindow.id]
                window?.bind(to: container, adaptiveWeight: frozenWindow.weight, index: childIndex)
                node = window
            case .container(let frozenChild):
                node = restoreTreeSkippingMissingWindows(frozenChild, parent: container, index: childIndex, windows)
        }
        guard let node else { continue }
        childIndex += 1
        if frozenIndex == frozenContainer.mostRecentChildIndex { mostRecentChild = node }
    }
    // The children are done first, so the most recent child of each container wins over the marks of its descendants
    mostRecentChild?.markAsMostRecentChild()
    return container
}

extension Layout: Codable {}

extension Orientation: Codable {
    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
            case "h": self = .h
            case "v": self = .v
            default: throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown orientation '\(raw)'"))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(self == .h ? "h" : "v")
    }
}

extension Point: Codable {
    private enum CodingKeys: String, CodingKey { case x, y }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(x: try container.decode(CGFloat.self, forKey: .x), y: try container.decode(CGFloat.self, forKey: .y))
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(x, forKey: .x)
        try container.encode(y, forKey: .y)
    }
}
