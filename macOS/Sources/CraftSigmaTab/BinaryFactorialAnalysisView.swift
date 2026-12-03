import AppKit
import SigmaCore
import SwiftUI

struct BinaryFactorialAnalysisView: View {
    let result: BinaryFactorialAnalysis.Result
    let tint: Color
    let store: (([Column]) -> Void)?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Button("Сохранить PNG", action: save)
                if let store {
                    Menu("Записать на лист") {
                        ForEach(BinaryFactorialAnalysis.Output.allCases.filter {
                            (result.generalFactors == nil || $0 != .effects) && (result.means != nil || $0 != .means)
                        }, id: \.self) { output in
                            Button(output.title) {
                                store([Column(id: output.rawValue, name: output.title, kind: .numeric,
                                              values: result.values(for: output))])
                            }
                        }
                    }
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
            BinaryFactorialReport(result: result, tint: tint)
        }
    }

    @MainActor private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = result.responseSurface == true ? "BRSREG.png"
            : result.screening == true ? "BSCREEN.png" : result.generalFactors == nil ? "BFFACTORIAL.png" : "BGFACTORIAL.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Self.render(result, tint: tint).write(to: url, options: .atomic)
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    @MainActor static func render(_ result: BinaryFactorialAnalysis.Result, tint: Color = .blue) throws -> Data {
        let page = VStack(alignment: .leading, spacing: 18) {
            Text(result.title).font(.title.bold())
            BinaryFactorialReport(result: result, tint: tint, export: true)
        }
        .padding(22).frame(width: 1100, alignment: .leading)
        .background(.white).environment(\.colorScheme, .light)
        guard let data = SessionGraphFile.raster(page, format: .png, dpi: 144) else {
            throw SigmaError.invalid("Не удалось сформировать отчёт двоичного факторного анализа.")
        }
        return data
    }
}

private struct BinaryFactorialReport: View {
    let result: BinaryFactorialAnalysis.Result
    let tint: Color
    var export = false

    var body: some View {
        if let statistics = result.fit.factorial {
            VStack(alignment: .leading, spacing: 17) {
                summary
                if let factors = result.generalFactors {
                    FactorialReportTable(headers: ["Фактор", "Уровни в порядке кодирования"],
                                         rows: factors.map { [$0.name, $0.levels.map(\.text).joined(separator: " · ")] }, export: export)
                }
                if !result.excludedTerms.isEmpty {
                    Label("Исключены линейно зависимые члены · " + result.excludedTerms.joined(separator: ", "),
                          systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
                }
                Text("Кодированные коэффициенты").font(.headline)
                coefficientTable(statistics)
                if !result.odds.isEmpty {
                    Text("Отношения шансов").font(.headline)
                    FactorialReportTable(headers: ["Предиктор", "Изменение", "Отношение шансов", "Нижняя ДГ", "Верхняя ДГ"],
                                         rows: result.odds.map { [$0.name, $0.unit, show($0.ratio), show($0.lower), show($0.upper)] },
                                         export: export)
                    if result.generalFactors == nil, result.odds.contains(where: { $0.ratio == nil }) {
                        Text("Для факторов во взаимодействиях отношение шансов зависит от уровней других факторов.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text("Критерии согласия").font(.headline)
                FactorialReportTable(headers: ["Критерий", "DF", "χ²", "p"], rows: result.fit.goodnessOfFit.map {
                    [$0.name, String($0.df), show($0.statistic), show($0.p)]
                }, export: export)
                Text("Анализ девианса").font(.headline)
                devianceTable(statistics)
                equation
                if let means = result.means {
                    FactorialMeansTable(title: BinaryFactorialAnalysis.Output.means.title, means: means, export: export)
                }
                if !statistics.hosmerTable.isEmpty {
                    Text("Группы Хосмера — Лемешоу").font(.headline)
                    groupTable(statistics)
                }
                if let effects = result.screeningEffects {
                    ScreeningEffectsView(result: effects, tint: tint)
                }
                let effectOnly = result.screeningEffects != nil
                    || (result.screening == true && result.fit.observations.count <= result.fit.coefficients.count)
                FactorialPlots(graphs: effectOnly ? result.graphs.subtracting(FactorialAnalysis.Graph.effects) : result.graphs,
                               effects: result.effects, margin: result.margin, pseudoSE: nil,
                               standardized: true, residualPoints: residualPoints,
                               residualTitle: result.residual.title + (result.pearson ? " Пирсона" : " девианса"),
                               runOrder: result.order,
                               fittedLabel: result.generalFactors == nil ? "Вероятность события" : "Логит вероятности события",
                               tint: tint)
            }
        }
    }

    private var summary: some View {
        let fit = result.fit
        let values = [("Девианс R²", percent(fit.devianceRSquared)), ("Скорр. R²", percent(fit.adjustedDevianceRSquared)),
                      ("AIC", show(fit.aic)), ("AICc", show(fit.aicc)), ("BIC", show(fit.bic))]
        return VStack(alignment: .leading, spacing: 8) {
            Text("\(result.eventName) · \(fit.events.formatted()) из \(fit.trials.formatted()) · \(fit.model.link.rawValue)")
                .foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 20) {
                ForEach(values, id: \.0) { name, number in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(name).font(.caption).foregroundStyle(.secondary)
                        Text(number).font(.headline).monospacedDigit()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }

    private func coefficientTable(_ statistics: BinaryLogistic.FactorialStatistics) -> some View {
        let general = result.generalFactors != nil
        let effects = Dictionary(result.effects.map { ($0.term, $0.value) }, uniquingKeysWith: { first, _ in first })
        let interval = result.fit.model.intervalKind
        let rows = result.fit.coefficients.enumerated().map { i, row in
            [row.term] + (general ? [] : [show(effects[row.term])]) + [show(row.estimate), show(row.standardError)]
                + (general ? [show(row.z), show(row.p)] : [])
                + [show(interval.includesLower ? row.interval.lower : nil), show(interval.includesUpper ? row.interval.upper : nil),
                   show(statistics.vif[i])]
        }
        let headers = ["Член модели"] + (general ? [] : ["Эффект"]) + ["Оценка", "SE"]
            + (general ? ["Z", "p"] : []) + ["Нижняя ДГ", "Верхняя ДГ", "VIF"]
        return FactorialReportTable(headers: headers, rows: rows, export: export)
    }

    private func devianceTable(_ statistics: BinaryLogistic.FactorialStatistics) -> some View {
        let kind = result.sequential ? "Посл. девианс" : "Скорр. девианс"
        return FactorialReportTable(headers: ["Источник", "DF", kind, "Средний девианс", "χ²", "p"], rows: statistics.deviance.map {
            [$0.name, String($0.df), show($0.deviance), show($0.mean), show($0.p == nil ? nil : $0.deviance), show($0.p)]
        }, export: export)
    }

    private func groupTable(_ statistics: BinaryLogistic.FactorialStatistics) -> some View {
        FactorialReportTable(headers: ["Группа", "Комбинации", "Испытания", "События", "Ожидаемые события"],
                             rows: statistics.hosmerTable.enumerated().map { i, group in
            [String(i + 1), String(group.count), show(group.trials), show(group.observed), show(group.expected)]
        }, export: export)
    }

    private var equation: some View {
        let terms: [(String, Double)] = result.uncodedEquation?.map { ($0.name, $0.estimate) }
            ?? result.fit.coefficients.enumerated().map { ($0 == 0 ? "" : $1.term, $1.estimate) }
        let parts = terms.enumerated().map { i, term in
            i == 0 ? show(term.1) : (term.1 < 0 ? " − " : " + ") + show(abs(term.1)) + " · " + term.0
        }
        let rule: String
        switch result.fit.model.link {
        case .logit: rule = "1 / (1 + exp(−η))"
        case .normit: rule = "Φ(η)"
        case .gompit: rule = "1 − exp(−exp(η))"
        }
        return VStack(alignment: .leading, spacing: 5) {
            Text(result.uncodedEquation == nil ? "Уравнение в кодах факторов" : "Уравнение в исходной шкале").font(.headline)
            Text("P(\(result.eventName)) = " + rule)
            Text("η = " + parts.joined()).font(.callout.monospaced()).textSelection(.enabled)
            ForEach(Array(result.factors.enumerated()), id: \.offset) { _, factor in
                if case .text = factor.low {
                    Text("\(factor.name) · −1 = \(factor.low.text), +1 = \(factor.high.text)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var residualPoints: [FactorialPlots.Point] {
        result.fit.observations.enumerated().compactMap { i, row in
            let probability = row.probability
            let x = result.generalFactors == nil ? probability : log(probability) - log1p(-probability)
            return result.residual(at: i, as: result.residual).map { FactorialPlots.Point(id: String(row.row), x: x, y: $0) }
        }
    }

    private func percent(_ value: Double?) -> String {
        value?.formatted(.percent.precision(.fractionLength(2))) ?? "—"
    }

    private func show(_ value: Double?) -> String {
        guard let value else { return "—" }
        let format = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...6))
        return value.formatted(value != 0 && abs(value) < 0.0001 ? format.notation(.scientific) : format)
    }
}
