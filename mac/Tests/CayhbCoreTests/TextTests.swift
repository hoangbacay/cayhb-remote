import Foundation
import XCTest
@testable import CayhbCore

final class TextTests: XCTestCase {
    private func pieces(_ text: String) -> [String] { keystrokes(text).map { String(decoding: $0, as: UTF16.self) } }

    func testOneKeystrokeForEachCharacter() {
        XCTAssertEqual(pieces("Tiếng Việt"), ["T", "i", "ế", "n", "g", " ", "V", "i", "ệ", "t"])
        XCTAssertEqual(pieces("👨‍👩‍👧‍👦🇻🇳👍🏽1️⃣"), ["👨‍👩‍👧‍👦", "🇻🇳", "👍🏽", "1️⃣"])
        XCTAssertEqual(pieces(""), [])
    }

    func testLooseMarksBecomeWholeLetters() {
        XCTAssertEqual(keystrokes("Việt".decomposedStringWithCanonicalMapping), keystrokes("Việt"))
        XCTAssertEqual(keystrokes("ệ".decomposedStringWithCanonicalMapping), [[0x1EC7]])
    }

    func testAKeystrokeCarriesAtMostTwentyUnits() {
        let long = "e" + String(repeating: "\u{0301}\u{0302}", count: 40) + "👨🏽‍❤️‍💋‍👨🏿" + "a" + String(repeating: "\u{E0067}", count: 15)
        let parts = keystrokes(long)
        XCTAssertTrue(parts.allSatisfy { !$0.isEmpty && $0.count <= 20 })
        XCTAssertEqual(String(decoding: parts.joined(), as: UTF16.self), long.precomposedStringWithCanonicalMapping)
        XCTAssertTrue(parts.allSatisfy { !UTF16.isTrailSurrogate($0[0]) }, "an emoji was cut in half")
    }

    func testALongTextTakesFewKeystrokes() {
        XCTAssertEqual(pieces(String(repeating: "ệ", count: 40)).count, 40)
        XCTAssertEqual(pieces(String(repeating: "ệ", count: 41)).map(\.count), [20, 20, 1])
        let long = String(repeating: "Tiếng Việt 👨‍👩‍👧‍👦 ", count: 12)
        let parts = pieces(long)
        XCTAssertTrue(parts.allSatisfy { $0.utf16.count <= 20 })
        XCTAssertEqual(parts.flatMap(Array.init), Array(long), "a character was cut")
    }

    func testPictureInStartCodeForm() {
        let sps = Data([0x67, 1, 2]), pps = Data([0x68, 3])
        let avcc = Data([0, 0, 0, 2, 0x65, 9, 0, 0, 0, 3, 0x41, 8, 7])
        let start = Data([0, 0, 0, 1])
        XCTAssertEqual(annexB(avcc, before: [sps, pps]), start + sps + start + pps + start + Data([0x65, 9]) + start + Data([0x41, 8, 7]))
        XCTAssertEqual(annexB(avcc, before: []), start + Data([0x65, 9]) + start + Data([0x41, 8, 7]))
        // A slice of a bigger buffer has other indices.
        XCTAssertEqual(annexB((Data([9, 9]) + avcc).dropFirst(2), before: []), annexB(avcc, before: []))
        for bad in [Data(), Data([0, 0, 0]), Data([0, 0, 0, 5, 1]), Data([0, 0, 0, 0, 0, 0, 0, 1, 0x41]), Data([255, 255, 255, 255, 1])] {
            XCTAssertNil(annexB(bad, before: []))
        }
    }
}
