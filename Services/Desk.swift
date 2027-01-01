import SwiftUI

enum Sheet: String, Identifiable {
  case setup, editor, settings, schedule, history
  var id: String { rawValue }
}
enum TVStatus: String, Decodable {
  case awake, asleep, unknown, unavailable
}

struct Event: Decodable {
  var event: String
  var name: String?
  var text: String?
  var phase: String?
  var host: String?
  var duration: Int?
  var median: Double?
  var position: Double?
  var when: Double?
  var completed: Int?
  var total: Int?
  var roundTrip: Double?
  var recommended: Double?
  var identifier: String?
  var hostname: String?
  var power: TVStatus?
  var followUp: Double?
  var offset: Int?
  var correctable: Bool?
  var projected: Bool?
  var samples: [Double]?
  var checks: [Double]?
  var coarse: Bool?
  var service: String?
  var startupMS: Double?
  var restartMS: Double?
  var beginningSamples: [Double]?
  var beginningChecks: [Double]?
}
@MainActor final class Desk: ObservableObject {
  @Published var prefs = Preferences()
  @Published var page: Sheet?
  @Published var host = ""
  @Published var searched = false
  private let browser = TVBrowser()
  @Published private var statusReadings: [String: (TVStatus, Date)] = [:]
  func status(_ address: String, at now: Date = Date()) -> TVStatus {
    guard let (value, measured) = statusReadings[address], now.timeIntervalSince(measured) < 30
    else {
      return .unknown
    }
    return value
  }
  @Published var found: [String: SavedTV] = [:]
  var choices: [SavedTV] {
    var remaining = found
    var rows: [SavedTV] = []
    for saved in prefs.saved {
      if let id = saved.identifier,
        let match = remaining.values.first(where: { $0.identifier == id })
      {
        rows.append(match)
        remaining = remaining.filter { $0.value.identifier != id }
      } else if found[saved.host] == nil {
        rows.append(saved)
      } else if saved.identifier == nil, let match = remaining.removeValue(forKey: saved.host) {
        rows.append(match)
      }
    }
    return rows + remaining.values.sorted { $0.name < $1.name }
  }
  @Published var draft = Cue()
  @Published var code = "00:00:00.000"
  @Published var target = Calendar.current.startOfDay(for: Date()).addingTimeInterval(86400)
  @Published var wall = "00:00:00.000"
  @Published var busy = ""
  @Published var info = ""
  @Published var breakWarning = ""
  @Published var failed = false
  @Published var connected = false
  @Published var scheduled: Date?
  @Published var verified = ""
  @Published var timingSaved = false
  @Published var testResult: ResponseTest?
  @Published var completed = 0
  @Published var testCount = 0
  @Published var timingDraft = AlignmentSettings() {
    didSet { timingSaved = false }
  }
  @Published var learnDraft = true { didSet { timingSaved = false } }
  var seekFloor = 0
  private var awaitingStartup = false
  func saveTiming() {
    let value = leadDraft
    guard let x = Double(value.replacingOccurrences(of: ",", with: ".")), x.isFinite, abs(x) <= 3000
    else {
      fail("Enter a value between −3000 and 3000 ms.")
      return
    }
    let old = prefs.lead
    let priorReports = prefs.calibrations
    let priorDelays = prefs.startupDelays
    let prior = prefs.alignment
    let priorManual = prefs.manualLeadDevices
    let key = prefs.timingKey
    if learnDraft {
      if let calibration, calibration.key == key {
        var delays = prefs.startupDelays ?? [:]
        var reports = prefs.calibrations ?? [:]
        reports[key] = calibration
        prefs.calibrations = reports
        delays[key] = calibration.samples
        prefs.startupDelays = delays
      }
      prefs.manualLeadDevices?.remove(key)
    } else if !key.isEmpty {
      var devices = prefs.manualLeadDevices ?? []
      devices.insert(key)
      prefs.manualLeadDevices = devices
    }
    prefs.alignment = timingDraft
    prefs.lead = ResponseTest.number(x)
    if save() {
      leadDraft = prefs.lead
      testResult = nil
      calibration = nil
      timingSaved = true
      failed = false
      info = ""
    } else {
      prefs.lead = old
      prefs.calibrations = priorReports
      prefs.startupDelays = priorDelays
      prefs.alignment = prior
      prefs.manualLeadDevices = priorManual
    }
  }
  @Published var moviePaused = false
  @Published var calibration: Calibration?
  @Published var stoppingCalibration = false
  @Published var playing = false
  @Published var projected = false
  @Published var coarseTiming = false
  var playerService: String?
  @Published var correcting = false
  @Published var timingStatus = "Checking playback…"
  @Published var drift: Int?
  @Published var driftAt: Date?
  @Published var advancedOpen = false
  private var playbackStarted: Date?
  private var beganAtZero = false
  var playbackFPS: Double? { selected?.manualFPS.flatMap(MovieRate.canonical) ?? detected?.fps }
  var settings: AlignmentSettings { prefs.alignment ?? AlignmentSettings() }
  @Published var calendarOpen = false
  @Published var confirmCalibration = false
  @Published var fixPrompt: FixAdvice?
  var prompted = false
  @Published var correctionOffered = false
  func canAttempt(at now: Date) -> Bool {
    playing && !moviePaused && !correcting && busy == "arm" && drift != nil
      && (!coarseTiming || abs(drift ?? 0) >= 1000)
      && goal.timeIntervalSince(now) > 25 && now.timeIntervalSince(driftAt ?? .distantPast) < 3
  }
  func canCorrect(at now: Date) -> Bool {
    canAttempt(at: now) && correctionOffered
      && abs(drift ?? 0) > max(settings.tolerance, seekFloor)
  }
  func advice(at now: Date) -> FixAdvice {
    guard canAttempt(at: now) else { return .unavailable }
    guard canCorrect(at: now) else { return .avoid }
    return !projected && abs(drift ?? 0) >= 1000 ? .strong : .recommended
  }
  var recording = false
  func rememberDelay(_ delay: Double, beginning: Bool) {
    let key = prefs.timingKey
    guard prefs.learnsLead, !key.isEmpty, (0...1000).contains(delay) else { return }
    let profile: WritableKeyPath<Preferences, [String: [Double]]?> =
      beginning ? \.beginningDelays : \.startupDelays
    var timings = prefs[keyPath: profile] ?? [:]
    timings[key] = Array(((timings[key] ?? []) + [delay]).suffix(15))
    prefs[keyPath: profile] = timings
    save()
  }
  func beginHistory() {
    guard !recording, let cue else { return }
    seekFloor = PlaybackTiming.seekFloor(prefs.history ?? [], device: prefs.name)
    if prefs.history == nil { prefs.history = [] }
    prefs.history?.insert(
      SceneRun(
        label: cue.label, title: cue.title, timestamp: cue.seconds, target: goal,
        device: prefs.name, lead: scheduledLead), at: 0)
    prefs.history?[0].tolerance = settings.tolerance
    playbackStarted = nil
    prefs.history?[0].fps = playbackFPS
    recording = true
  }
  func endHistory(_ status: String) {
    guard recording else { return }
    recording = false
    prefs.history?[0].status = status
    save()
  }
  func correctTiming(confirmed: FixAdvice) {
    let current = advice(at: Date())
    guard current != .unavailable, current == confirmed else { return }
    guard let pipe, let drift else { return }
    do {
      try pipe.fileHandleForWriting.write(
        contentsOf: Data((projected ? "correct-estimate\n" : "correct\n").utf8))
      correcting = true
      fixPrompt = nil
      if recording { prefs.history?[0].fixes.append(drift) }
      info = ""
    } catch {
      fail("Couldn’t reach the playback monitor.")
    }
  }
  @Published var onBox = true
  @Published var frame: PlayerPosition?
  @Published var stepping = false
  @Published var wholeSeconds = false
  @Published var network = ""
  @Published var selected: Cue?
  @Published var detected: MovieRate?
  @Published var checkingRate = false
  @Published var live = false
  @Published var pendingDelete: Cue?
  @Published var filter = ""
  @Published var leadDraft = "0" { didSet { timingSaved = false } }
  var lookup: Task<Void, Never>?
  var detection: Task<Void, Never>?
  var preview = false
  var rate: Double { draft.manualFPS ?? detected?.fps ?? MovieRate.fallback }
  var position: Double? { timecode(draft.seconds) == code ? draft.seconds : parseCue(code) }
  func detectRate(_ current: PlayerPosition? = nil) {
    detection?.cancel()
    detected = nil
    checkingRate = false
    let title = (current?.title ?? draft.title).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty else { return }
    let f = current ?? PlayerPosition(title: title, seconds: 0, duration: draft.duration)
    checkingRate = true
    detection = Task {
      if current == nil { do { try await Task.sleep(for: .milliseconds(300)) } catch { return } }
      var source = f
      if current != nil, f.file == nil, onBox, !preview, MacTV.running,
        let local = try? MacTV.read(allowPlaying: true),
        MovieRate.key(local.title) == MovieRate.key(f.title),
        let runtime = f.duration, let localRuntime = local.duration,
        abs(runtime - localRuntime) <= 1
      {
        source.file = local.file
      }
      let result = await MovieRate.detect(source, matchedTrack: f.file == nil && source.file != nil)
      guard !Task.isCancelled else { return }
      detected = result
      if recording, selected?.title == title { prefs.history?[0].fps = playbackFPS }
      checkingRate = false
    }
  }
  @Published var waitingForMovie = false
  @Published var following = true
  func setMovie(_ title: String) {
    stopAutoRead()
    guard draft.title != title else { return }
    wholeSeconds = false
    draft.title = title
    draft.duration = nil
    draft.manualFPS = nil
    frame = nil
    live = false
    info = ""
    failed = false
    detectRate()
  }
  func changePlayer(_ box: Bool) {
    guard onBox != box else { return }
    stopAutoRead()
    wholeSeconds = false
    onBox = box
    frame = nil
    live = false
    info = ""
    failed = false
    detectRate()
    autoRead(explicit: true)
  }
  func home() {
    if busy == "calibrate" {
      cancel()
      return
    }
    if locked { cancel() }
    detection?.cancel()
    page = nil
    info = ""
    failed = false
    live = false
    frame = nil
  }
  func open(_ dest: Sheet) {
    info = ""
    failed = false
    page = dest
    if dest == .settings {
      calibration = nil
      learnDraft = prefs.learnsLead
      timingDraft = settings
      testResult = nil
      leadDraft = prefs.lead
    }
    if dest == .setup {
      host = ""
      searched = false
      found = [:]
    }
  }
  private func markOpened(_ c: Cue) {
    guard let index = prefs.cues.firstIndex(where: { $0.id == c.id }), index > 0 else { return }
    let old = prefs.cues
    let scene = prefs.cues.remove(at: index)
    prefs.cues.insert(scene, at: 0)
    if !save() { prefs.cues = old }
  }
  func togglePin(_ c: Cue) {
    guard let index = prefs.cues.firstIndex(where: { $0.id == c.id }) else { return }
    let old = prefs.cues
    prefs.cues[index].pinned = old[index].pinned != true
    if !save() { prefs.cues = old }
  }
  func show(_ c: Cue) {
    selected = c
    detectRate(PlayerPosition(title: c.title, seconds: c.seconds, duration: c.duration))
    open(.schedule)
    markOpened(c)
    if goal <= Date() { midnight() }
  }
  func midnight() {
    target = Calendar.current.startOfDay(
      for: Calendar.current.date(byAdding: .day, value: 1, to: Date())!)
    wall = "00:00:00.000"
  }
  func selectMinute(_ minute: Date) {
    target = minute
    wall = clock.string(from: target)
  }
  func accept(_ f: PlayerPosition, copyTime: Bool = true) {
    let changed = frame?.title != f.title || frame?.duration != f.duration || frame?.file != f.file
    if draft.title.caseInsensitiveCompare(f.title) != .orderedSame { draft.manualFPS = nil }
    frame = f
    live = true
    draft.title = f.title
    draft.duration = f.duration
    if changed { detectRate(f) }
    if copyTime {
      draft.seconds = f.seconds
      code = timecode(f.seconds)
    }
    failed = false
    info = ""
  }
  var pipe: Pipe?
  var process: Process?
  var activity: NSObjectProtocol?
  var cue: Cue? { selected }
  func goToScene() {
    guard onBox, !editorLocked, let seconds = position, seconds >= 0,
      seconds < Double(draft.duration ?? 360000)
    else {
      fail("Enter a valid scene time.")
      return
    }
    stopAutoRead()
    following = false
    frame = nil
    live = false
    run("preview")
  }
  func schedule() {
    guard let x = selected?.seconds, x > 0 else {
      fail("Use a scene timestamp like 01:23:45.678.")
      return
    }
    guard wallSeconds != nil else {
      fail("Enter a 24-hour time like 20:00 or 20:00:00.500.")
      return
    }
    guard goal.timeIntervalSinceNow > 0 else {
      fail("Choose a future time.")
      return
    }
    guard valid else {
      fail("Use seconds 0–59, milliseconds 0–999 and a lead within ±3000 ms.")
      return
    }
    run("arm")
  }
  var wallSeconds: Double? {
    let text = wall.split(separator: ":").count == 2 ? wall + ":00" : wall
    guard let value = parseCue(text), value < 86400 else { return nil }
    return value
  }
  var goal: Date {
    let c = Calendar.current
    let x = wallSeconds ?? 0
    let local =
      c.date(
        bySettingHour: Int(x) / 3600, minute: Int(x) / 60 % 60, second: Int(x) % 60, of: target)
      ?? target
    return local.addingTimeInterval(x.rounded(.towardZero).distance(to: x))
  }
  var scheduledLead: String {
    goal.addingTimeInterval(-(cue?.seconds ?? 0)) > Date()
      ? prefs.beginningLead : prefs.effectiveLead
  }
  var start: Date {
    let lead = Double(scheduledLead) ?? 0
    return startDate(goal: goal, cue: cue ?? Cue(), lead: abs(lead) <= 3000 ? lead : 0)
  }
  var valid: Bool {
    wallSeconds != nil
      && abs(Double(prefs.lead) ?? .infinity) <= 3000
  }
  var locked: Bool { !busy.isEmpty }
  var isPlan: Bool { ["arm", "demo"].contains(busy) }
  init(preview: Bool = false) {
    self.preview = preview
    if preview { return }
    prefs = Preferences.load()
    target = Calendar.current.date(
      byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date()))!
    if let saved = prefs.nextTarget, saved > Date() {
      target = saved
      let f = DateFormatter()
      f.locale = Locale(identifier: "en_US_POSIX")
      f.dateFormat = "HH:mm:ss.SSS"
      wall = f.string(from: saved)
    }
    host = prefs.host
    connected = !host.isEmpty
    if needsSetup { open(.setup) }
  }
  var needsSetup: Bool { prefs.host.isEmpty && prefs.cues.isEmpty }
  @discardableResult func save() -> Bool {
    if preview { return true }
    do {
      try prefs.save()
      return true
    } catch {
      fail("Couldn’t save settings on this Mac.")
      return false
    }
  }
  func edit(_ c: Cue = Cue()) {
    wholeSeconds = false
    draft = c
    code = timecode(c.seconds)
    frame = nil
    live = false
    onBox = !prefs.host.isEmpty
    open(.editor)
    markOpened(c)
    detectRate()
    following = c.title.isEmpty && c.seconds == 0 && c.label.isEmpty
    autoRead()
  }
  func duplicate(_ c: Cue) {
    var copy = c
    copy.id = UUID()
    copy.pinned = nil
    copy.label += " copy"
    edit(copy)
  }
  func remove(_ c: Cue) {
    let old = prefs.cues
    prefs.cues.removeAll { $0.id == c.id }
    if !save() { prefs.cues = old }
  }
  func commit() {
    guard !waitingForPause else { return }
    guard !editorLocked else { return }
    draft.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !draft.title.isEmpty else {
      fail("Type a movie title or get it from the player.")
      return
    }
    guard let x = position, x > 0, x < Double(draft.duration ?? 360000) else {
      fail("Enter a time after the start and before the end, like 01:23:45.500.")
      return
    }
    stopAutoRead()
    draft.seconds = x
    draft.label = draft.label.trimmingCharacters(in: .whitespacesAndNewlines)
    if draft.label.isEmpty { draft.label = "Scene at " + timecode(x) }
    let old = prefs.cues
    if let index = old.firstIndex(where: { $0.id == draft.id }) {
      prefs.cues[index] = draft
    } else {
      prefs.cues.insert(draft, at: 0)
    }
    guard save() else {
      prefs.cues = old
      return
    }
    filter = ""
    home()
  }
  func fail(_ message: String) {
    failed = true
    info = message
  }
  func finish() {
    breakWarning = ""
    moviePaused = false
    stoppingCalibration = false
    stepping = false
    correcting = false
    if autoReading {
      waitingForMovie = false
      live = false
    }
    if busy == "scan" { browser.stop() }
    busy = ""
    scheduled = nil
    verified = ""
    playing = false
    drift = nil
    driftAt = nil
    correctionOffered = false
    fixPrompt = nil
    prompted = false
    if let activity {
      ProcessInfo.processInfo.endActivity(activity)
      self.activity = nil
    }
    try? pipe?.fileHandleForWriting.close()
    pipe = nil
    process = nil
  }
  func cancel() {
    if busy == "calibrate", let process, process.isRunning {
      if !stoppingCalibration {
        stoppingCalibration = true
        process.terminate()
      }
      return
    }
    endHistory(playing ? "Stopped" : "Canceled")
    lookup?.cancel()
    let wasPaused = moviePaused
    let playingMonitor = playing && busy != "demo" && !moviePaused
    let pause = playing && busy == "demo"
    if let process, process.isRunning { process.terminate() }
    finish()
    info =
      wasPaused
      ? "Monitoring stopped. Movie paused."
      : playingMonitor ? "Monitoring stopped. Playback continues." : "Canceled."
    failed = false
    if pause { run("pause") }
  }
  func run(_ mode: String) {
    guard !locked else { return }
    failed = false
    info = ""
    if mode == "test" || mode == "calibrate" {
      calibration = nil
      timingSaved = false
      testResult = nil
      completed = 0
      testCount = 0
      activity = ProcessInfo.processInfo.beginActivity(
        options: [.userInitiated], reason: "Measuring Apple TV response time")
    }
    if mode == "scan" {
      statusReadings.removeAll()
      found = [:]
      searched = false
    }
    if mode == "connect" { host = host.trimmingCharacters(in: .whitespacesAndNewlines) }

    if ["arm", "demo"].contains(mode) {
      guard !prefs.host.isEmpty else {
        fail("Choose your Apple TV first.")
        return
      }
      guard cue != nil, valid else {
        fail("Check your cue, seconds, milliseconds and lead.")
        return
      }
      if mode != "demo" {
        beginHistory()
        prefs.nextTarget = goal
        save()
      }
      activity = ProcessInfo.processInfo.beginActivity(
        options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Apple TV playback timer")
    }
    busy = mode
    var payload: [String: Any] = [
      "mode": mode, "host": mode == "connect" ? host : prefs.host,
      "title": cue?.title ?? "", "cue": cue?.seconds ?? 0,
      "duration": cue?.duration ?? 0, "start": start.timeIntervalSince1970,
      "goal": goal.timeIntervalSince1970,
    ]
    if mode == "calibrate" { payload["full"] = page == .schedule }
    if mode == "arm" {
      payload["resumeLead"] = (Double(prefs.effectiveLead) ?? 0) / 1000
      payload["learnStart"] = prefs.learnsLead
      if prefs.learnsLead {
        payload["recentStarts"] = Array((prefs.startupDelays?[prefs.timingKey] ?? []).suffix(7))
      }
      payload["tolerance"] = settings.tolerance
      payload["fps"] = playbackFPS ?? MovieRate.fallback
    }
    if mode == "scan" {
      payload["savedHosts"] = prefs.saved.flatMap { [$0.host, $0.hostname].compactMap { $0 } }
      browser.start { [weak self] event in self?.handle(event, "scan") }
    } else {
      let address = mode == "connect" ? host : prefs.host
      let saved = prefs.saved.first { $0.host == address || $0.hostname == address }
      payload["identifier"] =
        mode == "connect" ? (found[address]?.identifier ?? saved?.identifier) : saved?.identifier
    }
    if mode == "read" || mode == "auto" || mode == "watch" { payload["title"] = "" }
    if mode == "preview" {
      payload["coarse"] = wholeSeconds
      payload["service"] = playerService
      payload["title"] = draft.title
      payload["cue"] = position
      payload["duration"] = draft.duration ?? 0
      info = "Finding the scene…"
    }
    if mode == "arm", start > Date() { scheduled = start }
    if isPlan { network = "Checking network…" }
    let p = Process()
    let out = Pipe()
    let input = Pipe()
    process = p
    p.executableURL = Bundle.main.resourceURL!.appendingPathComponent("PetrovaRemote/PetrovaRemote")
    p.standardInput = input
    p.standardOutput = out
    do {
      let data = try JSONSerialization.data(withJSONObject: payload)
      try p.run()
      try input.fileHandleForWriting.write(contentsOf: data + Data([10]))
      self.pipe = input
    } catch {
      if p.isRunning { p.terminate() }
      endHistory("Failed")
      finish()
      fail(error.localizedDescription)
      return
    }
    Task {
      do {
        for try await line in out.fileHandleForReading.bytes.lines {
          guard self.process === p else { return }
          guard let e = try? JSONDecoder().decode(Event.self, from: Data(line.utf8)) else {
            continue
          }
          handle(e, mode)
        }
      } catch { if self.process === p { fail(error.localizedDescription) } }
      if self.process === p {
        endHistory("Disconnected")
        finish()
        fail("Remote helper stopped. Reconnect to Apple TV.")
      }
    }
  }
  func handle(_ e: Event, _ mode: String) {
    switch e.event {
    case "connected":
      connected = true
      if let ip = e.host, let power = e.power { statusReadings[ip] = (power, Date()) }
      if mode == "connect" || prefs.saved.first?.identifier == nil {
        let ip = e.host ?? host
        if prefs.host != ip { testResult = nil }
        let previous = prefs.saved.first { e.identifier != nil && $0.identifier == e.identifier }
        let alias =
          mode == "connect" && host != ip ? host : (found[ip]?.hostname ?? previous?.hostname)
        prefs.remember(
          SavedTV(host: ip, name: e.name ?? "Apple TV", identifier: e.identifier, hostname: alias))
        save()
      }
    case "idle":
      if mode == "auto" && draft.title.isEmpty && MacTV.running,
        let local = try? MacTV.read(allowPlaying: true)
      {
        stopAutoRead()
        onBox = false
        receive(local)
        tryMacSnapshot()
        return
      }
      wholeSeconds = false
      waitingForMovie = true
      live = false
      frame = nil
    case "interrupted":
      endHistory("Playback interrupted")
      finish()
      fail((e.text ?? "Playback changed.") + " Monitoring stopped.")
    case "break":
      live = false
      frame = nil
      breakWarning = e.text ?? "Check for an ad break."
    case "movie":
      breakWarning = ""
      if playerService != e.service { wholeSeconds = false }
      playerService = e.service
      waitingForMovie = false
      guard let name = e.name else {
        fail("No movie found.")
        return
      }
      if let x = e.position, e.phase == "Paused" || e.phase == "Playing", x.isFinite, x >= 0,
        x < Double(e.duration ?? 360000)
      {
        receive(
          PlayerPosition(title: name, seconds: x, duration: e.duration, paused: e.phase == "Paused")
        )
      } else {
        frame = nil
        live = false
        guard following else { return }
        if draft.title != name {
          draft.manualFPS = nil
          draft.seconds = 0
          code = timecode(0)
        }
        draft.title = name
        draft.duration = e.duration
        detectRate()
        info = "Pause the movie to capture its time."
      }
    case "wholeSeconds":
      stepping = false
      wholeSeconds = true
      info = ""
      failed = false
      if let current = frame?.seconds, let target = e.position, position == current {
        setFrameTime(target)
      }
    case "stepped":
      if let f = frame, let x = e.position {
        frame = PlayerPosition(title: f.title, seconds: x, duration: f.duration)
      }
      stepping = false
      info = ""
    case "stepFailed":
      stepping = false
      fail(e.text ?? "Couldn’t confirm the frame.")
    case "previewed":
      guard let actual = e.position else { return }
      if e.coarse == true { wholeSeconds = true }
      frame = PlayerPosition(title: draft.title, seconds: actual, duration: draft.duration)
      live = true
      info =
        abs(actual - (position ?? actual)) > 0.002
        ? (wholeSeconds
          ? "The player rounded the preview. Your scene time is unchanged."
          : "Apple TV paused near the scene. Check the picture.") : ""
    case "ping":
      if let ms = e.position, let median = e.median {
        network = String(format: "TV ping %.1f ms · rolling median %.1f ms", ms, median)
      } else {
        network = "TV ping unavailable"
      }
    case "found":
      if let ip = e.host {
        if let power = e.power, power != .unknown { statusReadings[ip] = (power, Date()) }
        found[ip] = SavedTV(
          host: ip, name: e.name ?? "Apple TV", identifier: e.identifier ?? found[ip]?.identifier,
          hostname: e.hostname ?? found[ip]?.hostname)
      }
    case "progress":
      completed = e.completed ?? 0
      testCount = e.total ?? 0
    case "calibration":
      guard let samples = e.samples, let checks = e.checks,
        samples.count == 6, checks.count == 4, let lead = e.recommended,
        let estimate = PlaybackTiming.lead(samples), abs(lead - estimate) < 0.01
      else {
        fail("Couldn’t verify the calibration.")
        return
      }
      guard !stoppingCalibration else { return }
      let key = prefs.timingKey
      var result = Calibration(key: key, samples: samples, checks: checks, lead: lead)
      if page == .schedule {
        guard let starts = e.beginningSamples, starts.count == 6,
          let trials = e.beginningChecks, trials.count == 4,
          let first = PlaybackTiming.lead(starts),
          (starts + trials + samples + checks).allSatisfy(\.isFinite)
        else {
          fail("Couldn’t verify both timings. Previous settings kept.")
          return
        }
        result.beginningSamples = starts
        result.beginningChecks = trials
        let prior = prefs
        var reports = prefs.calibrations ?? [:]
        var beginnings = prefs.beginningDelays ?? [:]
        var resumes = prefs.startupDelays ?? [:]
        reports[key] = result
        beginnings[key] = starts
        resumes[key] = samples
        prefs.calibrations = reports
        prefs.beginningDelays = beginnings
        prefs.startupDelays = resumes
        prefs.manualLeadDevices?.remove(key)
        guard save() else {
          prefs = prior
          return
        }
        info =
          "Saved leads · Start \(ResponseTest.number(first)) ms · Resume \(ResponseTest.number(lead)) ms"
      } else {
        learnDraft = true
        info = ""
      }
      calibration = result
    case "latency":
      if let trip = e.roundTrip, let recommendation = e.recommended {
        testResult = ResponseTest(
          roundTrip: trip, recommended: recommendation, followUp: e.followUp)
      }
    case "arrival":
      if recording, let offset = e.offset {
        prefs.history?[0].offset = offset
        prefs.history?[0].projected = e.projected == true
        prefs.history?[0].coarse = e.coarse
        endHistory("Completed")
      }
    case "autoFix":
      correcting = true
      fixPrompt = nil
      correctionOffered = false
      if recording, let offset = e.offset { prefs.history?[0].fixes.append(offset) }
    case "corrected":
      correcting = false
      drift = nil
      driftAt = nil
      correctionOffered = false
      if let text = e.text {
        fail(text)
      } else {
        info = ""
        failed = false
      }
    case "drift":
      if e.phase == "Paused" {
        moviePaused = true
        awaitingStartup = false
        correcting = false
        drift = nil
        driftAt = nil
        fixPrompt = nil
        correctionOffered = false
        info = ""
        failed = false
        return
      }
      if moviePaused {
        guard e.phase == "Playing" else { return }
        moviePaused = false
        prompted = false
      }
      guard !correcting else { return }
      coarseTiming = e.coarse == true
      projected = e.projected == true
      timingStatus =
        e.text ?? (projected ? "Estimated from an older reading" : "Waiting for Apple TV…")
      drift = e.offset
      driftAt = Date()
      correctionOffered = e.correctable == true
      if awaitingStartup, !projected || e.startupMS != nil, let offset = drift {
        awaitingStartup = false
        if recording, prefs.learnsLead, !coarseTiming, e.phase == "Playing",
          let began = playbackStarted, Date().timeIntervalSince(began) < 8,
          let run = prefs.history?.first, run.fixes.isEmpty, let lead = Double(run.lead)
        {
          rememberDelay(e.startupMS ?? (lead - Double(offset)), beginning: beganAtZero)
        }
      }
      if recording, e.phase == "Playing", !coarseTiming, let restart = e.restartMS {
        rememberDelay(restart, beginning: false)
      }
      let level = advice(at: Date())
      if fixPrompt != level { fixPrompt = nil }
      if level == .strong && !prompted {
        prompted = true
        fixPrompt = level
      }
    case "syncing": scheduled = nil
    case "plan":
      scheduled = Date(timeIntervalSince1970: e.when ?? 0)
      verified = timecode(e.position ?? 0)
      info = ""
    case "played":
      beganAtZero = e.position == 0
      coarseTiming = false
      awaitingStartup = recording
      playing = true
      if recording && playbackStarted == nil { playbackStarted = Date() }
      info = mode == "demo" ? "Playing for eight seconds…" : ""
    case "info": info = e.text ?? ""
    case "error":
      endHistory("Failed")
      if mode == "auto" && !live && frame == nil {
        finish()
        if draft.title.isEmpty && position == 0 { tryMacSnapshot() }
        return
      }
      if mode == "read" { live = false }
      if mode == "connect" { connected = !prefs.host.isEmpty }
      finish()
      fail(e.text ?? "Try reconnecting.")
    case "done":
      endHistory("Time unavailable")
      finish()
      if mode == "preview", page == .editor {
        let result = info
        autoRead(explicit: true)
        if !failed { info = result }
      }
      if mode == "calibrate" && calibration == nil && !failed { info = "Calibration canceled." }
      if mode == "test" {
        info = ""
        if testResult == nil { fail("No result. Run the test again.") }
      }
      if mode == "scan" {
        searched = true
        for tv in prefs.saved where found[tv.host] == nil {
          statusReadings[tv.host] = (.unavailable, Date())
        }
      }
      if mode == "connect" && page == .setup { home() }
    default: break
    }
  }
}
