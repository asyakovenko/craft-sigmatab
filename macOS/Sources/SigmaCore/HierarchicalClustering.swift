import Foundation

public enum HierarchicalClustering {
    public enum Mode: String, CaseIterable, Codable, Sendable {
        case observations = "Кластеризация наблюдений"
        case variables = "Кластеризация переменных"

        public var distances: [Distance] {
            switch self {
            case .observations: [.euclidean, .squaredEuclidean, .pearson, .squaredPearson, .manhattan]
            case .variables: [.correlation, .absoluteCorrelation]
            }
        }
    }

    public enum Linkage: String, CaseIterable, Codable, Sendable {
        case single = "Одиночная связь"
        case average = "Средняя связь"
        case complete = "Полная связь"
        case mcquitty = "Маккуитти"
        case centroid = "Центроидная связь"
        case median = "Медианная связь"
        case ward = "Метод Уорда"

        func distance(_ a: Double, _ b: Double, merging: Double, left: Int, right: Int, other: Int) -> Double {
            let total = Double(left + right)
            let leftWeight = Double(left) / total, rightWeight = Double(right) / total
            switch self {
            case .single: return min(a, b)
            case .complete: return max(a, b)
            case .average: return leftWeight * a + rightWeight * b
            case .mcquitty: return a / 2 + b / 2
            case .centroid: return leftWeight * a + rightWeight * b - leftWeight * rightWeight * merging
            case .median: return a / 2 + b / 2 - merging / 4
            case .ward:
                let denominator = Double(left + right + other)
                return Double(left + other) / denominator * a
                    + Double(right + other) / denominator * b - Double(other) / denominator * merging
            }
        }
    }

    public enum Distance: String, CaseIterable, Codable, Sendable {
        case euclidean = "Евклидово"
        case squaredEuclidean = "Квадрат евклидова"
        case pearson = "Пирсона"
        case squaredPearson = "Квадрат расстояния Пирсона"
        case manhattan = "Манхэттенское"
        case correlation = "Корреляционное"
        case absoluteCorrelation = "По модулю корреляции"
    }

    public enum Partition: Codable, Equatable, Sendable {
        case all
        case count(Int)
        case similarity(Double)
    }

    public enum Axis: String, CaseIterable, Codable, Sendable {
        case similarity = "Сходство"
        case distance = "Расстояние"
    }

    public struct Display: Codable, Equatable, Sendable {
        public var dendrogram = true
        public var axis: Axis = .similarity
        public var title: String?
        public var perPage: Int?
        public var detail = 2

        public init() {}
    }

    public struct Merge: Codable, Equatable, Identifiable, Sendable {
        public let id: Int
        public let leftNode: Int
        public let rightNode: Int
        public let leftCluster: Int
        public let rightCluster: Int
        public let size: Int
        public let distance: Double
        public let similarity: Double
    }

    public typealias Cluster = ClusterPartition.Group

    public struct Result: Codable, Equatable, Sendable {
        public let mode: Mode
        public let linkage: Linkage
        public let metric: Distance?
        public let standardized: Bool
        public let variables: [String]
        public let labels: [String]
        public let display: Display
        public let maximumDistance: Double
        public let merges: [Merge]
        public let clusters: [Cluster]
        public let membership: [Int]
        public let cutDistance: Double?
        public let grandCentroid: [Double]?
        private let coordinates: [[Double]]?
        private let distances: [Double]

        fileprivate init(mode: Mode, linkage: Linkage, metric: Distance?, standardized: Bool,
                         variables: [String], labels: [String], display: Display, maximumDistance: Double,
                         merges: [Merge], clusters: [Cluster], membership: [Int], cutDistance: Double?,
                         grandCentroid: [Double]?, coordinates: [[Double]]?, distances: [Double]) {
            self.mode = mode
            self.linkage = linkage
            self.metric = metric
            self.standardized = standardized
            self.variables = variables
            self.labels = labels
            self.display = display
            self.maximumDistance = maximumDistance
            self.merges = merges
            self.clusters = clusters
            self.membership = membership
            self.cutDistance = cutDistance
            self.grandCentroid = grandCentroid
            self.coordinates = coordinates
            self.distances = distances
        }

        public func similarity(at distance: Double) -> Double {
            HierarchicalClustering.similarity(distance, scale: maximumDistance)
        }

        public var finalPartition: ClusterPartition {
            ClusterPartition(variables: variables, labels: labels, clusters: clusters, membership: membership,
                             grandCentroid: grandCentroid, coordinates: coordinates)
        }

        public func membershipColumn() -> Column { finalPartition.membershipColumn() }

        public func distanceColumns() -> [Column] {
            labels.indices.map { j in
                Column(id: "D\(j + 1)", name: "D\(j + 1)", kind: .numeric,
                       values: labels.indices.map { i in .number(i == j ? 0 : distances[offset(i, j)]) })
            }
        }

        public func centroidDistanceColumns() -> [Column] { finalPartition.centroidDistanceColumns() }

        public func centroidDistance(_ left: Cluster, _ right: Cluster) -> Double? {
            finalPartition.centroidDistance(left, right)
        }

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: mode.rawValue, worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: variables, metrics: [], clustering: self)
        }

        func validate() throws {
            let n = labels.count
            guard n >= 2, n <= WorkbookReading.maxCells / n, merges.count == n - 1,
                  distances.count == n * (n - 1) / 2, display.perPage.map({ $0 > 0 }) ?? true else {
                throw SigmaError.invalid("Повреждены сохранённые результаты кластеризации.")
            }
            try finalPartition.validate()
            var roots = Set(labels.indices)
            for (index, merge) in merges.enumerated() {
                let id = n + index
                guard merge.id == id, roots.remove(merge.leftNode) != nil, roots.remove(merge.rightNode) != nil else {
                    throw SigmaError.invalid("Повреждена последовательность узлов дендрограммы.")
                }
                roots.insert(id)
            }
        }
    }

    public static func fit(_ columns: [Column], mode: Mode, linkage: Linkage = .single, metric: Distance? = nil,
                           standardized: Bool = false, partition: Partition = .all, caseLabels: Column? = nil,
                           display: Display = Display(), cancellation: () throws -> Void = {}) throws -> Result {
        let metric = metric ?? (mode == .observations ? .euclidean : .correlation)
        guard mode.distances.contains(metric), mode == .observations || !standardized else {
            throw SigmaError.invalid("Выберите подходящую метрику кластеризации.")
        }
        let rows = columns.first?.dataRowCount ?? 0
        let n = mode == .observations ? rows : columns.count
        try checkSize(n, display)
        let ordinary = try ClusterPartition.numericColumns(columns, cancellation: cancellation)
        let names = columns.map(\.name)
        if mode == .variables {
            guard caseLabels == nil else { throw SigmaError.invalid("Метки строк применяются к кластеризации наблюдений.") }
            let unit = try ordinary.map { try ClusterPartition.unitScale($0, norm: 1) }
            let distances = try pairs(n, cancellation: cancellation) { i, j in
                let product = zip(unit[i], unit[j]).reduce(0.0) { $0 + $1.0 * $1.1 }
                let correlation = min(1, max(-1, product))
                return 1 - (metric == .absoluteCorrelation ? abs(correlation) : correlation)
            }
            return try build(mode: mode, linkage: linkage, metric: metric, standardized: false, partition: partition,
                             variables: names, labels: names, points: nil, distances: distances,
                             similarityScale: metric == .absoluteCorrelation ? 1 : 2, display: display, cancellation: cancellation)
        }

        let labels = try labelsForRows(n, caseLabels)
        let sampleScale = sqrt(Double(rows - 1))
        let usePearson = metric == .pearson || metric == .squaredPearson
        let scaled = standardized || usePearson ? try ordinary.map { try ClusterPartition.unitScale($0, norm: sampleScale) } : ordinary
        let metricPoints = (0..<rows).map { row in scaled.map { $0[row] } }
        let points = usePearson && !standardized ? (0..<rows).map { row in ordinary.map { $0[row] } } : metricPoints
        let distances = try pairs(n, cancellation: cancellation) { i, j in
            if metric == .manhattan {
                return zip(metricPoints[i], metricPoints[j]).reduce(0.0) { $0 + abs($1.0 - $1.1) }
            }
            let length = ClusterPartition.separation(metricPoints[i], metricPoints[j])
            return metric == .squaredEuclidean || metric == .squaredPearson ? length * length : length
        }
        return try build(mode: mode, linkage: linkage, metric: metric, standardized: standardized, partition: partition,
                         variables: names, labels: labels, points: points, distances: distances,
                         similarityScale: distances.max() ?? 0, display: display, cancellation: cancellation)
    }

    public static func fitMatrix(_ columns: [Column], mode: Mode, linkage: Linkage = .single,
                                 partition: Partition = .all, caseLabels: Column? = nil, display: Display = Display(),
                                 cancellation: () throws -> Void = {}) throws -> Result {
        let n = columns.count
        try checkSize(n, display)
        guard columns.allSatisfy({ $0.kind == .numeric && $0.dataRowCount == n }) else {
            throw SigmaError.invalid("Матрица расстояний должна быть квадратной и числовой.")
        }
        let values = columns.map(\.sampleNumbers)
        for i in 0..<n {
            guard values[i][i] == 0 else { throw SigmaError.invalid("На диагонали матрицы расстояний должны быть нули.") }
        }
        let distances = try pairs(n, cancellation: cancellation) { i, j in
            guard let distance = values[i][j], distance >= 0, distance == values[j][i] else {
                throw SigmaError.invalid("Матрица расстояний должна быть симметричной, неотрицательной и без пропусков.")
            }
            return distance
        }
        let labels = mode == .observations ? try labelsForRows(n, caseLabels) : columns.map(\.name)
        return try build(mode: mode, linkage: linkage, metric: nil, standardized: false, partition: partition,
                         variables: columns.map(\.name), labels: labels, points: nil, distances: distances,
                         similarityScale: distances.max() ?? 0, display: display, cancellation: cancellation)
    }

    private static func build(mode: Mode, linkage: Linkage, metric: Distance?, standardized: Bool,
                              partition: Partition, variables: [String], labels: [String], points: [[Double]]?,
                              distances: [Double], similarityScale: Double, display: Display,
                              cancellation: () throws -> Void) throws -> Result {
        let n = labels.count
        if case .count(let count) = partition, !(1...n).contains(count) {
            throw SigmaError.invalid("Число кластеров должно быть от 1 до \(n).")
        }
        if case .similarity(let limit) = partition, !limit.isFinite || limit > 100 {
            throw SigmaError.invalid("Уровень сходства должен быть конечным числом и не превышать 100.")
        }
        var active = Array(0..<n)
        var matrix = distances
        var sizes = Array(repeating: 1, count: n)
        var nodes = active
        var merges: [Merge] = []
        merges.reserveCapacity(n - 1)
        while active.count > 1 {
            try cancellation()
            var best = Double.infinity, left = 0, right = 0
            for i in 1..<active.count {
                let row = active[i]
                let base = row * (row - 1) / 2
                for j in 0..<i {
                    let value = matrix[base + active[j]]
                    if value < best {
                        best = value
                        left = active[j]
                        right = row
                    }
                }
            }
            guard best.isFinite else { throw Statistics.rangeError }
            let node = n + merges.count
            merges.append(Merge(id: node, leftNode: nodes[left], rightNode: nodes[right], leftCluster: left + 1,
                                rightCluster: right + 1, size: sizes[left] + sizes[right], distance: best,
                                similarity: similarity(best, scale: similarityScale)))
            for other in active where other != left && other != right {
                let a = offset(left, other), b = offset(right, other)
                let next = linkage.distance(matrix[a], matrix[b], merging: best, left: sizes[left], right: sizes[right], other: sizes[other])
                guard next.isFinite else { throw Statistics.rangeError }
                matrix[a] = max(0, next)
            }
            nodes[left] = node
            sizes[left] += sizes[right]
            active.removeAll { $0 == right }
        }

        let included: Int
        let cut: Double?
        switch partition {
        case .all:
            included = merges.count
            cut = nil
        case .count(let count):
            included = n - count
            let before = merges.prefix(included).map(\.distance).max() ?? 0
            let after = merges.dropFirst(included).map(\.distance).min()
            cut = after.flatMap { before < $0 ? before / 2 + $0 / 2 : nil }
        case .similarity(let level):
            included = merges.prefix { $0.similarity >= level }.count
            let height = similarityScale * (1 - level / 100)
            cut = height.isFinite ? height : nil
        }
        var representatives = Array(0..<n)
        for merge in merges.prefix(included) { representatives[merge.rightCluster - 1] = merge.leftCluster - 1 }
        var byRepresentative: [Int: [Int]] = [:]
        for leaf in labels.indices {
            var root = leaf
            while root != representatives[root] { root = representatives[root] }
            byRepresentative[root, default: []].append(leaf)
        }
        let groups = byRepresentative.keys.sorted().compactMap { byRepresentative[$0] }
        let summary = try ClusterPartition.summarize(groups, variables: variables, labels: labels, points: points,
                                                     standardized: standardized, cancellation: cancellation)
        return Result(mode: mode, linkage: linkage, metric: metric, standardized: standardized,
                      variables: variables, labels: labels, display: display, maximumDistance: similarityScale,
                      merges: merges, clusters: summary.clusters, membership: summary.membership, cutDistance: cut,
                      grandCentroid: summary.grandCentroid, coordinates: points, distances: distances)
    }

    private static func checkSize(_ n: Int, _ display: Display) throws {
        guard n >= 2, n <= WorkbookReading.maxCells / n else {
            throw SigmaError.invalid("Нужны как минимум два элемента. Матрица расстояний должна помещаться в лимит ячеек проекта.")
        }
        guard display.perPage.map({ $0 > 0 }) ?? true, (0...2).contains(display.detail) else {
            throw SigmaError.invalid("Проверьте настройки вывода кластеризации.")
        }
    }

    private static func labelsForRows(_ rows: Int, _ column: Column?) throws -> [String] {
        guard let column else { return (1...rows).map(String.init) }
        guard column.dataRowCount == rows else {
            throw SigmaError.invalid("Столбец меток должен иметь ту же длину, что и данные.")
        }
        return column.values.prefix(rows).enumerated().map { index, value in
            value == .missing ? String(index + 1) : value.text
        }
    }

    private static func pairs(_ n: Int, cancellation: () throws -> Void, value: (Int, Int) throws -> Double) throws -> [Double] {
        var result: [Double] = []
        result.reserveCapacity(n * (n - 1) / 2)
        for i in 1..<n {
            try cancellation()
            for j in 0..<i {
                let distance = try value(i, j)
                guard distance.isFinite else { throw Statistics.rangeError }
                result.append(distance)
            }
        }
        return result
    }

    private static func similarity(_ value: Double, scale: Double) -> Double {
        scale > 0 ? 100 * (1 - value / scale) : 100
    }

    private static func offset(_ i: Int, _ j: Int) -> Int {
        let row = max(i, j)
        return row * (row - 1) / 2 + min(i, j)
    }

}

extension HierarchicalClustering.Result {
    var exportTables: [MinitabProjectTable] {
        let conditions: [[Cell]] = [
            [.text("Метод"), .text(linkage.rawValue)], [.text("Расстояние"), .text(metric?.rawValue ?? "Готовая матрица расстояний")],
            [.text("Стандартизация"), .text(standardized ? "Да" : "Нет")], [.text("Кластеры"), .number(Double(clusters.count))]
        ]
        let rows: [[Cell]] = merges.enumerated().map { index, merge in
            [.number(Double(index + 1)), .number(Double(labels.count - index - 1)), .number(merge.similarity),
             .number(merge.distance), .text("\(merge.leftCluster), \(merge.rightCluster)"),
             .number(Double(merge.leftCluster)), .number(Double(merge.size))]
        }
        var tables = [
            MinitabProjectTable(section: nil, title: display.title ?? mode.rawValue,
                                headers: ["Параметр", "Значение"], rows: conditions),
            .init(section: nil, title: "Шаги объединения",
                  headers: ["Шаг", "Кластеров", "Сходство, %", "Расстояние", "Объединены", "Новый кластер", "Элементов"], rows: rows)
        ]
        if display.detail == 2 {
            tables += finalPartition.exportTables(centers: true, label: mode == .variables ? "Переменная" : "Наблюдение")
        }
        return tables
    }
}
