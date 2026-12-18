import XCTest

@MainActor
final class IPadTourTests: XCTestCase {
    private let app = XCUIApplication()
    private var dir: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHOT_DIR"] ?? NSTemporaryDirectory(), isDirectory: true)
    }

    override func setUp() {
        continueAfterFailure = true
    }

    private func shot(_ name: String, wait: Double = 2) {
        Thread.sleep(forTimeInterval: wait)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: dir.appending(path: "\(name).png"))
    }

    private func tapIfExists(_ e: XCUIElement, timeout: Double = 8) -> Bool {
        guard e.waitForExistence(timeout: timeout) else { return false }
        e.tap()
        return true
    }

    func testIPadTour() {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        shot("01_home_verticale", wait: 6)

        XCUIDevice.shared.orientation = .landscapeLeft
        shot("02_home_orizzontale", wait: 4)

        _ = tapIfExists(app.buttons["Library"].firstMatch)
        shot("03_libreria_orizzontale", wait: 3)

        _ = tapIfExists(app.buttons["Search"].firstMatch)
        let field = app.searchFields.firstMatch.exists ? app.searchFields.firstMatch : app.textFields.firstMatch
        if field.waitForExistence(timeout: 8) {
            field.tap()
            field.typeText("daft punk\n")
        }
        _ = app.staticTexts["Top result"].waitForExistence(timeout: 15)
        shot("04_ricerca_orizzontale", wait: 3)

        _ = tapIfExists(app.staticTexts["One More Time"].firstMatch, timeout: 10)
        Thread.sleep(forTimeInterval: 8)
        let mini = app.descendants(matching: .any)["accessoryPlayer"].firstMatch
        if !tapIfExists(mini, timeout: 10) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
        }
        shot("05_player_orizzontale_testo", wait: 8)

        _ = tapIfExists(app.buttons["list.bullet"].firstMatch, timeout: 4)
        shot("06_player_orizzontale_coda", wait: 3)
        _ = tapIfExists(app.buttons["quote.bubble"].firstMatch, timeout: 4)

        XCUIDevice.shared.orientation = .portrait
        shot("07_player_verticale", wait: 4)
    }
}
