import Foundation

public enum MixtureRegression {
    public static let title = "Анализ плана смеси"

    public enum Order: String, CaseIterable, Sendable {
        case linear = "LINEAR", quadratic = "QUADRATIC", specialCubic = "SPECIALCUBIC"
        case fullCubic = "FULLCUBIC", specialQuartic = "SPECIALQUARTIC", fullQuartic = "FULLQUARTIC"

        public var title: String {
            switch self {
            case .linear: "Линейная"
            case .quadratic: "Квадратичная"
            case .specialCubic: "Специальная кубическая"
            case .fullCubic: "Полная кубическая"
            case .specialQuartic: "Специальная четвёртой степени"
            case .fullQuartic: "Полная четвёртой степени"
            }
        }
    }

    struct Term: Codable, Equatable, Hashable, Sendable {
        let indices: [Int]
        var contrastPower = 0

        func value(_ values: [Double]) -> Double {
            let product = indices.reduce(1.0) { $0 * values[$1] }
            guard contrastPower > 0 else { return product }
            return product * pow(values[indices[0]] - values[indices[1]], Double(contrastPower))
        }

        func name(_ names: [String]) -> String {
            let product = indices.map { names[$0] }.joined(separator: " × ")
            guard contrastPower > 0 else { return product }
            let contrast = "(\(names[indices[0]]) − \(names[indices[1]]))"
            return product + " × " + contrast + (contrastPower == 2 ? "²" : "")
        }
    }

    struct Coding: Codable, Equatable, Sendable {
        let levels: [Cell]

        func value(_ cell: Cell) throws -> Double {
            if let low = levels.first?.number, let high = levels.last?.number,
               let coding = LinearRegressionModel.InputCoding(low: low, high: high),
               let value = try coding.encode(cell).number { return value }
            if levels.count == 2, let index = levels.firstIndex(of: cell) { return index == 0 ? -1 : 1 }
            throw SigmaError.invalid("Укажите допустимый уровень процессной переменной или количества смеси.")
        }
    }

    struct Design: Codable, Equatable, Sendable {
        let sources: [String]
        let components: Int
        let input: MixtureDesign.Unit
        let output: MixtureDesign.Unit
        let lower: [Double]
        let amountIndex: Int?
        let coding: [Coding]
        let terms: [Term]
        let blocks: String?
        var lowerAmounts: [Double]? = nil

        func row(_ cells: [Cell], extrapolatingPseudo: Bool = false) throws -> [Cell] {
            guard cells.count == sources.count,
                  (2...20).contains(components), components <= cells.count,
                  lower.count == components, coding.count == cells.count - components,
                  amountIndex == nil || amountIndex == cells.count - 1,
                  terms.allSatisfy({ term in
                      !term.indices.isEmpty && term.indices.allSatisfy(cells.indices.contains)
                          && (0...2).contains(term.contrastPower)
                          && (term.contrastPower == 0 || term.indices.count >= 2)
                  }) else { throw Statistics.rangeError }
            if cells.contains(.missing) { return Array(repeating: .missing, count: terms.count) }
            let values = cells.prefix(components).compactMap(\.number)
            guard values.count == components, values.allSatisfy({ $0.isFinite && ($0 >= -1e-9 || (input == .pseudo && extrapolatingPseudo)) }) else {
                throw SigmaError.invalid("Доли компонентов смеси должны быть неотрицательными числами.")
            }
            let total = values.reduce(0, +)
            let rowLower: [Double]
            if let lowerAmounts, let amount = amountIndex.flatMap({ cells[$0].number }) ?? (input == .amount ? total : nil) {
                guard amount.isFinite, amount > 0, lowerAmounts.count == components else { throw Statistics.rangeError }
                rowLower = lowerAmounts.map { $0 / amount }
            } else {
                rowLower = lower
            }
            let span = 1 - rowLower.reduce(0, +)
            guard total.isFinite, total > 0, span > 0 else { throw Statistics.rangeError }
            var proportions = values
            if input == .amount {
                if let amountIndex, let amount = cells[amountIndex].number,
                   abs(total - amount) > max(1e-7, abs(amount) * 1e-7) {
                    throw SigmaError.invalid("Сумма компонентов должна совпадать с количеством смеси.")
                }
                proportions = values.map { $0 / total }
            } else {
                guard abs(total - 1) <= 1e-6 else {
                    throw SigmaError.invalid("Доли компонентов смеси в каждой строке должны давать в сумме 1.")
                }
            }
            if input == .pseudo && output != .pseudo {
                proportions = zip(proportions, rowLower).map { $0 * span + $1 }
            } else if input != .pseudo && output == .pseudo {
                proportions = zip(proportions, rowLower).map { ($0 - $1) / span }
            }
            proportions += try zip(coding, cells.dropFirst(components)).map { try $0.value($1) }
            let encoded = terms.map { $0.value(proportions) }
            guard encoded.allSatisfy(\.isFinite) else { throw Statistics.rangeError }
            return encoded.map(Cell.number)
        }
    }

    public struct SavedModel: Codable, Equatable, Sendable {
        let design: Design
        public let model: LinearRegressionModel

        public var componentIDs: [String] { Array(design.sources.prefix(max(0, design.components))) }
        public var processIDs: [String] {
            Array(design.sources.dropFirst(max(0, design.components)).prefix(max(0, design.coding.count - (design.amountIndex == nil ? 0 : 1))))
        }
        public var amountID: String? { design.amountIndex.flatMap { design.sources.indices.contains($0) ? design.sources[$0] : nil } }
        public var usesPseudo: Bool { design.output == .pseudo }

        public func predict(_ values: [String: Cell]) throws -> RegressionPrediction {
            var coded = try design.row(design.sources.map { values[$0] ?? .missing })
            if let blocks = design.blocks { coded.append(values[blocks] ?? .missing) }
            return try model.predict(coded)
        }
    }

    struct Result {
        let response: Column
        let fit: LinearRegressionResult
        let design: Design
        let predictors: [Column]
        let tables: [MinitabProjectTable]
        var saved: SavedModel { SavedModel(design: design, model: fit.model) }
    }

    static func basis(componentCount: Int, processCount: Int, order: Order) -> [Term] {
        let components = 0..<componentCount
        let pairs = components.flatMap { i in ((i + 1)..<componentCount).map { [i, $0] } }
        var terms = components.map { Term(indices: [$0]) }
        if order != .linear { terms += pairs.map { Term(indices: $0) } }
        if [.specialCubic, .fullCubic].contains(order) {
            terms += pairs.flatMap { pair in ((pair[1] + 1)..<componentCount).map { Term(indices: pair + [$0]) } }
        }
        if [.specialQuartic, .fullQuartic].contains(order) {
            for pair in pairs {
                for k in (pair[1] + 1)..<componentCount {
                    let triple = pair + [k]
                    terms += triple.map { Term(indices: (triple + [$0]).sorted()) }
                }
            }
        }
        if [.fullCubic, .fullQuartic].contains(order) {
            terms += pairs.map { Term(indices: $0, contrastPower: 1) }
        }
        if order == .fullQuartic { terms += pairs.map { Term(indices: $0, contrastPower: 2) } }
        let linear = terms.prefix(componentCount)
        for offset in 0..<processCount {
            terms += linear.map { Term(indices: $0.indices + [componentCount + offset]) }
        }
        return terms
    }

    static func fit(sheet: Worksheet, responses: [Column], components: [Column], process: [Column],
                    amount: Column?, blocks: Column?, input: MixtureDesign.Unit, pseudo: Bool, lower: [Double]?,
                    order: Order, explicit: [[String]], confidence: Double,
                    cancellation: () throws -> Void) throws -> [Result] {
        let sources = components + process + [amount].compactMap { $0 }
        let all = sources + responses + [blocks].compactMap { $0 }
        let ids = sources.map(\.id)
        guard (2...20).contains(components.count), (1...25).contains(responses.count), process.count <= 7,
              process.isEmpty || amount == nil, Set(all.map(\.id)).count == all.count,
              all.allSatisfy({ $0.values.count == sheet.rowCount && $0.kind != .dateSerial }),
              (components + responses + [amount].compactMap { $0 }).allSatisfy({ $0.kind == .numeric })
        else { throw SigmaError.invalid("Проверьте столбцы откликов, компонентов, процессных переменных и блоков.") }
        let compCount = components.count
        let positions = Dictionary(uniqueKeysWithValues: zip(ids, ids.indices))
        let terms: [Term]
        if explicit.isEmpty {
            terms = basis(componentCount: compCount, processCount: sources.count - compCount, order: order)
        } else {
            let additional = try explicit.map { term -> Term in
                let indices = term.compactMap { positions[$0] }.sorted()
                guard indices.count == term.count, (2...4).contains(indices.count), indices[0] < compCount else {
                    throw SigmaError.invalid("Член MIXREG должен включать компонент смеси и до четырёх множителей.")
                }
                return Term(indices: indices)
            }
            terms = (0..<compCount).map { Term(indices: [$0]) } + additional
        }
        guard Set(terms).count == terms.count,
              terms.count <= WorkbookReading.maxCells / max(1, sheet.rowCount)
        else { throw SigmaError.invalid("Модель смеси содержит повторяющиеся или слишком многочисленные члены.") }
        let layout = sheet.mixturePlan
        let boundByID = layout.map { Dictionary(uniqueKeysWithValues: zip($0.components, $0.lower)) } ?? [:]
        let low = lower ?? components.map { column in
            if let bound = boundByID[column.id], let total = layout?.total.first, total > 0 {
                return bound / total
            }
            if input == .pseudo { return 0 }
            if input == .amount {
                return column.values.indices.compactMap { row -> Double? in
                    let values = components.compactMap { $0.values[row].number }
                    let total = values.reduce(0, +)
                    guard values.count == compCount, total > 0 else { return nil }
                    return column.values[row].number.map { $0 / total }
                }.min() ?? 0
            }
            return column.values.compactMap(\.number).min() ?? 0
        }
        guard low.count == compCount, low.allSatisfy({ (0..<1).contains($0) }), low.reduce(0, +) < 1
        else { throw SigmaError.invalid("Проверьте нижние границы долей компонентов.") }
        let coding = try sources.dropFirst(compCount).map { column -> Coding in
            let levels = Array(Set(column.values.filter { $0 != .missing })).sorted(by: Cell.levelPrecedes)
            guard levels.count >= 2, column.kind == .numeric || levels.count == 2 else {
                throw SigmaError.invalid("Для переменной «\(column.name)» нужны разные значения и ровно два уровня для текста.")
            }
            return Coding(levels: levels)
        }
        var design = Design(sources: ids, components: compCount, input: input, output: pseudo ? .pseudo : .proportion,
                            lower: low, amountIndex: amount == nil ? nil : sources.count - 1, coding: coding,
                            terms: terms, blocks: blocks?.id)
        if lower == nil, components.allSatisfy({ boundByID[$0.id] != nil }) {
            design.lowerAmounts = components.compactMap { boundByID[$0.id] }
        }
        let names = sources.map(\.name)
        let columns = try projectedColumns(design, sources: sources, blocks: blocks, rowCount: sheet.rowCount,
                                           cancellation: cancellation)
        return try responses.map { response in
            try cancellation()
            let fit = try LinearRegression.fit(response: response, predictors: columns,
                                               categorical: Set([blocks?.id].compactMap { $0 }), factorCoding: .effects,
                                               confidence: confidence, allowSaturated: true, includeConstant: false,
                                               cancellation: cancellation)
            return Result(response: response, fit: fit, design: design, predictors: columns,
                          tables: try tables(response: response, fit: fit, design: design, columns: columns,
                                             sourceNames: names, cancellation: cancellation))
        }
    }

    static func refit(_ saved: SavedModel, in sheet: Worksheet, pseudo: Bool,
                      cancellation: () throws -> Void) throws -> SavedModel {
        guard saved.usesPseudo != pseudo else { return saved }
        let design = saved.design
        let byID = Dictionary(uniqueKeysWithValues: sheet.columns.map { ($0.id, $0) })
        let sources = design.sources.compactMap { byID[$0] }
        let blocks = design.blocks.flatMap { byID[$0] }
        guard sources.count == design.sources.count, design.blocks == nil || blocks != nil,
              let response = saved.model.responseColumnID.flatMap({ byID[$0] })
        else { throw SigmaError.invalid("На листе отсутствуют исходные столбцы модели смеси.") }
        var new = Design(sources: design.sources, components: design.components, input: design.input,
                         output: pseudo ? .pseudo : .proportion, lower: design.lower,
                         amountIndex: design.amountIndex, coding: design.coding, terms: design.terms, blocks: design.blocks)
        new.lowerAmounts = design.lowerAmounts
        let columns = try projectedColumns(new, sources: sources, blocks: blocks, rowCount: sheet.rowCount,
                                           cancellation: cancellation)
        let fit = try LinearRegression.fit(response: response, predictors: columns,
                                           categorical: Set([design.blocks].compactMap { $0 }), factorCoding: .effects,
                                           confidence: saved.model.confidence, allowSaturated: true,
                                           includeConstant: false, cancellation: cancellation)
        return SavedModel(design: new, model: fit.model)
    }

    private static func projectedColumns(_ design: Design, sources: [Column], blocks: Column?, rowCount: Int,
                                         cancellation: () throws -> Void) throws -> [Column] {
        // Validate term indices before using them to construct the report labels.
        _ = try design.row(Array(repeating: .missing, count: sources.count))
        guard design.terms.count <= WorkbookReading.maxCells / max(1, rowCount),
              sources.allSatisfy({ $0.values.count == rowCount }) else { throw Statistics.rangeError }
        let names = sources.map(\.name)
        var columns = design.terms.enumerated().map { i, term in
            Column(id: "MIX\(i + 1)", name: term.name(names), kind: .numeric, values: [])
        }
        for row in 0..<rowCount {
            if row.isMultiple(of: 256) { try cancellation() }
            let values = try design.row(sources.map { $0.values[row] })
            for i in values.indices { columns[i].values.append(values[i]) }
        }
        if let blocks { columns.append(blocks) }
        return columns
    }

    private static func tables(response: Column, fit: LinearRegressionResult, design: Design, columns: [Column],
                               sourceNames: [String], cancellation: () throws -> Void) throws -> [MinitabProjectTable] {
        let used = fit.observations.map { $0.row - 1 }
        let observed = used.compactMap { response.values[$0].number }
        let mean = try Statistics.center(observed)
        let total = observed.reduce(0.0) { $0 + pow($1 - mean, 2) }
        guard let error = fit.anova.first(where: { $0.source == "Ошибка" }) else { throw Statistics.rangeError }
        let n = observed.count, p = fit.coefficients.count, mse = fit.s * fit.s
        let regressionSS = max(0, total - error.sumSquares)
        let regression = try LinearRegression.anovaRow("Регрессия", df: p - 1, ss: regressionSS, errorMS: mse, errorDF: fit.errorDF)
        func cell(_ value: Double?) -> Cell {
            guard let value, value.isFinite else { return .missing }
            return .number(value)
        }
        func anovaRow(_ row: RegressionANOVARow, _ sequential: Double?) -> [Cell] {
            [.text(row.source), .number(Double(row.df)), cell(sequential), .number(row.sumSquares),
             cell(row.meanSquare), cell(row.f), cell(row.p)]
        }
        let coefficientRows = fit.coefficients.enumerated().map { index, coefficient -> [Cell] in
            let test = index >= design.components
            let vif: Double?
            if index < design.terms.count, fit.s > 0 {
                let varianceFactor = pow(coefficient.standardError / fit.s, 2)
                let rawSquares = used.compactMap { columns[index].values[$0].number }.reduce(0.0) { $0 + $1 * $1 }
                vif = varianceFactor * rawSquares
            } else { vif = nil }
            return [.text(coefficient.term), .number(coefficient.estimate), .number(coefficient.standardError),
                    cell(test ? coefficient.t : nil), cell(test ? coefficient.p : nil), cell(vif)]
        }

        let linearColumns = columns.prefix(max(0, design.components)).map { column in used.compactMap { column.values[$0].number } }
        let sseLinear = try LinearRegression.qr(linearColumns, rhs: observed, cancellation: cancellation).sse
        let reducedColumns = [Array(repeating: 1.0, count: n)]
        let remaining = Array(fit.model.predictors.dropFirst(design.components))
        let reduced = try remaining.flatMap { predictor -> [[Double]] in
            guard let column = columns.first(where: { $0.id == predictor.id }) else { throw Statistics.rangeError }
            let rows = try used.map { try predictor.encode(column.values[$0], parents: []) }
            return (0..<predictor.width).map { j in rows.map { $0[j] } }
        }
        let reducedSSE = try LinearRegression.qr(reducedColumns + reduced, rhs: observed, cancellation: cancellation).sse
        let linear = try LinearRegression.anovaRow("Линейные компоненты", df: design.components - 1,
                                                   ss: max(0, reducedSSE - error.sumSquares), errorMS: mse, errorDF: fit.errorDF)
        var anova = [anovaRow(regression, regressionSS), anovaRow(linear, max(0, total - sseLinear))]
        let groups = Dictionary(grouping: design.terms.indices.dropFirst(design.components)) { index -> String in
            let term = design.terms[index]
            let processIndices = term.indices.filter { $0 >= design.components }
            let order = term.indices.count - processIndices.count + term.contrastPower
            if processIndices.isEmpty { return "Компоненты · степень \(order)" }
            let factors = processIndices.map { sourceNames[$0] }.joined(separator: " × ")
            return "Компоненты × " + factors + " · степень \(order)"
        }
        for (name, members) in groups.sorted(by: { $0.value[0] < $1.value[0] }) {
            let rows = members.map { fit.anova[1 + $0] }
            if members.count > 1 {
                let adjusted = try fit.adjustedANOVA(name, coefficientIndices: members)
                let sequential = rows.reduce(0.0) { $0 + ($1.sequentialSumSquares ?? $1.sumSquares) }
                anova.append(anovaRow(adjusted, sequential))
            }
            anova += rows.map { anovaRow($0, $0.sequentialSumSquares ?? $0.sumSquares) }
        }
        anova += fit.anova.dropFirst(1 + design.terms.count).dropLast()
            .map { anovaRow($0, $0.sequentialSumSquares ?? $0.sumSquares) }
        anova.append([.text("Всего"), .number(Double(n - 1)), .number(total), .missing, .missing, .missing, .missing])

        let rSquared = total > 0 ? 1 - error.sumSquares / total : nil
        let adjusted = total > 0 && fit.errorDF > 0 ? 1 - mse * Double(n - 1) / total : nil
        let predicted = fit.press.flatMap { total > 0 ? max(0, 1 - $0 / total) : nil }
        return [
            .init(section: nil, title: "Коэффициенты", headers: ["Член", "Коэффициент", "SE", "T", "P", "VIF"], rows: coefficientRows),
            .init(section: nil, title: "Сводка модели", headers: ["S", "R²", "R² скорр.", "PRESS", "R² прогноза"],
                  rows: [[cell(fit.errorDF > 0 ? fit.s : nil), cell(rSquared), cell(adjusted), cell(fit.press), cell(predicted)]]),
            .init(section: nil, title: "ANOVA", headers: ["Источник", "DF", "Seq SS", "Adj SS", "Adj MS", "F", "P"], rows: anova)
        ]
    }
}
