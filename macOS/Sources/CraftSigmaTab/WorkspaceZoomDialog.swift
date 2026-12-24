import SwiftUI

struct WorkspaceZoomDialog: View {
    @State private var input: String
    @State private var sliderPercent: Int
    let accept: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    init(percent: Int, accept: @escaping (Int) -> Void) {
        _input = State(initialValue: String(percent))
        _sliderPercent = State(initialValue: percent)
        self.accept = accept
    }

    static func parsedPercent(_ input: String) -> Int? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.last == "%" {
            text.removeLast()
            text = text.trimmingCharacters(in: .whitespaces)
        }
        guard text.allSatisfy({ $0.isASCII && $0.isNumber }),
              let value = Int(text), (50...400).contains(value) else { return nil }
        return value
    }

    private func apply() {
        guard let percent = Self.parsedPercent(input) else { return }
        accept(percent)
        dismiss()
    }

    var body: some View {
        let percent = Self.parsedPercent(input)
        Form {
            Text("Масштаб").font(.headline)
            HStack {
                ForEach([50, 75, 100, 150, 200], id: \.self) { size in
                    Button("\(size)%") { input = String(size) }
                        .buttonStyle(.bordered)
                }
            }
            TextField("Размер, %", text: $input)
                .onSubmit(apply)
                .onChange(of: percent) { _, value in
                    if let value { sliderPercent = value }
                }
            Text("Введите целое число от 50 до 400 %.")
                .font(.caption)
                .foregroundStyle(percent == nil ? Color.red : Color.secondary)
            Slider(value: Binding(get: { Double(sliderPercent) }, set: { input = String(Int($0)) }),
                   in: 50...400, step: 1)
                .accessibilityLabel("Размер в процентах")
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Применить", action: apply)
                    .keyboardShortcut(.defaultAction).disabled(percent == nil)
            }
        }
        .padding(20)
        .frame(width: 370)
    }
}

struct WorkspaceZoomScrollView<Content: View>: View {
    let zoom: Int
    @ViewBuilder let content: () -> Content
    @State private var viewportWidth: CGFloat = 0
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        let scale = CGFloat(zoom) / 100
        let width = viewportWidth > 0 ? viewportWidth : nil
        // Keep the scroll view in the split pane while its document changes size.
        ScrollView([.horizontal, .vertical]) {
            content()
                .frame(width: width)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { contentHeight = $0 }
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: width.map { $0 * max(1, scale) },
                       height: contentHeight > 0 ? contentHeight * scale : nil, alignment: .topLeading)
        }
        .defaultScrollAnchor(.topLeading)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { viewportWidth = $0 }
    }
}
