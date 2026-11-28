import Foundation

public struct ClusterPartition: Codable, Equatable, Sendable {
    public struct Group: Codable, Equatable, Identifiable, Sendable {
        public let id: Int
        public let members: [Int]
        public let centroid: [Double]?
        public let sumOfSquares: Double?
        public let averageDistance: Double?
        public let maximumDistance: Double?
    }

    public let variables: [String]
    public let labels: [String]
    public let clusters: [Group]
    public let membership: [Int]
    public let grandCentroid: [Double]?
    let coordinates: [[Double]]?

    public var canStoreCentroidDistances: Bool {
        coordinates != nil && !clusters.isEmpty && labels.count <= WorkbookReading.maxCells / clusters.count
    }

    public func membershipColumn() -> Column {
        Column(id: "Кластер", name: "Кластер", kind: .numeric, values: membership.map { .number(Double($0)) })
    }

    public func centroidDistanceColumns() -> [Column] {
        guard canStoreCentroidDistances, let coordinates else { return [] }
        return clusters.compactMap { group in
            guard let center = group.centroid else { return nil }
            let name = "До кластера \(group.id)"
            return Column(id: name, name: name, kind: .numeric,
                          values: coordinates.map { .number(Self.separation($0, center)) })
        }
    }

    public func centroidDistance(_ left: Group, _ right: Group) -> Double? {
        guard let a = left.centroid, let b = right.centroid else { return nil }
        return Self.separation(a, b)
    }

    func validate() throws {
        let n = labels.count, width = variables.count
        guard n >= 2, width >= 2, membership.count == n, !clusters.isEmpty,
              coordinates.map({ n <= WorkbookReading.maxCells / width && $0.count == n && $0.allSatisfy { $0.count == width } }) ?? true,
              grandCentroid?.count == (coordinates == nil ? nil : width),
              clusters.enumerated().allSatisfy({ index, cluster in
                  cluster.id == index + 1 && !cluster.members.isEmpty
                      && cluster.centroid?.count == grandCentroid?.count
                      && cluster.members.allSatisfy { labels.indices.contains($0) && membership[$0] == cluster.id }
              }),
              Set(clusters.flatMap(\.members)).count == n, clusters.reduce(0, { $0 + $1.members.count }) == n else {
            throw SigmaError.invalid("Повреждены сохранённые результаты кластеризации.")
        }
    }

    static func summarize(_ groups: [[Int]], variables: [String], labels: [String], points: [[Double]]?,
                          standardized: Bool, cancellation: () throws -> Void) throws -> Self {
        var membership = Array(repeating: 0, count: labels.count)
        let clusters = try groups.enumerated().map { index, members in
            try cancellation()
            let id = index + 1
            for member in members { membership[member] = id }
            guard let points else {
                return Group(id: id, members: members, centroid: nil, sumOfSquares: nil,
                             averageDistance: nil, maximumDistance: nil)
            }
            let center = try centroid(members, points: points)
            let lengths = members.map { separation(points[$0], center) }
            let sum = lengths.reduce(0) { $0 + $1 * $1 }
            let average = lengths.reduce(0) { $0 + $1 / Double(lengths.count) }
            guard sum.isFinite, average.isFinite else { throw Statistics.rangeError }
            return Group(id: id, members: members, centroid: center, sumOfSquares: sum,
                         averageDistance: average, maximumDistance: lengths.max())
        }
        let grand = try points.map { observations in
            if standardized { return Array(repeating: 0.0, count: variables.count) }
            return try centroid(Array(labels.indices), points: observations)
        }
        return Self(variables: variables, labels: labels, clusters: clusters, membership: membership,
                    grandCentroid: grand, coordinates: points)
    }

    static func numericColumns(_ columns: [Column], cancellation: () throws -> Void) throws -> [[Double]] {
        let width = columns.count
        guard width >= 2, Set(columns.map(\.id)).count == width, columns.allSatisfy({ $0.kind == .numeric }) else {
            throw SigmaError.invalid("Выберите хотя бы два разных числовых столбца.")
        }
        let rows = columns[0].dataRowCount
        guard rows >= 2, rows <= WorkbookReading.maxCells / width, columns.allSatisfy({ $0.dataRowCount == rows }) else {
            throw SigmaError.invalid("Проверьте размер данных и одинаковую длину столбцов наблюдений.")
        }
        return try columns.map { column in
            try cancellation()
            return try column.sampleNumbers.map { cell in
                guard let value = cell, value.isFinite else {
                    throw SigmaError.invalid("В столбце «\(column.name)» есть пропущенное или нечисловое значение.")
                }
                return value
            }
        }
    }

    static func unitScale(_ values: [Double], norm: Double) throws -> [Double] {
        let center = try Statistics.center(values)
        let centered = values.map { $0 - center }
        guard let maximum = centered.map(abs).max(), maximum.isFinite, maximum > 0 else {
            throw SigmaError.invalid("Для этого расчёта нужна ненулевая дисперсия каждой переменной.")
        }
        let scaled = centered.map { $0 / maximum }
        let length = sqrt(scaled.reduce(0) { $0 + $1 * $1 }) / norm
        return scaled.map { $0 / length }
    }

    static func centroid(_ members: [Int], points: [[Double]]) throws -> [Double] {
        try points[0].indices.map { column in try Statistics.center(members.map { points[$0][column] }) }
    }

    static func separation(_ a: [Double], _ b: [Double]) -> Double {
        zip(a, b).reduce(0.0) { hypot($0, $1.0 - $1.1) }
    }
}
