@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct StaggeredAccordionTest {
    init() { setUpWorkspacesForTests() }

    /// The windows are a circular list: the focused window is in front (the
    /// last slot), and the windows after it in the tree follow it from the back
    @Test func testDiagonalRotatesFocusedWindowToFront() async throws {
        config.accordionStagger = .diagonal
        config.accordionPadding = 30
        let workspace = globalFocus.workspace
        let root = workspace.rootTilingContainer
        root.layout = .accordion
        let window1 = TestWindow.new(id: 1, parent: root)
        let window2 = TestWindow.new(id: 2, parent: root)
        let window3 = TestWindow.new(id: 3, parent: root)

        _ = window2.focusWindow()
        try await workspace.layoutWorkspace()
        let origin = try #require(root.lastAppliedLayoutPhysicalRect).topLeftCorner
        func offset(_ window: Window) throws -> Point {
            let rect = try #require(window.lastAppliedLayoutPhysicalRect)
            return Point(x: rect.topLeftX - origin.x, y: rect.topLeftY - origin.y)
        }
        assertEquals(try offset(window3), Point(x: 0, y: 0))
        assertEquals(try offset(window1), Point(x: 30, y: 30))
        assertEquals(try offset(window2), Point(x: 60, y: 60))

        _ = window3.focusWindow()
        try await workspace.layoutWorkspace()
        assertEquals(try offset(window1), Point(x: 0, y: 0))
        assertEquals(try offset(window2), Point(x: 30, y: 30))
        assertEquals(try offset(window3), Point(x: 60, y: 60))
    }

    @Test func testAllOffsetsAlongOrientationOnly() async throws {
        config.accordionStagger = .all
        config.accordionPadding = 30
        let workspace = globalFocus.workspace
        let root = workspace.rootTilingContainer
        root.layout = .accordion
        let window1 = TestWindow.new(id: 1, parent: root)
        let window2 = TestWindow.new(id: 2, parent: root)

        _ = window1.focusWindow()
        try await workspace.layoutWorkspace()
        let rootRect = try #require(root.lastAppliedLayoutPhysicalRect)
        let rect1 = try #require(window1.lastAppliedLayoutPhysicalRect)
        let rect2 = try #require(window2.lastAppliedLayoutPhysicalRect)
        assertEquals(rect2.topLeftCorner, rootRect.topLeftCorner)
        assertEquals(rect1.topLeftCorner, rootRect.topLeftCorner + Point(x: 30, y: 0))
        assertEquals(rect1.height, rootRect.height)
        assertEquals(rect1.width, rect2.width)
    }

    /// Dragging a window of one cascade onto another cascade swaps the cascades
    @Test func testMouseSwapMovesWholeAccordions() {
        config.accordionStagger = .diagonal
        let root = globalFocus.workspace.rootTilingContainer
        let a = TilingContainer.newVTiles(parent: root, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        a.layout = .accordion
        let window1 = TestWindow.new(id: 1, parent: a)
        TestWindow.new(id: 2, parent: a)
        let b = TilingContainer.newVTiles(parent: root, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        b.layout = .accordion
        let window3 = TestWindow.new(id: 3, parent: b)
        TestWindow.new(id: 4, parent: b)
        let window5 = TestWindow.new(id: 5, parent: root)

        let (node, target) = mouseSwapNodes(window1, window3)
        swapNodes(mruDominant: node, target)
        assertEquals(root.layoutDescription, .h_tiles([
            .v_accordion([.window(3), .window(4)]),
            .v_accordion([.window(1), .window(2)]),
            .window(5),
        ]))

        // A window that isn't in an accordion swaps with the whole cascade
        let (node2, target2) = mouseSwapNodes(window1, window5)
        swapNodes(mruDominant: node2, target2)
        assertEquals(root.layoutDescription, .h_tiles([
            .v_accordion([.window(3), .window(4)]),
            .window(5),
            .v_accordion([.window(1), .window(2)]),
        ]))
    }

    @Test func testMouseSwapWithoutStaggerSwapsWindows() {
        config.accordionStagger = .neighbors
        let root = globalFocus.workspace.rootTilingContainer
        let a = TilingContainer.newVTiles(parent: root, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        a.layout = .accordion
        let window1 = TestWindow.new(id: 1, parent: a)
        let window2 = TestWindow.new(id: 2, parent: root)

        let (node, target) = mouseSwapNodes(window1, window2)
        assertEquals(node === window1, true)
        assertEquals(target === window2, true)
    }
}
