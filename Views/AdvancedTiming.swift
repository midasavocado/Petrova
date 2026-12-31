import SwiftUI

struct AdvancedTiming: View {
  @ObservedObject var d: Desk
  var body: some View {
    DisclosureGroup("Advanced", isExpanded: $d.advancedOpen) {
      HStack {
        Text("Timing tolerance")
        Spacer()
        Text("±\(d.timingDraft.tolerance) ms")
        Stepper(
          "Timing tolerance in milliseconds", value: $d.timingDraft.tolerance, in: 5...500, step: 5
        )
        .labelsHidden()
      }.padding(.top, 10).monospacedDigit()
    }
  }
}
