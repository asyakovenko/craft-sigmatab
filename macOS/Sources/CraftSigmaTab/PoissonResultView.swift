import Charts
import SigmaCore
import SwiftUI

struct PoissonResultView: View {
    private enum Section: String, CaseIterable {
        case coefficients = "Коэффициенты"
        case fit = "Согласие"
        case diagnostics = "Остатки"
        case prediction = "Прогноз"
    }

    let result: PoissonRegression.Result
    let source: AnalysisRun
    let tint: Color
    let addResult: (AnalysisRun) -> Void
    let addSheet: (String, [Column]) -> Void
    @State private var section = Section.coefficients

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            AnalysisResultsTable(header: ["Девианс R²", "Скорр. R²", "AIC", "AICc", "BIC"], rows: [[
                percent(result.devianceRSquared), percent(result.adjustedDevianceRSquared), show(result.aic), show(result.aicc), show(result.bic)
            ]])
            Picker("Раздел модели Пуассона", selection: $section) {
                ForEach(Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .accessibilityLabel("Раздел модели Пуассона")
            switch section {
            case .coefficients: coefficients
            case .fit:
                if !result.goodnessOfFit.isEmpty {
                    Text("Критерии согласия").font(.headline)
                    tests(result.goodnessOfFit)
                }
                Text("Критерии Вальда").font(.headline)
                tests(result.tests)
            case .diagnostics: diagnostics
            case .prediction: GeneralizedForecastView(fit: .poisson(result.model), source: source, addResult: addResult)
            }
        }
    }

    private var coefficients: some View {
        VStack(alignment: .leading, spacing: 8) {
            AnalysisResultsTable(header: ["Член модели", "Оценка", "SE", "Z", "p"], rows: result.coefficients.map {
                [termLabel($0.term), show($0.estimate, digits: 8), show($0.standardError, digits: 6), show($0.z, digits: 5), reportedPValue($0.p) { show($0, digits: 5) }]
            })
            DisclosureGroup("Доверительные интервалы коэффициентов") {
                AnalysisResultsTable(header: ["Член модели", "Нижняя граница", "Верхняя граница"], rows: result.coefficients.map {
                    [termLabel($0.term), show($0.lower, digits: 7), show($0.upper, digits: 7)]
                })
            }
            ForEach(result.model.predictors.filter(\.isCategorical)) { predictor in
                if let level = predictor.referenceLevel {
                    Text("\(predictor.name) · базовый уровень \(level.text)").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func termLabel(_ term: String) -> String {
        let fields = term.components(separatedBy: " · ")
        guard fields.count == 2, !fields[1].contains(", "), let separator = fields[1].range(of: " = ") else { return term }
        return "\(fields[0]) · \(fields[1][separator.upperBound...])"
    }

    private func tests(_ tests: [RegressionChiSquareTest]) -> some View {
        AnalysisResultsTable(header: ["Источник", "Степени свободы", "χ²", "p"],
                             rows: tests.map { [$0.name, String($0.df), show($0.statistic), reportedPValue($0.p) { show($0) }] })
    }

    private var diagnostics: some View {
        VStack(alignment: .leading, spacing: 10) {
            Chart {
                RuleMark(y: .value("Нулевая линия", 0)).foregroundStyle(.secondary.opacity(0.45))
                ForEach(result.observations) { row in
                    PointMark(x: .value("Оценка числа событий", row.fitted), y: .value("Остаток девианса", row.residual))
                        .foregroundStyle(tint)
                }
            }
            .chartXAxisLabel("Оценка числа событий").chartYAxisLabel("Остаток девианса")
            .frame(height: 250)
            Button("Сохранить оценки и остатки на лист") {
                let columns: [(String, [Double?])] = [
                    ("Исходная строка", result.observations.map { Double($0.row) }),
                    ("Оценка", result.observations.map { $0.fitted }),
                    ("Остаток девианса", result.observations.map { $0.residual }),
                    ("Станд. остаток", result.observations.map(\.standardizedResidual)),
                    ("Рычаг", result.observations.map { $0.leverage }),
                ]
                addSheet("Остатки Пуассона · \(result.model.response)", columns.enumerated().map { index, column in
                    Column(id: "C\(index + 1)", name: column.0, kind: .numeric, values: column.1.map { $0.map(Cell.number) ?? .missing })
                })
            }
        }
    }

    private func show(_ number: Double?, digits: Int = 9) -> String {
        guard let number else { return "—" }
        let format = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...digits))
        return number.formatted(number != 0 && abs(number) < 0.0001 ? format.notation(.scientific) : format)
    }

    private func percent(_ number: Double?) -> String { number?.formatted(.percent.precision(.fractionLength(2))) ?? "—" }
}
