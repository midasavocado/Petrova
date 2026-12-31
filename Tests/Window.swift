import SwiftUI

@main struct WindowTests {
  @MainActor static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.finishLaunching()
    let d = Desk(preview: true)
    d.prefs.host = "192.0.2.1"
    d.prefs.name = "Example"
    let c = Cue(title: "Example", label: "Test", seconds: 150)
    let host = NSHostingView(rootView: PanelWindow(desk: d))
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 510, height: 386),
      styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
    window.contentView = host
    window.center()
    window.alphaValue = 0
    window.orderFrontRegardless()
    func settle(_ seconds: Double) {
      RunLoop.current.run(until: Date().addingTimeInterval(seconds))
      window.updateConstraintsIfNeeded()
      window.contentView?.layoutSubtreeIfNeeded()
    }
    settle(0.25)
    var sizes = Set<Int>()
    for pass in 0..<10 {
      for screen in 0..<8 {
        d.home()
        switch screen {
        case 0: d.open(.settings)
        case 1:
          d.open(.settings)
          d.advancedOpen = true
        case 2: d.edit(c)
        case 3: d.show(c)
        case 4: d.open(.history)
        case 5: d.open(.setup)
        case 6:
          d.show(c)
          d.busy = "arm"
          d.scheduled = Date().addingTimeInterval(30)
        default: break
        }
        settle(0.055)
        let size = host.fittingSize
        precondition(size.width == 510 && size.height >= 100)
        sizes.insert(Int(size.height))
        window.setContentSize(size)
        if screen == 6 {
          d.playing = true
          for n in 0..<15 {
            d.drift = pass * 15 + n
            d.driftAt = Date()
            d.network = "Network \(n) ms"
            settle(0.01)
          }
        }
      }
    }
    precondition(sizes.count >= 4)
    print("80 page transitions, 150 timer updates, measured heights", sizes.sorted())
  }
}
