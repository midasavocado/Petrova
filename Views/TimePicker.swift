import SwiftUI

struct TimePicker: View {
  @Binding var value: String
  var clock = false
  private var entry: TimeEntry { TimeEntry(value, clock: clock) }
  var body: some View {
    HStack(spacing: 8) {
      ForEach(0..<4, id: \.self) { i in
        VStack(spacing: 6) {
          HStack(spacing: 2) {
            NumberBox(value: $value, clock: clock, index: i)
              .frame(minWidth: i == 3 ? 53 : 40, maxWidth: .infinity).frame(height: 32)
            Stepper(
              TimeEntry.labels[i], onIncrement: { value = entry.adjusted(i, by: 1) },
              onDecrement: { value = entry.adjusted(i, by: -1) }
            )
            .labelsHidden().controlSize(.regular).fixedSize()
          }
          .padding(.horizontal, 6).padding(.vertical, 6)
          .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
          Text(TimeEntry.labels[i]).font(.caption).foregroundStyle(.secondary)
        }
      }
    }
  }
}

private struct NumberBox: NSViewRepresentable {
  @Binding var value: String
  let clock: Bool
  let index: Int
  var entry: TimeEntry { TimeEntry(value, clock: clock) }

  final class Field: NSTextField, NSTextFieldDelegate {
    var owner: NumberBox!
    override func mouseDown(with event: NSEvent) {
      super.mouseDown(with: event)
      currentEditor()?.selectAll(nil)
    }
    func controlTextDidChange(_ note: Notification) {
      guard let editor = currentEditor() else { return }
      let text = editor.string
      let i = owner.index
      let entry = owner.entry
      if text.contains(":"), let code = entry.pasted(text) {
        owner.value = code
        editor.string = owner.entry.digits(i)
        editor.selectAll(nil)
        return
      }
      let width = i == 3 ? 3 : 2
      guard text.count <= width, text.allSatisfy({ $0.isASCII && $0.isNumber }),
        let code = entry.replacing(i, with: Int(text) ?? 0)
      else {
        editor.string = entry.digits(i)
        editor.selectAll(nil)
        NSSound.beep()
        return
      }
      owner.value = code
      if text.count == width {
        if i < 3 { window?.selectNextKeyView(self) } else { editor.selectAll(nil) }
      }
    }
    func controlTextDidEndEditing(_ note: Notification) {
      stringValue = owner.entry.digits(owner.index)
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy action: Selector) -> Bool {
      if action == #selector(NSResponder.moveUp(_:))
        || action == #selector(NSResponder.moveDown(_:))
      {
        let delta = action == #selector(NSResponder.moveUp(_:)) ? 1 : -1
        owner.value = owner.entry.adjusted(owner.index, by: delta)
        textView.string = owner.entry.digits(owner.index)
        textView.selectAll(nil)
        return true
      }
      return false
    }
  }

  func makeNSView(context: Context) -> Field {
    let f = Field()
    f.owner = self
    f.delegate = f
    f.isBordered = false
    f.drawsBackground = false
    f.alignment = .center
    f.font = .monospacedDigitSystemFont(ofSize: 23, weight: .medium)
    f.focusRingType = .exterior
    f.setAccessibilityLabel(TimeEntry.labels[index])
    f.setContentHuggingPriority(.defaultLow, for: .horizontal)
    return f
  }
  func updateNSView(_ field: Field, context: Context) {
    field.owner = self
    field.isEnabled = context.environment.isEnabled
    let formatted = entry.digits(index)
    if let editor = field.currentEditor() {
      if Int(editor.string) ?? 0 != entry.number(index) {
        editor.string = formatted
        editor.selectAll(nil)
      }
    } else if field.stringValue != formatted {
      field.stringValue = formatted
    }
  }
}
