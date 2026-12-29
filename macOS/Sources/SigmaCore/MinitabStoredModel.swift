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

    static func forReport(_ run: AnalysisRun) -> Self? {
        if let stored = run.storedGeneralizedModel { return stored }
        if let result = run.binaryLogistic {
            return Self(fit: .binary(result.model), coefficients: result.coefficients.map {
                Coefficient(term: $0.term, estimate: $0.estimate, standardError: $0.standardError)
            })
        }
        if let result = run.poissonRegression {
            return Self(fit: .poisson(result.model), coefficients: result.coefficients.map {
                Coefficient(term: $0.term, estimate: $0.estimate, standardError: $0.standardError)
            })
        }
        return nil
    }

    func validate() throws {
        let width: Int
        switch fit {
        case .binary(let model): width = model.estimates.count
        case .poisson(let model): width = model.estimates.count
        }
        guard coefficients.count == width, !fit.predictors.isEmpty,
              Set(fit.predictors.map(\.id)).count == fit.predictors.count,
              coefficients.allSatisfy({ $0.estimate.isFinite && $0.standardError.isFinite && $0.standardError >= 0 })
        else { throw WorkbookReading.archiveError }
        _ = try fit.estimateEvaluator(confidence: nil, interval: fit.intervalKind)
    }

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

    private struct RowSelection: Decodable {
        let RowCt: Int
        let UseAllRows: Bool?
        let Blocks: [UInt8]?
    }

    static func diagnosticRows(from record: Data, rowCount: Int) -> IndexSet? {
        struct ModelRows: Decodable { let RowsToUse: RowSelection }
        guard let selection = try? JSONDecoder().decode(ModelRows.self, from: record).RowsToUse,
              selection.RowCt > 0, selection.RowCt <= rowCount else { return nil }
        if selection.UseAllRows == true {
            return selection.RowCt == rowCount ? IndexSet(integersIn: 0..<rowCount) : nil
        }
        guard let blocks = selection.Blocks, blocks.count.isMultiple(of: 16),
              blocks.count / 16 <= (rowCount + 63) / 64 else { return nil }
        var rows = IndexSet()
        var previousStart: UInt64 = 0
        for offset in stride(from: 0, to: blocks.count, by: 16) {
            let start = blocks[offset..<offset + 8].reversed().reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            var mask = blocks[offset + 8..<offset + 16].reversed().reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            guard start > previousStart, start <= UInt64(rowCount), (start - 1).isMultiple(of: 64), mask != 0
            else { return nil }
            previousStart = start
            while mask != 0 {
                let row = Int(start) - 1 + mask.trailingZeroBitCount
                guard row < rowCount else { return nil }
                rows.insert(row)
                mask &= mask - 1
            }
        }
        return rows.count == selection.RowCt ? rows : nil
    }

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

    private let Beta: [Double]?
    private let RandomTermPred: [Double]?
    private let RandomTermLevelCt: [Int]?
    private let G: [[Double]]?
    private let PhiAdj: [[Double]]?
    private let ErrorVariance: Double?
    private let VarianceOfVarComp: [[Double]]?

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
        case 10 where restored.randomBatchStabilityModel != nil:
            guard restored.randomBatchStabilityModel == run.randomBatchStabilityModel else { return nil }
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
        if family == 10, ModelTermList.ModelPredictors.contains(where: { $0.Random }) {
            return randomStabilityReport(in: worksheet)
        }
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
            guard members.count == term.PredictorIds.count else { return nil }
            let factors = members.filter { $0.1.isCategorical }
            let decoded: [(Double, Double)]?
            switch factors.count {
            case 0, 1:
                decoded = term.parameters(factor: factors.first?.0)
            case 2:
                guard let first = predictors.firstIndex(where: { $0.id == factors[0].1.id }),
                      let second = predictors.firstIndex(where: { $0.id == factors[1].1.id }),
                      first < second else { return nil }
                decoded = term.interactionParameters(first: factors[0].0, second: factors[1].0, binaryCoding: true)
            default:
                return nil
            }
            guard let values = decoded, parameters.count + values.count <= limit else { return nil }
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

    private func randomStabilityReport(in sheet: Worksheet) -> AnalysisRun? {
        let fields = ModelTermList.ModelPredictors
        guard ClassId == 1314, ModelType == 10, ModelAnalysisType == 10, ModelTermList.ClassId == 1315,
              fields.count == 3, fields[0].PredictorID == -1, fields[0].PredictorType == 6,
              Lambda == 1, HasWeights == false, IsMLE == false, AnalysisUnit == 0,
              !BinaryCoding, !IsEventTrial, !IsCategoricalResponse, LinkFunctionType == 0, IntervalType == 0,
              Confidence > 0, Confidence < 1, let beta = Beta, beta.count == 2, beta.allSatisfy(\.isFinite),
              let error = ErrorVariance, error > 0, error.isFinite, error == MeanSquareError,
              let spread = G, let effects = RandomTermPred, effects.allSatisfy(\.isFinite),
              let adjustment = PhiAdj, let uncertainty = VarianceOfVarComp else { return nil }
        let x = fields[1], group = fields[2]
        let columns = Dictionary(uniqueKeysWithValues: sheet.columns.map { ($0.id, $0) })
        guard let time = columns["C\(x.ColumnID)"], let batch = columns["C\(group.ColumnID)"],
              let response = columns["C\(ResponseVarId)"], response.kind == .numeric,
              Set([time.id, batch.id, response.id]).count == 3, let predictor = x.bind(column: time),
              !predictor.isCategorical, group.ClassId == 1316, group.PredictorWasFit, group.Random,
              group.PredictorType == 2, group.NestingPredictorIDs.isEmpty,
              group.DataType == 1 && batch.kind == .numeric || group.DataType == 2 && batch.kind == .text else { return nil }
        let levels = group.levels, k = levels.count
        let terms = ModelTermList.ModelTerms.map(\.PredictorIds)
        let slopes = terms.count == 4
        let expected = [[-1], [x.PredictorID], [group.PredictorID]]
        guard terms == expected + (slopes ? [[x.PredictorID, group.PredictorID]] : []),
              k >= 2, Set(levels).count == k, RandomTermLevelCt == (slopes ? [k, k] : [k]),
              effects.count == k * (slopes ? 2 : 1), spread.count == effects.count,
              spread.allSatisfy({ $0.count == effects.count }) else { return nil }
        let variances = slopes ? [spread[0][0], spread[k][k]] : [spread[0][0]]
        guard variances.allSatisfy({ $0 > 0 && $0.isFinite }),
              spread.indices.allSatisfy({ i in spread.indices.allSatisfy { j in spread[i][j] == (i == j ? variances[i/k] : 0) } })
              else { return nil }
        let rows = (0..<sheet.rowCount).filter { i in
            [time, batch, response].allSatisfy { $0.values.indices.contains(i) && $0.values[i] != .missing }
        }
        let n = rows.count
        guard n == RowsToUse.RowCt, n > 2, n <= WorkbookReading.maxCells / n,
              RowsToUse.UseAllRows == true ? n == sheet.rowCount :
                RowsToUse.Blocks == MinitabCategoryPlotWriting.rowSelection(rows)["Blocks"] as? [UInt8] else { return nil }
        let times = rows.compactMap { time.values[$0].number }
        guard times.count == n, let scale = times.map(abs).max(), scale > 0, scale.isFinite else { return nil }
        let levelIndex = Dictionary(uniqueKeysWithValues: zip(levels, levels.indices))
        var groups = Array(repeating: [Int](), count: k), residuals = [Double]()
        var design = MixedMatrix(rows: n, columns: 2)
        // Henderson's equations use y - Xβ - Zu divided by the residual weight (one here).
        for (i, row) in rows.enumerated() {
            guard let g = levelIndex[batch.values[row]], let y = response.values[row].number else { return nil }
            design[i, 0] = 1
            design[i, 1] = times[i]
            groups[g].append(i)
            residuals.append(y - beta[0] - beta[1] * times[i] - effects[g] - (slopes ? times[i] * effects[k + g] : 0))
        }
        guard !groups.contains(where: \.isEmpty), residuals.allSatisfy(\.isFinite) else { return nil }
        // Verify that the archived BLUPs still refer to these exact training rows and level ordering.
        for (g, indices) in groups.enumerated() {
            for term in variances.indices {
                let value = variances[term] / error * indices.reduce(0.0) { $0 + residuals[$1] * (term == 0 ? 1 : times[$1]) }
                let saved = effects[term*k + g]
                guard value.isFinite, abs(value - saved) <= 1e-6 * max(1, abs(saved)) else { return nil }
            }
        }
        let ratios = variances.enumerated().map { i, v in v / error * (i == 0 ? 1 : scale * scale) }
        let units = variances.indices.map { ($0 == 0 ? 1 : scale * scale) / error } + [1 / error]
        func covariance(_ values: [[Double]], units: [Double]) -> Data? {
            let size = units.count
            guard values.count == size, values.allSatisfy({ $0.count == size }) else { return nil }
            var m = MixedMatrix(rows: size, columns: size)
            for i in 0..<size { for j in 0..<size {
                let v = values[i][j]
                guard v.isFinite, abs(v - values[j][i]) <= 1e-9 * max(1, abs(v)) else { return nil }
                m[i,j] = v * units[i] * units[j]
            } }
            guard m.inversePositiveDefinite() != nil else { return nil }
            return m.packed
        }
        guard let component = covariance(uncertainty, units: units),
              let adjusted = covariance(adjustment, units: Array(repeating: 1 / sqrt(error), count: 2)),
              let average = x.Mean, average.isFinite else { return nil }
        let intercept = MixedEffectsModel.PredictionModel.Effect(label: batch.name, keyIDs: [batch.id],
            levels: levels.map { [$0] }, rows: groups)
        var random = [intercept]
        if slopes {
            random.append(.init(label: time.name + " × " + batch.name, keyIDs: [batch.id], levels: intercept.levels,
                                rows: groups, covariateIDs: [time.id], trainingMultipliers: times.map { $0 / scale }, multiplierScale: scale))
        }
        var run = AnalysisRun(title: "Сохранённая модель исследования стабильности · " + response.name,
            worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
            inputs: [response.name, time.name, batch.name], parameters: ["Случайные партии"],
            metrics: [.init("Полные наблюдения", Double(n))])
        run.randomBatchStabilityModel = .init(response: response.name, variables: [
            .init(id: time.id, name: time.name, kind: .covariate, levels: [], average: average, minimum: times.min(), maximum: times.max()),
            .init(id: batch.id, name: batch.name, kind: .random, levels: levels, average: nil, minimum: nil, maximum: nil)],
            confidence: Confidence, predictors: [predictor], terms: [], effects: random, trainingDesign: design.packed,
            centers: [0,0], scales: [1,1], beta: beta, responseCenter: 0, errorVariance: error, ratios: ratios,
            residual: residuals, componentCovariance: component, responseID: response.id, adjustedFixedCovariance: adjusted)
        return run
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
