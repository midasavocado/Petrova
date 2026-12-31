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
  case unavailable = "Unavailable"
  case avoid = "Not recommended"
  case recommended = "Recommended"
  case strong = "Highly recommended"
  var id: String { rawValue }
  var color: Color {
    switch self {
    case .strong: return .orange
    case .recommended: return .green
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
          if d.projected {
            Text(d.timingStatus).font(.callout).foregroundStyle(.secondary)
          } else if level != .unavailable {
            HStack(spacing: 12) {
              Button("Attempt fix") { d.fixPrompt = level }.controlSize(.large)
              Label {
                Text(level.rawValue)
              } icon: {
                Image(
                  systemName: level == .strong ? "exclamationmark.triangle.fill" : "circle.fill"
                )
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
        title: Text(level.rawValue),
        message: Text(
          level == .avoid
            ? "The difference is small or still changing. A skip could make it worse."
            : "The movie will keep playing. You may see a brief jump."),
        primaryButton: .default(Text(level == .avoid ? "Try anyway" : "Attempt fix")) {
          d.correctTiming(confirmed: level)
        },
        secondaryButton: .cancel(Text("Keep playing")))
    }
  }
}
