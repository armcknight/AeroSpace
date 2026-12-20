import Common

@MainActor private var lastKnownNativeFocusedWindowId: OpaqueWindowId? = nil

/// The data should flow (from nativeFocused to focused) and
///                      (from nativeFocused to lastKnownNativeFocusedWindowId)
/// Alternative names: takeFocusFromMacOs, syncFocusFromMacOs
@MainActor func updateFocusCache(_ nativeFocused: Window?) {
    if nativeFocused?.parent is MacosPopupWindowsContainer {
        return
    }
    if let restack = cascadingAccordionRestack, let nativeFocused,
       nativeFocused.windowId != restack.focus, restack.raised.contains(nativeFocused.windowId)
    {
        return // Caused by the raises, not by the user
    }
    if nativeFocused?.windowId != lastKnownNativeFocusedWindowId {
        if let nativeFocused { focusNativeFocusedWindow(nativeFocused) }
        lastKnownNativeFocusedWindowId = nativeFocused?.windowId
    }
    nativeFocused?.macAppUnsafe.lastFocusedNativeWindowOpaqueId = nativeFocused?.windowId
}

/// While the windows of cascading accordions are raised, each raise can make
/// the raised window the focused window of its app for a moment. These focus
/// changes don't come from the user, and if they were taken they would rotate
/// the accordion and start the raises again.
@MainActor private var cascadingAccordionRestack: (focus: OpaqueWindowId?, raised: Set<OpaqueWindowId>, deadline: ContinuousClock.Instant)? = nil

/// Ignore the focus changes to the `raised` windows (other than `focus`) for a
/// short time. A refresh after that time takes the focus that macOS has then,
/// in case the user changed it in the meantime.
@MainActor func ignoreFocusChangesOfCascadingAccordionRestack(focus: OpaqueWindowId?, raised: Set<OpaqueWindowId>) {
    let deadline = ContinuousClock.now + .milliseconds(500)
    cascadingAccordionRestack = (focus, raised, deadline)
    Task.startUnstructured { @MainActor in
        try? await Task.sleep(until: deadline)
        if cascadingAccordionRestack?.deadline != deadline { return } // A newer restack
        cascadingAccordionRestack = nil
        scheduleCancellableCompleteRefreshSession(.cascadingAccordionSettled)
    }
}
