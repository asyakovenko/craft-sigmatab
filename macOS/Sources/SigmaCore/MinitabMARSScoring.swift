import Foundation

final class MinitabMARSScoring: Codable, Equatable, Sendable {
    struct Input: Codable, Equatable, Sendable {
        let name: String
        let levels: [Cell]?
        let codes: [Int]
        let imputed: Double?
    }

    struct Term: Codable, Equatable, Sendable {
        enum Function: Codable, Equatable, Sendable {
            case hinge(knot: Double, reversed: Bool)
            case levels([Int])
            case indicator(observed: Bool)
        }

        let input: Int
        let parent: Int?
        let function: Function
        let coefficient: Double
    }

    private struct Archive: Decodable {
        struct Content: Decodable {
            struct Metadata: Decodable { let command_id: UUID }
            struct Variables: Decodable {
                struct Target: Decodable { let name: String; let variable_id: Int? }
                struct Predictor: Decodable {
                    let name: String
                    let variable_id: Int?
                    let user_predictor_order: Int
                    let scoring_index: Int
                }
                let target: Target
                let predictors: [Predictor]
                let weights: Target?
            }
            struct ModelInformation: Decodable {
                struct InputState: Decodable {
                    struct Graphs: Decodable { let graph_single_plots: Bool? }
                    struct Tables: Decodable {
                        let show_perror_table: Bool?
                        let perror_value: Double?
                    }
                    struct Storage: Decodable {
                        let store_fits: Bool?
                        let store_residuals: Bool?
                        let store_percent_residuals: Bool?
                    }
                    let graphs: Graphs?
                    let tables: Tables?
                    let storage: Storage?
                    let interaction_order: Int?
                    let max_basis_functions: Int?
                    let criteria: String?
                }
                let input_state: InputState?
            }
            struct PostAnalysis: Decodable {
                struct Model: Decodable {
                    struct Predictor: Decodable {
                        enum Kind: String, Decodable {
                            case continuous, discrete_integer, discrete_real, discrete_string
                        }
                        let variable_type: Kind
                        let int_classes: [Int]?
                        let double_classes: [Double]?
                        let string_classes: [String]?
                        let number_of_classes: Int
                        let class_map: [Int]
                    }
                    struct Basis: Decodable {
                        let number: Int
                        let source_predictor: Int
                        let missing_variable_indicator: Bool
                        let parent_bf: Int
                        let reversed_sense: Bool
                        let knot: Double
                        let knot_levels: [Int]
                    }
                    struct ModelMetadata: Decodable { let predictors: [Predictor] }
                    struct SubModel: Decodable {
                        struct Diagrams: Decodable {
                            struct Plot: Decodable {
                                let x_label: Int
                                let pure_ordinal: Bool
                                let x_minimum: Double
                                let x_increment: Double
                                let plot_y: [Double]
                            }

                            let plots: [Plot]
                            let mars_plot_types: [Int]?

                            private enum CodingKeys: String, CodingKey { case plots, mars_plot_types }

                            init(from decoder: Decoder) {
                                let fields = try? decoder.container(keyedBy: CodingKeys.self)
                                plots = (try? fields?.decode([Plot].self, forKey: .plots)) ?? []
                                mars_plot_types = try? fields?.decode([Int].self, forKey: .mars_plot_types)
                            }
                        }

                        let intercept: Double
                        let initialized: Bool?
                        let n_basis_functions: Int?
                        let rsq_learn: Double?
                        let rsq_test: Double?
                        let mad_learn: Double?
                        let mad_test: Double?
                        let mse_learn: Double?
                        let mse_test: Double?
                        let variable_importance: [Double]?
                        let cv_oob_fits: [Double]?
                        let diagrams: Diagrams?
                    }
                    struct RowIndices: Decodable {
                        let training: [Int]
                        let test: [Int]?
                    }
                    struct Coefficients: Decodable { let coefficients: [Double] }

                    let initialized: Bool
                    let optimal_model_index: Int
                    let n_true_predictors: Int
                    let model_meta_data: ModelMetadata
                    let predictor_imputed_value: [Double]
                    let mvi_index: [Int]
                    let basis_functions: [Basis]
                    let basis_function_coefficients: [Coefficients]
                    let sub_models: [SubModel]
                    let row_indices: RowIndices?
                    let number_of_folds: Int?
                    let test_method: String?
                    let interaction_order: Int?

                    func alternativeSlots() -> [(index: Int, slot: Int)] {
                        sub_models.enumerated().compactMap { slot, candidate in
                            guard candidate.initialized == true, let count = candidate.n_basis_functions,
                                  (0...basis_functions.count).contains(count), basis_function_coefficients.indices.contains(slot),
                                  basis_function_coefficients[slot].coefficients.count == basis_functions.count,
                                  basis_function_coefficients[slot].coefficients.count(where: { $0 != 0 }) == count
                            else { return nil }
                            return (count + 1, slot)
                        }
                    }
                }
                let mars_model: Model
            }

            let metadata: Metadata
            let variables: Variables
            let model_information: ModelInformation?
            let post_analysis_data: PostAnalysis
        }

        let Model: Content
    }

    let objectID: Int
    let commandID: UUID
    let response: String
    let inputs: [Input]
    let intercept: Double
    let terms: [Term]
    let alternativeIndex: Int?
    let alternativeIndices: [Int]?

    private static let invalid = SigmaError.invalid("Повреждена исходная модель MARS.")
    private static let missingRange = 8.999999e30...9.000001e30

    convenience init(data: Data, objectID: Int, canSelectAlternative: Bool = false) throws {
        let document = try JSONDecoder().decode(Archive.self, from: data).Model
        try self.init(document: document, objectID: objectID, requestedIndex: nil, canSelectAlternative: canSelectAlternative)
    }

    private init(document: Archive.Content, objectID: Int, requestedIndex: Int?, canSelectAlternative: Bool) throws {
        let model = document.post_analysis_data.mars_model
        let variables = document.variables.predictors.sorted { $0.user_predictor_order < $1.user_predictor_order }
        let count = variables.count
        let predictors = model.model_meta_data.predictors
        let basis = model.basis_functions
        let options = requestedIndex != nil || canSelectAlternative ? model.alternativeSlots() : []
        let unique = Set(options.map(\.index)).count == options.count
        guard requestedIndex == nil || unique else { throw Self.invalid }
        let selected: Int
        if let requestedIndex {
            guard let slot = options.first(where: { $0.index == requestedIndex })?.slot else {
                throw SigmaError.invalid("В исходном проекте отсутствует вариант модели MARS с этим индексом.")
            }
            selected = slot
        } else {
            selected = model.optimal_model_index
        }
        alternativeIndex = requestedIndex
        alternativeIndices = canSelectAlternative && unique ? options.filter { $0.slot != selected }.map(\.index).sorted() : nil
        guard model.initialized, count == model.n_true_predictors, (1...2048).contains(count),
              Set(variables.map(\.user_predictor_order)).count == count,
              Set(variables.map(\.scoring_index)) == Set(0..<count),
              predictors.count == count, model.predictor_imputed_value.count >= count,
              model.mvi_index.count == count, basis.count <= 4096,
              model.sub_models.indices.contains(selected), model.basis_function_coefficients.indices.contains(selected)
        else { throw Self.invalid }
        let coefficients = model.basis_function_coefficients[selected].coefficients
        guard coefficients.count == basis.count, coefficients.allSatisfy(\.isFinite),
              zip(basis, basis.dropFirst()).allSatisfy({ $0.number < $1.number }),
              basis.enumerated().allSatisfy({ $1.parent_bf >= 0 && $1.parent_bf <= $0 && (0..<count).contains($1.source_predictor) })
        else { throw Self.invalid }

        self.objectID = objectID
        commandID = document.metadata.command_id
        response = document.variables.target.name
        intercept = model.sub_models[selected].intercept
        inputs = try variables.map { variable in
            let index = variable.scoring_index
            let predictor = predictors[index]
            let raw = model.predictor_imputed_value[index]
            let imputed = Self.missingRange.contains(raw) ? nil : raw
            let levels: [Cell]?
            switch predictor.variable_type {
            case .continuous: levels = nil
            case .discrete_integer: levels = predictor.int_classes?.map { .number(Double($0)) }
            case .discrete_real: levels = predictor.double_classes?.map(Cell.number)
            case .discrete_string: levels = predictor.string_classes?.map(Cell.text)
            }
            if predictor.variable_type == .continuous {
                guard predictor.number_of_classes == 0 else { throw Self.invalid }
                return .init(name: variable.name, levels: nil, codes: [], imputed: imputed)
            }
            guard let levels, let firstCode = predictor.class_map.first, firstCode == 0,
                  predictor.number_of_classes > 0, levels.count == predictor.class_map.count - 1,
                  predictor.class_map.dropFirst().allSatisfy({ (1...predictor.number_of_classes).contains($0) })
            else { throw Self.invalid }
            return .init(name: variable.name, levels: levels, codes: Array(predictor.class_map.dropFirst()),
                         imputed: imputed == 0 ? nil : imputed)
        }
        var needed = Set<Int>()
        for index in basis.indices.reversed() where coefficients[index] != 0 || needed.contains(index) {
            needed.insert(index)
            let parent = basis[index].parent_bf
            if parent != 0 { needed.insert(parent - 1) }
        }
        let order = needed.sorted()
        let remap = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
        let inputOrder = Dictionary(uniqueKeysWithValues: variables.enumerated().map { ($0.element.scoring_index, $0.offset) })
        terms = try order.map { index in
            let item = basis[index]
            let source = item.source_predictor
            guard let input = inputOrder[source] else { throw Self.invalid }
            let function: Term.Function
            if item.missing_variable_indicator {
                guard model.mvi_index[source] > count, item.knot_levels == [0] || item.knot_levels == [1]
                else { throw Self.invalid }
                function = .indicator(observed: item.knot_levels == [1])
            } else if predictors[source].variable_type == .continuous {
                guard item.knot_levels.isEmpty else { throw Self.invalid }
                function = .hinge(knot: item.knot, reversed: item.reversed_sense)
            } else {
                let classes = predictors[source].number_of_classes
                guard !item.knot_levels.isEmpty, item.knot_levels.allSatisfy({ (0..<classes).contains($0) })
                else { throw Self.invalid }
                function = .levels(item.knot_levels)
            }
            return .init(input: input, parent: remap[item.parent_bf - 1], function: function, coefficient: coefficients[index])
        }
        try validate()
    }

    static func alternative(data: Data, original: MinitabMARSScoring, index: Int, report: AnalysisRun,
                            sheet: Worksheet, command: String, cancellation: () throws -> Void)
        throws -> (AnalysisRun, [Column]) {
        let document = try JSONDecoder().decode(Archive.self, from: data).Model
        let model = document.post_analysis_data.mars_model
        let selected = try Self(document: document, objectID: original.objectID, requestedIndex: index,
                                canSelectAlternative: false)
        guard selected.commandID == original.commandID,
              let slot = model.alternativeSlots().first(where: { $0.index == index })?.slot else { throw invalid }
        let sub = model.sub_models[slot]
        let bind = document.variables.predictors.sorted { $0.user_predictor_order < $1.user_predictor_order }
        let IDs = ([document.variables.target.variable_id] + bind.map(\.variable_id)).compactMap { $0 }.map { "C\($0)" }
        let columns = IDs.compactMap { id in sheet.columns.first { $0.id == id } }
        guard IDs.count == selected.inputs.count + 1, columns.count == IDs.count, let response = columns.first,
              response.kind == .numeric, let trainR2 = sub.rsq_learn, let trainMAD = sub.mad_learn else { throw invalid }
        let predictors = Array(columns.dropFirst())
        let actual = response.sampleNumbers
        let training = model.row_indices?.training ?? []
        let testing = model.row_indices?.test ?? []
        let assignedRows = training + testing
        guard assignedRows.allSatisfy(actual.indices.contains) else { throw invalid }
        let includedRows = model.row_indices.map { _ in Set(assignedRows) }
        let validation = model.test_method == "cross_validation" || !testing.isEmpty
        let foldCount = model.test_method == "cross_validation" ? model.number_of_folds : nil

        let options = try (report.minitabCommandLines ?? []).enumerated().map {
            try SessionSyntax.read($0.element[...], number: $0.offset + 1)
        }
        func option(_ prefix: String) -> SessionSyntax.Line? {
            options.first { $0.verb.hasPrefix(prefix) }
        }
        let defaults = option("NODE") == nil
        let inputState = document.model_information?.input_state
        let percent: Double?
        if let error = option("TPER") {
            if let value = error.tokens.dropFirst().first {
                let requested: Double?
                if let id = try SessionCalculator.constantID(value) {
                    requested = sheet.resolvedConstant(id)?.cell.number
                } else {
                    requested = Double(value.value)
                }
                guard error.tokens.count == 2, let requested, requested > 0, requested <= 100 else { throw invalid }
                percent = requested
            } else {
                percent = 20
            }
        } else if let table = inputState?.tables, table.show_perror_table == true {
            let requested = table.perror_value ?? 20
            guard requested > 0, requested <= 100 else { throw invalid }
            percent = requested
        } else {
            percent = nil
        }
        let plotsDependence = option("GPLO") != nil || (inputState?.graphs?.graph_single_plots ?? defaults)
        var stored = options.compactMap { line -> (MARSRegression.Output, String)? in
            guard let kind = MARSRegression.Output(rawValue: String(line.verb.prefix(4))),
                  let destination = line.tokens.dropFirst().first else { return nil }
            let name = sheet.columns.first { $0.id.caseInsensitiveCompare(destination.value) == .orderedSame }?.name
            return (kind, (name ?? kind.baseName) + "[\(index)]")
        }
        if let storage = inputState?.storage {
            let saved: [(MARSRegression.Output, Bool?)] = [(.fit, storage.store_fits),
                (.residual, storage.store_residuals), (.percentResidual, storage.store_percent_residuals)]
            for (kind, enabled) in saved where enabled == true && !stored.contains(where: { $0.0 == kind }) {
                stored.append((kind, "\(kind.baseName)[\(index)]"))
            }
        }
        let wantsFits = !stored.isEmpty || defaults || option("GFIT") != nil || option("GRBO") != nil || percent != nil
        let fitted: [Double?] = wantsFits ? try actual.indices.map { row in
            if row.isMultiple(of: 4096) { try cancellation() }
            guard includedRows?.contains(row) != false else { return nil }
            return try selected.predict(predictors.map { $0.values.indices.contains(row) ? $0.values[row] : .missing })
        } : []
        let residuals = zip(actual, fitted).map { observed, estimate -> Double? in
            guard let observed, let estimate else { return nil }
            return observed - estimate
        }
        var allFactors: [MARSRegression.Factor] = []
        var factors: [MARSRegression.Factor] = []
        var coefficients = [selected.intercept]
        for term in selected.terms {
            let atom: MARSRegression.Factor
            switch term.function {
            case .hinge(let knot, let reversed):
                atom = .hinge(column: term.input, knot: knot, direction: reversed ? -1 : 1, scale: 1)
            case .indicator(let observed):
                atom = observed ? .observed(column: term.input) : .categories(column: term.input, levels: [.missing])
            case .levels(let codes):
                let input = selected.inputs[term.input]
                let levels = zip(input.levels ?? [], input.codes).compactMap { codes.contains($0.1 - 1) ? $0.0 : nil }
                atom = .categories(column: term.input, levels: levels)
            }
            let factor = term.parent.map { allFactors[$0].multiplying(by: atom) } ?? atom
            allFactors.append(factor)
            if term.coefficient != 0 {
                factors.append(factor)
                coefficients.append(term.coefficient)
            }
        }
        var result = MARSRegression.Result(inputs: selected.inputs.map(\.name), categoricalLevels: selected.inputs.map(\.levels),
            response: selected.response, factors: factors, coefficients: coefficients, fits: fitted, residuals: residuals,
            trainingR2: trainR2, trainingMAD: trainMAD, testR2: validation ? sub.rsq_test : nil, testMAD: validation ? sub.mad_test : nil,
            objectID: original.objectID, foldCount: foldCount, alternativeIndex: index, trainingMSE: sub.mse_learn,
            testMSE: validation ? sub.mse_test : nil)

        let tables = Set([MARSRegression.ReportTable.summary, .equation].filter {
            defaults || option($0.rawValue) != nil
        })
        let maximumTerms = inputState?.max_basis_functions ?? model.basis_functions.count
        result.reportOutput = .init(tables: tables, maximumTerms: maximumTerms, method: nil, response: nil, weightColumnID: nil)
        if (defaults || option("GIMP") != nil), let scores = sub.variable_importance, scores.count == bind.count {
            let display = option("GIMP")?.tokens.dropFirst().first.flatMap { Double($0.value) } ?? 100
            guard (0...100).contains(display), scores.allSatisfy({ $0.isFinite && $0 >= 0 }) else { throw invalid }
            result.importance = .init(scores: bind.map { scores[$0.scoring_index] }, displayPercent: display,
                                      holdoutRows: testing, weightColumnID: nil)
        }
        var archivedDependence: [MinitabProjectGraph] = []
        let interactionOrder = model.interaction_order ?? inputState?.interaction_order
            ?? option("SINT")?.tokens.dropFirst().first.flatMap { Int($0.value) } ?? 1
        if plotsDependence, interactionOrder == 1 {
            let scoringOrder = bind.sorted { $0.scoring_index < $1.scoring_index }
            if let diagrams = sub.diagrams {
                archivedDependence = diagrams.plots.enumerated().compactMap { slot, plot in
                    if let kinds = diagrams.mars_plot_types, (!kinds.indices.contains(slot) || kinds[slot] != 1) { return nil }
                    guard plot.pure_ordinal, (1...scoringOrder.count).contains(plot.x_label),
                          plot.x_minimum.isFinite, plot.x_increment.isFinite, plot.x_increment > 0,
                          (2...4096).contains(plot.plot_y.count) else { return nil }
                    let predictor = scoringOrder[plot.x_label - 1]
                    guard let input = bind.firstIndex(where: { $0.scoring_index == predictor.scoring_index }),
                          selected.inputs[input].levels == nil else { return nil }
                    var x = plot.x_minimum
                    let points = plot.plot_y.map { y in
                        let point = MinitabProjectGraph.ResidualScatter.Point(x: x, y: y)
                        x += plot.x_increment
                        return point
                    }
                    var graph = MinitabProjectGraph(title: "Частичная зависимость MARS · \(predictor.name)")
                    graph.xy = .init(xAxis: predictor.name, yAxis: "Вклад в \(selected.response)",
                                     series: [.init(label: predictor.name, points: points)], connected: true)
                    return graph.isValid ? graph : nil
                }
            }
            if archivedDependence.isEmpty {
                let used = Set(factors.compactMap(\.column))
                let continuous = selected.inputs.indices.filter { selected.inputs[$0].levels == nil && used.contains($0) }
                result.dependenceBounds = try MARSRegression.dependenceBounds(
                    columns: predictors.map(\.values), predictors: continuous, training: training, cancellation: cancellation
                )
            }
        }

        var run = result.report(in: sheet, sourceColumns: IDs, command: command)
        run.nativeMARS = selected
        var graphs = (run.minitabGraphs ?? []) + archivedDependence
        if defaults || option("GRSQ") != nil {
            let useMAD = inputState?.criteria.map { $0 == "mean_absolute_deviation" }
                ?? (option("MAD") != nil || option("MINM") != nil)
            let slots = model.alternativeSlots().sorted { $0.index < $1.index }
            func series(_ label: String, measure: (MinitabMARSScoring.Archive.Content.PostAnalysis.Model.SubModel) -> Double?)
                -> MinitabProjectGraph.XY.Series {
                .init(label: label, points: slots.compactMap { item in
                    guard let value = measure(model.sub_models[item.slot]) else { return nil }
                    return .init(x: Double(item.index - 1), y: useMAD ? value : max(0, value) * 100)
                })
            }
            var curves = [series("Обучение") { useMAD ? $0.mad_learn : $0.rsq_learn }]
            if validation {
                curves.append(series(foldCount == nil ? "Тестовая выборка" : "Кросс-валидация") { useMAD ? $0.mad_test : $0.rsq_test })
            }
            let metric = useMAD ? "MAD" : "R²"
            var graph = MinitabProjectGraph(title: "\(metric) по числу базисных функций")
            graph.xy = .init(xAxis: "Число базисных функций", yAxis: useMAD ? metric : "R² (%)",
                             series: curves, connected: true, referenceX: Double(index - 1))
            if graph.isValid { graphs.append(graph) }
        }
        if defaults || option("GFIT") != nil || option("GRBO") != nil || percent != nil {
            var oob: [Int: Double] = [:]
            if foldCount != nil, let predictions = sub.cv_oob_fits, predictions.count == training.count {
                for (row, fit) in zip(training, predictions) where fit.isFinite && !missingRange.contains(fit) { oob[row] = fit }
            }
            let diagnostic = MARSRegression.diagnosticSamples(values: actual, fitted: fitted, training: training, testing: testing,
                                                               validationFits: oob)
            let samples = diagnostic.series
            if let percent {
                let weightID = document.variables.weights?.variable_id.map { "C\($0)" }
                    ?? option("WEIG")?.tokens.dropFirst().first?.value
                let weight = weightID.flatMap { key in sheet.columns.first {
                    $0.id.caseInsensitiveCompare(key) == .orderedSame || $0.name.caseInsensitiveCompare(key) == .orderedSame
                } }
                guard weightID == nil || (weight?.kind == .numeric && weight?.sampleNumbers.count == actual.count) else {
                    throw invalid
                }
                let weights = MARSRegression.diagnosticWeights(weight?.sampleNumbers, rows: diagnostic.rows)
                let table = try MARSPercentError.table(samples, weights: weights, percent: percent, cancellation: cancellation)
                run.minitabTables = (run.minitabTables ?? []) + [table]
            }
            if defaults || option("GFIT") != nil {
                var graph = MinitabProjectGraph(title: "Прогноз и фактический отклик")
                graph.xy = .init(xAxis: selected.response, yAxis: "Прогноз · \(selected.response)", series: samples,
                                 connected: false, equalityLine: true, separatePanels: true)
                if graph.isValid { graphs.append(graph) }
            }
            if defaults || option("GRBO") != nil,
               let graph = RandomForestRegression.residualGraph(samples, percent: option("RTYP")?.tokens.last?.value == "2") {
                graphs.append(graph)
            }
        }
        run.minitabGraphs = graphs.isEmpty ? nil : graphs
        let outputs = try stored.map { try $0.0.column(for: result, response: response, name: $0.1) }
        return (run, outputs)
    }

    func validate() throws {
        guard objectID > 0, (1...2048).contains(inputs.count), intercept.isFinite, terms.count <= 4096,
              alternativeIndex.map({ $0 == terms.count(where: { $0.coefficient != 0 }) + 1 }) != false,
              alternativeIndices.map({ $0.count <= 4097 && Set($0).count == $0.count
                  && $0.allSatisfy { (1...4097).contains($0) } }) != false else { throw Self.invalid }
        for input in inputs {
            guard input.imputed?.isFinite != false else { throw Self.invalid }
            if let levels = input.levels {
                guard !levels.isEmpty, levels.count == input.codes.count, Set(levels).count == levels.count,
                      levels.allSatisfy({
                          switch $0 {
                          case .number(let value): value.isFinite
                          case .text: true
                          case .missing: false
                          }
                      }), input.codes.allSatisfy({ $0 > 0 }) else { throw Self.invalid }
            }
        }
        for (index, term) in terms.enumerated() {
            guard inputs.indices.contains(term.input), term.coefficient.isFinite,
                  term.parent.map({ (0..<index).contains($0) }) ?? true else { throw Self.invalid }
            if case .hinge(let knot, _) = term.function, !knot.isFinite || Self.missingRange.contains(knot) {
                throw Self.invalid
            }
        }
    }

    var predictionInputs: [CARTRegression.PredictionInput] {
        inputs.map { input in
            let kind: Column.Kind = input.levels?.first?.number == nil && input.levels != nil ? .text : .numeric
            return .init(name: input.name, kind: kind, categorical: input.levels != nil, levels: input.levels.map(Set.init))
        }
    }

    func predict(_ row: [Cell]) throws -> Double? {
        guard row.count == inputs.count else { throw Self.invalid }
        let prepared = try zip(row, inputs).map { cell, input -> (value: Double?, observed: Bool) in
            if cell == .missing || cell.number.map(Self.missingRange.contains) == true {
                return (input.imputed, false)
            }
            if let levels = input.levels {
                guard let index = levels.firstIndex(of: cell) else {
                    throw SigmaError.invalid("Неизвестный уровень предиктора «\(input.name)».")
                }
                return (Double(input.codes[index]), true)
            }
            guard let value = cell.number, value.isFinite else {
                throw SigmaError.invalid("Для предиктора «\(input.name)» требуется число.")
            }
            return (value, true)
        }
        var scores: [Double] = []
        scores.reserveCapacity(terms.count)
        var total = intercept
        for term in terms {
            let input = prepared[term.input]
            let score: Double
            switch term.function {
            case .hinge(let knot, let reversed):
                guard let value = input.value else { return nil }
                score = max(0, reversed ? knot - value : value - knot)
            case .levels(let levels):
                guard let value = input.value, let code = Int(exactly: value), code > 0 else { return nil }
                score = levels.contains(code - 1) ? 1 : 0
            case .indicator(let observed):
                score = input.observed == observed ? 1 : 0
            }
            let termScore = score * (term.parent.map { scores[$0] } ?? 1)
            scores.append(termScore)
            total += termScore * term.coefficient
        }
        guard total.isFinite else { throw Statistics.rangeError }
        return total
    }

    static func == (lhs: MinitabMARSScoring, rhs: MinitabMARSScoring) -> Bool {
        lhs.objectID == rhs.objectID && lhs.commandID == rhs.commandID && lhs.response == rhs.response
            && lhs.inputs == rhs.inputs && lhs.intercept == rhs.intercept && lhs.terms == rhs.terms
            && lhs.alternativeIndex == rhs.alternativeIndex && lhs.alternativeIndices == rhs.alternativeIndices
    }
}
