@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct NewWindowWorkspaceTest {
    init() { setUpWorkspacesForTests() }

    @Test func testNewWindowGoesToTheWorkspaceTheUserWasOn() {
        let a = Workspace.get(byName: "a")
        let b = Workspace.get(byName: "b")
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        let other = TestWindow.new(id: 2, parent: b.rootTilingContainer)
        #expect(a.focusWorkspace())

        // The app opens a new window, and macOS first focuses its window on the hidden workspace
        focusNativeFocusedWindow(other)
        assertEquals(globalFocus.workspace, b)
        assertEquals(workspaceForNewWindow(of: TestApp.shared), a)
    }

    @Test func testNoAppWindowOnTheWorkspaceTheUserWasOn() {
        let a = Workspace.get(byName: "a")
        let b = Workspace.get(byName: "b")
        #expect(a.focusWorkspace())
        let other = TestWindow.new(id: 2, parent: b.rootTilingContainer)

        // As when the user activates the app from the Dock: its windows are only on the other workspace
        focusNativeFocusedWindow(other)
        assertEquals(workspaceForNewWindow(of: TestApp.shared), b)
    }

    @Test func testFocusChangeOnTheVisibleWorkspace() {
        let a = Workspace.get(byName: "a")
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        let window2 = TestWindow.new(id: 2, parent: a.rootTilingContainer)
        #expect(a.focusWorkspace())

        focusNativeFocusedWindow(window2)
        #expect(nativeFocusJump == nil)
        assertEquals(workspaceForNewWindow(of: TestApp.shared), a)
    }

    @Test func testTheUserMovedOnAfterTheJump() {
        let a = Workspace.get(byName: "a")
        let b = Workspace.get(byName: "b")
        let c = Workspace.get(byName: "c")
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        let other = TestWindow.new(id: 2, parent: b.rootTilingContainer)
        TestWindow.new(id: 3, parent: c.rootTilingContainer)
        #expect(a.focusWorkspace())
        focusNativeFocusedWindow(other)

        #expect(c.focusWorkspace())
        assertEquals(workspaceForNewWindow(of: TestApp.shared), c)
    }

    @Test func testJumpOfAnotherAppOrTooLongAgo() {
        let a = Workspace.get(byName: "a")
        let b = Workspace.get(byName: "b")
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        let other = TestWindow.new(id: 2, parent: b.rootTilingContainer)
        #expect(a.focusWorkspace())
        focusNativeFocusedWindow(other)
        let jump = nativeFocusJump.orDie()

        nativeFocusJump = NativeFocusJump(from: jump.from, to: jump.to, pid: TestApp.shared.pid + 1, deadline: jump.deadline)
        assertEquals(workspaceForNewWindow(of: TestApp.shared), b)

        nativeFocusJump = NativeFocusJump(from: jump.from, to: jump.to, pid: jump.pid, deadline: .now - .seconds(1))
        assertEquals(workspaceForNewWindow(of: TestApp.shared), b)
        #expect(nativeFocusJump == nil)
    }
}
