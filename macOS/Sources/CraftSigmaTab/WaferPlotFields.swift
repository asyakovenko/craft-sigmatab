import SigmaCore
import SwiftUI

struct WaferPlotFields: View {
    @Binding var options: WaferPlot.Options
    let grouped: Bool
    @State private var values = "0"
    @State private var explicitCenter = false
    @State private var explicitRange = false

    var body: some View {
        Picker("Показатель", selection: $options.statistic) {
            ForEach(WaferPlot.Statistic.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        switch options.statistic {
        case .percentile:
            TextField("Процентиль, %", value: $options.percentile, format: .number)
        case .between:
            HStack {
                TextField("От", value: $options.first, format: .number)
                TextField("До", value: $options.second, format: .number)
            }
        case .equal:
            TextField("Значения через пробел", text: $values)
                .onChange(of: values) { _, value in
                    let entries = value.split(whereSeparator: \.isWhitespace)
                    let numbers = entries.compactMap { Double($0.replacingOccurrences(of: ",", with: ".")) }
                    options.equality = numbers.count == entries.count ? numbers : []
                }
        default:
            EmptyView()
        }
        if grouped {
            Picker("Размещение", selection: $options.panels) {
                Text("Панели одного графика").tag(true)
                Text("Отдельные графики").tag(false)
            }
        }
        DisclosureGroup("Цветовая шкала") {
            Picker("Градиент", selection: $options.gradient) {
                ForEach(WaferPlot.Gradient.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .onChange(of: options.gradient) { _, gradient in
                if gradient != .diverging {
                    explicitCenter = false
                    options.center = nil
                }
            }
            if options.gradient == .diverging {
                Toggle("Задать центр", isOn: $explicitCenter).onChange(of: explicitCenter) { _, enabled in
                    options.center = enabled ? 0 : nil
                }
                if explicitCenter { TextField("Центр", value: $options.center, format: .number) }
            }
            Toggle("Задать диапазон", isOn: $explicitRange).onChange(of: explicitRange) { _, enabled in
                options.minimum = enabled ? 0 : nil
                options.maximum = enabled ? 1 : nil
            }
            if explicitRange {
                HStack {
                    TextField("Минимум", value: $options.minimum, format: .number)
                    TextField("Максимум", value: $options.maximum, format: .number)
                }
            }
        }
    }
}
