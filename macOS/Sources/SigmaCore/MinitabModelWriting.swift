import Foundation

enum MinitabModelWriting {
    static func responseID(_ response: (id: String?, name: String), in sheet: Worksheet) -> String? {
        response.id ?? sheet.columns.first { $0.name.caseInsensitiveCompare(response.name) == .orderedSame }?.id
    }

    private static func leastSquaresRecord(_ run: AnalysisRun, sheet: Worksheet) -> [String: Any]? {
        let fitted = run.regression ?? run.factorialAnalysis?.fit
        let stability = run.fixedBatchStabilityModel == true
        let factorial = run.factorialPredictionModel != nil
        // MLE has a different saved information matrix and interval convention.
        guard fitted?.model.variabilityUsesMLE != true, run.factorialPredictionModel?.variabilityUsesMLE != true else { return nil }
        let counts = run.factorialPredictionModel?.variabilityCountsColumnID
        let variability = counts != nil
        let screening = run.definitiveScreening == true
        let screeningPlan = sheet.responseSurfacePlan
        if screening, screeningPlan?.kind != .definitiveScreening || screeningPlan?.columns.coded != false { return nil }
        let layout = factorial ? sheet.factorialLayout : nil
        let plackettBurman = layout?.plackettBurmanRuns != nil
        let factorLetters = plackettBurman ? DefinitiveScreeningDesign.factorNames : TwoLevelFactorial.letters
        if factorial, layout?.coded != false || layout?.isGeneralFull == true { return nil }
        let surface = run.responseSurface == true || run.storedResponseSurface != nil
        let glm = !surface && run.isGeneralLinearModel
        let coded = surface || factorial
        let family = stability ? 10 : screening ? 11 : factorial ? 1 : surface ? 2 : glm ? 8 : 5
        let columns = Dictionary(uniqueKeysWithValues: sheet.columns.map { ($0.id, $0) })
        var countsID = -1
        if variability {
            guard let counts, let column = columns[counts], column.kind == .numeric,
                  let number = Int(counts.dropFirst()), number > 0,
                  column.values.allSatisfy({ $0.number.map { $0 >= 2 && Int(exactly: $0) != nil } == true })
            else { return nil }
            countsID = number
        }
        guard let model = run.storedResponseSurface ?? run.storedLinearRegression ?? run.factorialPredictionModel ?? fitted?.model,
              let coding = coded ? model.surfaceCoding : [:],
              variability || model.weightColumn == nil,
              model.factorialProjection == nil, model.intervalKind == .twoSided, !model.predictors.isEmpty,
              model.predictors.allSatisfy({ !$0.isCategorical || ((glm || factorial || stability) && $0.nested == nil) }),
              surface ? model.predictors.count <= (screening ? 48 : 15)
                  : (variability ? model.responsePower == 0 : model.responsePower == nil),
              let parameters = model.leastSquaresExportParameters(),
              let design = try? RegressionDesign(predictors: model.predictors, terms: model.additionalTerms ?? [],
                                                 limit: LikelihoodRegression.maxParameters, limitError: Statistics.rangeError,
                                                 explicitTerms: model.explicitTerms),
              design.names.count == parameters.estimates.count,
              let response = model.responseColumnID.flatMap({ columns[$0] }) ?? sheet.columns.first(where: { $0.name == model.response }),
              let responseID = Int(response.id.dropFirst()),
              let errorDF = fitted?.errorDF ?? model.comparisonErrorDF ?? run.metrics.first(where: { $0.name == "Остаточные степени свободы" }).flatMap({ Int(exactly: $0.value) }),
              errorDF > 0 else { return nil }
        let rows: [Int]
        if stability {
            guard let inputIDs = run.minitabSourceColumns else { return nil }
            let inputs = inputIDs.prefix(3).compactMap { columns[$0] }
            guard inputs.count == min(3, inputIDs.count) else { return nil }
            rows = (0..<sheet.rowCount).filter { i in inputs.allSatisfy { $0.values.indices.contains(i) && $0.values[i] != .missing } }
        } else if family == 5, let fitted {
            guard fitted.observations.allSatisfy({ $0.row > 0 && $0.row <= sheet.rowCount }) else { return nil }
            rows = fitted.observations.map { $0.row - 1 }
        } else {
            rows = Array(0..<sheet.rowCount)
        }
        guard rows.count - parameters.estimates.count == errorDF,
              let included = rowSelection(rows, total: sheet.rowCount) else { return nil }
        if plackettBurman, model.predictors.contains(where: { $0.id == layout?.center }) {
            // shortcut: Preserve curvature models in SigmaTab until Minitab's stored center-term record is verified.
            return nil
        }
        let responseValues = rows.compactMap { response.values.indices.contains($0) ? response.values[$0].number : nil }
        guard responseValues.count == rows.count, let responseMinimum = responseValues.min(),
              let responseMaximum = responseValues.max() else { return nil }
        let responseMean = responseValues.reduce(0) { $0 + $1 / Double(responseValues.count) }
        var units: [(a: Double, b: Double)] = []
        let missing = WorkbookReading.minitabMissingNumber
        let factors = model.predictors.filter(\.isCategorical)
        let binaryCoding = !coded && !stability && (!glm || factors.contains(where: { $0.coding != .effects }))
        guard !binaryCoding || factors.allSatisfy({ $0.coding != .effects }),
              factors.count <= factorLetters.count,
              (layout?.factors.count ?? 0) <= factorLetters.count else { return nil }
        var averages: [String: Double] = [:]
        var factorIndex = 0
        var predictors: [[String: Any]] = [predictor(id: -1, column: 0, name: "C0", values: [], range: (missing, missing), average: missing)]
        if let centerID = layout?.center, let center = columns[centerID], let number = Int(centerID.dropFirst()) {
            var centerRecord = predictor(id: 0, column: number, name: center.name, values: [],
                                         range: (missing, missing), average: missing)
            centerRecord["PredictorType"] = 5
            centerRecord["PredictorWasFit"] = false
            predictors.append(centerRecord)
        }
        let offset = predictors.count - 1
        let screeningOrder = screening ? screeningPlan?.columns.factors ?? [] : []
        let screeningIDs = Dictionary(uniqueKeysWithValues: screeningOrder.enumerated().map { ($0.element, $0.offset) })
        let factorOrder = variability ? layout?.factors ?? [] : []
        let layoutIDs = Dictionary(uniqueKeysWithValues: factorOrder.enumerated().map { ($0.element, $0.offset + offset) })
        var nextID = factorOrder.count + offset
        let predictorIDs = model.predictors.enumerated().map { index, field in
            if let id = screeningIDs[field.id] ?? layoutIDs[field.id] { return id }
            if !variability { return index + offset }
            defer { nextID += 1 }
            return nextID
        }
        for (index, field) in model.predictors.enumerated() {
            guard let column = columns[field.id], let number = Int(field.id.dropFirst()) else { return nil }
            let letter = layout?.factors.firstIndex(of: field.id).map { factorLetters[$0] }
                ?? screeningIDs[field.id].map { index in
                    TwoLevelFactorial.letters.indices.contains(index) ? TwoLevelFactorial.letters[index] : ""
                }
            if field.isCategorical {
                let levels = Set(field.levels)
                guard rows.allSatisfy({ column.values.indices.contains($0) && levels.contains(column.values[$0]) }) else { return nil }
                var record = category(field, id: predictorIDs[index], column: number, kind: column.kind,
                                      binaryCoding: binaryCoding, letter: letter ?? factorLetters[factorIndex])
                if factorial {
                    guard letter != nil, column.kind == .text, field.levels.count == 2, field.coding == .effects else { return nil }
                    record["PredictorType"] = 1
                    record["TextLevels"] = field.levels.reversed().map(\.text)
                }
                units.append((0, 1))
                predictors.append(record)
                factorIndex += 1
                continue
            }
            let sample = rows.compactMap { column.values.indices.contains($0) ? column.values[$0].number : nil }
            guard sample.count == rows.count, let low = sample.min(), let high = sample.max() else { return nil }
            let span = coding[field.id]?.halfSpan ?? 1
            let mid = coding[field.id]?.midpoint ?? 0
            units.append((-mid / span, 1 / span))
            let average = model.comparisonCovariateMeans?[field.id] ?? sample.reduce(0) { $0 + $1 / Double(sample.count) }
            averages[field.id] = average
            let codedLevels = coding[field.id].map { [$0.midpoint - $0.halfSpan, $0.midpoint + $0.halfSpan] } ?? []
            if screening, screeningIDs[field.id] == nil || codedLevels.count != 2 { return nil }
            var record = predictor(id: predictorIDs[index], column: number, name: field.name, values: codedLevels,
                                   range: (low, high), average: average)
            if glm || (factorial && codedLevels.isEmpty) { record["PredictorType"] = 3 }
            if let letter { record["FactorLetter"] = letter }
            predictors.append(record)
        }
        if variability, let layout {
            let fittedIDs = Set(model.predictors.map(\.id))
            for (index, id) in factorOrder.enumerated() where !fittedIDs.contains(id) {
                guard let column = columns[id], let number = Int(id.dropFirst()), let levels = layout.levels[id],
                      let predictorID = layoutIDs[id], levels.count == 2 else { return nil }
                let low = levels[0].number ?? missing, high = levels[1].number ?? missing
                var record = predictor(id: predictorID, column: number, name: column.name,
                                       values: levels.compactMap(\.number), range: (low, high),
                                       average: column.kind == .text ? missing : low / 2 + high / 2)
                if column.kind == .text {
                    record["DataType"] = 2
                    record["TextLevels"] = levels.map(\.text)
                    record["Format"] = textPredictorFormat
                }
                record["FactorLetter"] = factorLetters[index]
                record["PredictorWasFit"] = false
                predictors.append(record)
            }
            predictors.sort { ($0["PredictorID"] as? Int ?? -1) < ($1["PredictorID"] as? Int ?? -1) }
        }
        if screening {
            let fittedIDs = Set(model.predictors.map(\.id))
            for (index, id) in screeningOrder.enumerated() where !fittedIDs.contains(id) {
                guard let column = columns[id], let number = Int(id.dropFirst()),
                      let levels = screeningPlan?.columns.levels[id]?.compactMap(\.number), levels.count == 2
                else { return nil }
                let average = levels[0] / 2 + levels[1] / 2
                var record = predictor(id: index, column: number, name: column.name, values: levels,
                                       range: (levels[0], levels[1]), average: average)
                record["PredictorWasFit"] = false
                predictors.append(record)
            }
            predictors.sort { ($0["PredictorID"] as? Int ?? -1) < ($1["PredictorID"] as? Int ?? -1) }
        }
        let groups = [[]] + design.groups.map(\.predictors)
        if surface, groups.dropFirst().contains(where: { !(1...2).contains($0.count) }) { return nil }
        let ranges = [0..<1] + design.groups.map(\.range)
        let groupFactors = groups.map { $0.filter { model.predictors[$0].isCategorical } }
        guard factorial || groupFactors.allSatisfy({ $0.count <= 1 }) else { return nil }
        let width = parameters.estimates.count
        let natural: MixedMatrix
        let naturalCovariance: MixedMatrix
        var qr: [Double] = []
        var projected: [Double] = []
        if coded {
            let positions = Dictionary(uniqueKeysWithValues: zip(groups, groups.indices))
            var conversion = MixedMatrix(rows: width, columns: width)
            for (j, group) in groups.enumerated() {
                var polynomial: [[Int]: Double] = [[]: 1]
                for factor in group {
                    let unit = units[factor]
                    var expanded: [[Int]: Double] = [:]
                    for (key, value) in polynomial {
                        if unit.a != 0 { expanded[key, default: 0] += value * unit.a }
                        expanded[key + [factor], default: 0] += value * unit.b
                    }
                    guard expanded.count <= width else { return nil }
                    polynomial = expanded
                }
                for (key, value) in polynomial where value != 0 {
                    guard let row = positions[key] else { return nil }
                    conversion[row, j] = value
                }
            }
            natural = conversion.multiply(.init(column: parameters.estimates))
            naturalCovariance = conversion.multiply(parameters.covariance).multiply(conversion, transposeOther: true)
            guard natural.values.allSatisfy(\.isFinite), naturalCovariance.values.allSatisfy(\.isFinite) else { return nil }
        } else {
            natural = .init(column: parameters.estimates)
            naturalCovariance = parameters.covariance
        }
        if coded || glm || stability {
            guard let information = parameters.covariance.inversePositiveDefinite()?.matrix else { return nil }
            var upper = MixedMatrix(rows: width, columns: width)
            for column in 0..<width {
                for row in 0...column {
                    var entry = information[row, column]
                    for k in 0..<row { entry -= upper[k, row] * upper[k, column] }
                    if row == column {
                        guard entry.isFinite, entry > 0 else { return nil }
                        upper[row, column] = sqrt(entry)
                    } else {
                        upper[row, column] = entry / upper[row, row]
                    }
                }
            }
            qr = (0..<width).flatMap { row in (row..<width).map { upper[row, $0] } }
            projected = upper.multiply(.init(column: parameters.estimates)).values
        }
        let labels = ["Constant"] + groups.dropFirst().map { $0.map { model.predictors[$0].name }.joined(separator: "*") }
        let records = groups.indices.map { index -> [String: Any] in
            let range = ranges[index]
            let factor = factorial ? nil : groupFactors[index].first.map { model.predictors[$0] }
            let constrainedError: Double?
            if factor != nil && !binaryCoding {
                let variance = range.reduce(0.0) { sum, row in
                    range.reduce(sum) { $0 + parameters.covariance[row, $1] }
                }
                constrainedError = sqrt(max(0, variance) * parameters.variance)
            } else {
                constrainedError = nil
            }
            return term(ids: index == 0 ? [-1] : groups[index].map { predictorIDs[$0] }, label: labels[index],
                        estimates: range.map { parameters.estimates[$0] },
                        errors: range.map { sqrt(parameters.covariance[$0, $0] * parameters.variance) },
                        factor: factor, constrainedError: constrainedError,
                        uncoded: coded ? [natural[index, 0]] : [],
                        uncodedErrors: coded ? [sqrt(naturalCovariance[index, index] * parameters.variance)] : [])
        }
        let lambda = model.responsePower ?? 1
        let geom = variability || lambda == 1 || responseMinimum <= 0 ? missing : exp(responseValues.reduce(0) { $0 + log($1) / Double(responseValues.count) })
        var record: [String: Any] = [
            "ClassId": 1314, "ModelType": family, "ModelAnalysisType": stability ? 10 : screening ? 11 : factorial ? (variability ? 2 : 1) : surface ? 4 : glm ? 6 : 5, "AnalysisUnit": coded || stability ? 0 : 1, "DisplayUnit": 0,
            "ResponseLabel": response.name, "ResponseVarId": responseID, "MeanSquareError": parameters.variance,
            "CovarianceMatrix": matrix(parameters.covariance), "UncodedCovarianceMatrix": surface ? matrix(naturalCovariance) : [],
            "R": qr, "Z": projected,
            "Rho": coded || glm || stability ? sqrt(Double(errorDF) * parameters.variance) : missing, "Lambda": lambda, "Mean": responseMean, "GeoMean": geom,
            "ErrorDF": errorDF, "ResponseMin": responseMinimum, "ResponseMax": responseMaximum, "Confidence": model.confidence,
            "IntervalType": 0, "LinkFunctionType": 0, "Dispersion": missing, "IsHierarchical": !(glm || factorial) || isHierarchical(groups), "Goal": -1, "Target": missing,
            "EventSubscript": -1, "CountsVarId": countsID, "ModelTerms": labels.dropFirst().joined(separator: " "),
            "RowsToUse": included,
            "ModelTermList": ["ClassId": 1315, "ModelPredictors": predictors, "ModelTerms": records, "Class_Version": [1, 1]],
            "Class_Version": [1, 6]
        ]
        setDefaults(in: &record)
        if stability { record["Coefs"] = records.flatMap { $0["Coefficients"] as? [Double] ?? [] } }
        record["IsPlackettBurman"] = plackettBurman
        record["HasWeights"] = variability
        record["BinaryCoding"] = binaryCoding
        record["LevelsRotateSlowToFast"] = !coded
        if glm, !model.comparisonTerms.isEmpty {
            guard let rows = try? LinearRegression.marginalMeanRows(design, model: model, averages: averages,
                                                                  terms: model.comparisonTerms, cancellation: {}) else { return nil }
            record["ComparisonsMatrix"] = rows.map(\.design)
        }
        // Validate the serialized record because uncentering can make covariance singular at export precision.
        guard let bytes = try? JSONSerialization.data(withJSONObject: record),
              MinitabStoredModel.canReadRecord(bytes, family: family, worksheet: sheet)
              else { return nil }
        return record
    }

    private static func randomStabilityRecord(_ run: AnalysisRun, sheet: Worksheet) -> [String: Any]? {
        guard let model = run.randomBatchStabilityModel, model.variables.count == 2,
              let time = sheet.columns.first(where: { $0.id == model.variables[0].id }),
              let batch = sheet.columns.first(where: { $0.id == model.variables[1].id }),
              let response = sheet.columns.first(where: { $0.id == model.responseID }),
              let timeID = Int(time.id.dropFirst()), let batchID = Int(batch.id.dropFirst()),
              let responseID = Int(response.id.dropFirst()) else { return nil }
        let error = model.errorVariance, levels = model.variables[1].levels, k = levels.count
        let blocks = model.effects.count, q = blocks * k, width = 2 + q
        let rows = (0..<sheet.rowCount).filter { row in
            [response,time,batch].allSatisfy { $0.values.indices.contains(row) && $0.values[row] != .missing }
        }
        guard (1...2).contains(blocks), k >= 2, Set(levels).count == k, width <= LikelihoodRegression.maxParameters,
              rows.count == model.residual.count, rows.count <= WorkbookReading.maxCells / width,
              let selection = rowSelection(rows, total: sheet.rowCount), model.beta.count == 2,
              model.scales.count == 2, model.centers.count == 2, model.ratios.count == blocks,
              error > 0, model.ratios.allSatisfy({ $0 > 0 }) else { return nil }
        let levelIDs = Dictionary(uniqueKeysWithValues: zip(levels, levels.indices))
        var design = MixedMatrix(rows: rows.count, columns: width)
        var fixed = MixedMatrix(rows: rows.count, columns: 2)
        var y = [Double]()
        for (i, row) in rows.enumerated() {
            guard let x = time.values[row].number, let value = response.values[row].number,
                  let level = levelIDs[batch.values[row]] else { return nil }
            y.append(value)
            fixed[i,0] = 1; fixed[i,1] = x
            design[i,0] = 1; design[i,1] = x; design[i,2 + level] = 1
            if blocks == 2 { design[i,2 + k + level] = x }
        }
        let variances = model.effects.indices.map { model.ratios[$0] * error / model.effects[$0].scale / model.effects[$0].scale }
        var info = design.multiply(design, transpose: true)
        for i in 0..<width { for j in 0..<width { info[i,j] /= error } }
        var g = MixedMatrix(rows: q, columns: q)
        for i in 0..<q {
            g[i,i] = variances[i/k]
            info[2+i,2+i] += 1 / g[i,i]
        }
        guard let joint = info.inversePositiveDefinite()?.matrix,
              let working = fixed.multiply(fixed, transpose: true).inversePositiveDefinite()?.matrix,
              let adjusted = try? model.fixedCovarianceColumns(names: ["Intercept",time.name]),
              let low = y.min(), let high = y.max(), let mean = try? Statistics.center(y) else { return nil }
        let phiAdj = adjusted.map { $0.values.compactMap(\.number) }
        let component = model.componentCovarianceColumns(names: (0...blocks).map(String.init)).map { $0.values.compactMap(\.number) }
        guard component.count == blocks+1, component.allSatisfy({ $0.count == blocks+1 }),
              phiAdj.count == 2, phiAdj.allSatisfy({ $0.count == 2 }) else { return nil }
        let coefs = joint.multiply(design.multiply(.init(column: y), transpose: true)).values.map { $0 / error }
        let beta = Array(coefs.prefix(2)), random = Array(coefs.dropFirst(2))
        func submatrix(_ m: MixedMatrix, _ rows: Range<Int>, _ cols: Range<Int>) -> [[Double]] {
            rows.map { i in cols.map { j in m[i,j] } }
        }
        let x = 0..<2, z = 2..<width
        // For C = (W'W/σ² + G^-1)^-1, each variance derivative is C (-dC^-1) C.
        var d11 = [[[Double]]](), d21 = [[[Double]]](), d22 = [[[Double]]]()
        for block in 0...blocks {
            var a: MixedMatrix
            if block == blocks {
                a = joint.multiply(design, transposeOther: true)
                for i in 0..<width { for j in 0..<a.columns { a[i,j] /= error } }
            } else {
                a = MixedMatrix(rows: width, columns: k)
                for i in 0..<width { for j in 0..<k { a[i,j] = joint[i,2+block*k+j] / variances[block] } }
            }
            let derivative = a.multiply(a, transposeOther: true)
            d11.append(submatrix(derivative,x,x)); d21.append(submatrix(derivative,x,z)); d22.append(submatrix(derivative,z,z))
        }
        let missing = WorkbookReading.minitabMissingNumber
        let numerical = model.variables[0]
        let predictors = [predictor(id: -1, column: 0, name: "C0", values: [], range: (missing,missing), average: missing),
                          predictor(id: 0, column: timeID, name: time.name, values: [], range: (numerical.minimum ?? missing,numerical.maximum ?? missing), average: numerical.average ?? missing)]
        var factor = category(.init(id: batch.id, name: batch.name, levels: levels, coding: .effects, nested: nil),
                              id: 1, column: batchID, kind: batch.kind, binaryCoding: false, letter: "A")
        factor["Random"] = true
        var terms = x.map { i in term(ids: [i-1], label: i == 0 ? "Constant" : time.name, estimates: [beta[i]],
                                      errors: [sqrt(phiAdj[i][i])], factor: nil) }
        let labels = [batch.name, time.name + "*" + batch.name]
        for i in 0..<blocks {
            var item = term(ids: i == 0 ? [1] : [0,1], label: labels[i], estimates: [], errors: [], factor: nil)
            item["TermLevelLabels"] = levels.map { GageWorksheet.identifier($0) }
            terms.append(item)
        }
        var record: [String: Any] = ["ClassId": 1314, "ModelType": 10, "ModelAnalysisType": 10, "AnalysisUnit": 0,
            "DisplayUnit": 1, "ResponseLabel": response.name, "ResponseVarId": responseID,
            "MeanSquareError": error, "ErrorDF": 0, "CovarianceMatrix": matrix(working), "UncodedCovarianceMatrix": [],
            "Mean": mean, "ResponseMin": low, "ResponseMax": high, "Confidence": model.confidence, "IntervalType": 0,
            "LinkFunctionType": 0, "IsHierarchical": true, "RowsToUse": selection, "R": [], "Z": [], "Rho": missing,
            "GeoMean": missing, "Lambda": 1, "Goal": -1, "Dispersion": missing, "Target": missing, "CountsVarId": -1,
            "EventSubscript": -1, "ModelTerms": ([time.name] + labels.prefix(blocks)).joined(separator: " "),
            "ModelTermList": ["ClassId": 1315, "ModelPredictors": predictors + [factor], "ModelTerms": terms, "Class_Version": [1,1]],
            "Class_Version": [1,6]]
        setDefaults(in: &record)
        let sizes = Array(repeating: k, count: blocks)
        let fields: [String: Any] = ["LevelsRotateSlowToFast": true, "Beta": beta, "RandomTermPred": random, "Coefs": random,
            "Phi": submatrix(joint,x,x), "PhiAdj": phiAdj, "G": matrix(g), "GAfter": matrix(g),
            "DerivC11": d11, "DerivC21": d21, "DerivC22": d22, "C21": submatrix(joint,z,x), "C22": submatrix(joint,z,z),
            "ErrorVariance": error, "NumOfVarComp": blocks, "VarianceOfVarComp": component,
            "VarianceOfVarCompAfter": [[missing]], "RandomTermLevelCt": sizes, "RandomTermLevelCtAfter": sizes,
            "RandomTermVarianceZero": Array(repeating: false, count: blocks+1)]
        record.merge(fields) { _, new in new }
        guard let bytes = try? JSONSerialization.data(withJSONObject: record),
              MinitabStoredModel.canReadRecord(bytes, family: 10, worksheet: sheet) else { return nil }
        return record
    }

    private static func generalizedRecord(_ run: AnalysisRun, sheet: Worksheet) -> [String: Any]? {
        guard let fit = run.generalizedFit else { return nil }
        let responseID: String?
        let family: Int, link: Int
        let event: Cell?
        let terms: [RegressionTerm], explicitTerms: [RegressionTerm]?
        let centers: [Double], scales: [Double], estimates: [Double], packed: Data
        let rows: [Int]
        switch fit {
        case .binary(let model):
            guard let result = run.binaryLogistic, model.hasUnweightedRows == true, model.event != nil else { return nil }
            responseID = model.responseColumnID
            family = 7
            link = switch model.link {
            case .logit: 1
            case .normit: 2
            case .gompit: 3
            }
            event = model.event
            (terms, explicitTerms) = (model.terms, model.explicitTerms)
            (centers, scales, estimates, packed) = (model.centers, model.scales, model.estimates, model.covariance)
            rows = result.observations.map { $0.row - 1 }
        case .poisson(let model):
            guard let result = run.poissonRegression, model.hasUnweightedRows == true else { return nil }
            responseID = model.responseColumnID
            family = 9
            link = switch model.link {
            case .log: 4
            case .sqrt: 5
            case .identity: 7
            }
            event = nil
            (terms, explicitTerms) = (model.terms, model.explicitTerms)
            (centers, scales, estimates, packed) = (model.centers, model.scales, model.estimates, model.covariance)
            rows = result.observations.map { $0.row - 1 }
        }
        let columns = Dictionary(uniqueKeysWithValues: sheet.columns.map { ($0.id, $0) })
        let fields = fit.predictors, width = estimates.count
        let missing = WorkbookReading.minitabMissingNumber
        guard let responseID, let response = columns[responseID], let number = Int(responseID.dropFirst()),
              response.values.count == sheet.rowCount,
              (2...LikelihoodRegression.maxParameters).contains(width), rows.count > width,
              centers.count == width, scales.count == width, scales.allSatisfy({ $0.isFinite && $0 > 0 }),
              let included = rowSelection(rows, total: sheet.rowCount),
              let standardized = MixedMatrix(rows: width, columns: width, packed: packed),
              fields.allSatisfy({ $0.nested == nil && (!$0.isCategorical || $0.coding != .effects) }),
              let design = try? RegressionDesign(predictors: fields, terms: terms, limit: width,
                                                 limitError: Statistics.rangeError, explicitTerms: explicitTerms),
              design.names.count == width else { return nil }

        // Convert from the fitted, standardized design to the original units used by Minitab.
        var conversion = MixedMatrix(rows: width, columns: width)
        for i in 0..<width { conversion[i, i] = 1 / scales[i] }
        for i in 1..<width { conversion[0, i] = -centers[i] / scales[i] }
        let natural = conversion.multiply(.init(column: estimates)).values
        let covariance = conversion.multiply(standardized).multiply(conversion, transposeOther: true)
        var predictors = [predictor(id: -1, column: 0, name: "C0", values: [], range: (missing, missing), average: missing)]
        for (index, field) in fields.enumerated() {
            guard let column = columns[field.id], let columnID = Int(field.id.dropFirst()),
                  column.values.count == sheet.rowCount else { return nil }
            if field.isCategorical {
                let levels = Set(field.levels)
                guard rows.allSatisfy({ levels.contains(column.values[$0]) }) else { return nil }
                predictors.append(category(field, id: index, column: columnID, kind: column.kind, binaryCoding: true, letter: ""))
            } else {
                let values = rows.compactMap { column.values[$0].number }
                guard values.count == rows.count, let low = values.min(), let high = values.max() else { return nil }
                predictors.append(predictor(id: index, column: columnID, name: field.name, values: [],
                                            range: (low, high), average: values.reduce(0, +) / Double(values.count)))
            }
            if field.name.contains(" ") { predictors[index + 1]["Label"] = "'\(field.name)'" }
        }
        let intercept = term(ids: [-1], label: "Constant", estimates: [natural[0]],
                             errors: [sqrt(covariance[0, 0])], factor: nil)
        var records = [intercept]
        let labels = design.groups.map { $0.predictors.map { fields[$0].name }.joined(separator: "*") }
        for (group, label) in zip(design.groups, labels) {
            let factors = group.predictors.filter { fields[$0].isCategorical }.map { fields[$0] }
            let estimates = group.range.map { natural[$0] }
            let errors = group.range.map { sqrt(covariance[$0, $0]) }
            switch factors.count {
            case 0, 1:
                records.append(term(ids: group.predictors, label: label, estimates: estimates,
                                    errors: errors, factor: factors.first))
            case 2:
                records.append(referenceInteraction(ids: group.predictors, label: label, first: factors[0],
                                                    second: factors[1], estimates: estimates, errors: errors))
            default:
                return nil
            }
        }
        let responseValues = rows.compactMap { response.values[$0].number }
        let numeric = responseValues.count == rows.count
        let mean = numeric ? responseValues.reduce(0, +) / Double(rows.count) : missing
        var record: [String: Any] = [
            "ClassId": 1314, "ModelType": family, "ModelAnalysisType": family == 7 ? 7 : 8, "AnalysisUnit": 1, "DisplayUnit": 0,
            "ResponseLabel": response.name, "ResponseVarId": number, "MeanSquareError": missing,
            "CovarianceMatrix": matrix(covariance), "UncodedCovarianceMatrix": [], "R": [], "Z": [],
            "Rho": missing, "Lambda": 1.0, "Mean": mean, "GeoMean": missing,
            "ErrorDF": rows.count - width, "ResponseMin": responseValues.min() ?? missing, "ResponseMax": responseValues.max() ?? missing,
            "Confidence": fit.confidence, "IntervalType": fit.intervalKind.rawValue, "LinkFunctionType": link, "Dispersion": 1.0,
            "IsHierarchical": isHierarchical(design.groups.map(\.predictors)), "Goal": -1, "Target": missing,
            "EventSubscript": event == nil ? -1 : 1, "CountsVarId": -1, "ModelTerms": labels.joined(separator: " "),
            "RowsToUse": included,
            "ModelTermList": ["ClassId": 1315, "ModelPredictors": predictors, "ModelTerms": records, "Class_Version": [1, 1]],
            "Class_Version": [1, 6]
        ]
        setDefaults(in: &record)
        record["BinaryCoding"] = true
        record["LevelsRotateSlowToFast"] = true
        if let event {
            record["IsCategoricalResponse"] = true
            record["FirstCateRespLevel"] = event.text
            record["EventName"] = "Event"
        }
        guard let bytes = try? JSONSerialization.data(withJSONObject: record),
              MinitabStoredModel.canReadRecord(bytes, family: family, worksheet: sheet) else { return nil }
        return record
    }

    private static func rowSelection(_ rows: [Int], total: Int) -> [String: Any]? {
        guard rows.allSatisfy({ (0..<total).contains($0) }), Set(rows).count == rows.count else { return nil }
        return MinitabCategoryPlotWriting.rowSelection(rows, all: rows.count == total)
    }

    private static func matrix(_ value: MixedMatrix) -> [[Double]] {
        (0..<value.rows).map { row in (0..<value.columns).map { value[row, $0] } }
    }

    private static func isHierarchical(_ groups: [[Int]]) -> Bool {
        let members = Set(groups)
        return groups.allSatisfy { group in
            group.count < 2 || group.indices.allSatisfy { index in
                var lower = group
                lower.remove(at: index)
                return members.contains(lower)
            }
        }
    }

    private static func setDefaults(in record: inout [String: Any]) {
        for key in ["LevelsRotateSlowToFast", "HasWeights", "BinaryCoding", "EstimateDispersion", "IsEventTrial",
                    "IsCategoricalResponse", "IsMLE", "SomeRandomTermVarianceZero", "AllRandomTermVarianceZero",
                    "Satterthwaite", "IsPlackettBurman", "SweepAnalysis", "InitializedFromProjectModel"] { record[key] = false }
        for key in ["Timestamp", "CreationTime", "FirstCateRespLevel", "EventName", "TrialFrequencyLabel"] { record[key] = "" }
        for key in ["TrialFrequencyVarId", "AssistantModelType", "SplitPlotK", "SplitPlotSubPlotMS", "SplitPlotWholePlotMS",
                    "SplitPlotSubPlotDF", "SplitPlotWholePlotDF", "NumOfVarComp", "NumOfVarCompAfter", "ErrorVariance",
                    "WeightsVarId", "ColCtForV", "ColCtForVAfter", "ColCtForX", "RowCtForV"] { record[key] = 0 }
        for key in ["ComparisonsMatrix", "SplitPlotSubPlot", "SplitPlotWholePlot", "RandomTermVarianceZero",
                    "Beta", "Phi", "PhiAdj", "VarianceOfVarComp", "VarianceOfVarCompAfter", "DerivC11", "DerivC21",
                    "DerivC22", "C21", "C22", "G", "GAfter", "Coefs", "RandomTermPred", "RandomTermLevelCt",
                    "RandomTermLevelCtAfter", "NestingKroneckers", "DFDenForFixedEffect", "FixedTermMatrices",
                    "RandomTermMatrices", "REMLLambda", "REMLR", "Leverage", "ResidStandardized"] { record[key] = [Double]() }
    }

    private static func referenceInteraction(ids: [Int], label: String, first: RegressionPredictor,
                                             second: RegressionPredictor, estimates: [Double], errors: [Double]) -> [String: Any] {
        var coefficients: [Double] = [], standardErrors: [Double] = [], expanded: [Bool] = [], labels: [String] = []
        var index = 0
        for (i, left) in first.levels.enumerated() {
            for (j, right) in second.levels.enumerated() {
                let constrained = i == 0 || j == 0
                labels.append(levelLabel(left) + " " + levelLabel(right))
                expanded.append(constrained)
                coefficients.append(constrained ? 0 : estimates[index])
                standardErrors.append(constrained ? 0 : errors[index])
                if !constrained { index += 1 }
            }
        }
        var record = term(ids: ids, label: label, estimates: coefficients, errors: standardErrors, factor: nil)
        record["Expanded"] = expanded
        record["TermLevelLabels"] = labels
        return record
    }

    private static func levelLabel(_ level: Cell) -> String {
        guard let number = level.number else { return level.text }
        let label = String(number)
        return label.hasSuffix(".0") ? String(label.dropLast(2)) : label
    }

    private static func term(ids: [Int], label: String, estimates: [Double], errors: [Double],
                             factor: RegressionPredictor?, constrainedError: Double? = nil,
                             uncoded: [Double] = [], uncodedErrors: [Double] = []) -> [String: Any] {
        var estimates = estimates, errors = errors
        var expanded = Array(repeating: false, count: estimates.count)
        let levels: [String]
        if let factor {
            levels = factor.levels.map(levelLabel)
            if let constrainedError {
                estimates.append(-estimates.reduce(0, +))
                errors.append(constrainedError)
                expanded.append(true)
            } else {
                estimates.insert(0, at: 0)
                errors.insert(0, at: 0)
                expanded.insert(true, at: 0)
            }
        } else {
            levels = []
        }
        return ["ClassId": 1317, "Coefficients": estimates, "UncodedCoefficients": uncoded,
                "PredictorIds": ids, "SECoef": errors, "SEUncodedCoef": uncodedErrors, "Expanded": expanded,
                "Label": label, "TermLevelLabels": levels, "DistinctNestingX": [], "NestingPredictionWeights": [],
                "DistinctNestingRows": [], "NestingKronecker": [], "IgnoredLevels": [], "Class_Version": [1, 2]]
    }

    private static func category(_ field: RegressionPredictor, id: Int, column: Int, kind: Column.Kind,
                                 binaryCoding: Bool, letter: String) -> [String: Any] {
        let missing = WorkbookReading.minitabMissingNumber
        var record = predictor(id: id, column: column, name: field.name, values: field.levels.compactMap(\.number),
                               range: (missing, missing), average: missing)
        record["PredictorType"] = 2
        record["FactorLetter"] = letter
        record["CodingLevelIndex"] = binaryCoding ? 0 : -1
        if kind == .text {
            record["DataType"] = 2
            record["TextLevels"] = field.levels.map(\.text)
            record["Format"] = textPredictorFormat
        }
        return record
    }

    private static var textPredictorFormat: [String: Any] {
        ["Key": 3, "Value": ["ClassId": 18, "AutoFormat": true, "MissingValueLabel": "",
                             "PrevMissingValueLabel": "", "StrToStr": [], "DataToStr": [],
                             "CharCt": 80, "Class_Version": [1, 1]]]
    }

    private static func predictor(id: Int, column: Int, name: String, values: [Double],
                                  range: (Double, Double), average: Double) -> [String: Any] {
        ["ClassId": 1316, "PredictorType": id == -1 ? 6 : 1, "ColumnID": column, "Label": name, "PredictorID": id,
         "PredictorWasFit": true, "HardToChange": false, "TextLevels": [], "NumericLevels": values, "DataType": 1,
         "MinimumColumnValue": range.0, "MaximumColumnValue": range.1, "Mean": average, "CodingLevelIndex": -1,
         "Random": false, "NestingPredictorIDs": [], "FactorLetter": TwoLevelFactorial.letters.indices.contains(id) && !values.isEmpty ? TwoLevelFactorial.letters[id] : "",
         "Format": ["Key": 1, "Value": ["ClassId": 17, "AutoFormat": true, "MissingValueLabel": "*",
                                      "PrevMissingValueLabel": "*", "StrToStr": [], "DataToStr": [], "Numeric": 2,
                                      "NumDecPlaces": 0, "PlacesToLeft": 1, "MinValue": range.0, "MaxValue": range.1,
                                      "Subtype": 0, "ShowFullPrecision": false, "Class_Version": [3, 1]]],
         "NestingLevels": [], "Class_Version": [1, 2]]
    }

    static func graph(_ runs: [AnalysisRun], sheet: Worksheet, uri: String,
                      linkedDOEModels: Set<UUID> = [],
                      onStoredModel: ((AnalysisRun, [String: Any]) -> Void)? = nil) throws -> (nodes: [Any], regressions: [String], surfaces: [String], generalLinear: [String], binary: [String], poisson: [String], factorials: [String],
                                                                           screenings: [String], stability: [String], screeningResponses: [Int], unsupportedFactorial: Bool) {
        let columnOffsets = Dictionary(uniqueKeysWithValues: sheet.columns.enumerated().compactMap { index, column in
            Int(column.id.dropFirst()).map { ($0, index) }
        })
        var records: [Int: [String: Any]] = [:]
        var parents: [Int: [Int]] = [:]
        var responses: [Int] = []
        var unsupported = Set<Int>()
        var supplemental = Set<Int>()
        // A saved report can carry an older fit for the same response. Use it only
        // when neither a new calculation nor the worksheet supplies a model.
        var active: [Int] = [], snapshots: [Int] = []
        for i in runs.indices.reversed() where runs[i].worksheetID == sheet.id && runs[i].worksheetRevision == sheet.dataRevision {
            if runs[i].minitabGraphCommand == nil { active.append(i) } else { snapshots.append(i) }
        }
        for index in active + snapshots {
            let run = runs[index]
            if run.minitabGraphCommand != nil && run.factorialAnalysis?.isVariabilityAnalysis == true { continue }
            // Ordinary regression records have no input transform. Never attach
            // coefficients in shifted units to the original worksheet columns.
            if let model = run.regression?.model, model.surfaceCoding?.isEmpty == false,
               run.responseSurface != true, run.factorialPredictionModel == nil,
               let id = responseID((model.responseColumnID, model.response), in: sheet),
               let number = Int(id.dropFirst()), columnOffsets[number] != nil, records[number] == nil {
                throw MinitabWorksheetWriting.LinearModelExportError()
            }
            let saved = MinitabStoredModel.retainedRecord(run, sheet: sheet)
                ?? randomStabilityRecord(run, sheet: sheet) ?? leastSquaresRecord(run, sheet: sheet) ?? generalizedRecord(run, sheet: sheet)
            // A newer fit can be kept in the report but has no native worksheet record.
            // Only MPX may need its predecessor, as a dependency of the original DOE report.
            if saved == nil, run.minitabGraphCommand == nil, let model = run.factorialPredictionModel,
               model.variabilityUsesMLE == true || (model.weightColumn != nil && model.variabilityCountsColumnID == nil),
               let id = model.responseColumnID ?? sheet.columns.first(where: { $0.name == model.response })?.id,
               let number = Int(id.dropFirst()), columnOffsets[number] != nil, records[number] == nil {
                unsupported.insert(number)
            }
            // A report-only fit must not bring back a previous model of the same response.
            if saved == nil, run.minitabGraphCommand == nil, let response = run.generalizedFit?.responseIdentity,
               let id = responseID(response, in: sheet),
               let number = Int(id.dropFirst()), columnOffsets[number] != nil, records[number] == nil {
                supplemental.insert(number)
            }
            if run.fixedBatchStabilityModel == true || run.randomBatchStabilityModel != nil,
               let id = run.randomBatchStabilityModel?.responseID ?? run.storedLinearRegression?.responseColumnID,
               let number = Int(id.dropFirst()), records[number] == nil,
               saved == nil || responses.count >= 128 {
                throw SigmaError.invalid("Модель исследования стабильности не помещается в поддерживаемый формат Minitab. Сохраните проект в формате SigmaTab.")
            }
            guard responses.count < 128, let record = saved,
                  let response = record["ResponseVarId"] as? Int, columnOffsets[response] != nil, records[response] == nil,
                  let termList = record["ModelTermList"] as? [String: Any],
                  let predictors = termList["ModelPredictors"] as? [[String: Any]] else { continue }
            if unsupported.contains(response) || supplemental.contains(response), !linkedDOEModels.contains(run.id) { continue }
            var dependencies = predictors.filter { $0["PredictorWasFit"] as? Bool == true }
                .compactMap { $0["ColumnID"] as? Int }.filter { $0 != 0 }
            if record["ModelAnalysisType"] as? Int == 2, let counts = record["CountsVarId"] as? Int,
               counts > 0, !dependencies.contains(counts) { dependencies.append(counts) }
            guard !dependencies.isEmpty, !dependencies.contains(response), Set(dependencies).count == dependencies.count,
                  dependencies.allSatisfy({ columnOffsets[$0] != nil }) else { continue }
            responses.append(response)
            records[response] = record
            parents[response] = dependencies
            onStoredModel?(run, record)
        }
        responses.reverse()
        let formulas = sheet.formulas ?? [:]
        var paths = Dictionary(uniqueKeysWithValues: columnOffsets.map { ("C" + String($0.key), uri + "/Data/Columns/" + String($0.value)) })
        for (offset, number) in (sheet.constants ?? [:]).keys.sorted().enumerated() {
            paths["K" + String(number)] = uri + "/Data/Constants/" + String(offset)
        }
        // Model nodes and variable nodes can refer to the same worksheet column.
        func modelKey(_ response: Int) -> String { "model:C" + String(response) }
        var roots = responses.map(modelKey) + formulas.keys.sorted()
        var inputs: [String: [String]] = [:]
        var children: [String: [String]] = [:]
        for response in responses {
            inputs[modelKey(response)] = (parents[response] ?? []).map { parent in
                let id = "C" + String(parent)
                return records[parent] != nil && formulas[id] == nil ? modelKey(parent) : id
            }
        }
        for (id, formula) in formulas { inputs[id] = formula.dependencies }
        var included = Set(roots)
        for key in roots {
            for parent in inputs[key] ?? [] {
                if included.insert(parent).inserted { roots.append(parent) }
                children[parent, default: []].append(key)
            }
        }

        let formulaVariables = Set(formulas.keys).union(formulas.values.flatMap(\.dependencies))
        var written: [String: String] = [:]
        func node(_ key: String, at path: String, depth: Int) throws -> Any {
            if let existing = written[key] { return existing }
            guard depth < 200 else { throw SigmaError.invalid("Связи формул и моделей превышают допустимую глубину JSON.") }
            written[key] = path
            let isModel = key.hasPrefix("model:")
            let id = isModel ? String(key.dropFirst(6)) : key
            guard let variable = paths[id] else { throw WorkbookReading.archiveError }
            var value: [String: Any] = [
                "ClassId": isModel ? 1318 : 1319, "Dirty": formulas[key]?.stale == true,
                "FormulaState": isModel ? 4 : 0, "Class_Version": [1, 1, 1], "WorksheetVar": variable
            ]
            value["ParentNodes"] = try (inputs[key] ?? []).enumerated().map {
                try node($0.element, at: "\(path)/ParentNodes/\($0.offset)", depth: depth + 1)
            }
            value["ChildNodes"] = try (children[key] ?? []).enumerated().map {
                try node($0.element, at: "\(path)/ChildNodes/\($0.offset)", depth: depth + 1)
            }
            if formulaVariables.contains(key) {
                value["ClassId"] = 442
                value["FormulaState"] = formulas[key] == nil ? 0 : 1
                value["Class_Version"] = [1, 2, 1]
                value["Errors"] = [Any]()
                value["Formula"] = ""
                value["VarPos"] = [Any]()
                value["DecimalSymbol"] = "."
                value["ListSeparator"] = ","
            }
            if isModel, let number = Int(id.dropFirst()), let record = records[number] {
                value["AnalysisType_DEP"] = record["ModelAnalysisType"]
                value["AbbrTerms"] = record["ModelTerms"] as? String ?? ""
                value["ModelObject"] = record
            } else if let formula = formulas[key] {
                let fields = try SessionCalculator.archiveFormula(formula, destination: key, paths: paths)
                value.merge(fields) { _, new in new }
            }
            return value
        }
        let nodes = try roots.enumerated().map { try node($0.element, at: "\(uri)/Data/FormulaManager/SetNodes/\($0.offset)", depth: 0) }
        func references(family: Int) -> [String] {
            responses.filter { records[$0]?["ModelType"] as? Int == family }
                .compactMap { written[modelKey($0)].map { $0 + "/ModelObject" } }
        }
        return (nodes, references(family: 5), references(family: 2), references(family: 8), references(family: 7), references(family: 9), references(family: 1), references(family: 11), references(family: 10),
                responses.filter { records[$0]?["ModelType"] as? Int == 11 }, !unsupported.isEmpty)
    }
}
