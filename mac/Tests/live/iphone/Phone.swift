import XCTest

/// The fingers on a pretend iPhone: its real Safari and its real keyboards. The Mac behind the page is
/// the stand-in that `iphone.mjs` starts. It answers one line for one line.
final class Phone: XCTestCase {
    private let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
    private var page: XCUIElement { safari.webViews.firstMatch }
    private var field: XCUIElement { page.textFields["Gõ chữ"] }

    override func setUp() {
        continueAfterFailure = false
    }

    @discardableResult private func mac(_ question: String) -> String {
        var input: InputStream?
        var output: OutputStream?
        Stream.getStreamsToHost(withName: "127.0.0.1", port: 8788, inputStream: &input, outputStream: &output)
        guard let input, let output else { return "" }
        input.open()
        output.open()
        defer {
            input.close()
            output.close()
        }
        let line = Array((question.replacingOccurrences(of: "\n", with: "\\n") + "\n").utf8)
        output.write(line, maxLength: line.count)
        var answer = Data()
        var part = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = input.read(&part, maxLength: part.count)
            guard n > 0 else { break }
            answer.append(part, count: n)
        }
        return String(decoding: answer, as: UTF8.self)
    }

    /// Taps the keys one after another: `<` is the key that deletes, `>` is Return.
    private func type(_ keys: String) {
        let board = safari.keyboards.firstMatch
        for key in keys {
            switch key {
            case " ": board.keys["space"].tap()
            case "<": board.keys["delete"].tap()
            case ">": board.buttons["send"].tap()
            case _ where key.isUppercase:
                board.buttons["shift"].tap()
                board.keys[String(key)].tap()
            default: board.keys[String(key)].tap()
            }
            mac("say after \(key): phone “\(field.value ?? "")”, Mac “\(mac("text"))”")
        }
    }

    func test1LetsItselfIn() {
        safari.open(URL(string: "https://localhost:8443")!)
        let code = page.textFields["Mã 10 số"]
        if !code.waitForExistence(timeout: 90) { mac("say \(safari.debugDescription)") }
        mac("shot cua")
        code.tap()
        mac("say \(safari.keyboards.firstMatch.debugDescription)")
        mac("shot nhap-ma")
        for digit in mac("code") { safari.keyboards.keys[String(digit)].tap() }
        page.buttons["Tiếp tục"].tap()
        let digits = page.staticTexts.matching(NSPredicate(format: "label MATCHES '[0-9]{3} [0-9]{3}'")).firstMatch
        if !digits.waitForExistence(timeout: 30) { mac("say \(page.debugDescription)") }
        mac("shot sau-so")
        mac("answer \(digits.label)")
        XCTAssertTrue(field.waitForExistence(timeout: 30))
        mac("shot trong-phien")
    }

    func test2TypesVietnamese() {
        field.tap()
        XCTAssertTrue(safari.keyboards.firstMatch.waitForExistence(timeout: 20))
        mac("shot ban-phim")
        mac("say \(safari.keyboards.firstMatch.debugDescription)")
        let more = safari.buttons["Continue"]
        if more.exists { more.tap() } // the keyboard introduces itself
        type("tieengs Vieetj ")
        mac("shot tieng-viet")
        XCTAssertEqual(mac("text"), "tiếng Việt ")
        type(">")
        XCTAssertEqual(mac("lines"), "tiếng Việt ")
    }

    func test3CorrectsAFinishedWord() {
        type("vieet < ")
        type("nam<<f ")
        type("tieengs< tieengs ")
        type("ddaau <<ddaay ")
        XCTAssertEqual(mac("text"), field.value as? String)
        type(">")
    }

    func test4Fingers() {
        safari.toolbars.buttons["Done"].firstMatch.exists ? safari.toolbars.buttons["Done"].firstMatch.tap() : ()
        mac("kinds")
        let glass = page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        glass.press(forDuration: 0, thenDragTo: page.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.4)))
        mac("say drag: \(mac("kinds"))")
        glass.tap()
        mac("say tap: \(mac("kinds"))")
        glass.press(forDuration: 0.8, thenDragTo: page.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.4)))
        mac("say hold and drag: \(mac("kinds"))")
        page.twoFingerTap()
        mac("say two fingers: \(mac("kinds"))")
        page.pinch(withScale: 2, velocity: 1)
        mac("say pinch: \(mac("kinds"))")
        mac("shot chum")
    }

    func test5LiesSideways() {
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(3)
        mac("shot ngang")
        field.tap()
        sleep(2)
        mac("shot ngang-ban-phim")
        type("ddungs ")
        XCTAssertEqual(mac("text"), "đúng ")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        mac("shot doc")
    }

    func test6GoesAwayAndComesBack() {
        type("mootj hai")
        XCUIDevice.shared.press(.home)
        sleep(5)
        mac("say away: \(mac("text"))")
        safari.activate()
        sleep(3)
        mac("shot quay-lai")
        field.tap()
        type(" ba ")
        XCTAssertEqual(mac("text"), "đúng một hai ba ")
    }

    func test7IsRemembered() {
        page.buttons["Thoát"].tap()
        sleep(3)
        mac("shot thoat")
        mac("again")
        mac("say \(page.debugDescription)")
        let code = page.textFields["Mã 10 số"]
        XCTAssertTrue(code.waitForExistence(timeout: 30))
        code.tap()
        for digit in mac("code") { safari.keyboards.keys[String(digit)].tap() }
        page.buttons["Tiếp tục"].tap()
        let digits = page.staticTexts.matching(NSPredicate(format: "label MATCHES '[0-9]{3} [0-9]{3}'")).firstMatch
        XCTAssertTrue(digits.waitForExistence(timeout: 30))
        mac("keep \(digits.label)")
        let make = page.buttons["Tạo khóa Face ID"]
        XCTAssertTrue(make.waitForExistence(timeout: 30))
        make.tap()
        sleep(4)
        mac("shot tao-khoa")
        mac("say \(safari.debugDescription)")
        mac("say \(XCUIApplication(bundleIdentifier: "com.apple.springboard").debugDescription)")
        let go = safari.buttons["Continue"]
        if go.exists { go.tap() }
        sleep(3)
        mac("shot tao-khoa-2")
        mac("face")
        sleep(4)
        mac("shot tao-khoa-3")
        mac("say \(page.debugDescription)")
    }
}
