import Accelerate
import Foundation

public enum SeriesCorrelations {
    public enum Method: String, CaseIterable, Codable, Identifiable, Sendable {
        case autocorrelation = "ACF"
        case partial = "PACF"
        case cross = "CCF"

        public var id: Self { self }

        public var title: String {
            switch self {
            case .autocorrelation: "Автокорреляция"
            case .partial: "Частичная автокорреляция"
            case .cross: "Взаимная корреляция рядов"
            }
        }
    }

    public enum Statistic: String, CaseIterable, Identifiable, Sendable {
        case coefficient = "Коэффициенты"
        case t = "t-статистики"
        case ljungBox = "Статистики Льюнга — Бокса"

        public var id: Self { self }
    }

    public struct Lag: Codable, Equatable, Identifiable, Sendable {
        public let lag: Int
        public let coefficient: Double
        public let limit: Double?
        public let t: Double?
        public let ljungBox: Double?

        public var id: Int { lag }
    }

    public struct Result: Codable, Equatable, Sendable {
        public let method: Method
        public let series: [String]
        public let sampleCount: Int
        public let firstRow: Int
        public let maxLag: Int
        public let title: String
        public let values: [Lag]

        public var availableStatistics: [Statistic] {
            switch method {
            case .autocorrelation: [.coefficient, .t, .ljungBox]
            case .partial: [.coefficient, .t]
            case .cross: [.coefficient]
            }
        }

        public func output(_ statistic: Statistic) -> Column {
            let points = method == .cross ? values[...] : values.prefix(75)
            let numbers: [Double?]
            switch statistic {
            case .coefficient: numbers = points.map(\.coefficient)
            case .t: numbers = points.map(\.t)
            case .ljungBox: numbers = points.map(\.ljungBox)
            }
            let name = statistic == .coefficient ? method.rawValue : statistic.rawValue
            return Column(id: "", name: name, kind: .numeric, values: numbers.map { $0.map(Cell.number) ?? .missing })
        }

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                        inputs: series, metrics: [], seriesCorrelations: self)
        }

        func exportTables() throws -> [MinitabProjectTable] {
            try validate()
            var headers = ["Лаг", method.rawValue]
            if method != .cross { headers += ["t", "Граница ±"] }
            if method == .autocorrelation { headers.append("Льюнг — Бокс Q") }
            guard values.count <= (WorkbookReading.maxCells - 3) / headers.count else { throw Statistics.rangeError }
            let settings = MinitabProjectTable(section: nil, title: "Условия анализа",
                headers: ["Ряды", "Наблюдений", "Начальная строка"],
                rows: [[.text(series.joined(separator: " · ")), .number(Double(sampleCount)), .number(Double(firstRow))]])
            let rows = values.map { point -> [Cell] in
                var row: [Cell] = [.number(Double(point.lag)), .number(point.coefficient)]
                if let t = point.t, let limit = point.limit { row += [.number(t), .number(limit)] }
                if let q = point.ljungBox { row.append(.number(q)) }
                return row
            }
            return [settings, MinitabProjectTable(section: nil, title: "Таблица лагов", headers: headers, rows: rows)]
        }

        func validate() throws {
            let error = SigmaError.invalid("Повреждены сохранённые корреляции временных рядов.")
            guard sampleCount >= 2, sampleCount <= WorkbookReading.maxCells,
                  (1...WorkbookReading.maxCells - sampleCount + 1).contains(firstRow),
                  (1..<sampleCount).contains(maxLag), series.count == (method == .cross ? 2 : 1),
                  values.count == (method == .cross ? 2 * maxLag + 1 : maxLag), values.count <= WorkbookReading.maxCells else {
                throw error
            }
            let start = method == .cross ? -maxLag : 1
            guard values.enumerated().allSatisfy({ index, point in
                point.lag == start + index && (-1...1).contains(point.coefficient) &&
                    (method == .cross ? point.limit == nil && point.t == nil
                     : point.limit.map { $0.isFinite && $0 > 0 } == true && point.t?.isFinite == true) &&
                    (method == .autocorrelation ? point.ljungBox.map { $0.isFinite && $0 >= 0 } == true : point.ljungBox == nil)
            }) else { throw error }
        }
    }

    public static func fit(_ method: Method, first: Column, second: Column? = nil, lags: Int? = nil,
                           title: String? = nil, cancellation: () throws -> Void = {}) throws -> Result {
        try fit(method, first: first, second: second, lags: lags, title: title, limitMultiplier: nil, cancellation: cancellation)
    }

    static func arimaResiduals(_ method: Method, column: Column, lags: Int, cancellation: () throws -> Void) throws -> Result {
        try fit(method, first: column, second: nil, lags: lags, title: nil, limitMultiplier: 2, cancellation: cancellation)
    }

    private static func fit(_ method: Method, first: Column, second: Column?, lags: Int?, title: String?,
                            limitMultiplier: Double?, cancellation: () throws -> Void) throws -> Result {
        let columns = [first] + [second].compactMap { $0 }
        guard columns.count == (method == .cross ? 2 : 1), columns.allSatisfy({ $0.kind == .numeric }) else {
            throw SigmaError.invalid("Выберите числовые столбцы временных рядов.")
        }
        let data = columns.map(\.sampleNumbers)
        let starts = data.compactMap { $0.firstIndex { $0 != nil } }
        let ends = data.compactMap { $0.lastIndex { $0 != nil } }
        guard starts.count == data.count, ends.count == data.count,
              let start = starts.max(), let end = ends.min(), end > start else {
            throw SigmaError.invalid("Нужно не менее двух наблюдений в общем интервале рядов.")
        }
        let range = start...end
        let count = range.count
        guard count <= WorkbookReading.maxCells else { throw Statistics.rangeError }
        let maximum = method == .cross ? min(count - 1, (WorkbookReading.maxCells - 1) / 2) : count - 1
        let proposed: Int
        if method == .cross { proposed = Int(sqrt(Double(count))) + 10 }
        else if count <= 240 { proposed = Int((Double(count) / 4).rounded()) }
        else { proposed = Int(sqrt(Double(count)).rounded()) + 45 }
        let maxLag = lags ?? min(maximum, max(1, proposed))
        guard (1...maximum).contains(maxLag) else { throw SigmaError.invalid("Число лагов должно быть от 1 до \(maximum).") }
        let vectors = try data.map { series -> [Double] in
            try cancellation()
            let values = series[range].compactMap { $0 }
            guard values.count == count else {
                throw SigmaError.invalid("Внутри интервала расчёта есть пропуски. Сохраните шкалу времени при их обработке.")
            }
            return try normalized(values)
        }
        let products = try lagProducts(vectors[0], second: method == .cross ? vectors[1] : nil,
                                       through: maxLag, cancellation: cancellation)
        let points: [Lag]
        switch method {
        case .autocorrelation:
            let critical = try limitMultiplier ?? StudentT.inverseSurvival(0.025, df: Double(count - 1))
            let n = Double(count)
            var sumSquares = 0.0
            var q = 0.0
            points = (1...maxLag).map { lag in
                let r = products[lag]
                let se = sqrt((1 + 2 * sumSquares) / n)
                sumSquares += r * r
                q += r * r / Double(count - lag)
                return Lag(lag: lag, coefficient: r, limit: critical * se, t: r / se, ljungBox: n * (n + 2) * q)
            }
        case .partial:
            let scale = sqrt(Double(count))
            let critical = try limitMultiplier ?? StudentT.inverseSurvival(0.025, df: Double(count - 1))
            points = try partial(products, through: maxLag, cancellation: cancellation).enumerated().map { index, r in
                Lag(lag: index + 1, coefficient: r, limit: critical / scale, t: r * scale, ljungBox: nil)
            }
        case .cross:
            points = zip(-maxLag...maxLag, products).map { lag, r in
                Lag(lag: lag, coefficient: r, limit: nil, t: nil, ljungBox: nil)
            }
        }
        let graphTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let result = Result(method: method, series: columns.map(\.name), sampleCount: count, firstRow: start + 1,
                            maxLag: maxLag, title: graphTitle.isEmpty ? method.title : graphTitle, values: points)
        try result.validate()
        return result
    }

    private static func normalized(_ values: [Double]) throws -> [Double] {
        let scaled = try CorrelationAnalysis.centered(values)
        let length = sqrt(LinearRegression.dot(scaled, scaled))
        guard length > 0, length.isFinite else {
            throw SigmaError.invalid("Для корреляции нужна вариация в каждом ряду.")
        }
        return scaled.map { $0 / length }
    }

    private static func partial(_ r: [Double], through maxLag: Int, cancellation: () throws -> Void) throws -> [Double] {
        var previous = Array(repeating: 0.0, count: maxLag)
        var current = previous
        var errorVariance = 1.0
        return try (1...maxLag).map { lag in
            try cancellation()
            let used = lag - 1
            let explained = (0..<used).reduce(0.0) { $0 + previous[$1] * r[used - $1] }
            guard errorVariance > 0 else {
                throw SigmaError.invalid("Частичная автокорреляция не определена для лага \(lag).")
            }
            let raw = (r[lag] - explained) / errorVariance
            guard raw.isFinite, abs(raw) <= 1 + 1e-9 else { throw Statistics.rangeError }
            let coefficient = max(-1, min(1, raw))
            for j in 0..<used { current[j] = previous[j] - coefficient * previous[used - 1 - j] }
            current[used] = coefficient
            swap(&current, &previous)
            errorVariance *= 1 - coefficient * coefficient
            return coefficient
        }
    }

    private static func lagProducts(_ first: [Double], second: [Double]?, through lags: Int,
                                    cancellation: () throws -> Void) throws -> [Double] {
        let range = (second == nil ? 0 : -lags)...lags
        let count = first.count
        let right = second ?? first
        if range.count <= 32_000_000 / count {
            return try first.withUnsafeBufferPointer { lhs in
                try right.withUnsafeBufferPointer { rhs in
                    try range.map { lag in
                        try cancellation()
                        var value = 0.0
                        vDSP_dotprD(lhs.baseAddress!.advanced(by: max(0, -lag)), 1,
                                    rhs.baseAddress!.advanced(by: max(0, lag)), 1, &value, vDSP_Length(count - abs(lag)))
                        return max(-1, min(1, value))
                    }
                }
            }
        }
        return try fftProducts(first, second: second, lags: range, cancellation: cancellation)
    }

    private static func fftProducts(_ first: [Double], second: [Double]?, lags: ClosedRange<Int>,
                                    cancellation: () throws -> Void) throws -> [Double] {
        // Zero-padding to at least 2n − 1 converts the circular FFT product to a linear one.
        let exponent = Int.bitWidth - (2 * first.count - 2).leadingZeroBitCount
        let size = 1 << exponent
        let order = vDSP_Length(exponent)
        guard let setup = vDSP_create_fftsetupD(order, FFTRadix(kFFTRadix2)) else { throw Statistics.rangeError }
        defer { vDSP_destroy_fftsetupD(setup) }
        func transform(_ real: inout [Double], _ imaginary: inout [Double], direction: FFTDirection) {
            real.withUnsafeMutableBufferPointer { r in
                imaginary.withUnsafeMutableBufferPointer { i in
                    var split = DSPDoubleSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                    vDSP_fft_zipD(setup, &split, 1, order, direction)
                }
            }
        }
        var real = first + Array(repeating: 0.0, count: size - first.count)
        var imaginary = Array(repeating: 0.0, count: size)
        try cancellation()
        transform(&real, &imaginary, direction: FFTDirection(FFT_FORWARD))
        if let second {
            var otherReal = second + Array(repeating: 0.0, count: size - second.count)
            var otherImaginary = Array(repeating: 0.0, count: size)
            transform(&otherReal, &otherImaginary, direction: FFTDirection(FFT_FORWARD))
            for i in real.indices {
                let a = real[i], b = imaginary[i]
                real[i] = a * otherReal[i] + b * otherImaginary[i]
                imaginary[i] = a * otherImaginary[i] - b * otherReal[i]
            }
        } else {
            for i in real.indices {
                real[i] = real[i] * real[i] + imaginary[i] * imaginary[i]
                imaginary[i] = 0
            }
        }
        try cancellation()
        transform(&real, &imaginary, direction: FFTDirection(FFT_INVERSE))
        return lags.map { lag in max(-1, min(1, real[lag < 0 ? size + lag : lag] / Double(size))) }
    }
}
