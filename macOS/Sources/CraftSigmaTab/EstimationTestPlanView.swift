import SigmaCore
import SwiftUI

struct EstimationTestPlanForm {
    enum PlanningMode: String, CaseIterable, Sendable {
        case parameters = "Параметры распределения"
        case twoPercentiles = "Два процентиля"
        case shapeAndPercentile = "Форма или масштаб и процентиль"
        case locationAndPercentile = "Положение и процентиль"
        case percentile = "Один процентиль"
    }

    enum CensoringMode: String, CaseIterable, Sendable {
        case none = "Без цензурирования"
        case rightTime = "По времени"
        case rightFailures = "По доле отказов"
        case equalTime = "Равные интервалы времени"
        case equalLogTime = "Равные интервалы логарифма времени"
        case equalFailures = "Равные доли отказов между инспекциями"

        var right: Bool { self == .rightTime || self == .rightFailures }
    }

    var distribution = EstimationTestPlan.Distribution.weibull
    var planningMode = PlanningMode.parameters
    var exponentialPlanningMode = PlanningMode.parameters
    var location = "", shape = "", firstTime = "", firstPercent = "", secondTime = "", secondPercent = ""
    var knownShape = false
    var estimatesReliability = false
    var target = "", precisions = "", confidence = ""
    var bound = EstimationTestPlan.Bound.lower
    var twoSided = false
    var censoring = CensoringMode.none
    var rightValues = "", usesColumns = false
    var censorColumns: Set<String> = [], weightColumns: Set<String> = []
    var inspections = "", firstInspection = "", lastInspection = "", totalFailures = ""

    var activePlanning: PlanningMode { distribution == .exponential ? exponentialPlanningMode : planningMode }
    var usesLocation: Bool { activePlanning == .parameters || activePlanning == .locationAndPercentile }
    var usesShape: Bool {
        distribution != .exponential && (activePlanning == .parameters || activePlanning == .shapeAndPercentile)
    }

    func input(in sheet: Worksheet) throws -> (EstimationTestPlan.Target, [Double], [EstimationTestPlan.Censoring],
                                                EstimationTestPlan.Options, [String]) {
        var options = EstimationTestPlan.Options()
        options.distribution = distribution
        options.bound = bound
        options.twoSided = twoSided
        if let value = try number(confidence) { options.confidence = value / 100 }
        if usesLocation { options.planning.location = try required(location) }
        if usesShape {
            options.planning.shapeOrScale = try required(shape)
            options.planning.knownShapeOrScale = knownShape
        }
        if activePlanning != .parameters {
            options.planning.percentiles = [try .init(probability: required(firstPercent) / 100, time: required(firstTime))]
            if activePlanning == .twoPercentiles {
                options.planning.percentiles.append(try .init(probability: required(secondPercent) / 100, time: required(secondTime)))
            }
        }
        let targetValue = try required(target)
        let target: EstimationTestPlan.Target = estimatesReliability ? .reliability(time: targetValue) : .percentile(targetValue / 100)
        let distances = try list(precisions).map { estimatesReliability ? $0 / 100 : $0 }
        let schemes: [EstimationTestPlan.Censoring]
        var inputs: [String] = []
        switch censoring {
        case .none: schemes = [.none]
        case .rightTime, .rightFailures:
            if usesColumns {
                let columns = sheet.columns.filter { censorColumns.contains($0.id) }
                let percentages = sheet.columns.filter { weightColumns.contains($0.id) }
                guard columns.count == censorColumns.count, percentages.count == weightColumns.count else {
                    throw SigmaError.invalid("Обновите выбор столбцов цензурирования.")
                }
                schemes = try EstimationTestPlan.rightCensoring(values: columns, percentages: percentages,
                                                               byTime: censoring == .rightTime)
                inputs = (columns + percentages).map(\.name)
            } else {
                schemes = try list(rightValues).map { value in
                    censoring == .rightTime ? .rightTime([.init(value: value, fraction: 1)])
                        : .rightFailures([.init(value: value / 100, fraction: 1)])
                }
            }
        case .equalTime:
            schemes = [.equalTime(count: try inspectionCount(), last: try required(lastInspection))]
        case .equalLogTime:
            schemes = [.equalLogTime(count: try inspectionCount(), first: try required(firstInspection),
                                     last: try required(lastInspection))]
        case .equalFailures:
            schemes = [.equalFailures(count: try inspectionCount(), total: try required(totalFailures) / 100)]
        }
        return (target, distances, schemes, options, inputs)
    }

    private func inspectionCount() throws -> Int {
        guard let count = Int(exactly: try required(inspections)) else {
            throw SigmaError.invalid("Число инспекций должно быть целым.")
        }
        return count
    }

    private func number(_ text: String) throws -> Double? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        if value.isEmpty { return nil }
        guard let number = Double(value), number.isFinite else { throw SigmaError.invalid("Проверьте числовые значения в форме.") }
        return number
    }

    private func required(_ text: String) throws -> Double {
        guard let value = try number(text) else { throw SigmaError.invalid("Заполните числовые параметры плана.") }
        return value
    }

    private func list(_ text: String) throws -> [Double] {
        let entries = text.split { $0.isWhitespace || $0 == ";" }.map(String.init)
        return try ToleranceSampleSize.expandList(entries) { try required($0) }
    }
}

struct EstimationTestPlanView: View {
    let result: EstimationTestPlan.Result

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            settings
            Text("Объёмы выборок").font(.headline).accessibilityAddTraits(.isHeader)
            sampleTable
            ForEach(result.scenarios.indices, id: \.self) { index in
                let scenario = result.scenarios[index]
                if scenario.inspections.count > 0 { inspections(scenario) }
                else {
                    switch scenario.censoring {
                    case .rightTime(let groups), .rightFailures(let groups):
                        if groups.count > 1 { groupTable(groups, scenario: scenario) }
                    default: EmptyView()
                    }
                }
            }
        }
    }

    private var reliability: Bool { if case .reliability = result.target { true } else { false } }

    private var settings: some View {
        var header = ["Распределение", result.options.distribution.parameterTitle, "Целевое доверие"]
        var row = [result.options.distribution.title, number(result.planningLocation), percent(result.options.confidence)]
        if let shape = result.planningShapeOrScale {
            header.append(result.options.distribution == .weibull ? "Форма" : "Масштаб")
            row.append(number(shape))
        }
        switch result.target {
        case .percentile(let probability):
            header.append("Процентиль \(percent(probability))")
            row.append(number(result.planningEstimate))
        case .reliability(let time):
            header.append("Надёжность за \(number(time))")
            row.append(percent(result.planningEstimate))
        }
        header.append("Интервал")
        row.append(result.options.twoSided ? "Двусторонний" : result.options.bound.title)
        return AnalysisResultsTable(header: header, rows: [row])
    }

    private var sampleTable: some View {
        let hasIssues = result.scenarios.contains { $0.rows.contains { $0.unavailable != nil } }
        let header = ["Цензурирование", "Точность", "Объём выборки", "Достигнутое доверие", "Ожидается отказов, %"]
            + (hasIssues ? ["Результат"] : [])
        let rows = result.scenarios.flatMap { scenario in
            scenario.rows.map { row in
                var output = [label(scenario.censoring), reliability ? percent(row.precision) : number(row.precision),
                              row.sampleSize.map(String.init) ?? "—", percent(row.actualConfidence), percent(scenario.expectedFailures)]
                if hasIssues { output.append(row.unavailable?.title ?? "Рассчитан") }
                return output
            }
        }
        return AnalysisResultsTable(header: header, rows: rows)
    }

    private func label(_ censoring: EstimationTestPlan.Censoring) -> String {
        switch censoring {
        case .rightTime(let groups) where groups.count == 1: return "Время \(number(groups[0].value))"
        case .rightFailures(let groups) where groups.count == 1: return "Отказы \(percent(groups[0].value))"
        default: return censoring.title
        }
    }

    private func inspections(_ scenario: EstimationTestPlan.Scenario) -> some View {
        DisclosureGroup("Расписание инспекций") {
            AnalysisResultsTable(header: ["Инспекция", "Время", "Ожидаемая доля отказов"],
                                 rows: scenario.inspections.enumerated().map { index, step in
                                     [String(index + 1), step.time.map { number($0) } ?? "До всех отказов",
                                      percent(step.cumulativeFailures)]
                                 })
        }
    }

    private func groupTable(_ groups: [EstimationTestPlan.Group], scenario: EstimationTestPlan.Scenario) -> some View {
        let byTime: Bool = if case .rightTime = scenario.censoring { true } else { false }
        return DisclosureGroup("Распределение по группам") {
            AnalysisResultsTable(header: ["Группа", byTime ? "Время" : "Доля отказов", "Доля изделий"],
                                 rows: groups.enumerated().map { index, group in
                                     [String(index + 1), byTime ? number(group.value) : percent(group.value), percent(group.fraction)]
                                 })
        }
    }

    private func number(_ value: Double?) -> String {
        value?.formatted(.number.precision(.significantDigits(1...8))) ?? "—"
    }

    private func percent(_ value: Double?) -> String {
        value?.formatted(.percent.precision(.fractionLength(0...4))) ?? "—"
    }
}
