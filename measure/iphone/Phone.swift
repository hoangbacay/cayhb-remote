import XCTest

/// Throwaway: how does the keyboard of an iPhone behave when a field starts to hide what is typed?
final class Phone: XCTestCase {
    private let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
    private var keyboard: XCUIElement { safari.keyboards.firstMatch }
    private func ask(_ path: String) -> String {
        let done = expectation(description: path)
        var answer = ""
        URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:9000/\(path)")!) { data, _, _ in
            answer = String(decoding: data ?? Data(), as: UTF8.self)
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 60)
        return answer
    }
    private func type(_ keys: String) {
        for c in keys {
            let name = c == " " ? ["space", "dấu cách", "Dấu cách"] : [String(c)]
            let key = keyboard.descendants(matching: .any).matching(NSPredicate(format: "identifier IN %@ OR label IN %@", name, name)).firstMatch
            guard key.waitForExistence(timeout: 5) else { print("NO KEY \(c)"); return }
            key.tap()
        }
    }
    private func send() {
        let names = ["Send", "send", "Gửi", "gửi", "Return", "return", "Go", "go", "Đi", "đi", "nhập", "Nhập"]
        let key = keyboard.descendants(matching: .any).matching(NSPredicate(format: "identifier IN %@ OR label IN %@", names, names)).firstMatch
        if key.waitForExistence(timeout: 5) { key.tap() } else { print("NO SEND KEY") }
    }
    private func look(_ name: String) { sleep(2); print("KEYBOARD \(name) \(keyboard.exists)"); _ = ask("shot/\(name)") }

    func testKeyboard() {
        continueAfterFailure = true
        safari.activate()
        for way in ["type", "two"] {
            safari.open(URL(string: "http://localhost:9000/?\(way)")!)
            let field = safari.webViews.firstMatch.textFields["Gõ chữ"]
            XCTAssert(field.waitForExistence(timeout: 90))
            field.tap()
            XCTAssert(keyboard.waitForExistence(timeout: 30))
            let introduction = safari.buttons["Continue"]
            if introduction.exists { introduction.tap() }
            type("vieetj ")
            look("\(way)-1-chu")
            _ = ask("tell/hide"); look("\(way)-2-an")
            type("vieetj"); look("\(way)-3-go-an")
            send(); look("\(way)-4-gui")
            type("abc"); _ = ask("tell/show"); look("\(way)-5-hien")
            type("vieetj "); look("\(way)-6-chu")
            _ = ask("tell/hide"); sleep(1); type("mk"); _ = ask("tell/leave"); look("\(way)-7-roi-trang")
        }
    }
}
