import Foundation

public enum AssistantMSA {
    public static let title = "Анализ измерительных систем (MSA)"
    public static let crossedTitle = "Помощник · Перекрёстное исследование Gage R&R"
    public static let attributeTitle = "Помощник · Анализ атрибутивных оценок"

    public static func crossed(parts: Column, operators: Column, measurements: Column, tolerance: Double? = nil,
                               lowerSpec: Double? = nil, upperSpec: Double? = nil,
                               historicalSigma: Double? = nil, in sheet: Worksheet,
                               cancellation: () throws -> Void = {}) throws -> AnalysisRun {
        var options = GageRR.Options()
        options.design = .crossed
        options.tolerance = tolerance
        options.lowerSpec = lowerSpec
        options.upperSpec = upperSpec
        options.historicalSigma = historicalSigma
        options.useStudyVariation = true
        let gage = try GageRR.fit(parts: parts, operators: operators, measurements: measurements,
                                 options: options, cancellation: cancellation)
        let operators = gage.operatorCount ?? 0
        let parts = gage.partCount
        let process: String
        switch parts {
        case ..<10: process = "Меньше 10 деталей. Оценка вариации по деталям может быть неточной."
        case 10...15: process = "Типовой объём исследования. Оценка по деталям имеет заметную неопределённость."
        case 16..<35: process = "Объём превышает типовой. Представительность деталей влияет на точность оценки."
        default: process = "Объём достаточен для более точной оценки при представительной выборке деталей."
        }
        let measurement: String
        if operators < 3 || parts < 10 {
            measurement = "Меньше 3 операторов или 10 деталей. Оценки вариации измерений могут быть неточными."
        } else if operators <= 5 {
            measurement = "Объём типовой. Оценка воспроизводимости менее точна, чем оценка повторяемости."
        } else {
            measurement = "Дополнительные операторы повышают точность оценки воспроизводимости."
        }
        let repeatabilityDF = parts * operators * (gage.repetitions - 1)
        var rows: [[Cell]] = [
            [.text("Вариация процесса"), .text("\(parts) деталей"), .text(process)],
            [.text("Вариация измерений"), .text("\(operators) операторов"), .text(measurement)],
            [.text("Повторяемость"), .number(Double(repeatabilityDF)), .text("Степени свободы для оценки повторяемости")]
        ]
        if let historicalSigma {
            rows.append([.text("Историческая оценка σ"), .number(historicalSigma),
                         .text("Используется как база для доли вариации процесса.")])
        }
        var metrics = [AnalysisMetric("Измерения", Double(gage.count))]
        if let total = gage.components.first(where: { $0.source == .gage }) {
            if let percent = total.processPercent ?? total.studyPercent {
                metrics.append(.init("Gage R&R, % вариации \(historicalSigma == nil ? "исследования" : "процесса")", percent))
            }
            if let percent = total.tolerancePercent { metrics.append(.init("Gage R&R, % допуска", percent)) }
        }
        var run = AnalysisRun(title: crossedTitle, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: gage.inputs, metrics: metrics, gageRR: gage)
        run.minitabTables = [.init(section: nil, title: "Карта проверки", headers: ["Показатель", "Объём", "Оценка"], rows: rows)]
        return run
    }

    private struct ItemExpert: Hashable {
        let item: Cell
        let expert: Cell
    }

    private struct AssessmentKey: Hashable {
        let pair: ItemExpert
        let trial: Cell
    }

    private struct Assessment {
        let key: AssessmentKey
        let rating: Cell
        let standard: Cell
        var correct: Bool { rating == standard }
    }

    public static func attribute(samples: Column, appraisers: Column, trials: Column, ratings: Column,
                                 standard: Column, good: Cell, in sheet: Worksheet,
                                 cancellation: () throws -> Void = {}) throws -> AnalysisRun {
        let columns = [samples, appraisers, trials, ratings, standard]
        let ids = columns.map(\.id)
        guard Set(ids).count == columns.count, ratings.kind == standard.kind,
              columns.allSatisfy({ $0.kind != .dateSerial }) else {
            throw SigmaError.invalid("Выберите пять разных столбцов. Оценки и эталон должны иметь один тип.")
        }
        let length = columns.map(\.dataRowCount).max() ?? 0
        var keys = Set<AssessmentKey>()
        var references: [Cell: Cell] = [:]
        var rows: [Assessment] = []
        for i in 0..<length {
            if i.isMultiple(of: 8192) { try cancellation() }
            guard columns.allSatisfy({ i < $0.values.count && $0.values[i] != .missing }) else { continue }
            let item = samples.values[i], expert = appraisers.values[i], trial = trials.values[i]
            let rating = ratings.values[i], expected = standard.values[i]
            guard columns.allSatisfy({ column in
                let cell = column.values[i]
                return cell.number?.isFinite ?? !cell.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }) else { throw SigmaError.invalid("Проверьте значения в строке \(i + 1).") }
            guard references[item].map({ $0 == expected }) ?? true else {
                throw SigmaError.invalid("У образца «\(item.text)» разные эталоны.")
            }
            references[item] = expected
            let key = AssessmentKey(pair: .init(item: item, expert: expert), trial: trial)
            guard keys.insert(key).inserted else {
                throw SigmaError.invalid("Повторяется сочетание образца, эксперта и испытания в строке \(i + 1).")
            }
            rows.append(.init(key: key, rating: rating, standard: expected))
        }

        let levels = Set(references.values)
        guard levels.count == 2, levels.contains(good), rows.allSatisfy({ levels.contains($0.rating) }) else {
            throw SigmaError.invalid("Нужны ровно две категории эталона. Оценки должны принадлежать этим категориям.")
        }
        let experts = Dictionary(grouping: rows) { $0.key.pair.expert }
        let groups = Dictionary(grouping: rows) { $0.key.pair.item }
        let correct = rows.count(where: \.correct)
        let overall = percentage(correct, rows.count)
        let goodRows = rows.filter { $0.standard == good }
        let badRows = rows.filter { $0.standard != good }
        let mixed = inconsistent(rows)
        let errorRows = [
            errorRow("Все ошибки", rows.count - correct, rows.count),
            errorRow("Годный оценён как негодный", goodRows.count(where: { !$0.correct }), goodRows.count),
            errorRow("Негодный оценён как годный", badRows.count(where: { !$0.correct }), badRows.count),
            errorRow("Разные оценки одного образца у одного эксперта", mixed, references.count * experts.count)
        ]
        var tables: [MinitabProjectTable] = [
            .init(section: nil, title: "Ошибки классификации", headers: ["Показатель", "Число", "Всего", "%"], rows: errorRows)
        ]
        var graphs: [MinitabProjectGraph] = []
        let expertKeys = experts.keys.sorted(by: Cell.levelPrecedes)
        for (title, axis, key) in [
            ("Точность по испытаниям", "Испытание", { (row: Assessment) in row.key.trial }),
            ("Точность по экспертам", "Эксперт", { (row: Assessment) in row.key.pair.expert }),
            ("Точность по эталонам", "Эталон", { (row: Assessment) in row.standard })
        ] {
            let grouped = Dictionary(grouping: rows, by: key)
            let groups = grouped.sorted { Cell.levelPrecedes($0.key, $1.key) }
            let result = try accuracy(title, axis: axis, groups: groups, cancellation: cancellation)
            tables.append(result.table)
            if let graph = result.graph { graphs.append(graph) }
        }
        let byExpertAndStandard = expertKeys.flatMap { expert in
            Dictionary(grouping: experts[expert, default: []], by: \.standard)
                .sorted { Cell.levelPrecedes($0.key, $1.key) }
                .map { (key: Cell.text("\(expert.text) / \($0.key.text)"), value: $0.value) }
        }
        let combined = try accuracy("Точность по экспертам и эталонам", axis: "Эксперт / эталон",
                                    groups: byExpertAndStandard, cancellation: cancellation)
        tables.append(combined.table)
        if let graph = combined.graph { graphs.append(graph) }
        let errorsByExpert = expertKeys.flatMap { expert -> [[Cell]] in
            let observations = experts[expert, default: []]
            let passed = observations.filter { $0.standard == good }
            let failed = observations.filter { $0.standard != good }
            return [
                errorRow("Годный оценён как негодный", passed.count(where: { !$0.correct }), passed.count),
                errorRow("Негодный оценён как годный", failed.count(where: { !$0.correct }), failed.count),
                errorRow("Разные оценки", inconsistent(observations), Set(observations.map(\.key.pair.item)).count)
            ].map { [expert] + $0 }
        }
        tables.append(.init(section: nil, title: "Ошибки по экспертам",
                            headers: ["Эксперт", "Показатель", "Число", "Всего", "%"], rows: errorsByExpert))
        var itemErrors: [(item: Cell, errors: Int, count: Int)] = []
        for (item, observations) in groups {
            try cancellation()
            let errors = observations.count(where: { !$0.correct })
            if errors > 0 { itemErrors.append((item, errors, observations.count)) }
        }
        itemErrors.sort {
            let first = percentage($0.errors, $0.count), second = percentage($1.errors, $1.count)
            return first == second ? Cell.levelPrecedes($0.item, $1.item) : first > second
        }
        let errorsByItem: [[Cell]] = itemErrors.map { record in
            [record.item, references[record.item] ?? .missing, .number(Double(record.errors)),
             .number(Double(record.count)), .number(percentage(record.errors, record.count))]
        }
        if !errorsByItem.isEmpty {
            tables.append(.init(section: nil, title: "Образцы с ошибками классификации",
                                headers: ["Образец", "Эталон", "Ошибки", "Оценки", "% ошибок"], rows: errorsByItem))
        }
        let goodItems = references.values.count(where: { $0 == good })
        tables.append(.init(section: nil, title: "Карта проверки", headers: ["Показатель", "Число", "Оценка"],
                            rows: [
                                [.text("Годные образцы"), .number(Double(goodItems)), .missing],
                                [.text("Негодные образцы"), .number(Double(references.count - goodItems)), .missing],
                                [.text("Распределение эталонов"), .missing,
                                 .text(goodItems == references.count - goodItems ? "Категории представлены поровну."
                                       : "Равное число образцов в двух категориях упрощает сравнение точности.")],
                                [.text("Эксперты"), .number(Double(experts.count)), .missing],
                                [.text("Строки с пропусками"), .number(Double(length - rows.count)), .missing]
                            ]))
        var run = AnalysisRun(title: attributeTitle, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: ids, parameters: ["Годный: \(good.text)"],
                              metrics: [.init("Точность, %", overall), .init("Оценки", Double(rows.count))])
        for table in tables { try table.validate() }
        run.minitabTables = tables
        run.minitabGraphs = graphs.isEmpty ? nil : graphs
        return run
    }

    private static func accuracy(_ title: String, axis: String, groups: [(key: Cell, value: [Assessment])],
                                 cancellation: () throws -> Void) throws -> (table: MinitabProjectTable, graph: MinitabProjectGraph?) {
        var rows: [[Cell]] = []
        var plotGroups: [MinitabProjectGraph.IndividualValuePlot.Group] = []
        let options = OneProportion.Options(method: .clopperPearson)
        for (key, observations) in groups {
            let matches = observations.count(where: \.correct)
            let estimate = try OneProportion.estimate(.init(label: key.text, trials: observations.count, events: matches),
                                                      options: options, cancellation: cancellation)
            let percent = percentage(matches, observations.count)
            let lower = estimate.lower.map { $0 * 100 }, upper = estimate.upper.map { $0 * 100 }
            rows.append([key, .number(Double(matches)), .number(Double(observations.count)), .number(percent),
                         lower.map(Cell.number) ?? .missing, upper.map(Cell.number) ?? .missing])
            var interval: MinitabProjectGraph.ConfidenceInterval?
            if let lower, let upper { interval = .init(lower: lower, upper: upper, level: options.confidence) }
            plotGroups.append(.init(label: key.text, values: [percent], mean: percent, confidenceInterval: interval))
        }
        var plot = MinitabProjectGraph.IndividualValuePlot(categoryAxis: axis, valueAxis: "Точность, %",
            panels: [.init(label: "", groups: plotGroups)], showsIndividualSymbols: false)
        plot.valueRange = 0...100
        let table = MinitabProjectTable(section: nil, title: title,
                                       headers: [axis, "Совпали", "Оценки", "%", "Нижняя 95%", "Верхняя 95%"], rows: rows)
        guard plot.isValid else { return (table, nil) }
        var graph = MinitabProjectGraph(title: title)
        graph.individualValuePlots = [plot]
        return (table, graph)
    }

    private static func inconsistent(_ rows: [Assessment]) -> Int {
        Dictionary(grouping: rows, by: \.key.pair).values.count { Set($0.map(\.rating)).count > 1 }
    }

    private static func percentage(_ count: Int, _ total: Int) -> Double {
        100 * Double(count) / Double(total)
    }

    private static func errorRow(_ label: String, _ count: Int, _ total: Int) -> [Cell] {
        [.text(label), .number(Double(count)), .number(Double(total)),
         total == 0 ? .missing : .number(percentage(count, total))]
    }
}
