import SwiftUI

@main struct Petrova: App {
  var body: some Scene {
    Window("Petrova", id: "main") { PanelWindow() }.windowResizability(
      .contentSize)
  }
}
