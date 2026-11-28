import AppKit
import Charts
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct ParametricGrowthFields: View {
    struct Form: Sendable {
        var source = RepairableGrowthFields.Form()
        var options = ParametricGrowth.Options()
        var homogeneous = false
        var fixed = "", initial = "", iterations = "20"

        func result(in sheet: Worksheet, cancellation: () throws -> Void) throws -> ParametricGrowth.Result {
            let (inputs, group, data) = try source.request(in: sheet)
            let parser = ReliabilityDistributionIDFields.Form()
            var request = options
            request.data = data
            request.fixedShape = try homogeneous ? 1 : parser.number(fixed)
            if request.method == .maximumLikelihood {
                if request.fixedShape == nil { request.starts = try parser.number(initial).map { [$0] } ?? [] }
                guard let value = Int(iterations.trimmingCharacters(in: .whitespaces)), value > 0 else {
                    throw SigmaError.invalid("Укажите положительное целое число итераций.")
                }
                request.iterations = value
            }
            return try ParametricGrowth.run(inputs, by: group, options: request, cancellation: cancellation)
        }
    }

    let sheet: Worksheet
    @Binding var form: Form

    var body: some View {
        RepairableGrowthFields(sheet: sheet, form: $form.source, parametric: true)
        Picker("Метод оценки", selection: $form.options.method) {
            ForEach(ParametricGrowth.Method.allCases, id: \.self) { method in
                if method != .conditional || form.source.format == .exact {
                    Text(method.rawValue).tag(method)
                }
            }
        }
        .onChange(of: form.source.format) { _, format in
            if format != .exact, form.options.method == .conditional { form.options.method = .maximumLikelihood }
        }
        .onChange(of: form.options.method) { _, method in
            if method == .conditional {
                form.homogeneous = false
                form.fixed = ""
            }
        }
        if form.options.method != .conditional {
            Toggle("Однородный процесс Пуассона", isOn: $form.homogeneous)
            if !form.homogeneous { TextField("Фиксированная форма", text: $form.fixed, prompt: Text("Оценить по данным")) }
        }
        if form.options.method == .maximumLikelihood {
            DisclosureGroup("Итерации") {
                if form.fixed.isEmpty && !form.homogeneous {
                    TextField("Начальная форма", text: $form.initial, prompt: Text("1"))
                    TextField("Максимум итераций", text: $form.iterations)
                }
                Toggle("Показать ход вычислений", isOn: $form.options.showSteps)
            }
        }
        DisclosureGroup("Дополнительные графики") {
            Toggle("График Дуэйна", isOn: $form.options.duanePlot)
            Toggle("Общее время испытаний (TTT)", isOn: $form.options.tttPlot)
            Toggle("По отдельным системам", isOn: $form.options.bySystem)
        }
    }
}

struct ParametricGrowthView: View {
    let result: ParametricGrowth.Result
    var store: (([Column]) -> Void)?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("Сохранить PNG", action: save)
                if let store {
                    Menu("Записать на лист") {
                        ForEach(ParametricGrowth.Storage.allCases, id: \.self) { output in
                            Button(label(output)) {
                                do {
                                    store(try result.columns(for: output))
                                    error = nil
                                } catch { self.error = error.localizedDescription }
                            }
                        }
                    }
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
            ParametricGrowthReport(result: result)
        }
    }

    private func label(_ output: ParametricGrowth.Storage) -> String {
        switch output {
        case .parameters: "Форма и масштаб"
        case .parameterErrors: "Стандартные ошибки параметров"
        case .parameterLimits: "Доверительные границы параметров"
        case .cumulative: "Накопленное число отказов"
        case .cumulativeLimits: "Доверительные границы числа отказов"
        case .rate: "Интенсивность отказов"
        case .rateLimits: "Доверительные границы интенсивности"
        }
    }

    @MainActor static func render(_ result: ParametricGrowth.Result) throws -> Data {
        let figure = VStack(alignment: .leading, spacing: 15) {
            Text(ParametricGrowth.title).font(.title.bold())
            ParametricGrowthReport(result: result, export: true)
        }
        .padding(24).frame(width: 1100).background(.white).environment(\.colorScheme, .light)
        guard let png = SessionGraphFile.raster(figure, format: .png, dpi: 144) else {
            throw SigmaError.invalid("Не удалось сформировать PNG отчёта.")
        }
        return png
    }

    @MainActor private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "PGROWTH.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Self.render(result).write(to: url, options: .atomic)
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

private struct ParametricGrowthReport: View {
    typealias Growth = ParametricGrowth
    let result: Growth.Result
    var export = false
    @State private var unitPages: [Int: Int] = [:]

    private struct Series {
        let name: String
        let model: Growth.Model
        let end: Double
        let empirical: [Growth.PlotPoint]
        let duane: [Growth.PlotPoint]
        let ttt: [Growth.PlotPoint]
    }

    private enum Plot: String {
        case mcf = "Среднее накопленное число отказов"
        case duane = "График Дуэйна"
        case ttt = "Общее время испытаний (TTT)"

        var vertical: String {
            switch self {
            case .mcf: "Накопленное число отказов"
            case .duane: "Накопленная частота отказов"
            case .ttt: "Доля времени испытаний"
            }
        }
    }

    private var timeLabel: String { result.options.data.xLabel ?? "Время" }

    var body: some View {
        let curves = result.curves
        let groups = curves.flatMap(series)
        VStack(alignment: .leading, spacing: 15) {
            Text((result.options.fixedShape == 1 ? "Однородный процесс Пуассона" : "Степенной процесс")
                 + " · " + result.options.method.rawValue + " · \(result.options.data.confidence.formatted(.percent))")
                .foregroundStyle(.secondary)
            parameterTable(curves)
            if result.options.data.curvePlot { plots(.mcf, groups) }
            if result.options.duanePlot { plots(.duane, groups) }
            if result.options.tttPlot { plots(.ttt, groups.filter { !$0.ttt.isEmpty }) }
            if result.options.data.eventPlot {
                ForEach(curves.indices, id: \.self) { index in
                    let curve = curves[index]
                    RepairableGrowthEventPlot(name: curve.name, events: curve.events, timeLabel: timeLabel,
                                              xDomain: domain(end: curve.units.map(\.horizon).max() ?? 1),
                                              showCosts: result.options.data.eventCosts)
                }
            }
            if !result.comparisons.isEmpty { testTable("Сравнение выборок", result.comparisons) }
            ForEach(curves.indices, id: \.self) { index in
                let curve = curves[index]
                if !curve.tests.isEmpty { testTable("Критерии · " + curve.name, curve.tests) }
                if result.options.showSteps && !curve.model.steps.isEmpty { steps(curve) }
                unitTable(curve, index: index)
            }
        }
    }

    private func series(_ curve: Growth.Curve) -> [Series] {
        func duane(_ events: [RepairableGrowth.Event]) -> [Growth.PlotPoint] {
            var counts: [String: Double] = [:]
            return events.compactMap { row in
                guard !row.retired, row.cost > 0, row.time > 0 else { return nil }
                counts[row.system, default: 0] += row.cost
                return Growth.PlotPoint(x: row.time, y: counts[row.system, default: 0] / row.time)
            }
        }
        if result.options.bySystem, curve.units.count > 1 {
            let events = Dictionary(grouping: curve.events, by: \.system)
            return curve.units.compactMap { unit in
                unit.model.map { Series(name: curve.name + " · " + unit.name, model: $0, end: unit.horizon,
                                        empirical: unit.empirical, duane: duane(events[unit.name] ?? []), ttt: unit.ttt) }
            }
        }
        return [Series(name: curve.name, model: curve.model, end: curve.units.map(\.horizon).max() ?? 1,
                       empirical: curve.empirical, duane: duane(curve.events), ttt: curve.ttt)]
    }

    private func parameterTable(_ curves: [Growth.Curve]) -> some View {
        AnalysisResultsTable(header: ["Выборка", "Параметр", "Оценка", "Ст. ошибка", "Нижняя", "Верхняя"],
                             rows: curves.flatMap { curve in
            [("Форма", curve.model.shape), ("Масштаб", curve.model.scale)].map { label, estimate in
                [curve.name, label, number(estimate.value), number(estimate.standardError), number(estimate.lower), number(estimate.upper)]
            }
        }, scrolls: !export)
    }

    private func unitTable(_ curve: Growth.Curve, index: Int) -> some View {
        let pageSize = export ? 150 : 50
        let pages = max(1, (curve.units.count + pageSize - 1) / pageSize)
        let page = Binding(get: { min(unitPages[index, default: 0], pages - 1) },
                           set: { unitPages[index] = $0 })
        let start = page.wrappedValue * pageSize
        let units = curve.units[start..<min(start + pageSize, curve.units.count)]
        return VStack(alignment: .leading, spacing: 5) {
            Text("Системы · " + curve.name).font(.subheadline.weight(.semibold))
            AnalysisResultsTable(header: ["Система", "Наработка", "Отказов", "Окончание"]
                                 + (result.options.bySystem ? ["Форма", "Масштаб"] : []), rows: units.map { unit in
                [unit.name, number(unit.horizon), unit.failures.formatted(), unit.timeTruncated ? "По времени" : "По отказу"]
                + (result.options.bySystem ? [number(unit.model?.shape.value), number(unit.model?.scale.value)] : [])
            }, scrolls: !export)
            if export, pages > 1 {
                Text("Первые \(units.count) из \(curve.units.count) систем").font(.caption).foregroundStyle(.secondary)
            }
            if !export, pages > 1 {
                Stepper("Страница \(page.wrappedValue + 1) из \(pages)", value: page, in: 0...(pages - 1))
            }
        }
    }

    private func testTable(_ title: String, _ tests: [Growth.Test]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.subheadline.weight(.semibold))
            AnalysisResultsTable(header: ["Критерий", "Статистика", "Ст. свободы", "p"], rows: tests.map {
                [$0.name, number($0.statistic), $0.degrees?.formatted() ?? "—", number($0.p)]
            }, scrolls: !export)
        }
    }

    private func steps(_ curve: Growth.Curve) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Итерации · " + curve.name).font(.subheadline.weight(.semibold))
            AnalysisResultsTable(header: ["Итерация", "Форма", "Масштаб", "Логарифм правдоподобия"],
                                 rows: curve.model.steps.enumerated().map { i, value in
                [(i + 1).formatted(), number(value.shape), number(value.scale), number(value.logLikelihood)]
            }, scrolls: !export)
        }
    }

    @ViewBuilder private func plots(_ kind: Plot, _ groups: [Series]) -> some View {
        if !groups.isEmpty {
            switch result.options.data.layout {
            case .overlay: plot(kind, groups, title: kind.rawValue)
            case .panels:
                ForEach(Array(stride(from: 0, to: groups.count, by: 2)), id: \.self) { start in
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(start..<min(start + 2, groups.count), id: \.self) { index in
                            let group = groups[index]
                            plot(kind, [group], title: kind.rawValue + " · " + group.name)
                        }
                    }
                }
            case .separate:
                ForEach(groups.indices, id: \.self) { index in
                    let group = groups[index]
                    plot(kind, [group], title: kind.rawValue + " · " + group.name)
                }
            }
        }
    }

    private func domain(end: Double) -> ClosedRange<Double> {
        let minimum = result.options.data.xMinimum ?? min(0, result.options.data.xMaximum.map { $0 - 1 } ?? 0)
        return minimum...(result.options.data.xMaximum ?? max(end, minimum + 1))
    }

    private struct PlotValues {
        let points: [Growth.PlotPoint]
        let expected: [(time: Double, value: Double, lower: Double?, upper: Double?)]
    }

    private func plot(_ kind: Plot, _ groups: [Series], title: String) -> some View {
        let isTTT = kind == .ttt, logAxes = kind == .duane
        let horizontal = isTTT ? "Доля отказов" : timeLabel
        let timeRange = domain(end: groups.map(\.end).max() ?? 1)
        let first = groups.compactMap { $0.duane.first?.x }.min() ?? 1
        let rawUpper = timeRange.upperBound > 0 ? timeRange.upperBound : first
        let logarithmicMinimum = timeRange.lowerBound > 0 ? timeRange.lowerBound : min(first * 0.8, rawUpper / 1.1)
        let range = isTTT ? 0...1 : logAxes ? logarithmicMinimum...max(logarithmicMinimum * 1.01, rawUpper) : timeRange
        let values = groups.map { self.values(kind, series: $0, range: range) }
        return VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold))
            Chart {
                if isTTT {
                    ForEach([0.0, 1.0], id: \.self) { coordinate in
                        LineMark(x: .value(horizontal, coordinate), y: .value(kind.vertical, coordinate), series: .value("Ряд", -1))
                            .foregroundStyle(Color.secondary.opacity(0.55)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                }
                ForEach(groups.indices, id: \.self) { group in
                    marks(values[group], series: groups[group].name, group: group, horizontal: horizontal, kind: kind)
                }
            }
            .chartXScale(domain: range, range: .plotDimension(padding: 5), type: logAxes ? .log : .linear)
            .chartYScale(type: logAxes ? .log : .linear)
            .chartXAxisLabel(horizontal)
            .chartYAxisLabel(kind.vertical)
            .chartLegend(groups.count > 1 ? .visible : .hidden)
            .chartPlotStyle { $0.clipped() }
            .frame(height: 210).accessibilityLabel(title)
        }
        .padding(12).background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }

    private func values(_ kind: Plot, series: Series, range: ClosedRange<Double>) -> PlotValues {
        if kind == .ttt { return PlotValues(points: series.ttt, expected: []) }
        let duane = kind == .duane
        let upper = min(range.upperBound, series.end), lower = max(0, range.lowerBound)
        let points = duane ? series.duane : series.empirical
        guard upper >= lower, !duane || lower > 0 else { return PlotValues(points: points, expected: []) }
        let expected = (0...92).compactMap { index -> (Double, Double, Double?, Double?)? in
            let position = Double(index) / 92
            let time = duane ? exp(log(lower) + position * (log(upper) - log(lower))) : lower + position * (upper - lower)
            guard let value = series.model.prediction(at: time, options: result.options)?.cumulative else { return nil }
            let divisor = duane ? time : 1
            return (time, value.value / divisor, value.lower.map { $0 / divisor }, value.upper.map { $0 / divisor })
        }
        return PlotValues(points: points, expected: expected)
    }

    @ChartContentBuilder private func marks(_ values: PlotValues, series: String, group: Int, horizontal: String, kind: Plot) -> some ChartContent {
        ForEach(values.expected.indices, id: \.self) { index in
            let point = values.expected[index]
            if result.options.data.plotConfidence, point.lower != nil || point.upper != nil {
                AreaMark(x: .value(horizontal, point.time), yStart: .value("Нижняя", point.lower ?? point.value),
                         yEnd: .value("Верхняя", point.upper ?? point.value))
                    .foregroundStyle(by: .value("Выборка", series)).opacity(0.12)
            }
            LineMark(x: .value(horizontal, point.time), y: .value(kind.vertical, point.value), series: .value("Ряд", group))
                .foregroundStyle(by: .value("Выборка", series)).lineStyle(StrokeStyle(lineWidth: 2))
        }
        ForEach(growthSampleIndices(values.points.count), id: \.self) { index in
            let point = values.points[index]
            PointMark(x: .value(horizontal, point.x), y: .value(kind.vertical, point.y)).symbolSize(kind == .ttt ? 11 : 17)
                .foregroundStyle(by: .value("Выборка", series)).opacity(0.72)
        }
    }

    private func number(_ value: Double?) -> String {
        value?.formatted(.number.precision(.significantDigits(1...7))) ?? "—"
    }
}
