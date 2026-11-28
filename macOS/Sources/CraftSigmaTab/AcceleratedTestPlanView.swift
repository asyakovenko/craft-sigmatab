import SigmaCore
import SwiftUI

struct AcceleratedTestPlanForm {
    typealias Plan = AcceleratedTestPlan

    enum CoefficientInput: String, CaseIterable {
        case coefficients = "Константа и наклон"
        case twoPoints = "Два процентиля"
        case pointAndSlope = "Процентиль и наклон"
        case pointAndIntercept = "Процентиль и константа"
    }

    enum AllocationInput: String, CaseIterable {
        case search = "Найти лучшие"
        case fixed = "Указать доли"
        case both = "Сравнить с указанными"
    }

    var distribution = Plan.Distribution.weibull
    var relationship = Plan.Relationship.arrhenius
    var coefficientInput = CoefficientInput.coefficients
    var shape = "", knownShape = false
    var intercept = "", slope = ""
    var firstPercent = "", firstTime = "", firstStress = ""
    var secondPercent = "", secondTime = "", secondStress = ""
    var reliability = true
    var target = "", values = "", confidence = ""
    var findsSampleSize = false
    var bound = Plan.Bound.lower
    var twoSided = false
    var designStress = "", testStresses = ""
    var allocationInput = AllocationInput.search
    var allocations = "", step = "", bestCount = ""
    var censoring = EstimationTestPlanForm.CensoringMode.none
    var inspectionCounts = "", censorValues = "", firstTimes = ""

    var usesIntercept: Bool { coefficientInput == .coefficients || coefficientInput == .pointAndIntercept }
    var usesSlope: Bool { coefficientInput == .coefficients || coefficientInput == .pointAndSlope }

    func run(in sheet: Worksheet, cancellation: () throws -> Void) throws -> AnalysisRun {
        var options = Plan.Options()
        options.distribution = distribution
        options.relationship = relationship
        if distribution != .exponential {
            options.planning.shapeOrScale = try number(shape)
            options.planning.knownShapeOrScale = knownShape
        }
        if usesIntercept { options.planning.intercept = try number(intercept) }
        if usesSlope { options.planning.slope = try number(slope) }
        if coefficientInput != .coefficients {
            options.planning.points = [
                try .init(probability: number(firstPercent) / 100, time: number(firstTime), stress: number(firstStress))
            ]
            if coefficientInput == .twoPoints {
                options.planning.points.append(
                    try .init(probability: number(secondPercent) / 100, time: number(secondTime), stress: number(secondStress)))
            }
        }
        options.twoSided = findsSampleSize && twoSided
        if findsSampleSize, !confidence.isEmpty { options.confidence = try number(confidence) / 100 }
        let goal = try number(target)
        let target: Plan.Target = reliability ? .reliability(time: goal) : .percentile(goal / 100)
        let arguments = try list(values)
        let calculation: Plan.Calculation = findsSampleSize
            ? .sampleSizes(precisions: arguments.map { reliability ? $0 / 100 : $0 }, bound: bound)
            : .standardErrors(try arguments.map(integer))
        let stresses = try list(testStresses)
        let weights = allocationInput != .search ? try list(allocations).map { $0 / 100 } : nil
        let search: Plan.Search? = allocationInput == .fixed ? nil
            : try .init(step: step.isEmpty ? 0.05 : number(step),
                        bestCount: bestCount.isEmpty ? 3 : integer(number(bestCount)))
        let design = try Plan.Design(stresses: stresses, censoring: schemes(count: stresses.count), allocations: weights)
        return try Plan.run(target: target, calculation: calculation, designStress: number(designStress),
                            designs: [design], search: search, options: options, cancellation: cancellation).report(in: sheet)
    }

    private func schemes(count: Int) throws -> [Plan.Censoring] {
        guard censoring != .none else { return [] }
        let values = try list(censorValues)
        guard values.count == count else { throw invalidCensoring }
        if censoring.right {
            return values.map { value in
                censoring == .rightTime ? .rightTime([.init(value: value, fraction: 1)])
                    : .rightFailures([.init(value: value / 100, fraction: 1)])
            }
        }
        let counts = try list(inspectionCounts).map(integer)
        let first = censoring == .equalLogTime ? try list(firstTimes) : []
        guard counts.count == 1 || counts.count == count, censoring != .equalLogTime || first.count == count else {
            throw invalidCensoring
        }
        return values.indices.map { index in
            let n = counts[counts.count == 1 ? 0 : index]
            switch censoring {
            case .equalTime: return .equalTime(count: n, last: values[index])
            case .equalLogTime: return .equalLogTime(count: n, first: first[index], last: values[index])
            default: return .equalFailures(count: n, total: values[index] / 100)
            }
        }
    }

    private var invalidCensoring: SigmaError { .invalid("Укажите по одному значению цензурирования для каждой нагрузки.") }

    private func number(_ text: String) throws -> Double {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard let number = Double(value), number.isFinite else { throw SigmaError.invalid("Проверьте числовые значения в форме.") }
        return number
    }

    private func integer(_ value: Double) throws -> Int {
        guard let integer = Int(exactly: value) else { throw SigmaError.invalid("Объём выборки и число инспекций должны быть целыми.") }
        return integer
    }

    private func list(_ text: String) throws -> [Double] {
        try ToleranceSampleSize.expandList(text.split { $0.isWhitespace || $0 == ";" }.map(String.init)) { try number($0) }
    }
}

struct AcceleratedTestPlanView: View {
    let result: AcceleratedTestPlan.Result
    typealias Plan = AcceleratedTestPlan

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            settings
            Text("Распределение по нагрузкам").font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(result.plans.indices, id: \.self) { i in
                plan(result.plans[i], index: i)
            }
        }
    }

    private var reliability: Bool { if case .reliability = result.target { true } else { false } }

    private var settings: some View {
        var header = ["Распределение", "Модель", "Константа", "Наклон", "Рабочая нагрузка"]
        var row = [result.options.distribution.title, result.options.relationship.title,
                   number(result.intercept), number(result.slope), number(result.designStress)]
        if let shape = result.shapeOrScale {
            header.append(result.options.distribution == .weibull ? "Форма" : "Масштаб")
            row.append(number(shape))
        }
        switch result.target {
        case .percentile(let p):
            header.append("Процентиль \(percent(p))")
            row.append(number(result.estimate))
        case .reliability(let time):
            header.append("Надёжность за \(number(time))")
            row.append(percent(result.estimate))
        }
        return AnalysisResultsTable(header: header, rows: [row])
    }

    private func plan(_ plan: Plan.Plan, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(index + 1). \(plan.optimized ? "План по результатам поиска" : "План с указанными долями")")
                .font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
            summary(plan)
            AnalysisResultsTable(header: ["Нагрузка", "Цензурирование", "Доля отказов", "Доля изделий", "Изделий", "Ожидается отказов"],
                                 rows: plan.levels.map { level in
                                     [number(level.stress), label(level.censoring), percent(level.failureProbability),
                                      percent(level.allocation), level.units.map(String.init) ?? "—",
                                      level.expectedFailures.map(String.init) ?? "—"]
                                 })
            if plan.levels.contains(where: { !$0.inspections.isEmpty }) {
                DisclosureGroup("Расписание инспекций") {
                    AnalysisResultsTable(header: ["Нагрузка", "Инспекция", "Время", "Накопленная доля отказов"],
                                         rows: plan.levels.flatMap { level in
                                             level.inspections.enumerated().map { i, inspection in
                                                 [number(level.stress), String(i + 1),
                                                  inspection.time.map { number($0) } ?? "До всех отказов",
                                                  percent(inspection.cumulativeFailures)]
                                             }
                                         })
                }
            }
        }
    }

    private func summary(_ plan: Plan.Plan) -> some View {
        let logError = !reliability && result.options.distribution.usesRatio
        var header = ["Объём выборки", logError ? "Стандартная ошибка в лог. шкале" : "Стандартная ошибка"]
        var row = [plan.sampleSize.map(String.init) ?? "—", number(plan.standardError)]
        if let precision = plan.precision {
            header += ["Точность", "Достигнутое доверие"]
            row += [reliability ? percent(precision) : number(precision), percent(plan.actualConfidence)]
        }
        if let unavailable = plan.unavailable {
            header.append("Результат")
            row.append(unavailable.title)
        }
        return AnalysisResultsTable(header: header, rows: [row])
    }

    private func label(_ censoring: Plan.Censoring) -> String {
        switch censoring {
        case .rightTime(let groups) where groups.count == 1: return "Время \(number(groups[0].value))"
        case .rightFailures(let groups) where groups.count == 1: return "Отказы \(percent(groups[0].value))"
        default: return censoring.title
        }
    }

    private func number(_ value: Double?) -> String {
        value?.formatted(.number.precision(.significantDigits(1...8))) ?? "—"
    }

    private func percent(_ value: Double?) -> String {
        value?.formatted(.percent.precision(.fractionLength(0...4))) ?? "—"
    }
}
