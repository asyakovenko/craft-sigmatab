import Charts
import SigmaCore
import SwiftUI

struct AcceptanceSamplingForm {
    var creates = true
    var model = AcceptanceSampling.Model.binomial
    var unit = AcceptanceSampling.Unit.percent
    var aql = "", rql = "", lot = "", levels = ""
    var alpha = "", beta = "", upperAlpha = "", upperBeta = ""
    var sizes = "", counts = ""
    var oc = true, aoq = false, ati = false, oneGraph = false

    func input() throws -> (AcceptanceSampling.Request, AcceptanceSampling.Options) {
        func number(_ text: String) throws -> Double? {
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
            guard !clean.isEmpty else { return nil }
            guard let value = Double(clean), value.isFinite else {
                throw SigmaError.invalid("Проверьте числовые значения в форме.")
            }
            return value
        }
        func list(_ text: String) throws -> [Double] {
            let entries = text.split { $0.isWhitespace || $0 == ";" }.map(String.init)
            guard !entries.isEmpty else { return [] }
            return try ToleranceSampleSize.expandList(entries) { token in
                guard let value = try number(token) else { throw SigmaError.invalid("Проверьте список значений.") }
                return value
            }
        }
        func integer(_ value: Double) throws -> Int {
            guard let result = Int(exactly: value) else {
                throw SigmaError.invalid("Введите целые значения для объёма партии, выборки и приёмочного числа.")
            }
            return result
        }
        var options = AcceptanceSampling.Options()
        options.model = model
        options.unit = unit
        options.aql = try number(aql)
        options.rql = try number(rql)
        options.lotSize = try number(lot).map(integer)
        options.additionalLevels = try list(levels)
        options.curves = []
        if oc { options.curves.insert(.oc) }
        if aoq { options.curves.insert(.aoq) }
        if ati { options.curves.insert(.ati) }
        options.oneGraph = oneGraph
        if creates {
            if let value = try number(alpha) { options.alpha = value / 100 }
            if let value = try number(beta) { options.beta = value / 100 }
            options.upperAlpha = try number(upperAlpha).map { $0 / 100 }
            options.upperBeta = try number(upperBeta).map { $0 / 100 }
            return (.create, options)
        }
        return (.compare(sampleSizes: try list(sizes).map(integer),
                         acceptanceNumbers: try list(counts).map(integer)), options)
    }
}

struct AcceptanceSamplingView: View {
    let result: AcceptanceSampling.Result
    let accent: Color
    @State private var selection: AcceptanceSampling.Curve?

    private var options: AcceptanceSampling.Options { result.options }
    private var hasLot: Bool { options.lotSize != nil }
    private var curves: [AcceptanceSampling.Curve] { AcceptanceSampling.Curve.allCases.filter(options.curves.contains) }
    private var planRows: [[String]] {
        result.evaluations.map { evaluation in
            var row = [String(evaluation.plan.sampleSize), String(evaluation.plan.acceptanceNumber),
                       percent(evaluation.producerRisk), percent(evaluation.consumerRisk)]
            if hasLot {
                row += [number(evaluation.maximumOutgoingQuality?.outgoingQuality),
                        number(evaluation.maximumOutgoingQuality?.quality)]
            }
            return row
        }
    }

    private var probabilityRows: [[String]] {
        result.evaluations.flatMap { evaluation in
            evaluation.points.map { point in
                var row = [planTitle(evaluation.plan), number(point.quality), percent(point.accepting), percent(point.rejecting)]
                if hasLot { row += [number(point.outgoingQuality), number(point.totalInspection, digits: 2)] }
                return row
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            AnalysisResultsTable(header: ["Распределение", "Единицы качества", "Объём партии"],
                                 rows: [[options.model.title, options.unit.title(for: options.model),
                                         options.lotSize.map(String.init) ?? "—"]])
            Text(result.created ? "Рассчитанные планы" : "Сравнение планов")
                .font(.headline).accessibilityAddTraits(.isHeader)
            AnalysisResultsTable(header: ["Объём выборки", "Приёмочное число", "Риск поставщика", "Риск потребителя"]
                                 + (hasLot ? ["Макс. AOQ", "Входное качество при макс. AOQ"] : []), rows: planRows)
            if !probabilityRows.isEmpty {
                Text("Вероятности приёмки и отклонения").font(.headline).accessibilityAddTraits(.isHeader)
                AnalysisResultsTable(header: ["План (n, c)", "Входное качество", "Приёмка", "Отклонение"]
                                      + (hasLot ? ["AOQ", "ATI"] : []), rows: probabilityRows)
            }
            if options.oneGraph || curves.count <= 1 {
                ForEach(curves, id: \.self) { curve in chart(curve) }
            } else if let first = curves.first {
                Picker("Кривая", selection: Binding(get: { selection ?? first }, set: { selection = $0 })) {
                    ForEach(curves, id: \.self) { curve in Text(curve.title).tag(curve) }
                }
                chart(selection ?? first)
            }
        }
    }

    private func chart(_ curve: AcceptanceSampling.Curve) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(curve.title).font(.headline).accessibilityAddTraits(.isHeader)
            Chart {
                ForEach(result.evaluations.indices, id: \.self) { index in
                    let evaluation = result.evaluations[index]
                    ForEach(evaluation.curve, id: \.quality) { point in
                        if let y = ordinate(point, curve: curve) {
                            LineMark(x: .value("Входное качество", point.quality),
                                     y: .value(curve.title, y),
                                     series: .value("План", index))
                            .foregroundStyle(by: .value("План", planTitle(evaluation.plan)))
                        }
                    }
                }
            }
            .chartForegroundStyleScale(range: [accent, .orange, .purple, .green, .pink, .cyan])
            .chartLegend(result.evaluations.count > 1 ? .visible : .hidden)
            .chartXScale(domain: 0...upperQuality)
            .chartYScale(domain: 0...upperValue(curve))
            .chartXAxisLabel(options.unit.title(for: options.model))
            .chartYAxisLabel(yLabel(curve))
            .frame(height: 214)
            .accessibilityLabel(curve.title)
        }
    }

    private var upperQuality: Double {
        max(1e-12, result.evaluations.compactMap { $0.curve.last?.quality }.max() ?? 1)
    }

    private func upperValue(_ curve: AcceptanceSampling.Curve) -> Double {
        if curve == .oc { return 1 }
        if curve == .ati { return Double(options.lotSize ?? 1) }
        return max(1e-12, (result.evaluations.compactMap { $0.maximumOutgoingQuality?.outgoingQuality }.max() ?? 0) * 1.06)
    }

    private func ordinate(_ point: AcceptanceSampling.Point, curve: AcceptanceSampling.Curve) -> Double? {
        switch curve {
        case .oc: point.accepting
        case .aoq: point.outgoingQuality
        case .ati: point.totalInspection
        }
    }

    private func yLabel(_ curve: AcceptanceSampling.Curve) -> String {
        switch curve {
        case .oc: "Вероятность приёмки"
        case .aoq: options.unit.title(for: options.model)
        case .ati: "Изделий на партию"
        }
    }

    private func number(_ value: Double?, digits: Int = 5) -> String {
        value?.formatted(.number.precision(.fractionLength(0...digits))) ?? "—"
    }

    private func percent(_ value: Double?) -> String {
        value?.formatted(.percent.precision(.fractionLength(0...3))) ?? "—"
    }

    private func planTitle(_ plan: AcceptanceSampling.Plan) -> String {
        "(\(plan.sampleSize), \(plan.acceptanceNumber))"
    }
}
