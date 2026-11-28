import Charts
import SigmaCore
import SwiftUI

struct VariableAcceptanceForm {
    var creates = true
    var lower = "", upper = "", sigma = "", k = ""
    var aql = "", rql = "", alpha = "", beta = "", lot = "", additional = ""
    var sizes = "", distances = ""
    var unit = AcceptanceSampling.Unit.percent
    var oc = true, aoq = false, ati = false, region = false, oneGraph = false, wallis = false

    var allowsRegion: Bool {
        !lower.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && !upper.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && sigma.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func decision(in column: Column) throws -> VariableAcceptanceSampling.Decision {
        guard let distance = try number(k) else { throw SigmaError.invalid("Укажите критическое расстояние k.") }
        return try VariableAcceptanceSampling.decide(column, specifications: specifications(), criticalDistance: distance)
    }

    func input() throws -> (VariableAcceptanceSampling.Request, VariableAcceptanceSampling.Options) {
        var options = VariableAcceptanceSampling.Options()
        options.specifications = try specifications()
        options.unit = unit
        options.aql = try number(aql)
        options.rql = try number(rql)
        options.lotSize = try number(lot).map(integer)
        options.additionalLevels = try list(additional)
        options.curves = []
        if oc { options.curves.insert(.oc) }
        if aoq { options.curves.insert(.aoq) }
        if ati { options.curves.insert(.ati) }
        options.oneGraph = oneGraph
        options.acceptanceRegion = region && allowsRegion
        if creates {
            if let value = try number(alpha) { options.alpha = value / 100 }
            if let value = try number(beta) { options.beta = value / 100 }
            return (.create, options)
        }
        return (.compare(sampleSizes: try list(sizes).map(integer), criticalDistances: try list(distances)), options)
    }

    private func specifications() throws -> VariableAcceptanceSampling.Specifications {
        try .init(lower: number(lower), upper: number(upper), sigma: number(sigma), wallis: wallis && allowsRegion)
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
            throw SigmaError.invalid("Введите целые объёмы выборки и партии.")
        }
        return integer
    }

    private func list(_ text: String) throws -> [Double] {
        let entries = text.split { $0.isWhitespace || $0 == ";" }.map(String.init)
        if entries.isEmpty { return [] }
        return try ToleranceSampleSize.expandList(entries) {
            guard let value = try number($0) else { throw SigmaError.invalid("Проверьте список значений.") }
            return value
        }
    }
}

struct VariableAcceptanceSamplingView: View {
    let result: VariableAcceptanceSampling.Result
    let accent: Color
    @State private var selection: AcceptanceSampling.Curve?

    private var options: VariableAcceptanceSampling.Options { result.options }
    private var hasLot: Bool { options.lotSize != nil }
    private var hasMaximum: Bool { result.evaluations.contains { $0.maximumDeviation != nil } }
    private var curves: [AcceptanceSampling.Curve] { AcceptanceSampling.Curve.allCases.filter(options.curves.contains) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            settings
            plans
            points
            if options.oneGraph || curves.count <= 1 {
                ForEach(curves, id: \.self) { curve in chart(curve) }
            } else if let first = curves.first {
                Picker("Кривая", selection: Binding(get: { selection ?? first }, set: { selection = $0 })) {
                    ForEach(curves, id: \.self) { curve in Text(curve.title).tag(curve) }
                }
                chart(selection ?? first)
            }
            ForEach(result.evaluations.indices, id: \.self) { i in
                let evaluation = result.evaluations[i]
                if !evaluation.region.isEmpty { region(evaluation) }
            }
        }
    }

    private var settings: some View {
        let specs = options.specifications
        let row = [format(specs.lower), format(specs.upper), format(specs.sigma),
                   options.lotSize.map(String.init) ?? "—", options.unit.title(for: .binomial)]
        return AnalysisResultsTable(header: ["Нижний допуск", "Верхний допуск", "Историческая сигма", "Объём партии", "Единицы качества"],
                                    rows: [row])
    }

    private var plans: some View {
        let header = ["Объём выборки", "Расстояние k", "Риск поставщика", "Риск потребителя"]
            + (hasMaximum ? ["Макс. отклонение"] : [])
            + (hasLot ? ["Макс. AOQ", "Входное качество при макс. AOQ"] : [])
        let rows = result.evaluations.map { evaluation in
            var row = [String(evaluation.plan.sampleSize), format(evaluation.plan.criticalDistance),
                       percent(evaluation.producerRisk), percent(evaluation.consumerRisk)]
            if hasMaximum { row.append(format(evaluation.maximumDeviation)) }
            if hasLot {
                row += [format(evaluation.maximumOutgoingQuality?.outgoingQuality),
                        format(evaluation.maximumOutgoingQuality?.quality)]
            }
            return row
        }
        return VStack(alignment: .leading, spacing: 8) {
            Text(result.created ? "Рассчитанный план" : "Сравнение планов")
                .font(.headline).accessibilityAddTraits(.isHeader)
            AnalysisResultsTable(header: header, rows: rows)
        }
    }

    @ViewBuilder private var points: some View {
        let rows = result.evaluations.flatMap { evaluation in
            evaluation.points.map { point in
                var row = [planTitle(evaluation.plan), format(point.quality), percent(point.accepting), percent(point.rejecting)]
                if hasLot { row += [format(point.outgoingQuality), format(point.totalInspection)] }
                return row
            }
        }
        if !rows.isEmpty {
            Text("Вероятности приёмки и отклонения").font(.headline).accessibilityAddTraits(.isHeader)
            AnalysisResultsTable(header: ["План (n, k)", "Входное качество", "Приёмка", "Отклонение"]
                                  + (hasLot ? ["AOQ", "ATI"] : []), rows: rows)
        }
    }

    private func chart(_ curve: AcceptanceSampling.Curve) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(curve.title).font(.headline).accessibilityAddTraits(.isHeader)
            Chart {
                ForEach(result.evaluations.indices, id: \.self) { index in
                    let evaluation = result.evaluations[index]
                    ForEach(evaluation.curve, id: \.quality) { point in
                        if let y = ordinate(point, curve) {
                            LineMark(x: .value("Входное качество", point.quality),
                                     y: .value(curve.title, y), series: .value("План", index))
                                .foregroundStyle(by: .value("План", planTitle(evaluation.plan)))
                        }
                    }
                }
            }
            .chartForegroundStyleScale(range: [accent, .orange, .purple, .green, .pink, .cyan])
            .chartLegend(result.evaluations.count > 1 ? .visible : .hidden)
            .chartXAxisLabel(options.unit.title(for: .binomial))
            .chartYAxisLabel(curve.title)
            .frame(height: 214)
            .accessibilityLabel(curve.title)
        }
    }

    private func region(_ evaluation: VariableAcceptanceSampling.Evaluation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Область приёмки").font(.headline).accessibilityAddTraits(.isHeader)
            if result.evaluations.count > 1 { Text(planTitle(evaluation.plan)).font(.caption) }
            Chart(Array(evaluation.region.enumerated()), id: \.offset) { entry in
                AreaMark(x: .value("Среднее", entry.element.mean),
                         yStart: .value("Нижняя граница", 0),
                         yEnd: .value("Стандартное отклонение", entry.element.deviation))
                    .foregroundStyle(accent.opacity(0.22))
                LineMark(x: .value("Среднее", entry.element.mean),
                         y: .value("Стандартное отклонение", entry.element.deviation))
                    .foregroundStyle(accent)
            }
            .chartXScale(domain: (options.specifications.lower ?? 0)...(options.specifications.upper ?? 1))
            .chartXAxisLabel("Среднее выборки")
            .chartYAxisLabel("Стандартное отклонение")
            .frame(height: 214)
            .accessibilityLabel("Область приёмки")
        }
    }

    private func ordinate(_ point: VariableAcceptanceSampling.Point, _ curve: AcceptanceSampling.Curve) -> Double? {
        switch curve {
        case .oc: point.accepting
        case .aoq: point.outgoingQuality
        case .ati: point.totalInspection
        }
    }

    private func planTitle(_ plan: VariableAcceptanceSampling.Plan) -> String {
        "(\(plan.sampleSize), \(format(plan.criticalDistance)))"
    }

    private func percent(_ value: Double?) -> String {
        value?.formatted(.percent.precision(.fractionLength(0...3))) ?? "—"
    }

    private func format(_ value: Double?) -> String {
        value?.formatted(.number.precision(.significantDigits(1...8))) ?? "—"
    }
}

struct AcceptanceDecisionView: View {
    let result: VariableAcceptanceSampling.Decision

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(result.accepted ? "Партия принята" : "Партия отклонена",
                  systemImage: result.accepted ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.headline)
                .foregroundStyle(result.accepted ? Color.green : Color.red)
                .accessibilityAddTraits(.isHeader)
            AnalysisResultsTable(header: ["Объём выборки", "Среднее", result.specifications.sigma == nil
                                          ? "Стандартное отклонение" : "Историческая сигма", "Расстояние k"],
                                 rows: [[String(result.plan.sampleSize), number(result.mean), number(result.deviation),
                                         number(result.plan.criticalDistance)]])
            AnalysisResultsTable(header: ["Критерий", "Граница", "Расчёт"], rows: criteria)
        }
    }

    private var criteria: [[String]] {
        var rows: [[String]] = []
        if let lower = result.specifications.lower { rows.append(["Нижняя граница", number(lower), "Z = \(number(result.lowerZ))"]) }
        if let upper = result.specifications.upper { rows.append(["Верхняя граница", number(upper), "Z = \(number(result.upperZ))"]) }
        if let maximum = result.maximumDeviation {
            rows.append(["Макс. отклонение", number(maximum), number(result.deviation)])
        }
        return rows
    }

    private func number(_ value: Double?) -> String {
        value?.formatted(.number.precision(.significantDigits(1...8))) ?? "—"
    }
}
