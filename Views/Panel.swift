import SwiftUI

let clock: DateFormatter = {
  let f = DateFormatter()
  f.locale = Locale(identifier: "en_US_POSIX")
  f.dateFormat = "HH:mm:ss.SSS"
  return f
}()
let berry = Color(red: 0.78, green: 0.12, blue: 0.33)
struct MainButton: ButtonStyle {
  @Environment(\.isEnabled) var enabled
  var full = true
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.system(size: 14, weight: .semibold)).padding(.horizontal, 16)
      .frame(maxWidth: full ? .infinity : nil).frame(height: 38).foregroundStyle(.white)
      .background(berry, in: RoundedRectangle(cornerRadius: 11))
      .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.75 : 1)
  }
}
struct Notice: View {
  @ObservedObject var d: Desk
  var body: some View {
    if !d.info.isEmpty {
      Label(d.info, systemImage: d.failed ? "exclamationmark.circle" : "info.circle")
        .font(.callout).foregroundStyle(d.failed ? Color.orange : Color.secondary).fixedSize(
          horizontal: false, vertical: true)
    }
  }
}
struct Panel: View {
  @StateObject var d: Desk
  @MainActor init(desk: Desk? = nil) { _d = StateObject(wrappedValue: desk ?? Desk()) }
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      if d.isPlan {
        TimerPage(d: d)
      } else if let page = d.page {
        HStack {
          Button {
            d.home()
          } label: {
            Label(
              d.editorLocked && d.busy != "test"
                ? "Cancel" : (page == .setup && d.needsSetup ? "Set up later" : "My Scenes"),
              systemImage: "chevron.left"
            )
            .contentShape(Rectangle())
          }.buttonStyle(.plain).foregroundStyle(.secondary).keyboardShortcut(.cancelAction)
          Spacer()
          if d.editorLocked && d.busy != "test" { ProgressView().controlSize(.small) }
        }
        switch page {
        case .editor: SceneEditor(d: d)
        case .schedule: SchedulePage(d: d)
        case .history: History(d: d)
        case .setup, .settings: Setup(d: d, page: page)
        }
      } else {
        SceneList(d: d)
      }
    }.padding(24).frame(width: 510, alignment: .topLeading)
      .background(Color(nsColor: .windowBackgroundColor))
      .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification))
    { _ in d.process?.terminate() }
      .onDisappear {
        d.process?.terminate()
        NSApp.terminate(nil)
      }
  }
}

struct SceneList: View {
  @ObservedObject var d: Desk
  var results: [Cue] {
    d.prefs.orderedScenes.filter {
      d.filter.isEmpty || ($0.title + " " + $0.label).localizedCaseInsensitiveContains(d.filter)
    }
  }
  var body: some View {
    HStack {
      Button {
        d.open(.setup)
      } label: {
        HStack(spacing: 5) {
          Label(
            d.prefs.host.isEmpty ? "Connect Apple TV" : d.prefs.name, systemImage: "appletv.fill"
          )
          .lineLimit(1)
          if !d.prefs.host.isEmpty { PowerBadge(d: d, address: d.prefs.host, compact: true) }
          Image(systemName: "chevron.down").font(.caption2)
        }.contentShape(Rectangle())
      }.buttonStyle(.plain).help("Choose or pair an Apple TV")
      Spacer()
      Button {
        d.open(.history)
      } label: {
        Label("History", systemImage: "clock.arrow.circlepath").contentShape(Rectangle())
      }.buttonStyle(.plain).foregroundStyle(.secondary)
      Button {
        d.open(.settings)
      } label: {
        Label("Settings", systemImage: "gearshape").contentShape(Rectangle())
      }.buttonStyle(.plain).foregroundStyle(.secondary)
    }
    HStack {
      Text("My Scenes").font(.system(size: 28, weight: .bold))
      Spacer()
      Button {
        d.edit()
      } label: {
        Label("New Scene", systemImage: "plus")
      }.buttonStyle(MainButton(full: false)).keyboardShortcut("n")
    }
    if d.prefs.cues.isEmpty {
      VStack(spacing: 10) {
        Image(systemName: "film.stack").font(.system(size: 36)).foregroundStyle(.secondary)
        Text("Save your first movie moment").font(.headline)
      }.frame(maxWidth: .infinity).padding(.vertical, 40)
    } else {
      if d.prefs.cues.count > 5 || !d.filter.isEmpty {
        TextField("Search movies and scenes", text: $d.filter).textFieldStyle(.roundedBorder)
      }
      if results.isEmpty {
        Text("No matching scenes.").foregroundStyle(.secondary)
      } else {
        ScrollView {
          LazyVStack(spacing: 10) {
            ForEach(results) { c in
              HStack(spacing: 10) {
                Button {
                  d.show(c)
                } label: {
                  HStack(spacing: 12) {
                    SceneArtwork(cue: c)
                    VStack(alignment: .leading, spacing: 5) {
                      HStack(spacing: 5) {
                        if c.pinned == true {
                          Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary)
                            .accessibilityLabel("Pinned")
                        }
                        Text(c.label).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                      }
                      Text(c.title).foregroundStyle(.secondary).lineLimit(1)
                      Text(timecode(c.seconds)).monospacedDigit().font(.caption).foregroundStyle(
                        .secondary)
                    }
                    Spacer(minLength: 3)
                    HStack(spacing: 4) {
                      Text("Schedule").font(.callout.weight(.medium))
                      Image(systemName: "chevron.right").font(.caption.bold())
                    }.foregroundStyle(Color.accentColor).fixedSize()
                  }.frame(height: 76).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Schedule " + c.label)
                Menu {
                  Button {
                    d.togglePin(c)
                  } label: {
                    Label(
                      c.pinned == true ? "Unpin scene" : "Pin scene",
                      systemImage: c.pinned == true ? "pin.slash" : "pin")
                  }
                  Button("Edit scene") { d.edit(c) }
                  Button("Duplicate") { d.duplicate(c) }
                  Divider()
                  Button("Delete…", role: .destructive) { d.pendingDelete = c }
                } label: {
                  Image(systemName: "ellipsis.circle").font(.title3)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(
                  "Manage " + c.label)
              }.padding(.horizontal, 14).frame(height: 78)
                .background(
                  Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14)
                )
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(.primary.opacity(0.07)))
            }
          }.padding(.horizontal, 1)
        }.frame(height: CGFloat(min(5, results.count)) * 88 - 10)
      }
    }
    Notice(d: d)
    Color.clear.frame(height: 0).alert(
      "Delete this scene?",
      isPresented: Binding(
        get: { d.pendingDelete != nil }, set: { if !$0 { d.pendingDelete = nil } }),
      presenting: d.pendingDelete
    ) { c in
      Button("Delete", role: .destructive) { d.remove(c) }
      Button("Cancel", role: .cancel) {}
    } message: { c in
      Text(c.label + " will be removed from My Scenes.")
    }
  }
}
