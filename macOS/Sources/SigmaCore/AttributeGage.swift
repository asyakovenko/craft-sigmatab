import Foundation

public enum AttributeGage {
    public static let title = "Атрибутивное исследование прибора"

    public enum Trials: Sendable {
        case binary, count(Int), column(Column)
    }

    public struct Options: Codable, Equatable, Sendable {
        public var lower: Double?
        public var upper: Double?
        public var useUpper = false
        public var regressionTest = false
        public var attribute: Cell?
        public var title: String?
        public var notes: [String: String] = [:]

        public init() {}
        public var limit: Double? { useUpper ? upper : lower }
    }

    public struct Part: Codable, Equatable, Identifiable, Sendable {
        public let id: Cell
        public let reference: Double
        public var accepted: Int
        public var trials: Int
        public var fraction: Double { Double(accepted) / Double(trials) }
        public var plottingProbability: Double {
            // Move interior proportions half a count toward 0.5.
            if accepted == 0 { return 0.025 }
            if accepted == trials { return 0.975 }
            if fraction == 0.5 { return 0.5 }
            return fraction + (fraction < 0.5 ? 0.5 : -0.5) / Double(trials)
        }
    }

    public struct BiasTest: Codable, Equatable, Sendable {
        public let t: Double
        public let degreesOfFreedom: Int
        public let p: Double
    }

    public struct CurvePoint: Identifiable, Sendable {
        public let id: Int
        public let reference: Double
        public let probability: Double
    }

    public struct Result: Codable, Equatable, Sendable {
        public let options: Options
        public let inputs: [String]
        public let attribute: String
        public let parts: [Part]
        public let omittedRows: Int
        public let excludedParts: Int
        public let bias: Double
        public let unadjustedRepeatability: Double
        public let repeatability: Double
        public let intercept: Double
        public let slope: Double
        public let rSquared: Double
        public let test: BiasTest?

        private var width: Double { 1 / abs(slope) }
        private var transition: Double? {
            guard let lower = options.lower, let upper = options.upper else { return nil }
            return options.useUpper ? max(lower, upper - (bias + 3 * width)) : min(upper, lower + (3 * width - bias))
        }

        public func fittedProbit(at reference: Double) -> Double {
            ((reference - (options.limit ?? 0)) + bias) * slope
        }

        public func probability(at reference: Double) -> Double {
            let fromLower = transition.map { reference < $0 } ?? !options.useUpper
            return probability(at: reference, fromLower: fromLower)
        }

        private func probability(at reference: Double, fromLower: Bool) -> Double {
            let limit = (fromLower ? options.lower : options.upper) ?? 0
            let z = ((reference - limit) + bias) / width
            return erfc((fromLower ? -z : z) / sqrt(2)) / 2
        }

        public var performanceCurve: [CurvePoint] {
            let limit = options.limit ?? 0
            let lower = options.lower ?? limit, upper = options.upper ?? limit
            let margin = (transition == nil ? 3.5 : 3) * width
            let maximum = Double.greatestFiniteMagnitude
            let left = max(-maximum, min(parts.first?.reference ?? lower, lower, lower - (bias + margin)))
            let right = min(maximum, max(parts.last?.reference ?? upper, upper, upper + (margin - bias)))
            let steps = transition == nil ? 50 : 80
            let coordinates = (0...steps).map { step in
                let fraction = Double(step) / Double(steps)
                let span = right - left
                return span.isFinite ? left.addingProduct(span, fraction) : left * (1 - fraction) + right * fraction
            }
            let points: [(Double, Bool)]
            if let transition {
                points = (coordinates.filter { $0 < transition } + [transition]).map { ($0, true) }
                    + ([transition] + coordinates.filter { $0 > transition }).map { ($0, false) }
            } else {
                points = coordinates.map { ($0, !options.useUpper) }
            }
            return points.enumerated().map { index, point in
                CurvePoint(id: index, reference: point.0, probability: probability(at: point.0, fromLower: point.1))
            }
        }

        public func report(in sheet: Worksheet) -> AnalysisRun {
            AnalysisRun(title: AttributeGage.title, worksheet: sheet.name, worksheetID: sheet.id,
                        worksheetRevision: sheet.dataRevision, inputs: inputs, metrics: [], attributeGage: self)
        }

        public var storageColumn: Column {
            let values: [Double?] = [bias, unadjustedRepeatability, repeatability, rSquared,
                                     test?.t, test.map { Double($0.degreesOfFreedom) }, test?.p]
            return Column(id: "C1", name: "Attribute Gage", kind: .numeric,
                          values: values.map { $0.map(Cell.number) ?? .missing })
        }

        func validate() throws {
            guard [bias, unadjustedRepeatability, repeatability, intercept, slope, rSquared].allSatisfy(\.isFinite),
                  repeatability > 0, unadjustedRepeatability > 0, (0...1).contains(rSquared),
                  options.useUpper ? slope < 0 : slope > 0,
                  options.limit?.isFinite == true, options.lower?.isFinite ?? true, options.upper?.isFinite ?? true,
                  options.lower.flatMap({ lower in options.upper.map { lower < $0 } }) ?? true,
                  (options.lower.map { ($0 - bias).isFinite } ?? true),
                  (options.upper.map { ($0 - bias).isFinite } ?? true),
                  (3...4).contains(inputs.count), omittedRows >= 0, excludedParts >= 0,
                  (8...WorkbookReading.maxCells).contains(parts.count),
                  Set(parts.map(\.id)).count == parts.count,
                  parts.allSatisfy({ $0.id != .missing && ($0.id.number?.isFinite ?? true) && $0.reference.isFinite
                      && (15...Int(Int32.max)).contains($0.trials) && (0...max(0, $0.trials)).contains($0.accepted) }),
                  zip(parts, parts.dropFirst()).allSatisfy({ $0.reference <= $1.reference }),
                  parts.first?.fraction == (options.useUpper ? 1 : 0),
                  parts.last?.fraction == (options.useUpper ? 0 : 1),
                  test.map({ $0.t.isFinite && (0...1).contains($0.p)
                      && $0.degreesOfFreedom == (options.regressionTest ? parts.count - 2 : 19) }) ?? true else {
                throw SigmaError.invalid("Повреждён отчёт атрибутивного исследования прибора.")
            }
        }
    }

    public static func fit(parts: Column, reference: Column, response: Column, trials: Trials,
                           options: Options, cancellation: () throws -> Void = {}) throws -> Result {
        guard let limit = options.limit, limit.isFinite,
              options.lower?.isFinite ?? true, options.upper?.isFinite ?? true,
              options.lower.flatMap({ lower in options.upper.map { lower < $0 } }) ?? true else {
            throw SigmaError.invalid("Укажите выбранный предел допуска. Нижний предел должен быть меньше верхнего.")
        }
        let trialsColumn: Column?
        let binary: Bool
        switch trials {
        case .binary: trialsColumn = nil; binary = true
        case .count: trialsColumn = nil; binary = false
        case .column(let column): trialsColumn = column; binary = false
        }
        let columns = [parts, reference, response] + [trialsColumn].compactMap { $0 }
        let rows = response.dataRowCount
        guard rows <= WorkbookReading.maxCells, reference.kind == .numeric,
              binary || response.kind == .numeric, trialsColumn?.kind != .text, trialsColumn?.kind != .dateSerial,
              columns.allSatisfy({ $0.kind != .dateSerial && $0.dataRowCount == rows }),
              Set(columns.map(\.id)).count == columns.count else {
            throw SigmaError.invalid("Укажите разные столбцы одинаковой длины. Эталоны и счётчики должны быть числами.")
        }
        guard !binary || (options.attribute != nil && options.attribute != .missing) else {
            throw SigmaError.invalid("Для отдельных испытаний укажите значение, означающее приёмку.")
        }
        var groups: [Cell: Part] = [:]
        var categories = Set<Cell>()
        var omittedRows = 0
        for row in 0..<rows {
            if row.isMultiple(of: 4096) { try cancellation() }
            guard parts.values.indices.contains(row), parts.values[row] != .missing,
                  reference.values.indices.contains(row), let target = reference.values[row].number,
                  response.values.indices.contains(row), response.values[row] != .missing else {
                omittedRows += 1
                continue
            }
            let id = parts.values[row], answer = response.values[row]
            guard target.isFinite, id.number?.isFinite ?? true, answer.number?.isFinite ?? true else {
                throw Statistics.rangeError
            }
            if binary {
                categories.insert(answer)
                guard categories.count <= 2 else { throw SigmaError.invalid("В столбце результатов нужны два значения.") }
                var group = groups[id] ?? Part(id: id, reference: target, accepted: 0, trials: 0)
                guard group.reference == target else {
                    throw SigmaError.invalid("Детали «\(id.text)» назначено несколько эталонных значений.")
                }
                group.trials += 1
                if answer == options.attribute { group.accepted += 1 }
                groups[id] = group
            } else {
                let count: Int?
                switch trials {
                case .count(let value): count = value
                case .column(let column):
                    guard column.values.indices.contains(row), column.values[row] != .missing else {
                        omittedRows += 1
                        continue
                    }
                    count = column.values[row].number.flatMap(Int.init(exactly:))
                case .binary: count = nil
                }
                guard groups[id] == nil, let count, (15...Int(Int32.max)).contains(count),
                      let accepted = answer.number.flatMap(Int.init(exactly:)), (0...count).contains(accepted) else {
                    throw SigmaError.invalid("Для каждой детали нужна одна строка, не менее 15 испытаний и целое число приёмок от 0 до числа испытаний.")
                }
                groups[id] = Part(id: id, reference: target, accepted: accepted, trials: count)
            }
        }
        if binary {
            guard categories.count == 2, let attribute = options.attribute, categories.contains(attribute),
                  groups.values.allSatisfy({ $0.trials >= 15 }) else {
                throw SigmaError.invalid("Нужны два значения результата, включая приёмку, и не менее 15 испытаний на деталь.")
            }
        }
        let sorted = groups.values.sorted {
            $0.reference == $1.reference ? Cell.levelPrecedes($0.id, $1.id) : $0.reference < $1.reference
        }
        let start = sorted.lastIndex { $0.fraction == (options.useUpper ? 1 : 0) }
        let end = sorted.firstIndex { $0.fraction == (options.useUpper ? 0 : 1) }
        guard let start, let end, end - start >= 7, sorted[start].reference < sorted[end].reference else {
            throw SigmaError.invalid("Между граничными деталями с 0% и 100% приёмок нужно не менее шести деталей.")
        }
        let used = Array(sorted[start...end])
        let origin = Statistics.origin(minimum: sorted[start].reference, maximum: sorted[end].reference)
        let predictor = Column(id: "C1", name: reference.name, kind: .numeric, values: used.map { .number($0.reference - origin) })
        let probit = Column(id: "C2", name: "Пробит", kind: .numeric,
                            values: used.map { .number(Statistics.normalQuantile($0.plottingProbability)) })
        let line = try LinearRegression.fit(response: probit, predictors: [predictor], cancellation: cancellation)
        guard line.coefficients.count == 2 else { throw Statistics.rangeError }
        let offset = line.coefficients[0].estimate, slope = line.coefficients[1].estimate
        let intercept = offset.addingProduct(-origin, slope)
        guard options.useUpper ? slope < 0 : slope > 0 else {
            throw SigmaError.invalid("Направление подогнанной линии не соответствует выбранному пределу допуска.")
        }
        let bias = (limit - origin) + offset / slope
        let width = (Statistics.normalQuantile(0.995) - Statistics.normalQuantile(0.005)) / abs(slope)
        let statistic: Double?
        let df: Int
        if options.regressionTest {
            let mean = try line.model.predict([.number(limit - origin)])
            statistic = mean.standardError > 0 ? mean.value / mean.standardError : nil
            df = line.errorDF
        } else {
            statistic = used.count == 8 && used.allSatisfy({ $0.trials == 20 })
                ? sqrt(37) * slope * bias * 1.08 : nil
            df = 19
        }
        let test = try statistic.map { BiasTest(t: $0, degreesOfFreedom: df, p: 2 * (try StudentT.survival(abs($0), df: Double(df)))) }
        let result = Result(options: options, inputs: columns.map(\.name), attribute: options.attribute?.text ?? "Приёмка",
                            parts: used, omittedRows: omittedRows, excludedParts: sorted.count - used.count,
                            bias: bias, unadjustedRepeatability: width, repeatability: width / 1.08,
                            intercept: intercept, slope: slope, rSquared: line.rSquared, test: test)
        try result.validate()
        return result
    }
}

extension AttributeGage.Result: TabularReport {
    var exportTables: [MinitabProjectTable] {
        func number(_ value: Double?) -> Cell { value.map(Cell.number) ?? .missing }
        var conditions: [[Cell]] = [
            [.text("Атрибут"), .text(attribute)], [.text("Детали"), .number(Double(parts.count))],
            [.text("Исключено деталей"), .number(Double(excludedParts))],
            [.text("Пропущено строк"), .number(Double(omittedRows))],
            [.text("Выбранный предел"), .text(options.useUpper ? "USL" : "LSL")],
            [.text("LSL"), number(options.lower)], [.text("USL"), number(options.upper)]
        ]
        for (key, value) in options.notes.sorted(by: { $0.key < $1.key }) {
            conditions.append([.text(key), .text(value)])
        }
        let estimates: [(String, Double)] = [
            ("Смещение", bias), ("Повторяемость до поправки", unadjustedRepeatability),
            ("Повторяемость", repeatability), ("Свободный член", intercept), ("Наклон", slope), ("R²", rSquared)
        ]
        let title = options.regressionTest ? "Регрессионная проверка смещения" : "Проверка смещения по AIAG"
        var tables = [
            MinitabProjectTable(section: nil, title: "Условия исследования", headers: ["Параметр", "Значение"], rows: conditions),
            .init(section: nil, title: "Оценки", headers: ["Показатель", "Значение"],
                  rows: estimates.map { [.text($0.0), .number($0.1)] })
        ]
        if let test {
            tables.append(.init(section: nil, title: title, headers: ["t", "df", "p"],
                                rows: [[.number(test.t), .number(Double(test.degreesOfFreedom)), .number(test.p)]]))
        } else {
            let reason = options.regressionTest ? "Нулевая остаточная вариация" : "Нужно восемь деталей по 20 испытаний"
            tables.append(.init(section: nil, title: title, headers: ["Причина пропуска"], rows: [[.text(reason)]]))
        }
        return tables
    }
}
