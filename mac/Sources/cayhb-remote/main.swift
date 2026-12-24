import AppKit

let delegate = Delegate()
App.shared.setActivationPolicy(.accessory) // only a menu, no icon in the Dock
App.shared.delegate = delegate
App.shared.run()
