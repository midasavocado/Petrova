import AVFoundation

struct MovieRate: Equatable {
  let fps: Double
  let source: String
  static let fallback = 24000.0 / 1001
  static let choices = [fallback, 24, 25, 30000.0 / 1001, 30, 48, 50, 60000.0 / 1001, 60]
  static func label(_ fps: Double) -> String {
    fps.formatted(.number.precision(.fractionLength(0...3))) + " fps"
  }
  static func frameOffset(_ milliseconds: Int, fps: Double?) -> String {
    let known = fps.flatMap(canonical)
    let rate = known ?? fallback
    let frames = abs(Double(milliseconds)) * rate / 1000
    let count =
      frames > 0 && frames < 0.01
      ? "<0.01" : frames.formatted(.number.precision(.fractionLength(0...2)))
    let unit = (frames * 100).rounded() == 100 ? "frame" : "frames"
    let source = known == nil ? "assumed " : ""
    return "\(count) \(unit) at \(source)\(label(rate))"
  }
  static func canonical(_ value: Double) -> Double? {
    guard value.isFinite, value >= 1, value <= 240 else { return nil }
    return choices.first { abs(value - $0) < 0.0005 } ?? value
  }
  static func key(_ name: String) -> String {
    name.folding(
      options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
      locale: Locale(identifier: "en_US_POSIX")
    ).components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
  }
  static func matches(_ file: URL, title: String) -> Bool {
    let stem = file.deletingPathExtension().lastPathComponent
    let plain = stem.replacingOccurrences(
      of: #"(?i)\s*\((?:[0-9]+p\s*)?(?:HD|SD|4K|UHD)\)$"#, with: "", options: .regularExpression)
    return !key(title).isEmpty && key(plain) == key(title)
  }
  static func probe(_ url: URL, expected: Int?, source: String) async -> MovieRate? {
    guard url.isFileURL else { return nil }
    do {
      let asset = AVURLAsset(url: url)
      let length = try await asset.load(.duration).seconds
      if let expected, abs(length - Double(expected)) > 1 { return nil }
      guard let video = try await asset.loadTracks(withMediaType: .video).first,
        let fps = canonical(Double(try await video.load(.nominalFrameRate)))
      else { return nil }
      return MovieRate(fps: fps, source: source)
    } catch { return nil }
  }
  static func detect(_ f: PlayerPosition, matchedTrack: Bool = false) async -> MovieRate? {
    if let url = f.file,
      let value = await probe(
        url, expected: f.duration, source: matchedTrack ? "Mac track match" : "Current movie")
    {
      return value
    }
    let duration = f.duration
    var result: MovieRate?
    for file in libraryFiles(title: f.title) {
      guard !Task.isCancelled else { return nil }
      if let rate = await probe(
        file, expected: duration,
        source: duration == nil ? "TV library title match" : "TV library match")
      {
        if let result, result.fps != rate.fps { return nil }
        result = rate
      }
    }
    return result
  }
  static func libraryFiles(title: String) -> [URL] {
    guard let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
    else { return [] }
    let folder = movies.appendingPathComponent("TV/Media.localized/Movies")
    let manager = FileManager.default
    let dirs =
      (try? manager.contentsOfDirectory(
        at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
    var urls: [URL] = []
    for dir in dirs where key(dir.lastPathComponent) == key(title) {
      let files =
        (try? manager.contentsOfDirectory(
          at: dir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
      for file in files
      where ["m4v", "mp4", "mov"].contains(file.pathExtension.lowercased())
        && matches(file, title: title)
      {
        urls.append(file)
      }
    }
    return urls
  }
}
