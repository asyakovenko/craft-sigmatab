import Foundation

public enum TypeOneGage {
    public static let title = "Исследование прибора типа 1"

    public enum Tolerance: Codable, Equatable, Sendable {
        case width(Double)
        case lower(Double)
        case upper(Double)

        public var value: Double {
            switch self {
            case let .width(value), let .lower(value), let .upper(value): value
            }
        }

        public var width: Double? {
            if case let .width(width) = self { return width }
            return nil
        }
    }

    public struct Uncertainty: Codable, Equatable, Sendable {
        public var calibration: Double?
        public var linearity: Double?
        public var otherFactors: [Double] = []

        public init() {}

        var valid: Bool {
            otherFactors.count <= 100 && ([calibration, linearity].compactMap { $0 } + otherFactors)
                .allSatisfy { $0.isFinite && $0 > 0 }
        }
    }

    public struct Options: Codable, Equatable, Sendable {
        public let reference: Double
        public let tolerance: Tolerance
        public var tolerancePercent = 20.0
        public var multiplier = 6.0
        public var resolution: Double?
        public var testBias = true
        public var graphTitle: String?
        public var notes: [String: String] = [:]
        public var vda5: Uncertainty?

        public init(reference: Double, tolerance: Tolerance) {
            self.reference = reference
            self.tolerance = tolerance
        }

        var valid: Bool {
            reference.isFinite && tolerance.value.isFinite && (tolerance.width.map { $0 > 0 } ?? true)
                && (0...100).contains(tolerancePercent) && tolerancePercent > 0
                && multiplier.isFinite && multiplier > 0 && (resolution.map { $0.isFinite && $0 > 0 } ?? true)
                && (vda5?.valid ?? true)
        }
    }

    public struct BiasTest: Codable, Equatable, Sendable {
        public let statistic: Double
        public let probability: Double
    }

    public struct Capability: Codable, Equatable, Sendable {
        public let cg: Double
        public let cgk: Double
        public let repeatabilityPercent: Double?
        public let repeatabilityAndBiasPercent: Double?
    }

    public struct Result: Codable, Equatable, Sendable {
        public let column: String
        public let options: Options
        public let values: [Double?]
        public let count: Int
        public let mean: Double
        public let standardDeviation: Double
        public let studyVariation: Double
        public let bias: Double
        public let biasTest: BiasTest?
        public let capability: Capability?
        public let resolutionPercent: Double?
        public let lowerLine: Double
        public let upperLine: Double
        public let vda5: GageVDA5.Result?

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: TypeOneGage.title, worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: [column], metrics: [], typeOneGage: self)
        }

        func validate() throws {
            guard options.valid, (5...WorkbookReading.maxCells).contains(count),
                  values.count <= WorkbookReading.maxCells, values.compactMap({ $0 }).count == count,
                  values.allSatisfy({ $0?.isFinite ?? true }),
                  [mean, standardDeviation, studyVariation, bias, lowerLine, upperLine].allSatisfy(\.isFinite),
                  standardDeviation >= 0, studyVariation >= 0, lowerLine <= upperLine,
                  (biasTest != nil) == (options.testBias && standardDeviation > 0),
                  biasTest.map({ $0.statistic.isFinite && $0.statistic >= 0 && (0...1).contains($0.probability) }) ?? true,
                  (capability != nil) == (options.tolerance.width != nil && standardDeviation > 0),
                  capability.map({ entry in
                      [entry.cg, entry.cgk, entry.repeatabilityPercent, entry.repeatabilityAndBiasPercent]
                          .allSatisfy { $0?.isFinite ?? true }
                  }) ?? true,
                  resolutionPercent.map({ $0.isFinite && $0 >= 0 }) ?? true,
                  (vda5 != nil) == (options.vda5 != nil), vda5?.valid ?? true else {
                throw SigmaError.invalid("Некорректные результаты исследования прибора типа 1.")
            }
        }
    }

    public static func fit(_ column: Column, options: Options, cancellation: () throws -> Void = {}) throws -> Result {
        guard column.kind == .numeric, options.valid, column.dataRowCount <= WorkbookReading.maxCells else {
            throw SigmaError.invalid("Проверьте числовой столбец, эталон, допуск и параметры исследования.")
        }
        try cancellation()
        let data = column.sampleNumbers
        let values = data.compactMap { $0 }
        guard values.count >= 5 else { throw SigmaError.invalid("Нужно не менее пяти измерений одной детали.") }
        let mean = try Statistics.center(values)
        let stdev = sqrt(try Statistics.sampleVariance(values, center: mean))
        let study = stdev * options.multiplier
        let bias = mean - options.reference
        guard study.isFinite, study > 0 || stdev == 0, bias.isFinite else { throw Statistics.rangeError }
        let test: BiasTest?
        if stdev > 0 && options.testBias {
            let t = abs(bias / stdev) * sqrt(Double(values.count))
            guard t.isFinite else { throw Statistics.rangeError }
            test = BiasTest(statistic: t, probability: 2 * (try StudentT.survival(t, df: Double(values.count - 1))))
        } else {
            test = nil
        }
        let width = options.tolerance.width
        let capability: Capability?
        if let width, stdev > 0 {
            let allocated = width * (options.tolerancePercent / 100)
            let cg = allocated / study
            let cgk = (allocated - 2 * abs(bias)) / study
            func percent(_ index: Double) -> Double? {
                let value = options.tolerancePercent / index
                return abs(value) <= 1_000_000 ? value : nil
            }
            capability = Capability(cg: cg, cgk: cgk, repeatabilityPercent: percent(cg),
                                    repeatabilityAndBiasPercent: percent(cgk))
        } else {
            capability = nil
        }
        let lines: (lower: Double, upper: Double)
        switch options.tolerance {
        case let .width(width):
            let half = width * (options.tolerancePercent / 200)
            lines = (options.reference - half, options.reference + half)
        case let .lower(limit):
            lines = stdev > 0 ? (limit, limit + (1.33 / 2) * study) : (options.reference, options.reference)
        case let .upper(limit):
            lines = stdev > 0 ? (limit - (1.33 / 2) * study, limit) : (options.reference, options.reference)
        }
        let uncertainty = try options.vda5.map { vda in
            try GageVDA5.combine([
                (.calibration, vda.calibration), (.referenceRepeatability, stdev),
                (.resolution, options.resolution.map { $0 / sqrt(12) }), (.bias, abs(bias) / sqrt(3)),
                (.linearity, vda.linearity),
                (.other, vda.otherFactors.isEmpty ? nil : vda.otherFactors.reduce(0.0, hypot))
            ], alternatives: [.referenceRepeatability, .resolution], tolerance: width, multiplier: options.multiplier)
        }
        try cancellation()
        let result = Result(column: column.name, options: options, values: data, count: values.count, mean: mean,
                            standardDeviation: stdev, studyVariation: study, bias: bias, biasTest: test,
                            capability: capability, resolutionPercent: width.flatMap { tolerance in
                                options.resolution.map { 100 * ($0 / tolerance) }
                            }, lowerLine: lines.lower, upperLine: lines.upper, vda5: uncertainty)
        try result.validate()
        return result
    }
}
