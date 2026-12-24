import Foundation

/// Splits text into what one keystroke each can carry: whole characters as a person sees them, so
/// that an app never gets half an emoji or a letter without its marks.
func keystrokes(_ text: String) -> [[UInt16]] {
    let most = 20 // the system cuts off the rest
    return text.precomposedStringWithCanonicalMapping.flatMap { character -> [[UInt16]] in
        let units = Array(String(character).utf16)
        guard units.count > most else { return [units] }
        var parts: [[UInt16]] = [[]]
        for scalar in character.unicodeScalars {
            let units = Array(String(scalar).utf16)
            if parts[parts.count - 1].count + units.count > most { parts.append([]) }
            parts[parts.count - 1] += units
        }
        return parts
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
