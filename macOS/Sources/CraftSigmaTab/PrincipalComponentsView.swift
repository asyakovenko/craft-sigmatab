import Charts
import SigmaCore
import SwiftUI

struct PrincipalComponentsView: View {
    private enum Section: String, CaseIterable, Identifiable {
        case spectrum = "Спектр"
        case scree = "График осыпи"
        case scores = "Оценки"
        case loadings = "Нагрузки"
        case biplot = "Биплот"
        case outliers = "Выбросы"

        var id: Self { self }
    }

    let result: PrincipalComponents.Result
    let store: ((PrincipalComponents.Output) -> Void)?
    @State private var section: Section

    init(result: PrincipalComponents.Result, initialPlot: PrincipalComponents.Plot?,
         store: ((PrincipalComponents.Output) -> Void)?) {
        self.result = result
        self.store = store
        let supportsPair = result.coefficients.count >= 2
        let startingSection: Section = switch initialPlot {
        case .scree: .scree
        case .scores where supportsPair: .scores
        case .loadings: .loadings
        case .biplot where supportsPair: .biplot
        case .outliers: .outliers
        default: .spectrum
        }
        _section = State(initialValue: startingSection)
    }

    private var sections: [Section] {
        result.coefficients.count >= 2 ? Section.allCases : [.spectrum, .scree, .loadings, .outliers]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(result.matrix.title) матрица · \(result.coefficients.count) из \(result.variables.count) компонент")
                Text("Полных строк: \(result.observations.count) из \(result.rowCount)")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            HStack {
                Picker("Раздел результата", selection: $section) {
                    ForEach(sections) { item in Text(item.rawValue).tag(item) }
                }
                .fixedSize()
                Spacer()
                if let store {
                    Menu("Записать на исходный лист") {
                        Button("Оценки по строкам") { store(.scores) }
                        Button("Коэффициенты компонент") { store(.coefficients) }
                        Button("Собственные значения") { store(.eigenvalues) }
                        if result.hasDistances { Button("Расстояния Махаланобиса") { store(.distances) } }
                    }
                    .fixedSize()
                }
            }
            switch section {
            case .spectrum: spectrum
            case .scree: scree
            case .scores: componentPlot(showScores: true, showLoadings: false)
            case .loadings:
                if result.coefficients.count >= 2 { componentPlot(showScores: false, showLoadings: true) }
                coefficients
            case .biplot: componentPlot(showScores: true, showLoadings: true)
            case .outliers: outliers
            }
        }
    }

    private var spectrum: some View {
        AnalysisResultsTable(header: ["Компонента", "Собственное значение", "Доля", "Накопленная доля"],
                             rows: result.spectrum.enumerated().map { index, value in
            ["PC\(index + 1)", number(value.eigenvalue), percent(value.proportion), percent(value.cumulative)]
        })
    }

    private var coefficients: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Коэффициенты").font(.headline).accessibilityAddTraits(.isHeader)
            let visible = result.coefficients.prefix(24)
            AnalysisResultsTable(header: ["Переменная"] + visible.indices.map { "PC\($0 + 1)" },
                                 rows: result.variables.enumerated().map { index, name in
                [name] + visible.map { number($0[index]) }
            })
            if visible.count < result.coefficients.count {
                Text("Показаны первые \(visible.count) компонент. Все коэффициенты доступны при записи на лист.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var scree: some View {
        Chart(result.spectrum.indices, id: \.self) { index in
            let value = result.spectrum[index].eigenvalue
            LineMark(x: .value("Компонента", index + 1), y: .value("Собственное значение", value))
            PointMark(x: .value("Компонента", index + 1), y: .value("Собственное значение", value))
        }
        .chartXAxisLabel("Номер компоненты")
        .chartYAxisLabel("Собственное значение")
        .accessibilityLabel("График осыпи")
        .frame(height: 320)
    }

    private var plottedRows: [PrincipalComponents.Observation] {
        let step = (result.observations.count + 1999) / 2000
        return stride(from: 0, to: result.observations.count, by: max(1, step)).map { result.observations[$0] }
    }

    private func componentPlot(showScores: Bool, showLoadings: Bool) -> some View {
        let points = showScores ? plottedRows : []
        let loadings = showLoadings ? Array(result.variables.indices) : []
        // Scale both loading coordinates uniformly to overlay them on the score axes.
        let overlay = showScores && showLoadings
        let maxScore = overlay ? result.observations.reduce(0.0) { max($0, abs($1.scores[0]), abs($1.scores[1])) } : 0
        let scale = maxScore > 0 ? maxScore : 1
        return VStack(alignment: .leading, spacing: 8) {
            Chart {
                RuleMark(x: .value("Начало PC1", 0.0)).foregroundStyle(.secondary.opacity(0.4))
                RuleMark(y: .value("Начало PC2", 0.0)).foregroundStyle(.secondary.opacity(0.4))
                ForEach(points) { point in
                    PointMark(x: .value("PC1", point.scores[0]), y: .value("PC2", point.scores[1]))
                        .symbolSize(22)
                        .accessibilityLabel("Строка \(point.row)")
                }
                ForEach(loadings, id: \.self) { index in
                    let x = result.coefficients[0][index] * scale
                    let y = result.coefficients[1][index] * scale
                    LineMark(x: .value("PC1", 0.0), y: .value("PC2", 0.0), series: .value("Переменная", index))
                        .foregroundStyle(.orange)
                    LineMark(x: .value("PC1", x), y: .value("PC2", y), series: .value("Переменная", index))
                        .foregroundStyle(.orange)
                    PointMark(x: .value("PC1", x), y: .value("PC2", y))
                        .foregroundStyle(.orange)
                        .symbolSize(16)
                        .accessibilityLabel(result.variables[index])
                }
            }
            .chartXAxisLabel("PC1 · \(percent(result.spectrum[0].proportion))")
            .chartYAxisLabel("PC2 · \(percent(result.spectrum[1].proportion))")
            .chartOverlay { proxy in
                if !loadings.isEmpty && loadings.count <= 20 {
                    loadingLabels(loadings, scale: scale, proxy: proxy).allowsHitTesting(false)
                }
            }
            .accessibilityLabel(section.rawValue)
            .frame(height: 340)
            if showScores && showLoadings {
                Text("Нагрузки (оранжевые) масштабированы для отображения на осях оценок.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if showScores { sampled(points.count) }
        }
    }

    private func loadingLabels(_ indices: [Int], scale: Double, proxy: ChartProxy) -> some View {
        GeometryReader { geometry in
            if let anchor = proxy.plotFrame {
                let frame = geometry[anchor]
                Canvas { context, size in
                    let bounds = CGRect(origin: .zero, size: size)
                    var placed: [CGRect] = []
                    for index in indices {
                        guard let x = proxy.position(forX: result.coefficients[0][index] * scale),
                              let y = proxy.position(forY: result.coefficients[1][index] * scale) else { continue }
                        let tip = CGPoint(x: frame.minX + x, y: frame.minY + y)
                        let label = context.resolve(Text(result.variables[index]).font(.caption2).foregroundStyle(.primary))
                        let measured = label.measure(in: size)
                        let horizontal = measured.width / 2, vertical = measured.height / 2
                        let candidates = [4.0, 14.0, 26.0].flatMap { gap in
                            [
                                CGPoint(x: tip.x - horizontal, y: tip.y - measured.height - gap),
                                CGPoint(x: tip.x + gap, y: tip.y - vertical),
                                CGPoint(x: tip.x - measured.width - gap, y: tip.y - vertical),
                                CGPoint(x: tip.x - horizontal, y: tip.y + gap),
                            ].map { CGRect(origin: $0, size: measured) }
                        }
                        if let position = candidates.first(where: { rect in
                            bounds.contains(rect) && !placed.contains { $0.intersects(rect.insetBy(dx: -2, dy: -1)) }
                        }) {
                            let edge = CGPoint(x: min(max(tip.x, position.minX), position.maxX),
                                               y: min(max(tip.y, position.minY), position.maxY))
                            if hypot(edge.x - tip.x, edge.y - tip.y) > 6 {
                                let leader = Path { path in
                                    path.move(to: tip)
                                    path.addLine(to: edge)
                                }
                                context.stroke(leader, with: .color(.secondary.opacity(0.6)), lineWidth: 0.75)
                            }
                            context.draw(label, in: position)
                            placed.append(position)
                        }
                    }
                }
                .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private var outliers: some View {
        if result.hasDistances {
            let points = plottedRows
            let plottedIDs = Set(points.map(\.row))
            let flagged = result.outlierLimit.map { limit in
                result.observations.filter { ($0.distance ?? 0) > limit }
            } ?? []
            let highlighted = flagged.filter { !plottedIDs.contains($0.row) }
            let display = points + highlighted.prefix(max(0, 4000 - points.count))
            Chart {
                if let limit = result.outlierLimit {
                    RuleMark(y: .value("Порог 95%", limit))
                        .foregroundStyle(.orange)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                }
                ForEach(display) { point in
                    if let distance = point.distance {
                        PointMark(x: .value("Строка исходного листа", point.row),
                                  y: .value("Расстояние Махаланобиса", distance))
                            .foregroundStyle(distance > (result.outlierLimit ?? .infinity) ? Color.orange : Color.accentColor)
                            .symbolSize(22)
                            .accessibilityLabel("Строка \(point.row)")
                    }
                }
            }
            .chartXAxisLabel("Строка исходного листа")
            .chartYAxisLabel("Расстояние Махаланобиса")
            .accessibilityLabel("График выбросов")
            .frame(height: 320)
            if let limit = result.outlierLimit {
                Text("Порог 95% — \(number(limit)) · Выше порога: \(flagged.count)")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Text("Для порога 95% нужно больше полных строк.").font(.callout).foregroundStyle(.secondary)
            }
            sampled(display.count)
        } else {
            Text("Расстояние Махаланобиса недоступно для вырожденной матрицы.")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func sampled(_ count: Int) -> some View {
        if count < result.observations.count {
            Text("На графике показано \(count) из \(result.observations.count) наблюдений.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func number(_ value: Double) -> String { value.formatted(.number.precision(.significantDigits(1...8))) }
    private func percent(_ value: Double) -> String { value.formatted(.percent.precision(.fractionLength(2))) }
}
