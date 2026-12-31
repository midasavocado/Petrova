import SwiftUI

struct Setup: View {
  @ObservedObject var d: Desk
  let page: Sheet
  var body: some View {
    if page == .setup {
      if d.needsSetup {
        VStack(alignment: .leading, spacing: 8) {
          Label("Connect your Apple TV", systemImage: "appletv.fill").font(.title.bold())
          Text(
            "Petrova uses this Mac to start a movie on an Apple TV HD or 4K box. The Apple TV app on a smart TV alone won’t work."
          )
          Text(
            "Wake your Apple TV and connect both devices to the same network. Allow Local Network access when asked."
          )
          .foregroundStyle(.secondary)
        }.fixedSize(horizontal: false, vertical: true)
      } else {
        Text("Choose Apple TV").font(.title.bold())
      }
      let rows = d.choices
      if !rows.isEmpty {
        ScrollView {
          VStack(spacing: 6) {
            ForEach(rows, id: \.host) { tv in
              let saved = d.prefs.saved.first {
                ($0.identifier == nil || tv.identifier == nil)
                  ? $0.host == tv.host : $0.identifier == tv.identifier
              }
              deviceRow(
                tv.host, tv.name, saved: saved != nil, moved: saved != nil && saved?.host != tv.host
              )
            }
          }
        }.frame(height: CGFloat(min(3, rows.count)) * 66)
      }
      if d.locked {
        Text(d.busy == "scan" ? "Checking for Apple TVs…" : "Connecting…")
        if d.busy == "connect" {
          Text("Enter the PIN shown on your TV. You may see a second PIN for playback controls.")
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
      } else {
        Button(d.searched ? "Search again" : "Find Apple TVs") { d.run("scan") }.buttonStyle(
          MainButton())
        if d.searched || !d.needsSetup {
          Divider()
          VStack(alignment: .leading, spacing: 8) {
            Text(d.searched && d.found.isEmpty ? "Try a direct connection" : "Connect directly")
              .font(.headline)
            HStack {
              TextField("IP address or hostname", text: $d.host).textFieldStyle(.roundedBorder)
                .onSubmit { connectManually() }
              Button("Connect") { connectManually() }
            }.controlSize(.large)
            Text("On Apple TV, find the IP address in Settings → Network.").font(.callout)
              .foregroundStyle(.secondary)
          }
        }
      }
    } else {
      ResponseSettings(d: d)
    }
    Notice(d: d)
  }

  func connectManually() {
    guard !d.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      d.fail("Enter an address or select an Apple TV above.")
      return
    }
    d.run("connect")
  }
  func deviceRow(_ ip: String, _ name: String, saved: Bool, moved: Bool) -> some View {
    HStack(spacing: 12) {
      Image(systemName: "appletv.fill").font(.title2)
      VStack(alignment: .leading, spacing: 3) {
        Text(name).font(.headline).lineLimit(1)
        Text(
          (moved ? "New address · " : saved ? "Saved · " : "") + ip

        ).font(
          .caption
        ).foregroundStyle(.secondary)
      }
      Spacer()
      if d.busy != "scan" { PowerBadge(d: d, address: ip) }
      Button("Connect") {
        d.host = ip
        d.run("connect")
      }.disabled(d.locked)
    }.padding(.horizontal, 12).frame(height: 60).background(
      .quaternary, in: RoundedRectangle(cornerRadius: 10))
  }
}

struct PowerBadge: View {
  @ObservedObject var d: Desk
  let address: String
  var compact = false
  var body: some View {
    TimelineView(.periodic(from: .now, by: 2)) { tick in
      let state = d.status(address, at: tick.date)
      Group {
        switch state {
        case .awake:
          Label("Awake", systemImage: "circle.fill").foregroundStyle(.green)
        case .asleep:
          Label("Asleep", systemImage: "moon.fill").foregroundStyle(.indigo)
        case .unavailable:
          Label("Unavailable", systemImage: "wifi.slash").foregroundStyle(.secondary)
            .help("No reply to the last search. You can still try Connect.")
        case .unknown:
          if !compact {
            Label("Unknown", systemImage: "questionmark.circle").foregroundStyle(.secondary)
              .help("Power state unavailable. Search does not wake the TV to check.")
          }
        }
      }.font(.caption).fixedSize()
    }
  }
}
