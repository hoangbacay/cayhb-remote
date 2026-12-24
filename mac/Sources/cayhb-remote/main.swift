import AppKit

let app = App.shared // before anything that shows on the screen
let delegate = Delegate()
app.setActivationPolicy(.accessory) // only a menu, no icon in the Dock
app.delegate = delegate
app.run()
