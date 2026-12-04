import Foundation

public struct AnalysisMetric: Codable, Equatable, Sendable {
    public let name: String
    public let value: Double

    public init(_ name: String, _ value: Double) {
        self.name = name
        self.value = value
    }
}

public struct HistogramBin: Codable, Equatable, Identifiable, Sendable {
    public let lower: Double
    public let upper: Double
    public let count: Int
    public var id: Double { lower }
}

public struct AnalysisRun: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public internal(set) var title: String
    public internal(set) var worksheet: String
    public internal(set) var worksheetID: Int?
    public internal(set) var worksheetRevision: UUID?
    public let inputs: [String]
    public let parameters: [String]
    public let metrics: [AnalysisMetric]
    public var tTestPlots: TTestPlots? = nil
    public var minitabTables: [MinitabProjectTable]? = nil
    public internal(set) var mixtureModel: MixtureRegression.SavedModel? = nil
    public internal(set) var taguchiModels: [TaguchiAnalysis.SavedModel]? = nil
    public var minitabCommandLines: [String]? = nil
    public internal(set) var offersCollectionForm: Bool?
    public internal(set) var offersExperimentChecklist: Bool?
    public internal(set) var offersScreeningModel: Bool?
    public internal(set) var minitabOutputText: [String]?
    var minitabSourceColumns: [String]? = nil
    public internal(set) var minitabGraphs: [MinitabProjectGraph]? = nil
    public var twoVarianceSummary: TwoVarianceSummary? {
        minitabTables.flatMap { TwoVarianceSummary(tables: $0) }
    }
    public internal(set) var pareto: ParetoAnalysis.Result? = nil
    public internal(set) var processRunChart: ProcessRunChart.Result? = nil
    var minitabGraphCommand: MinitabGraphCommand? = nil
    public let histogram: [HistogramBin]
    public internal(set) var controlCharts: [ControlChartSeries]?
    public let dispersionDiagnostic: AttributeDispersion?
    public let regression: LinearRegressionResult?
    public internal(set) var generalLinearTablesOnly: Bool? = nil
    public internal(set) var fittedLine: FittedLine.Result? = nil
    public var responseSurface: Bool? = nil
    public var definitiveScreening: Bool? = nil
    public internal(set) var storedResponseSurface: LinearRegressionModel? = nil
    public internal(set) var randomBatchStabilityModel: MixedEffectsModel.PredictionModel? = nil
    public internal(set) var fixedBatchStabilityModel: Bool? = nil
    public internal(set) var storedLinearRegression: LinearRegressionModel? = nil
    public internal(set) var storedMixedEffectsModel: MixedEffectsModel.PredictionModel? = nil
    public internal(set) var storedFactorialRegression: LinearRegressionModel? = nil
    public internal(set) var surfacePlot: ResponseSurfaceGrid? = nil
    public internal(set) var responseOptimization: ResponseOptimizer.Result? = nil
    var minitabResponseSurfaceRecord: Data? = nil
    var minitabLinearRegressionRecord: Data? = nil
    var minitabGeneralizedRecord: Data? = nil
    public let binaryLogistic: BinaryLogistic.Result?
    public let poissonRegression: PoissonRegression.Result?
    public let storedGeneralizedModel: StoredGeneralizedModel?
    public let generalizedPrediction: GeneralizedPredictionBatch?
    public let oneWayANOVA: OneWayANOVA.Result?
    public let fullyNestedANOVA: FullyNestedANOVA.Result?
    public let mixedEffects: MixedEffectsModel.Result?
    public internal(set) var mixedTablesOnly: Bool? = nil
    public let mixedPrediction: MixedEffectsModel.PredictionReport?
    public internal(set) var mixedComparisons: MixedEffectsModel.ComparisonReport? = nil
    public let rankTest: RankTests.Result?
    public let friedman: FriedmanTest.Result?
    public let moodMedian: MoodMedianTest.Result?
    public let oneSampleNonparametric: OneSampleNonparametrics.Report?
    public let principalComponents: PrincipalComponents.Result?
    public let principalComponentsPlot: PrincipalComponents.Plot?
    public let clustering: HierarchicalClustering.Result?
    public let kMeans: KMeans.Result?
    public let discriminant: DiscriminantAnalysis.Result?
    public let itemAnalysis: ItemAnalysis.Result?
    public let correspondence: CorrespondenceAnalysis.Result?
    public let multipleCorrespondence: MultipleCorrespondence.Result?
    public let seriesCorrelations: SeriesCorrelations.Result?
    public let movingAverage: MovingAverage.Result?
    public let singleExponential: SingleExponential.Result?
    public let doubleExponential: DoubleExponential.Result?
    public let holtWinters: HoltWinters.Result?
    public let arima: ARIMA.Result?
    public var automaticARIMA: AutomaticARIMA.Result?
    public let adf: AugmentedDickeyFuller.Result?
    public let boxCoxTimeSeries: TimeSeriesBoxCox.Result?
    public let attributeCapability: AttributeCapability.Result?
    public let nonparametricCapability: NonparametricCapability.Result?
    public let nonnormalCapability: NonnormalCapability.Result?
    public let normalCapability: NormalCapability.Result?
    public let johnson: JohnsonTransformation.Result?
    public let distributionIdentification: DistributionIdentification.Result?
    public let reliabilityDistributionID: ReliabilityDistributionID.Result?
    public let reliabilityDistributionOverview: ReliabilityDistributionOverview.Result?
    public let reliabilityLifeTest: ReliabilityLifeTest.Result?
    public let warrantyPrediction: WarrantyPrediction.Result?
    public let repairableGrowth: RepairableGrowth.Result?
    public let parametricGrowth: ParametricGrowth.Result?
    public let probit: Probit.Result?
    public let lifeRegression: LifeRegression.Result?
    public let coxRegression: CoxRegression.Result?
    public let twoLevelFactorial: TwoLevelFactorial.Report?
    public let generalFactorialDesign: FactorialDesignReport?
    public let factorialAnalysis: FactorialAnalysis.Result?
    public let binaryFactorialAnalysis: BinaryFactorialAnalysis.Result?
    public let automatedCapability: AutomatedCapability.Result?
    public let gageRR: GageRR.Result?
    public let emp: EMP.Result?
    public let expandedGage: ExpandedGage.Result?
    public let toleranceIntervals: ToleranceIntervals.Result?
    public let toleranceSampleSize: ToleranceSampleSize.Result?
    public let acceptanceSampling: AcceptanceSampling.Result?
    public let variableAcceptanceSampling: VariableAcceptanceSampling.Result?
    public let acceptanceDecision: VariableAcceptanceSampling.Decision?
    public let demonstrationTestPlan: DemonstrationTestPlan.Result?
    public let estimationTestPlan: EstimationTestPlan.Result?
    public let acceleratedTestPlan: AcceleratedTestPlan.Result?
    public let typeOneGage: TypeOneGage.Result?
    public let gageLinearity: GageLinearity.Result?
    public let gageRunChart: GageRunChart.Result?
    public let attributeGage: AttributeGage.Result?
    public let attributeAgreement: AttributeAgreement.Result?
    public let decomposition: SeasonalDecomposition.Result?
    public let trendAnalysis: TrendAnalysis.Result?
    public let timeSeriesPlot: TimeSeriesPlot.Result?
    public let factorAnalysis: FactorAnalysis.Result?
    public let factorPlot: FactorAnalysis.Plot?
    public let factorDetail: Int?
    public let factorSorted: Bool?
    public let factorCutoff: Double?

    public var linearRegressionForFactorialPlot: LinearRegressionModel? {
        guard fixedBatchStabilityModel != true, responseSurface != true else { return nil }
        return storedLinearRegression ?? regression?.model
    }

    var isGeneralLinearModel: Bool {
        generalLinearTablesOnly != nil || title == "Общая линейная модель" || title.hasPrefix("Сохранённая общая линейная модель · ")
    }

    public var factorialPredictionModel: LinearRegressionModel? {
        if let storedFactorialRegression { return storedFactorialRegression }
        guard let factorialAnalysis, factorialAnalysis.fit.errorDF > 0,
              let model = factorialAnalysis.predictionModel, model.factorialProjection?.curvatureIndex == nil
        else { return nil }
        return model
    }

    public var factorialGraphModel: PredictionFit? {
        guard definitiveScreening != true, responseSurface != true else { return nil }
        if let model = storedFactorialRegression ?? factorialAnalysis?.predictionModel {
            return .linear(model, errorDF: factorialAnalysis?.fit.errorDF ?? model.comparisonErrorDF)
        }
        if let model = binaryFactorialAnalysis?.predictionModel { return .generalized(.binary(model)) }
        guard case .binary(let model) = generalizedFit,
              model.factorialProjection != nil || model.factorialInputCoding != nil else { return nil }
        return .generalized(.binary(model))
    }

    public var mixedPredictionModel: MixedEffectsModel.PredictionModel? {
        mixedEffects?.predictionModel ?? storedMixedEffectsModel
    }

    public var factorialCovariateMeans: [String: Double] {
        factorialPredictionModel?.comparisonCovariateMeans ?? binaryFactorialAnalysis?.predictionModel?.factorialCovariateMeans ?? [:]
    }

    public var generalizedFit: StoredGeneralizedModel.Fit? {
        if let storedGeneralizedModel { return storedGeneralizedModel.fit }
        if let binary = binaryLogistic?.model { return .binary(binary) }
        if let binary = binaryFactorialAnalysis?.predictionModel, binary.factorialProjection?.curvatureIndex == nil {
            return .binary(binary)
        }
        return poissonRegression.map { .poisson($0.model) }
    }

    public init(title: String, worksheet: String, worksheetID: Int? = nil,
                worksheetRevision: UUID? = nil, inputs: [String], parameters: [String] = [],
                metrics: [AnalysisMetric], histogram: [HistogramBin] = [],
                controlCharts: [ControlChartSeries]? = nil, dispersionDiagnostic: AttributeDispersion? = nil,
                regression: LinearRegressionResult? = nil, oneWayANOVA: OneWayANOVA.Result? = nil,
                fullyNestedANOVA: FullyNestedANOVA.Result? = nil, mixedEffects: MixedEffectsModel.Result? = nil,
                mixedPrediction: MixedEffectsModel.PredictionReport? = nil, rankTest: RankTests.Result? = nil,
                friedman: FriedmanTest.Result? = nil, moodMedian: MoodMedianTest.Result? = nil,
                oneSampleNonparametric: OneSampleNonparametrics.Report? = nil,
                binaryLogistic: BinaryLogistic.Result? = nil, poissonRegression: PoissonRegression.Result? = nil,
                storedGeneralizedModel: StoredGeneralizedModel? = nil, generalizedPrediction: GeneralizedPredictionBatch? = nil,
                principalComponents: PrincipalComponents.Result? = nil, principalComponentsPlot: PrincipalComponents.Plot? = nil,
                factorAnalysis: FactorAnalysis.Result? = nil, factorPlot: FactorAnalysis.Plot? = nil,
                factorDetail: Int? = nil, factorSorted: Bool? = nil, factorCutoff: Double? = nil,
                clustering: HierarchicalClustering.Result? = nil, kMeans: KMeans.Result? = nil,
                discriminant: DiscriminantAnalysis.Result? = nil, itemAnalysis: ItemAnalysis.Result? = nil,
                correspondence: CorrespondenceAnalysis.Result? = nil,
                multipleCorrespondence: MultipleCorrespondence.Result? = nil,
                seriesCorrelations: SeriesCorrelations.Result? = nil, movingAverage: MovingAverage.Result? = nil,
                timeSeriesPlot: TimeSeriesPlot.Result? = nil, trendAnalysis: TrendAnalysis.Result? = nil,
                singleExponential: SingleExponential.Result? = nil, doubleExponential: DoubleExponential.Result? = nil,
                decomposition: SeasonalDecomposition.Result? = nil, holtWinters: HoltWinters.Result? = nil,
                arima: ARIMA.Result? = nil, automaticARIMA: AutomaticARIMA.Result? = nil,
                adf: AugmentedDickeyFuller.Result? = nil, boxCoxTimeSeries: TimeSeriesBoxCox.Result? = nil,
                attributeCapability: AttributeCapability.Result? = nil,
                nonparametricCapability: NonparametricCapability.Result? = nil,
                nonnormalCapability: NonnormalCapability.Result? = nil,
                normalCapability: NormalCapability.Result? = nil,
                johnson: JohnsonTransformation.Result? = nil,
                distributionIdentification: DistributionIdentification.Result? = nil,
                automatedCapability: AutomatedCapability.Result? = nil,
                gageRR: GageRR.Result? = nil, typeOneGage: TypeOneGage.Result? = nil,
                gageLinearity: GageLinearity.Result? = nil, gageRunChart: GageRunChart.Result? = nil,
                attributeGage: AttributeGage.Result? = nil, attributeAgreement: AttributeAgreement.Result? = nil,
                emp: EMP.Result? = nil, expandedGage: ExpandedGage.Result? = nil,
                toleranceIntervals: ToleranceIntervals.Result? = nil,
                toleranceSampleSize: ToleranceSampleSize.Result? = nil,
                acceptanceSampling: AcceptanceSampling.Result? = nil,
                variableAcceptanceSampling: VariableAcceptanceSampling.Result? = nil,
                acceptanceDecision: VariableAcceptanceSampling.Decision? = nil,
                demonstrationTestPlan: DemonstrationTestPlan.Result? = nil,
                estimationTestPlan: EstimationTestPlan.Result? = nil,
                acceleratedTestPlan: AcceleratedTestPlan.Result? = nil,
                reliabilityDistributionID: ReliabilityDistributionID.Result? = nil,
                reliabilityDistributionOverview: ReliabilityDistributionOverview.Result? = nil,
                reliabilityLifeTest: ReliabilityLifeTest.Result? = nil, warrantyPrediction: WarrantyPrediction.Result? = nil,
                repairableGrowth: RepairableGrowth.Result? = nil,
                parametricGrowth: ParametricGrowth.Result? = nil, probit: Probit.Result? = nil,
                lifeRegression: LifeRegression.Result? = nil, coxRegression: CoxRegression.Result? = nil,
                twoLevelFactorial: TwoLevelFactorial.Report? = nil, factorialAnalysis: FactorialAnalysis.Result? = nil,
                binaryFactorialAnalysis: BinaryFactorialAnalysis.Result? = nil,
                generalFactorialDesign: FactorialDesignReport? = nil) {
        self.title = title
        self.worksheet = worksheet
        self.worksheetID = worksheetID
        self.worksheetRevision = worksheetRevision
        self.inputs = inputs
        self.parameters = parameters
        self.metrics = metrics
        self.histogram = histogram
        self.controlCharts = controlCharts
        self.dispersionDiagnostic = dispersionDiagnostic
        self.regression = regression
        self.binaryLogistic = binaryLogistic
        self.poissonRegression = poissonRegression
        self.storedGeneralizedModel = storedGeneralizedModel
        self.generalizedPrediction = generalizedPrediction
        self.oneWayANOVA = oneWayANOVA
        self.fullyNestedANOVA = fullyNestedANOVA
        self.mixedEffects = mixedEffects
        self.mixedPrediction = mixedPrediction
        self.rankTest = rankTest
        self.friedman = friedman
        self.moodMedian = moodMedian
        self.oneSampleNonparametric = oneSampleNonparametric
        self.principalComponents = principalComponents
        self.principalComponentsPlot = principalComponentsPlot
        self.clustering = clustering
        self.kMeans = kMeans
        self.discriminant = discriminant
        self.itemAnalysis = itemAnalysis
        self.correspondence = correspondence
        self.multipleCorrespondence = multipleCorrespondence
        self.seriesCorrelations = seriesCorrelations
        self.movingAverage = movingAverage
        self.singleExponential = singleExponential
        self.doubleExponential = doubleExponential
        self.holtWinters = holtWinters
        self.arima = arima
        self.automaticARIMA = automaticARIMA
        self.adf = adf
        self.boxCoxTimeSeries = boxCoxTimeSeries
        self.attributeCapability = attributeCapability
        self.nonparametricCapability = nonparametricCapability
        self.nonnormalCapability = nonnormalCapability
        self.normalCapability = normalCapability
        self.johnson = johnson
        self.distributionIdentification = distributionIdentification
        self.reliabilityDistributionID = reliabilityDistributionID
        self.reliabilityDistributionOverview = reliabilityDistributionOverview
        self.reliabilityLifeTest = reliabilityLifeTest
        self.warrantyPrediction = warrantyPrediction
        self.repairableGrowth = repairableGrowth
        self.parametricGrowth = parametricGrowth
        self.probit = probit
        self.lifeRegression = lifeRegression
        self.coxRegression = coxRegression
        self.twoLevelFactorial = twoLevelFactorial
        self.generalFactorialDesign = generalFactorialDesign
        self.factorialAnalysis = factorialAnalysis
        self.binaryFactorialAnalysis = binaryFactorialAnalysis
        self.automatedCapability = automatedCapability
        self.gageRR = gageRR
        self.emp = emp
        self.expandedGage = expandedGage
        self.toleranceIntervals = toleranceIntervals
        self.toleranceSampleSize = toleranceSampleSize
        self.acceptanceSampling = acceptanceSampling
        self.variableAcceptanceSampling = variableAcceptanceSampling
        self.acceptanceDecision = acceptanceDecision
        self.demonstrationTestPlan = demonstrationTestPlan
        self.estimationTestPlan = estimationTestPlan
        self.acceleratedTestPlan = acceleratedTestPlan
        self.typeOneGage = typeOneGage
        self.gageLinearity = gageLinearity
        self.gageRunChart = gageRunChart
        self.attributeGage = attributeGage
        self.attributeAgreement = attributeAgreement
        self.decomposition = decomposition
        self.trendAnalysis = trendAnalysis
        self.timeSeriesPlot = timeSeriesPlot
        self.factorAnalysis = factorAnalysis
        self.factorPlot = factorPlot
        self.factorDetail = factorDetail
        self.factorSorted = factorSorted
        self.factorCutoff = factorCutoff
    }
}

public struct SigmaProject: Codable, Equatable, Sendable {
    public struct Dialog: Codable, Equatable, Sendable {
        public let identifier: String
        public let worksheetID: Int
        public let parameters: Data?

        public init(identifier: String, worksheetID: Int, parameters: Data? = nil) {
            self.identifier = identifier
            self.worksheetID = worksheetID
            self.parameters = parameters
        }
    }

    public struct Report: Codable, Equatable, Identifiable, Sendable {
        public struct Item: Codable, Equatable, Identifiable, Sendable {
            public enum Output: Codable, Hashable, Sendable {
                case table(Int)
                case graph(Int)
            }

            public enum Content: Codable, Equatable, Sendable {
                case text(String)
                case analysis(runID: UUID, caption: String)
                case output(runID: UUID, selection: Output, caption: String)

                var analysisID: UUID? {
                    switch self {
                    case .text: nil
                    case .analysis(let id, _), .output(let id, _, _): id
                    }
                }
            }

            public let id: UUID
            public var content: Content

            public init(_ content: Content, id: UUID = UUID()) {
                self.id = id
                self.content = content
            }
        }

        public let id: UUID
        public var title: String
        public var items: [Item]

        public init(title: String, items: [Item] = [], id: UUID = UUID()) {
            self.id = id
            self.title = title
            self.items = items
        }
    }

    private var version = 1
    public var workbook: Workbook
    public var runs: [AnalysisRun]
    public var lastDialog: Dialog?
    public var dialogSettings: [String: Data]?
    private var savedSessionHistory: [SessionCommands.Record]?
    private var savedAgentOperations: [SessionCommands.Record.AgentOrigin]?
    private var savedReports: [Report]?

    public var reports: [Report] {
        get { savedReports ?? [] }
        set { savedReports = newValue.isEmpty ? nil : newValue }
    }

    public var agentOperations: [SessionCommands.Record.AgentOrigin] {
        get { savedAgentOperations ?? [] }
        set { savedAgentOperations = newValue.isEmpty ? nil : newValue }
    }

    public var sessionHistory: [SessionCommands.Record] {
        get { savedSessionHistory ?? [] }
        set { savedSessionHistory = newValue.isEmpty ? nil : newValue }
    }

    public init(workbook: Workbook, runs: [AnalysisRun] = []) {
        self.workbook = workbook
        self.runs = runs
    }

    public func encode() throws -> Data {
        let data = try JSONEncoder().encode(self)
        guard data.count <= WorkbookReading.maxFile else {
            throw SigmaError.invalid("Проект превышает 32 МиБ и не может быть сохранён в этой версии.")
        }
        return data
    }

    public func isOutdated(_ run: AnalysisRun) -> Bool {
        guard let id = run.worksheetID else { return false }
        guard let sheet = workbook.sheets.first(where: { $0.id == id }) else { return true }
        return sheet.dataRevision != run.worksheetRevision
    }

    public static func decode(_ data: Data) throws -> Self {
        guard data.count <= WorkbookReading.maxFile else { throw SigmaError.invalid("Проект превышает 32 МиБ.") }
        var project = try JSONDecoder().decode(Self.self, from: data)
        guard project.version == 1 else { throw SigmaError.invalid("Эта версия проекта пока не поддерживается.") }
        try Workbook.checkDimensions(project.workbook.sheets)
        // Older duplicates inherited their source matrix UUID. Imported worksheets own their original IDs.
        var matrixIDs = Set(project.workbook.sheets.filter { $0.minitabIdentity != nil }.flatMap { sheet in
            sheet.matrixIdentities?.values.compactMap { $0.uuid?.lowercased() } ?? []
        })
        for index in project.workbook.sheets.indices where project.workbook.sheets[index].minitabIdentity == nil {
            for (key, matrix) in project.workbook.sheets[index].matrixIdentities ?? [:] {
                guard let uuid = matrix.uuid, !matrixIDs.insert(uuid.lowercased()).inserted else { continue }
                let replacement = UUID().uuidString.lowercased()
                project.workbook.sheets[index].matrixIdentities?[key] = .init(name: matrix.name, uuid: replacement)
                matrixIDs.insert(replacement)
            }
        }
        // Earlier projects recorded missing worksheet objects only in the workbook's import warnings.
        for warning in project.workbook.unhandled {
            if let match = warning.wholeMatch(of: #/(.+): константы без импорта \(([0-9]+)\)/#),
               let count = Int(match.2), count > 0,
               let index = project.workbook.sheets.firstIndex(where: { $0.name == match.1 && $0.minitabIdentity != nil }),
               project.workbook.sheets[index].unimportedConstantCount == nil {
                project.workbook.sheets[index].unimportedConstantCount = count
                continue
            }
            let sheetName: String
            let count: Int
            if let match = warning.wholeMatch(of: #/(.+): сохранённые модели без импорта \(([0-9]+)\)/#),
               let value = Int(match.2), value > 0 {
                sheetName = String(match.1)
                count = value
            } else if warning.hasSuffix(": модели") {
                sheetName = String(warning.dropLast(": модели".count))
                count = 1
            } else { continue }
            if let index = project.workbook.sheets.firstIndex(where: { $0.name == sheetName && $0.minitabIdentity != nil }),
               project.workbook.sheets[index].unimportedModelCount == nil {
                project.workbook.sheets[index].unimportedModelCount = count
            }
        }
        for sheet in project.workbook.sheets {
            try sheet.validateFormulas()
            for column in sheet.columns {
                guard column.values.allSatisfy({ cell in
                    switch cell {
                    case .number(let number): column.kind != .text && number.isFinite
                    case .text: column.kind == .text
                    case .missing: true
                    }
                }) else { throw SigmaError.invalid("Значения не соответствуют типу столбца «\(column.name)».") }
            }
        }
        guard Set(project.runs.map(\.id)).count == project.runs.count else {
            throw SigmaError.invalid("Повреждена история расчётов.")
        }
        for index in project.runs.indices {
            guard var command = project.runs[index].minitabGraphCommand,
                  (command.previewVersion ?? 0) < MinitabGraphCommand.currentPreviewVersion else { continue }
            try command.validate()
            let preview = command.rebuildPreview()
            if !preview.graphs.isEmpty { project.runs[index].minitabGraphs = preview.graphs }
            if preview.actions.contains(.printForm) { project.runs[index].offersCollectionForm = true }
            if preview.actions.contains(.checklist) { project.runs[index].offersExperimentChecklist = true }
            if preview.actions.contains(.fitScreening) { project.runs[index].offersScreeningModel = true }
            if !preview.text.isEmpty { project.runs[index].minitabOutputText = preview.text }
            command.previewVersion = MinitabGraphCommand.currentPreviewVersion
            project.runs[index].minitabGraphCommand = command
        }
        for run in project.runs {
            try run.surfacePlot?.validate()
            try run.fittedLine?.validate()
            try run.responseOptimization?.validate()
            try run.storedMixedEffectsModel?.validateStored()
            try run.minitabTables?.forEach { try $0.validate() }
            try run.pareto?.validate()
            try run.processRunChart?.validate()
            try run.tTestPlots?.validate()
            try run.minitabGraphCommand?.validate()
            guard run.minitabGraphs?.allSatisfy(\.isValid) != false else {
                throw WorkbookReading.archiveError
            }
            try run.principalComponents?.validate()
            try run.factorAnalysis?.validate()
            try run.clustering?.validate()
            try run.kMeans?.validate()
            try run.discriminant?.validate()
            try run.itemAnalysis?.validate()
            try run.correspondence?.validate()
            try run.multipleCorrespondence?.validate()
            try run.seriesCorrelations?.validate()
            try run.movingAverage?.validate()
            try run.singleExponential?.validate()
            try run.doubleExponential?.validate()
            try run.holtWinters?.validate()
            try run.arima?.validate()
            if let selection = run.automaticARIMA {
                guard let model = run.arima else { throw SigmaError.invalid("В отчёте подбора отсутствует модель ARIMA.") }
                try selection.validate(model: model)
            }
            try run.adf?.validate()
            try run.boxCoxTimeSeries?.validate()
            try run.attributeCapability?.validate()
            try run.nonparametricCapability?.validate()
            try run.nonnormalCapability?.validate()
            try run.normalCapability?.validate()
            try run.moodMedian?.validate()
            try run.oneWayANOVA?.validate()
            try run.johnson?.validate()
            try run.distributionIdentification?.validate()
            try run.reliabilityDistributionID?.validate()
            try run.reliabilityDistributionOverview?.validate()
            try run.reliabilityLifeTest?.validate()
            try run.warrantyPrediction?.validate()
            try run.repairableGrowth?.validate()
            try run.parametricGrowth?.validate()
            try run.probit?.validate()
            try run.lifeRegression?.validate()
            try run.coxRegression?.validate()
            try run.twoLevelFactorial?.validate()
            try run.generalFactorialDesign?.validate()
            try run.factorialAnalysis?.validate()
            try run.regression?.screeningEffects?.validate()
            try run.binaryFactorialAnalysis?.validate()
            try run.automatedCapability?.validate()
            try run.gageRR?.validate()
            try run.emp?.validate()
            try run.expandedGage?.validate()
            try run.toleranceIntervals?.validate()
            try run.toleranceSampleSize?.validate()
            try run.acceptanceSampling?.validate()
            try run.variableAcceptanceSampling?.validate()
            try run.acceptanceDecision?.validate()
            try run.demonstrationTestPlan?.validate()
            try run.estimationTestPlan?.validate()
            try run.acceleratedTestPlan?.validate()
            try run.typeOneGage?.validate()
            try run.gageLinearity?.validate()
            try run.gageRunChart?.validate()
            try run.attributeGage?.validate()
            try run.attributeAgreement?.validate()
            try run.decomposition?.validate()
            try run.trendAnalysis?.validate()
            try run.timeSeriesPlot?.validate()
        }
        return project
    }
}
