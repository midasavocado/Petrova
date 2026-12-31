import SwiftUI

struct SceneEditor: View {
  @ObservedObject var d: Desk
  @FocusState private var titleFocused: Bool
  var isNew: Bool { !d.prefs.cues.contains { $0.id == d.draft.id } }
  var body: some View {
    Text(isNew ? "New Scene" : "Edit Scene").font(.title.bold())
    VStack(alignment: .leading, spacing: 9) {
      HStack {
        Text("Movie").font(.headline)
        Spacer()
        if d.moviePrompt != nil {
          Button("Type manually") {
            d.stopAutoRead()
            titleFocused = true
          }.buttonStyle(.link)
        }
      }
      TextField(
        d.moviePrompt == nil ? "Type the movie title" : "",
        text: Binding(get: { d.draft.title }, set: { d.setMovie($0) })
      ).textFieldStyle(.roundedBorder).controlSize(.large)
        .focused($titleFocused)
        .accessibilityLabel("Movie title")
        .disabled(d.moviePrompt != nil)
        .overlay(alignment: .leading) {
          if let prompt = d.moviePrompt {
            HStack(spacing: 8) {
              if d.waitingForMovie {
                Image(systemName: "play.circle")
              } else {
                ProgressView().controlSize(.small)
              }
              Text(prompt).lineLimit(1).truncationMode(.tail)
            }.foregroundStyle(.secondary).padding(.horizontal, 10)
          }
        }
      HStack {
        if d.moviePrompt == nil {
          Button {
            d.refreshPlayer()
          } label: {
            Label("Refresh", systemImage: "arrow.clockwise")
          }
        }
        Spacer()
        Picker("Player", selection: Binding(get: { d.onBox }, set: { d.changePlayer($0) })) {
          if !d.prefs.host.isEmpty { Text(d.prefs.name).tag(true) }
          Text("TV app on Mac").tag(false)
        }.labelsHidden().frame(maxWidth: 180)
      }
    }.disabled(d.editorLocked)
    VStack(alignment: .leading, spacing: 8) {
      Text("Scene name").font(.headline)
      TextField("Optional", text: $d.draft.label).textFieldStyle(.roundedBorder)
        .controlSize(.large)
    }
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Label(
          d.onBox ? "Apple TV position" : "Mac TV position",
          systemImage: d.onBox ? "appletv.fill" : "desktopcomputer"
        )
        .font(.headline)
        Spacer()
        if d.live, let frame = d.frame {
          Text(d.stepping ? "Stepping…" : frame.paused ? "Paused" : "Playing · estimated")
            .font(.callout).foregroundStyle(.secondary)
        }
      }
      if let frame = d.frame, d.live {
        HStack {
          Text(timecode(frame.seconds)).font(.system(size: 25, weight: .medium, design: .rounded))
            .monospacedDigit()
          Spacer()
          Button("Use this time") { d.useThisTime() }
            .controlSize(.large).help("Copy the player position to Scene time")
        }
      } else {
        Text(d.busy == "preview" ? d.info : "Waiting for a player position…")
          .foregroundStyle(.secondary)
      }
      if !d.breakWarning.isEmpty {
        Label(d.breakWarning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
      }
      if d.onBox {
        Text(
          d.wholeSeconds
            ? "Use your remote to get close, then choose Use this time."
            : "Use your Apple TV remote to get close, then pause to step through frames."
        )
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if !d.wholeSeconds {
          frameControls.disabled(!d.live || d.frame?.paused != true || d.checkingRate)
        }
      }
    }.padding(16).background(
      Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14)
    ).disabled(d.editorLocked)
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Scene time").font(.headline)
        Spacer()
        if d.onBox {
          Button("Go to Scene") { d.goToScene() }
            .disabled(
              d.draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || d.position == nil || d.waitingForPause
            )
            .help("Move Apple TV to the scene time")
        }
      }
      TimePicker(
        value: Binding(
          get: { d.code },
          set: {
            d.following = false
            d.info = ""
            d.code = $0
          }))
      if d.onBox && d.wholeSeconds {
        Text("Apple TV reported whole seconds. These buttons adjust Scene time only.")
          .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        frameControls.disabled(d.position == nil || d.checkingRate)
      }
    }.disabled(d.editorLocked)
    if d.busy != "preview" { Notice(d: d) }
    if d.editorLocked {
      Button("Cancel player request") {
        d.cancel()
        d.live = false
      }.frame(maxWidth: .infinity)
    } else {
      Button(isNew ? "Save Scene" : "Save Changes") { d.commit() }.buttonStyle(MainButton())
        .keyboardShortcut("s").disabled(d.moviePrompt != nil || d.waitingForPause)
    }
  }
  private var frameControls: some View {
    HStack(spacing: 10) {
      Button {
        d.stepFrame(-1)
      } label: {
        Label("Previous frame", systemImage: "backward.frame.fill")
      }
      Button {
        d.stepFrame(1)
      } label: {
        Label("Next frame", systemImage: "forward.frame.fill")
      }
      Spacer()
      if d.stepping || d.checkingRate {
        ProgressView().controlSize(.small)
      } else if d.live || d.wholeSeconds {
        Menu {
          Picker("Frame rate", selection: $d.draft.manualFPS) {
            Text("Automatic · " + MovieRate.label(d.detected?.fps ?? MovieRate.fallback))
              .tag(nil as Double?)
            ForEach(MovieRate.choices, id: \.self) { fps in
              Text(MovieRate.label(fps)).tag(Optional(fps))
            }
          }.pickerStyle(.inline)
        } label: {
          Text((d.detected == nil && d.draft.manualFPS == nil ? "~" : "") + MovieRate.label(d.rate))
            .font(.caption)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .accessibilityLabel("Frame rate for this scene")
        .help("Choose the movie’s frame rate for this scene.")
      }
    }
  }
}
