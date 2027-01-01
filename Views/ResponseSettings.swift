import SwiftUI

struct ResponseSettings: View {
  @ObservedObject var d: Desk

  var body: some View {
    Text("Playback timing").font(.title.bold())
    if d.prefs.host.isEmpty {
      Button("Connect Apple TV") { d.open(.setup) }.buttonStyle(MainButton())
    } else {
      Label(d.prefs.name, systemImage: "appletv.fill").lineLimit(1).foregroundStyle(.secondary)
      if d.locked {
        VStack(spacing: 12) {
          if d.testCount > 0 {
            HStack {
              Text(
                d.busy == "calibrate"
                  ? (d.stoppingCalibration || d.completed == 10
                    ? "Restoring movie…"
                    : d.completed < 6 ? "Measuring playback" : "Checking accuracy")
                  : "Testing response time")
              Spacer()
              Text("\(d.completed) of \(d.testCount)").monospacedDigit().foregroundStyle(.secondary)
            }
            ProgressView(value: Double(d.completed), total: Double(d.testCount))
          } else {
            Text("Connecting…")
          }
          Button("Cancel test") { d.cancel() }.disabled(d.stoppingCalibration || d.completed == 10)
        }.frame(maxWidth: .infinity)
      } else {
        Toggle("Learn timing from playback", isOn: $d.learnDraft)
        HStack {
          Text("Play early by")
          if d.learnDraft, let measured = d.calibration?.lead ?? d.prefs.measuredLead {
            Text(ResponseTest.number(measured)).monospacedDigit().fontWeight(.semibold)
          } else {
            TextField("0", text: $d.leadDraft).frame(width: 80).monospacedDigit()
              .onSubmit { d.saveTiming() }
          }
          Text("ms")
          Spacer()
          Button("Calibrate resumes") { d.run("calibrate") }.buttonStyle(.borderedProminent).help(
            "Pause a movie with at least a minute left. Runs 10 starts and returns to your position."
          )
        }
        if d.learnDraft,
          let beginning = PlaybackTiming.lead(d.prefs.beginningDelays?[d.prefs.timingKey] ?? [])
        {
          Text("Starting at 00:00 · " + ResponseTest.number(beginning) + " ms lead")
            .font(.callout).foregroundStyle(.secondary).monospacedDigit()
        }
        if d.testResult == nil,
          let result = d.calibration ?? d.prefs.calibrations?[d.prefs.timingKey]
        {
          VStack(alignment: .leading, spacing: 8) {
            Text("Resume lead · " + ResponseTest.number(result.lead) + " ms lead").font(
              .headline)
            if let checks = result.beginningChecks {
              Text("From 00:00 · \(checks.filter { abs($0) <= 5 }.count) of 4 within ±5 ms")
                .font(.callout)
              Text("Resumes").font(.callout.bold())
            }
            HStack {
              ForEach([5, 10, 20], id: \.self) { ms in
                VStack {
                  Text("\(result.hits(ms)) of 4").font(.headline)
                  Text("within ±\(ms) ms").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity)
              }
            }
          }.padding(12).background(
            Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        } else if let result = d.testResult {
          VStack(spacing: 10) {
            HStack {
              Text("Recommended lead").font(.headline)
              Spacer()
              Button("Use " + result.suggestion + " ms") {
                d.learnDraft = false
                d.leadDraft = result.suggestion
              }
              .disabled(!d.learnDraft && Double(d.leadDraft) == Double(result.suggestion))
            }
            line("First round trip", ResponseTest.number(result.roundTrip))
            if let second = result.followUp { line("3 seconds later", ResponseTest.number(second)) }
          }.padding(14).background(
            Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        } else {
          Text(
            "Pause a movie first. Calibration plays and pauses it 10 times, then returns to your spot."
          ).foregroundStyle(.secondary).font(.callout)
        }
      }
    }
    if !d.locked {
      Divider()
      AdvancedTiming(d: d)
      if d.advancedOpen && !d.prefs.host.isEmpty {
        Button("Test remote response") { d.run("test") }.buttonStyle(.link).help(
          "Sends Pause twice.")
      }
      Button {
        d.saveTiming()
      } label: {
        if d.timingSaved {
          Label("Changes saved", systemImage: "checkmark")
        } else {
          Text("Save Changes")
        }
      }.buttonStyle(MainButton()).keyboardShortcut("s").disabled(d.timingSaved)
    }
  }

  func line(_ name: String, _ value: String) -> some View {
    HStack {
      Text(name)
      Spacer()
      Text(value + " ms").monospacedDigit()
    }.foregroundStyle(.secondary)
  }
}
