import Foundation

public enum SplitPlotANOVA {
    public static let title = "Дисперсионный анализ split-plot"
    public static let wholePlotErrorTitle = "Ошибка целых участков"
    public static let subplotErrorTitle = "Ошибка подучастков"

    public struct Result: Codable, Equatable, Sendable {
        /// Rows: hard-to-change factor, whole-plot error, easy-to-change factor,
        /// interaction, subplot error, total.
        public let rows: [RegressionANOVARow]
        public let observations: Int
        public let wholePlots: Int
        public let wholePlotsPerHardLevel: Int
        public let subplotReplicates: Int
        public let wholePlotErrorDF: Int
        public let subplotErrorDF: Int

        public func report(in sheet: Worksheet, response: Column, wholePlots plot: Column,
                           hardFactor: Column, easyFactor: Column) -> AnalysisRun {
            let sources = [response, plot, hardFactor, easyFactor]
            var run = AnalysisRun(title: SplitPlotANOVA.title, worksheet: sheet.name, worksheetID: sheet.id,
                                  worksheetRevision: sheet.dataRevision, inputs: sources.map(\.name),
                                  parameters: [], metrics: [
                                    .init("Наблюдения", Double(observations)),
                                    .init("Целые участки", Double(wholePlots)),
                                    .init("Повторы целых участков на уровень", Double(wholePlotsPerHardLevel)),
                                    .init("Повторы подучастков", Double(subplotReplicates))
                                  ])
            run.minitabSourceColumns = sources.map(\.id)
            let tableRows: [[Cell]] = rows.map { row in
                [.text(row.source), .number(Double(row.df)), .number(row.sumSquares),
                 row.meanSquare.map(Cell.number) ?? .missing, row.f.map(Cell.number) ?? .missing,
                 row.p.map(Cell.number) ?? .missing]
            }
            run.minitabTables = [
                MinitabProjectTable(section: nil, title: "Структура плана",
                                    headers: ["Роль", "Столбец"], rows: [
                                        [.text("Отклик"), .text(response.name)],
                                        [.text("Целые участки"), .text(plot.name)],
                                        [.text("Трудноизменяемый фактор"), .text(hardFactor.name)],
                                        [.text("Легкоизменяемый фактор"), .text(easyFactor.name)]
                                    ]),
                MinitabProjectTable(section: nil, title: "Дисперсионный анализ · " + response.name,
                                    headers: ["Источник", "DF", "Сумма квадратов", "Средний квадрат", "F", "p"],
                                    rows: tableRows)
            ]
            return run
        }
    }

    private struct Observation {
        let value: Double
        let wholePlot: Cell
        let hard: Cell
        let easy: Cell
    }

    private struct WholePlotData {
        let hardLevel: Int
        var values: [[Double]]
    }

    public static func fit(response: Column, wholePlots: Column, hardFactor: Column, easyFactor: Column,
                           cancellation: () throws -> Void = {}) throws -> Result {
        guard response.kind == .numeric else {
            throw SigmaError.invalid("Отклик split-plot ANOVA должен быть числовым.")
        }
        guard wholePlots.kind != .dateSerial, hardFactor.kind != .dateSerial, easyFactor.kind != .dateSerial else {
            throw SigmaError.invalid("Столбцы целых участков и факторов split-plot не могут быть датами.")
        }
        let ids = [response.id, wholePlots.id, hardFactor.id, easyFactor.id]
        guard Set(ids).count == 4 else {
            throw SigmaError.invalid("Укажите разные столбцы отклика, целых участков и факторов.")
        }
        let rowCount = [response, wholePlots, hardFactor, easyFactor].map(\.dataRowCount).max() ?? 0
        guard rowCount > 0 else {
            throw SigmaError.invalid("Нет данных для split-plot ANOVA.")
        }

        var observations: [Observation] = []
        observations.reserveCapacity(rowCount)
        var origin = 0.0
        for row in 0..<rowCount {
            if row.isMultiple(of: 512) { try cancellation() }
            let responseCell = cell(response, row: row)
            if responseCell == .missing { throw missing(response, row: row) }
            guard case .number(let value) = responseCell, value.isFinite else {
                throw SigmaError.invalid("Отклик «\(response.name)» должен быть конечным числом (строка \(row + 1)).")
            }
            let plot = try level(cell(wholePlots, row: row), column: wholePlots, row: row)
            let hard = try level(cell(hardFactor, row: row), column: hardFactor, row: row)
            let easy = try level(cell(easyFactor, row: row), column: easyFactor, row: row)
            // All sums of squares must use the same origin across whole plots.
            if row == 0 { origin = value }
            observations.append(Observation(value: value - origin, wholePlot: plot, hard: hard, easy: easy))
        }

        let hardLevels = Array(Set(observations.map(\.hard))).sorted(by: Cell.levelPrecedes)
        guard hardLevels.count == 2 else {
            throw SigmaError.invalid("Трудноизменяемый фактор «\(hardFactor.name)» должен иметь ровно два уровня, найдено \(hardLevels.count).")
        }
        let easyLevels = Array(Set(observations.map(\.easy))).sorted(by: Cell.levelPrecedes)
        guard easyLevels.count == 2 else {
            throw SigmaError.invalid("Легкоизменяемый фактор «\(easyFactor.name)» должен иметь ровно два уровня, найдено \(easyLevels.count).")
        }
        let hardIndex = Dictionary(uniqueKeysWithValues: hardLevels.enumerated().map { ($0.element, $0.offset) })
        let easyIndex = Dictionary(uniqueKeysWithValues: easyLevels.enumerated().map { ($0.element, $0.offset) })

        var plots: [Cell: WholePlotData] = [:]
        var cellValues = Array(repeating: Array(repeating: [Double](), count: 2), count: 2)
        for (index, observation) in observations.enumerated() {
            if index.isMultiple(of: 512) { try cancellation() }
            let hard = hardIndex[observation.hard]!
            let easy = easyIndex[observation.easy]!
            if let existing = plots[observation.wholePlot]?.hardLevel, existing != hard {
                throw SigmaError.invalid("Целая делянка «\(observation.wholePlot.text)» содержит разные уровни трудноизменяемого фактора «\(hardFactor.name)».")
            }
            plots[observation.wholePlot, default: WholePlotData(hardLevel: hard, values: [[], []])]
                .values[easy].append(observation.value)
            cellValues[hard][easy].append(observation.value)
        }

        let plotIDs = plots.keys.sorted(by: Cell.levelPrecedes)
        var subplotCounts = Set<Int>()
        for id in plotIDs {
            let plot = plots[id]!
            guard !plot.values[0].isEmpty, !plot.values[1].isEmpty else {
                throw SigmaError.invalid("В целой делянке «\(id.text)» отсутствует один из уровней легкоизменяемого фактора «\(easyFactor.name)».")
            }
            subplotCounts.insert(plot.values[0].count)
            subplotCounts.insert(plot.values[1].count)
        }
        guard subplotCounts.count == 1, let subplotReplicates = subplotCounts.first, subplotReplicates > 0 else {
            throw SigmaError.invalid("Несбалансированный split-plot: в целых делянках разное число наблюдений для уровней легкоизменяемого фактора «\(easyFactor.name)».")
        }

        var plotsPerHardLevel = [0, 0]
        for id in plotIDs {
            plotsPerHardLevel[plots[id]!.hardLevel] += 1
        }
        guard plotsPerHardLevel[0] == plotsPerHardLevel[1] else {
            throw SigmaError.invalid("Несбалансированный split-plot: уровни трудноизменяемого фактора «\(hardFactor.name)» представлены разным числом целых делянок.")
        }
        let wholePlotsPerHardLevel = plotsPerHardLevel[0]
        let wholePlotErrorDF = 2 * (wholePlotsPerHardLevel - 1)
        let subplotErrorDF = 2 * (wholePlotsPerHardLevel - 1) + 4 * wholePlotsPerHardLevel * (subplotReplicates - 1)
        guard wholePlotErrorDF > 0, subplotErrorDF > 0 else {
            throw SigmaError.invalid("Недостаточно степеней свободы ошибок split-plot: нужны минимум две целые делянки на уровень трудноизменяемого фактора.")
        }
        guard observations.count == 4 * wholePlotsPerHardLevel * subplotReplicates else {
            throw SigmaError.invalid("Несбалансированный split-plot: структура целых делянок не соответствует полному плану 2×2.")
        }

        let cellMeans = try cellValues.map { row in
            try row.map { try mean($0) }
        }
        let hardMeans = try (0..<2).map { try mean(cellMeans[$0]) }
        let easyMeans = try (0..<2).map { try mean([cellMeans[0][$0], cellMeans[1][$0]]) }
        let grandMean = try mean(hardMeans)
        let orderedPlots: [(hardLevel: Int, values: [[Double]], means: [Double], mean: Double)] = try plotIDs.map { id in
            let plot = plots[id]!
            let means = try plot.values.map { try mean($0) }
            let plotMean = try mean(plot.values.flatMap { $0 })
            return (hardLevel: plot.hardLevel, values: plot.values, means: means, mean: plotMean)
        }

        var totalSS = 0.0
        for observation in observations {
            let deviation = observation.value - grandMean
            totalSS += deviation * deviation
        }
        var hardSS = 0.0
        for level in 0..<2 {
            let deviation = hardMeans[level] - grandMean
            hardSS += Double(2 * wholePlotsPerHardLevel * subplotReplicates) * deviation * deviation
        }
        var wholePlotErrorSS = 0.0
        for plot in orderedPlots {
            let deviation = plot.mean - hardMeans[plot.hardLevel]
            wholePlotErrorSS += Double(2 * subplotReplicates) * deviation * deviation
        }
        var easySS = 0.0
        for level in 0..<2 {
            let deviation = easyMeans[level] - grandMean
            easySS += Double(2 * wholePlotsPerHardLevel * subplotReplicates) * deviation * deviation
        }
        var interactionSS = 0.0
        for hard in 0..<2 {
            for easy in 0..<2 {
                let deviation = cellMeans[hard][easy] - hardMeans[hard] - easyMeans[easy] + grandMean
                interactionSS += Double(wholePlotsPerHardLevel * subplotReplicates) * deviation * deviation
            }
        }
        var subplotErrorSS = 0.0
        for plot in orderedPlots {
            for easy in 0..<2 {
                let interaction = plot.means[easy] - plot.mean - cellMeans[plot.hardLevel][easy] + hardMeans[plot.hardLevel]
                subplotErrorSS += Double(subplotReplicates) * interaction * interaction
                for value in plot.values[easy] {
                    let deviation = value - plot.means[easy]
                    subplotErrorSS += deviation * deviation
                }
            }
        }
        let sums = [totalSS, hardSS, wholePlotErrorSS, easySS, interactionSS, subplotErrorSS]
        guard sums.allSatisfy({ $0.isFinite && $0 >= 0 }) else { throw Statistics.rangeError }

        let wholePlotErrorMS = try meanSquare(wholePlotErrorSS, df: wholePlotErrorDF)
        let subplotErrorMS = try meanSquare(subplotErrorSS, df: subplotErrorDF)
        let rows = [
            try effectRow(hardFactor.name, df: 1, sumSquares: hardSS, errorMS: wholePlotErrorMS, errorDF: wholePlotErrorDF),
            RegressionANOVARow(source: wholePlotErrorTitle, df: wholePlotErrorDF, sumSquares: wholePlotErrorSS,
                               meanSquare: wholePlotErrorMS, f: nil, p: nil),
            try effectRow(easyFactor.name, df: 1, sumSquares: easySS, errorMS: subplotErrorMS, errorDF: subplotErrorDF),
            try effectRow("\(hardFactor.name)*\(easyFactor.name)", df: 1, sumSquares: interactionSS,
                          errorMS: subplotErrorMS, errorDF: subplotErrorDF),
            RegressionANOVARow(source: subplotErrorTitle, df: subplotErrorDF, sumSquares: subplotErrorSS,
                               meanSquare: subplotErrorMS, f: nil, p: nil),
            RegressionANOVARow(source: "Всего", df: observations.count - 1, sumSquares: totalSS,
                               meanSquare: nil, f: nil, p: nil)
        ]
        return Result(rows: rows, observations: observations.count, wholePlots: plots.count,
                      wholePlotsPerHardLevel: wholePlotsPerHardLevel, subplotReplicates: subplotReplicates,
                      wholePlotErrorDF: wholePlotErrorDF, subplotErrorDF: subplotErrorDF)
    }

    private static func cell(_ column: Column, row: Int) -> Cell {
        row < column.values.count ? column.values[row] : .missing
    }

    private static func missing(_ column: Column, row: Int) -> SigmaError {
        SigmaError.invalid("В данных split-plot есть пропуск в столбце «\(column.name)» (строка \(row + 1)); сбалансированный план с пропусками не рассчитывается.")
    }

    private static func level(_ value: Cell, column: Column, row: Int) throws -> Cell {
        if value == .missing { throw missing(column, row: row) }
        switch column.kind {
        case .numeric:
            guard case .number(let number) = value, number.isFinite else {
                throw SigmaError.invalid("Столбец «\(column.name)» должен содержать конечные числа (строка \(row + 1)).")
            }
        case .text:
            guard case .text = value else {
                throw SigmaError.invalid("Столбец «\(column.name)» должен содержать текст (строка \(row + 1)).")
            }
        case .dateSerial:
            throw SigmaError.invalid("Столбцы split-plot не могут быть датами.")
        }
        return value
    }

    private static func mean(_ values: [Double]) throws -> Double {
        guard let first = values.first else {
            throw SigmaError.invalid("Для split-plot ANOVA нужны наблюдения в каждой группе.")
        }
        let count = Double(values.count)
        var sum = 0.0
        for value in values {
            sum += (value - first) / count
            guard sum.isFinite else { throw Statistics.rangeError }
        }
        let average = first + sum
        guard average.isFinite else { throw Statistics.rangeError }
        return average
    }

    private static func meanSquare(_ sumSquares: Double, df: Int) throws -> Double {
        let result = sumSquares / Double(df)
        guard result.isFinite else { throw Statistics.rangeError }
        return result
    }

    private static func effectRow(_ source: String, df: Int, sumSquares: Double, errorMS: Double,
                                  errorDF: Int) throws -> RegressionANOVARow {
        let ms = try meanSquare(sumSquares, df: df)
        guard errorMS.isFinite, errorMS >= 0 else { throw Statistics.rangeError }
        var f: Double?
        var p: Double?
        if errorMS > 0 {
            let statistic = ms / errorMS
            guard statistic.isFinite else { throw Statistics.rangeError }
            let probability = try Statistics.fSurvival(statistic, numeratorDF: Double(df), denominatorDF: Double(errorDF))
            guard probability.isFinite else { throw Statistics.rangeError }
            f = statistic
            p = min(1, max(0, probability))
        }
        return RegressionANOVARow(source: source, df: df, sumSquares: sumSquares, meanSquare: ms, f: f, p: p)
    }
}
