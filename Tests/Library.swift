import Foundation

@main struct LibraryTests {
  @MainActor static func main() async throws {
    let library = Desk(preview: true)
    precondition(library.needsSetup)
    let a = Cue(title: "A")
    let b = Cue(title: "B")
    let c = Cue(title: "C")
    library.prefs.cues = [a, b, c]
    precondition(!library.needsSetup)
    library.show(b)
    precondition(library.prefs.orderedScenes.map(\.title) == ["B", "A", "C"])
    library.togglePin(a)
    library.edit(c)
    precondition(library.prefs.orderedScenes.map(\.title) == ["A", "C", "B"])
    library.togglePin(b)
    library.show(library.prefs.cues.last!)
    let restored = try JSONDecoder().decode(
      Preferences.self, from: JSONEncoder().encode(library.prefs))
    precondition(restored.orderedScenes.map(\.title) == ["A", "B", "C"])
    library.togglePin(a)
    precondition(library.prefs.orderedScenes.map(\.title) == ["B", "A", "C"])
    library.duplicate(library.prefs.orderedScenes[0])
    precondition(library.draft.pinned != true)
    let device = Desk(preview: true)
    device.prefs.host = "test"
    device.open(.settings)
    device.busy = "calibrate"
    device.handle(
      Event(
        event: "calibration", recommended: 65, samples: [50, 55, 60, 70, 75, 80],
        checks: [-4, 9, 19, 21]), "calibrate")
    device.handle(Event(event: "done"), "calibrate")
    precondition(
      device.calibration?.hits(5) == 1 && device.calibration?.hits(10) == 2
        && device.calibration?.hits(20) == 3)
    precondition(device.prefs.measuredLead == nil)
    device.saveTiming()
    precondition(
      device.prefs.measuredLead == 65 && device.prefs.calibrations?["test"]?.hits(10) == 2)
    device.show(a)
    device.busy = "calibrate"
    device.prefs.manualLeadDevices = ["test"]
    var report = Event(
      event: "calibration", recommended: 30, samples: Array(repeating: 30, count: 6),
      checks: [0, 1, 2, 3], beginningSamples: Array(repeating: 120, count: 6))
    device.handle(report, "calibrate")
    precondition(device.failed && device.prefs.measuredLead == 65 && !device.prefs.learnsLead)
    device.failed = false
    report.beginningChecks = [2, -4, 7, 1]
    device.handle(report, "calibrate")
    device.handle(Event(event: "done"), "calibrate")
    precondition(device.prefs.effectiveLead == "30.00" && device.prefs.beginningLead == "120.00")
    precondition(device.prefs.calibrations?["test"]?.beginningChecks == report.beginningChecks)
    device.prefs.host = "other"
    precondition(device.prefs.measuredLead == nil)
    device.busy = "arm"
    device.playing = true
    device.fixPrompt = .strong
    device.handle(Event(event: "drift", phase: "Paused", offset: -24354, correctable: true), "arm")
    precondition(
      device.moviePaused && device.drift == nil && device.fixPrompt == nil
        && !device.canAttempt(at: Date()))
    device.handle(Event(event: "drift", phase: "Playing", offset: 7), "arm")
    precondition(!device.moviePaused && device.drift == 7)
    device.handle(Event(event: "drift", phase: "Playing", offset: 0, coarse: true), "arm")
    precondition(device.coarseTiming && !device.canAttempt(at: Date()))
    precondition(SceneRun.secondsEstimate(-2000) == "~2 s behind")
    let cold = Desk(preview: true)
    cold.prefs.host = "test"
    cold.prefs.startupDelays = ["test": [45, 50, 55]]
    cold.show(Cue(title: "Film", seconds: 30))
    cold.busy = "arm"
    cold.beginHistory()
    cold.handle(Event(event: "played", position: 0), "arm")
    cold.handle(
      Event(event: "drift", phase: "Playing", offset: -90, projected: true, startupMS: 140.25),
      "arm")
    precondition(cold.prefs.beginningDelays?["test"] == [140.25])
    precondition(cold.prefs.startupDelays?["test"] == [45, 50, 55])
    cold.handle(
      Event(event: "drift", phase: "Playing", offset: 4, projected: true, restartMS: 49.5), "arm")
    precondition(cold.prefs.startupDelays?["test"] == [45, 50, 55, 49.5])
    precondition(cold.prefs.beginningDelays?["test"] == [140.25])
    let risk = Desk(preview: true)
    risk.show(Cue(title: "Film", seconds: 100))
    risk.busy = "arm"
    risk.beginHistory()
    risk.handle(Event(event: "interrupted", text: "Ad detected."), "arm")
    precondition(!risk.locked && risk.failed && risk.prefs.history?.first?.offset == nil)
    let picker = Desk(preview: true)
    picker.edit()
    picker.detected = MovieRate(fps: 24, source: "Test")
    precondition(picker.rate == 24)
    picker.draft.manualFPS = 25
    precondition(picker.rate == 25)
    picker.prefs.name = "Den"
    picker.onBox = true
    picker.busy = "auto"
    precondition(picker.moviePrompt == "Checking Den…")
    picker.handle(Event(event: "idle"), "auto")
    precondition(picker.moviePrompt == "Start a movie on Den")
    picker.stopAutoRead()
    precondition(picker.moviePrompt == nil && !picker.waitingForMovie)
    picker.busy = "macWatch"
    picker.onBox = false
    precondition(picker.moviePrompt == "Checking the Mac TV app…")
    picker.receive(PlayerPosition(title: "Film", seconds: 1, duration: 100))
    precondition(picker.moviePrompt == nil)
    picker.home()
    let coarse = Desk(preview: true)
    coarse.edit()
    coarse.onBox = true
    coarse.accept(PlayerPosition(title: "Film", seconds: 3517, duration: 4685))
    coarse.draft.manualFPS = 60
    coarse.handle(Event(event: "wholeSeconds", position: 3517 + 1.0 / 60), "watch")
    precondition(coarse.wholeSeconds && coarse.code == "00:58:37.017")
    for _ in 1..<60 { coarse.stepFrame(1) }
    precondition(coarse.code == "00:58:38.000" && coarse.frame?.seconds == 3517)
    coarse.stepFrame(-1)
    precondition(coarse.code == "00:58:37.983")
    coarse.commit()
    precondition(coarse.prefs.cues.first?.manualFPS == 60)
    coarse.edit()
    precondition(!coarse.wholeSeconds)
    let d = Desk(preview: true)
    d.edit()
    d.setMovie("Sample")
    d.code = "01:10:30.125"
    d.handle(Event(event: "previewed", position: 4230.1, offset: -25), "preview")
    precondition(
      d.code == "01:10:30.125" && d.frame?.seconds == 4230.1 && d.info.contains("near the scene"))
    d.draft.label = "Opening"
    d.commit()
    precondition(d.prefs.cues.count == 1 && d.page == nil)
    let first = d.prefs.cues[0]
    d.duplicate(first)
    d.draft.manualFPS = 24
    d.commit()
    precondition(d.prefs.cues.count == 2 && d.prefs.cues[1] == first)
    let second = d.prefs.cues[0]
    d.edit(second)
    d.draft.label = "New name"
    d.commit()
    precondition(d.prefs.cues[0].id == second.id && d.prefs.cues[0].label == "New name")
    d.show(first)
    precondition(d.page == .schedule && d.selected == first)
    d.home()
    d.edit()
    d.handle(
      Event(event: "movie", name: "Other", phase: "Paused", duration: 7300, position: 100.0), "read"
    )
    precondition(d.live && d.code == "00:01:40.000" && d.draft.title == "Other")
    d.accept(PlayerPosition(title: "Other", seconds: 100.25, duration: 7300))
    precondition(d.live && !d.failed && d.code == "00:01:40.250")
    d.commit()
    precondition(d.prefs.cues[0].seconds == 100.25)
    d.edit()
    d.handle(
      Event(event: "movie", name: "Playing", phase: "Playing", duration: 7200, position: 99.123),
      "auto")
    precondition(
      d.live && d.code == timecode(0) && d.frame?.seconds == 99.123 && d.frame?.paused == false)
    precondition(d.waitingForPause)
    d.commit()
    precondition(d.page == .editor)
    d.useThisTime()
    precondition(!d.waitingForPause && !d.following)
    d.handle(
      Event(event: "movie", name: "Playing", phase: "Playing", duration: 7200, position: 100.555),
      "auto")
    precondition(d.code == "00:01:39.123" && d.frame?.seconds == 100.555)
    d.receive(PlayerPosition(title: "Playing", seconds: 99.206, duration: 7200))
    precondition(d.frame?.seconds == 99.206 && d.code == "00:01:39.123")
    d.useThisTime()
    precondition(d.frame?.seconds == 99.206 && d.code == "00:01:39.206")
    d.receive(PlayerPosition(title: "Playing", seconds: 99.164, duration: 7200))
    precondition(d.frame?.seconds == 99.164 && d.code == "00:01:39.206")
    d.stepping = true
    precondition(d.editorLocked)
    d.handle(Event(event: "stepped", position: 99.248), "watch")
    precondition(!d.stepping && d.frame?.seconds == 99.248 && d.code == "00:01:39.206")
    d.refreshPlayer()
    precondition(!d.following && d.code == "00:01:39.206")
    d.edit(first)
    d.handle(
      Event(event: "movie", name: "Different", phase: "Paused", duration: 7200, position: 4), "auto"
    )
    precondition(d.draft == first && !d.live)
    d.home()
    d.remove(first)
    precondition(!d.prefs.cues.contains(first))
    precondition(MovieRate.canonical(23.976024) == 24000.0 / 1001)
    precondition(MovieRate.canonical(24) == 24 && MovieRate.canonical(0) == nil)
    precondition(MovieRate.matches(URL(fileURLWithPath: "/Film (1080p HD).m4v"), title: "Film"))
    precondition(!MovieRate.matches(URL(fileURLWithPath: "/Film II.m4v"), title: "Film"))
    d.open(.setup)
    d.handle(Event(event: "done"), "scan")
    precondition(d.searched && d.info.isEmpty && d.found.isEmpty)
    d.prefs.host = "192.0.2.12"
    d.prefs.name = "Living Room"
    d.open(.setup)
    d.handle(Event(event: "done"), "scan")
    precondition(d.searched && d.info.isEmpty && d.prefs.host == "192.0.2.12")
    d.handle(Event(event: "found", name: "Living Room", host: "192.0.2.12"), "scan")
    precondition(d.found.count == 1)
    d.prefs.remember(SavedTV(host: "10.0.1.9", name: "Den", identifier: "den"))
    precondition(d.prefs.saved.count == 2)
    d.handle(Event(event: "found", name: "Den", host: "10.0.2.9", identifier: "den"), "scan")
    precondition(d.choices.count == 2 && d.choices.first?.host == "10.0.2.9")
    precondition(d.prefs.host == "10.0.1.9")
    d.host = "den.lan"
    d.handle(Event(event: "connected", name: "Den", host: "10.0.2.9", identifier: "den"), "connect")
    precondition(d.prefs.saved.count == 2 && d.prefs.saved.first?.hostname == "den.lan")
    var addr = sockaddr_in()
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_addr.s_addr = inet_addr("192.168.90.1")
    precondition(withUnsafeBytes(of: &addr) { TVBrowser.address(Data($0)) } == "192.168.90.1")
    let address = d.prefs.host
    d.open(.setup)
    d.handle(Event(event: "done"), "scan")
    precondition(d.status(address) == .unavailable)
    d.handle(Event(event: "connected", host: address, power: .awake), "test")
    precondition(d.status(address) == .awake)
    d.handle(Event(event: "found", host: address, power: .asleep), "scan")
    d.handle(Event(event: "found", host: address), "scan")
    precondition(d.status(address) == .asleep)
    precondition(d.status(address, at: Date().addingTimeInterval(31)) == .unknown)
    d.handle(Event(event: "connected", host: address, power: .unknown), "test")
    precondition(d.status(address) == .unknown)
    print("Power states and expiry passed")
    d.open(.settings)
    let priorLead = d.prefs.lead
    d.busy = "test"
    d.handle(Event(event: "latency", roundTrip: 17.12, recommended: 8.56, followUp: 6), "test")
    d.handle(Event(event: "done"), "test")
    precondition(!d.locked && d.testResult?.suggestion == "8.56" && d.prefs.lead == priorLead)
    precondition(d.testResult?.followUp == 6)
    precondition(d.timingDraft.tolerance == 20)
    d.leadDraft = "8.56"
    d.timingDraft.tolerance = 10
    precondition(d.settings.tolerance == 20 && d.prefs.lead == priorLead)
    d.saveTiming()
    precondition(d.timingSaved && d.prefs.lead == "8.56")
    d.leadDraft = "4"
    precondition(!d.timingSaved && d.settings.tolerance == 10)
    d.saveTiming()
    precondition(d.timingSaved && d.testResult == nil && d.prefs.lead == "4.00")
    d.home()
    d.open(.settings)
    precondition(!d.timingSaved && d.prefs.lead == "4.00")
    d.show(first)
    precondition(MovieRate.frameOffset(-3, fps: 24).hasPrefix(0.07.formatted()))
    precondition(MovieRate.frameOffset(40, fps: 25).hasPrefix("1 frame at"))
    precondition(MovieRate.frameOffset(3, fps: nil).contains("assumed"))
    precondition(MovieRate.frameOffset(3, fps: 60).hasPrefix(0.18.formatted()))
    d.selectMinute(nextMinute(after: Date().addingTimeInterval(60)))
    precondition(d.wall.hasSuffix(":00.000"))
    precondition(
      Artwork.matches("Project Example (film)", description: nil, movie: "Project Example"))
    precondition(
      !Artwork.matches("Project Example", description: "novel", movie: "Project Example"))
    d.busy = "arm"
    d.beginHistory()
    d.handle(Event(event: "played"), "arm")
    precondition(d.settings.tolerance == 10)
    d.handle(Event(event: "drift", phase: "Playing", offset: -62, correctable: false), "arm")
    precondition(d.prefs.startupDelays?[d.prefs.timingKey] == [66])
    precondition(d.advice(at: Date()) == .avoid && d.canAttempt(at: Date()))
    for _ in 0..<4 {
      d.handle(Event(event: "drift", phase: "Playing", offset: -125, correctable: true), "arm")
    }
    precondition(!d.correcting && d.prefs.history?.first?.fixes.isEmpty == true)
    d.handle(Event(event: "autoFix", offset: -125), "arm")
    precondition(d.correcting && d.prefs.history?.first?.fixes == [-125])
    d.handle(Event(event: "corrected"), "arm")
    d.handle(Event(event: "drift", offset: 1200, correctable: true), "arm")
    precondition(d.advice(at: Date()) == .strong && d.fixPrompt == .strong)
    d.handle(Event(event: "drift", offset: -310, correctable: true), "arm")
    precondition(d.canCorrect(at: Date()))
    precondition(!d.canCorrect(at: Date().addingTimeInterval(4)))
    let channel = Pipe()
    d.pipe = channel
    d.correctTiming(confirmed: .recommended)
    precondition(d.correcting && d.busy == "arm" && d.playing && !d.canAttempt(at: Date()))
    precondition(channel.fileHandleForReading.availableData == Data("correct\n".utf8))
    d.handle(Event(event: "corrected"), "arm")
    precondition(!d.correcting && d.playing && d.drift == nil)
    d.driftAt = d.goal.addingTimeInterval(-20)
    precondition(!d.canCorrect(at: d.driftAt!))
    d.handle(Event(event: "drift", offset: 400, correctable: true, projected: true), "arm")
    precondition(d.canCorrect(at: Date()))
    precondition(d.advice(at: Date()).label == "Recommended" && d.canAttempt(at: Date()))
    d.handle(Event(event: "drift", offset: 3, correctable: false, projected: true), "arm")
    precondition(d.advice(at: Date()).label == "Not recommended" && d.canAttempt(at: Date()))
    d.handle(Event(event: "drift", offset: -140, correctable: true, projected: true), "arm")
    d.correctTiming(confirmed: .recommended)
    precondition(d.correcting)
    precondition(channel.fileHandleForReading.availableData == Data("correct-estimate\n".utf8))
    d.handle(Event(event: "corrected"), "arm")
    d.handle(Event(event: "arrival", offset: -62, projected: false), "arm")
    let history = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(d.prefs))
      .history!
    precondition(
      history.count == 1 && history[0].offset == -62
        && history[0].arrival == history[0].target.addingTimeInterval(0.062))
    precondition(
      SceneRun.difference(62) == "62 ms early" && SceneRun.difference(-62) == "62 ms late")
    d.cancel()
    precondition(!d.playing && d.drift == nil && !d.locked)
    print("Monitoring and correction safeguards passed")
    print("Timing result, approval and manual adjustment passed")
    print("Scene library, capture, remote capture and rate tests passed")
  }
}
