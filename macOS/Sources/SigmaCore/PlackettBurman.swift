import Foundation

public enum PlackettBurman {
    public static let title = "План Плакетта — Бермана"

    public static func runChoices(factors: Int) -> [Int] {
        guard (2...47).contains(factors) else { return [] }
        return stride(from: 8, through: 48, by: 4).filter { $0 > factors }
    }

    static func make(_ options: TwoLevelFactorial.Options, cancellation: () throws -> Void) throws -> TwoLevelFactorial.Plan {
        let factors = options.factors
        let choices = runChoices(factors: factors.count)
        guard let runs = options.runs ?? choices.first, choices.contains(runs),
              (1...50).contains(options.replicates), (0...(50 * options.replicates)).contains(options.centerPoints),
              options.blockCount == 1 || options.blockCount == options.replicates,
              options.extraGenerators.isEmpty, options.blockGenerators.isEmpty, options.fraction == nil,
              options.fold == nil, options.aliasOrder == nil else {
            throw SigmaError.invalid("Выберите план Плакетта — Бермана на 8–48 опытов с 2–47 факторами, 1–50 повторами и допустимым числом центральных точек.")
        }
        try TwoLevelFactorial.validate(factors)
        let textFactors = factors.indices.filter { factors[$0].isText }
        let numericFactors = textFactors.count < factors.count
        let centerCount = numericFactors ? options.centerPoints : 0
        let combinations = 1 << textFactors.count
        let corners = runs * options.replicates
        let maximumRows = WorkbookReading.maxCells / (factors.count + 4)
        guard corners <= maximumRows, centerCount <= (maximumRows - corners) / combinations else {
            throw Statistics.rangeError
        }
        let total = corners + centerCount * combinations
        let design = matrix(runs).map { row in
            zip(row, factors).map { $0 == "+" ? $1.high : $1.low }
        }
        var centers: [[Cell]] = []
        if centerCount > 0 {
            for combination in 0..<combinations {
                if combination.isMultiple(of: 512) { try cancellation() }
                var row = factors.map(\.middle)
                for (bit, index) in textFactors.enumerated() {
                    row[index] = combination & (1 << bit) == 0 ? factors[index].low : factors[index].high
                }
                centers.append(row)
            }
        }

        let names = ["StdOrder", "RunOrder", "CenterPt", "Blocks"] + factors.map(\.name)
        var values = Array(repeating: [Cell](), count: names.count)
        for index in values.indices { values[index].reserveCapacity(total) }
        let blocks = options.blockCount
        let blockCorners = corners / blocks
        var worksheetOrder = 0
        var standardStart = 0
        var random = GageWorksheet.RandomKeys(base: Double(options.seed ?? UInt64.random(in: 1...1_000_000_000)))
        let blockRuns = try (0..<blocks).map { block -> (start: Int, order: [Int]) in
            let blockCenters = (centerCount / blocks + (block < centerCount % blocks ? 1 : 0)) * centers.count
            let count = blockCorners + blockCenters
            var order = Array(0..<count)
            if options.randomize {
                let ranks = try random.permutation(count, cancellation: cancellation)
                for (index, rank) in ranks.enumerated() { order[rank] = index }
            }
            let start = standardStart
            standardStart += count
            return (start, order)
        }
        let blockOrder = options.randomize && blocks > 1
            ? try random.permutation(blocks, cancellation: cancellation) : Array(blockRuns.indices)
        for block in blockOrder {
            let (start, order) = blockRuns[block]
            for index in order {
                if worksheetOrder.isMultiple(of: 512) { try cancellation() }
                worksheetOrder += 1
                let isCenter = index >= blockCorners
                values[0].append(.number(Double(start + index + 1)))
                values[1].append(.number(Double(worksheetOrder)))
                values[2].append(.number(isCenter ? 0 : 1))
                values[3].append(.number(Double(block + 1)))
                let row = isCenter ? centers[(index - blockCorners) % centers.count] : design[index % runs]
                for factor in row.indices { values[factor + 4].append(row[factor]) }
            }
        }
        let columns = names.enumerated().map { index, name in
            let factor = index >= 4 ? factors[index - 4] : nil
            var column = Column(id: "C\(index + 1)", name: name, kind: factor?.isText == true ? .text : .numeric,
                                values: values[index])
            if let factor, factor.isText { column.levelOrder = [factor.low, factor.high] }
            return column
        }
        let levels = Dictionary(uniqueKeysWithValues: zip(columns.dropFirst(4), factors).map {
            ($0.id, [$1.low, $1.high])
        })
        return .init(columns: columns, generators: [], blockGenerators: [], blockCount: blocks,
                     baseRuns: runs, replicates: options.replicates, centerPoints: centers.count * centerCount,
                     resolution: nil, relation: [], aliases: [], factorLevels: levels, plackettBurmanRuns: runs)
    }

    private static func matrix(_ runs: Int) -> [[Character]] {
        if runs == 28 {
            // The 28-run plan uses three cyclic 9-column blocks.
            return (0..<3).flatMap { block in
                seed28.map { line in
                    let row = Array(line), shift = 9 * block
                    return Array(row.suffix(shift)) + Array(row.dropLast(shift))
                }
            } + [Array(repeating: "-", count: 27)]
        }
        if runs == 40 {
            let base = matrix(20)
            return base.map { $0 + ["+"] + $0 } + base.map { row in
                row + ["-"] + row.map { $0 == "+" ? "-" : "+" }
            }
        }
        // The first factor's column rotates downward once per subsequent factor.
        let seed = Array(seeds[runs]!)
        return seed.indices.map { row in
            seed.indices.map { column in seed[(row + seed.count - column) % seed.count] }
        } + [Array(repeating: "-", count: runs - 1)]
    }

    private static let seeds: [Int: String] = [
        8: "+++-+--",
        12: "++-+++---+-",
        16: "++++-+-++--+---",
        20: "++--++++-+-+----++-",
        24: "+++++-+-++--++--+-+----",
        32: "----+-+-+++-++---+++++--++-+--+",
        36: "-+-+++---+++++-+++--+----+-+-++--+-",
        44: "++--+-+--+++-+++++---+-+++-----+---++-+-++-",
        48: "+++++-++++--+-+-+++--+--++-++---+-+-++----+----"
    ]

    private static let seed28 = [
        "+-++++----+---+--+++-+-++-+",
        "++-+++-----++--+---++++-++-",
        "-+++++---+---+--+-+-+-++-++",
        "---+-++++--+-+---++-+++-+-+",
        "---++-++++----++--++--++++-",
        "----+++++-+-+---+--+++-+-++",
        "+++---+-+--+--+-+-+-++-+++-",
        "+++---++-+--+----+++-++--++",
        "+++----++-+--+-+---++-+++-+"
    ]
}
