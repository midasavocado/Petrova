import SwiftUI

@MainActor final class SceneThumbnail: ObservableObject {
  @Published var image: NSImage?
}

struct SceneArtwork: View {
  let cue: Cue
  @StateObject private var thumbnail = SceneThumbnail()
  var body: some View {
    ZStack {
      if let image = thumbnail.image {
        Image(nsImage: image).resizable().scaledToFill()
      } else {
        LinearGradient(
          colors: [Color.purple.opacity(0.8), berry], startPoint: .topLeading,
          endPoint: .bottomTrailing)
        Image(systemName: "film").font(.title2).foregroundStyle(.white)
      }
    }.frame(width: 42, height: 62).clipShape(RoundedRectangle(cornerRadius: 6))
      .accessibilityHidden(true)
      .task(id: cue.title) {
        thumbnail.image = nil
        if let data = await Artwork.shared.load(cue.title), !Task.isCancelled {
          thumbnail.image = NSImage(data: data)
        }
      }
  }
}
