import XCTest

/// A person with an iPhone, in its real Safari and on its real keyboard. `iphone.mjs` runs the real app
/// on the Mac and answers what happens there, one line for one line. The tests go on from each other.
final class Phone: XCTestCase {
    private let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
    private var page: XCUIElement { safari.webViews.firstMatch }
    private var field: XCUIElement { page.textFields["Gõ chữ"] }
    private var keyboard: XCUIElement { safari.keyboards.firstMatch }

    override func setUp() {
        continueAfterFailure = false
        safari.activate()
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

    private func see(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        guard !element.waitForExistence(timeout: 60) else { return }
        mac("shot khong-thay")
        mac("say \(safari.debugDescription)")
        XCTFail("not there: \(element)", file: file, line: line)
    }

    private func until(_ what: String, _ check: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let end = Date() + 60
        repeat {
            if check() { return }
            usleep(100_000)
        } while Date() < end
        mac("shot \(what.replacingOccurrences(of: " ", with: "-"))")
        mac("say never happened: \(what), Mac “\(mac("text"))”, phone “\(field.exists ? field.value ?? "" : "")”")
        XCTFail("never happened: \(what)", file: file, line: line)
    }

    /// The keys that have a word on them have it in the language of the keyboard.
    private func key(_ names: String...) -> XCUIElement {
        let named = NSPredicate(format: "identifier IN %@ OR label IN %@", names as NSArray, names as NSArray)
        return keyboard.descendants(matching: .any).matching(named).firstMatch
    }
    private var send: XCUIElement { key("Send", "send", "Gửi", "gửi", "Return", "return") }

    /// Taps the keys for these characters. `<` is the key that deletes.
    private func type(_ keys: String) {
        for character in keys {
            switch character {
            case " ": key("space", "dấu cách", "Dấu cách").tap()
            case "<": key("delete", "Delete", "xóa", "Xóa", "xoá", "Xoá").tap()
            case _ where character.isUppercase:
                key("shift", "Shift").tap()
                keyboard.keys[String(character)].tap()
            case _ where character.isLetter: keyboard.keys[String(character)].tap()
            default:
                if !keyboard.keys[String(character)].exists { key("more", "numbers", "số").tap() }
                keyboard.keys[String(character)].tap()
            }
        }
    }

    /// Starts anew on the phone and on the Mac.
    private func empty() {
        if !keyboard.exists { field.tap() }
        see(keyboard)
        mac("clear")
        send.tap()
        until("Return on the Mac", { mac("text").hasSuffix("\n") })
        mac("clear")
        until("nothing on the Mac", { mac("text").isEmpty })
    }

    /// Enters the code of the Mac. Returns the six digits for its owner.
    private func enterCode() -> String {
        let field = page.textFields["Mã 10 số"]
        see(field)
        let code = mac("code")
        XCTAssertEqual(code.count, 10, "the Mac shows no code")
        field.tap()
        type(code)
        page.buttons["Tiếp tục"].tap()
        let digits = page.staticTexts.matching(NSPredicate(format: "label MATCHES '[0-9]{3} [0-9]{3}'")).firstMatch
        see(digits)
        return digits.label
    }

    /// How much of the screen has the three colours of the window on the Mac.
    private var patches: [Int] {
        let found = mac("picture").split(separator: " ").compactMap { Int($0) }
        return found.count == 3 ? found : [0, 0, 0]
    }
    private func seesTheMac() { until("the picture of the Mac", { patches.allSatisfy { $0 > 40 } }) }

    func test1IsLetInForOnce() {
        safari.open(URL(string: "https://localhost:8443")!)
        mac("menu Bật điều khiển từ xa")
        mac("once \(enterCode())")
        see(field)
        seesTheMac()
        mac("shot thay-mac")
    }

    func test2FingersMoveThePointerAndClick() {
        mac("finder")
        until("the field is behind", { mac("active") == "false" })
        let glass = page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
        var away = 1.0
        for _ in 0..<20 {
            let way = mac("way").split(separator: " ").compactMap { Double($0) }
            away = hypot(way[0], way[1])
            if away < 0.03 { break }
            // As a person does it: look where the pointer is, move on, look again.
            let (dx, dy) = (way[0] * page.frame.width, way[1] * page.frame.width * 9 / 16)
            let least = max(1, 14 / hypot(dx, dy)) // the first 8 only wake the page up
            glass.press(forDuration: 0, thenDragTo: glass.withOffset(CGVector(dx: dx * least, dy: dy * least)))
        }
        mac("shot ngon-tay")
        XCTAssertLessThan(away, 0.03)
        glass.tap()
        until("the field is in front", { mac("active") == "true" })
    }

    func test3TwoFingersZoomThePictureAndNotThePage() {
        let (place, before) = (field.frame, patches)
        mac("say \(page.debugDescription)")
        page.pinch(withScale: 2, velocity: 2)
        mac("shot phong-to")
        until("the picture is larger", { patches[1] > before[1] * 2 })
        XCTAssertEqual(field.frame, place)
        page.pinch(withScale: 0.3, velocity: -2)
        until("the picture is as before", { abs(patches[1] - before[1]) < 60 })
        XCTAssertEqual(field.frame, place)
    }

    func test4TypesVietnamese() {
        mac("clear")
        field.tap()
        see(keyboard)
        let introduction = safari.buttons["Continue"]
        if introduction.exists { introduction.tap() }
        mac("shot ban-phim")
        mac("say \(keyboard.debugDescription)")
        var want = ""
        for number in [0, 14, 29] {
            let sentence = mac("sentence \(number)") + " "
            type(mac("telex \(sentence)"))
            want += sentence
            mac("say phone “\(field.value ?? "")”, Mac “\(mac("text"))”")
        }
        until("the sentences on the Mac", { mac("text") == want })
        mac("shot tieng-viet")
    }

    func test5CorrectsFinishedWords() {
        empty()
        type("vieet <j ")
        type("nam <<f ")
        type("tieengs< tieengs ")
        type("ddaau <<ddaays ")
        type("hai  ")
        until("the same text on both", { mac("text") == field.value as? String })
        mac("say \(mac("text"))")
    }

    func test6LiesSideways() {
        empty()
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        mac("shot ngang")
        type("ddungs ")
        until("the same text on both", { mac("text") == field.value as? String })
        mac("shot ngang-ban-phim")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        seesTheMac()
        mac("shot doc")
    }

    func test7GoesAwayAndComesBack() {
        empty()
        type("mootj hai")
        XCUIDevice.shared.press(.home)
        until("the last word on the Mac", { mac("text") == "một hai" })
        sleep(4)
        safari.activate()
        seesTheMac()
        field.tap()
        type(" ba ")
        until("the text goes on", { mac("text") == "một hai ba " })
        mac("shot quay-lai")
    }

    func test8IsRememberedByFaceID() {
        page.buttons["Thoát"].tap()
        mac("keep \(enterCode())")
        let make = page.buttons["Tạo khóa Face ID"]
        see(make)
        make.tap()
        sleep(3)
        mac("shot tao-khoa")
        mac("say \(safari.debugDescription)")
        mac("say \(XCUIApplication(bundleIdentifier: "com.apple.springboard").debugDescription)")
        let go = safari.buttons["Continue"]
        if go.exists { go.tap() }
        sleep(2)
        mac("face")
        see(field)
        mac("shot nho")

        safari.terminate()
        safari.open(URL(string: "https://localhost:8443")!)
        let login = page.buttons["Vào bằng Face ID"]
        see(login)
        login.tap()
        sleep(3)
        mac("shot quet-mat")
        mac("face")
        see(field)
    }

    func test9StopOnTheMac() {
        mac("press Dừng")
        see(page.staticTexts["MacBook đang tắt truy cập từ xa"])
        mac("shot dung")
    }
}
