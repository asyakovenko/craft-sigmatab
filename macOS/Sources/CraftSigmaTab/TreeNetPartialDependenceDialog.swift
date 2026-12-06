import Charts
import SigmaCore
import SwiftUI

enum TreeNetPairDisplay: String, CaseIterable {
    case surface = "3D-поверхность"
    case contour = "Контурный график"
    case both = "Оба графика"

    var styles: TreeNetRegression.PairPlotStyle {
        switch self {
        case .surface: .surface
        case .contour: .contour
        case .both: [.surface, .contour]
        }
    }
}

struct TreeNetPartialDependenceDialog: View {
    struct Request {
        let x: String
        let y: String?
        let centered: Bool
        let display: TreeNetPairDisplay
    }

    let columns: [Column]
    let paired: Bool
    let submit: (Request) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var predictor: String
    @State private var second: String
    @State private var centered = true
    @State private var display = TreeNetPairDisplay.surface

    init(columns: [Column], paired: Bool = false, submit: @escaping (Request) -> Void) {
        self.columns = columns
        self.paired = paired
        self.submit = submit
        _predictor = State(initialValue: columns.first?.id ?? "")
        _second = State(initialValue: columns.dropFirst().first?.id ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(TreeNetRegression.partialDependenceTitle).font(.headline)
            Picker(paired ? "Предиктор X" : "Предиктор", selection: $predictor) {
                ForEach(columns) { Text($0.name).tag($0.id) }
            }
            if paired {
                Picker("Предиктор Y", selection: $second) {
                    ForEach(columns.filter { $0.id != predictor }) { Text($0.name).tag($0.id) }
                }
                Picker("Для числовой пары", selection: $display) {
                    ForEach(TreeNetPairDisplay.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
            Toggle("Центрировать прогноз", isOn: $centered)
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Построить") {
                    submit(Request(x: predictor, y: paired ? second : nil, centered: centered, display: display))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(predictor.isEmpty || (paired && (second.isEmpty || predictor == second)))
            }
        }
        .padding(20)
        .frame(width: 408)
        .onChange(of: predictor) { _, newValue in
            if newValue == second { second = columns.first { $0.id != newValue }?.id ?? "" }
        }
    }
}

struct TreeNetPairedDependenceView: View {
    let plot: MinitabProjectGraph.PairedDependence
    @State private var selection: Cell?

    var body: some View {
        let levels = Set(plot.points.map(\.level)).sorted { lhs, rhs in
            if let x = lhs.number, let y = rhs.number { return x < y }
            return lhs.text < rhs.text
        }
        let selected = selection ?? levels[0]
        let values = plot.points.filter { $0.level == selected }
        let low = plot.points.lazy.map(\.fit).min() ?? 0
        let high = plot.points.lazy.map(\.fit).max() ?? 0
        let padding = max((high - low) * 0.05, max(low.ulp, high.ulp) * 8)
        VStack(alignment: .leading, spacing: 8) {
            Picker(plot.levelAxis, selection: Binding(get: { selected }, set: { selection = $0 })) {
                ForEach(levels, id: \.self) { Text($0.text).tag($0) }
            }
            .frame(maxWidth: 280)
            Chart {
                if plot.centered {
                    RuleMark(y: .value(plot.responseAxis, 0)).foregroundStyle(.secondary).lineStyle(.init(dash: [4]))
                }
                ForEach(values.indices, id: \.self) { index in
                    let point = values[index]
                    if !plot.categoricalX, let x = point.x.number {
                        PointMark(x: .value(plot.xAxis, x), y: .value(plot.responseAxis, point.fit))
                            .accessibilityLabel(point.x.text)
                            .accessibilityValue(point.fit.formatted())
                    } else {
                        PointMark(x: .value(plot.xAxis, point.x.text), y: .value(plot.responseAxis, point.fit))
                            .accessibilityValue(point.fit.formatted())
                    }
                }
            }
            .chartXAxisLabel(plot.xAxis)
            .chartYAxisLabel(plot.responseAxis)
            .chartYScale(domain: (low - padding)...(high + padding))
            .frame(minHeight: 260)
        }
    }
}
