import SwiftUI

struct History: View {
  @ObservedObject var d: Desk
  var body: some View {
    Text("Scene history").font(.title.bold())
    if let entries = d.prefs.history, !entries.isEmpty {
      ScrollView {
        LazyVStack(spacing: 12) {
          ForEach(entries) { item in
            VStack(alignment: .leading, spacing: 8) {
              HStack {
                Text(item.label).font(.headline).lineLimit(1)
                Spacer()
                if let offset = item.offset, item.coarse == true {
                  Text(SceneRun.secondsEstimate(offset, history: true)).foregroundStyle(.secondary)
                } else if let offset = item.offset {
                  Text(SceneRun.difference(offset)).fontWeight(.semibold).monospacedDigit()
                    .foregroundStyle(
                      abs(offset) <= (item.tolerance ?? 20) ? Color.green : Color.orange)
                } else {
                  Text(item.status).foregroundStyle(.secondary)
                }
              }
              if let offset = item.offset, offset != 0, item.coarse != true {
                Text(MovieRate.frameOffset(offset, fps: item.fps)).font(.caption)
                  .foregroundStyle(.secondary).monospacedDigit()
              }
              Text(item.title + " · " + timecode(item.timestamp)).lineLimit(1)
              Text(item.target.formatted(date: .abbreviated, time: .omitted) + " · " + item.device)
                .foregroundStyle(.secondary)
              Divider()
              row("Target", item.target)
              if let arrival = item.arrival {
                row(item.projected ? "Projected scene time" : "Estimated scene time", arrival)
              }
              Text("Lead \(item.lead) ms · \(item.fixes.count) fix attempts").font(.caption)
                .foregroundStyle(.secondary)
              if !item.fixes.isEmpty && item.coarse != true {
                Text(
                  "Before fixes · "
                    + item.fixes.map { "\(abs($0)) ms " + ($0 > 0 ? "ahead" : "behind") }.joined(
                      separator: ", ")
                ).font(.caption)
              }
            }.padding(14).background(
              Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
          }
        }
      }.frame(height: min(452, CGFloat(entries.count) * 214))
      Text("Estimates use the player clock and exclude screen delay.").font(.callout)
        .foregroundStyle(.secondary)
    } else {
      Text("Your next scheduled scene will appear here.").foregroundStyle(.secondary).padding(
        .vertical, 24)
    }
  }
  func row(_ label: String, _ date: Date) -> some View {
    HStack {
      Text(label)
      Spacer()
      Text(clock.string(from: date)).monospacedDigit().fontWeight(.medium)
    }
  }
}
