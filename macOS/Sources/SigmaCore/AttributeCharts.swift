import Foundation

public struct AttributeChartResult: Sendable {
    public let series: ControlChartSeries
    public let subgroups: Int
    public let missing: Int
    public let center: Double
    public let sigmaZ: Double?
}

extension ControlChartKind {
    static let attributeKinds: [Self] = [.c, .p, .np, .u, .laneyP, .laneyU]

    var attributeRateLabel: String {
        switch self {
        case .p, .np, .laneyP: "Доля дефектных изделий"
        case .c: "Среднее число дефектов"
        default: "Дефекты на единицу"
        }
    }

    var isLaney: Bool { self == .laneyP || self == .laneyU }

    public var attributeSymbol: String? {
        switch self {
        case .laneyP: "P′"
        case .laneyU: "U′"
        default: attributeCommand.map { _ in rawValue.uppercased() }
        }
    }

    public var attributeCommand: String? {
        switch self {
        case .c: "CCHART"
        case .p: "PCHART"
        case .np: "NPCHART"
        case .u: "UCHART"
        case .laneyP: "PPRIMECHART"
        case .laneyU: "UPRIMECHART"
        default: nil
        }
    }

    static func attributeKind(command: String) -> Self? {
        attributeKinds.first { kind in
            guard let verb = kind.attributeCommand else { return false }
            return command == verb || command.count >= 4 && verb.hasPrefix(command)
        }
    }
}

extension ControlCharts {
    struct EstimationSelection {
        let rows: Set<Int>
        let omits: Bool

        func uses(_ row: Int) -> Bool { rows.contains(row) != omits }
    }

    static func controlChartNotes(lines: [String]) -> [String] {
        lines.dropFirst().compactMap { text in
            guard let line = try? SessionSyntax.read(text[...], number: 0), line.tokens.count > 1 else { return nil }
            let arguments = line.tokens.dropFirst().map(\.text).joined(separator: " ")
            switch line.verb {
            case "OMIT": return "Оценка без выборок " + arguments
            case "ESTIMATE", "ESTI": return "Оценка по выборкам " + arguments
            case "SUBGROUP", "SUBG": return "Расчётный размер выборки " + arguments
            case "ZSIGMA", "ZSIG": return "Историческое σZ " + arguments
            default: return nil
            }
        }
    }

    /// One count per row. Sizes are required for P, NP, U and the Laney variants.
    /// For attribute charts, `historicalMean` is the baseline rate and `historicalSigma` is only used as Laney σZ.
    public static func attributes(_ kind: ControlChartKind, counts: [Double?], sizes: [Double?]? = nil,
                                  options: ControlChartOptions = .init()) throws -> AttributeChartResult {
        try attributes(kind, counts: counts, sizes: sizes, options: options, stamps: [], testLengths: [:])
    }

    static func attributes(_ kind: ControlChartKind, counts: [Double?], sizes: [Double?]?,
                           options: ControlChartOptions, stamps: [Column], testLengths: [Int: Int],
                           firstRow: Int = 0, stage: String? = nil,
                           estimation: EstimationSelection? = nil,
                           assumedSize: Double? = nil) throws -> AttributeChartResult {
        try options.validate()
        guard kind.attributeCommand != nil else {
            throw SigmaError.invalid("Выберите контрольную карту для данных о дефектах.")
        }
        guard kind == .c ? sizes == nil : sizes?.count == counts.count else {
            throw SigmaError.invalid("Проверьте размер выборки и длину столбца размеров.")
        }
        let binomial = kind == .p || kind == .np || kind == .laneyP
        let laney = kind.isLaney
        if let rate = options.historicalMean, rate < 0 || (binomial && rate > 1) {
            throw SigmaError.invalid(binomial ? "Историческая доля должна быть от 0 до 1."
                : "Историческая частота должна быть неотрицательной.")
        }
        guard laney || options.historicalSigma == nil else {
            throw SigmaError.invalid("Параметр σZ используется на картах Лейни.")
        }
        let rows = try attributeRows(counts: counts, sizes: sizes, binomial: binomial)
        let valid = rows.compactMap { $0 }
        guard !valid.isEmpty else { throw SigmaError.invalid("В данных нет заполненных выборок.") }
        let estimationRows = estimation.map { selection in
            rows.enumerated().map { index, row in selection.uses(firstRow + index + 1) ? row : nil }
        } ?? rows
        let fitting = estimation == nil ? valid : estimationRows.compactMap { $0 }
        guard options.historicalMean != nil || !fitting.isEmpty else {
            throw SigmaError.invalid("Для оценки границ требуется хотя бы одна заполненная выборка.")
        }
        let (totalCount, countError) = Statistics.sumParts(fitting.lazy.map(\.count))
        let (totalExposure, exposureError) = Statistics.sumParts(fitting.lazy.map(\.exposure))
        // In a U chart the exposure need not be integral. Compute the expected
        // number of events before converting the limits back to rates.
        func expectedEvents(_ exposure: Double) -> Double {
            if let rate = options.historicalMean { return rate * exposure }
            let product = totalCount * exposure
            let estimate = product / totalExposure
            let residual = product.addingProduct(-estimate, totalExposure)
                + (-product).addingProduct(totalCount, exposure)
                + (countError * exposure - exposureError * estimate)
            return estimate + residual / totalExposure
        }
        let isU = kind == .u || kind == .laneyU
        let center = isU ? expectedEvents(1) : options.historicalMean ?? (totalCount / totalExposure)
        guard totalCount.isFinite, totalExposure.isFinite, center.isFinite else { throw Statistics.rangeError }
        let variance = binomial ? center * (1 - center) : center
        let base = sqrt(variance)
        let adjusted = try laney ? options.historicalSigma ?? estimateSigmaZ(estimationRows, center: center, base: base) : 1
        // Cancel integer factors before multiplying the fitted rate by the
        // subgroup size. The count limits may be exact even when the unreduced
        // products exceed binary64's integer precision.
        func commonFactor(_ x: Double, _ y: Double) -> Double {
            guard x > 0, y > 1, var a = UInt64(exactly: x), var b = UInt64(exactly: y) else { return 1 }
            while b != 0 { (a, b) = (b, a % b) }
            return Double(a)
        }
        let factor = !isU && options.historicalMean == nil ? commonFactor(totalCount, totalExposure) : 1
        let count = options.historicalMean ?? (totalCount / factor)
        let denominator = options.historicalMean == nil ? totalExposure / factor : 1
        let points = try rows.enumerated().map { index, row -> Sample in
            let label = stampLabel(stamps, row: firstRow + index)
            guard let row else { return Sample(label: label, size: 0) }
            let limitSize = assumedSize ?? row.exposure
            var sd = (base / sqrt(limitSize)) * adjusted
            var plottedCenter = center
            var maximum: Double? = binomial ? 1 : nil
            if kind == .np {
                sd = (base * sqrt(limitSize)) * adjusted
                plottedCenter = center * limitSize
                maximum = limitSize
            }
            // Keep the rate as a ratio through the addition/subtraction. Rounding
            // 1/2 - 3 * (1/2) / sqrt(81) before comparing it with 27/81
            // otherwise produces a false rule 1 signal.
            let numerator, divisor, squared: Double
            if isU {
                numerator = expectedEvents(limitSize)
                divisor = limitSize
                squared = numerator
            } else {
                let common = commonFactor(limitSize, denominator)
                numerator = count * (limitSize / common)
                divisor = (denominator / common) * (kind == .np ? 1 : limitSize)
                squared = numerator * (binomial ? denominator - count : denominator) / common
            }
            let radius = sqrt(squared) * options.limitWidth * adjusted
            let limits: ControlLimits
            let upper = (numerator + radius) / divisor
            if divisor.isNormal, numerator.isNormal, squared.isNormal, radius.isNormal, upper.isFinite {
                limits = ControlLimits(lower: max(0, (numerator - radius) / divisor),
                                       center: kind == .np ? numerator / divisor : center,
                                       upper: maximum.map { min($0, upper) } ?? upper)
            } else {
                limits = try Self.limits(plottedCenter, sd, options.limitWidth, nonnegative: true, maximum: maximum)
            }
            let value = kind == .np ? row.count : row.rate
            let exposure = kind == .c ? nil : row.exposure
            let sampleSize = exposure.flatMap(Int.init(exactly:)) ?? 0
            return Sample(value: value, label: label, size: sampleSize, exposure: exposure, limits: limits, sd: sd)
        }
        var chart = series(kind, points, tests: options.orderedTests, testLengths: testLengths)
        if let stage {
            chart = ControlChartSeries(kind: kind, points: chart.points.map { point in
                ControlChartPoint(index: firstRow + point.index, label: point.label, size: point.size,
                                  exposure: point.exposure, value: point.value, limits: point.limits,
                                  tests: point.tests, benneyan: nil, stage: stage, startsStage: point.index == 1)
            }, unit: nil)
        }
        if !stamps.isEmpty { chart.axisLabel = stamps.map(\.name).joined(separator: " · ") }
        return AttributeChartResult(series: chart, subgroups: valid.count,
                                    missing: counts.count - valid.count, center: center, sigmaZ: laney ? adjusted : nil)
    }

    static func attributeRows(counts: [Double?], sizes: [Double?]?, binomial: Bool) throws -> [AttributeObservation?] {
        guard sizes == nil || sizes?.count == counts.count else {
            throw SigmaError.invalid("Столбцы счётчиков и размеров должны иметь одинаковую длину.")
        }
        return try counts.enumerated().map { index, count in
            if let count, !count.isFinite || count < 0 || count.rounded(.towardZero) != count {
                throw SigmaError.invalid("Строка \(index + 1): количество должно быть целым неотрицательным числом.")
            }
            let sampleSize: Double? = sizes == nil ? 1 : sizes?[index]
            if let sampleSize, !sampleSize.isFinite || sampleSize <= 0 ||
                (binomial && sampleSize.rounded(.towardZero) != sampleSize) {
                let expectedSize = binomial ? "положительное целое число" : "положительное число"
                throw SigmaError.invalid("Строка \(index + 1): размер выборки должен быть \(expectedSize).")
            }
            guard let count, let sampleSize else { return nil }
            if binomial && count > sampleSize {
                throw SigmaError.invalid("Строка \(index + 1): дефектных изделий больше размера выборки.")
            }
            guard (count / sampleSize).isFinite else { throw Statistics.rangeError }
            return AttributeObservation(count: count, exposure: sampleSize)
        }
    }

    struct AttributeObservation {
        let count: Double
        let exposure: Double
        var rate: Double { count / exposure }
    }

    private static func estimateSigmaZ(_ rows: [AttributeObservation?], center: Double, base: Double) throws -> Double {
        guard base > 0 else { throw SigmaError.invalid("Для оценки σZ нужна ненулевая вариация.") }
        let scores = rows.map { row in row.map { ($0.rate - center) / (base / sqrt($0.exposure)) } }
        let movingRanges = zip(scores, scores.dropFirst()).compactMap { a, b -> Double? in
            guard let a, let b else { return nil }
            return abs(b - a)
        }
        guard !movingRanges.isEmpty else {
            throw SigmaError.invalid("Для оценки σZ нужны хотя бы две соседние заполненные выборки.")
        }
        let average = try Statistics.center(movingRanges)
        return average / 1.128
    }
}
