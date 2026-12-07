@testable import AppBundle
import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct PersistedLayoutTest {
    init() { setUpWorkspacesForTests() }

    @Test func testRestoreAfterJsonRoundTrip() async throws {
        let workspace = Workspace.get(byName: "a")
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TilingContainer(parent: $0, adaptiveWeight: 1, .v, .accordion, index: INDEX_BIND_LAST).apply {
                TestWindow.new(id: 2, parent: $0)
                TestWindow.new(id: 3, parent: $0)
            }
            TestWindow.new(id: 4, parent: $0)
        }
        let accordion = workspace.rootTilingContainer.children[1]
        accordion.children[0].markAsMostRecentChild() // window 2 is in front, not the last child

        let layout = try roundTrip(freeze(focusedWorkspace: "a"))

        // As at startup: all windows on one workspace, in one row
        let other = Workspace.get(byName: "b")
        for window in workspace.allLeafWindowsRecursive {
            window.bind(to: other.rootTilingContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        }
        assertEquals(workspace.rootTilingContainer.allLeafWindowsRecursive.count, 0)

        #expect(try await restore(layout))
        assertEquals(
            workspace.rootTilingContainer.layoutDescription,
            .h_tiles([.window(1), .v_accordion([.window(2), .window(3)]), .window(4)]),
        )
        assertEquals((workspace.rootTilingContainer.children[1].mostRecentChild as? Window)?.windowId, 2)
        assertEquals(other.rootTilingContainer.allLeafWindowsRecursive.count, 0)
    }

    @Test func testWindowsThatNoLongerExistAreSkipped() async throws {
        let workspace = Workspace.get(byName: "a")
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TilingContainer(parent: $0, adaptiveWeight: 1, .v, .accordion, index: INDEX_BIND_LAST).apply {
                TestWindow.new(id: 2, parent: $0)
            }
            TestWindow.new(id: 3, parent: $0)
        }
        let layout = try roundTrip(freeze(focusedWorkspace: "a"))

        // Window 2 was closed while AeroSpace wasn't running, so its accordion goes away too
        workspace.rootTilingContainer.children[1].unbindFromParent()
        let other = Workspace.get(byName: "b")
        for window in workspace.allLeafWindowsRecursive {
            window.bind(to: other.rootTilingContainer, adaptiveWeight: 1, index: 0)
        }

        #expect(try await restore(layout))
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(3)]))
    }

    @Test func testNothingToRestoreWhenNoWindowExists() async throws {
        let workspace = Workspace.get(byName: "a")
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let layout = try roundTrip(freeze(focusedWorkspace: "a"))
        workspace.rootTilingContainer.children[0].unbindFromParent()

        #expect(try await !restore(layout))
    }

    private func freeze(focusedWorkspace: String) -> PersistedLayout {
        PersistedLayout(monitors: Monitor.all.map(FrozenMonitor.init), focusedWorkspace: focusedWorkspace)
    }

    private func roundTrip(_ layout: PersistedLayout) throws -> PersistedLayout {
        try JSONDecoder().decode(PersistedLayout.self, from: JSONEncoder().encode(layout))
    }
}
