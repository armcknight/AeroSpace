@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct ResizeByAnotherAppTest {
    init() { setUpWorkspacesForTests() }

    @Test func testResizeChangesTheWeightsOfTheNeighbors() {
        let root = Workspace.get(byName: name).rootTilingContainer
        let window1 = TestWindow.new(id: 1, parent: root, adaptiveWeight: 500)
        let window2 = TestWindow.new(id: 2, parent: root, adaptiveWeight: 500)

        // Another app makes window 1 200 points wider, to the right
        resizeTilingWindow(
            window1,
            from: Rect(topLeftX: 0, topLeftY: 0, width: 500, height: 800),
            to: Rect(topLeftX: 0, topLeftY: 0, width: 700, height: 800),
        )
        assertEquals(window1.getWeight(.h), 700)
        assertEquals(window2.getWeight(.h), 300)
    }

    @Test func testOnlyTilingWindowsThatAeroSpaceLaidOutWhenTheOptionIsOn() {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        window.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 0, topLeftY: 0, width: 500, height: 800)
        assertEquals(isResizedByAnotherApp(window), false) // The option is off by default

        config.acceptResizesFromOtherApps = true
        assertEquals(isResizedByAnotherApp(window), true)

        // The app adjusts the frame that AeroSpace just set
        window.lastAxFrameSetTime = .now
        assertEquals(isResizedByAnotherApp(window), false)
        window.lastAxFrameSetTime = .now - .seconds(1)
        assertEquals(isResizedByAnotherApp(window), true)

        window.bindAsFloatingWindow(to: workspace)
        assertEquals(isResizedByAnotherApp(window), false)
    }
}
