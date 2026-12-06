import Foundation

public enum CARTClassificationCurve: String, CaseIterable, Codable, Hashable, Sendable {
    case roc = "Кривая ROC"
    case gain = "Кривая gain"
    case cumulativeLift = "Кумулятивный lift"
    case lift = "Кривая lift"

    public var xTitle: String {
        self == .roc ? "Доля ложноположительных" : "Доля выборки"
    }

    public var yTitle: String {
        switch self {
        case .roc, .gain: "Доля найденных событий"
        case .cumulativeLift, .lift: "Lift"
        }
    }

    public var usesProportionScale: Bool { self == .roc || self == .gain }
}

enum CARTClassificationDiagnostics {
    struct Assessment {
        let prediction: Int
        let leaf: Int
        let actual: Int
        let weight: Double
        let probabilityLoss: Double
        var probabilities: [Double]
    }

    struct Bucket: Codable, Equatable, Sendable {
        let probability: Double
        var events = 0.0
        var nonevents = 0.0

        var weight: Double { events + nonevents }
    }

    struct ROCStatistics: Codable, Equatable, Sendable {
        let area: Double
        let variance: Double?

        var interval: ClosedRange<Double>? {
            guard let variance else { return nil }
            let margin = 1.959963984540054 * sqrt(variance)
            return max(0, area - margin)...min(1, area + margin)
        }

        var valid: Bool { (0...1).contains(area) && (variance.map { (0...0.25).contains($0) } ?? true) }
    }

    private struct WeightMoments {
        var sum = 0.0
        var squares = 0.0
        var distinctPairs = 0.0

        mutating func add(_ weight: Double) {
            distinctPairs += 2 * sum * weight
            squares += weight * weight
            sum += weight
        }
    }

    struct Comparison: Codable, Equatable, Sendable {
        let training: [Bucket]
        let validation: [Bucket]?
        var trainingROC: ROCStatistics? = nil
        var validationROC: ROCStatistics? = nil

        func table(_ kind: CARTClassificationCurve, event: Cell, trainingLabel: String, validationLabel: String,
                   crossValidated: Bool, matchArchivedROC: Bool = false,
                   cancellation: () throws -> Void = {}) throws -> MinitabProjectTable? {
            func canPlot(_ buckets: [Bucket], statistics: ROCStatistics?) -> Bool {
                guard kind == .roc, matchArchivedROC else { return true }
                // Saved gain bins can combine score groups. Plot ROC only if the groups recover the saved area.
                guard let area = auc(buckets), let statistics else { return false }
                return abs(area - statistics.area) <= 1e-12
            }
            var rows = canPlot(training, statistics: trainingROC) ? curve(training, kind: kind, label: trainingLabel) : []
            if let validation {
                let groups = crossValidated && kind != .roc
                    ? try crossValidatedGainGroups(validation, cancellation: cancellation) : validation
                if canPlot(groups, statistics: validationROC) {
                    rows += curve(groups, kind: kind, label: validationLabel)
                }
            }
            guard !rows.isEmpty else { return nil }
            return .init(section: "Класс · " + event.text, title: kind.rawValue,
                         headers: ["Выборка", kind.xTitle, kind.yTitle], rows: rows)
        }

        func valid(rowCount: Int) -> Bool {
            func validSeries(_ buckets: [Bucket]) -> Bool {
                buckets.count <= rowCount
                    && buckets.allSatisfy { (0...1).contains($0.probability)
                        && $0.weight.isFinite && $0.weight > 0 && $0.events >= 0 && $0.nonevents >= 0 }
                    && zip(buckets, buckets.dropFirst()).allSatisfy { $0.probability > $1.probability }
            }
            return validSeries(training) && (validation.map(validSeries) ?? true)
                && (trainingROC?.valid ?? true) && (validationROC?.valid ?? true)
        }
    }

    static let trainingLabel = "Обучение"
    static let validationLabel = "Проверка"

    static func averageNegativeLogLikelihood(_ assessments: [Assessment], event: Int) -> Double? {
        let totals = assessments.reduce(into: (weight: 0.0, loss: 0.0)) { totals, assessment in
            let eventProbability = assessment.probabilities[event]
            let observedProbability = assessment.actual == event ? eventProbability : 1 - eventProbability
            // Minitab assigns a loss of 80 when the model gives the observed class zero probability.
            let loss = observedProbability > 0 ? -log(observedProbability) : 80
            totals.weight += assessment.weight
            totals.loss += assessment.weight * loss
        }
        return totals.weight > 0 ? totals.loss / totals.weight : nil
    }

    static func buckets(_ assessments: [Assessment], event: Int) -> [Bucket] {
        var groups: [Double: Bucket] = [:]
        for caseScore in assessments {
            let probability = caseScore.probabilities[event]
            if caseScore.actual == event {
                groups[probability, default: Bucket(probability: probability)].events += caseScore.weight
            } else {
                groups[probability, default: Bucket(probability: probability)].nonevents += caseScore.weight
            }
        }
        return groups.values.sorted { $0.probability > $1.probability }
    }

    private static func totals(_ buckets: [Bucket]) -> (events: Double, nonevents: Double) {
        buckets.reduce(into: (0.0, 0.0)) { sum, bucket in
            sum.0 += bucket.events
            sum.1 += bucket.nonevents
        }
    }

    static func auc(_ buckets: [Bucket]) -> Double? {
        let (positives, negatives) = totals(buckets)
        guard positives > 0, negatives > 0 else { return nil }
        var runningPositives = 0.0, area = 0.0
        for bucket in buckets {
            area += (bucket.nonevents / negatives) * (runningPositives + bucket.events / 2) / positives
            runningPositives += bucket.events
        }
        return min(1, area)
    }

    static func rocStatistics(_ buckets: [Bucket], assessments: [Assessment], event: Int,
                              aggregateByLeaf: Bool) -> ROCStatistics? {
        guard let area = auc(buckets) else { return nil }
        let (positiveWeight, negativeWeight) = totals(buckets)
        var positive = WeightMoments(), negative = WeightMoments()
        if aggregateByLeaf {
            // Training and separate test samples contribute one weight per leaf and actual class.
            var leafWeights: [Int: (positive: Double, negative: Double)] = [:]
            for assessment in assessments {
                if assessment.actual == event {
                    leafWeights[assessment.leaf, default: (0, 0)].positive += assessment.weight
                } else {
                    leafWeights[assessment.leaf, default: (0, 0)].negative += assessment.weight
                }
            }
            for leaf in leafWeights.keys.sorted() {
                let weights = leafWeights[leaf, default: (0, 0)]
                positive.add(weights.positive / positiveWeight)
                negative.add(weights.negative / negativeWeight)
            }
        } else {
            for assessment in assessments {
                if assessment.actual == event {
                    positive.add(assessment.weight / positiveWeight)
                } else {
                    negative.add(assessment.weight / negativeWeight)
                }
            }
        }
        let distinctPairs = positive.distinctPairs * negative.distinctPairs
        guard distinctPairs > 0 else { return .init(area: area, variance: nil) }
        var lowerPositives = 0.0, lowerNegatives = 0.0
        var positiveMoment = 0.0, negativeMoment = 0.0, ties = 0.0
        for bucket in buckets.reversed() {
            let positives = bucket.events / positiveWeight
            let negatives = bucket.nonevents / negativeWeight
            let positivePlacement = lowerNegatives + negatives / 2 - area
            let negativePlacement = lowerPositives + positives / 2 - (1 - area)
            positiveMoment += positives * positivePlacement * positivePlacement
            negativeMoment += negatives * negativePlacement * negativePlacement
            ties += positives * negatives
            lowerPositives += positives
            lowerNegatives += negatives
        }
        let maximum = area * (1 - area)
        let correction = positive.squares * negative.squares * (maximum - ties / 4)
        let variance = (positive.squares * positiveMoment + negative.squares * negativeMoment - correction) / distinctPairs
        guard variance.isFinite, variance >= -1e-12 else { return .init(area: area, variance: nil) }
        return .init(area: area, variance: min(maximum, max(0, variance)))
    }

    static func liftAtTenPercent(_ buckets: [Bucket]) -> Double? {
        let (positives, negatives) = totals(buckets)
        guard positives > 0 else { return nil }
        var remaining = (positives + negatives) / 10, gain = 0.0
        for bucket in buckets {
            let included = min(remaining, bucket.weight)
            gain += (included / bucket.weight) * bucket.events
            remaining -= included
            if remaining <= 0 { break }
        }
        return (gain / positives) * 10
    }

    private static func combiningNearbyScores(_ buckets: [Bucket]) -> [Bucket] {
        var groups: [Bucket] = []
        for bucket in buckets {
            if let index = groups.indices.last {
                let highest = groups[index].probability
                // The relative difference uses the highest score in the group until a new group starts.
                let difference = abs(highest - bucket.probability) * (2 / (highest + bucket.probability))
                if difference <= 1e-11 {
                    groups[index].events += bucket.events
                    groups[index].nonevents += bucket.nonevents
                    continue
                }
            }
            groups.append(bucket)
        }
        return groups
    }

    private static func crossValidatedGainGroups(_ buckets: [Bucket], cancellation: () throws -> Void) throws -> [Bucket] {
        let grouped = combiningNearbyScores(buckets)
        let limit = 200
        guard grouped.count > limit else { return grouped }
        let assignments = try CARTClassificationBins.assignments(
            for: grouped.map(\.weight), maximumGroups: limit, cancellation: cancellation
        )
        var result: [Bucket] = []
        for (index, group) in assignments.enumerated() {
            let bucket = grouped[index]
            if index == 0 || group != assignments[index - 1] {
                result.append(bucket)
            } else {
                result[result.count - 1].events += bucket.events
                result[result.count - 1].nonevents += bucket.nonevents
            }
        }
        return result
    }

    private static func curve(_ buckets: [Bucket], kind: CARTClassificationCurve, label: String) -> [[Cell]] {
        let (positives, negatives) = totals(buckets)
        guard positives > 0, kind != .roc || negatives > 0, let first = buckets.first else { return [] }
        let total = positives + negatives
        var events = 0.0, nonevents = 0.0
        let start = kind.usesProportionScale ? 0 : first.events / positives * (total / first.weight)
        var rows: [[Cell]] = [[.text(label), .number(0), .number(start)]]
        for bucket in buckets {
            events += bucket.events
            nonevents += bucket.nonevents
            let gain = events / positives
            let population = (events + nonevents) / total
            let point: (Double, Double) = switch kind {
            case .roc: (nonevents / negatives, gain)
            case .gain: (population, gain)
            case .cumulativeLift: (population, gain / population)
            case .lift: (population, bucket.events / positives * (total / bucket.weight))
            }
            if point.0.isFinite, point.1.isFinite {
                rows.append([.text(label), .number(point.0), .number(point.1)])
            }
        }
        return rows
    }
}

enum ClassificationErrors {
    static let confusion = "Матрица ошибок"
    static let statistics = "Показатели матрицы ошибок"
    static let inputCosts = "Заданные стоимости ошибок"
    static let misclassification = "Ошибки классификации"
    static let titles = [confusion, statistics, inputCosts, misclassification]

    enum Rate: String, CaseIterable, Codable, Sendable {
        case truePositive = "TPOSITIVE", falsePositive = "FPOSITIVE"
        case falseNegative = "FNEGATIVE", trueNegative = "TNEGATIVE"

        var title: String {
            switch self {
            case .truePositive: "Доля истинно положительных (TPR)"
            case .falsePositive: "Доля ложноположительных (FPR)"
            case .falseNegative: "Доля ложноотрицательных (FNR)"
            case .trueNegative: "Доля истинно отрицательных (TNR)"
            }
        }
    }

    static func tables(classes: [Cell], order: [Int], samples: [[Int: Double]],
                       settings: CARTRegression.ClassificationReportOptions) -> [MinitabProjectTable] {
        let width = classes.count
        let labels = ["Обучение", settings.holdout ? "Тест" : "Кросс-валидация"]
        func percentage(_ numerator: Double, _ denominator: Double) -> Cell {
            denominator > 0 ? .number(100 * (numerator / denominator)) : .missing
        }
        func count(_ value: Double) -> Cell {
            let scaled = value * (settings.weightScale ?? 1)
            return scaled.isFinite ? .number(scaled.rounded()) : .missing
        }
        func cost(_ actual: Int, _ predicted: Int) -> Double {
            actual == predicted ? 0 : settings.overrides[actual * width + predicted, default: 1]
        }
        let totalLabel = Cell.text("Все")
        let countLabel = settings.weightScale == nil ? "N" : "Взвешенное N"
        var tables: [MinitabProjectTable] = []
        if settings.confusion {
            var headers = ["Фактический класс"]
            var rows = (order.map { [classes[$0]] }) + [[totalLabel]]
            for (index, sample) in samples.enumerated() {
                let label = labels[index]
                let showsCount = index == 0 || settings.holdout
                if showsCount { headers.append("\(label) · \(countLabel)") }
                headers += order.map { "\(label) · \(classes[$0].text)" } + ["\(label) · % верных"]
                var totals = Array(repeating: 0.0, count: width)
                var correct = 0.0
                for (row, actual) in order.enumerated() {
                    let counts = order.map { sample[actual * width + $0, default: 0] }
                    let sum = counts.reduce(0, +)
                    let diagonal = sample[actual * (width + 1), default: 0]
                    if showsCount { rows[row].append(count(sum)) }
                    rows[row] += counts.map(count) + [percentage(diagonal, sum)]
                    correct += diagonal
                    for column in totals.indices { totals[column] += counts[column] }
                }
                let sum = totals.reduce(0, +)
                if showsCount { rows[width].append(count(sum)) }
                rows[width] += totals.map(count) + [percentage(correct, sum)]
            }
            tables.append(.init(section: nil, title: confusion, headers: headers, rows: rows))
            if width == 2, let event = order.first, !settings.rates.isEmpty {
                let nonevent = 1 - event
                let rateRows: [[Cell]] = Rate.allCases.filter(settings.rates.contains).map { rate in
                    let (actual, predicted) = switch rate {
                    case .truePositive: (event, event)
                    case .falsePositive: (nonevent, event)
                    case .falseNegative: (event, nonevent)
                    case .trueNegative: (nonevent, nonevent)
                    }
                    return [.text(rate.title)] + samples.map {
                        percentage($0[actual * width + predicted, default: 0],
                                   $0[actual * width, default: 0] + $0[actual * width + 1, default: 0])
                    }
                }
                tables.append(.init(section: nil, title: statistics, headers: ["Показатель, %"] + labels.prefix(samples.count), rows: rateRows))
            }
        }
        if settings.misclassification {
            // Keep the stored command's numbering in the input-cost matrix.
            let costs: [[Cell]] = classes.indices.map { actual in
                [classes[actual]] + classes.indices.map { $0 == actual ? .missing : .number(cost(actual, $0)) }
            }
            tables.append(.init(section: nil, title: inputCosts, headers: ["Фактический класс"] + classes.map(\.text), rows: costs))
            var headers = ["Фактический класс"]
            var rows = order.map { [classes[$0]] } + [[totalLabel]]
            for (index, sample) in samples.enumerated() {
                let label = labels[index]
                let showsCount = index == 0 || settings.holdout
                if showsCount { headers.append("\(label) · \(countLabel)") }
                headers += ["\(label) · Ошибок", "\(label) · % ошибок", "\(label) · Стоимость"]
                var mass = 0.0, errors = 0.0, overallCost = 0.0
                for (row, actual) in order.enumerated() {
                    let counts = classes.indices.map { sample[actual * width + $0, default: 0] }
                    let sum = counts.reduce(0, +)
                    let missed = counts.enumerated().reduce(0.0) { $1.offset == actual ? $0 : $0 + $1.element }
                    let classCost = sum > 0 ? counts.enumerated().reduce(0.0) {
                        $0 + ($1.element / sum) * cost(actual, $1.offset)
                    } : nil
                    if showsCount { rows[row].append(count(sum)) }
                    rows[row] += [count(missed), percentage(missed, sum), classCost.flatMap { $0.isFinite ? .number($0) : nil } ?? .missing]
                    mass += sum
                    errors += missed
                    overallCost += settings.priors[actual] * (classCost ?? 0)
                }
                if showsCount { rows[width].append(count(mass)) }
                rows[width] += [count(errors), percentage(errors, mass), overallCost.isFinite ? .number(overallCost) : .missing]
            }
            tables.append(.init(section: nil, title: misclassification, headers: headers, rows: rows))
        }
        return tables
    }
}
