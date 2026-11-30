import Foundation

public enum GageLinearity {
    public static let title = "Линейность и смещение прибора"
    public static let variationTitle = "Доля вариации процесса"

    public static func isExportTable(_ table: MinitabProjectTable) -> Bool { table.section == title }

    public static func isExportGraph(_ graph: MinitabProjectGraph) -> Bool {
        graph.title == variationTitle && graph.bars != nil
    }

    public enum Method: String, CaseIterable, Codable, Sendable {
        case range = "Размах"
        case standardDeviation = "Стандартное отклонение"
    }

    public struct Options: Codable, Equatable, Sendable {
        public var method = Method.range
        public var processVariation: Double?
        public var graphTitle: String?
        public var notes: [String: String] = [:]

        public init() {}

        var valid: Bool { processVariation.map { $0.isFinite && $0 > 0 } ?? true }
    }

    public struct Bias: Codable, Equatable, Sendable {
        public let count: Int
        public let estimate: Double
        public let percent: Double?
        public let repeatability: Double?
        public let degreesOfFreedom: Double?
        public let p: Double?

        var valid: Bool {
            count > 0 && estimate.isFinite
                && [percent, repeatability, degreesOfFreedom].allSatisfy { $0.map { $0.isFinite && $0 >= 0 } ?? true }
                && (p.map { (0...1).contains($0) } ?? true)
        }
    }

    public struct Reference: Codable, Equatable, Identifiable, Sendable {
        public let id: Double
        public let observations: [Double]
        public let bias: Bias
    }

    public struct Band: Codable, Equatable, Identifiable, Sendable {
        public let id: Double
        public let fit: Double
        public let lower: Double
        public let upper: Double

        var valid: Bool {
            id.isFinite && fit.isFinite && lower.isFinite && upper.isFinite && lower <= fit && fit <= upper
        }
    }

    public struct Regression: Codable, Equatable, Sendable {
        public let intercept: RegressionCoefficient
        public let slope: RegressionCoefficient
        public let residualDeviation: Double
        public let rSquared: Double
        public let linearity: Double?
        public let linearityPercent: Double?
        public let band: [Band]
        public internal(set) var atReferences: [Band]? = nil
    }

    public struct Result: Codable, Equatable, Sendable {
        public let options: Options
        public let effectiveMethod: Method
        public let inputs: [String]
        public let omittedRows: Int
        public let partCount: Int
        public let overall: Bias
        public let references: [Reference]
        public let regression: Regression?

        public func report(in sheet: Worksheet, sourceColumns: [String]? = nil) -> AnalysisRun {
            var run = AnalysisRun(title: GageLinearity.title, worksheet: sheet.name, worksheetID: sheet.id,
                                  worksheetRevision: sheet.dataRevision, inputs: inputs, metrics: [], gageLinearity: self)
            run.minitabSourceColumns = sourceColumns
            return run
        }

        func validate() throws {
            guard options.valid, inputs.count == 3,
                  (1...WorkbookReading.maxCells).contains(overall.count),
                  (0...(WorkbookReading.maxCells - overall.count)).contains(omittedRows),
                  (1...overall.count).contains(partCount), overall.valid,
                  !references.isEmpty, references.count <= partCount,
                  Set(references.map(\.id)).count == references.count,
                  references.reduce(0, { $0 + $1.observations.count }) == overall.count,
                  references.allSatisfy({ entry in
                      entry.id.isFinite && entry.bias.valid && entry.bias.count == entry.observations.count
                          && entry.observations.allSatisfy(\.isFinite)
                  }),
                  regression.map({ line in
                      line.band.count == 81 && line.band.allSatisfy(\.valid)
                      && (line.atReferences.map { $0.map(\.id) == references.map(\.id) && $0.allSatisfy(\.valid) } ?? true)
                      && line.residualDeviation.isFinite && line.residualDeviation >= 0
                      && (0...1).contains(line.rSquared)
                      && [line.linearity, line.linearityPercent].allSatisfy { $0.map(\.isFinite) ?? true }
                      && [line.intercept, line.slope].allSatisfy { coefficient in
                          [coefficient.estimate, coefficient.standardError].allSatisfy(\.isFinite)
                              && (coefficient.p.map { (0...1).contains($0) } ?? true)
                      }
                  }) ?? true else {
                throw SigmaError.invalid("Повреждён отчёт о линейности и смещении прибора.")
            }
        }
    }

    private struct Part {
        let reference: Double
        var biases: [Double]
    }

    public static func fit(parts: Column, reference: Column, response: Column, options: Options = .init(),
                           cancellation: () throws -> Void = {}) throws -> Result {
        let rows = max(parts.dataRowCount, reference.dataRowCount, response.dataRowCount)
        guard options.valid, parts.kind != .dateSerial, reference.kind == .numeric, response.kind == .numeric,
              Set([parts.id, reference.id, response.id]).count == 3, rows <= WorkbookReading.maxCells else {
            throw SigmaError.invalid("Укажите разные столбцы деталей, эталонов и измерений. Эталоны и измерения должны быть числами.")
        }
        var partsByID: [Cell: Part] = [:]
        for row in 0..<rows {
            if row.isMultiple(of: 4096) { try cancellation() }
            guard parts.values.indices.contains(row), reference.values.indices.contains(row), response.values.indices.contains(row),
                  parts.values[row] != .missing, let target = reference.values[row].number,
                  let value = response.values[row].number else { continue }
            let id = parts.values[row]
            let deviation = value - target
            guard target.isFinite, deviation.isFinite else { throw Statistics.rangeError }
            guard partsByID[id]?.reference == nil || partsByID[id]?.reference == target else {
                throw SigmaError.invalid("Детали «\(id.text)» назначено несколько эталонных значений.")
            }
            partsByID[id, default: Part(reference: target, biases: [])].biases.append(deviation)
        }
        guard !partsByID.isEmpty else { throw SigmaError.invalid("Нужно хотя бы одно полное измерение.") }
        let samples = partsByID.keys.sorted(by: Cell.levelPrecedes).compactMap { partsByID[$0] }
        let repeats = samples.first?.biases.count ?? 0
        let useRange = options.method == .range && (2...15).contains(repeats)
            && samples.allSatisfy { $0.biases.count == repeats }
        let method: Method = useRange ? .range : .standardDeviation

        func summarize(_ group: [Part]) throws -> Bias {
            let values = group.flatMap(\.biases)
            let count = values.count
            let bias = try Statistics.center(values)
            let sigma: Double?
            let df: Double?
            if useRange {
                let factors = GageLinearityRange.factors(repeats: repeats, parts: group.count)
                let ranges = group.map { ($0.biases.max() ?? 0) - ($0.biases.min() ?? 0) }
                sigma = try Statistics.center(ranges) / factors.divisor
                df = factors.degreesOfFreedom
            } else {
                let degrees = count - group.count
                if degrees > 0 {
                    let pooled = try group.filter { $0.biases.count > 1 }.reduce(0.0) { sum, part in
                        let values = part.biases
                        let variance = try Statistics.sampleVariance(values, center: Statistics.center(values))
                        return sum + variance * (Double(values.count - 1) / Double(degrees))
                    }
                    sigma = sqrt(pooled)
                    df = Double(degrees)
                } else {
                    sigma = nil
                    df = nil
                }
            }
            let p: Double?
            if let sigma, let df, sigma > 0 {
                let t = abs(bias / sigma) * sqrt(Double(count))
                p = t.isFinite ? 2 * (try StudentT.survival(t, df: df)) : 0
            } else {
                p = nil
            }
            return Bias(count: count, estimate: bias, percent: options.processVariation.map { 100 * (abs(bias) / $0) },
                        repeatability: sigma, degreesOfFreedom: df, p: p)
        }

        let overall = try summarize(samples)
        let grouping = Dictionary(grouping: samples, by: \.reference)
        let references = try grouping.keys.sorted().map { target -> Reference in
            try cancellation()
            let group = grouping[target] ?? []
            return Reference(id: target, observations: group.flatMap(\.biases), bias: try summarize(group))
        }
        let regression = try line(references, partCount: samples.count, options: options, cancellation: cancellation)
        let result = Result(options: options, effectiveMethod: method, inputs: [parts.name, reference.name, response.name],
                            omittedRows: rows - overall.count, partCount: samples.count, overall: overall,
                            references: references, regression: regression)
        try result.validate()
        return result
    }

    private static func line(_ references: [Reference], partCount: Int, options: Options,
                             cancellation: () throws -> Void) throws -> Regression? {
        guard partCount >= 3, references.count >= 2, let first = references.first, let last = references.last else { return nil }
        let biases = references.flatMap(\.observations)
        guard let baseline = biases.first, biases.contains(where: { $0 != baseline }) else { return nil }
        let predictor = Column(id: "C1", name: "Эталон", kind: .numeric, values: references.flatMap {
            Array(repeating: .number($0.id), count: $0.observations.count)
        })
        let response = Column(id: "C2", name: "Смещение", kind: .numeric, values: biases.map(Cell.number))
        let model = try LinearRegression.fit(response: response, predictors: [predictor], cancellation: cancellation)
        guard model.coefficients.count == 2 else { throw Statistics.rangeError }
        let slope = model.coefficients[1]
        func point(_ x: Double) throws -> Band {
            let prediction = try model.model.predict([.number(x)])
            return Band(id: x, fit: prediction.value, lower: prediction.meanLower, upper: prediction.meanUpper)
        }
        let band = try (0...80).map { step in
            let fraction = Double(step) / 80
            let x = first.id * (1 - fraction) + last.id * fraction
            return try point(x)
        }
        let atReferences = try references.enumerated().map { index, reference in
            if index.isMultiple(of: 256) { try cancellation() }
            return try point(reference.id)
        }
        return Regression(intercept: model.coefficients[0], slope: slope, residualDeviation: model.s, rSquared: model.rSquared,
                          linearity: options.processVariation.map { abs(slope.estimate) * $0 },
                          linearityPercent: options.processVariation.map { _ in 100 * abs(slope.estimate) }, band: band,
                          atReferences: atReferences)
    }
}

extension GageLinearity.Result {
    var exportTables: [MinitabProjectTable] {
        func number(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
        func table(_ title: String, _ headers: [String], _ rows: [[Cell]]) -> MinitabProjectTable {
            .init(section: GageLinearity.title, title: title, headers: headers, rows: rows)
        }
        let byReference = Dictionary(uniqueKeysWithValues: (regression?.atReferences ?? []).map { ($0.id, $0) })
        let entries: [(Cell, GageLinearity.Bias, GageLinearity.Band?)] = [(.text("В среднем"), overall, nil)]
            + references.map { (.text(Cell.number($0.id).text), $0.bias, byReference[$0.id]) }
        var tables = [table("Смещение",
            ["Эталон", "N", "Смещение", "% смещения", "p", "Линия", "Нижняя граница ДИ 95%", "Верхняя граница ДИ 95%"],
            entries.map { label, bias, line in
                [label, .number(Double(bias.count)), .number(bias.estimate), number(bias.percent), number(bias.p),
                 number(line?.fit), number(line?.lower), number(line?.upper)]
            })]
        if let line = regression {
            tables.append(table("Линейность", ["S", "R², %", "Линейность", "% линейности"],
                                [[.number(line.residualDeviation), .number(100 * line.rSquared), number(line.linearity), number(line.linearityPercent)]]))
            tables.append(table("Коэффициенты", ["Член", "Коэффициент", "Ст. ошибка", "p"],
                [("Константа", line.intercept), ("Наклон", line.slope)].map { label, value in
                    [.text(label), .number(value.estimate), .number(value.standardError), number(value.p)]
                }))
            tables.append(table("Доверительная полоса линии 95%", ["Эталон", "Линия", "Нижняя граница", "Верхняя граница"],
                                line.band.map { [.number($0.id), .number($0.fit), .number($0.lower), .number($0.upper)] }))
        }
        return tables
    }

    var exportGraph: MinitabProjectGraph? {
        guard let bias = overall.percent else { return nil }
        let pairs = [("Смещение", bias)] + (regression?.linearityPercent.map { [("Линейность", $0)] } ?? [])
        var graph = MinitabProjectGraph(title: GageLinearity.variationTitle)
        graph.bars = .init(categories: pairs.map(\.0), labels: ["Доля"], values: [pairs.map { $0.1 }],
                           categoryAxis: "Показатель", valueAxis: "% вариации процесса", stacked: false)
        return graph
    }
}
