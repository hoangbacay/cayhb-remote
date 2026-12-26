import AppKit
for unit in CommandLine.arguments[1].utf16 {
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: nil, virtualKey: unit == 27 ? 53 : unit == 13 ? 36 : 0, keyDown: down)
        if unit > 31 { e?.keyboardSetUnicodeString(stringLength: 1, unicodeString: [unit]) }
        e?.post(tap: .cghidEventTap)
    }
    usleep(20_000)
}
