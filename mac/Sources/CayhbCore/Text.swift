import Foundation

private let most = 20 // units in one keystroke, the system cuts off the rest

/// Splits text into what one keystroke each can carry: whole words with the spaces behind them.
/// Letter by letter macOS would correct them, "hom nay" to "Hom nay". And when two keystrokes in a
/// row begin with a space, it looks for a sentence to end with a full stop, and in Safari the next
/// ones overtake. Only what is too long is cut, but between characters as a person sees them.
func keystrokes(_ text: String) -> [[UInt16]] {
    var parts: [[UInt16]] = []
    var rest = text.precomposedStringWithCanonicalMapping[...]
    while !rest.isEmpty {
        let end = rest.drop { $0 != " " }.drop { $0 == " " }.startIndex
        parts += whole(String(rest[..<end])) ?? rest[..<end].flatMap { character in
            whole(String(character)) ?? character.unicodeScalars.map { Array(String($0).utf16) }
        }
        rest = rest[end...]
    }
    return packed(parts)
}

private func whole(_ text: String) -> [[UInt16]]? { text.utf16.count > most ? nil : [Array(text.utf16)] }

/// Puts as many as possible into one keystroke without cutting any of them.
private func packed(_ list: [[UInt16]]) -> [[UInt16]] {
    list.reduce(into: []) { parts, units in
        if let last = parts.last, last.count + units.count <= most {
            parts[parts.count - 1] += units
        } else {
            parts.append(units)
        }
    }
}

/// Turns a picture from the encoder, where every unit has its length in front, into the form with
/// start codes. sets come first; a whole picture needs them. Returns nil if the lengths are wrong.
public func annexB(_ picture: Data, before sets: [Data]) -> Data? {
    let start = Data([0, 0, 0, 1])
    var out = Data(capacity: picture.count + 64)
    for set in sets { out += start + set }
    var rest = picture[...]
    repeat {
        guard rest.count > 4 else { return nil }
        let size = rest.prefix(4).reduce(0) { $0 << 8 | Int($1) }
        rest = rest.dropFirst(4)
        guard size > 0, size <= rest.count else { return nil }
        out += start
        out += rest.prefix(size)
        rest = rest.dropFirst(size)
    } while !rest.isEmpty
    return out
}
