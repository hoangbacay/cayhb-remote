import Carbon.HIToolbox
import Foundation

/// While a phone types, this Mac uses a plain layout. An input method such as Telex would change
/// the finished text once more. The owner's choice comes back afterwards. Only for the main thread.
final class InputSource {
    var changed: () -> Void = {}
    private var before: TISInputSource?
    private var watching = false

    func usePlain() {
        guard before == nil, let now = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return }
        before = now
        choosePlain()
        // The system may bring the input method back when another app comes to the front.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(choosePlain), name: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil)
    }

    func restore() {
        DistributedNotificationCenter.default().removeObserver(self)
        if let before { TISSelectInputSource(before) }
        before = nil
    }

    @objc private func choosePlain() {
        defer { changed() }
        guard before != nil,
              let now = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let plain = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              !CFEqual(now, plain) else { return }
        TISSelectInputSource(plain)
    }
}
