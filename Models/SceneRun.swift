import Foundation

struct SceneRun: Codable, Identifiable {
  var id = UUID()
  let label: String
  let title: String
  let timestamp: Double
  let target: Date
  let device: String
  var tolerance: Int?
  var fps: Double?
  let lead: String
  var status = "Interrupted"
  var fixes: [Int] = []
  var offset: Int?
  var projected = false
  var coarse: Bool?
  static func secondsEstimate(_ ms: Int, history: Bool = false) -> String {
    if abs(ms) < 1000 { return "Under 1 s estimated" }
    let direction = history ? (ms > 0 ? "early" : "late") : (ms > 0 ? "ahead" : "behind")
    return "~\(abs(ms) / 1000) s " + direction
  }
  var arrival: Date? {
    coarse == true ? nil : offset.map { target.addingTimeInterval(-Double($0) / 1000) }
  }
  static func difference(_ ms: Int) -> String {
    ms == 0 ? "On time" : "\(abs(ms)) ms " + (ms > 0 ? "early" : "late")
  }
}
