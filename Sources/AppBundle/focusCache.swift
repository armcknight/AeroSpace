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
@MainActor private var cascadingAccordionRestack: (focus: OpaqueWindowId?, raised: Set<OpaqueWindowId>)? = nil
@MainActor private var cascadingAccordionRestackGeneration = 0

/// Raise `raised` in order, and ignore the focus changes to them (other than
/// `focus`) while the raises run and for a short time after the last one. A
/// slow app (e.g. Xcode) can take seconds for the raises, so the time can't
/// start before them.
@MainActor func raiseCascadingAccordionWindows(focus: OpaqueWindowId?, _ raised: [MacWindow]) async throws {
    cascadingAccordionRestackGeneration += 1
    let generation = cascadingAccordionRestackGeneration
    cascadingAccordionRestack = (focus, raised.map(\.windowId).toSet())
    defer { settleCascadingAccordionRestack(generation) }
    for window in raised {
        try await window.macApp.raiseAxWindow(window.windowId, .nonCancellable)
    }
}

/// After the raises, the app can keep one of the raised windows focused (macOS
/// didn't follow the last raise). That isn't the user's choice: focus the
/// right window again, once. Then a refresh takes the focus that macOS has, in
/// case the user changed it in the meantime.
@MainActor private func settleCascadingAccordionRestack(_ generation: Int) {
    Task.startUnstructured { @MainActor in
        for attempt in 0 ..< 2 {
            try? await Task.sleep(for: .milliseconds(500))
            guard generation == cascadingAccordionRestackGeneration, let restack = cascadingAccordionRestack else { return } // A newer restack
            guard attempt == 0, let focus = restack.focus,
                  let nativeFocused = try? await getNativeFocusedWindow(.cancellable),
                  generation == cascadingAccordionRestackGeneration,
                  nativeFocused.windowId != focus, restack.raised.contains(nativeFocused.windowId)
            else { break }
            Window.get(byId: focus)?.nativeFocus()
        }
        if generation != cascadingAccordionRestackGeneration { return }
        cascadingAccordionRestack = nil
        scheduleCancellableCompleteRefreshSession(.cascadingAccordionSettled)
    }
}
