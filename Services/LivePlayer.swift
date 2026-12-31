import SwiftUI

extension Desk {
  var autoReading: Bool { ["auto", "watch", "macWatch"].contains(busy) }
  var moviePrompt: String? {
    guard autoReading, draft.title.isEmpty, frame == nil else { return nil }
    let player = onBox ? (prefs.name.isEmpty ? "Apple TV" : prefs.name) : "the Mac TV app"
    return waitingForMovie ? "Start a movie on " + player : "Checking " + player + "…"
  }
  var editorLocked: Bool { stepping || (locked && !autoReading) }

  func setFrameTime(_ seconds: Double) {
    guard seconds.isFinite, seconds >= 0, seconds < Double(draft.duration ?? 360000) else {
      fail("Reached the edge of the movie.")
      return
    }
    following = false
    draft.seconds = seconds
    code = timecode(seconds)
    failed = false
    info = ""
  }

  func stepFrame(_ direction: Int) {
    if wholeSeconds, onBox, !editorLocked, let position, abs(direction) == 1 {
      setFrameTime(position + Double(direction) / rate)
      return
    }
    guard onBox, live, let f = frame, f.paused, !stepping, !checkingRate,
      let pipe, abs(direction) == 1
    else { return }
    let request: [String: Any] = [
      "frameStep": direction, "fps": rate, "title": f.title,
      "duration": f.duration ?? draft.duration ?? 0, "position": f.seconds,
    ]
    do {
      let data = try JSONSerialization.data(withJSONObject: request)
      try pipe.fileHandleForWriting.write(contentsOf: data + Data([10]))
      following = false
      stepping = true
      failed = false
      info = ""
    } catch {
      fail("Reconnect to Apple TV and try again.")
    }
  }

  var waitingForPause: Bool { live && following && frame?.paused == false }
  func useThisTime() {
    guard live, let frame else { return }
    following = false
    accept(frame)
  }

  func refreshPlayer() {
    stopAutoRead()
    following = draft.title.isEmpty && position == 0
    info = ""
    failed = false
    autoRead(explicit: true)
  }

  func stopAutoRead() {
    guard autoReading else { return }
    lookup?.cancel()
    if let process, process.isRunning { process.terminate() }
    finish()
    live = false
  }

  func autoRead(explicit: Bool = false) {
    guard !preview, page == .editor, !locked else { return }
    if onBox && (explicit || (status(prefs.host) != .asleep && status(prefs.host) != .unavailable))
    {
      run(explicit ? "watch" : "auto")
    } else {
      tryMacSnapshot(explicit: explicit)
    }
  }

  func tryMacSnapshot(explicit: Bool = false) {
    guard !preview, page == .editor else { return }
    guard MacTV.running else {
      if explicit { fail("Open a movie in the Mac TV app.") }
      return
    }
    busy = "macWatch"
    lookup = Task {
      do {
        while !Task.isCancelled {
          do {
            let snapshot = try MacTV.read(allowPlaying: true)
            onBox = false
            waitingForMovie = false
            receive(snapshot)
          } catch MacTV.Status.idle {
            waitingForMovie = true
            frame = nil
            live = false
          }
          try await Task.sleep(for: .milliseconds(waitingForMovie ? 300 : 50))
        }
      } catch {
        guard !Task.isCancelled else { return }
        let wasLive = live
        stopAutoRead()
        if explicit || wasLive { fail(error.localizedDescription) }
      }
    }
  }

  func receive(_ snapshot: PlayerPosition) {
    if !following {
      guard MovieRate.key(snapshot.title) == MovieRate.key(draft.title),
        abs((snapshot.duration ?? draft.duration ?? 0) - (draft.duration ?? snapshot.duration ?? 0))
          <= 1
      else {
        frame = nil
        live = false
        return
      }
      if frame == nil { detectRate(snapshot) }
      frame = snapshot
      live = true
      return
    }
    accept(snapshot, copyTime: snapshot.paused)
    if snapshot.paused { following = false }
  }

}
