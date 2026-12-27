import Foundation

public struct ClusterPartition: Codable, Equatable, Sendable {
    public struct Group: Codable, Equatable, Identifiable, Sendable {
        public let id: Int
        public let members: [Int]
        public let centroid: [Double]?
        public let sumOfSquares: Double?
        public let averageDistance: Double?
        public let maximumDistance: Double?
        // The visible centroid is rounded. Retain the low part for saved distances.
        var centroidResidual: [Double]?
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
        guard canStoreCentroidDistances, let coordinates,
              coordinates.allSatisfy({ $0.count == variables.count }) else { return [] }
        return clusters.compactMap { group in
            guard let center = group.centroid, center.count == variables.count,
                  group.centroidResidual?.count ?? center.count == center.count else { return nil }
            let name = "До кластера \(group.id)"
            return Column(id: name, name: name, kind: .numeric,
                          values: coordinates.map { .number(Self.separation($0, center, right: group.centroidResidual)) })
        }
    }

    public func centroidDistance(_ left: Group, _ right: Group) -> Double? {
        guard let a = left.centroid, let b = right.centroid, a.count == b.count,
              left.centroidResidual?.count ?? a.count == a.count,
              right.centroidResidual?.count ?? b.count == b.count else { return nil }
        return Self.separation(a, b, left: left.centroidResidual, right: right.centroidResidual)
    }

    func validate() throws {
        let n = labels.count, width = variables.count
        guard n >= 2, width >= 2, membership.count == n, !clusters.isEmpty,
              coordinates.map({ n <= WorkbookReading.maxCells / width && $0.count == n && $0.allSatisfy { $0.count == width } }) ?? true,
              grandCentroid?.count == (coordinates == nil ? nil : width),
              clusters.enumerated().allSatisfy({ index, cluster in
                  cluster.id == index + 1 && !cluster.members.isEmpty
                      && cluster.centroid?.count == grandCentroid?.count
                      && (cluster.centroidResidual.map { residual in
                          guard let center = cluster.centroid, residual.count == width else { return false }
                          return zip(center, residual).allSatisfy { $1.isFinite && abs($1) <= $0.ulp }
                      } ?? true)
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
            let parts = try points[0].indices.map { column in
                try Statistics.sampleCenter(members.map { points[$0][column] })
            }
            let center = parts.map(\.mean)
            let residual = parts.contains { $0.residual != 0 } ? parts.map(\.residual) : nil
            let lengths = members.map { separation(points[$0], center, right: residual) }
            let sum = lengths.reduce(0) { $0 + $1 * $1 }
            let average = lengths.reduce(0) { $0 + $1 / Double(lengths.count) }
            guard sum.isFinite, average.isFinite else { throw Statistics.rangeError }
            return Group(id: id, members: members, centroid: center, sumOfSquares: sum,
                         averageDistance: average, maximumDistance: lengths.max(), centroidResidual: residual)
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
        let scaled = try CorrelationAnalysis.centered(values)
        let length = sqrt(LinearRegression.dot(scaled, scaled)) / norm
        guard length > 0, length.isFinite else {
            throw SigmaError.invalid("Для этого расчёта нужна ненулевая дисперсия каждой переменной.")
        }
        return scaled.map { $0 / length }
    }

    static func centroid(_ members: [Int], points: [[Double]]) throws -> [Double] {
        try points[0].indices.map { column in try Statistics.sampleCenter(members.map { points[$0][column] }).mean }
    }

    static func separation(_ a: [Double], _ b: [Double], left: [Double]? = nil, right: [Double]? = nil) -> Double {
        if left == nil && right == nil { return zip(a, b).reduce(0.0) { hypot($0, $1.0 - $1.1) } }
        return a.indices.reduce(0.0) { distance, i in
            hypot(distance, (a[i] - b[i]) + ((left?[i] ?? 0) - (right?[i] ?? 0)))
        }
    }
}

extension ClusterPartition {
    func checkExportSize(centers: Bool, extraCells: Int) throws {
        let count = clusters.count, width = variables.count
        let cells = extraCells + 5 * count + 2 * labels.count
        let extra = centers ? (count + 1) * (width + 1) + count * (count + 1) : 0
        guard cells + extra <= WorkbookReading.maxCells, !centers || max(width, count) < 2_048 else {
            throw Statistics.rangeError
        }
    }

    func exportTables(centers: Bool, label: String) -> [MinitabProjectTable] {
        let summary = MinitabProjectTable(section: nil, title: "Итоговое разбиение",
            headers: ["Кластер", "Наблюдений", "Сумма квадратов", "Среднее расстояние", "Макс. расстояние"],
            rows: clusters.map { group in
                [.number(Double(group.id)), .number(Double(group.members.count)),
                 group.sumOfSquares.map(Cell.number) ?? .missing, group.averageDistance.map(Cell.number) ?? .missing,
                 group.maximumDistance.map(Cell.number) ?? .missing]
            })
        let members = MinitabProjectTable(section: nil, title: "Состав кластеров",
            headers: [label, "Кластер"],
            rows: zip(labels, membership).map { [.text($0), .number(Double($1))] })
        var tables = [summary, members]
        guard centers, let grand = grandCentroid else { return tables }
        var centerRows = clusters.map { group in
            [Cell.text("Кластер \(group.id)")] + (group.centroid ?? []).map(Cell.number)
        }
        centerRows.append([.text("Общий")] + grand.map(Cell.number))
        tables.append(.init(section: nil, title: "Центроиды", headers: ["Центроид"] + variables, rows: centerRows))
        let distances = clusters.map { left in
            [Cell.number(Double(left.id))] + clusters.map { right in
                centroidDistance(left, right).map(Cell.number) ?? .missing
            }
        }
        tables.append(.init(section: nil, title: "Расстояния между центроидами",
                            headers: ["Кластер"] + clusters.map { String($0.id) }, rows: distances))
        return tables
    }
}
