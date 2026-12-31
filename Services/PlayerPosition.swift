import AppKit

struct PlayerPosition {
  let title: String
  let seconds: Double
  let duration: Int?
  var file: URL? = nil
  var paused = true
}

// The Mac TV app owns the image. Only ask it for playback transport and metadata.
@MainActor enum MacTV {
  enum Status: Error { case idle }
  struct Problem: LocalizedError {
    var detail: String
    var errorDescription: String? { detail }
    init(_ detail: String) { self.detail = detail }
  }
  static func command(_ body: String) throws -> NSAppleEventDescriptor {
    guard
      NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TV").isEmpty
        == false
    else { throw Problem("Open and pause the movie in the TV app on this Mac first.") }
    let script = NSAppleScript(
      source: "with timeout of 4 seconds\ntell application id \"com.apple.TV\"\n" + body
        + "\nend tell\nend timeout")
    var error: NSDictionary?
    guard let result = script?.executeAndReturnError(&error), error == nil else {
      if (error?[NSAppleScript.errorNumber] as? Int) == -1743 {
        throw Problem(
          "Allow Petrova to control TV in System Settings → Privacy & Security → Automation.")
      }
      throw Problem("TV did not expose this movie’s position. Try the Apple TV box instead.")
    }
    return result
  }
  static var running: Bool {
    !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TV").isEmpty
  }
  static func read(allowPlaying: Bool = false) throws -> PlayerPosition {
    let result = try command(
      """
      set isPaused to (player state is paused)
      if not isPaused and player state is not playing then return "pause"
      set movieTrack to current track
      set movieFile to ""
      try
          set movieAlias to location of movieTrack as alias
          set movieFile to POSIX path of movieAlias
      end try
      set movieLength to 0
      try
          set movieLength to duration of movieTrack as real
      end try
      return {name of movieTrack, player position as real, movieLength, movieFile, isPaused}
      """)
    if result.stringValue == "pause" { throw Status.idle }
    guard result.numberOfItems == 5, let paused = result.atIndex(5)?.booleanValue,
      allowPlaying || paused, let title = result.atIndex(1)?.stringValue,
      let x = result.atIndex(2)?.doubleValue, x.isFinite, x >= 0
    else { throw Problem("Pause the movie in the Mac TV app, then read again.") }
    let length = result.atIndex(3)?.doubleValue ?? 0
    let path = result.atIndex(4)?.stringValue ?? ""
    return PlayerPosition(
      title: title, seconds: x, duration: length > 0 && length < 1e6 ? Int(length) : nil,
      file: path.hasPrefix("/") ? URL(fileURLWithPath: path) : nil, paused: paused)
  }
}
