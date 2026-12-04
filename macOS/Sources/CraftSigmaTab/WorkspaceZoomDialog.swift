import SwiftUI

struct WorkspaceZoomDialog: View {
    @State var percent: Int
    let accept: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Text("Масштаб").font(.headline)
            HStack {
                ForEach([50, 75, 100, 150, 200], id: \.self) { size in
                    Button("\(size)%") { percent = size }
                        .buttonStyle(.bordered)
                }
            }
            TextField("Размер, %", value: $percent, format: .number.grouping(.never))
            Slider(value: Binding(get: { Double(percent) }, set: { percent = Int($0) }), in: 50...400, step: 1)
                .accessibilityLabel("Размер в процентах")
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Применить") {
                    accept(percent)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(!(50...400).contains(percent))
            }
        }
        .padding(20)
        .frame(width: 370)
    }
}
