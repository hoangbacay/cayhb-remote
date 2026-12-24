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
        guard !element.waitForExistence(timeout: 30) else { return }
        mac("shot khong-thay")
        mac("say \(safari.debugDescription)")
        XCTFail("not there: \(element)", file: file, line: line)
    }

    private func until(_ what: String, _ check: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<100 {
            if check() { return }
            usleep(100_000)
        }
        mac("shot \(what.replacingOccurrences(of: " ", with: "-"))")
        XCTFail("never happened: \(what)", file: file, line: line)
    }

    /// Taps the keys for these characters. `<` is the key that deletes.
    private func type(_ keys: String) {
        for key in keys {
            switch key {
            case " ": keyboard.keys["space"].tap()
            case "<": keyboard.keys["delete"].tap()
            case _ where key.isUppercase:
                keyboard.buttons["shift"].tap()
                keyboard.keys[String(key)].tap()
            case _ where key.isLetter: keyboard.keys[String(key)].tap()
            default:
                if !keyboard.keys[String(key)].exists { keyboard.keys["more"].tap() }
                keyboard.keys[String(key)].tap()
            }
        }
    }

    /// Enters the code of the Mac. Returns the six digits for its owner.
    private func enterCode() -> String {
        let code = page.textFields["Mã 10 số"]
        see(code)
        code.tap()
        type(mac("code"))
        page.buttons["Tiếp tục"].tap()
        let digits = page.staticTexts.matching(NSPredicate(format: "label MATCHES '[0-9]{3} [0-9]{3}'")).firstMatch
        see(digits)
        return digits.label
    }

    /// Counts the pixels on this screen that have the colours of the patches on the Mac's screen.
    private func patches() -> [Int] {
        let (width, height) = (390, 844)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes {
            let context = CGContext(
                data: $0.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(XCUIScreen.main.screenshot().image.cgImage!, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return [[208, 32, 32], [32, 160, 32], [32, 64, 208]].map { color in
            stride(from: 0, to: pixels.count, by: 4).filter { i in (0..<3).allSatisfy { abs(Int(pixels[i + $0]) - color[$0]) < 40 } }.count
        }
    }

    func test1IsLetInForOnce() {
        safari.open(URL(string: "https://localhost:8443")!)
        mac("menu Bật điều khiển từ xa")
        mac("once \(enterCode())")
        see(field)
        until("the picture of the Mac", { patches().allSatisfy { $0 > 40 } })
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

    func test3TypesVietnamese() {
        mac("clear")
        field.tap()
        see(keyboard)
        let introduction = safari.buttons["Continue"]
        if introduction.exists { introduction.tap() }
        mac("shot ban-phim")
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

    func test4CorrectsFinishedWords() {
        mac("clear")
        type("vieet <j ")
        type("nam <<f ")
        type("tieengs< tieengs ")
        type("ddaau <<ddaays ")
        type("hai  ")
        until("the same text on both", { mac("text") == field.value as? String })
        mac("say \(mac("text"))")
    }

    func test5LiesSideways() {
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        mac("shot ngang")
        type("ddungs ")
        until("the same text on both", { mac("text") == field.value as? String })
        mac("shot ngang-ban-phim")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        until("the picture of the Mac", { patches().allSatisfy { $0 > 40 } })
        mac("shot doc")
    }

    func test6GoesAwayAndComesBack() {
        mac("clear")
        keyboard.buttons["send"].tap()
        mac("clear")
        type("mootj hai")
        XCUIDevice.shared.press(.home)
        until("the last word on the Mac", { mac("text") == "một hai" })
        sleep(4)
        safari.activate()
        until("the picture of the Mac", { patches().allSatisfy { $0 > 40 } })
        field.tap()
        type(" ba ")
        until("the text goes on", { mac("text") == "một hai ba " })
        mac("shot quay-lai")
    }

    func test7IsRememberedByFaceID() {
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

    func test8StopOnTheMac() {
        mac("press Dừng")
        see(page.staticTexts["MacBook đang tắt truy cập từ xa"])
        mac("shot dung")
    }
}
