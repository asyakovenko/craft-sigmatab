import Foundation

extension AttributeAgreement {
    public static let withinChartTitle = "Повторяемость оценок"
    public static let standardChartTitle = "Согласие с эталоном"

    public static func isExportTable(_ table: MinitabProjectTable) -> Bool { table.section == title }

    public static func isExportGraph(_ graph: MinitabProjectGraph) -> Bool {
        (graph.title == withinChartTitle || graph.title == standardChartTitle)
            && graph.individualValuePlots?.first?.showsIndividualSymbols == false
    }
}

extension AttributeAgreement.Result {
    private typealias NamedComparison = (name: String, result: AttributeAgreement.Comparison)

    private func comparisons(_ key: KeyPath<AttributeAgreement.Appraiser, AttributeAgreement.Comparison?>) -> [NamedComparison] {
        appraisers.compactMap { expert in expert[keyPath: key].map { (expert.id.text, $0) } }
    }

    var exportTables: [MinitabProjectTable] {
        guard options.brief > 0 else { return [] }
        let summary: [NamedComparison] = [
            between.map { ("Между экспертами", $0) },
            allAgainstStandard.map { ("Все эксперты и эталон", $0) }
        ].compactMap { $0 }
        let sections = [("Внутри экспертов", comparisons(\.within)),
                        ("Эксперты и эталон", comparisons(\.againstStandard)), ("Сводка", summary)]
        func table(_ title: String, _ headers: [String], _ rows: [[Cell]]) -> MinitabProjectTable {
            .init(section: AttributeAgreement.title, title: title, headers: headers, rows: rows)
        }
        func number(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
        var tables = sections.filter { !$0.1.isEmpty }.map { heading, entries in
            table(heading, ["Сравнение", "Образцы", "Совпало", "% совпадений", "Нижняя граница, %", "Верхняя граница, %"],
                  entries.map { name, comparison in
                      let agreement = comparison.agreement
                      return [.text(name), .number(Double(agreement.inspected)), .number(Double(agreement.matched)),
                              .number(100 * agreement.proportion), .number(100 * agreement.lower), .number(100 * agreement.upper)]
                  })
        }
        if options.disagreement, levels.count == 2 {
            tables.append(table("Расхождения с эталоном",
                ["Эксперт", "\(levels[0].text) вместо \(levels[1].text)", "Образцы · \(levels[1].text)",
                 "\(levels[1].text) вместо \(levels[0].text)", "Образцы · \(levels[0].text)", "Разные оценки"],
                appraisers.compactMap { expert in
                    expert.disagreement.map {
                        [expert.id, .number(Double($0.firstAsSecond)), .number(Double($0.secondStandard)),
                         .number(Double($0.secondAsFirst)), .number(Double($0.firstStandard)), .number(Double($0.mixed))]
                    }
                }))
        }
        if options.brief == 2 {
            for (title, key) in [("Каппа Флейса", \AttributeAgreement.Comparison.fleiss),
                                 ("Каппа Коэна", \AttributeAgreement.Comparison.cohen)] {
                let rows: [[Cell]] = sections.flatMap { section, entries in
                    entries.flatMap { name, comparison in
                        comparison[keyPath: key].map {
                            [.text(section), .text(name), $0.category.map { .text($0.text) } ?? .text("Всего"),
                             number($0.estimate), number($0.standardError), number($0.z), number($0.p)]
                        }
                    }
                }
                if !rows.isEmpty { tables.append(table(title, ["Раздел", "Сравнение", "Категория", "Каппа", "SE", "Z", "p"], rows)) }
            }
            let ranks: [[Cell]] = sections.flatMap { section, entries in
                entries.compactMap { name, comparison in
                    comparison.rank.map {
                        [.text(section), .text(name), .text($0.degreesOfFreedom == nil ? "τ-b" : "W"),
                         .number($0.estimate), .number($0.statistic), number($0.degreesOfFreedom.map(Double.init)),
                         number($0.standardError), .number($0.p)]
                    }
                }
            }
            if !ranks.isEmpty {
                tables.append(table("Коэффициенты Кендалла", ["Раздел", "Сравнение", "Метод", "Оценка", "Статистика", "DF", "SE", "p"], ranks))
            }
        }
        return tables
    }

    var exportPlots: [(String, MinitabProjectGraph.IndividualValuePlot)] {
        let graphs = [(options.withinGraph, AttributeAgreement.withinChartTitle, comparisons(\.within)),
                      (options.standardGraph, AttributeAgreement.standardChartTitle, comparisons(\.againstStandard))]
        return graphs.compactMap { enabled, title, entries in
            guard enabled, !entries.isEmpty else { return nil }
            let groups = entries.map { name, comparison -> MinitabProjectGraph.IndividualValuePlot.Group in
                let value = comparison.agreement
                let percent = 100 * value.proportion
                return .init(label: name, values: [percent], mean: percent,
                             confidenceInterval: .init(lower: 100 * value.lower, upper: 100 * value.upper, level: options.confidence))
            }
            return (title, .init(categoryAxis: "Эксперт", valueAxis: "% совпадений", panels: [.init(label: "", groups: groups)],
                                 showsIndividualSymbols: false, valueRange: 0...100))
        }
    }
}
