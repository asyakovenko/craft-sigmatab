import Foundation

enum SimplexDesignPlot {
    static let maximumPlotPoints = WorkbookReading.maxCells / 6
    private static let tolerance = MixturePlotRegion.tolerance
    private static let invalid = SigmaError.invalid("Проверьте компоненты, уровни и ограничения диаграммы смеси.")

    struct Options {
        var axes: [String]?
        var special: Int?
        var allTriplets = false
        var panels: Bool?
        var allLevels = false
        var processPlot = false
        var allAmounts = false
        var processIDs: [String]?
        var amountID: String?
        var ignoreAmount = false
        var labelID: String?
        var labelReplicates = false
        var unit: MixtureDesign.Unit = .amount
        var totals: [Double]?
        var lower: [Double]?
        var upper: [Double]?
        var constraints: [MixtureDesign.Constraint]?
        var componentMinima: [Double]?
        var componentHolds: [Double]?
        var componentLevel = -1.0
        var processHolds: [Double]?
        var processLevel = -1.0
        var processMinima: [Double]?
        var processMaxima: [Double]?
        var amount: Double?
        var gridSpacing: Double?
        var title: String?
    }

    private struct Observation {
        let row: Int
        let blend: [Double]
        let amounts: Double
        let process: [Cell]
        let type: Int?
        let label: String?
    }

    static func reports(components: [String], sheet: Worksheet, options: Options, command: String,
                        cancellation: () throws -> Void) throws -> [AnalysisRun] {
        let count = components.count
        guard (3...20).contains(count), Set(components).count == count, (1...maximumPlotPoints).contains(sheet.rowCount),
              options.gridSpacing.map({ $0.isFinite && $0 > 0 && $0 < 1 }) ?? true,
              options.componentMinima.map({ $0.count == count }) ?? true else { throw invalid }
        let columns = Dictionary(uniqueKeysWithValues: sheet.columns.map { ($0.id, $0) })
        let known = sheet.mixturePlan.flatMap { Set($0.components) == Set(components) ? $0 : nil }
        let componentColumns = components.compactMap { columns[$0] }
        let processes = options.processIDs ?? known?.process ?? []
        let processColumns = processes.compactMap { columns[$0] }
        let observedAmount = options.amountID ?? known?.amount
        let amount = options.ignoreAmount ? nil : observedAmount
        let amountColumn = observedAmount.flatMap { columns[$0] }
        let typeColumn = known.flatMap { columns[$0.pointType] }
        let labelColumn = options.labelID.flatMap { columns[$0] }
        let input = components + processes + [observedAmount].compactMap { $0 }
        guard componentColumns.count == count, componentColumns.allSatisfy({ $0.kind == .numeric }),
              processes.count <= 7, processColumns.count == processes.count, Set(input).count == input.count,
              observedAmount == nil || amountColumn?.kind == .numeric,
              options.labelID == nil || labelColumn != nil else { throw invalid }

        if options.processPlot {
            guard processes.count == 3, processColumns.allSatisfy({ $0.kind == .numeric || $0.kind == .text }),
                  Set((componentColumns + processColumns).map(\.dataRowCount)).count == 1 else {
                throw SigmaError.invalid("Для %SIMPROC нужны три двухуровневых фактора той же длины, что и компоненты смеси.")
            }
        }
        let levels = try processColumns.map { column -> [Cell] in
            let unique = Set(column.values.filter { $0 != .missing })
            guard unique.count == 2 else { throw invalid }
            return unique.sorted {
                if let a = $0.number, let b = $1.number { return a < b }
                return $0.text < $1.text
            }
        }
        let amountValues = amountColumn.map { Set($0.values.compactMap(\.number)).sorted() } ?? []
        guard amount == nil || ((2...5).contains(amountValues.count) && amountValues.allSatisfy({ $0.isFinite && $0 > 0 })),
              options.special != 2 || !processes.isEmpty, options.special != 3 || amount != nil else { throw invalid }

        let firstValues = (0..<sheet.rowCount).lazy.map { row in componentColumns.compactMap { $0.values[row].number } }
            .first { $0.count == count } ?? []
        let inferred = firstValues.reduce(0, +)
        let requested = options.totals
        let referenceTotal = requested?.first ?? known?.total.first ?? amountValues.first ?? inferred
        let totals = requested ?? (amount != nil && !amountValues.isEmpty ? amountValues : [referenceTotal])
        guard (1...5).contains(totals.count), Set(totals).count == totals.count,
              totals.allSatisfy({ $0.isFinite && $0 > 0 }), referenceTotal.isFinite, referenceTotal > 0,
              amount != nil || totals.count == 1,
              requested == nil || amount == nil || totals == [1] || Set(totals) == Set(amountValues) else { throw invalid }
        if options.processPlot {
            guard totals.count == 1 else { throw invalid }
            if let upper = options.upper {
                guard upper.allSatisfy({ $0 > 0 }), upper.reduce(0, +) > referenceTotal else { throw invalid }
            }
        }
        let layout = known
        let region = try MixturePlotRegion(components: components, fallbackLower: Array(repeating: 0.0, count: count),
                                           layout: layout, total: referenceTotal, lower: options.lower, upper: options.upper,
                                           constraints: options.constraints, error: invalid)
        let scaleSpan = 1 - region.lower.reduce(0, +)
        let inputUnit = layout?.unit ?? (observedAmount != nil && (requested == [1] || abs(inferred - 1) <= tolerance) ? .proportion : .amount)
        var observations: [Observation] = []
        for row in 0..<sheet.rowCount {
            try cancellation()
            let values = componentColumns.compactMap { $0.values[row].number }
            let process = processColumns.map { $0.values[row] }
            let actual = amountColumn?.values[row].number
            guard values.count == count, !process.contains(.missing), amountColumn == nil || actual != nil else { continue }
            let total = actual ?? referenceTotal
            let sum = values.reduce(0, +)
            let expected = inputUnit == .amount ? total : 1
            guard values.allSatisfy({ $0.isFinite && $0 >= -tolerance }),
                  abs(sum - expected) <= 1e-7 * max(1, expected), sum > 0 else {
                throw SigmaError.invalid("Сумма компонентов в строке \(row + 1) не совпадает с количеством смеси.")
            }
            let blend = inputUnit == .pseudo ? zip(values, region.lower).map { $0 * scaleSpan + $1 } : values.map { $0 / sum }
            let type = typeColumn?.values[row].number.flatMap(Int.init(exactly:))
            let label = labelColumn.flatMap { $0.values[row] == .missing ? nil : $0.values[row].text }
            observations.append(.init(row: row + 1, blend: blend, amounts: total, process: process, type: type, label: label))
        }

        let triplets: [[String]]
        if options.special == 1 {
            let four = options.axes ?? Array(components.prefix(4))
            guard four.count == 4, !options.allTriplets, Set(four).count == 4 else { throw invalid }
            triplets = MixtureGrid.choose(four, count: 3)
        } else if options.allTriplets {
            guard options.axes == nil, count <= 5 else { throw invalid }
            triplets = MixtureGrid.choose(components, count: 3)
        } else {
            triplets = [options.axes ?? Array(components.prefix(3))]
        }
        guard triplets.allSatisfy({ $0.count == 3 && Set($0).count == 3 && $0.allSatisfy(components.contains) }) else { throw invalid }
        let amountPanels: [Double]
        if options.allAmounts || options.special == 3 {
            guard amount != nil, options.amount == nil else { throw invalid }
            amountPanels = amountValues
        } else {
            let held = options.amount ?? (amount == nil ? referenceTotal : amountValues.first ?? referenceTotal)
            guard held.isFinite, held > 0, options.amount == nil || amountValues.contains(held) else { throw invalid }
            amountPanels = [held]
        }
        let processPanels = try settingsForProcesses(levels, options: options)
        guard triplets.count * amountPanels.count * processPanels.count <= 160 else { throw Statistics.rangeError }
        let halfSpaces = region.halfSpaces
        var plots: [MixtureGrid.Plot] = []
        for axes in triplets {
            for total in amountPanels {
                for process in processPanels {
                    try cancellation()
                    let fixed = zip(processColumns, process).map { $0.name + " = " + $1.text }
                        + (amount.flatMap { columns[$0] }.map { [$0.name + " = " + Cell.number(total).text] } ?? [])
                    let rows = observations.filter { row in
                        let equal = zip(row.process, process).allSatisfy { a, b in
                            if let x = a.number, let y = b.number { return abs(x - y) <= tolerance * max(1, abs(y)) }
                            return a == b
                        }
                        return equal && (amount == nil || abs(row.amounts - total) <= tolerance * max(1, total))
                    }
                    plots.append(try make(axes: axes, components: components, columns: columns, rows: rows, options: options,
                                          total: total, region: region, halfSpaces: halfSpaces, captions: fixed))
                }
            }
        }
        let usePanels = options.panels ?? (options.special != nil && !options.allTriplets)
        let groups = usePanels ? [plots] : plots.map { [$0] }
        return try groups.map { group in
            var record = AnalysisRun(title: MixtureGrid.Kind.simplex.title, worksheet: sheet.name, worksheetID: sheet.id,
                                     worksheetRevision: sheet.dataRevision, inputs: componentColumns.map(\.name), metrics: [])
            record.minitabCommandLines = command.components(separatedBy: .newlines)
            record.minitabTables = try group.flatMap { try $0.tables() }
            record.minitabSourceColumns = input + [options.labelID, typeColumn?.id].compactMap { $0 }
            return record
        }
    }

    private static func settingsForProcesses(_ levels: [[Cell]], options: Options) throws -> [[Cell]] {
        let held = options.processHolds ?? Array(repeating: options.processLevel, count: levels.count)
        guard held.count == levels.count, held.allSatisfy({ (-1...1).contains($0) }),
              options.processMinima.map({ $0.count == levels.count }) ?? true,
              options.processMaxima.map({ $0.count == levels.count }) ?? true else { throw invalid }
        let all = options.allLevels || options.special == 2
        var combinations: [[Cell]] = [[]]
        for (index, choices) in levels.enumerated() {
            let minimum = options.processMinima?[index] ?? -Double.infinity
            let maximum = options.processMaxima?[index] ?? Double.infinity
            // Numeric display bounds limit the shown levels without recoding the worksheet.
            guard minimum <= maximum else { throw invalid }
            let selected: [Cell]
            if all { selected = choices }
            else if let low = choices.first?.number, let high = choices.last?.number {
                selected = [.number(low / 2 + high / 2 + held[index] * (high / 2 - low / 2))]
            } else {
                guard abs(held[index]) == 1 else { throw invalid }
                selected = [choices[held[index] < 0 ? 0 : 1]]
            }
            let filtered = selected.filter { $0.number.map { (minimum...maximum).contains($0) } ?? true }
            guard !filtered.isEmpty else { throw invalid }
            combinations = combinations.flatMap { prefix in filtered.map { prefix + [$0] } }
        }
        return combinations
    }

    private static func make(axes: [String], components: [String], columns: [String: Column], rows: [Observation],
                             options: Options, total: Double, region: MixturePlotRegion,
                             halfSpaces: [(coefficients: [Double], upper: Double)], captions: [String]) throws -> MixtureGrid.Plot {
        let moving = axes.compactMap(components.firstIndex)
        let fixed = components.indices.filter { !moving.contains($0) }
        let span = 1 - region.lower.reduce(0, +)
        func actual(_ value: Double, _ index: Int) -> Double {
            switch options.unit {
            case .amount: value / total
            case .proportion: value
            case .pseudo: region.lower[index] + span * value
            }
        }
        func display(_ value: Double, _ index: Int) -> Double {
            switch options.unit {
            case .amount: value * total
            case .proportion: value
            case .pseudo: (value - region.lower[index]) / span
            }
        }
        var blend = zip(region.lower, region.upper).map { $0 + ($1 - $0) * (1 + options.componentLevel) / 2 }
        if let holds = options.componentHolds {
            guard holds.count == fixed.count || holds.count == components.count else { throw invalid }
            for (position, index) in fixed.enumerated() {
                blend[index] = actual(holds[holds.count == components.count ? index : position], index)
            }
        }
        let fixedTotal = fixed.reduce(0.0) { $0 + blend[$1] }
        let corner = moving.map { index in options.componentMinima.map { actual($0[index], index) } ?? region.lower[index] }
        let free = 1 - fixedTotal - corner.reduce(0, +)
        guard (-1...1).contains(options.componentLevel), free.isFinite, free > tolerance,
              corner.allSatisfy({ (0...1).contains($0) }),
              fixed.allSatisfy({ blend[$0] >= region.lower[$0] - tolerance && blend[$0] <= region.upper[$0] + tolerance })
        else { throw invalid }
        func composition(_ point: SIMD2<Double>) -> [Double] {
            var values = blend
            values[moving[0]] = corner[0] + free * point.x
            values[moving[1]] = corner[1] + free * point.y
            values[moving[2]] = corner[2] + free * (1 - point.x - point.y)
            return values
        }
        let minima = zip(corner, moving).map(display)
        let maxima = zip(corner, moving).map { display($0 + free, $1) }
        var boundary = [SIMD2<Double>.zero, SIMD2(1, 0), SIMD2(0, 1)]
        for plane in halfSpaces {
            boundary = MixtureGrid.clip(boundary) { LinearRegression.dot(plane.coefficients, composition($0)) - plane.upper }
        }
        let holds = fixed.map { index in
            (columns[components[index]]?.name ?? components[index]) + " = " + Cell.number(display(blend[index], index)).text
        }
        let settings = MixtureGrid.Settings(kind: .simplex, ternary: true, names: axes.map { columns[$0]?.name ?? $0 },
                                            minima: minima, maxima: maxima, response: "", fixed: holds + captions, levels: [],
                                            gridLines: options.gridSpacing, wireframe: false, pseudo: options.unit == .pseudo,
                                            title: options.title, grid: [])
        let selected: [(Observation, SIMD2<Double>)] = rows.compactMap { row in
            guard fixed.allSatisfy({ abs(row.blend[$0] - blend[$0]) <= tolerance }) else { return nil }
            let shares = zip(moving, corner).map { (row.blend[$0] - $1) / free }
            guard shares.allSatisfy({ $0 >= -tolerance && $0 <= 1 + tolerance }) else { return nil }
            let x = min(1, max(shares[0], 0)), y = min(1 - x, max(shares[1], 0))
            return (row, SIMD2(x, y))
        }
        let grouped = Dictionary(grouping: selected) { item in
            SIMD2(Int((item.1.x / tolerance).rounded()), Int((item.1.y / tolerance).rounded()))
        }
        let points = grouped.values.sorted { $0[0].0.row < $1[0].0.row }.map { group -> MixtureGrid.Point in
            let (first, coordinate) = group[0]
            let inside = halfSpaces.allSatisfy { LinearRegression.dot($0.coefficients, first.blend) <= $0.upper + tolerance }
            let label = options.labelReplicates ? (group.count > 1 ? String(group.count) : nil)
                : group.compactMap { $0.0.label }.joined(separator: ", ")
            let type = group.allSatisfy { $0.0.type == first.type } ? first.type : nil
            let sample = MixtureGrid.DesignPoint(type: type, rows: group.map { $0.0.row }, label: label == "" ? nil : label)
            return MixtureGrid.Point(x: coordinate.x, y: coordinate.y, z: 0, inside: inside, sample: sample)
        }
        return MixtureGrid.Plot(settings: settings, points: points, boundary: boundary)
    }
}
