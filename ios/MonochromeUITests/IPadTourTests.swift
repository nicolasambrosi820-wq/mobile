import UIKit
import XCTest

/// Screenshot tour driven by launch arguments (no fragile taps).
@MainActor
final class IPadTourTests: XCTestCase {
    private var dir: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHOT_DIR"] ?? NSTemporaryDirectory(), isDirectory: true)
    }

    override func setUp() { continueAfterFailure = true }

    private func shot(_ name: String, wait: Double) {
        Thread.sleep(forTimeInterval: wait)
        let o = XCUIDevice.shared.orientation
        let tag = (o == .landscapeLeft || o == .landscapeRight) ? "_L" : ""
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: dir.appending(path: "\(name)\(tag).png"))
    }

    private func launch(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = args
        app.launch()
        return app
    }

    func testTour() {
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        XCUIDevice.shared.orientation = .portrait

        var app = launch(["-MonoDemoPlay", "daft punk one more time", "-MonoDemoExpand", "-MonoDemoSpectrum"])
        shot("01_player", wait: 14)
        if pad {
            XCUIDevice.shared.orientation = .landscapeLeft
            shot("02_player", wait: 5)
            XCUIDevice.shared.orientation = .portrait
        }
        app.terminate()

        app = launch(["-MonoDemoPlay", "daft punk", "-MonoDemoRoute", "wrapped"])
        shot("03_wrapped", wait: 12)
        app.terminate()

        app = launch(["-MonoDemoPlay", "pink floyd", "-MonoDemoRoute", "library"])
        if pad { XCUIDevice.shared.orientation = .landscapeLeft }
        shot("04_home_libreria", wait: 12)
        XCUIDevice.shared.orientation = .portrait
        app.terminate()

        app = launch(["-MonoDemoRoute", "hifi"])
        shot("05_impostazioni", wait: 6)
        app.terminate()
    }
}
