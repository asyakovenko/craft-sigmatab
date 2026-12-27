import Foundation

public enum FriedmanTest {
    public struct Treatment: Codable, Equatable, Sendable {
        public let name: String
        public let count: Int
        public let median: Double
        public let effect: Double
        public let rankSum: Double
    }

    public struct Result: Codable, Equatable, Sendable {
        public let treatments: [Treatment]
        public let blocks: Int
        public let overallMedian: Double
        public let df: Int
        public let test: RankTests.Test
        public let adjusted: RankTests.Test?
        public let diagnostics: NonparametricFits

        func validate() throws {
            let limit = WorkbookReading.maxCells
            guard treatments.count >= 2, df == treatments.count - 1, blocks >= 2,
                  blocks <= limit / treatments.count, overallMedian.isFinite,
                  test.isValid, adjusted?.isValid ?? true,
                  treatments.allSatisfy({ $0.count == blocks && $0.median.isFinite && $0.effect.isFinite
                      && $0.rankSum >= Double(blocks) && $0.rankSum <= Double(blocks * treatments.count) }),
                  diagnostics.fitted.count == diagnostics.residuals.count, diagnostics.fitted.count <= limit,
                  diagnostics.fitted.lazy.compactMap({ $0 }).count == blocks * treatments.count,
                  zip(diagnostics.fitted, diagnostics.residuals).allSatisfy({ fit, residual in
                      (fit == nil && residual == nil) || (fit?.isFinite == true && residual?.isFinite == true)
                  }) else { throw SigmaError.invalid("Повреждён сохранённый результат критерия Фридмана.") }
        }

        var exportTables: [MinitabProjectTable] {
            var rows = treatments.map { group -> [Cell] in
                [.text(group.name), .number(Double(group.count)), .number(group.median),
                 .number(group.effect), .number(group.rankSum)]
            }
            rows.append([.text("Всего"), .number(Double(blocks) * Double(treatments.count)),
                         .number(overallMedian), .missing, .missing])
            return [
                MinitabProjectTable(section: nil, title: "Воздействия",
                                    headers: ["Воздействие", "N", "Оценка медианы", "Эффект", "Сумма рангов"], rows: rows),
                test.table(statisticLabel: "S (χ²)", df: df, adjusted: adjusted)
            ]
        }
    }

    private struct Observation {
        let row: Int
        let value: Double
    }

    public static func fit(response: Column, treatment: Column, block: Column,
                           cancellation: () throws -> Void = {}) throws -> Result {
        guard response.kind == .numeric, treatment.kind != .dateSerial, block.kind != .dateSerial,
              Set([response.id, treatment.id, block.id]).count == 3,
              response.values.count == treatment.values.count, response.values.count == block.values.count else {
            throw SigmaError.invalid("Выберите числовой отклик и отдельные столбцы воздействий и блоков.")
        }

        var blocks: [Cell: [Cell: Observation]] = [:]
        var blockOrder: [Cell] = []
        var levels = Set<Cell>()
        var minimum = Double.infinity, maximum = -Double.infinity
        for row in response.values.indices {
            if row.isMultiple(of: 256) { try cancellation() }
            let cell = response.values[row], level = treatment.values[row], key = block.values[row]
            if cell == .missing && level == .missing && key == .missing { continue }
            guard let number = cell.number, level != .missing, key != .missing else {
                throw SigmaError.invalid("Заполните отклик, воздействие и блок в строке \(row + 1).")
            }
            guard number.isFinite, level.number?.isFinite ?? true, key.number?.isFinite ?? true else {
                throw Statistics.rangeError
            }
            minimum = min(minimum, number)
            maximum = max(maximum, number)
            if blocks[key] == nil { blockOrder.append(key) }
            guard blocks[key]?[level] == nil else {
                throw SigmaError.invalid("Воздействие «\(level.text)» повторяется в блоке «\(key.text)».")
            }
            blocks[key, default: [:]][level] = Observation(row: row, value: number)
            levels.insert(level)
        }
        guard levels.count >= 2, blockOrder.count >= 2 else {
            throw SigmaError.invalid("Нужны хотя бы два воздействия и два блока.")
        }
        let treatments = levels.sorted(by: Cell.levelPrecedes)
        let n = Double(blockOrder.count), k = Double(treatments.count)
        var sums = Array(repeating: 0.0, count: treatments.count)
        var tieFactor = 0.0
        var observations: [[Observation]] = []
        for key in blockOrder {
            try cancellation()
            let entries = treatments.compactMap { blocks[key]?[$0] }
            guard entries.count == treatments.count else {
                throw SigmaError.invalid("В блоке «\(key.text)» должно быть по одному наблюдению для каждого воздействия.")
            }
            let ranks = try RankTests.rank(entries.enumerated().map { ($1.value, $0) },
                                           groupCount: treatments.count, cancellation: cancellation)
            for index in treatments.indices { sums[index] += ranks.sums[index] }
            tieFactor += ranks.tieFactor
            observations.append(entries)
        }
        guard tieFactor > 0 else { throw SigmaError.invalid("Хотя бы в одном блоке отклики должны различаться.") }
        let center = n * (k + 1) / 2
        let squares = sums.reduce(0) { $0 + ($1 - center) * ($1 - center) }
        let statistic = 12 * squares / (n * k * (k + 1))
        let df = treatments.count - 1
        let test = RankTests.Test(statistic: statistic, p: try ChiSquare.survival(statistic, df: df))
        let corrected = statistic / (tieFactor / n)
        let adjusted = tieFactor < n ? RankTests.Test(statistic: corrected, p: try ChiSquare.survival(corrected, df: df)) : nil

        // Doksum effects use paired differences within each block.
        var effects = Array(repeating: 0.0, count: treatments.count)
        for first in treatments.indices.dropLast() {
            for second in (first + 1)..<treatments.count {
                try cancellation()
                let differences = observations.map { $0[first].value - $0[second].value }
                guard differences.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
                let contribution = RankTests.median(differences.sorted()) / k
                effects[first] += contribution
                effects[second] -= contribution
            }
        }
        let origin = Statistics.origin(minimum: minimum, maximum: maximum)
        var blockMedians: [Double] = []
        var fitted = Array<Double?>(repeating: nil, count: response.values.count)
        for entries in observations {
            try cancellation()
            let adjustedValues = zip(entries, effects).map { ($0.value - origin) - $1 }
            guard adjustedValues.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
            let median = RankTests.median(adjustedValues.sorted())
            blockMedians.append(median)
            for (index, entry) in entries.enumerated() { fitted[entry.row] = median + effects[index] }
        }
        let overall = RankTests.median(blockMedians.sorted())
        let summaries = try treatments.indices.map { index in
            let estimate = origin + (overall + effects[index])
            guard estimate.isFinite else { throw Statistics.rangeError }
            return Treatment(name: treatments[index].text, count: blockOrder.count, median: estimate,
                             effect: effects[index], rankSum: sums[index])
        }
        guard (origin + overall).isFinite else { throw Statistics.rangeError }
        return Result(treatments: summaries, blocks: blockOrder.count, overallMedian: origin + overall,
                      df: df, test: test, adjusted: adjusted,
                      diagnostics: try NonparametricFits(response: response.numbers, fitted: fitted, origin: origin))
    }
}
