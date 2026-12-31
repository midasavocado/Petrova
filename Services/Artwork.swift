import Foundation
import ImageIO

// Only public film summaries and their thumbnail URLs are used for artwork.
actor Artwork {
  static let shared = Artwork()
  private let cache = NSCache<NSString, NSData>()
  private var pending = [String: Task<Data?, Never>]()
  private struct Summary: Decodable {
    struct Thumbnail: Decodable { let source: URL }
    let title: String
    let description: String?
    let thumbnail: Thumbnail?
  }
  private struct Search: Decodable {
    struct Page: Decodable {
      let title: String
      let description: String?
    }
    let pages: [Page]
  }
  static func matches(_ name: String, description: String?, movie: String) -> Bool {
    let bare = name.replacingOccurrences(
      of: #"(?i)\s*\((?:[0-9]{4} )?film\)$"#, with: "", options: .regularExpression)
    return MovieRate.key(bare) == MovieRate.key(movie)
      && (name.lowercased().hasSuffix("film)")
        || description?.lowercased().contains("film") == true)
  }
  private static func fetch(_ url: URL) async -> Data? {
    var req = URLRequest(url: url, timeoutInterval: 6)
    req.setValue("Petrova/0.8 (macOS movie scene manager)", forHTTPHeaderField: "User-Agent")
    guard let (bytes, response) = try? await URLSession.shared.data(for: req),
      (response as? HTTPURLResponse)?.statusCode == 200, bytes.count < 5_000_000
    else { return nil }
    return bytes
  }
  private static func poster(_ name: String, movie: String) async -> Data? {
    let base = URL(string: "https://en.wikipedia.org/api/rest_v1/page/summary/")!
    let url = base.appending(component: name.replacingOccurrences(of: " ", with: "_"))
    guard let data = await fetch(url),
      let meta = try? JSONDecoder().decode(Summary.self, from: data),
      matches(meta.title, description: meta.description, movie: movie),
      let image = meta.thumbnail?.source, image.scheme == "https",
      image.host == "upload.wikimedia.org",
      let bytes = await fetch(image), CGImageSourceCreateWithData(bytes as CFData, nil) != nil
    else { return nil }
    return bytes
  }
  private static func lookup(_ title: String) async -> Data? {
    let base = title.replacingOccurrences(
      of: #"\s*\([0-9]{4}\)$"#, with: "", options: .regularExpression)
    let first = title == base ? title + " (film)" : String(title.dropLast()) + " film)"
    if let result = await poster(first, movie: base) { return result }
    if let result = await poster(base, movie: base) { return result }
    var query = URLComponents(string: "https://api.wikimedia.org/core/v1/wikipedia/en/search/page")!
    query.queryItems = [
      URLQueryItem(name: "q", value: title + " film"), URLQueryItem(name: "limit", value: "5"),
    ]
    guard let url = query.url, let data = await fetch(url),
      let results = try? JSONDecoder().decode(Search.self, from: data)
    else { return nil }
    let candidates = results.pages.filter {
      matches($0.title, description: $0.description, movie: base)
    }
    guard candidates.count == 1, let item = candidates.first else { return nil }
    return await poster(item.title, movie: base)
  }
  func load(_ title: String) async -> Data? {
    if let cached = cache.object(forKey: title as NSString) { return cached as Data }
    if let existing = pending[title] { return await existing.value }
    let task = Task { await Self.lookup(title) }
    pending[title] = task
    let result = await task.value
    pending[title] = nil
    if let result {
      cache.countLimit = 100
      cache.setObject(result as NSData, forKey: title as NSString)
    }
    return result
  }
}
