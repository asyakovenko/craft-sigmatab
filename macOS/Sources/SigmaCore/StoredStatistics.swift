import Foundation

enum StoredStatistics {
    static let metrics = ["N","NMISS","COUNT","CUMN","PERCENT","CUMPERCENT","MEAN","SEMEAN","STDEV","VARIANCE",
                          "CVARIATION","MEDIAN","TRMEAN","SUMS","MIN","MAX","RANGE","SSQ","SKEWNESS","KURTOSIS","MSSD","Q1","Q3","IQR"]
    static let groupOutputs = ["GVALUES","GLABELS","GIDS"]
    private static let counts = Set(metrics.prefix(6))

    static func columns(sources: [Column], groups: [Column], requests: [String], includeMissing: Bool,
                        omitEmpty: Bool, expand: Bool, cancellation: () throws -> Void) throws -> [Column] {
        guard !requests.isEmpty, !sources.isEmpty || !groups.isEmpty else { throw SigmaError.invalid("Для STATS нужны данные и выходные столбцы.") }
        if requests.contains(where: { !counts.contains($0) && !groupOutputs.contains($0) }) {
            guard !sources.isEmpty, sources.allSatisfy({ $0.kind == .numeric }) else { throw SigmaError.invalid("Выберите числовые переменные.") }
        }
        let width = requests.reduce(0) { $0 + (groupOutputs.contains($1) ? groups.count : max(1, sources.count)) }
        guard (1...2048).contains(width) else { throw Statistics.rangeError }
        let limit = WorkbookReading.maxCells / width
        let groupLengths = groups.map(\.dataRowCount), sourceLengths = sources.map(\.dataRowCount)
        let rowCount = (groupLengths + sourceLengths).max() ?? 0
        guard !expand || rowCount <= limit else { throw Statistics.rangeError }
        var members: [[Cell]: [Int]] = [:]
        var observed = groups.map { _ in Set<Cell>() }, firstIDs = groups.map { _ in [Cell: Int]() }
        for i in 0..<rowCount {
            if i.isMultiple(of: 1024) { try cancellation() }
            let key = groups.indices.map { i < groupLengths[$0] ? groups[$0].values[i] : .missing }
            if !includeMissing && key.contains(.missing) { continue }
            members[key, default: []].append(i)
            for (j, level) in key.enumerated() where observed[j].insert(level).inserted {
                firstIDs[j][level] = firstIDs[j].count + 1
            }
        }
        let levels = groups.indices.map { HeatmapAnalysis.orderedLevels(observed[$0], in: groups[$0]) }
        let ranks = levels.map { Dictionary(uniqueKeysWithValues: zip($0, $0.indices)) }
        let keys: [[Cell]]
        if omitEmpty {
            keys = members.keys.sorted { left, right in
                guard let i = left.indices.first(where: { left[$0] != right[$0] }) else { return false }
                return ranks[i][left[i]]! < ranks[i][right[i]]!
            }
        } else {
            var product: [[Cell]] = [[]]
            for values in levels {
                guard values.isEmpty || product.count <= limit / values.count else { throw Statistics.rangeError }
                product = product.flatMap { key in values.map { key + [$0] } }
            }
            keys = product
        }
        guard keys.count <= limit else { throw Statistics.rangeError }
        var output: [Column] = []
        for key in requests {
            let isGroup = groupOutputs.contains(key)
            for j in 0..<(isGroup ? groups.count : max(1, sources.count)) {
                try cancellation()
                let source = isGroup || sources.isEmpty ? nil : sources[j]
                let length = source == nil ? 0 : sourceLengths[j]
                var values: [Cell] = [], cumulative = 0
                let percent = key == "PERCENT" || key == "CUMPERCENT"
                let denominator = percent ? members.values.reduce(0) { total, rows in
                    guard let source else { return total + rows.count }
                    return total + rows.filter { $0 < length && source.values[$0] != .missing }.count
                } : 0
                for group in keys {
                    try cancellation()
                    let cell: Cell
                    if isGroup {
                        let level = group[j]
                        switch key {
                        case "GLABELS": cell = level == .missing ? .missing : .text(groups[j].displayText(for: level))
                        case "GIDS":
                            let id = groups[j].kind == .text ? firstIDs[j][level]! : ranks[j][level]! + 1
                            cell = .number(Double(id))
                        default: cell = level
                        }
                    } else {
                        let rows = members[group] ?? []
                        let sample = source.map { column in rows.filter { $0 < length }.map { column.values[$0] } }
                        if key == "MODE" || key == "MODECOUNT" {
                            values.append(mode(sample?.compactMap(\.number) ?? [], countsOnly: key == "MODECOUNT"))
                            continue
                        }
                        let n = sample?.filter { $0 != .missing }.count ?? rows.count
                        cumulative += n
                        let result: Double?
                        switch key {
                        case "N": result = Double(n)
                        case "NMISS": result = Double((sample?.count ?? rows.count) - n)
                        case "COUNT": result = Double(sample?.count ?? rows.count)
                        case "CUMN": result = Double(cumulative)
                        case "PERCENT","CUMPERCENT":
                            result = denominator == 0 ? nil : 100 * Double(key == "PERCENT" ? n : cumulative) / Double(denominator)
                        default: result = try statistic(key, sample?.compactMap(\.number) ?? [])
                        }
                        if let result, !result.isFinite { throw Statistics.rangeError }
                        cell = result.map(Cell.number) ?? .missing
                    }
                    values.append(cell)
                }
                if expand {
                    var expanded = Array(repeating: Cell.missing, count: rowCount)
                    for (i, group) in keys.enumerated() {
                        for row in members[group] ?? [] { expanded[row] = values[i] }
                    }
                    values = expanded
                }
                let kind: Column.Kind = key == "GVALUES" ? groups[j].kind : (["GLABELS", "MODE"].contains(key) ? .text : .numeric)
                var column = Column(id: "", name: key, kind: kind, values: values)
                if key == "GVALUES" { column.dateDisplay = groups[j].dateDisplay }
                output.append(column)
            }
        }
        return output
    }

    private static func mode(_ values: [Double], countsOnly: Bool) -> Cell {
        var counts: [Double: Int] = [:]
        for value in values { counts[value, default: 0] += 1 }
        guard let largest = counts.values.max(), largest > 1 else { return .missing }
        if countsOnly { return .number(Double(largest)) }
        let modes = counts.keys.filter { counts[$0] == largest }.sorted().prefix(4)
        return .text(modes.map { Cell.number($0).text }.joined(separator: ", "))
    }

    private static func statistic(_ key: String, _ values: [Double]) throws -> Double? {
        guard !values.isEmpty else { return nil }
        switch key {
        case "MEAN": return try Statistics.sampleCenter(values).mean
        case "SUMS": return Statistics.compensatedSum(values)
        case "MIN": return values.min()
        case "MAX": return values.max()
        case "RANGE": return values.max()! - values.min()!
        case "SSQ": return values.reduce(0) { $0 + $1 * $1 }
        case "MSSD":
            guard values.count > 1 else { return nil }
            return zip(values, values.dropFirst()).reduce(0) { $0 + pow($1.1 - $1.0, 2) } / (2 * Double(values.count - 1))
        default: break
        }
        let sorted = values.sorted()
        if key == "Q1" { return Statistics.empiricalPercentile(0.25, in: sorted) }
        if key == "Q3" { return Statistics.empiricalPercentile(0.75, in: sorted) }
        if key == "IQR" { return Statistics.empiricalPercentile(0.75, in: sorted) - Statistics.empiricalPercentile(0.25, in: sorted) }
        if key == "MEDIAN" { return sorted[(sorted.count-1)/2] / 2 + sorted[sorted.count/2] / 2 }
        if key == "TRMEAN" {
            let trim = Int((Double(sorted.count) * 0.05).rounded())
            return try Statistics.sampleCenter(Array(sorted[trim..<(sorted.count - trim)])).mean
        }
        guard sorted.count > 1 else { return nil }
        if key == "VARIANCE" { return try Statistics.reportedVariance(sorted) }
        let stats = try DistributionIdentification.describe(sorted, missing: 0)
        switch key {
        case "SEMEAN": return stats.sigma / sqrt(Double(sorted.count))
        case "STDEV": return stats.sigma
        case "CVARIATION": return stats.mean == 0 ? nil : 100 * stats.sigma / stats.mean
        case "SKEWNESS": return stats.skewness
        case "KURTOSIS": return stats.kurtosis
        default: throw SigmaError.invalid("Неизвестный показатель " + key)
        }
    }
}
