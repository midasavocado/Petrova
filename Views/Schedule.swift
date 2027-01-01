import SwiftUI

struct SchedulePage: View {
  @AppStorage("hideAdReminder") private var hideAdReminder = false
  @ObservedObject var d: Desk
  var body: some View {
    if let c = d.cue {
      VStack(alignment: .leading, spacing: 6) {
        Text(c.label).font(.title.bold()).lineLimit(2)
        Text(c.title + "  ·  " + timecode(c.seconds)).foregroundStyle(.secondary).lineLimit(1)
      }
      if d.prefs.host.isEmpty {
        Notice(d: d)
        Button("Connect Apple TV") { d.open(.setup) }.buttonStyle(MainButton())
      } else if d.busy == "calibrate" {
        let returning = d.stoppingCalibration || d.completed >= 20
        VStack(alignment: .leading, spacing: 14) {
          Text(returning ? "Returning to your spot…" : "Calibrating \(d.prefs.name)").font(
            .headline)
          ProgressView(value: Double(d.completed), total: 20)
          if !returning {
            HStack {
              Text(d.completed < 12 ? "Measuring" : "Checking accuracy")
              Spacer()
              Text("\(d.completed) of 20").monospacedDigit()
            }.foregroundStyle(.secondary)
            Button("Cancel calibration") { d.cancel() }
          }
        }
      } else {
        VStack(alignment: .leading, spacing: 12) {
          HStack {
            Text("Scene time · 24-hour").font(.headline)
            Spacer()
            Button {
              d.calendarOpen.toggle()
            } label: {
              Label(d.target.formatted(date: .abbreviated, time: .omitted), systemImage: "calendar")
            }.popover(isPresented: $d.calendarOpen) {
              VStack {
                DatePicker(
                  "Date", selection: $d.target, in: Calendar.current.startOfDay(for: Date())...,
                  displayedComponents: .date
                )
                .datePickerStyle(.graphical).labelsHidden()
                HStack {
                  Button("Today") {
                    d.target = Date()
                    d.calendarOpen = false
                  }
                  Button("Tomorrow") {
                    d.target = Calendar.current.date(byAdding: .day, value: 1, to: Date())!
                    d.calendarOpen = false
                  }
                  Spacer()
                  Button("Done") { d.calendarOpen = false }.buttonStyle(.borderedProminent)
                }
              }.padding().frame(width: 310)
            }
          }
          TimePicker(value: $d.wall, clock: true)
          HStack {
            Button("Next midnight") { d.midnight() }
            TimelineView(.periodic(from: .now, by: 1)) { tick in
              let minute = nextMinute(after: tick.date)
              Button("Next minute · " + clock.string(from: minute).prefix(5)) {
                d.selectMinute(minute)
              }
              .monospacedDigit().help("First full minute at least 20 seconds away.")
            }
            Spacer()
            Text(d.goal.formatted(.dateTime.hour(.twoDigits(amPM: .abbreviated)).minute().second()))
              .font(.callout).foregroundStyle(.secondary).monospacedDigit()
          }
        }.padding(16).background(
          Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
        TimelineView(.periodic(from: .now, by: 1)) { tick in
          let seek = d.start <= tick.date
          let invalid = d.wallSeconds == nil || d.goal <= tick.date
          VStack(alignment: .leading, spacing: 12) {
            HStack {
              Label(d.prefs.name, systemImage: "appletv.fill").font(.headline)
              Spacer()
              Button("Calibrate…") { d.confirmCalibration = true }
                .alert("Calibrate \(d.prefs.name)?", isPresented: $d.confirmCalibration) {
                  Button("Calibrate") { d.run("calibrate") }
                  Button("Cancel", role: .cancel) {}
                } message: {
                  Text(
                    "Pause “\(c.title)” with more than a minute left. Petrova will test 10 starts and 10 resumes, return to your spot, then save automatic timing for this Apple TV. Allow about two minutes."
                  )
                }
            }
            if !d.info.isEmpty {
              Notice(d: d)
            }
            if invalid {
              Text("Choose a future time.").foregroundStyle(.secondary)
            } else if d.info.isEmpty {
              Text("Open “\(c.title)” on Apple TV.")
                .fixedSize(horizontal: false, vertical: true)
              if !seek {
                Text(
                  "Starts " + d.start.formatted(date: .abbreviated, time: .omitted) + " · "
                    + clock.string(from: d.start)
                ).foregroundStyle(.secondary)
              }
            }
            if !hideAdReminder {
              HStack(alignment: .firstTextBaseline, spacing: 12) {
                Label(
                  "Ads can delay your scene.",
                  systemImage: "exclamationmark.triangle.fill"
                )
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Don’t show again") { hideAdReminder = true }.buttonStyle(.link).fixedSize()
              }.font(.callout)
            }
            Button("Schedule Playback") { d.schedule() }
              .buttonStyle(MainButton()).disabled(invalid)
          }
        }
        Button("Edit scene") { d.edit(c) }.buttonStyle(.link)
      }
    }
  }
}
struct TimerPage: View {
  @ObservedObject var d: Desk
  var body: some View {
    VStack(spacing: 18) {
      Label(d.prefs.name, systemImage: "appletv.fill").foregroundStyle(.secondary)
      Text(d.cue?.label ?? "Playback").font(.title.bold())
      if let when = d.scheduled {
        if d.playing {
          if d.busy == "demo" {
            Text("Rehearsal playing").font(.title2)
          } else {
            Text(d.moviePaused ? "Time until target" : "Scene in").foregroundStyle(.secondary)
            SceneCountdown(goal: d.goal)
            if d.moviePaused {
              Label("Movie paused", systemImage: "pause.circle.fill").font(.title2.bold())
              Text("Resume on Apple TV to check timing.").foregroundStyle(.secondary)
            } else {
              TimingAdvice(d: d)
            }
          }
        } else {
          TimelineView(.animation) { tick in
            VStack(spacing: 6) {
              Text(when > tick.date ? "Playback starts in" : "Waiting for Apple TV…")
                .foregroundStyle(.secondary)
              Text(countdownText(when.timeIntervalSince(tick.date))).font(
                .system(size: 46, weight: .medium, design: .rounded)
              ).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            }
          }
          Text("Play at " + clock.string(from: when)).monospacedDigit()
        }
      } else {
        ProgressView().controlSize(.small)
        if d.info.isEmpty {
          Text(d.busy == "demo" ? "Checking the paused movie…" : "Syncing playback…")
        }
      }
      Notice(d: d)
      Text(d.network).font(.callout).foregroundStyle(.secondary).monospacedDigit()
      Button(
        d.playing ? (d.busy == "demo" ? "Pause rehearsal" : "Stop monitoring") : "Cancel timer"
      ) { d.cancel() }.controlSize(.large)
    }.frame(maxWidth: .infinity).padding(.vertical, 12)
  }
}
