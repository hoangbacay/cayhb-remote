import XCTest
@testable import CayhbCore

final class DeviceTests: XCTestCase {
    private let phone = Device(id: "d1", name: "iPhone “của” tôi", keyId: Data([1]), key: Data([2, 0xff]), cookieHash: Data(count: 32), added: 1_800_000_000)

    func testTheListSurvivesTheDisk() throws {
        XCTAssertEqual(try Device.list(Device.file([phone])), [phone])
        XCTAssertEqual(try Device.list(Device.file([])), [])
    }

    /// Starting with an empty list would silently forget every device.
    func testADamagedListIsRefused() {
        let whole = String(decoding: Device.file([phone]), as: UTF8.self)
        for text in [
            "", "[", "{}", "[{}]", String(whole.dropLast(5)),
            whole.replacingOccurrences(of: "\"d1\"", with: "\"\""),
            whole.replacingOccurrences(of: "\"Ag==\"", with: "\"\"").replacingOccurrences(of: "\"Av8=\"", with: "\"\""),
            whole.replacingOccurrences(of: phone.cookieHash.base64EncodedString(), with: "AAAA"),
            whole.replacingOccurrences(of: "iPhone", with: "iPhone\\n"),
            whole.replacingOccurrences(of: "iPhone", with: String(repeating: "i", count: 41)),
        ] {
            XCTAssertThrowsError(try Device.list(Data(text.utf8)), text)
        }
        XCTAssertThrowsError(try Device.list(Device.file([phone, phone])), "twice the same")
        XCTAssertThrowsError(try Device.list(Device.file((0..<21).map { var d = phone; d.id = "\($0)"; return d })), "more than it takes")
    }
}
