import Foundation

public enum KMeans {
    public enum InitialPartition: Sendable {
        case count(Int)
        case column(Column)
    }

    public struct Result: Codable, Equatable, Sendable {
        public let partition: ClusterPartition
        public let standardized: Bool
        public let initialColumn: String?
        public let passes: Int
        public let detail: Int

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: "Кластеризация K-средних", worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: partition.variables, metrics: [], kMeans: self)
        }

        func exportTables() throws -> [MinitabProjectTable] {
            try validate()
            try partition.checkExportSize(centers: detail == 2, extraCells: 4)
            let start = initialColumn ?? "Первые строки (\(partition.clusters.count))"
            let settings = MinitabProjectTable(section: nil, title: "Условия анализа",
                headers: ["Переменные", "Начальное разбиение", "Стандартизация", "Проходов"],
                rows: [[.text(partition.variables.joined(separator: " · ")), .text(start),
                        .text(standardized ? "Да" : "Нет"), .number(Double(passes))]])
            return [settings] + partition.exportTables(centers: detail == 2, label: "Наблюдение")
        }

        func validate() throws {
            try partition.validate()
            guard partition.grandCentroid != nil, passes >= 1, (0...2).contains(detail) else {
                throw SigmaError.invalid("Повреждены сохранённые результаты K-средних.")
            }
        }
    }

    public static func fit(_ columns: [Column], initial: InitialPartition, standardized: Bool = false, detail: Int = 2,
                           cancellation: () throws -> Void = {}) throws -> Result {
        guard (0...2).contains(detail) else { throw SigmaError.invalid("Допустимые уровни вывода KMEANS — от 0 до 2.") }
        let values = try ClusterPartition.numericColumns(columns, cancellation: cancellation)
        let n = values[0].count
        let sampleScale = sqrt(Double(n - 1))
        let transformed = standardized ? try values.map { try ClusterPartition.unitScale($0, norm: sampleScale) } : values
        // Keep small separations representable during sequential center updates.
        // Within a factor of two, subtraction of the origin is exact.
        let origins = transformed.map { column -> Double in
            let first = column[0]
            guard !standardized, first != 0,
                  column.allSatisfy({ abs($0 - first) <= abs(first) / 2 }) else { return 0 }
            return first
        }
        var points = (0..<n).map { row in transformed.indices.map { transformed[$0][row] - origins[$0] } }

        let initialColumn: String?
        let count: Int
        var membership: [Int]
        switch initial {
        case .count(let groups):
            guard (1...n).contains(groups) else { throw SigmaError.invalid("Число кластеров должно быть от 1 до \(n).") }
            count = groups
            initialColumn = nil
            membership = points.indices.map { $0 < count ? $0 : -1 }
        case .column(let column):
            let codes = column.sampleNumbers
            guard column.kind == .numeric, codes.count == n else {
                throw SigmaError.invalid("Столбец начального разбиения должен быть числовым и иметь ту же длину, что и данные.")
            }
            membership = try codes.map { value in
                guard let value, let code = Int(exactly: value), (0...n).contains(code) else {
                    throw SigmaError.invalid("Начальное разбиение должно содержать целые неотрицательные коды без пропусков.")
                }
                return code - 1
            }
            guard let last = membership.max(), last >= 0 else {
                throw SigmaError.invalid("Укажите хотя бы один положительный код начального кластера.")
            }
            count = last + 1
            initialColumn = column.name
        }

        var groups = members(of: membership, count: count)
        guard groups.allSatisfy({ !$0.isEmpty }) else {
            throw SigmaError.invalid("Коды начальных кластеров должны образовывать последовательность от 1 без пропусков.")
        }
        var sizes = groups.map(\.count)
        var centers = try groups.map { try ClusterPartition.centroid($0, points: points) }
        var passes = 0
        var changed: Bool
        repeat {
            try cancellation()
            changed = false
            passes += 1
            for row in points.indices {
                if row.isMultiple(of: 128) { try cancellation() }
                let source = membership[row]
                if source >= 0, sizes[source] == 1 { continue }

                let point = points[row]
                var destination = max(0, source)
                var distance = ClusterPartition.separation(point, centers[destination])
                for candidate in centers.indices where candidate != source {
                    if candidate.isMultiple(of: 1024) { try cancellation() }
                    let other = ClusterPartition.separation(point, centers[candidate])
                    // Keep the existing group on a numerical tie so rounding
                    // around a shared boundary cannot trigger repeated moves.
                    if other.nextUp < distance {
                        destination = candidate
                        distance = other
                    }
                }
                guard distance.isFinite else { throw Statistics.rangeError }
                guard destination != source else { continue }
                membership[row] = destination
                sizes[destination] += 1
                try update(&centers[destination], for: point, weight: 1 / Double(sizes[destination]))
                if source >= 0 {
                    sizes[source] -= 1
                    if sizes[source] == 1, let remaining = membership.firstIndex(of: source) {
                        centers[source] = points[remaining]
                    } else {
                        try update(&centers[source], for: point, weight: -1 / Double(sizes[source]))
                    }
                }
                changed = true
            }
            groups = members(of: membership, count: count)
            if changed { centers = try groups.map { try ClusterPartition.centroid($0, points: points) } }
        } while changed

        for index in origins.indices where origins[index] != 0 {
            for row in points.indices { points[row][index] = values[index][row] }
        }
        let summary = try ClusterPartition.summarize(groups, variables: columns.map(\.name),
                                                     labels: (1...n).map(String.init), points: points,
                                                     standardized: standardized, cancellation: cancellation)
        return Result(partition: summary, standardized: standardized, initialColumn: initialColumn,
                      passes: passes, detail: detail)
    }

    private static func members(of membership: [Int], count: Int) -> [[Int]] {
        var groups = Array(repeating: [Int](), count: count)
        for (row, group) in membership.enumerated() where group >= 0 { groups[group].append(row) }
        return groups
    }

    private static func update(_ center: inout [Double], for point: [Double], weight: Double) throws {
        for index in center.indices {
            center[index] += (point[index] - center[index]) * weight
            guard center[index].isFinite else { throw Statistics.rangeError }
        }
    }
}
