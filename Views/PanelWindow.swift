import SwiftUI

// Keep live player updates out of the window's min/max size calculation.
// Only the measured height of the fixed-width panel crosses this boundary.
struct PanelWindow: View {
  private final class Size: ObservableObject { @Published var height: CGFloat = 410 }
  @StateObject private var size = Size()
  var desk: Desk? = nil

  var body: some View {
    PanelHost(desk: desk, height: $size.height)
      .frame(width: 510, height: size.height)
  }
}

private struct PanelHost: NSViewRepresentable {
  let desk: Desk?
  @Binding var height: CGFloat

  func makeNSView(context: Context) -> NSView {
    let content = Panel(desk: desk)
      .fixedSize(horizontal: true, vertical: true)
      .onGeometryChange(for: CGFloat.self) { proxy in
        ceil(proxy.size.height)
      } action: { measured in
        guard measured.isFinite, measured > 0 else { return }
        DispatchQueue.main.async {
          if height != measured { height = measured }
        }
      }
    let host = NSHostingView(rootView: content)
    host.sizingOptions = []
    return host
  }

  func updateNSView(_ nsView: NSView, context: Context) {}
}
