import AppKit
for unit in CommandLine.arguments[1].utf16 {
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: nil, virtualKey: [27: 53, 13: 36, 9: 48, 25: 48][unit] ?? 0, keyDown: down)
        if unit > 31 { e?.keyboardSetUnicodeString(stringLength: 1, unicodeString: [unit]) }
        e?.flags = unit == 25 ? .maskShift : []
        e?.post(tap: .cghidEventTap)
    }
    usleep(20_000)
}
