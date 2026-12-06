import Foundation

public struct GroupedProbabilityPlot {
    public enum Distribution: String, CaseIterable, Codable, Sendable {
        case normal = "NORMAL", lognormal = "LNORMAL", weibull = "WEIBULL", exponential = "EXPONENTIAL"
        case smallestExtreme = "SEXTREMEVALUE", largestExtreme = "LEXTREMEVALUE"
        case logistic = "LOGISTIC", loglogistic = "LLOGISTIC"
        case shiftedExponential = "TEXPONENTIAL", shiftedWeibull = "TWEIBULL"
        case shiftedLognormal = "TLNORMAL", shiftedLoglogistic = "TLLOGISTIC"
        case gamma = "GAMMA", shiftedGamma = "TGAMMA"

        public var title: String {
            capabilityDistribution?.title ?? (self == .normal ? "Нормальное" : "Логнормальное")
        }

        public var logarithmic: Bool {
            switch self {
            case .lognormal, .weibull, .exponential, .loglogistic,
                 .shiftedExponential, .shiftedWeibull, .shiftedLognormal, .shiftedLoglogistic,
                 .gamma, .shiftedGamma: true
            default: false
            }
        }

        public var parameterTitle: String? {
            switch self {
            case .weibull, .shiftedWeibull, .gamma, .shiftedGamma: "Форма"
            case .exponential, .shiftedExponential: nil
            default: "Расположение"
            }
        }

        public var hasThreshold: Bool { capabilityDistribution?.shifted == true }
        fileprivate var usesGammaScale: Bool { self == .gamma || self == .shiftedGamma }

        public var parameterHeaders: [String] {
            [parameterTitle, "Масштаб", hasThreshold ? "Порог" : nil].compactMap { $0 }
        }

        fileprivate func historicalOptions(_ values: [Double?]?) throws -> NonnormalCapability.Options {
            var result = NonnormalCapability.Options()
            guard let values else { return result }
            let parameters = capabilityDistribution?.parameters ?? [.location, .scale]
            let error = SigmaError.invalid("Проверьте порядок и значения HPARAMETERS для распределения «\(title)». Звёздочка оставляет параметр для оценки.")
            guard values.count == parameters.count, zip(values, parameters).allSatisfy({ value, parameter in
                value.map { $0.isFinite && ((parameter != .shape && parameter != .scale) || $0 > 0) } ?? true
            }) else { throw error }
            let supplied = values.compactMap { $0 }
            if supplied.isEmpty { return result }
            if supplied.count == values.count {
                result.historical = supplied
                return result
            }
            switch self {
            case .weibull, .gamma, .shiftedWeibull, .shiftedGamma:
                guard values[1] == nil else { throw error }
                result.fixed = values[0]
            case .exponential, .shiftedExponential:
                guard values[0] == nil else { throw error }
            default:
                guard values[0] == nil else { throw error }
                result.fixed = values[1]
            }
            if hasThreshold { result.threshold = values.last ?? nil }
            return result
        }

        fileprivate var capabilityDistribution: CapabilityDistribution? {
            switch self {
            case .normal, .lognormal: nil
            case .weibull: .weibull
            case .exponential: .exponential
            case .smallestExtreme: .smallestExtreme
            case .largestExtreme: .largestExtreme
            case .logistic: .logistic
            case .loglogistic: .loglogistic
            case .shiftedExponential: .shiftedExponential
            case .shiftedWeibull: .shiftedWeibull
            case .shiftedLognormal: .shiftedLognormal
            case .shiftedLoglogistic: .shiftedLoglogistic
            case .gamma: .gamma
            case .shiftedGamma: .shiftedGamma
            }
        }

        public var hasNonnormalFit: Bool { capabilityDistribution != nil }

        public func score(_ probability: Double, shape: Double = 1) -> Double {
            switch self {
            case .weibull, .exponential, .shiftedWeibull, .shiftedExponential, .smallestExtreme:
                NonnormalProbabilityPlot.smallestExtremeScore(probability)
            case .largestExtreme: NonnormalProbabilityPlot.largestExtremeScore(probability)
            case .logistic, .loglogistic, .shiftedLoglogistic: NonnormalProbabilityPlot.logisticScore(probability)
            case .normal, .lognormal, .shiftedLognormal: Statistics.normalQuantile(probability)
            case .gamma, .shiftedGamma: (try? NonnormalProbabilityPlot.gammaLogScore(probability, shape: shape)) ?? .nan
            }
        }

        public func probability(_ score: Double, shape: Double = 1) -> Double {
            switch self {
            case .weibull, .exponential, .shiftedWeibull, .shiftedExponential, .smallestExtreme: -expm1(-exp(score))
            case .largestExtreme: exp(-exp(-score))
            case .logistic, .loglogistic, .shiftedLoglogistic: 1 / (1 + exp(-score))
            case .normal, .lognormal, .shiftedLognormal: erfc(-score / sqrt(2)) / 2
            case .gamma, .shiftedGamma: (try? ChiSquare.gammaTails(exp(score), shape: shape).lower) ?? .nan
            }
        }

        fileprivate func line(_ fit: Fit) -> (intercept: Double, slope: Double) {
            switch self {
            case .weibull, .exponential, .shiftedWeibull, .shiftedExponential:
                (log(fit.scale), 1 / (fit.firstParameter ?? 1))
            case .gamma, .shiftedGamma: (log(fit.scale), 1)
            default: (fit.firstParameter ?? 0, fit.scale)
            }
        }
    }

    public struct Fit: Equatable {
        public let firstParameter: Double?
        public let scale: Double
        public let threshold: Double?
        public let statistic: Double?
        public let pValue: Double?
        public let pBound: NonnormalProbabilityPlot.Bound?
        public let points: [NonnormalProbabilityPlot.Point]
        fileprivate let quantiles: [NonnormalProbabilityPlot.Quantile]

        public var parameters: [Double] { [firstParameter, scale, threshold].compactMap { $0 } }
    }

    public struct Group {
        public let label: String
        public let count: Int
        public let fit: Fit
        public let sourceRows: [Int: Int]
    }

    private struct Observation {
        let value: Double
        let row: Int
        let frequency: Int
    }

    public enum PercentileLabels: Int {
        case hidden = 0, both, measurement, probability
    }

    public struct PercentileLine {
        public let group: Int
        public let score: Double
        public let measurement: Double
        public let labels: PercentileLabels
    }

    public struct FittedPercentile {
        public let position: Double
        public let probability: Double
        public let measurement: Double
        public let interval: ClosedRange<Double>?
    }

    struct Options {
        var distribution: Distribution = .normal
        var scale: NormalityTest.Scale = .percent
        var position: ReliabilityDistributionID.Position = .medianRank
        var confidence: Double? = 0.95
        var overlay = false
        var unadjustedX = false
        var historical: [Double?]?
        var title: String?
        var windowTitle: String?
        var percentileValues: [Double] = []
        var percentilesAreMeasurements = false
        var percentileLabels: PercentileLabels = .both
    }

    public let title: String
    public let axis: String
    public let distribution: Distribution
    public let scale: NormalityTest.Scale
    public let position: ReliabilityDistributionID.Position
    public let confidence: Double?
    public let unadjustedX: Bool
    public let logarithmicX: Bool
    public let groups: [Group]
    public let percentileLines: [PercentileLine]

    private static let summary = "PPLOT · Параметры"
    private static let coordinates = "PPLOT · Точки"
    private static let sourceRowHeader = "Строка листа"
    private static let linkedCoordinateWidth = 5
    private static let archiveSizeError = SigmaError.invalid("Все точки PPLOT вместе с таблицами превышают допустимый размер отчёта.")
    private static let labels = "PPLOT · Столбцы"
    private static let labelHeaders = ["Роль", "Столбец"]
    private static let percentiles = "PPLOT · Процентили"
    private static let percentileHeaders = ["Номер группы", "Квантиль", "Измерение", "Подписи"]
    private static let fittedLine = "PPLOT · Подгонка"
    private static let lineHeaders = ["Номер группы", "Квантиль", "Измерение", "Нижняя граница", "Верхняя граница"]
    private static let xScaleHeader = "Шкала X"
    private static let positionHeader = "Позиции точек"
    static let maxPercentiles = 100

    public static func isPlotTable(_ table: MinitabProjectTable) -> Bool {
        table.section == summary || table.section == coordinates || table.section == labels
            || table.section == percentiles || table.section == fittedLine
    }

    private static func hasSourceRows(_ table: MinitabProjectTable) -> Bool {
        table.headers.count == linkedCoordinateWidth && table.headers.last == sourceRowHeader
    }

    static func reports(in sheet: Worksheet, responses: [Column], by keys: [Column], frequencies: [Column], options: Options,
                        selectedRows: IndexSet?, command: [String], cancellation: () throws -> Void) throws -> [AnalysisRun] {
        guard !responses.isEmpty, responses.allSatisfy({ $0.kind == .numeric }),
              Set(responses.map(\.id)).count == responses.count, keys.count <= 3 else {
            throw SigmaError.invalid("Выберите числовые измерения и до трёх столбцов группировки для PPLOT.")
        }
        guard frequencies.count <= 1 || frequencies.count == responses.count else { throw Statistics.rangeError }
        let distribution = options.distribution
        let historical = try distribution.historicalOptions(options.historical)
        let allKnown = historical.historical != nil
        let confidence = allKnown ? nil : options.confidence
        let logarithmic = distribution.logarithmic
        let unadjustedX = options.unadjustedX && distribution.hasThreshold
        let requiresPositive = logarithmic && !distribution.hasThreshold
        if options.percentilesAreMeasurements {
            guard !requiresPositive || options.percentileValues.allSatisfy({ $0 > 0 }) else {
                throw SigmaError.invalid("Для DVALUE на логарифмической шкале укажите положительные значения.")
            }
        } else {
            guard options.percentileValues.allSatisfy({ $0 > 0 && $0 < 100 }) else {
                throw SigmaError.invalid("Для PTILES укажите процентили строго между 0 и 100.")
            }
        }
        let inputs = responses.enumerated().map { index, column in
            (column: column, frequency: frequencies.count > 1 ? frequencies[index] : frequencies.first)
        }
        let batches = options.overlay ? [inputs] : inputs.map { [$0] }
        return try batches.map { batch in
            let columns = batch.map(\.column)
            var groups: [Group] = []
            var remainingPoints = WorkbookReading.maxCells / Self.linkedCoordinateWidth
            for (column, frequency) in batch {
                for sample in try CapabilityCase.split([column], by: keys, cancellation: cancellation) {
                    let observations = try observations(sample, frequencies: frequency, selectedRows: selectedRows,
                                                        cancellation: cancellation)
                    let count = observations.reduce(0) { $0 + $1.frequency }
                    guard count <= remainingPoints else { throw Self.archiveSizeError }
                    remainingPoints -= count
                    let values = observations.flatMap { repeatElement($0.value, count: $0.frequency) }
                    if values.isEmpty { continue }
                    let label = columns.count > 1 && !keys.isEmpty
                        ? column.name + " · " + sample.column.name : sample.column.name
                    guard values.count >= 2, !requiresPositive || values.allSatisfy({ $0 > 0 }) else {
                        throw SigmaError.invalid("Для ряда «\(label)» нужны два измерения. Логарифмическая шкала требует положительных значений.")
                    }
                    let fit: Fit
                    if let family = distribution.capabilityDistribution {
                        let model = try family.fit(values, fixed: historical.fixed, threshold: historical.threshold,
                                                   historical: historical.historical,
                                                   cancellation: cancellation)
                        guard let scale = model[.scale] else { throw Statistics.rangeError }
                        var intervalOptions = historical
                        if distribution == .shiftedLognormal && !allKnown { intervalOptions.threshold = model[.threshold] }
                        let plot = try NonnormalProbabilityPlot.fit(values, model: model, options: intervalOptions,
                            confidence: confidence ?? 0.95, plotIntervals: confidence != nil,
                            gammaLogScale: distribution.usesGammaScale, unadjustedPoints: unadjustedX, position: options.position,
                            pointLimit: count,
                            cancellation: cancellation)
                        guard !logarithmic || plot.logOrigin != nil else {
                            throw SigmaError.invalid("Для ряда «\(label)» измерения должны превышать порог распределения.")
                        }
                        let historicalP = plot.statistic.flatMap { statistic in
                            if allKnown { return NonnormalProbabilityPlot.historicalSignificance(statistic, allKnown: true) }
                            return NonnormalProbabilityPlot.conditionalSignificance(statistic, model: model,
                                count: Double(values.count), options: historical)
                        }
                        fit = Fit(firstParameter: model[.shape] ?? model[.location], scale: scale,
                                  threshold: model[.threshold],
                                  statistic: plot.statistic, pValue: historicalP?.value ?? plot.pValue,
                                  pBound: historicalP?.bound ?? plot.pBound, points: plot.points, quantiles: plot.quantiles)
                    } else {
                        let input = logarithmic ? values.map(log) : values
                        let specifiedScale = historical.historical?.last ?? historical.fixed
                        let plot = try NormalProbabilityPlot.fit(sorted: input.sorted(), adjustedScale: true,
                            position: options.position, historical: specifiedScale.map { (historical.historical?.first, $0) },
                            pointLimit: count,
                            cancellation: cancellation)
                        let historicalP = specifiedScale.map { _ in
                            NonnormalProbabilityPlot.historicalSignificance(plot.test.statistic, allKnown: allKnown)
                        }
                        var curve: [NonnormalProbabilityPlot.Quantile] = []
                        if specifiedScale != nil, let confidence {
                            let margin = -Statistics.normalQuantile((1 - confidence) / 2) * plot.sigma / sqrt(Double(values.count))
                            let lower = min(distribution.score(0.01), plot.points.first?.quantile ?? 0)
                            let upper = max(distribution.score(0.99), plot.points.last?.quantile ?? 0)
                            curve = (0...40).map { step in
                                let score = lower + (upper - lower) * Double(step) / 40
                                let value = plot.mean.addingProduct(plot.sigma, score)
                                return .init(score: score, value: value, lower: value - margin, upper: value + margin)
                            }
                        }
                        fit = Fit(firstParameter: plot.mean, scale: plot.sigma, threshold: nil, statistic: plot.test.statistic,
                                  pValue: historicalP?.value ?? plot.test.pValue, pBound: historicalP?.bound, points: plot.points.map {
                                      .init(id: $0.id, value: $0.value, score: $0.quantile)
                                  }, quantiles: curve)
                    }
                    var sorted = observations.sorted {
                        $0.value == $1.value ? $0.row < $1.row : $0.value < $1.value
                    }.makeIterator()
                    var endRank = 0
                    var sourceRow = 0
                    var sourceRows: [Int: Int] = [:]
                    for point in fit.points {
                        while point.id >= endRank, let observation = sorted.next() {
                            endRank += observation.frequency
                            sourceRow = observation.row
                        }
                        if point.id < endRank { sourceRows[point.id] = sourceRow }
                    }
                    groups.append(Group(label: label, count: values.count, fit: fit, sourceRows: sourceRows))
                    guard groups.count <= 512 else { throw Statistics.rangeError }
                }
            }
            let axis = columns.count == 1 ? columns[0].name : "Измерение"
            let title = options.title ?? "Вероятностный график · " + axis
            let showPosition = options.position != .medianRank
            let settings: [Cell] = [.text(options.distribution.rawValue), .text(options.scale.rawValue),
                                    confidence.map(Cell.number) ?? .missing]
                + (unadjustedX ? [.text("UATHRESHOLD")] : [])
                + (showPosition ? [.text(options.position.command)] : [])
            let logUnadjusted = unadjustedX && groups.allSatisfy { $0.fit.points.allSatisfy { $0.value > 0 } }
            let rows = groups.map { group -> [Cell] in
                let fit = group.fit
                let p = fit.pValue.map { value in fit.pBound.map { Cell.text($0.rawValue + String(value)) } ?? .number(value) }
                let parameters = fit.parameters.map(Cell.number)
                return [.text(group.label), .number(Double(group.count))] + parameters
                    + [fit.statistic.map(Cell.number) ?? .missing, p ?? .missing] + settings
            }
            let points = groups.enumerated().flatMap { index, group in
                group.fit.points.map { point -> [Cell] in
                    [.number(Double(index)), .number(Double(point.id)), .number(point.value), .number(point.score),
                     group.sourceRows[point.id].map { .number(Double($0)) } ?? .missing]
                }
            }
            var seenFrequencies = Set<String>()
            let frequencyColumns = batch.compactMap(\.frequency).filter { seenFrequencies.insert($0.id).inserted }
            var tables = [
                MinitabProjectTable(section: summary, title: title,
                    headers: ["Группа", "N"] + distribution.parameterHeaders + ["AD", "p", "Распределение", "Шкала", "Доверие"]
                        + (unadjustedX ? [Self.xScaleHeader] : []) + (showPosition ? [Self.positionHeader] : []),
                    rows: rows),
                MinitabProjectTable(section: labels, title: nil, headers: labelHeaders,
                    rows: columns.map { [.text("Измерение"), .text($0.name)] }
                        + keys.map { [.text("Группировка"), .text($0.name)] }
                        + frequencyColumns.map { [.text("Частота"), .text($0.name)] }),
                MinitabProjectTable(section: coordinates, title: nil,
                    headers: ["Номер группы", "Ранг", axis, "Квантиль", Self.sourceRowHeader], rows: points)
            ]
            if groups.contains(where: { !$0.fit.quantiles.isEmpty }) {
                let curve = groups.enumerated().flatMap { index, group in
                    group.fit.quantiles.map { value in
                        [Cell.number(Double(index)), .number(value.score), .number(value.value),
                         value.lower.map(Cell.number) ?? .missing, value.upper.map(Cell.number) ?? .missing]
                    }
                }
                tables.append(.init(section: fittedLine, title: nil, headers: lineHeaders, rows: curve))
            }
            if !options.percentileValues.isEmpty {
                let references = try groups.enumerated().flatMap { index, group in
                    try options.percentileValues.map { value -> [Cell] in
                        let line = distribution.line(group.fit)
                        let threshold = group.fit.threshold ?? 0
                        let score: Double, measurement: Double
                        if options.percentilesAreMeasurements {
                            measurement = value
                            guard !logarithmic || value > threshold else {
                                throw SigmaError.invalid("Для DVALUE измерение должно превышать порог ряда «\(group.label)».")
                            }
                            score = ((logarithmic ? log(value - threshold) : value) - line.intercept) / line.slope
                        } else {
                            score = distribution.score(value / 100, shape: group.fit.firstParameter ?? 1)
                            let estimate = line.intercept + score * line.slope
                            measurement = logarithmic ? threshold + exp(estimate) : estimate
                        }
                        guard (score * score).isFinite, measurement.isFinite,
                              abs(measurement) != WorkbookReading.minitabMissingNumber,
                              !logarithmic || measurement > threshold,
                              !logUnadjusted || measurement > 0 else { throw Statistics.rangeError }
                        return [.number(Double(index)), .number(score), .number(measurement),
                                .number(Double(options.percentileLabels.rawValue))]
                    }
                }
                tables.append(.init(section: percentiles, title: nil, headers: percentileHeaders, rows: references))
            }
            guard tables.reduce(0, { $0 + $1.rows.count * $1.headers.count }) <= WorkbookReading.maxCells else {
                throw Self.archiveSizeError
            }
            guard Self(tables: tables) != nil else {
                throw SigmaError.invalid("Для вероятностного графика нужны группы с ненулевым разбросом.")
            }
            var report = AnalysisRun(title: options.windowTitle ?? title, worksheet: sheet.name, worksheetID: sheet.id,
                                     worksheetRevision: sheet.dataRevision, inputs: columns.map(\.name),
                                     parameters: (keys + frequencyColumns).map(\.name), metrics: [])
            report.minitabTables = tables
            var seenSources = Set<String>()
            report.minitabSourceColumns = (columns + keys + frequencyColumns).map(\.id).filter { seenSources.insert($0).inserted }
            report.minitabCommandLines = command
            return report
        }
    }

    private static func observations(_ sample: CapabilityCase, frequencies: Column?, selectedRows: IndexSet?,
                                     cancellation: () throws -> Void) throws -> [Observation] {
        let measurements = sample.column.sampleNumbers
        let weights = frequencies.map { sample.companion($0).sampleNumbers }
        var values: [Observation] = []
        var count = 0
        for (row, measurement) in measurements.enumerated() {
            if row.isMultiple(of: 8192) { try cancellation() }
            let sourceRow = sample.sourceRow(at: row)
            guard selectedRows?.contains(sourceRow - 1) != false, let measurement else { continue }
            let frequency: Int
            if let weights {
                guard weights.indices.contains(row), let weight = weights[row] else { continue }
                guard measurement.isFinite, weight.isFinite else { throw Statistics.rangeError }
                // Minitab takes the absolute frequency before truncating it to an integer.
                guard let integer = Int(exactly: abs(weight).rounded(.towardZero)),
                      integer <= WorkbookReading.maxCells - count else {
                    throw SigmaError.invalid("Сумма частот превышает лимит наблюдений для PPLOT.")
                }
                frequency = integer
            } else {
                guard measurement.isFinite else { throw Statistics.rangeError }
                frequency = 1
            }
            if frequency > 0 {
                values.append(.init(value: measurement, row: sourceRow, frequency: frequency))
                count += frequency
            }
        }
        return values
    }

    public func curve(for group: Group, scores: ClosedRange<Double>) -> [NonnormalProbabilityPlot.Quantile] {
        let fit = group.fit
        let line = distribution.line(fit)
        if !fit.quantiles.isEmpty {
            var points = fit.quantiles
            if let first = points.first, scores.lowerBound < first.score {
                let score = scores.lowerBound
                points.insert(.init(score: score, value: line.intercept + score * line.slope, lower: nil, upper: nil), at: 0)
            }
            if let last = points.last, scores.upperBound > last.score {
                let score = scores.upperBound
                points.append(.init(score: score, value: line.intercept + score * line.slope, lower: nil, upper: nil))
            }
            guard unadjustedX else { return points }
            let threshold = fit.threshold ?? 0
            func displayCoordinate(_ value: Double) -> Double? {
                let measurement = threshold + exp(value)
                guard measurement.isFinite, !logarithmicX || measurement > 0 else { return nil }
                return logarithmicX ? log(measurement) : measurement
            }
            return points.compactMap { point in
                guard let value = displayCoordinate(point.value) else { return nil }
                return .init(score: point.score, value: value, lower: point.lower.flatMap(displayCoordinate),
                             upper: point.upper.flatMap(displayCoordinate))
            }
        }
        let multiplier = confidence.map { -Statistics.normalQuantile((1 - $0) / 2) }
        return (0...32).map { step in
            let score = scores.lowerBound + (scores.upperBound - scores.lowerBound) * Double(step) / 32
            let x = line.intercept + score * line.slope
            let error = line.slope * sqrt((1 + score * score / 2) / Double(group.count))
            let margin = multiplier.map { $0 * error }
            return .init(score: score, value: x, lower: margin.map { x - $0 }, upper: margin.map { x + $0 })
        }
    }

    public func fittedPercentile(at score: Double, in group: Group,
                                 along curve: [NonnormalProbabilityPlot.Quantile]) -> FittedPercentile? {
        guard let first = curve.first, score >= first.score,
              let index = curve.firstIndex(where: { $0.score >= score }) else { return nil }
        let line = distribution.line(group.fit)
        let x = line.intercept.addingProduct(score, line.slope)
        let threshold = group.fit.threshold ?? 0
        let estimate = distribution.logarithmic ? threshold + exp(x) : x
        let position = unadjustedX ? (logarithmicX ? log(estimate) : estimate) : x
        let probability = distribution.probability(score, shape: group.fit.firstParameter ?? 1)
        guard position.isFinite, estimate.isFinite, (0...1).contains(probability) else { return nil }
        let right = curve[index]
        let left = score == right.score ? right : curve[index - 1]
        let fraction = score == right.score ? 0 : (score - left.score) / (right.score - left.score)
        func measurement(_ coordinate: Double) -> Double {
            guard logarithmicX else { return coordinate }
            return (unadjustedX ? 0 : threshold) + exp(coordinate)
        }
        var interval: ClosedRange<Double>?
        if let leftLower = left.lower, let rightLower = right.lower,
           let leftUpper = left.upper, let rightUpper = right.upper {
            let lower = measurement(leftLower.addingProduct(rightLower - leftLower, fraction))
            let upper = measurement(leftUpper.addingProduct(rightUpper - leftUpper, fraction))
            if lower.isFinite, upper.isFinite, lower <= upper { interval = lower...upper }
        }
        return .init(position: position, probability: probability, measurement: estimate, interval: interval)
    }

    static func savedLabels(in tables: [MinitabProjectTable], lines: [String],
                            source: Worksheet?, sourceColumns: [String]) -> (inputs: [String], parameters: [String])? {
        guard let summary = tables.first(where: { $0.section == Self.summary }), !summary.rows.isEmpty,
              let coordinates = tables.first(where: { $0.section == Self.coordinates }),
              coordinates.headers.count == 4 || Self.hasSourceRows(coordinates) else { return nil }
        if let labelTable = tables.first(where: { $0.section == labels && $0.headers == labelHeaders }) {
            var inputs: [String] = [], grouping: [String] = [], frequencies: [String] = []
            for row in labelTable.rows {
                guard row.count == 2, case .text(let role) = row[0], case .text(let name) = row[1],
                      !name.isEmpty else { return nil }
                switch role {
                case "Измерение": inputs.append(name)
                case "Группировка": grouping.append(name)
                case "Частота": frequencies.append(name)
                default: return nil
                }
            }
            guard (1...512).contains(inputs.count), grouping.count <= 3, frequencies.count <= inputs.count else { return nil }
            return (inputs, grouping + frequencies)
        }
        let count = SessionCommands.archivedProbabilityPlotInputCount(lines) ?? 1
        let names = sourceColumns.compactMap { id in source?.columns.first(where: { $0.id == id })?.name }
        let parameters = names.count == sourceColumns.count && names.count >= count && names.count - count <= 3
            ? Array(names.dropFirst(count)) : []
        if count == 1 { return ([coordinates.headers[2]], parameters) }
        if sourceColumns.count == count, summary.rows.count == count {
            let originalNames = summary.rows.compactMap { $0.first?.text }.filter { !$0.isEmpty }
            if originalNames.count == count { return (originalNames, []) }
        }
        return (names.count == sourceColumns.count && names.count >= count ? Array(names.prefix(count)) : [], parameters)
    }

    public init?(tables: [MinitabProjectTable]) {
        guard let summary = tables.first(where: { $0.section == Self.summary }),
              let coordinates = tables.first(where: { $0.section == Self.coordinates }),
              (1...512).contains(summary.rows.count),
              let first = summary.rows.first, summary.headers.count == first.count else { return nil }
        let linked = Self.hasSourceRows(coordinates)
        guard linked || coordinates.headers.count == 4 else { return nil }
        guard coordinates.rows.count <= WorkbookReading.maxCells / coordinates.headers.count else { return nil }
        let hasPosition = summary.headers.last == Self.positionHeader
        let position: ReliabilityDistributionID.Position
        if hasPosition {
            guard let method = ReliabilityDistributionID.Position.allCases.first(where: { $0.command == first.last?.text })
            else { return nil }
            position = method
        } else { position = .medianRank }
        let scaleEnd = first.count - (hasPosition ? 1 : 0)
        let unadjustedX = summary.headers.prefix(scaleEnd).last == Self.xScaleHeader
        let end = scaleEnd - (unadjustedX ? 1 : 0)
        guard (8...10).contains(end), let distribution = Distribution(rawValue: first[end - 3].text),
              end == 7 + distribution.parameterHeaders.count,
              !unadjustedX || (distribution.hasThreshold && first[scaleEnd - 1] == .text("UATHRESHOLD")),
              let scale = NormalityTest.Scale(rawValue: first[end - 2].text) else { return nil }
        let confidenceCell = first[end - 1]
        guard confidenceCell == .missing || confidenceCell.number.map({ $0 > 0 && $0 < 1 }) == true else { return nil }
        let scaleIndex = distribution.parameterTitle == nil ? 2 : 3
        let hasNonnormalFit = distribution.hasNonnormalFit
        var points = Array(repeating: [NonnormalProbabilityPlot.Point](), count: summary.rows.count)
        var sourceRows = Array(repeating: [Int: Int](), count: summary.rows.count)
        for row in coordinates.rows {
            guard row.count == coordinates.headers.count,
                  let group = row[0].number.flatMap(Int.init(exactly:)), points.indices.contains(group),
                  let rank = row[1].number.flatMap(Int.init(exactly:)), rank > (points[group].last?.id ?? -1),
                  let x = row[2].number, x.isFinite, unadjustedX || !distribution.logarithmic || exp(x).isFinite,
                  let y = row[3].number, y.isFinite, y > (points[group].last?.score ?? -.infinity) else { return nil }
            points[group].append(.init(id: rank, value: x, score: y))
            if linked, let source = row[4].number.flatMap(Int.init(exactly:)), (1...WorkbookReading.maxCells).contains(source) {
                sourceRows[group][rank] = source
            }
        }
        let logarithmicX = distribution.logarithmic && (!unadjustedX || points.joined().allSatisfy { $0.value > 0 })
        var curves = Array(repeating: [NonnormalProbabilityPlot.Quantile](), count: summary.rows.count)
        if let table = tables.first(where: { $0.section == Self.fittedLine }) {
            guard table.headers == Self.lineHeaders, table.rows.count == curves.count * 41 else { return nil }
            for row in table.rows {
                guard row.count == 5, let group = row[0].number.flatMap(Int.init(exactly:)), curves.indices.contains(group),
                      let y = row[1].number, y.isFinite, y > (curves[group].last?.score ?? -.infinity),
                      let x = row[2].number, x.isFinite, !distribution.logarithmic || exp(x).isFinite else { return nil }
                let lower = row[3].number, upper = row[4].number
                guard row[3] == .missing && row[4] == .missing
                        || (lower.map { $0.isFinite && $0 <= x } == true
                            && upper.map { $0.isFinite && x <= $0 && (!distribution.logarithmic || exp($0).isFinite) } == true)
                else { return nil }
                curves[group].append(.init(score: y, value: x, lower: lower, upper: upper))
            }
            guard curves.allSatisfy({ $0.count == 41 }) else { return nil }
        } else if hasNonnormalFit { return nil }
        var groups: [Group] = []
        let settingsCount = first.count - end + 3
        for (i, row) in summary.rows.enumerated() {
            guard row.count == first.count, row.suffix(settingsCount) == first.suffix(settingsCount),
                  case .text(let name) = row[0], !name.isEmpty,
                  let count = row[1].number.flatMap(Int.init(exactly:)), (2...WorkbookReading.maxCells).contains(count),
                  let scaleParameter = row[scaleIndex].number, scaleParameter.isFinite, scaleParameter > 0,
                  points[i].first?.id == 0, points[i].last?.id == count - 1 else { return nil }
            let plotted = points[i]
            // Older projects stored 600 evenly spaced ranks.
            guard plotted.count == count || (count > 600 && plotted.count == 600
                  && plotted.enumerated().allSatisfy { $0.element.id == $0.offset * (count - 1) / 599 }) else { return nil }
            let firstParameter = distribution.parameterTitle == nil ? nil : row[2].number
            let threshold = distribution.hasThreshold ? row[scaleIndex + 1].number : nil
            let usesShape = distribution.capabilityDistribution?.parameters.first == .shape
            guard firstParameter.map({ $0.isFinite && (!usesShape || ($0 > 0 && (1 / $0).isFinite)) })
                    ?? (distribution.parameterTitle == nil) else { return nil }
            guard threshold?.isFinite ?? !distribution.hasThreshold else { return nil }
            let statisticCell = row[end - 5], pCell = row[end - 4]
            let statistic = statisticCell.number
            let bound = pCell.text.first.flatMap { NonnormalProbabilityPlot.Bound(rawValue: String($0)) }
            let p = pCell.number ?? (bound == nil ? nil : Double(pCell.text.dropFirst()))
            guard statistic.map({ $0.isFinite && $0 >= 0 }) ?? (hasNonnormalFit && statisticCell == .missing),
                  p.map({ (0...1).contains($0) && statistic != nil })
                    ?? (hasNonnormalFit && pCell == .missing) else { return nil }
            let plotPoints = unadjustedX && logarithmicX ? points[i].map {
                NonnormalProbabilityPlot.Point(id: $0.id, value: log($0.value), score: $0.score)
            } : points[i]
            let fit = Fit(firstParameter: firstParameter, scale: scaleParameter, threshold: threshold, statistic: statistic,
                          pValue: p, pBound: bound, points: plotPoints, quantiles: curves[i])
            groups.append(Group(label: name, count: count, fit: fit, sourceRows: sourceRows[i]))
        }
        var references: [PercentileLine] = []
        if let table = tables.first(where: { $0.section == Self.percentiles }) {
            guard table.headers == Self.percentileHeaders, table.rows.count <= groups.count * Self.maxPercentiles else { return nil }
            for row in table.rows {
                guard row.count == 4, let group = row[0].number.flatMap(Int.init(exactly:)), groups.indices.contains(group),
                      let score = row[1].number, (score * score).isFinite,
                      let measurement = row[2].number, measurement.isFinite,
                      abs(measurement) != WorkbookReading.minitabMissingNumber,
                      let style = row[3].number.flatMap(Int.init(exactly:)), let labels = PercentileLabels(rawValue: style)
                else { return nil }
                let distance = measurement - (groups[group].fit.threshold ?? 0)
                guard !distribution.logarithmic || (distance.isFinite && distance > 0),
                      !unadjustedX || !logarithmicX || measurement > 0 else { return nil }
                references.append(.init(group: group, score: score, measurement: measurement, labels: labels))
            }
        }
        title = summary.title ?? "Вероятностный график"
        axis = coordinates.headers[2]
        self.distribution = distribution
        self.scale = scale
        self.position = position
        confidence = confidenceCell.number
        self.unadjustedX = unadjustedX
        self.logarithmicX = logarithmicX
        self.groups = groups
        percentileLines = references
    }
}
