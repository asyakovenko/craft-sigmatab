import Foundation

public enum ModifyDesign {
    public static let title = "Изменить план"
    public static let displayTitle = "Отобразить план"

    struct FactorChange {
        var name: String?
        var levels: [Cell]?
    }

    struct SignalChange {
        var include = false
        var ignore = false
        var name: String?
        var levels: [Double] = []
    }

    struct AxialOptions {
        var alpha: Double?
        var center: Int?
        var assistant = false
    }

    struct Options {
        var changes: [String: FactorChange] = [:]
        var coded: Bool?
        var unit: MixtureDesign.Unit?
        var sort: String?
        var excluded: Set<String> = []
        var replicates: Int?
        var randomize = false
        var seed: Int?
        var block: Int?
        var wholePlot: Int?
        var renumber = false
        var signal: SignalChange?
        var fold: Set<String>?
        var axial: AxialOptions?
        var newWorksheet = false
    }

    struct Roles {
        let factors: [String]
        let standard: String?
        let run: String?
        let block: String?
        let wholePlot: String?
        let other: [String]
        var ids: Set<String> {
            Set(factors + other + [standard, run, block, wholePlot].compactMap { $0 })
        }

        init?(_ sheet: Worksheet) {
            if let layout = sheet.mixturePlan {
                factors = layout.components + layout.process
                standard = layout.standardOrder
                run = layout.runOrder
                block = layout.block
                wholePlot = nil
                other = [layout.pointType, layout.amount].compactMap { $0 }
            } else if let layout = sheet.taguchiPlan {
                factors = layout.factors
                standard = nil
                run = nil
                block = nil
                wholePlot = nil
                other = [layout.signal].compactMap { $0 }
            } else if let layout = sheet.responseSurfacePlan?.columns ?? sheet.factorialLayout {
                factors = layout.factors
                standard = layout.standardOrder
                run = layout.runOrder
                block = layout.block
                wholePlot = layout.splitPlot?.wholePlots
                other = [layout.center].compactMap { $0 }
            } else { return nil }
        }
    }

    public static func designColumns(in sheet: Worksheet) -> Set<String> {
        Roles(sheet)?.ids ?? []
    }

    static let invalid = SigmaError.invalid("Выберите столбцы и параметры, допустимые для этого плана.")

    static func apply(_ options: Options, to sheet: Worksheet, cancellation: () throws -> Void) throws -> Worksheet {
        guard let roles = Roles(sheet), let factor = roles.factors.first,
              let count = sheet.columns.first(where: { $0.id == factor })?.dataRowCount,
              count > 0, count <= sheet.rowCount else {
            throw SigmaError.invalid("Для MDESIGN нужен лист с определённым планом эксперимента.")
        }
        let indexed = Dictionary(uniqueKeysWithValues: sheet.columns.enumerated().map { ($1.id, $0) })
        guard roles.ids.allSatisfy({ id in indexed[id].map { sheet.columns[$0].dataRowCount == count } ?? false }),
              Set(options.changes.keys).isSubset(of: Set(roles.factors)),
              options.excluded.isDisjoint(with: roles.ids),
              options.excluded.isEmpty || options.sort != nil,
              options.unit == nil || sheet.mixturePlan != nil,
              !options.randomize || roles.run != nil,
              !options.renumber || roles.run != nil,
              options.replicates == nil || (roles.run != nil && roles.standard != nil && roles.block != nil),
              options.sort.map({ $0 == roles.standard || $0 == roles.run }) ?? true else { throw invalid }
        var draft = sheet
        if options.coded != nil || !options.changes.isEmpty || options.unit != nil {
            try convertLevels(options, sheet: &draft, indices: indexed, count: count, cancellation: cancellation)
        }

        if let signal = options.signal {
            try changeSignal(signal, sheet: &draft, indices: indexed, count: count, cancellation: cancellation)
        }
        if options.fold != nil || options.axial != nil {
            try augment(options, sheet: &draft, indices: indexed, count: count, cancellation: cancellation)
        }
        if let copies = options.replicates {
            guard let start = roles.standard.flatMap({ indexed[$0] }),
                  let run = roles.run.flatMap({ indexed[$0] }),
                  let block = roles.block.flatMap({ indexed[$0] }) else { throw invalid }
            var numbered = [start, run, block]
            if let plot = roles.wholePlot.flatMap({ indexed[$0] }) { numbered.append(plot) }
            try replicate(&draft, design: roles.ids, numbered: numbered, count: count, copies: copies,
                          cancellation: cancellation)
        }
        if options.randomize, let run = roles.run.flatMap({ indexed[$0] }) {
            try randomize(options, roles: roles, indices: indexed, sheet: &draft,
                          run: run, count: count, cancellation: cancellation)
        }
        if options.renumber, let run = roles.run.flatMap({ indexed[$0] }) {
            draft.columns[run].values.replaceSubrange(0..<count, with: (1...count).map { .number(Double($0)) })
        }
        if let sort = options.sort.flatMap({ indexed[$0] }) {
            let parameters = draft.mixturePlan?.parameterColumns?.ids ?? []
            try reorder(&draft, by: sort, count: count, excluded: options.excluded.union(parameters),
                        cancellation: cancellation)
        }
        if draft != sheet { draft.dataRevision = UUID() }
        return draft
    }

    private static func convertLevels(_ options: Options, sheet: inout Worksheet, indices: [String: Int], count: Int,
                                      cancellation: () throws -> Void) throws {
        for (id, change) in options.changes {
            if let name = change.name { try sheet.renameColumn(id: id, name: name) }
        }
        if var layout = sheet.responseSurfacePlan?.columns ?? sheet.factorialLayout {
            let coded = options.coded ?? layout.coded
            for id in layout.factors {
                let index = indices[id]!
                if !layout.coded, !coded, options.changes[id]?.levels == nil { continue }
                let column = sheet.columns[index]
                let existing = layout.levels[id] ?? ExistingFactorialDesign.suggestedLevels(for: column, kind: layout.isGeneralFull == true ? .generalFull : .twoLevel, coded: layout.coded)
                let replacement = options.changes[id]?.levels ?? existing
                guard coded != layout.coded || existing != replacement else { continue }
                let sequential = layout.isGeneralFull == true || (sheet.responseSurfacePlan?.kind != nil && sheet.responseSurfacePlan?.kind != .definitiveScreening && sheet.responseSurfacePlan?.categorical.contains(id) == true)
                let discrete = sequential || existing.first?.number == nil || sheet.responseSurfacePlan?.categorical.contains(id) == true
                try convert(&sheet.columns[index], old: existing, new: replacement, count: count,
                            wasCoded: layout.coded, coded: coded,
                            discrete: discrete, sequential: sequential, cancellation: cancellation)
                layout.levels[id] = replacement
            }
            layout.coded = coded
            if sheet.responseSurfacePlan != nil { sheet.responseSurfacePlan?.columns = layout }
            else { sheet.factorialLayout = layout }
        } else if var taguchi = sheet.taguchiPlan {
            let coded = options.coded ?? taguchi.displayCoded
            for (index, id) in taguchi.factors.enumerated() {
                let before = taguchi.levels[index]
                let after = options.changes[id]?.levels ?? before
                guard coded != taguchi.displayCoded || before != after else { continue }
                try convert(&sheet.columns[indices[id]!], old: before, new: after, count: count,
                            wasCoded: taguchi.displayCoded, coded: coded, discrete: true, sequential: true, changeType: true,
                            cancellation: cancellation)
                taguchi.levels[index] = after
            }
            taguchi.displayCoded = coded
            sheet.taguchiPlan = taguchi
        } else if var mixture = sheet.mixturePlan {
            guard mixture.components.allSatisfy({ options.changes[$0]?.levels == nil }) else { throw invalid }
            let prior = mixture.processCoded == true
            let coded = options.coded ?? prior
            for (index, id) in mixture.process.enumerated() {
                let before = mixture.processLevels[index]
                let after = options.changes[id]?.levels ?? before
                guard coded != prior || before != after else { continue }
                try convert(&sheet.columns[indices[id]!], old: before, new: after, count: count,
                            wasCoded: prior, coded: coded, discrete: before.first?.number == nil, sequential: false,
                            cancellation: cancellation)
                mixture.processLevels[index] = after
            }
            if options.coded != nil { mixture.processCoded = coded ? true : nil }
            if let unit = options.unit, unit != mixture.unit {
                try convertMixture(&sheet, from: mixture, to: unit, indices: indices, count: count,
                                   cancellation: cancellation)
                mixture.unit = unit
            }
            sheet.mixturePlan = mixture
        }
    }

    private static func convert(_ column: inout Column, old: [Cell], new: [Cell], count: Int,
                                wasCoded: Bool, coded: Bool, discrete: Bool, sequential: Bool, changeType: Bool = false,
                                cancellation: () throws -> Void) throws {
        let error = SigmaError.invalid("Проверьте уровни фактора «\(column.name)».")
        let numeric = new.first?.number != nil
        guard changeType || numeric == (old.first?.number != nil),
              old.count >= 2, new.count == old.count, Set(new).count == new.count,
              new.allSatisfy({ level in
                  if numeric { return level.number?.isFinite == true }
                  if case .text(let text) = level { return !text.isEmpty }
                  return false
              }) else { throw error }
        let sourceScale: LinearRegressionModel.InputCoding?
        let resultScale: LinearRegressionModel.InputCoding?
        if discrete {
            sourceScale = nil
            resultScale = nil
        } else {
            guard let low = old.first?.number, let high = old.last?.number, low < high,
                  let a = new.first?.number, let b = new.last?.number, a < b,
                  let before = LinearRegressionModel.InputCoding(low: low, high: high),
                  let after = LinearRegressionModel.InputCoding(low: a, high: b) else { throw error }
            sourceScale = before
            resultScale = after
        }
        let codes = sequential ? old.indices.map { Cell.number(Double($0 + 1)) } : [.number(-1), .number(1)]
        if discrete, !sequential, old.count != 2 { throw error }
        let before = wasCoded ? codes : old
        let dictionary = Dictionary(zip(before, before.indices), uniquingKeysWith: { first, _ in first })
        let output = coded ? codes : new
        for row in 0..<count {
            if row.isMultiple(of: 256) { try cancellation() }
            let cell = column.values[row]
            if cell == .missing { continue }
            if discrete {
                guard let index = dictionary[cell] else { throw error }
                column.values[row] = output[index]
            } else if let sourceScale, let resultScale {
                let value: Cell
                if wasCoded { value = cell }
                else if cell == old.first { value = .number(-1) }
                else if cell == old.last { value = .number(1) }
                else { value = try sourceScale.encode(cell) }
                guard let code = value.number else { throw error }
                let natural = code == -1 ? new.first?.number : code == 1 ? new.last?.number : resultScale.midpoint + code * resultScale.halfSpan
                guard let natural, natural.isFinite else { throw error }
                column.values[row] = coded ? value : .number(natural)
            }
        }
        column.kind = coded || numeric ? .numeric : .text
        column.levelOrder = discrete ? output : nil
    }

    private static func convertMixture(_ sheet: inout Worksheet, from layout: MixtureDesign.Layout,
                                       to unit: MixtureDesign.Unit, indices: [String: Int], count: Int,
                                       cancellation: () throws -> Void) throws {
        let amount = layout.amount.flatMap { indices[$0] }.map { sheet.columns[$0] }
        let minimum = layout.lower.reduce(0, +)
        guard layout.lower.count == layout.components.count else { throw invalid }
        for (component, id) in layout.components.enumerated() {
            let index = indices[id]!
            for row in 0..<count {
                if row.isMultiple(of: 256) { try cancellation() }
                guard let value = sheet.columns[index].values[row].number,
                      let total = amount?.values[row].number ?? layout.total.first, total > minimum else { throw invalid }
                let lower = layout.lower[component] / total
                let span = (total - minimum) / total
                let proportion: Double
                switch layout.unit {
                case .amount: proportion = value / total
                case .proportion: proportion = value
                case .pseudo: proportion = lower + value * span
                }
                let result: Double
                switch unit {
                case .amount: result = proportion * total
                case .proportion: result = proportion
                case .pseudo: result = max(0, (proportion - lower) / span)
                }
                guard result.isFinite else { throw invalid }
                sheet.columns[index].values[row] = .number(result)
            }
        }
    }

    private static func augment(_ options: Options, sheet: inout Worksheet, indices: [String: Int],
                                count: Int, cancellation: () throws -> Void) throws {
        guard var layout = sheet.factorialLayout, layout.isGeneralFull != true,
              let standard = layout.standardOrder.flatMap({ indices[$0] }),
              let run = layout.runOrder.flatMap({ indices[$0] }),
              let point = layout.center.flatMap({ indices[$0] }),
              let block = layout.block.flatMap({ indices[$0] }),
              let maxBlock = sheet.columns[block].sampleNumbers.compactMap({ $0 }).max(), maxBlock < Double(Int32.max)
        else { throw invalid }
        let factors = layout.factors.map { sheet.columns[indices[$0]!] }
        let levels = try factors.map { column in
            let pair = layout.levels[column.id] ?? ExistingFactorialDesign.suggestedLevels(for: column, kind: .twoLevel, coded: layout.coded)
            guard pair.count == 2 else { throw invalid }
            return pair
        }
        let spans = levels.map { pair -> LinearRegressionModel.InputCoding? in
            guard let a = pair.first?.number, let b = pair.last?.number, a < b else { return nil }
            return .init(low: a, high: b)
        }
        var extensions: [Int: [Cell]] = [:]
        let cornerRows = (0..<count).filter { sheet.columns[point].values[$0] != .number(0) }
        guard !cornerRows.isEmpty else { throw invalid }
        let added: Int
        if let selected = options.fold {
            let folded = selected.isEmpty ? Set(layout.factors) : selected
            guard folded.isSubset(of: Set(layout.factors)), count <= WorkbookReading.maxCells / max(1, sheet.columns.count) / 2 else { throw invalid }
            var flipped: [[Cell]] = []
            for (offset, column) in factors.enumerated() {
                try cancellation()
                let before = Array(column.values.prefix(count))
                let after: [Cell]
                if !folded.contains(column.id) { after = before }
                else if layout.coded {
                    after = try before.map { value in
                        guard let number = value.number else { throw invalid }
                        return .number(-number)
                    }
                } else if let transform = spans[offset] {
                    after = try before.map { value in
                        if value == levels[offset][0] { return levels[offset][1] }
                        if value == levels[offset][1] { return levels[offset][0] }
                        guard let natural = value.number else { throw invalid }
                        let reflected = transform.midpoint + (transform.midpoint - natural)
                        guard reflected.isFinite else { throw invalid }
                        return .number(reflected)
                    }
                } else {
                    after = try before.map { value in
                        guard let index = levels[offset].firstIndex(of: value) else { throw invalid }
                        return levels[offset][1 - index]
                    }
                }
                extensions[indices[column.id]!] = after
                flipped.append(after)
            }
            let original = Set(cornerRows.map { row in factors.map { $0.values[row] } })
            guard cornerRows.contains(where: { row in !original.contains(flipped.map { $0[row] }) }) else {
                throw SigmaError.invalid("Свёртка не устраняет ни одного смешения эффектов.")
            }
            extensions[point] = Array(sheet.columns[point].values.prefix(count))
            extensions[block] = Array(sheet.columns[block].values.prefix(count))
            if let role = layout.splitPlot?.wholePlots, let plot = indices[role] {
                let originalPlots = sheet.columns[plot].sampleNumbers.compactMap { $0 }
                guard let last = originalPlots.max(), originalPlots.count == count else { throw invalid }
                extensions[plot] = originalPlots.map { .number(last + $0) }
            }
            added = count
        } else if let axial = options.axial {
            let n = factors.count
            let numeric = spans.indices.filter { spans[$0] != nil }
            let categorical = spans.indices.filter { spans[$0] == nil }
            guard (2...15).contains(n), layout.splitPlot == nil, !numeric.isEmpty,
                  categorical.isEmpty || (axial.assistant && categorical.allSatisfy { factors[$0].kind == .text }) else { throw invalid }
            let combinations = 1 << categorical.count
            let centers = axial.center ?? ResponseSurfaceDesign.axialCenterCount(factors: n, corners: cornerRows.count)
            guard (0...10_000).contains(centers) else { throw invalid }
            let alpha = axial.alpha ?? sqrt(Double(cornerRows.count) * Double(2 * n + centers) / (2 * Double(count)))
            guard alpha.isFinite, alpha > 0 else { throw invalid }
            let perCombination = 2 * numeric.count + centers
            added = perCombination * combinations
            guard added <= WorkbookReading.maxCells / max(1, sheet.columns.count) - sheet.rowCount else { throw Statistics.rangeError }
            for (offset, column) in factors.enumerated() {
                try cancellation()
                let values: [Cell]
                if let transform = spans[offset], let index = numeric.firstIndex(of: offset) {
                    var codes = Array(repeating: 0.0, count: perCombination)
                    codes[2 * index] = -alpha
                    codes[2 * index + 1] = alpha
                    let numericValues = layout.coded ? codes : codes.map { transform.midpoint + $0 * transform.halfSpan }
                    guard numericValues.allSatisfy(\.isFinite) else { throw invalid }
                    values = (0..<combinations).flatMap { _ in numericValues.map(Cell.number) }
                } else if let bit = categorical.firstIndex(of: offset) {
                    values = (0..<combinations).flatMap { group in
                        let level = group >> bit & 1
                        let cell = layout.coded ? .number(Double(level + 1)) : levels[offset][level]
                        return Array(repeating: cell, count: perCombination)
                    }
                } else { throw invalid }
                extensions[indices[column.id]!] = values
                layout.levels[column.id] = levels[offset]
            }
            if layout.plackettBurmanRuns == nil { sheet.columns[point].name = "PtType" }
            let types: [Cell] = Array(repeating: .number(-1), count: 2 * numeric.count) + Array(repeating: .number(0), count: centers)
            extensions[point] = (0..<combinations).flatMap { _ in types }
            extensions[block] = Array(repeating: .number(maxBlock + 1), count: added)
            layout.plackettBurmanRuns = nil
            sheet.responseSurfacePlan = .init(kind: .centralComposite, alpha: alpha, columns: layout,
                                               categorical: Set(categorical.map { factors[$0].id }))
            sheet.factorialLayout = nil
        } else { throw invalid }

        for index in [standard, run] {
            let values = sheet.columns[index].values.prefix(count).compactMap { $0.number.flatMap(Int.init(exactly:)) }
            guard values.count == count, let maximum = values.max(), maximum > 0, maximum <= Int.max - max(maximum, added), values.allSatisfy({ $0 > 0 }) else { throw invalid }
            extensions[index] = (1...added).map { .number(Double(maximum + $0)) }
            if options.fold != nil {
                extensions[index] = values.map { .number(Double(maximum + $0)) }
            }
        }
        try sheet.insertRows(count: added, at: count)
        for (index, values) in extensions {
            sheet.columns[index].values.replaceSubrange(count..<(count + added), with: values)
            sheet.columns[index].storedRowCount = count + added
        }
    }

    private static func changeSignal(_ change: SignalChange, sheet: inout Worksheet, indices: [String: Int],
                                     count: Int, cancellation: () throws -> Void) throws {
        guard var design = sheet.taguchiPlan else { throw invalid }
        if change.ignore {
            guard design.signal != nil else { throw invalid }
            design.signal = nil
            design.signalLevels = []
            sheet.taguchiPlan = design
            return
        }
        let newLevels = change.levels
        guard Set(newLevels).count == newLevels.count, newLevels.allSatisfy(\.isFinite),
              Set(newLevels).isDisjoint(with: Set(design.signalLevels)) else { throw invalid }
        let template: [Int]
        let extraLevels: [Double]
        var signalValues: [Cell]
        if change.include {
            guard design.signal == nil, let first = newLevels.first else { throw invalid }
            template = Array(0..<count)
            signalValues = Array(repeating: .number(first), count: count)
            extraLevels = Array(newLevels.dropFirst())
        } else {
            guard let id = design.signal, let index = indices[id], let first = design.signalLevels.first else { throw invalid }
            signalValues = Array(sheet.columns[index].values.prefix(count))
            template = signalValues.indices.filter { signalValues[$0] == .number(first) }
            guard !template.isEmpty else { throw invalid }
            extraLevels = newLevels
        }
        let columns = sheet.columns.count + (change.include ? 1 : 0)
        let limit = WorkbookReading.maxCells / max(1, columns)
        guard design.signalLevels.count + newLevels.count <= 100,
              !extraLevels.isEmpty, count <= limit,
              template.count <= (limit - count) / extraLevels.count else { throw invalid }
        let additional = template.count * extraLevels.count
        let desired = count + additional
        try sheet.insertRows(count: additional, at: count)
        for id in design.factors {
            try cancellation()
            let index = indices[id]!
            let initial = template.map { sheet.columns[index].values[$0] }
            let additionalValues = extraLevels.flatMap { _ in initial }
            sheet.columns[index].values.replaceSubrange(count..<desired, with: additionalValues)
            sheet.columns[index].storedRowCount = desired
        }
        for level in extraLevels { signalValues += repeatElement(.number(level), count: template.count) }
        if let id = design.signal, let index = indices[id] {
            sheet.columns[index].values.replaceSubrange(0..<desired, with: signalValues)
            sheet.columns[index].storedRowCount = desired
        } else {
            let name = change.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Signal"
            guard !name.isEmpty, !sheet.columns.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { throw invalid }
            try sheet.storeAnalysisColumns([Column(id: "", name: name, kind: .numeric, values: signalValues)])
            design.signal = sheet.columns.last?.id
        }
        design.signalLevels += newLevels
        sheet.taguchiPlan = design
    }

    private static func replicate(_ sheet: inout Worksheet, design: Set<String>, numbered: [Int], count: Int,
                                  copies: Int, cancellation: () throws -> Void) throws {
        guard (2...11).contains(copies), count <= WorkbookReading.maxCells / copies / max(1, sheet.columns.count) else { throw invalid }
        let desired = count * copies
        if sheet.columns.contains(where: { !design.contains($0.id) && $0.dataRowCount > count }) {
            try sheet.insertRows(count: desired - count, at: count)
        } else if desired > sheet.rowCount {
            try sheet.insertRows(count: desired - sheet.rowCount, at: sheet.rowCount)
        }
        let numbering = Set(numbered)
        for index in sheet.columns.indices where design.contains(sheet.columns[index].id) {
            try cancellation()
            let source = Array(sheet.columns[index].values.prefix(count))
            var expanded = source
            if numbering.contains(index) {
                let values = source.compactMap { $0.number.flatMap(Int.init(exactly:)) }
                guard values.count == count, let maximum = values.max(), maximum > 0,
                      maximum <= (Int.max / copies), values.allSatisfy({ $0 > 0 }) else { throw invalid }
                for replica in 1..<copies {
                    expanded += values.map { .number(Double($0 + maximum * replica)) }
                }
            } else {
                for _ in 1..<copies { expanded += source }
            }
            sheet.columns[index].values.replaceSubrange(0..<desired, with: expanded)
            sheet.columns[index].storedRowCount = desired
        }
    }

    private static func randomize(_ options: Options, roles: Roles, indices: [String: Int], sheet: inout Worksheet,
                                  run: Int, count: Int, cancellation: () throws -> Void) throws {
        let block = roles.block.flatMap { indices[$0] }.map { sheet.columns[$0] }
        let plot = roles.wholePlot.flatMap { indices[$0] }.map { sheet.columns[$0] }
        guard options.block == nil || block != nil, options.wholePlot == nil || plot != nil else { throw invalid }
        let existing = sheet.columns[run].values.prefix(count).compactMap { $0.number.flatMap(Int.init(exactly:)) }
        guard existing.count == count, Set(existing).count == count else { throw invalid }
        let ordered = existing.indices.sorted { existing[$0] < existing[$1] }
        let eligible = ordered.filter { row in
            (options.block.map { block?.values[row] == .number(Double($0)) } ?? true)
                && (options.wholePlot.map { plot?.values[row] == .number(Double($0)) } ?? true)
        }
        guard !eligible.isEmpty else { throw invalid }
        var rng = GageWorksheet.RandomKeys(base: Double(options.seed ?? Int.random(in: 1...1_000_000_000)))
        func permuted<T>(_ values: [T]) throws -> [T] {
            guard values.count > 1 else { return values }
            return try rng.permutation(values.count, cancellation: cancellation).map { values[$0] }
        }
        func grouped(_ values: [Int], by key: Column?) -> [[Int]] {
            guard let key else { return [values] }
            let groups = Dictionary(grouping: values) { key.values[$0] }
            var seen = Set<Cell>()
            return values.compactMap { seen.insert(key.values[$0]).inserted ? groups[key.values[$0]] : nil }
        }
        var result: [Int] = []
        for rows in try permuted(grouped(eligible, by: block)) {
            for piece in try permuted(grouped(rows, by: plot)) {
                result += try permuted(piece)
            }
        }
        for (row, oldRow) in zip(result, eligible) { sheet.columns[run].values[row] = .number(Double(existing[oldRow])) }
    }

    private static func reorder(_ sheet: inout Worksheet, by index: Int, count: Int, excluded: Set<String>,
                                cancellation: () throws -> Void) throws {
        let rows = Worksheet.sortedRowIndices(count: count, keys: [sheet.columns[index]], descending: [])
        guard !rows.elementsEqual(0..<count) else { return }
        for column in sheet.columns.indices where !excluded.contains(sheet.columns[column].id)
            && sheet.columns[column].dataRowCount <= count {
            try cancellation()
            let previous = sheet.columns[column].values
            sheet.columns[column].values.replaceSubrange(0..<count, with: rows.map { previous[$0] })
            sheet.columns[column].storedRowCount = count
        }
    }
}
