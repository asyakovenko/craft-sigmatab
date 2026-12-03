import Foundation

public struct StoredGeneralizedModel: Codable, Equatable, Sendable {
    public enum Fit: Codable, Equatable, Sendable {
        case binary(BinaryLogistic.Model)
        case poisson(PoissonRegression.Model)
    }

    public struct Coefficient: Codable, Equatable, Sendable {
        public let term: String
        public let estimate: Double
        public let standardError: Double
    }

    public let fit: Fit
    public let coefficients: [Coefficient]

    public func bounds(for coefficient: Coefficient) -> (lower: Double?, upper: Double?) {
        let kind = fit.intervalKind
        let margin = kind.criticalValue(fit.confidence) * coefficient.standardError
        let lower = coefficient.estimate - margin
        let upper = coefficient.estimate + margin
        return (kind.includesLower && lower.isFinite ? lower : nil,
                kind.includesUpper && upper.isFinite ? upper : nil)
    }
}

struct MinitabStoredModel: Decodable {
    struct Entry: Decodable {
        let path: String
        let reference: String?
        let model: MinitabStoredModel?

        init(from decoder: any Decoder) throws {
            path = decoder.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: "/")
            reference = try? decoder.singleValueContainer().decode(String.self)
            model = reference == nil ? try? MinitabStoredModel(from: decoder) : nil
        }
    }

    struct Collection: Decodable {
        let entries: [Entry]

        init(from decoder: any Decoder) throws {
            if let array = try? decoder.singleValueContainer().decode([Entry].self) {
                entries = array
            } else {
                entries = [try Entry(from: decoder)]
            }
        }
    }

    private struct TermList: Decodable {
        let ClassId: Int
        let ModelPredictors: [Predictor]
        let ModelTerms: [Term]
    }

    private struct Predictor: Decodable {
        let ClassId: Int
        let PredictorID: Int
        let ColumnID: Int
        let PredictorType: Int
        let PredictorWasFit: Bool
        let DataType: Int
        let TextLevels: [String]
        let NumericLevels: [Double]
        let CodingLevelIndex: Int
        let Mean: Double?
        let Random: Bool
        let NestingPredictorIDs: [Int]

        var levels: [Cell] {
            if DataType == 1, TextLevels.isEmpty { return NumericLevels.map(Cell.number) }
            if DataType == 2, NumericLevels.isEmpty { return TextLevels.map(Cell.text) }
            return []
        }

        func bind(column: Column, generalLinear: Bool = false, binaryCoding: Bool = true) -> RegressionPredictor? {
            guard ClassId == 1316, PredictorWasFit, !Random, NestingPredictorIDs.isEmpty else { return nil }
            if PredictorType == (generalLinear ? 3 : 1) {
                guard column.kind == .numeric, DataType == 1, TextLevels.isEmpty, NumericLevels.isEmpty,
                      CodingLevelIndex == -1 else { return nil }
                return RegressionPredictor(id: column.id, name: column.name, levels: [], coding: nil, nested: nil)
            }
            var levels = levels
            guard PredictorType == 2,
                  (DataType == 1 && column.kind == .numeric || DataType == 2 && column.kind == .text),
                  (2...LikelihoodRegression.maxParameters).contains(levels.count),
                  Set(levels).count == levels.count,
                  levels.allSatisfy({ $0.number.map { $0.isFinite && $0 != WorkbookReading.minitabMissingNumber } ?? true }) else { return nil }
            if !binaryCoding {
                guard CodingLevelIndex == -1 else { return nil }
                return RegressionPredictor(id: column.id, name: column.name, levels: levels, coding: .effects, nested: nil)
            }
            guard levels.indices.contains(CodingLevelIndex) else { return nil }
            let reference = levels.remove(at: CodingLevelIndex)
            return RegressionPredictor(id: column.id, name: column.name, levels: [reference] + levels,
                                       coding: .reference, nested: nil)
        }
    }

    private struct Term: Decodable {
        let ClassId: Int
        let PredictorIds: [Int]
        let Coefficients: [Double]
        let SECoef: [Double]
        let Expanded: [Bool]
        let TermLevelLabels: [String]
        let UncodedCoefficients: [Double]
        let SEUncodedCoef: [Double]
        let IgnoredLevels: [String]

        // Minitab stores the full interaction grid, including dependent coefficients at constrained levels.
        func interactionParameters(first: Predictor, second: Predictor, binaryCoding: Bool) -> [(Double, Double)]? {
            let left = first.levels, right = second.levels
            guard ClassId == 1317, UncodedCoefficients.isEmpty, SEUncodedCoef.isEmpty, IgnoredLevels.isEmpty,
                  !right.isEmpty, left.count <= Expanded.count / right.count,
                  left.count * right.count == Expanded.count, TermLevelLabels.count == Expanded.count,
                  Coefficients.count == Expanded.count, SECoef.count == Expanded.count,
                  Coefficients.allSatisfy(\.isFinite), SECoef.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return nil }
            let constrainedRow = binaryCoding ? first.CodingLevelIndex : left.count - 1
            let constrainedColumn = binaryCoding ? second.CodingLevelIndex : right.count - 1
            guard left.indices.contains(constrainedRow), right.indices.contains(constrainedColumn) else { return nil }
            var rowSums = Array(repeating: 0.0, count: left.count)
            var columnSums = Array(repeating: 0.0, count: right.count)
            var independent: [(Double, Double)] = []
            for i in left.indices {
                for j in right.indices {
                    let k = i * right.count + j
                    let constrained = i == constrainedRow || j == constrainedColumn
                    let label = TermLevelLabels[k]
                    func matches(_ text: Substring, _ value: Cell) -> Bool {
                        if let number = value.number { return Double(text) == number || text == value.text }
                        return text == value.text
                    }
                    guard Expanded[k] == constrained, label.indices.contains(where: { split in
                        label[split] == " " && matches(label[..<split], left[i]) && matches(label[label.index(after: split)...], right[j])
                    }) else { return nil }
                    if binaryCoding && constrained && (Coefficients[k] != 0 || SECoef[k] != 0) { return nil }
                    rowSums[i] += Coefficients[k]
                    columnSums[j] += Coefficients[k]
                    if !constrained { independent.append((Coefficients[k], SECoef[k])) }
                }
            }
            if !binaryCoding {
                let tolerance = 1e-8 * max(1, Coefficients.map(abs).max() ?? 0)
                guard (rowSums + columnSums).allSatisfy({ abs($0) <= tolerance }) else { return nil }
            }
            return independent
        }

        func parameters(factor: Predictor?, binaryCoding: Bool = true) -> [(Double, Double)]? {
            guard ClassId == 1317, UncodedCoefficients.isEmpty, SEUncodedCoef.isEmpty, IgnoredLevels.isEmpty,
                  Coefficients.count == SECoef.count, Coefficients.count == Expanded.count,
                  Coefficients.allSatisfy(\.isFinite), SECoef.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return nil }
            if let factor {
                let constrained = binaryCoding ? factor.CodingLevelIndex : Expanded.count - 1
                let labelsMatch: Bool
                if factor.DataType == 1 {
                    labelsMatch = TermLevelLabels == factor.levels.map(\.text)
                        || (TermLevelLabels.count == factor.NumericLevels.count
                            && TermLevelLabels.compactMap { Double($0) } == factor.NumericLevels)
                } else {
                    labelsMatch = TermLevelLabels == factor.TextLevels
                }
                guard labelsMatch, Expanded.count == TermLevelLabels.count,
                      Expanded.indices.filter({ Expanded[$0] }) == [constrained] else { return nil }
                if binaryCoding {
                    guard Coefficients[constrained] == 0, SECoef[constrained] == 0 else { return nil }
                } else {
                    let magnitude = Coefficients.map(abs).max() ?? 0
                    guard abs(Coefficients.reduce(0, +)) <= 1e-8 * max(1, magnitude) else { return nil }
                }
            } else {
                guard Expanded == [false], TermLevelLabels.isEmpty else { return nil }
            }
            return Expanded.indices.filter { !Expanded[$0] }.map { (Coefficients[$0], SECoef[$0]) }
        }
    }

    private struct RowSelection: Decodable { let RowCt: Int }

    private let ClassId: Int
    private let ModelType: Int
    private let ModelAnalysisType: Int
    private let LinkFunctionType: Int
    private let IntervalType: Int
    private let BinaryCoding: Bool
    private let IsEventTrial: Bool
    private let IsCategoricalResponse: Bool
    private let FirstCateRespLevel: String
    private let EventSubscript: Int
    private let ResponseVarId: Int
    private let Confidence: Double
    private let ErrorDF: Int
    private let RowsToUse: RowSelection
    private let ModelTermList: TermList
    private let CovarianceMatrix: [[Double]]
    private let UncodedCovarianceMatrix: [[Double]]
    private let AnalysisUnit: Int?
    private let MeanSquareError: Double?
    private let HasWeights: Bool?
    private let Lambda: Double?
    private let IsMLE: Bool?
    private let CountsVarId: Int?
    private let WeightsVarId: Int?

    static func restore(_ declarations: [(Entry, Int)], objects: [Entry], sheetURI: String,
                        worksheet: Worksheet, archive: Any? = nil) -> [AnalysisRun] {
        let prefix = "/\(sheetURI)/"
        let entries = Dictionary(uniqueKeysWithValues: objects.map { (prefix + $0.path, $0) })
        var restored = Set<String>()
        return declarations.compactMap { declaration, family in
            var current = declaration
            var visited = Set<String>()
            while let reference = current.reference {
                let key = reference.hasPrefix("/") ? reference : "/" + reference
                guard visited.count < 32, visited.insert(key).inserted, let next = entries[key] else { return nil }
                current = next
            }
            guard !restored.contains(current.path),
                  var run = current.model?.report(family: family, worksheet: worksheet) else { return nil }
            if let archive,
               let record = value(at: current.path, in: archive) as? [String: Any],
               let bytes = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]),
               bytes.count <= WorkbookReading.maxFile {
                switch family {
                case 2, 11: run.minitabResponseSurfaceRecord = bytes
                case 1, 5, 8, 10: run.minitabLinearRegressionRecord = bytes
                case 7, 9: run.minitabGeneralizedRecord = bytes
                default: break
                }
            }
            restored.insert(current.path)
            return run
        }
    }

    private static func value(at path: String, in archive: Any) -> Any? {
        var current: Any? = archive
        for segment in path.split(separator: "/") {
            if let object = current as? [String: Any] {
                current = object[String(segment)]
            } else if let array = current as? [Any], let index = Int(segment), array.indices.contains(index) {
                current = array[index]
            } else { return nil }
        }
        return current
    }

    static func retainedRecord(_ run: AnalysisRun, sheet: Worksheet) -> [String: Any]? {
        guard let bytes = run.minitabResponseSurfaceRecord ?? run.minitabLinearRegressionRecord ?? run.minitabGeneralizedRecord,
              bytes.count <= WorkbookReading.maxFile,
              let decoded = try? JSONDecoder().decode(Self.self, from: bytes),
              let restored = decoded.report(family: decoded.ModelType, worksheet: sheet) else { return nil }
        switch decoded.ModelType {
        case 7, 9:
            guard let saved = run.storedGeneralizedModel, restored.storedGeneralizedModel == saved else { return nil }
        case 1, 2, 5, 8, 10, 11:
            guard case .linear(var model, _)? = restored.predictionFit,
                  case .linear(let saved, _)? = run.predictionFit else { return nil }
            if saved.responseColumnID == nil { model.responseColumnID = nil }
            if saved.comparisonErrorDF == nil { model.comparisonErrorDF = nil }
            guard model == saved else { return nil }
        default:
            return nil
        }
        return (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any]
    }

    static func canReadRecord(_ bytes: Data, family: Int, worksheet: Worksheet) -> Bool {
        guard let decoded = try? JSONDecoder().decode(Self.self, from: bytes) else { return false }
        return decoded.report(family: family, worksheet: worksheet) != nil
    }

    private func report(family: Int, worksheet: Worksheet) -> AnalysisRun? {
        if [1, 2, 5, 8, 10, 11].contains(family) { return leastSquaresReport(family: family, worksheet: worksheet) }
        guard family == 7 || family == 9 else { return nil }
        let binary = family == 7
        let limit = LikelihoodRegression.maxParameters
        let columns = Dictionary(uniqueKeysWithValues: worksheet.columns.map { ($0.id, $0) })
        guard ClassId == 1314, ModelType == family, ModelTermList.ClassId == 1315,
              ModelAnalysisType == (binary ? 7 : 8),
              let interval = PredictionIntervalKind(rawValue: IntervalType),
              BinaryCoding, !IsEventTrial, IsCategoricalResponse == binary,
              Confidence > 0, Confidence < 1, UncodedCovarianceMatrix.isEmpty,
              let response = columns["C\(ResponseVarId)"],
              RowsToUse.RowCt > 0, RowsToUse.RowCt <= worksheet.rowCount, ErrorDF >= 0 else { return nil }
        let rawPredictors = ModelTermList.ModelPredictors
        let rawTerms = ModelTermList.ModelTerms
        guard (2...limit).contains(rawPredictors.count), (2...limit).contains(rawTerms.count),
              let constant = rawPredictors.first, constant.ClassId == 1316, constant.PredictorID == -1,
              constant.ColumnID == 0, constant.PredictorType == 6,
              rawTerms.first?.PredictorIds == [-1], let intercept = rawTerms.first?.parameters(factor: nil) else { return nil }

        var predictors: [RegressionPredictor] = []
        var bound: [Int: (Predictor, RegressionPredictor)] = [:]
        for predictor in rawPredictors.dropFirst() {
            guard predictor.PredictorID >= 0, response.id != "C\(predictor.ColumnID)",
                  let column = columns["C\(predictor.ColumnID)"], let decoded = predictor.bind(column: column),
                  bound.updateValue((predictor, decoded), forKey: predictor.PredictorID) == nil else { return nil }
            predictors.append(decoded)
        }

        var terms: [RegressionTerm] = []
        var parameters = intercept
        for term in rawTerms.dropFirst() {
            guard (1...limit).contains(term.PredictorIds.count) else { return nil }
            let members = term.PredictorIds.compactMap { bound[$0] }
            let factors = members.filter { $0.1.isCategorical }
            // shortcut: compound categories need evidence for their stored expansion order.
            guard members.count == term.PredictorIds.count, factors.count <= 1,
                  let values = term.parameters(factor: factors.first?.0), parameters.count + values.count <= limit else { return nil }
            terms.append(RegressionTerm(members.map { $0.1.id }))
            parameters += values
        }
        let width = parameters.count
        let error = SigmaError.invalid("Неподдерживаемая структура сохранённой модели Minitab.")
        guard let design = try? RegressionDesign(predictors: predictors, terms: [], limit: limit,
                                                 limitError: error, explicitTerms: terms),
              design.names.count == width, let covariance = covariance(for: parameters.map { $0.1 })?.packed else { return nil }

        let coefficients = zip(design.names, parameters).map {
            StoredGeneralizedModel.Coefficient(term: $0, estimate: $1.0, standardError: $1.1)
        }
        let savedInterval = interval == .twoSided ? nil : interval
        let estimates = parameters.map { $0.0 }
        let centers = Array(repeating: 0.0, count: width), scales = Array(repeating: 1.0, count: width)
        let fit: StoredGeneralizedModel.Fit
        let familyTitle: String
        let link: String
        if binary {
            let binaryLink: BinaryLogistic.Link? = switch LinkFunctionType {
            case 1: .logit
            case 2: .normit
            case 3: .gompit
            default: nil
            }
            guard let binaryLink, EventSubscript == 1, !FirstCateRespLevel.isEmpty else { return nil }
            let event: Cell
            switch response.kind {
            case .numeric:
                guard let value = Double(FirstCateRespLevel), value == 0 || value == 1 else { return nil }
                event = .number(value)
            case .text:
                event = .text(FirstCateRespLevel)
            default:
                return nil
            }
            let model = BinaryLogistic.Model(response: response.name, event: event, predictors: predictors,
                confidence: Confidence, terms: [], explicitTerms: terms, centers: centers, scales: scales,
                estimates: estimates, covariance: covariance, savedLink: binaryLink, responseColumnID: response.id, savedIntervalKind: savedInterval)
            fit = .binary(model)
            familyTitle = "Бинарная логистическая модель"
            link = model.link.rawValue
        } else {
            let poissonLink: PoissonRegression.Link? = switch LinkFunctionType {
            case 4: .log
            case 5: .sqrt
            case 7: .identity
            default: nil
            }
            guard let poissonLink, response.kind == .numeric else { return nil }
            let model = PoissonRegression.Model(response: response.name, predictors: predictors, confidence: Confidence,
                link: poissonLink, terms: [], explicitTerms: terms, centers: centers, scales: scales,
                estimates: estimates, covariance: covariance, responseColumnID: response.id, savedIntervalKind: savedInterval)
            fit = .poisson(model)
            familyTitle = "Модель Пуассона"
            link = model.link.rawValue
        }
        let stored = StoredGeneralizedModel(fit: fit, coefficients: coefficients)
        var options = [familyTitle, link, "Доверие \(Confidence.formatted(.percent))"]
        if interval != .twoSided { options.append(interval.title + " ДИ") }
        return AnalysisRun(title: "Модель Minitab · \(response.name)", worksheet: worksheet.name,
            worksheetID: worksheet.id, worksheetRevision: worksheet.dataRevision, inputs: [response.name],
            parameters: options,
            metrics: [AnalysisMetric("Строк в исходной модели", Double(RowsToUse.RowCt)),
                      AnalysisMetric("Остаточные степени свободы", Double(ErrorDF))], storedGeneralizedModel: stored)
    }

    private func leastSquaresReport(family: Int, worksheet: Worksheet) -> AnalysisRun? {
        let stability = family == 10
        let screening = family == 11
        let factorial = family == 1, surface = family == 2 || screening, glm = family == 8
        let variability = factorial && ModelAnalysisType == 2
        let expectedAnalysis = stability ? 10 : screening ? 11 : factorial ? (variability ? 2 : 1) : surface ? 4 : glm ? 6 : 5
        let coded = factorial || surface
        let limit = LikelihoodRegression.maxParameters
        let columns = Dictionary(uniqueKeysWithValues: worksheet.columns.map { ($0.id, $0) })
        let rawTerms = ModelTermList.ModelTerms
        let rawPredictors = ModelTermList.ModelPredictors
        // The stored covariance is (X'X)^-1 before MSE scaling.
        guard ClassId == 1314, ModelType == family, ModelAnalysisType == expectedAnalysis, ModelTermList.ClassId == 1315,
              AnalysisUnit == (coded || stability ? 0 : 1), LinkFunctionType == 0, IntervalType == 0,
              stability ? !BinaryCoding : (glm || BinaryCoding != coded), !IsEventTrial, !IsCategoricalResponse, HasWeights == variability,
              let errorVariance = MeanSquareError, errorVariance.isFinite, errorVariance > 0,
              let power = Lambda, power.isFinite, surface || (power == (variability ? 0 : 1) && UncodedCovarianceMatrix.isEmpty),
              let response = columns["C\(ResponseVarId)"], response.kind == .numeric,
              Confidence > 0, Confidence < 1, ErrorDF > 0, RowsToUse.RowCt <= worksheet.rowCount,
              (2...limit).contains(rawTerms.count), (2...limit).contains(rawPredictors.count),
              Set(rawPredictors.map(\.PredictorID)).count == rawPredictors.count,
              let constant = rawPredictors.first, constant.ClassId == 1316, constant.PredictorType == 6,
              constant.PredictorID == -1, constant.ColumnID == 0, rawTerms[0].PredictorIds == [-1] else { return nil }
        var countsColumn: String?
        if variability {
            guard IsMLE == false, WeightsVarId == 0, let id = CountsVarId, let counts = columns["C\(id)"],
                  counts.kind == .numeric, counts.id != response.id else { return nil }
            countsColumn = counts.id
        }
        var predictors: [RegressionPredictor] = []
        var bound: [Int: (Predictor, RegressionPredictor)] = [:]
        var coding: [String: LinearRegressionModel.InputCoding] = [:]
        var averages: [String: Double] = [:]
        for field in rawPredictors.dropFirst() where field.PredictorWasFit {
            guard field.PredictorID >= 0,
                  let column = columns["C\(field.ColumnID)"], column.id != response.id else { return nil }
            let predictor: RegressionPredictor
            if coded && !(factorial && field.PredictorType == 3) {
                guard field.ClassId == 1316, field.PredictorType == 1, field.CodingLevelIndex == -1,
                      !field.Random, field.NestingPredictorIDs.isEmpty else { return nil }
                if column.kind == .numeric, field.DataType == 1, field.TextLevels.isEmpty, field.NumericLevels.count == 2,
                   let transform = LinearRegressionModel.InputCoding(low: field.NumericLevels[0], high: field.NumericLevels[1]) {
                    coding[column.id] = transform
                    predictor = .init(id: column.id, name: column.name, levels: [], coding: nil, nested: nil)
                } else if factorial, column.kind == .text, field.DataType == 2, field.NumericLevels.isEmpty,
                          field.TextLevels.count == 2, Set(field.TextLevels).count == 2 {
                    // Effects coding uses +1 for the first level. Factorial design stores the low (−1) level first.
                    predictor = .init(id: column.id, name: column.name, levels: field.TextLevels.reversed().map(Cell.text),
                                      coding: .effects, nested: nil)
                } else {
                    return nil
                }
            } else {
                guard let decoded = field.bind(column: column, generalLinear: glm || factorial, binaryCoding: BinaryCoding) else { return nil }
                if (glm || factorial), !decoded.isCategorical {
                    guard let average = field.Mean, average.isFinite, average != WorkbookReading.minitabMissingNumber else { return nil }
                    averages[column.id] = average
                }
                predictor = decoded
            }
            bound[field.PredictorID] = (field, predictor)
            predictors.append(predictor)
        }
        var terms: [RegressionTerm] = []
        var estimates: [Double] = [], errors: [Double] = []
        for (index, term) in rawTerms.enumerated() {
            let members = index == 0 ? [] : term.PredictorIds.compactMap { bound[$0] }
            if index > 0 {
                guard (1...(surface ? 2 : limit)).contains(members.count), members.count == term.PredictorIds.count else { return nil }
                terms.append(RegressionTerm(members.map { $0.1.id }))
            }
            if coded {
                guard term.ClassId == 1317, term.Expanded == [false], term.TermLevelLabels.isEmpty,
                      term.IgnoredLevels.isEmpty, term.Coefficients.count == 1, term.SECoef.count == 1,
                      term.Coefficients[0].isFinite, term.SECoef[0].isFinite, term.SECoef[0] > 0 else { return nil }
                estimates.append(term.Coefficients[0])
                errors.append(term.SECoef[0])
            } else {
                let factors = members.filter { $0.1.isCategorical }
                let parameters: [(Double, Double)]?
                if factors.count <= 1 {
                    parameters = term.parameters(factor: factors.first?.0, binaryCoding: BinaryCoding)
                } else {
                    guard glm, factors.count == 2,
                          let a = predictors.firstIndex(where: { $0.id == factors[0].1.id }),
                          let b = predictors.firstIndex(where: { $0.id == factors[1].1.id }), a < b else { return nil }
                    parameters = term.interactionParameters(first: factors[0].0, second: factors[1].0, binaryCoding: BinaryCoding)
                }
                guard let values = parameters, estimates.count + values.count <= limit else { return nil }
                estimates += values.map { $0.0 }
                errors += values.map { $0.1 }
            }
        }
        let width = estimates.count
        let error = SigmaError.invalid("Повреждена сохранённая регрессионная модель.")
        guard width < RowsToUse.RowCt, ErrorDF <= RowsToUse.RowCt - width,
              !coded || ErrorDF == RowsToUse.RowCt - width,
              Set(terms.flatMap(\.predictorIDs)) == Set(predictors.map(\.id)),
              let layout = try? RegressionDesign(predictors: predictors, terms: [], limit: width,
                                                 limitError: error, explicitTerms: terms), layout.names.count == width,
              covariance(for: errors, errorVariance: errorVariance) != nil,
              var model = try? LinearRegressionModel.restoredLeastSquares(response: response.name, predictors: predictors, terms: terms,
                    coefficients: estimates, inverseCrossProduct: CovarianceMatrix, confidence: Confidence, errorDF: ErrorDF,
                    meanSquareError: errorVariance, coding: coded ? coding : nil, responsePower: power == 1 ? nil : power)
              else { return nil }
        var parameters = ["Доверие \(Confidence.formatted(.percent))"]
        if coded { parameters.insert("Коэффициенты в кодированных единицах", at: 0) }
        if power != 1 { parameters.append(power == 0 ? "Отклик преобразован натуральным логарифмом" : "Преобразование Бокса — Кокса, λ = \(power.formatted())") }
        let title = stability ? "Сохранённая модель исследования стабильности" : variability ? "Сохранённая модель вариации" : screening ? "Сохранённая модель отсеивающего плана"
            : factorial ? "Сохранённая модель факторного плана"
            : surface ? "Модель поверхности отклика" : glm ? "Сохранённая общая линейная модель" : "Модель линейной регрессии"
        var run = AnalysisRun(title: "\(title) · \(response.name)", worksheet: worksheet.name,
                              worksheetID: worksheet.id, worksheetRevision: worksheet.dataRevision,
                              inputs: [response.name] + predictors.map(\.name), parameters: parameters,
                              metrics: [AnalysisMetric("Строк в исходной модели", Double(RowsToUse.RowCt)),
                                        AnalysisMetric("Остаточные степени свободы", Double(ErrorDF)),
                                        AnalysisMetric("S на шкале модели", sqrt(errorVariance))])
        model.responseColumnID = response.id
        model.variabilityCountsColumnID = countsColumn
        if !averages.isEmpty { model.comparisonCovariateMeans = averages }
        if factorial { run.storedFactorialRegression = model }
        else if surface { run.storedResponseSurface = model }
        else { run.storedLinearRegression = model }
        if stability { run.fixedBatchStabilityModel = true }
        if screening { run.definitiveScreening = true }
        run.minitabTables = [.init(section: "Коэффициенты", title: nil, headers: ["Член модели", "Оценка", "SE"],
                                   rows: estimates.indices.map { [.text(layout.names[$0]), .number(estimates[$0]), .number(errors[$0])] })]
        return run
    }

    private func covariance(for standardErrors: [Double], errorVariance: Double = 1) -> MixedMatrix? {
        let width = standardErrors.count
        guard CovarianceMatrix.count == width, CovarianceMatrix.allSatisfy({ $0.count == width }) else { return nil }
        var covariance = MixedMatrix(rows: width, columns: width)
        for row in 0..<width {
            let diagonal = errorVariance * CovarianceMatrix[row][row]
            let error = standardErrors[row] * standardErrors[row]
            guard diagonal.isFinite, diagonal > 0, error.isFinite, abs(diagonal - error) <= 1e-7 * diagonal else { return nil }
            for column in 0...row {
                let a = CovarianceMatrix[row][column], b = CovarianceMatrix[column][row]
                guard a.isFinite, b.isFinite, abs(a - b) <= 1e-10 * max(abs(a), abs(b)) else { return nil }
                covariance[row, column] = a
                covariance[column, row] = a
            }
        }
        guard covariance.inversePositiveDefinite() != nil else { return nil }
        return covariance
    }
}
