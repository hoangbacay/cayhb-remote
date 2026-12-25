import Carbon.HIToolbox
import CayhbCore
import CoreGraphics
import Foundation

final class Keyboard {
    // Vietnamese input methods watch the key codes. They leave text alone that comes with the space bar's.
    private static let space: CGKeyCode = 49
    private static let f13: (code: CGKeyCode, character: UInt16) = (105, 0xF710)

    private let source = Injected.source()
    private var keys: [UInt16: (code: UInt16, flags: Flags)] = [:] // for each character of the layout
    private let lock = NSLock()

    /// Looks up where the characters are on the plain layout. Only for the main thread.
    func learn() {
        guard let layout = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(layout, kTISPropertyUnicodeKeyLayoutData) else { return }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        var found: [UInt16: (code: UInt16, flags: Flags)] = [:]
        data.withUnsafeBytes { bytes in
            guard let table = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return }
            for (pressed, flags) in [(0, []), (shiftKey, .shift), (optionKey, .option), (shiftKey | optionKey, [.shift, .option])] as [(Int, Flags)] {
                for code in UInt16(0)...50 {
                    var dead: UInt32 = 0, length = 0, units = [UniChar](repeating: 0, count: 4)
                    UCKeyTranslate(
                        table, code, UInt16(kUCKeyActionDown), UInt32(pressed >> 8), source?.keyboardType ?? UInt32(LMGetKbdType()), 0,
                        &dead, units.count, &length, &units)
                    if dead == 0, length == 1, units[0] >= 32, found[units[0]] == nil { found[units[0]] = (code, flags) }
                }
            }
        }
        lock.lock()
        keys = found
        lock.unlock()
    }

    func key(_ code: UInt16, down: Bool, flags: Flags) {
        let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
        event?.flags = CGEventFlags(flags) // a new event still has some of the key before
        Injected.post(event)
    }

    /// One keystroke that carries this text, whatever the layout. In a password field macOS offers its
    /// own passwords, and such a keystroke would go there and get lost. What a person types arrives.
    func type(_ units: [UInt16]) {
        if IsSecureEventInputEnabled(), let strokes = strokes(units) {
            for (code, flags) in strokes {
                for down in [true, false] { key(code, down: down, flags: flags) }
            }
            return
        }
        strike(Self.space, with: units)
    }

    func decoy() { strike(Self.f13.code, with: [Self.f13.character]) }

    private func strike(_ code: CGKeyCode, with units: [UInt16]) {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            event?.flags = []
            event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            Injected.post(event)
        }
    }

    /// The keys for this text, or nil if the layout does not have all of it.
    private func strokes(_ units: [UInt16]) -> [(code: UInt16, flags: Flags)]? {
        lock.lock()
        defer { lock.unlock() }
        let found = units.compactMap { keys[$0] }
        return found.count == units.count ? found : nil
    }
}
