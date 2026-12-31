import Foundation

func nextMinute(after now: Date) -> Date {
  let seconds = now.timeIntervalSince1970
  return Date(timeIntervalSince1970: ceil((seconds + 20) / 60) * 60)
}

func countdownText(_ interval: TimeInterval) -> String {
  let ticks = Int((max(0, interval) * 100).rounded())
  return String(
    format: "%02d:%02d:%02d.%02d", ticks / 360000, ticks / 6000 % 60, ticks / 100 % 60, ticks % 100)
}

struct TimeEntry {
  static let labels = ["Hours", "Minutes", "Seconds", "Milliseconds"]
  static let units = [3_600_000, 60000, 1000, 1]
  let milliseconds: Int
  let clock: Bool

  init(_ value: String, clock: Bool) {
    self.clock = clock
    let code = clock && value.split(separator: ":").count == 2 ? value + ":00" : value
    milliseconds = Int(((parseCue(code) ?? 0) * 1000).rounded())
  }
  func maximum(_ i: Int) -> Int { [clock ? 23 : 99, 59, 59, 999][i] }
  func number(_ i: Int) -> Int { milliseconds / Self.units[i] % (maximum(i) + 1) }
  func digits(_ i: Int) -> String { String(format: i == 3 ? "%03d" : "%02d", number(i)) }

  func replacing(_ i: Int, with n: Int) -> String? {
    guard (0...maximum(i)).contains(n) else { return nil }
    return timecode(Double(milliseconds + (n - number(i)) * Self.units[i]) / 1000)
  }
  func adjusted(_ i: Int, by delta: Int) -> String {
    let end = (clock ? 24 : 100) * 3_600_000 - 1
    return timecode(Double(min(end, max(0, milliseconds + Self.units[i] * delta))) / 1000)
  }
  func pasted(_ value: String) -> String? {
    let input = value.trimmingCharacters(in: .whitespacesAndNewlines)
    let full = clock && input.split(separator: ":").count == 2 ? input + ":00" : input
    guard let seconds = parseCue(full),
      (seconds * 1000).rounded() < (clock ? 86_400_000 : 360_000_000)
    else { return nil }
    return timecode(seconds)
  }
}
