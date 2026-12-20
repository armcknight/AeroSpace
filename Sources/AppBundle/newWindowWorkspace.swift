import Common

/// When macOS focuses a window on a workspace that isn't visible, AeroSpace follows it there. Apps cause this while
/// they open a new window: macOS first focuses the app's last focused window, which can be on another workspace (for
/// example when Xcode closes its Welcome window, or when `xed` opens a project). Each refresh session takes the focus
/// from macOS before it registers the new windows, so the new window would go to that other workspace, not to the one
/// the user was on.
struct NativeFocusJump {
    let from: String
    let to: String
    let pid: Int32
    let deadline: ContinuousClock.Instant
}

@MainActor var nativeFocusJump: NativeFocusJump? = nil

/// How long after a jump a new window of the same app goes to the workspace that the user was on
let nativeFocusJumpTimeout: Duration = .seconds(5)

/// Focus the window that macOS focused, and remember the workspace that the user was on if the focus jumped to a
/// workspace that wasn't visible
@MainActor func focusNativeFocusedWindow(_ window: Window) {
    let from = globalFocus.workspace
    let to = window.visualWorkspace
    let toWasVisible = to?.isVisible ?? true
    _ = window.focusWindow()
    if let to, !toWasVisible, to != from, globalFocus.workspace == to {
        nativeFocusJump = NativeFocusJump(
            from: from.name,
            to: to.name,
            pid: window.app.pid,
            deadline: .now + nativeFocusJumpTimeout,
        )
    }
}

/// The workspace for a new window of `app`: the focused workspace, or the workspace that the user was on if the focus
/// jumped away from it to a window of the same app a moment ago, and the app has a window there too
@MainActor func workspaceForNewWindow(of app: any AbstractApp) -> Workspace {
    let focused = globalFocus.workspace
    guard let jump = nativeFocusJump, ContinuousClock.now < jump.deadline else {
        nativeFocusJump = nil
        return focused
    }
    guard jump.pid == app.pid, focused.name == jump.to,
          let from = Workspace.all.first(where: { $0.name == jump.from }),
          from.allLeafWindowsRecursive.contains(where: { $0.app.pid == app.pid })
    else { return focused }
    return from
}
