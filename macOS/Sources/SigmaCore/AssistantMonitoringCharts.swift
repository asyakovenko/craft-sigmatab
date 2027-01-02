import Foundation

public enum AssistantMonitoringCharts {
    public static let title = "Контрольные карты процесса"

    public static func command(_ kind: AssistantControlComparison.Kind) -> String {
        switch kind {
        case .individuals: "XIMRCHART"
        case .meanRange: "XXRCHART"
        case .meanDeviation: "XXSCHART"
        case .proportion: "XPCHART"
        case .defects: "XUCHART"
        }
    }

    enum Input {
        case measurements([Column], grouping: NormalCapability.Grouping)
        case counts(Column, sizes: AttributeCapability.Sizes)
    }

    enum BoxCox {
        case automatic, fixed(Double)
    }

    struct Settings {
        var limits: [ControlLimits] = []
        var estimation: ControlCharts.EstimationSelection?
        var estimationColumn: String?
        var boxCox: BoxCox?
        var laney = false
    }

    static func report(_ kind: AssistantControlComparison.Kind, input: Input, settings: Settings, in sheet: Worksheet,
                       lines: [String], cancellation: () throws -> Void) throws -> AnalysisRun {
        let fixed = !settings.limits.isEmpty
        guard settings.limits.allSatisfy({
            $0.lower.isFinite && $0.center.isFinite && $0.upper.isFinite && $0.lower <= $0.center && $0.center <= $0.upper
        }), !fixed || settings.limits.count == kind.series.count && settings.estimation == nil && !settings.laney else {
            throw SigmaError.invalid("Укажите упорядоченные известные границы для каждой карты либо оцените их по данным.")
        }
        if fixed {
            let last = settings.limits[settings.limits.count - 1]
            guard last.lower >= 0, kind != .proportion || last.upper <= 1 else {
                throw SigmaError.invalid("Границы для разброса и частоты должны быть неотрицательными. Для карты P используйте доли от 0 до 1.")
            }
        }
        let use: (Int) -> Bool = { index in settings.estimation?.uses(index) ?? true }
        var sources: [Column]
        let rawCharts: [ControlChartSeries]
        var diagnostics: [[Cell]] = []
        var dispersion: AttributeDispersion?
        var metrics: [AnalysisMetric] = []
        var parameters = fixed ? ["Границы и центральная линия заданы в FCLIMITS"] : ["Границы оценены по данным"]
        parameters += ControlCharts.controlChartNotes(lines: lines)

        switch input {
        case .measurements(var columns, let grouping):
            sources = columns
            if case .identifiers(let ids) = grouping { sources.append(ids) }
            if let boxCox = settings.boxCox {
                let data = columns[0].sampleNumbers
                guard data.compactMap({ $0 }).allSatisfy({ $0 > 0 }) else {
                    throw SigmaError.invalid("Для преобразования Бокса — Кокса нужны положительные значения.")
                }
                let lambda: Double
                switch boxCox {
                case .fixed(let value): lambda = value
                case .automatic:
                    let baseline = data.enumerated().map { use($0.offset + 1) ? $0.element : nil }
                    let scope = Column(id: columns[0].id, name: columns[0].name, kind: .numeric,
                                       values: baseline.map { $0.map(Cell.number) ?? .missing })
                    let fitted = try ControlBoxCox.fit([scope], grouping: .size(1), fixed: nil, storing: false,
                                                     sheet: sheet, command: "", cancellation: cancellation).0
                    guard let estimate = fitted?.minitabTables?.last?.rows
                        .first(where: { $0.first == .text("Округлённое λ") })?.last?.number
                        ?? fitted?.minitabTables?.last?.rows.first?.last?.number else { throw Statistics.rangeError }
                    lambda = estimate
                }
                columns = try ControlBoxCox.fit(columns, grouping: grouping, fixed: lambda, storing: true, sheet: sheet,
                                               command: "", cancellation: cancellation).1
                parameters.append("Преобразование Бокса — Кокса, λ = \(lambda.formatted())")
            }
            var options = ControlCharts.MeasurementSettings()
            options.estimation = settings.estimation
            options.tests = kind == .individuals || fixed ? [1, 2] : [1, 2, 7]
            if let limits = settings.limits.first {
                options.means = [limits.center]
                // A positive placeholder lets the existing chart builder calculate observed points without estimating σ.
                options.sigmas = [1]
            }
            let run: AnalysisRun
            if kind == .individuals {
                run = try ControlCharts.individualReport(.combined, column: columns[0], in: sheet, settings: options,
                                                        command: lines, title: nil, cancellation: cancellation)
            } else {
                let layout: ControlCharts.SubgroupLayout
                switch grouping {
                case .size(let size): layout = .size(size)
                case .identifiers(let column): layout = .identifiers(column)
                case .acrossRows: layout = .rows
                }
                let method: ControlCharts.MeasurementMethod = kind == .meanRange ? .xbarRange : .xbarDeviation
                let dispersion: ControlCharts.Dispersion = kind == .meanRange ? .range : .standardDeviation
                run = try ControlCharts.subgroupReport(method, dispersion: dispersion, columns: columns, layout: layout,
                                                       in: sheet, settings: options, pooled: false, command: lines, title: nil,
                                                       monitoring: settings,
                                                       cancellation: cancellation)
            }
            rawCharts = run.controlCharts ?? []
            metrics = fixed ? run.metrics.filter { !$0.name.contains("(σ)") } : run.metrics
            if !fixed, let chart = rawCharts.first {
                let baseline = chart.points.filter { use($0.index) && $0.value != nil }
                let count = baseline.reduce(0) { $0 + $1.size }
                diagnostics.append([.text("Объём данных для границ"), .number(Double(count)),
                                    .text(count < 100 ? "Менее 100 наблюдений для оценки границ." : "Не менее 100 наблюдений.")])
                if kind == .individuals, let test = try? NormalProbabilityPlot.fit(sorted: baseline.compactMap(\.value).sorted(),
                                                                                  cancellation: cancellation) {
                    let p = test.test.pValue
                    diagnostics.append([.text("Нормальность"), .number(p),
                                        .text(p < 0.05 ? "Тест Андерсона — Дарлинга выявил отклонение от нормальности."
                                                       : "Тест Андерсона — Дарлинга допускает нормальную модель.")])
                }
            }

        case .counts(let column, let selection):
            let data = column.sampleNumbers
            guard column.kind == .numeric else { throw SigmaError.invalid("Выберите числовой столбец счётчиков.") }
            sources = [column]
            let sizes: [Double?]
            switch selection {
            case .constant(let value): sizes = Array(repeating: value, count: data.count)
            case .column(let size):
                guard size.id != column.id, size.kind == .numeric else {
                    throw SigmaError.invalid("Выберите отдельный числовой столбец размеров выборок.")
                }
                sources.append(size)
                sizes = data.indices.map { size.values.indices.contains($0) ? size.values[$0].number : nil }
            }
            guard settings.estimation?.rows.max() ?? 0 <= data.count else {
                throw SigmaError.invalid("Номер исключаемой подгруппы превышает число строк счётчиков.")
            }
            let isP = kind == .proportion
            let chartKind: ControlChartKind = isP ? (settings.laney ? .laneyP : .p) : (settings.laney ? .laneyU : .u)
            let result = try ControlCharts.attributes(chartKind, counts: data, sizes: sizes,
                options: .init(tests: [1, 2], historicalMean: settings.limits.first?.center), stamps: [], testLengths: [:],
                estimation: settings.estimation)
            rawCharts = [result.series]
            metrics = [.init("Подгруппы", Double(result.subgroups)), .init("Пропуски", Double(result.missing))]
            if let sigma = result.sigmaZ { metrics.append(.init(ControlChartTables.laneySigmaTitle, sigma)) }
            let small = result.series.points.count { point in
                point.exposure.map { $0 * result.center < 0.5 } == true
            }
            diagnostics.append([.text("Размер подгрупп"), .number(Double(small)),
                .text(small == 0 ? "Ожидаемое число дефектов не ниже 0,5 во всех подгруппах." : "В указанных подгруппах ожидается меньше 0,5 дефекта.")])
            if !fixed {
                let baseline = result.series.points.compactMap { point -> Double? in
                    use(point.index) ? point.exposure : nil
                }
                if let average = try? Statistics.center(baseline), let required = requiredSubgroups(rate: result.center, size: average, isP: isP) {
                    diagnostics.append([.text("Подгруппы для оценки границ"), .number(Double(baseline.count)),
                        .text("Расчётный минимум: \(required.formatted()).")])
                }
                let retained = data.enumerated().map { use($0.offset + 1) ? $0.element : nil }
                dispersion = try? ControlCharts.diagnoseDispersion(isP ? .binomial : .poisson, counts: retained, sizes: sizes)
                if let dispersion {
                    let detail: String = switch dispersion.classification {
                    case .withinLimits: "Разброс в пределах ожидаемого."
                    case .underdispersed: "Разброс ниже ожидаемого."
                    case .overdispersed: "Разброс выше ожидаемого."
                    }
                    diagnostics.append([.text("Разброс"), .number(dispersion.ratio), .text(detail)])
                }
            }
        }
        try cancellation()
        let charts = rawCharts.enumerated().map { index, source in
            // The plotted coordinates can be indistinguishable after rounding.
            // Keep the decisions made on the original measurements.
            if source.kind == .mean || (source.kind == .individuals && !fixed) { return source }
            if !fixed, case .counts = input { return source }
            let limits = fixed ? settings.limits[index] : nil
            let tests = index == 0 ? [1, 2] : [1]
            let samples = source.points.map { point in
                let bounds = point.value == nil ? nil : limits ?? point.limits
                let sd = bounds.map { ($0.upper - $0.center) / 3 } ?? 0
                var sample = ControlCharts.Sample(value: point.value, label: point.label, size: point.size,
                                                  exposure: point.exposure, limits: bounds, sd: sd)
                if case .counts(let counts, _) = input, let limits, let n = point.exposure,
                   let count = counts.values[point.index - 1].number {
                    // FCLIMITS supplies rates. Compare k with n*limit in one
                    // rounding, without first rounding the observed ratio.
                    sample.ruleOne = count.addingProduct(-n, limits.lower) < 0 || count.addingProduct(-n, limits.upper) > 0
                    let gap = count.addingProduct(-n, limits.center)
                    sample.sideOfCenter = gap > 0 ? 1 : (gap < 0 ? -1 : 0)
                }
                return sample
            }
            var chart = ControlCharts.series(source.kind, samples, tests: tests)
            chart.axisLabel = source.axisLabel
            return chart
        }
        let signals = charts.reduce(0) { $0 + $1.signals.count }
        diagnostics.insert([.text("Устойчивость"), .number(Double(signals)),
                            .text(signals == 0 ? "Сигналов особых причин нет." : "На картах обнаружены сигналы особых причин.")], at: 0)
        var report = AnalysisRun(title: "Помощник · " + title + " · " + kind.rawValue, worksheet: sheet.name, worksheetID: sheet.id,
                                 worksheetRevision: sheet.dataRevision, inputs: sources.map(\.name), parameters: parameters, metrics: metrics,
                                 controlCharts: charts, dispersionDiagnostic: dispersion)
        report.minitabTables = [.init(section: nil, title: "Карта проверки", headers: ["Проверка", "Значение", "Вывод"], rows: diagnostics)]
            + charts.map(ControlChartTables.table)
        if let sigma = metrics.first(where: { $0.name == ControlChartTables.laneySigmaTitle })?.value {
            report.minitabTables?.append(ControlChartTables.laneySigmaTable(sigma))
        }
        var identifiers = Set<String>()
        report.minitabSourceColumns = (sources.map(\.id) + [settings.estimationColumn].compactMap { $0 })
            .filter { identifiers.insert($0).inserted }
        report.minitabCommandLines = lines
        return report
    }

    // Appendix C of Minitab's Attribute Control Charts paper, targeting a 2% false-alarm rate.
    private static func requiredSubgroups(rate: Double, size: Double, isP: Bool) -> Double? {
        let z95 = -Statistics.normalQuantile(0.05), z99 = -Statistics.normalQuantile(0.01)
        let variance = isP ? rate * (1 - rate) / size : rate / size
        guard variance > 0, variance.isFinite else { return nil }
        let threshold = rate + z99 * sqrt(variance)
        var low = 0.0, high = rate
        for _ in 0..<60 {
            let candidate = low + (high - low) / 2
            let sd = sqrt(isP ? candidate * (1 - candidate) / size : candidate / size)
            if candidate + 3 * sd < threshold { low = candidate } else { high = candidate }
        }
        let estimate = ceil(variance * pow(z95 / (rate - low), 2))
        return estimate.isFinite ? estimate : nil
    }
}
