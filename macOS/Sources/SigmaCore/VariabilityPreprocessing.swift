import Foundation

public enum VariabilityPreprocessing {
    public enum Counts: Codable, Equatable, Sendable {
        case column(String)
        case constant(Int)
    }

    public struct Binding: Codable, Equatable, Sendable {
        public let counts: Counts
        let location: String?
        let archiveType: Int?
        var replicated: Bool? = nil
    }

    struct Archive: Decodable {
        struct Record: Decodable {
            let PreprocessingType: Int
            let CountVarType: Int
            let StdDev: Int
            let CountVarId: Int
            let LocationVar: Int
        }
        let Data: [Record]

        func bindings(for columns: [Column]) -> [String: Binding]? {
            let numeric = Set(columns.filter { $0.kind == .numeric }.map(\.id))
            var bindings: [String: Binding] = [:]
            for item in Data where item.CountVarType == 3 {
                let deviation = "C\(item.StdDev)", count = "C\(item.CountVarId)", mean = "C\(item.LocationVar)"
                guard deviation != count, numeric.contains(deviation), numeric.contains(count) else { continue }
                bindings[deviation] = Binding(counts: .column(count), location: numeric.contains(mean) ? mean : nil,
                                              archiveType: item.PreprocessingType)
            }
            return bindings.isEmpty ? nil : bindings
        }
    }

    static func archive(_ input: [String: Any], sheet: Worksheet) -> [String: Any] {
        guard let bindings = sheet.variabilityInputs else { return input }
        let numeric = Set(sheet.columns.filter { $0.kind == .numeric }.map(\.id))
        let records = sheet.columns.compactMap { column -> [String: Int]? in
            guard column.kind == .numeric, let binding = bindings[column.id], let mode = binding.archiveType,
                  case .column(let count) = binding.counts, numeric.contains(count),
                  let target = Int(column.id.dropFirst()), let countID = Int(count.dropFirst()) else { return nil }
            let meanID = binding.location.flatMap { numeric.contains($0) ? Int($0.dropFirst()) : nil }
            return ["ClassId": 0, "PreprocessingType": mode, "CountVarType": 3, "StdDev": target,
                    "CountVarId": countID, "LocationVar": meanID ?? 0, "CountValue": 0]
        }
        var result = input
        result["HasVariabilityData"] = !records.isEmpty
        result["HasPreprocessData"] = !records.isEmpty
        if records.isEmpty {
            result.removeValue(forKey: "VariabilityData")
        } else {
            result["VariabilityData"] = ["ClassId": 0, "Data": records]
        }
        return result
    }

    static func design(in sheet: Worksheet) throws -> [Column] {
        let issue = SigmaError.invalid("Сначала создайте или задайте двухуровневый факторный план.")
        guard let layout = sheet.factorialLayout, layout.isGeneralFull != true, layout.factors.count >= 2 else {
            throw issue
        }
        return try (layout.factors + [layout.block, layout.center].compactMap { $0 }).map { id in
            guard let column = sheet.columns.first(where: { $0.id == id }) else { throw issue }
            return column
        }
    }

    struct Values {
        let deviations: [Cell]
        let counts: [Cell]
        let means: [Cell]
        let usedRows: Int
    }

    private static func statistics(_ values: [Double]) throws -> (sd: Cell, mean: Cell) {
        guard !values.isEmpty else { return (.missing, .missing) }
        let mean = try Statistics.center(values)
        guard values.count > 1 else { return (.missing, .number(mean)) }
        let rootDF = sqrt(Double(values.count - 1))
        let deviation = values.reduce(0.0) { hypot($0, ($1 - mean) / rootDF) }
        guard deviation.isFinite else { throw Statistics.rangeError }
        return (.number(deviation), .number(mean))
    }

    static func repeated(_ columns: [Column], rowCount: Int, cancellation: () throws -> Void) throws -> Values {
        let used = columns.map(\.dataRowCount).max() ?? 0
        var deviations = Array(repeating: Cell.missing, count: rowCount), counts = deviations, means = deviations
        for row in 0..<used {
            if row.isMultiple(of: 256) { try cancellation() }
            let values = columns.compactMap { $0.values[row].number }
            counts[row] = .number(Double(values.count))
            (deviations[row], means[row]) = try statistics(values)
        }
        return Values(deviations: deviations, counts: counts, means: means, usedRows: used)
    }

    static func replicated(_ columns: [Column], by design: [Column], covariates: [Column], rowCount: Int,
                           cancellation: () throws -> Void) throws -> [Values] {
        let used = design.map(\.dataRowCount).max() ?? 0
        let combinations = try groups(by: design, rowCount: used, cancellation: cancellation)
        return try columns.map { column in
            var deviations = Array(repeating: Cell.missing, count: rowCount), counts = deviations
            let included = combinations.map { rows in rows.filter { row in
                column.values[row].number != nil && covariates.allSatisfy { $0.values[row].number != nil }
            } }
            var observations = column.numbers
            if !covariates.isEmpty {
                observations = try adjusted(column, in: included, covariates: covariates, cancellation: cancellation)
            }
            for (index, rows) in included.enumerated() {
                if index.isMultiple(of: 256) { try cancellation() }
                let representative = combinations[index][0]
                let sample = rows.compactMap { observations[$0] }
                counts[representative] = .number(Double(sample.count))
                deviations[representative] = try statistics(sample).sd
            }
            return Values(deviations: deviations, counts: counts, means: [], usedRows: used)
        }
    }

    private static func adjusted(_ response: Column, in groups: [[Int]], covariates: [Column],
                                 cancellation: () throws -> Void) throws -> [Double?] {
        let active = groups.filter { $0.count > 1 }
        let rows = active.flatMap { $0 }
        let fit = try withinGroupFit(response, in: active, covariates: covariates, cancellation: cancellation)
        var output = response.numbers
        for row in fit.observations { output[rows[row.row - 1]] = row.residual }
        return output
    }

    static func groups(by design: [Column], rowCount: Int, cancellation: () throws -> Void) throws -> [[Int]] {
        var groups: [[Cell]: [Int]] = [:]
        for row in 0..<rowCount {
            if row.isMultiple(of: 256) { try cancellation() }
            let settings = design.map { $0.values[row] }
            if !settings.contains(.missing) { groups[settings, default: []].append(row) }
        }
        return groups.values.sorted { $0[0] < $1[0] }
    }

    static func withinGroupFit(_ response: Column, in groups: [[Int]], covariates: [Column],
                               cancellation: () throws -> Void) throws -> LinearRegressionResult {
        guard groups.reduce(0, { $0 + $1.count - 1 }) > covariates.count else {
            throw SigmaError.invalid("Недостаточно полных повторных опытов для поправки на ковариаты.")
        }
        let centered = try ([response] + covariates).map { source in
            var column = source
            column.storedRowCount = nil
            column.values = try groups.flatMap { group -> [Cell] in
                try cancellation()
                let values = group.compactMap { source.values[$0].number }
                let mean = try Statistics.center(values)
                return values.map { .number($0 - mean) }
            }
            return column
        }
        // The factor-setting and block means are nuisance intercepts. Estimate slopes from within-group contrasts.
        return try LinearRegression.fit(response: centered[0], predictors: Array(centered.dropFirst()),
                                        includeConstant: false, cancellation: cancellation)
    }
}
