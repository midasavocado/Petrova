import Foundation

struct ResponseTest {
  let roundTrip: Double
  let recommended: Double
  let followUp: Double?
  static func number(_ x: Double) -> String {
    String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), x)
  }
  var suggestion: String { Self.number(recommended) }
}

enum PlaybackTiming {
  // Estimate the center of the normal startup range, ignoring isolated stalls.
  static func lead(_ observations: [Double]) -> Double? {
    let values = observations.suffix(15).filter { $0.isFinite && (0...1000).contains($0) }.sorted()
    guard values.count >= 3 else { return nil }
    let middle = values[values.count / 2]
    let deviations = values.map { abs($0 - middle) }.sorted()
    let limit = max(20, 3 * deviations[deviations.count / 2])
    let normal = values.filter { abs($0 - middle) <= limit }
    guard normal.count >= 3, let low = normal.first, let high = normal.last else { return nil }
    return high - low <= 40 ? (low + high) / 2 : middle
  }

  // A seek whose typical residual is larger than the current error is a poor bet.
  static func seekFloor(_ history: [SceneRun], device: String) -> Int {
    var errors: [Int] = []
    for run in history where run.device == device && run.coarse != true && !run.fixes.isEmpty {
      if !run.projected, let offset = run.offset { errors.append(abs(offset)) }
      errors.append(contentsOf: run.fixes.dropFirst().reversed().map { abs($0) })
      if errors.count >= 12 { break }
    }
    let recent = errors.prefix(12).sorted()
    return recent.count >= 3 ? min(500, recent[recent.count / 2]) : 0
  }
}

struct Calibration: Codable {
  let key: String
  let samples: [Double]
  let checks: [Double]
  let lead: Double
  var beginningSamples: [Double]?
  var beginningChecks: [Double]?
  func hits(_ ms: Int) -> Int { checks.filter { abs($0) <= Double(ms) }.count }
}
