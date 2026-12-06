import Foundation

public enum AutomaticRegression {
    public static let title = "Поиск лучшей модели для непрерывного отклика"

    enum TermSelection: String {
        case stepwise = "STEPWISE", forwardValidation = "FVALIDATION", fixed = "NONE"
    }

    enum Alternative {
        case linear, cart, treeNet(Int?), forest(Int?), mars(Int?)
    }

    struct Training: Codable, Equatable, Sendable {
        struct Output: Codable, Equatable, Sendable {
            let key: String
            let name: String
        }

        private indirect enum Source: Codable, Equatable, Sendable { case worksheet(Worksheet) }
        private let source: Source
        var sheet: Worksheet {
            switch source {
            case .worksheet(let sheet): sheet
            }
        }
        let command: String
        let bootstrapSeed: Int
        let outputs: [Output]
        var alternativeTables: [MinitabProjectTable]? = nil

        init(sheet: Worksheet, command: String, bootstrapSeed: Int, outputs: [Output], alternativeTables: [MinitabProjectTable]?) {
            self.source = .worksheet(sheet)
            self.command = command
            self.bootstrapSeed = bootstrapSeed
            self.outputs = outputs
            self.alternativeTables = alternativeTables
        }

        func validate() throws {
            guard command.utf8.count <= 65_536, (1...2_147_483_646).contains(bootstrapSeed),
                  Set(outputs.map(\.key)).count == outputs.count,
                  outputs.allSatisfy({ ["SSAMPLE", "SFIT", "SRESID"].contains($0.key) && !$0.name.isEmpty }) else {
                throw WorkbookReading.archiveError
            }
            try Workbook.checkDimensions([sheet])
            try alternativeTables?.forEach { try $0.validate() }
        }
    }

    struct Archive: Codable {
        indirect enum Payload: Codable {
            case linear(LinearRegressionResult)
            case cart(CARTRegression.StoredSequence)
        }

        let objectID: Int
        let payload: Payload?
        var training: Training? = nil
        var isLinearAlternative: Bool? = nil

        func validate() throws {
            guard (1...Int(Int32.max)).contains(objectID) else { throw WorkbookReading.archiveError }
            try training?.validate()
            switch payload {
            case .linear(let fit):
                _ = try fit.model.batchPredictionEvaluator(confidence: fit.model.confidence, interval: .twoSided, errorDF: fit.errorDF)
            case .cart(let tree):
                guard tree.classification == nil else { throw WorkbookReading.archiveError }
                try tree.validate()
            case nil:
                break
            }
        }
    }

    indirect enum ForecastModel {
        case linear(LinearRegressionResult)
        case cart(CARTRegression.StoredSequence)
        case ensemble(TreeNetRegression.StoredModel)
        case mars(MARSRegression.Result)

        init?(_ run: AnalysisRun) {
            if let fit = run.regression { self = .linear(fit) }
            else if let tree = run.storedCARTRegression { self = .cart(tree) }
            else if let model = run.storedTreeNetRegression ?? run.storedRandomForestRegression { self = .ensemble(model) }
            else if let model = run.fittedMARS { self = .mars(model) }
            else { return nil }
        }

        var inputs: [CARTRegression.PredictionInput] {
            switch self {
            case .linear(let fit):
                fit.model.predictors.map { predictor in
                    let kind: Column.Kind = predictor.levels.first?.number == nil && predictor.isCategorical ? .text : .numeric
                    return .init(name: predictor.name, kind: kind, categorical: predictor.isCategorical,
                                 levels: predictor.isCategorical ? Set(predictor.levels) : nil)
                }
            case .cart(let tree): tree.predictionInputs
            case .ensemble(let model): model.predictionOrder.map { model.inputs[$0] }
            case .mars(let model):
                zip(model.inputs, model.categoricalLevels).map { name, levels in
                    .init(name: name, kind: levels?.first.map { $0.number == nil ? .text : .numeric } ?? .numeric,
                          categorical: levels != nil, levels: levels.map(Set.init))
                }
            }
        }

        func predict(_ rows: [[Cell]], cancellation: () throws -> Void) throws -> [[Cell]] {
            switch self {
            case .linear(let fit):
                let predict = try fit.model.batchPredictionEvaluator(confidence: fit.model.confidence,
                                                                     interval: .twoSided, errorDF: fit.errorDF)
                return try rows.map { values in
                    try cancellation()
                    if values.contains(.missing) { return Array(repeating: .missing, count: 6) }
                    let result = try predict(values, 1)
                    return [Optional(result.fit), result.standardError, result.lower, result.upper,
                            result.predictionLower, result.predictionUpper].map { $0.map(Cell.number) ?? .missing }
                }
            case .cart(let tree):
                let columns = rows[0].indices.map { index in rows.map { $0[index] } }
                return try tree.predict(columns, at: 0, cancellation: cancellation).map { [$0.fit, $0.terminalNode] }
            case .ensemble(let model):
                let columns = rows[0].indices.map { index in rows.map { $0[index] } }
                return try model.predict(columns, cancellation: cancellation).map { [$0] }
            case .mars(let model):
                return try rows.map { values in
                    try cancellation()
                    return [.number(try model.predict(values))]
                }
            }
        }
    }

    struct Options {
        var validation: CARTRegression.Validation?
        var seed = 12_345
        var termSelection = TermSelection.stepwise
        var terms: [RegressionTerm]?
        var cart = CARTRegression.Options()
        var treeNet = TreeNetRegression.Options()
        var forest = RandomForestRegression.Options()
        var mars = MARSRegression.Options()
        var rates: [Double]?
        var fractions = [0.5, 0.7]
        var leafCounts = [6]
        var depths: [Int]?
        var forestSplitSizes = [2, 5, 8]
    }

    typealias RowStatistics = (fits: [Cell], residuals: [Cell])

    private struct Candidate {
        let name: String
        let rSquared: Double
        let mad: Double
        var report: AnalysisRun
        let rowStatistics: () throws -> RowStatistics

        init(_ name: String, rSquared: Double?, mad: Double?, report: AnalysisRun,
             rowStatistics: @escaping () throws -> RowStatistics) throws {
            guard let rSquared, let mad, rSquared.isFinite, mad.isFinite else {
                throw SigmaError.invalid("Нет проверочных показателей для модели \(name).")
            }
            self.name = name
            self.rSquared = rSquared
            self.mad = mad
            self.report = report
            self.rowStatistics = rowStatistics
        }

        init(_ name: String, report: AnalysisRun, column: Int, fits: [Cell], residuals: [Cell]) throws {
            let rows = report.minitabTables?.first { $0.title == "Сводка модели" }?.rows ?? []
            let rSquared = rows.first { $0.first?.text.hasPrefix("R²") == true }
            let mad = rows.first { $0.first?.text.contains("MAD") == true }
            try self.init(name, rSquared: rSquared.flatMap { $0.indices.contains(column) ? $0[column].number : nil },
                          mad: mad.flatMap { $0.indices.contains(column) ? $0[column].number : nil }, report: report,
                          rowStatistics: { (fits, residuals) })
        }
    }

    static func fit(response: Column, predictors: [CARTRegression.Predictor], sheet: Worksheet,
                    options: Options, command: String, modelID: Int, savedObjectID: Int?, storesRowStatistics: Bool, alternative: Alternative? = nil,
                    cancellation: @escaping () throws -> Void) throws
        -> (reports: [AnalysisRun], sample: Column, rowStatistics: RowStatistics?, alternativeTables: [MinitabProjectTable]?) {
        let continuous = predictors.filter { !$0.categorical }.map(\.column)
        let categorical = predictors.filter(\.categorical).map(\.column)
        let ids = predictors.map(\.column.id)
        let observed = response.values.enumerated().compactMap { row, cell in cell.number.map { (row, $0) } }
        guard response.kind == .numeric, Set(observed.map(\.1)).count >= 2, observed.allSatisfy({ $0.1.isFinite }),
              !ids.isEmpty, Set(ids).count == ids.count, !ids.contains(response.id) else {
            throw SigmaError.invalid("Для ATREGRESS нужны числовой отклик и разные предикторы.")
        }
        var partition = CARTRegression.Options()
        partition.seed = options.seed
        partition.validation = options.validation ?? (observed.count > 2_000 ? .holdout(0.3) : .folds(min(5, observed.count)))
        let split = try CARTRegression.boostingValidation(rows: observed.map(\.0), responses: observed.map(\.1), options: partition,
                                                         rowCount: sheet.rowCount, cancellation: cancellation)
        let sample = Column(id: "Sample_Id", name: "Sample_Id", kind: split.kind, values: split.column,
                            storedRowCount: response.dataRowCount)
        let linearValidation: LinearRegression.Validation = split.holdout
            ? .testColumn(sample, testLevel: .text("Test")) : .foldsColumn(sample)
        let treeValidation: CARTRegression.Validation = split.holdout ? .testIDs(sample, .text("Test")) : .foldIDs(sample)
        let absolute = options.cart.criterion == .absolute
        var tuningTables: [MinitabProjectTable] = []
        var alternativeTables: [MinitabProjectTable] = []
        func wins(_ candidate: Candidate, over old: Candidate) -> Bool {
            absolute ? candidate.mad < old.mad : candidate.rSquared > old.rSquared
        }

        func linearCandidate() throws -> Candidate {
            let terms: [RegressionTerm]
            if let explicit = options.terms { terms = explicit }
            else {
                guard ids.count <= 44 else { throw SigmaError.invalid("Для большого числа предикторов задайте TERMS.") }
                terms = ids.map { RegressionTerm([$0]) } + predictors.indices.flatMap { i in
                    predictors.indices.dropFirst(i).compactMap { j in
                        i == j && predictors[i].categorical ? nil : RegressionTerm([ids[i], ids[j]])
                    }
                }
            }
            var selection = RegressionSelection(method: options.termSelection == .stepwise ? .stepwise : .validation)
            selection.hierarchy = .none
            selection.validationCriterion = absolute ? .leastAbsolute : .leastSquares
            if options.termSelection == .fixed { selection.force = terms }
            else if !split.holdout, selection.method == .validation { selection.scoreFinalModelInFolds = true }
            let linear = try LinearRegression.fit(response: response, predictors: continuous + categorical,
                                                  categorical: Set(categorical.map(\.id)), explicitTerms: terms,
                                                  selection: selection, validation: linearValidation, cancellation: cancellation)
            let linearStep = linear.selection.flatMap { $0.steps.indices.contains($0.selectedStep) ? $0.steps[$0.selectedStep] : nil }
            let modelValidation = linear.selection?.modelValidation
            let regression = try Candidate("Линейная регрессия",
                                           rSquared: (modelValidation?.rSquared ?? linearStep?.validationRSquared).map { 100 * $0 },
                                           mad: modelValidation?.mad ?? linearStep?.validationMAD, report: linear.report(in: sheet)) {
                var fits = Array(repeating: Cell.missing, count: sheet.rowCount)
                var residuals = fits
                for observation in linear.observations {
                    fits[observation.row - 1] = .number(observation.fitted)
                    residuals[observation.row - 1] = .number(observation.residual)
                }
                if split.holdout {
                    let inputs = continuous + categorical
                    let rows = IndexSet(observed.map(\.0).filter { row in
                        split.column[row] == .text("Test") && inputs.allSatisfy { $0.values[row] != .missing }
                    })
                    guard let test = try linear.model.worksheetDiagnostics(response: response, in: sheet, rows: rows,
                                                                           cancellation: cancellation) else {
                        throw Statistics.rangeError
                    }
                    for observation in test {
                        fits[observation.row - 1] = .number(observation.fitted)
                        residuals[observation.row - 1] = .number(observation.residual)
                    }
                }
                return (fits, residuals)
            }
            return regression
        }

        func cartCandidate() throws -> Candidate {
            var cartOptions = options.cart
            cartOptions.validation = treeValidation
            let cartFit = try CARTRegression.fit(response: response, predictors: predictors, weight: nil, options: cartOptions,
                                                 sheet: sheet, importancePercent: 100, includesResponseTable: true, responseBoxplot: false,
                                                 terminalErrorPlot: false, residualType: nil, sortNodesByError: false, fitsPlot: false,
                                                 residualBoxType: nil, largestResidualPercent: nil, terminalStatistics: nil, cancellation: cancellation)
            var cart = try Candidate("CART", report: cartFit.report, column: 2, fits: cartFit.fits, residuals: cartFit.residuals)
            cart.report.storedCARTRegression?.objectID = modelID
            return cart
        }

        func treeNetCandidate(number: Int? = nil) throws -> Candidate {
            var netOptions = options.treeNet
            netOptions.tree.validation = treeValidation
            if absolute { netOptions.loss = .absolute }
            let rate = max(0.01, 0.1 * min(1, Double(observed.count) / 10_000))
            let rates = options.rates ?? [0.001, rate == 0.1 ? 0.01 : rate, 0.1]
            var bestNet: Candidate?
            var index = 0
            var tested: [[Cell]] = []
            for fraction in options.fractions {
                netOptions.fraction = fraction
                for complexity in options.depths ?? options.leafCounts {
                    netOptions.tree.maximumLeaves = options.depths == nil ? complexity : 2000
                    if options.depths != nil { netOptions.tree.maximumDepth = complexity }
                    for rate in rates {
                        index += 1
                        guard number == nil || number == index else { continue }
                        try cancellation()
                        netOptions.learningRate = rate
                        let result = try TreeNetRegression.fit(response: response, predictors: predictors, weight: nil, options: netOptions,
                                                               sheet: sheet, objectID: modelID, storesModel: savedObjectID != nil || alternative != nil,
                                                               cancellation: cancellation)
                        let candidate = try Candidate("TreeNet", report: result.report, column: 2,
                                                      fits: result.fits, residuals: result.residuals)
                        tested.append([.number(Double(index)), .number(rate), .number(fraction), .number(Double(complexity)),
                                       .number(candidate.rSquared), .number(candidate.mad)])
                        if bestNet.map({ wins(candidate, over: $0) }) ?? true { bestNet = candidate }
                    }
                }
            }
            let table = MinitabProjectTable(section: "TreeNet", title: "Подбор гиперпараметров",
                                           headers: ["Модель", "Темп обучения", "Доля подвыборки",
                                                     options.depths == nil ? "Конечных узлов" : "Глубина", "R², %", "MAD"],
                                           rows: tested)
            if tested.count > 1 { tuningTables.append(table) }
            if savedObjectID != nil { alternativeTables.append(table) }
            guard let bestNet else { throw SigmaError.invalid("Нет модели TreeNet с таким номером.") }
            return bestNet
        }

        func forestCandidate(number: Int? = nil) throws -> Candidate {
            var forestOptions = options.forest
            forestOptions.tree.validation = split.holdout ? treeValidation : .none
            if savedObjectID != nil || alternative != nil { forestOptions.storedTrees = forestOptions.trees }
            var bestForest: Candidate?
            var tested: [[Cell]] = []
            for (index, size) in options.forestSplitSizes.enumerated() where number == nil || number == index + 1 {
                try cancellation()
                forestOptions.minimumParent = size
                let result = try RandomForestRegression.fit(response: response, predictors: predictors, options: forestOptions,
                                                            sheet: sheet, objectID: modelID, cancellation: cancellation)
                let candidate = try Candidate("Random Forests", report: result.report, column: split.holdout ? 2 : 1,
                                              fits: result.fits, residuals: result.residuals)
                tested.append([.number(Double(index + 1)), .number(Double(size)),
                               .number(candidate.rSquared), .number(candidate.mad)])
                if bestForest.map({ wins(candidate, over: $0) }) ?? true { bestForest = candidate }
            }
            let table = MinitabProjectTable(section: "Random Forests", title: "Подбор гиперпараметров",
                                           headers: ["Модель", "Минимум наблюдений для разбиения", "R², %", "MAD"], rows: tested)
            if tested.count > 1 { tuningTables.append(table) }
            if savedObjectID != nil { alternativeTables.append(table) }
            guard let bestForest else { throw SigmaError.invalid("Нет модели Random Forests с таким номером.") }
            return bestForest
        }

        func marsCandidate(number: Int? = nil) throws -> Candidate {
            var marsOptions = options.mars
            marsOptions.minimizeMAD = absolute
            marsOptions.validation = linearValidation
            var mars = try MARSRegression.fit(response: response, continuous: continuous, categorical: categorical, weights: nil,
                                              options: marsOptions, objectID: modelID, cancellation: cancellation)
            if let number {
                mars = try mars.alternative(number, response: response, predictors: continuous + categorical,
                                           cancellation: cancellation)
                mars.alternativeIndex = nil
            }
            if savedObjectID != nil, let path = mars.selection {
                let tested = path.candidates.enumerated().compactMap { index, model -> [Cell]? in
                    guard let rSquared = model.testR2, let mad = model.testMAD else { return nil }
                    return [.number(Double(index + 1)), .number(Double(model.terms.count)),
                            .number(100 * max(0, rSquared)), .number(mad)]
                }
                if !tested.isEmpty {
                    alternativeTables.append(.init(section: "MARS", title: "Число базисных функций",
                                                   headers: ["Модель", "Базисные функции", "R², %", "MAD"], rows: tested))
                }
            }
            let splines = try Candidate("MARS", rSquared: mars.testR2.map { 100 * max(0, $0) }, mad: mars.testMAD,
                                        report: mars.report(in: sheet, sourceColumns: [response.id] + ids, command: command)) {
                var fits = Array(repeating: Cell.missing, count: sheet.rowCount)
                var residuals = fits
                for (row, _) in observed {
                    fits[row] = mars.fits[row].map(Cell.number) ?? .missing
                    residuals[row] = mars.residuals[row].map(Cell.number) ?? .missing
                }
                return (fits, residuals)
            }
            return splines
        }

        if let alternative {
            let candidate = switch alternative {
            case .linear: try linearCandidate()
            case .cart: try cartCandidate()
            case .treeNet(let number): try treeNetCandidate(number: number)
            case .forest(let number): try forestCandidate(number: number)
            case .mars(let number): try marsCandidate(number: number)
            }
            var report = candidate.report
            if !tuningTables.isEmpty { report.minitabTables = (report.minitabTables ?? []) + tuningTables }
            return ([report], sample, storesRowStatistics ? try candidate.rowStatistics() : nil, nil)
        }
        let candidates = try [linearCandidate(), cartCandidate(), treeNetCandidate(), forestCandidate(), marsCandidate()].sorted(by: wins)
        var parameters = [split.name, absolute ? "Минимум MAD" : "Максимум R²",
                          "База Random Forests: \(options.forest.seed)"]
        if let savedObjectID { parameters.append("Модель ATREGRESS \(savedObjectID)") }
        var overview = AnalysisRun(title: title, worksheet: sheet.name, worksheetID: sheet.id,
                                   worksheetRevision: sheet.dataRevision, inputs: [response.name] + predictors.map(\.column.name),
                                   parameters: parameters, metrics: [])
        overview.minitabCommandLines = command.components(separatedBy: .newlines)
        overview.minitabSourceColumns = [response.id] + ids
        overview.minitabTables = [.init(section: nil, title: "Выбор модели",
                                        headers: ["Семейство моделей", "R² проверки, %", "MAD проверки", "Лучшая модель"],
                                        rows: candidates.enumerated().map { index, candidate in
                                            [.text(candidate.name), .number(candidate.rSquared), .number(candidate.mad),
                                             index == 0 ? .text("Да") : .missing]
                                        })] + tuningTables
        var winner = candidates[0].report
        winner.automaticRegressionObjectID = savedObjectID
        winner.minitabCommandLines = overview.minitabCommandLines
        let rowStatistics = storesRowStatistics ? try candidates[0].rowStatistics() : nil
        return ([overview, winner], sample, rowStatistics, savedObjectID == nil ? nil : alternativeTables)
    }
}
