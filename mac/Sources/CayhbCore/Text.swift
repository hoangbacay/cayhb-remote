import Foundation

private let most = 20 // units in one keystroke, the system cuts off the rest

/// Splits text into what one keystroke each can carry: whole characters as a person sees them, so
/// that an app never gets half an emoji or a letter without its marks. A short text goes one by one,
/// as from a real keyboard. For a long one that would keep a slow app busy far too long.
func keystrokes(_ text: String) -> [[UInt16]] {
    let characters = text.precomposedStringWithCanonicalMapping.flatMap { character in
        let units = Array(String(character).utf16)
        return units.count > most ? packed(character.unicodeScalars.map { Array(String($0).utf16) }) : [units]
    }
    return characters.count > 40 ? packed(characters) : characters
}

/// Puts as many as possible into one keystroke without cutting any of them.
private func packed(_ list: [[UInt16]]) -> [[UInt16]] {
    list.reduce(into: [[]]) { parts, units in
        if parts[parts.count - 1].count + units.count > most { parts.append([]) }
        parts[parts.count - 1] += units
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
