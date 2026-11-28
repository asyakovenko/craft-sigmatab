import SigmaCore
import SwiftUI

struct ToleranceSampleSizeForm: Sendable {
    var findsSampleSize = true
    var coverages = "", sizes = ""
    var minimum = "", confidence = "", errorProbability = ""
    var side = ToleranceIntervals.Side.both

    func input() throws -> (ToleranceSampleSize.Request, ToleranceSampleSize.Options) {
        func number(_ text: String, default fallback: Double? = nil) throws -> Double {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
            if value.isEmpty, let fallback { return fallback }
            guard let parsed = Double(value), parsed.isFinite else {
                throw SigmaError.invalid("Проверьте числовые значения в форме.")
            }
            return parsed
        }
        var options = ToleranceSampleSize.Options()
        options.coverage = try number(minimum, default: 95) / 100
        options.confidence = try number(confidence, default: 95) / 100
        options.errorProbability = try number(errorProbability, default: 5) / 100
        options.side = side
        let entries = (findsSampleSize ? coverages : sizes)
            .split { $0.isWhitespace || $0 == ";" }.map(String.init)
        let values = try ToleranceSampleSize.expandList(entries) { try number($0) }
        if findsSampleSize { return (.maximumCoverages(values.map { $0 / 100 }), options) }
        let counts = values.compactMap(Int.init(exactly:))
        guard counts.count == values.count else { throw SigmaError.invalid("Размеры выборки должны быть целыми.") }
        return (.sampleSizes(counts), options)
    }
}

struct ToleranceSampleSizeView: View {
    let result: ToleranceSampleSize.Result

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if result.options.sections.contains(.method) {
                AnalysisResultsTable(header: ["Мин. покрытие", "Уровень доверия", "Вероятность превышения", "Границы"],
                                     rows: [[percent(result.options.coverage), percent(result.options.confidence),
                                             percent(result.options.errorProbability), result.options.side.title]])
            }
            if result.options.sections.contains(.results) {
                let header = result.findsSampleSize ? "Макс. покрытие" : "Размер выборки"
                Text(result.findsSampleSize ? "Требуемые размеры выборки" : "Максимальное покрытие")
                    .font(.headline).accessibilityAddTraits(.isHeader)
                AnalysisResultsTable(header: [header, "Нормальный", "Непараметрический", "Достигнутое доверие",
                                              "Вероятность превышения"],
                                     rows: result.rows.map { row in
                                         [result.findsSampleSize ? percent(row.input) : Int(row.input).formatted(.number.grouping(.never)),
                                          value(row.normal), value(row.nonparametric), percent(row.achievedConfidence, digits: 2),
                                          percent(row.achievedError, digits: 3)]
                                     })
                if result.rows.contains(where: { ($0.achievedConfidence ?? 1) < result.options.confidence }) {
                    Label("В некоторых строках достигнутое доверие ниже заданного.", systemImage: "info.circle")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if result.rows.contains(where: { $0.normal.sampleSize == nil || $0.nonparametric.sampleSize == nil }) {
                    Text("Требуемый размер для ячеек с прочерком превышает предел расчёта.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func value(_ row: ToleranceSampleSize.Estimate) -> String {
        if result.findsSampleSize { return row.sampleSize?.formatted(.number.grouping(.never)) ?? "—" }
        return percent(row.maximumCoverage)
    }

    private func percent(_ value: Double?, digits: Int = 4) -> String {
        value?.formatted(.percent.precision(.fractionLength(0...digits))) ?? "—"
    }
}
