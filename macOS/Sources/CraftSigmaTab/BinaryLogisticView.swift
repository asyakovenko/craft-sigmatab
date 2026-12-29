import Charts
import SigmaCore
import SwiftUI

struct BinaryLogisticView: View {
    private enum Section: String, CaseIterable {
        case fittedLine = "Линия"
        case coefficients = "Коэффициенты"
        case fit = "Согласие"
        case roc = "ROC"
        case diagnostics = "Диагностика"
        case prediction = "Прогноз"
    }

    let result: BinaryLogistic.Result
    let source: AnalysisRun
    let accent: Color
    let addResult: (AnalysisRun) -> Void
    let addSheet: (String, [Column]) -> Void
    @State private var section: Section

    init(result: BinaryLogistic.Result, source: AnalysisRun, accent: Color, addResult: @escaping (AnalysisRun) -> Void,
         addSheet: @escaping (String, [Column]) -> Void) {
        self.result = result
        self.source = source
        self.accent = accent
        self.addResult = addResult
        self.addSheet = addSheet
        _section = State(initialValue: result.line == nil ? .coefficients : .fittedLine)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            AnalysisResultsTable(header: ["Девианс R²", "Скорр. R²", "AIC", "AICc", "BIC", "ROC AUC"],
                rows: [[percent(result.devianceRSquared), percent(result.adjustedDevianceRSquared),
                       show(result.aic), show(result.aicc), show(result.bic), show(result.auc)]])
            Picker("Раздел логистической модели", selection: $section) {
                ForEach(Section.allCases.filter { $0 != .fittedLine || result.line != nil }, id: \.self) {
                    Text($0.rawValue).tag($0)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Раздел логистической модели")
            switch section {
            case .fittedLine:
                if let line = result.line {
                    lineEquation
                    fittedLine(line)
                }
            case .coefficients: coefficients
            case .fit: fitTests
            case .roc: rocChart
            case .diagnostics: diagnostics
            case .prediction: GeneralizedForecastView(fit: .binary(result.model), source: source, addResult: addResult)
            }
        }
    }

    private var coefficients: some View {
        let odds = result.coefficients.filter { $0.oddsRatio != nil }
        return VStack(alignment: .leading, spacing: 10) {
            AnalysisResultsTable(header: ["Член модели", "Оценка", "SE", "Z", "p", "ДИ"],
                rows: result.coefficients.map { row in
                    [row.term, show(row.estimate, digits: 7), show(row.standardError, digits: 6),
                     show(row.z, digits: 5), reportedPValue(row.p) { show($0, digits: 5) }, bounds(row.interval, digits: 5)]
                })
            if !odds.isEmpty {
                AnalysisResultsTable(header: ["Член модели", "Отношение шансов", "Доверительный интервал"],
                    rows: odds.map { [$0.term, show($0.oddsRatio), bounds($0.oddsInterval)] })
            }
            ForEach(result.model.predictors.filter(\.isCategorical)) { predictor in
                if let reference = predictor.referenceLevel {
                    Text("\(predictor.name) · базовый уровень \(reference.text)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var fitTests: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Критерии согласия").font(.headline)
            if result.goodnessOfFit.isEmpty {
                Text("Недостаточно степеней свободы для оценки согласия.").foregroundStyle(.secondary)
            } else {
                statisticalTests(result.goodnessOfFit)
            }
            if let line = result.line, result.tests.count == 2 {
                Text("Девианс модели").font(.headline)
                let totalDF = result.observations.count - 1
                let errorDF = totalDF - 1
                let tests = result.tests.map { [$0.name, String($0.df), show($0.statistic), show($0.statistic), show($0.statistic), reportedPValue($0.p) { show($0) }] }
                AnalysisResultsTable(header: ["Источник", "Степени свободы", "Девианс", "Средний девианс", "χ²", "p"],
                    rows: tests + [["Ошибка", String(errorDF), show(line.errorDeviance),
                                    show(errorDF > 0 ? line.errorDeviance / Double(errorDF) : nil), "—", "—"],
                                   ["Всего", String(totalDF), show(line.totalDeviance), "—", "—", "—"]])
            } else {
                Text("Критерии Вальда").font(.headline)
                statisticalTests(result.tests)
            }
        }
    }

    private func statisticalTests(_ tests: [BinaryLogistic.Test]) -> some View {
        AnalysisResultsTable(header: ["Источник", "Степени свободы", "χ²", "p"], rows: tests.map {
            [$0.name, String($0.df), show($0.statistic), reportedPValue($0.p) { show($0) }]
        })
    }

    private var rocChart: some View {
        Chart {
            ForEach(Array(result.roc.enumerated()), id: \.offset) { _, point in
                LineMark(x: .value("Ложноположительные", point.falsePositive), y: .value("Истинноположительные", point.truePositive))
                    .foregroundStyle(accent)
            }
        }
        .chartXScale(domain: 0...1)
        .chartYScale(domain: 0...1)
        .chartXAxisLabel("Доля ложноположительных")
        .chartYAxisLabel("Доля истинноположительных")
        .accessibilityLabel("Кривая ROC, площадь \(show(result.auc))")
        .frame(height: 250)
    }

    private func fittedLine(_ line: BinaryLogistic.FittedLine) -> some View {
        let predictor = result.model.predictors.first?.name ?? "Предиктор"
        let observed = Array(zip(line.predictorValues, result.observations))
        return Chart {
            if line.options.showConfidence {
                ForEach(Array(line.curve.enumerated()), id: \.offset) { _, point in
                    AreaMark(x: .value(predictor, point.x), yStart: .value("Нижняя граница", point.fit.interval.lower),
                             yEnd: .value("Верхняя граница", point.fit.interval.upper))
                        .foregroundStyle(accent.opacity(0.16))
                }
            }
            ForEach(Array(line.curve.enumerated()), id: \.offset) { _, point in
                LineMark(x: .value(predictor, point.x), y: .value("Вероятность события", point.fit.probability))
                    .foregroundStyle(accent)
            }
            if line.options.showData {
                ForEach(observed, id: \.1.row) { value, row in
                    PointMark(x: .value(predictor, value), y: .value("Наблюдаемая доля", row.observed))
                        .foregroundStyle(.primary)
                }
            }
        }
        .chartYScale(domain: 0...1)
        .chartXAxisLabel(predictor)
        .chartYAxisLabel("Вероятность события")
        .accessibilityLabel("Линия бинарной регрессии, \(result.model.link.rawValue)")
        .frame(height: 300)
    }

    private var lineEquation: some View {
        let transform = switch result.model.link {
        case .logit: "p = 1 / (1 + exp(−η))"
        case .normit: "p = Φ(η)"
        case .gompit: "p = 1 − exp(−exp(η))"
        }
        return VStack(alignment: .leading, spacing: 3) {
            Text(transform)
            if result.coefficients.count == 2 {
                let intercept = result.coefficients[0].estimate
                let slope = result.coefficients[1]
                Text("η = \(show(intercept, digits: 7)) \(slope.estimate < 0 ? "−" : "+") \(show(abs(slope.estimate), digits: 7)) × \(slope.term)")
            }
        }
        .font(.callout).monospacedDigit().textSelection(.enabled)
    }

    private var diagnostics: some View {
        let cutoff = min(0.99, 3 * Double(result.coefficients.count) / Double(result.observations.count))
        let unusual = result.observations.filter { abs($0.standardizedResidual ?? 0) > 2 || $0.leverage > cutoff }
        return VStack(alignment: .leading, spacing: 10) {
            if unusual.isEmpty {
                Text("Крупных остатков и наблюдений с высоким рычагом не найдено.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                AnalysisResultsTable(header: ["Строка", "Доля событий", "Оценка", "Остаток", "Станд. остаток", "Рычаг"],
                    rows: unusual.map {
                        [String($0.row), show($0.observed), show($0.probability), show($0.devianceResidual),
                         show($0.standardizedResidual), show($0.leverage)]
                    })
            }
            Button("Сохранить оценки и остатки на лист", action: storeDiagnostics)
        }
    }

    private func storeDiagnostics() {
        let columns: [(String, [Double?])] = [
            ("Исходная строка", result.observations.map { Double($0.row) }),
            ("Доля событий", result.observations.map { $0.observed }),
            ("Вероятность события", result.observations.map { $0.probability }),
            ("Остаток девианса", result.observations.map { $0.devianceResidual }),
            ("Станд. остаток", result.observations.map(\.standardizedResidual)),
            ("Рычаг", result.observations.map { $0.leverage }),
        ]
        addSheet("Логистическая диагностика · \(result.model.response)", columns.enumerated().map { index, column in
            Column(id: "C\(index + 1)", name: column.0, kind: .numeric, values: column.1.map { $0.map(Cell.number) ?? .missing })
        })
    }

    private func show(_ value: Double?, digits: Int = 9) -> String {
        guard let value else { return "—" }
        let format = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...digits))
        return value.formatted(value != 0 && abs(value) < 0.0001 ? format.notation(.scientific) : format)
    }

    private func percent(_ value: Double?) -> String { value?.formatted(.percent.precision(.fractionLength(2))) ?? "—" }

    private func bounds(_ interval: BinaryLogistic.Interval?, digits: Int = 9) -> String {
        interval.map { "[\(show($0.lower, digits: digits)); \(show($0.upper, digits: digits))]" } ?? "—"
    }
}
