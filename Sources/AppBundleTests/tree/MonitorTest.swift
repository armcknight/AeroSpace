@testable import AppBundle
import AppKit
import Testing

@MainActor
@Suite(.serializedGlobally)
struct MonitorTest {
    @Test func testSameMonitorsAreNotChanged() {
        let builtIn = TestMonitorInfo(name: "Built-in Retina Display", width: 1512, height: 982)
        #expect(!monitorInfosChanged(cached: [builtIn], actual: [builtIn]))
    }

    @Test func testDisplayReplacedAtSameTopLeftCornerIsChanged() {
        // Clamshell mode: the external display takes the place of the built-in one at (0, 0)
        let builtIn = TestMonitorInfo(name: "Built-in Retina Display", width: 1512, height: 982)
        let external = TestMonitorInfo(name: "Thunderbolt Display", width: 2560, height: 1440)
        #expect(monitorInfosChanged(cached: [builtIn], actual: [external]))
    }

    @Test func testVisibleRectChangeIsChanged() {
        let withDock = TestMonitorInfo(name: "Thunderbolt Display", width: 2560, height: 1440, visibleHeight: 1350)
        let withoutDock = TestMonitorInfo(name: "Thunderbolt Display", width: 2560, height: 1440, visibleHeight: 1410)
        #expect(monitorInfosChanged(cached: [withDock], actual: [withoutDock]))
    }

    @Test func testNewTopLeftCornerIsChanged() {
        let a = TestMonitorInfo(name: "A", width: 1920, height: 1080)
        let b = TestMonitorInfo(name: "B", topLeftX: 1920, width: 1920, height: 1080)
        #expect(monitorInfosChanged(cached: [a], actual: [b]))
    }
}

private struct TestMonitorInfo: MonitorInfo {
    let monitorAppKitNsScreenScreensId = 1
    let name: String
    let rect: Rect
    let visibleRect: Rect
    let isMain = true
    var width: CGFloat { rect.width }
    var height: CGFloat { rect.height }

    init(name: String, topLeftX: CGFloat = 0, width: CGFloat, height: CGFloat, visibleHeight: CGFloat? = nil) {
        self.name = name
        self.rect = Rect(topLeftX: topLeftX, topLeftY: 0, width: width, height: height)
        self.visibleRect = Rect(topLeftX: topLeftX, topLeftY: 30, width: width, height: visibleHeight ?? height - 30)
    }
}
