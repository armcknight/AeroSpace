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
}
