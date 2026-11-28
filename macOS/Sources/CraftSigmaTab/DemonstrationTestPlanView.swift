import Charts
import SigmaCore
import SwiftUI

struct DemonstrationTestPlanForm {
    enum Criterion: String, CaseIterable {
        case parameter, percentile, reliability, mean

        func title(for distribution: DemonstrationTestPlan.Distribution) -> String {
            switch self {
            case .parameter: distribution.parameterTitle
            case .percentile: "Процентиль времени до отказа"
            case .reliability: "Вероятность безотказной работы"
            case .mean: "Среднее время до отказа (MTTF)"
            }
        }
    }

    var distribution = DemonstrationTestPlan.Distribution.weibull
    var criterion = Criterion.parameter
    var hasSampleSizes = true
    var sizes = "", times = "", failures = "0"
    var goal = "", goalTime = "", assumed = "", confidence = ""
    var showGraph = true, overlay = false
    var xMinimum = "", xMaximum = ""

    func input() throws -> (DemonstrationTestPlan.Goal, [Int], DemonstrationTestPlan.Request, DemonstrationTestPlan.Options) {
        var options = DemonstrationTestPlan.Options()
        options.distribution = distribution
        options.showGraph = showGraph
        options.overlayFailures = showGraph && overlay
        if let value = try number(confidence) { options.confidence = value / 100 }
        if distribution != .exponential {
            guard let value = try number(assumed) else {
                throw SigmaError.invalid("Укажите параметр формы или масштаба распределения.")
            }
            options.assumedParameter = value
        }
        if showGraph {
            options.xMinimum = try number(xMinimum)
            options.xMaximum = try number(xMaximum)
        }
        guard let value = try number(goal) else { throw SigmaError.invalid("Укажите целевое значение испытания.") }
        let target: DemonstrationTestPlan.Goal
        switch criterion {
        case .parameter: target = .parameter(value)
        case .mean: target = .meanTime(value)
        case .reliability, .percentile:
            guard let time = try number(goalTime) else { throw SigmaError.invalid("Укажите время, к которому относится цель.") }
            target = criterion == .reliability ? .reliability(probability: value, time: time)
                : .percentile(probability: value / 100, time: time)
        }
        let counts = try list(failures).map(integer)
        let request: DemonstrationTestPlan.Request = hasSampleSizes
            ? .sampleSizes(try list(sizes).map(integer)) : .testingTimes(try list(times))
        return (target, counts, request, options)
    }

    private func number(_ text: String) throws -> Double? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        if clean.isEmpty { return nil }
        guard let value = Double(clean), value.isFinite else {
            throw SigmaError.invalid("Проверьте числовые значения в форме.")
        }
        return value
    }

    private func integer(_ value: Double) throws -> Int {
        guard let integer = Int(exactly: value) else {
            throw SigmaError.invalid("Введите целое число изделий или отказов.")
        }
        return integer
    }

    private func list(_ text: String) throws -> [Double] {
        let entries = text.split { $0.isWhitespace || $0 == ";" }.map(String.init)
        return try ToleranceSampleSize.expandList(entries) {
            guard let value = try number($0) else { throw SigmaError.invalid("Проверьте список значений.") }
            return value
        }
    }
}

struct DemonstrationTestPlanView: View {
    let result: DemonstrationTestPlan.Result
    let accent: Color
    @State private var selection = 0

    private var options: DemonstrationTestPlan.Options { result.options }
    private var hasUnavailable: Bool { result.rows.contains { $0.unavailable != nil } }

    private var chartGroups: [[DemonstrationTestPlan.Row]] {
        let rows = result.rows.filter { !$0.curve.isEmpty }
        if options.overlayFailures {
            switch result.request {
            case .sampleSizes(let sizes): return sizes.map { size in rows.filter { $0.sampleSize == size } }.filter { !$0.isEmpty }
            case .testingTimes(let times): return times.map { time in rows.filter { $0.time == time } }.filter { !$0.isEmpty }
            }
        }
        let groups = Dictionary(grouping: rows, by: \.maxFailures)
        return groups.keys.sorted().compactMap { groups[$0] }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            settings
            Text("Планы испытаний").font(.headline).accessibilityAddTraits(.isHeader)
            AnalysisResultsTable(header: ["Допустимо отказов", "Объём выборки", "Время на изделие", "Достигнутое доверие"]
                                  + (hasUnavailable ? ["Результат"] : []), rows: tableRows)
            let graphs = chartGroups
            if !graphs.isEmpty {
                if graphs.count > 1 {
                    Picker("Группа планов", selection: $selection) {
                        ForEach(graphs.indices, id: \.self) { index in
                            Text(groupTitle(graphs[index])).tag(index)
                        }
                    }
                }
                chart(graphs[min(selection, graphs.count - 1)])
            }
        }
    }

    private var settings: some View {
        var header = ["Распределение", options.distribution.parameterTitle, "Целевое доверие"]
        var row = [options.distribution.title, number(result.targetParameter), percent(options.confidence)]
        if options.distribution != .exponential {
            header.append(options.distribution == .weibull ? "Форма" : "Масштаб")
            row.append(number(options.assumedParameter))
        }
        switch result.goal {
        case .parameter: break
        case .meanTime(let time):
            header.append("Целевое MTTF")
            row.append(number(time))
        case .percentile(let probability, let time):
            header.append("Целевой процентиль")
            row.append("\(percent(probability)) за \(number(time))")
        case .reliability(let probability, let time):
            header.append("Целевая надёжность")
            row.append("\(percent(probability)) за \(number(time))")
        }
        return AnalysisResultsTable(header: header, rows: [row])
    }

    private var tableRows: [[String]] {
        result.rows.map { row in
            var cells = [String(row.maxFailures), row.sampleSize.map(String.init) ?? "—", number(row.time), percent(row.confidence)]
            if hasUnavailable { cells.append(row.unavailable?.title ?? "Рассчитан") }
            return cells
        }
    }

    private func groupTitle(_ rows: [DemonstrationTestPlan.Row]) -> String {
        guard let row = rows.first else { return "" }
        guard options.overlayFailures else { return "Допустимо отказов: \(row.maxFailures)" }
        switch result.request {
        case .sampleSizes: return "Объём \(row.sampleSize.map(String.init) ?? "—")"
        case .testingTimes: return "Время \(number(row.time))"
        }
    }

    private func chart(_ rows: [DemonstrationTestPlan.Row]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Вероятность прохождения испытания").font(.headline).accessibilityAddTraits(.isHeader)
            probabilityChart(rows)
        }
    }

    private func probabilityChart(_ rows: [DemonstrationTestPlan.Row]) -> some View {
        let xLabel = options.distribution.usesRatio ? "Отношение к цели" : "Прирост относительно цели"
        return Chart {
            ForEach(rows.indices, id: \.self) { index in
                let row = rows[index]
                ForEach(row.curve, id: \.improvement) { point in
                    LineMark(x: .value("Улучшение", point.improvement),
                             y: .value("Вероятность прохождения", 100 * point.passing),
                             series: .value("План", index))
                        .foregroundStyle(by: .value("План", lineTitle(row)))
                }
            }
        }
        .chartForegroundStyleScale(range: [accent, .orange, .purple, .green, .pink, .cyan])
        .chartLegend(rows.count > 1 ? .visible : .hidden)
        .chartXScale(domain: result.graphDomain)
        .chartYScale(domain: 0.0...100.0)
        .chartXAxisLabel(xLabel)
        .chartYAxisLabel("Вероятность прохождения, %")
        .frame(height: 245)
        .accessibilityLabel("Вероятность прохождения испытания")
    }

    private func lineTitle(_ row: DemonstrationTestPlan.Row) -> String {
        if options.overlayFailures { return "Допустимо отказов: \(row.maxFailures)" }
        switch result.request {
        case .sampleSizes: return "Объём \(row.sampleSize.map(String.init) ?? "—")"
        case .testingTimes: return "Время \(number(row.time))"
        }
    }

    private func number(_ value: Double?) -> String {
        value?.formatted(.number.precision(.significantDigits(1...8))) ?? "—"
    }

    private func percent(_ value: Double?) -> String {
        value?.formatted(.percent.precision(.fractionLength(0...4))) ?? "—"
    }
}
