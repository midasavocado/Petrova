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
          d.selectMinute(nextMinute(after: Date().addingTimeInterval(60)))
          d.projected = pass.isMultiple(of: 2)
          d.correctionOffered = pass > 4
          for n in 0..<15 {
            d.drift = pass * 15 + n
            d.driftAt = Date()
            precondition(d.canAttempt(at: Date()))
            precondition(
              d.advice(at: Date()).label == (pass > 4 ? "Recommended" : "Not recommended"))
            d.network = "Network \(n) ms"
            settle(0.01)
          }
        }
      }
    }
    d.home()
    d.show(c)
    d.busy = "calibrate"
    for n in [0, 1, 12, 19, 20] {
      d.completed = n
      settle(0.06)
      precondition(host.fittingSize.width == 510 && host.fittingSize.height >= 100)
    }
    d.handle(Event(event: "done"), "calibrate")
    precondition(d.info == "Calibration canceled." && !d.locked)
    precondition(sizes.count >= 4)
    print("80 page transitions, 150 timer updates, measured heights", sizes.sorted())
  }
}
