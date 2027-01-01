import Foundation

@main struct TimingTests {
  static func main() throws {
    let x = Cue(title: "Example", label: "First light", seconds: 5486.5 - 2.0 / 24)
    precondition(timecode(x.seconds) == "01:31:26.417")
    precondition(parseCue("01:31:26.417") == 5486.417)
    for t in ["", "00:00:60", "1:2", "5:60:00", "00:00:nan", "-1:00:00"] {
      precondition(parseCue(t) == nil)
    }
    precondition(countdownText(77.801) == "00:01:17.80")
    precondition(countdownText(59.999) == "00:01:00.00")
    precondition(countdownText(-0.2) == "00:00:00.00")
    let entry = TimeEntry("23:59:59.900", clock: true)
    precondition(entry.adjusted(2, by: 1) == "23:59:59.999")
    precondition(entry.replacing(0, with: 24) == nil)
    precondition(entry.replacing(1, with: 3) == "23:03:59.900")
    precondition(entry.pasted("20:15") == "20:15:00.000")
    precondition(entry.pasted("09:30:04.123") == "09:30:04.123")
    precondition(TimeEntry("01:59:59.999", clock: false).adjusted(3, by: 1) == "02:00:00.000")
    let midnight = Date(timeIntervalSince1970: 86400)
    precondition(nextMinute(after: midnight.addingTimeInterval(-20)) == midnight)
    precondition(
      nextMinute(after: midnight.addingTimeInterval(-19.999)) == midnight.addingTimeInterval(60))
    precondition(
      nextMinute(after: midnight.addingTimeInterval(10.123)) == midnight.addingTimeInterval(60))
    let delays: [Double] = [50, 55, 60, 65, 70, 75, 80, 85, 230]
    precondition(PlaybackTiming.lead(delays) == 67.5)
    precondition(PlaybackTiming.lead([50, 75]) == nil)
    var prefs = Preferences()
    prefs.host = "example"
    prefs.lead = "5"
    prefs.startupDelays = ["example": delays]
    precondition(prefs.effectiveLead == "67.50")
    precondition(prefs.beginningLead == "67.50")
    prefs.beginningDelays = ["example": [160, 170, 180]]
    precondition(prefs.beginningLead == "170.00" && prefs.effectiveLead == "67.50")
    prefs.manualLeadDevices = ["example"]
    precondition(prefs.beginningLead == "5")
    precondition(prefs.effectiveLead == "5")
    prefs.host = "other"
    precondition(prefs.effectiveLead == "5")
    var history = SceneRun(
      label: "Scene", title: "Test", timestamp: 100, target: midnight, device: "One", lead: "5")
    history.fixes = [-40, -80, 70]
    history.offset = 90
    precondition(PlaybackTiming.seekFloor([history], device: "One") == 80)
    precondition(PlaybackTiming.seekFloor([history], device: "Two") == 0)
    let legacy = try JSONDecoder().decode(
      AlignmentSettings.self, from: Data(#"{"enabled":true,"seconds":30,"tolerance":10}"#.utf8))
    precondition(legacy.tolerance == 10)
    let launch = startDate(goal: midnight, cue: x, lead: 5.06)
    precondition(timecode(launch.timeIntervalSince1970) == "22:28:33.578")
    let saved = try JSONEncoder().encode(x)
    let loaded = try JSONDecoder().decode(Cue.self, from: saved)
    precondition(loaded == x)
    print("Timing and cue persistence passed")
  }
}
