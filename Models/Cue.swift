import Foundation

struct Cue: Codable, Identifiable, Equatable {
  var id = UUID()
  var title = ""
  var label = ""
  var seconds = 0.0
  var duration: Int?
  var manualFPS: Double?
  var pinned: Bool?
}
struct SavedTV: Codable, Equatable {
  var host: String
  var name: String
  var identifier: String?
  var hostname: String?
}

struct Preferences: Codable {
  var devices: [SavedTV]?
  var alignment: AlignmentSettings?
  var history: [SceneRun]?
  var saved: [SavedTV] {
    devices ?? (host.isEmpty ? [] : [SavedTV(host: host, name: name)])
  }
  mutating func remember(_ tv: SavedTV) {
    let others = saved.filter {
      $0.host != tv.host && (tv.identifier == nil || $0.identifier != tv.identifier)
    }
    devices = [tv] + others
    host = tv.host
    name = tv.name
  }
  var host = ""
  var name = ""
  var cues: [Cue] = []
  var orderedScenes: [Cue] { cues.filter { $0.pinned == true } + cues.filter { $0.pinned != true } }
  var lead = "0"
  var calibrations: [String: Calibration]?
  var beginningDelays: [String: [Double]]?
  var startupDelays: [String: [Double]]?
  var manualLeadDevices: Set<String>?
  var timingKey: String { saved.first { $0.host == host }?.identifier ?? host }
  var measuredLead: Double? { PlaybackTiming.lead(startupDelays?[timingKey] ?? []) }
  var learnsLead: Bool { manualLeadDevices?.contains(timingKey) != true }
  var beginningLead: String {
    guard learnsLead, let measured = PlaybackTiming.lead(beginningDelays?[timingKey] ?? []) else {
      return effectiveLead
    }
    return ResponseTest.number(measured)
  }
  var effectiveLead: String {
    if learnsLead, let measuredLead { return ResponseTest.number(measuredLead) }
    return lead
  }
  var nextTarget: Date?
  static var file: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Petrova/library.json")
  }
  static func load() -> Preferences {
    (try? JSONDecoder().decode(Self.self, from: Data(contentsOf: file))) ?? Self()
  }
  func save() throws {
    try FileManager.default.createDirectory(
      at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
    let encoded = try JSONEncoder().encode(self)
    if let prior = try? Data(contentsOf: Self.file), prior != encoded {
      _ = try JSONDecoder().decode(Self.self, from: prior)
      try prior.write(
        to: Self.file.deletingLastPathComponent().appendingPathComponent("library.previous.json"),
        options: .atomic)
    }
    try encoded.write(to: Self.file, options: .atomic)
  }
}
func parseCue(_ text: String) -> Double? {
  let p = text.trimmingCharacters(in: .whitespacesAndNewlines).split(
    separator: ":", omittingEmptySubsequences: false)
  guard (2...3).contains(p.count), p.last?.prefix(while: { $0 != "." }).count == 2,
    let h = Int(p.count == 2 ? "0" : p[0]),
    let m = Int(p[p.count - 2]), let s = Double(p[p.count - 1]),
    (0...99).contains(h), (0...59).contains(m), s >= 0, s < 60,
    p[p.count - 1].allSatisfy({ $0.isNumber || $0 == "." })
  else { return nil }
  return Double(3600 * h + m * 60) + s
}
func timecode(_ seconds: Double) -> String {
  let n = Int((min(315_576_000_000, max(0, seconds)) * 1000).rounded())
  return String(
    format: "%02d:%02d:%02d.%03d", n / 3_600_000, n / 60000 % 60, n / 1000 % 60, n % 1000)
}
func startDate(goal: Date, cue: Cue, lead: Double) -> Date {
  goal.addingTimeInterval(-cue.seconds - lead / 1000)
}
