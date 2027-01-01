import SwiftUI

struct SceneCountdown: View {
  let goal: Date
  var body: some View {
    TimelineView(.animation) { tick in
      Text(countdownText(goal.timeIntervalSince(tick.date)))
        .font(.system(size: 46, weight: .medium, design: .rounded))
        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
    }
  }
}

enum FixAdvice: String, Identifiable {
  case unavailable, avoid, recommended, strong
  var id: String { rawValue }
  var label: String {
    switch self {
    case .strong, .recommended: return "Recommended"
    case .avoid: return "Not recommended"
    case .unavailable: return "Unavailable"
    }
  }
  var color: Color {
    switch self {
    case .strong, .recommended: return .green
    case .avoid: return .yellow
    case .unavailable: return .secondary
    }
  }
}

struct TimingAdvice: View {
  @ObservedObject var d: Desk
  var body: some View {
    TimelineView(.periodic(from: .now, by: 0.25)) { tick in
      let level = d.advice(at: tick.date)
      VStack(spacing: 14) {
        if d.correcting {
          Text("Adjusting playback…").foregroundStyle(.secondary)
        } else if let ms = d.drift, tick.date.timeIntervalSince(d.driftAt ?? .distantPast) < 3 {
          VStack(spacing: 4) {
            Text(
              d.coarseTiming
                ? SceneRun.secondsEstimate(ms)
                : ms == 0
                  ? (d.projected ? "~0 ms" : "On time")
                  : "~\(abs(ms)) ms " + (ms > 0 ? "ahead" : "behind")
            )
            .font(.title2.bold()).monospacedDigit()
            .help("Estimated from the player. Screen delay is excluded.")
            if d.coarseTiming {
              Text("Player reports whole seconds").font(.callout).foregroundStyle(.secondary)
            } else if ms != 0 {
              Text(MovieRate.frameOffset(ms, fps: d.playbackFPS))
                .font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
          }
          if level != .unavailable {
            HStack(spacing: 12) {
              Button("Attempt fix") { d.fixPrompt = level }.controlSize(.large)
              Label {
                Text(level.label)
              } icon: {
                Image(systemName: "circle.fill")
                  .foregroundStyle(level.color).font(.caption)
              }.font(.callout.weight(.medium))
            }
          }
        } else if !d.failed {
          Text(
            d.driftAt == nil
              ? "Checking playback…" : d.drift == nil ? d.timingStatus : "Refreshing timing…"
          )
          .foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
      }
      .onChange(of: level) { _, next in
        if d.fixPrompt != next { d.fixPrompt = nil }

      }
    }
    .alert(item: $d.fixPrompt) { level in
      Alert(
        title: Text(level.label),
        message: Text(
          level == .avoid
            ? "The movie will pause briefly and restart on schedule. A small offset could get worse."
            : "The movie will pause briefly and restart on schedule."),
        primaryButton: .default(Text(level == .avoid ? "Try anyway" : "Attempt fix")) {
          d.correctTiming(confirmed: level)
        },
        secondaryButton: .cancel(Text("Cancel")))
    }
  }
}
