import CryptoKit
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
    // Keep the archived tree off the stack when reports are copied during MPX import.
    indirect enum CARTArchive: Codable, Equatable, Sendable {
        case tree(CARTRegression.StoredSequence)
        case variant(CARTRegression.PredictionTarget)
        case classification(CARTRegression.StoredSequence)
        case nativeClassification(CARTRegression.StoredSequence)
        case classificationVariant(CARTRegression.PredictionTarget)

        func validateClassification() throws {
            switch self {
            case .classification(let model), .nativeClassification(let model):
                guard model.classification != nil else { throw SigmaError.invalid("Повреждена сохранённая модель классификации CART.") }
                try model.validate()
            case .classificationVariant(let target) where target.objectID > 0 && (-1023...1023).contains(target.offset):
                break
            default:
                throw SigmaError.invalid("Повреждена сохранённая модель классификации CART.")
            }
        }
    }

    // Keep MARS models off the stack when reports are copied during MPX import.
    private indirect enum MARSArchive: Codable, Equatable, Sendable {
        case fitted(MARSRegression.Result)
        case native(MinitabMARSScoring)

        private struct Native: Codable {
            let nativeMPX: MinitabMARSScoring
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let imported = try? container.decode(Native.self) {
                self = .native(imported.nativeMPX)
            } else {
                self = .fitted(try container.decode(MARSRegression.Result.self))
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .fitted(let model):
                try container.encode(model)
            case .native(let model):
                try container.encode(Native(nativeMPX: model))
            }
        }
    }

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
    public internal(set) var automaticRegressionObjectID: Int? = nil
    var automaticClassificationModel: AutomaticClassification.SavedModel? = nil
    var automaticRegressionTraining: AutomaticRegression.Training? = nil
    public var hasAutomaticRegressionAlternatives: Bool { automaticRegressionTraining != nil }
    public var automaticRegressionAlternativeTables: [MinitabProjectTable] { automaticRegressionTraining?.alternativeTables ?? [] }
    mutating func restoreAutomaticClassification(_ archive: AutomaticClassification.Archive) throws {
        binaryLogistic = archive.logistic
        automaticClassificationModel = archive.model
        do {
            _ = try AutomaticClassification.Forecast(self)
        } catch {
            automaticClassificationModel = nil
            binaryLogistic = nil
            throw error
        }
    }

    public var automaticClassificationAlternativeObjectID: Int? {
        guard let saved = automaticClassificationModel, saved.training != nil else { return nil }
        return saved.id
    }
    public var automaticClassificationAlternativeTables: [MinitabProjectTable] {
        minitabTables?.filter { $0.title == "Оптимизация гиперпараметров" } ?? []
    }
    public var automaticClassificationPrediction: (command: String, inputs: [CARTRegression.PredictionInput])? {
        guard let saved = automaticClassificationModel, let forecast = try? AutomaticClassification.Forecast(self) else { return nil }
        let verb = saved.logisticAlternative == true ? "LRPREDICT" : "ACTPREDICT"
        return ("\(verb) \(saved.id)", forecast.inputs)
    }
    public internal(set) var multipleRegressionObjectID: Int? = nil
    public var automaticRegressionPredictionInputs: [CARTRegression.PredictionInput]? {
        guard automaticRegressionObjectID != nil || multipleRegressionObjectID != nil else { return nil }
        return AutomaticRegression.ForecastModel(self)?.inputs
    }
    private var marsRegression: MARSArchive? = nil

    var fittedMARS: MARSRegression.Result? {
        get {
            guard case .fitted(let model) = marsRegression else { return nil }
            return model
        }
        set { marsRegression = newValue.map(MARSArchive.fitted) }
    }

    var nativeMARS: MinitabMARSScoring? {
        get {
            guard case .native(let model) = marsRegression else { return nil }
            return model
        }
        set { marsRegression = newValue.map(MARSArchive.native) }
    }

    public var marsObjectID: Int? {
        guard automaticRegressionObjectID == nil else { return nil }
        if let nativeMARS { return nativeMARS.alternativeIndex == nil ? nativeMARS.objectID : nil }
        guard let model = fittedMARS, model.objectID > 0, model.alternativeIndex == nil else { return nil }
        return model.objectID
    }
    public var marsPredictionObjectID: Int? { nativeMARS?.objectID ?? marsObjectID }
    public var marsPredictionInputs: [CARTRegression.PredictionInput] {
        if let nativeMARS { return nativeMARS.predictionInputs }
        guard marsObjectID != nil, let model = fittedMARS else { return [] }
        return zip(model.inputs, model.categoricalLevels).map { name, levels in
            let kind: Column.Kind = levels?.first.map { $0.number == nil ? .text : .numeric } ?? .numeric
            return .init(name: name, kind: kind, categorical: levels != nil, levels: levels.map(Set.init))
        }
    }
    public var marsAlternativeModelIndices: [Int] {
        if let nativeMARS { return nativeMARS.alternativeIndices ?? [] }
        guard marsObjectID != nil, let model = fittedMARS, let path = model.selection else { return [] }
        return path.candidates.indices.map { $0 + 1 }.filter { $0 != model.factors.count + 1 }
    }
    public internal(set) var mixtureModel: MixtureRegression.SavedModel? = nil
    public internal(set) var taguchiModels: [TaguchiAnalysis.SavedModel]? = nil
    var storedTreeNetRegression: TreeNetRegression.StoredModel? = nil
    var storedTreeNetClassification: TreeNetClassification.Model? = nil
    var storedRandomForestRegression: TreeNetRegression.StoredModel? = nil
    var storedRandomForestClassification: RandomForestClassification.Model? = nil
    public var randomForestClassificationObjectID: Int? { storedRandomForestClassification?.objectID }
    public var randomForestClassificationPredictionInputs: [CARTRegression.PredictionInput] {
        guard let model = storedRandomForestClassification else { return [] }
        return model.order.map { model.inputs[$0] }
    }
    public var randomForestRegressionObjectID: Int? { automaticRegressionObjectID == nil ? storedRandomForestRegression?.objectID : nil }
    public var randomForestRegressionPredictionInputs: [CARTRegression.PredictionInput] {
        guard let model = storedRandomForestRegression else { return [] }
        return model.predictionOrder.map { model.inputs[$0] }
    }
    public var treeNetClassificationObjectID: Int? { storedTreeNetClassification?.objectID }
    public var treeNetClassificationPredictionInputs: [CARTRegression.PredictionInput] {
        guard let model = storedTreeNetClassification else { return [] }
        return model.order.map { model.inputs[$0] }
    }
    public var treeNetRegressionObjectID: Int? { automaticRegressionObjectID == nil ? storedTreeNetRegression?.objectID : nil }
    var treeNetTrainingSource: [String]? {
        guard storedTreeNetRegression?.nativePredictionOrder == nil else { return nil }
        return storedTreeNetRegression?.tuning?.source ?? storedTreeNetRegression?.elimination?.source ?? minitabCommandLines
    }
    var treeNetClassificationTrainingSource: [String]? {
        storedTreeNetClassification?.tuning?.source ?? storedTreeNetClassification?.elimination?.source ?? minitabCommandLines
    }
    public var canTuneTreeNetModel: Bool {
        let classification = storedTreeNetClassification != nil
        guard classification || storedTreeNetRegression != nil,
              let source = classification ? treeNetClassificationTrainingSource : treeNetTrainingSource,
              let first = source.first?.split(whereSeparator: { $0.isWhitespace || $0 == ";" }).first else { return false }
        return (classification ? ["BCTREE", "BCTR"] : ["BRTREE", "BRTR"]).contains(first.uppercased())
    }
    public var treeNetTuningAllowsSubsample: Bool {
        guard storedTreeNetClassification != nil, let source = treeNetClassificationTrainingSource else { return true }
        return !source.contains { line in
            let verb = line.split(whereSeparator: { $0.isWhitespace || $0 == ";" }).first?.uppercased()
            return verb == "STSAMPLE" || verb == "STSA"
        }
    }
    public var treeNetAlternativeModelNumbers: [Int] {
        if let saved = storedTreeNetClassification?.elimination, saved.isValid,
           let table = minitabTables?.first(where: { $0.section == TreeNetClassification.eliminationSection }),
           table.rows.count == saved.removedColumns.count + 1 {
            return (1...table.rows.count).filter { $0 != saved.model }
        }
        guard let model = storedTreeNetRegression, model.nativePredictionOrder == nil,
              let table = minitabTables?.first(where: {
                  $0.section == TreeNetRegression.eliminationSection && $0.title == TreeNetRegression.bottomEliminationTitle
              }) else { return [] }
        let selected = model.elimination?.model ?? table.rows.firstIndex { $0.first?.text.hasSuffix("*") == true }.map { $0 + 1 }
        return table.rows.indices.map { $0 + 1 }.filter { $0 != selected }
    }
    func treeNetDependenceSeries(centered: Bool) -> [(model: TreeNetRegression.StoredModel, classLabel: String?, axis: String?)] {
        if let model = storedTreeNetRegression { return [(model, nil, nil)] }
        guard let model = storedTreeNetClassification else { return [] }
        let axis = TreeNetClassification.dependenceAxis(centered, binary: model.binary)
        return model.dependenceSeries.map { ($0.model, $0.classLabel, axis) }
    }
    public var treeNetPartialDependenceColumns: [String] {
        storedTreeNetRegression?.partialDependenceTraining?.predictorIDs
            ?? storedTreeNetClassification?.partialDependenceTraining?.predictorIDs ?? []
    }
    public var treeNetPredictionInputs: [CARTRegression.PredictionInput] {
        guard let model = storedTreeNetRegression else { return [] }
        return model.predictionOrder.map { model.inputs[$0] }
    }
    var cartArchive: CARTArchive? = nil
    var storedCARTRegression: CARTRegression.StoredSequence? {
        get {
            guard case .tree(let sequence) = cartArchive else { return nil }
            return sequence
        }
        set { cartArchive = newValue.map(CARTArchive.tree) }
    }
    public var cartRegressionObjectID: Int? { automaticRegressionObjectID == nil ? storedCARTRegression?.objectID : nil }
    public var cartRegressionAlternatives: [CARTRegression.Alternative] { storedCARTRegression?.alternatives ?? [] }
    var storedCARTClassification: CARTRegression.StoredSequence? {
        get {
            guard case .classification(let sequence) = cartArchive else { return nil }
            return sequence
        }
        set { cartArchive = newValue.map(CARTArchive.classification) }
    }
    public var isCARTClassification: Bool {
        switch cartArchive {
        case .classification, .nativeClassification, .classificationVariant: true
        default: false
        }
    }
    var nativeCARTClassification: CARTRegression.StoredSequence? {
        guard case .nativeClassification(let model) = cartArchive else { return nil }
        return model
    }
    public var cartObjectID: Int? { cartRegressionObjectID ?? (storedCARTClassification ?? nativeCARTClassification)?.objectID }
    public var cartAlternatives: [CARTRegression.Alternative] {
        (storedCARTRegression ?? storedCARTClassification ?? nativeCARTClassification)?.alternatives ?? []
    }
    public var cartClassificationCostPlot: MinitabProjectGraph? {
        guard isCARTClassification,
              let table = nativeCARTClassification?.nativeCostPlotTable
                ?? minitabTables?.first(where: { $0.title == CARTRegression.classificationCostPlotTitle }) else { return nil }
        return CARTRegression.terminalNodePlot(table)
    }
    public var cartRegressionFitPlot: MinitabProjectGraph? {
        guard let table = minitabTables?.first(where: {
            $0.title == CARTRegression.regressionRSquaredPlotTitle || $0.title == CARTRegression.regressionMADPlotTitle
        }) else { return nil }
        return CARTRegression.terminalNodePlot(table)
    }
    public var cartClassificationImportancePlot: MinitabProjectGraph? {
        isCARTClassification ? cartImportancePlot : nil
    }
    public var cartImportancePlot: MinitabProjectGraph? {
        guard let table = nativeCARTClassification?.nativeImportancePlotTable
            ?? minitabTables?.first(where: { $0.title == CARTRegression.importancePlotTitle }) else { return nil }
        return CARTRegression.importancePlot(table)
    }
    var cartModelForPrediction: CARTRegression.StoredSequence? {
        nativeCARTClassification ?? storedCARTClassification
            ?? storedCARTRegression?.restoringPredictorRoles(SessionCommands.cartPredictorRoles(minitabCommandLines ?? []))
    }
    public var cartPredictionInputs: [CARTRegression.PredictionInput] { cartModelForPrediction?.predictionInputs ?? [] }
    public var cartRegressionPredictionInputs: [CARTRegression.PredictionInput] { isCARTClassification ? [] : cartPredictionInputs }
    public var cartRegressionPredictionReference: (objectID: Int, offset: Int)? {
        isCARTClassification ? nil : cartPredictionReference
    }
    public var cartPredictionReference: (objectID: Int, offset: Int)? {
        cartPredictionTarget.map { ($0.objectID, $0.offset) }
    }
    var cartPredictionTarget: CARTRegression.PredictionTarget? {
        switch cartArchive {
        case .tree(let sequence), .classification(let sequence), .nativeClassification(let sequence):
            .init(objectID: sequence.objectID, offset: 0)
        case .variant(let target), .classificationVariant(let target): target
        case nil: nil
        }
    }
    mutating func setCARTPredictionTarget(_ target: CARTRegression.PredictionTarget, classification: Bool) {
        cartArchive = classification ? .classificationVariant(target) : .variant(target)
    }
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
    public internal(set) var predictiveOptimization: PredictiveResponseOptimizer.Profile? = nil
    var minitabResponseSurfaceRecord: Data? = nil
    var minitabLinearRegressionRecord: Data? = nil
    var minitabGeneralizedRecord: Data? = nil
    public private(set) var binaryLogistic: BinaryLogistic.Result?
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
    public fileprivate(set) var gageRunChart: GageRunChart.Result?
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
                case figure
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
    // Version 2 only. Each referenced model lives in the same run's original MPX group.
    private var embeddedForestDigests: [String: Data]?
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
        try fileContents(protection: nil).data
    }

    public func fileContents(protection: ProjectFileProtection?) throws -> (data: Data, compatibilityWarning: String?) {
        let limit = WorkbookReading.maxFile - (protection == nil ? 0 : ProjectFileProtection.overhead)
        let encoder = JSONEncoder()
        encoder.userInfo[BoostingTreeArchive.budgetKey] = BoostingTreeArchive.Budget()
        do {
            let data = try encoder.encode(self)
            try Task.checkCancellation()
            if data.count <= limit { return (try protection?.seal(data) ?? data, nil) }
        }

        let overflow = SigmaError.invalid("Проект превышает 32 МиБ и не может быть сохранён в этой версии.")
        var compact = self
        let budget = BoostingTreeArchive.Budget()
        var digests: [String: Data] = [:]
        for index in runs.indices {
            try Task.checkCancellation()
            let run = runs[index]
            guard run.storedRandomForestRegression != nil || run.storedTreeNetRegression != nil,
                  let source = try? Self.embeddedForest(in: run, budget: budget),
                  source.forest == run.storedRandomForestRegression,
                  source.treeNet == run.storedTreeNetRegression else { continue }
            compact.runs[index].storedRandomForestRegression = nil
            compact.runs[index].storedTreeNetRegression = nil
            digests[run.id.uuidString] = source.digest
        }
        try Task.checkCancellation()
        guard !digests.isEmpty else { throw overflow }
        compact.version = 2
        compact.embeddedForestDigests = digests
        encoder.userInfo[BoostingTreeArchive.budgetKey] = budget
        let data = try encoder.encode(compact)
        guard data.count <= limit else { throw overflow }
        return (try protection?.seal(data) ?? data,
                "Проект записан в компактном формате. Для открытия нужна Craft SigmaTab 1.0.0-beta.2 или новее. Версия beta.1 его не откроет.")
    }

    private static func embeddedForest(in run: AnalysisRun, budget: BoostingTreeArchive.Budget) throws
        -> (forest: TreeNetRegression.StoredModel?, treeNet: TreeNetRegression.StoredModel?, digest: Data) {
        guard let command = run.minitabGraphCommand else { throw WorkbookReading.archiveError }
        try command.validate()
        let groups = command.members.filter {
            $0.key.dropFirst(command.prefix.count).wholeMatch(of: #/\/groups\/[0-9]+\/group\.json/#) != nil
        }
        guard groups.count == 1, let bytes = groups.first?.value else { throw WorkbookReading.archiveError }
        let output = try MinitabProjectOutput.decode(bytes, treeBudget: budget)
        // Both families share a storage type. Only an unambiguous original group can supply the model.
        let forest = output.randomForestRegression?.result
        let treeNet = output.treeNetRegression?.result
        guard !output.damagedSnapshot, (forest == nil) != (treeNet == nil) else {
            throw WorkbookReading.archiveError
        }
        return (forest, treeNet, Data(SHA256.hash(data: bytes)))
    }

    private mutating func restoreEmbeddedForests(budget: BoostingTreeArchive.Budget) throws {
        guard version == 2, var digests = embeddedForestDigests, !digests.isEmpty else {
            throw SigmaError.invalid("Эта версия проекта пока не поддерживается.")
        }
        for index in runs.indices {
            guard let digest = digests.removeValue(forKey: runs[index].id.uuidString) else { continue }
            let source = try Self.embeddedForest(in: runs[index], budget: budget)
            guard runs[index].storedRandomForestRegression == nil, runs[index].storedTreeNetRegression == nil,
                  source.digest == digest else {
                throw WorkbookReading.archiveError
            }
            runs[index].storedRandomForestRegression = source.forest
            runs[index].storedTreeNetRegression = source.treeNet
        }
        guard digests.isEmpty else { throw WorkbookReading.archiveError }
        version = 1
        embeddedForestDigests = nil
    }

    public func isOutdated(_ run: AnalysisRun) -> Bool {
        guard let id = run.worksheetID else { return false }
        guard let sheet = workbook.sheets.first(where: { $0.id == id }) else { return true }
        return sheet.dataRevision != run.worksheetRevision
    }

    public static func decode(_ data: Data) throws -> Self {
        guard data.count <= WorkbookReading.maxFile else { throw SigmaError.invalid("Проект превышает 32 МиБ.") }
        let treeBudget = BoostingTreeArchive.Budget()
        let decoder = JSONDecoder()
        decoder.userInfo[BoostingTreeArchive.budgetKey] = treeBudget
        var project = try decoder.decode(Self.self, from: data)
        if project.version != 1 || project.embeddedForestDigests != nil {
            try project.restoreEmbeddedForests(budget: treeBudget)
        }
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
            let run = project.runs[index]
            if let pair = command.restoredAliasTables(treeBudget: treeBudget),
               !pair.contains(where: { run.minitabTables?.contains($0) == true }) {
                project.runs[index].minitabTables = (run.minitabTables ?? []) + pair
            }
            if command.previewVersion == 68 {
                command.previewVersion = MinitabGraphCommand.currentPreviewVersion
                project.runs[index].minitabGraphCommand = command
                continue
            }
            if run.minitabCommandLines?.first?.split(whereSeparator: { $0.isWhitespace }).first == "NPLOT" {
                if let tables = command.restoredBinnedTables(for: run, treeBudget: treeBudget) {
                    project.runs[index].minitabTables = tables
                    project.runs[index].minitabGraphs = nil
                }
                command.previewVersion = MinitabGraphCommand.currentPreviewVersion
                project.runs[index].minitabGraphCommand = command
                continue
            }
            let source = project.isOutdated(run) ? nil : project.workbook.sheets.first { $0.id == run.worksheetID }
            let preview = command.rebuildPreview(source: source, treeBudget: treeBudget,
                                                 columns: run.gageRunChart == nil ? run.minitabSourceColumns : nil,
                                                 lines: run.minitabCommandLines)
            if let gage = preview.gage, run.minitabGraphs?.count == 1 {
                project.runs[index].gageRunChart = gage
            }
            let historicalMarginal = source == nil && run.minitabGraphs?.contains(where: { $0.marginalHistogram == true && $0.xy != nil }) == true
            if historicalMarginal {
                if let graphs = run.minitabGraphs, graphs.count == 1,
                   preview.graphs.count == 1,
                   let oldHistograms = graphs[0].histograms, oldHistograms.count == 2,
                   let linkedHistograms = preview.graphs[0].histograms, linkedHistograms.count == 2,
                   zip(oldHistograms, linkedHistograms).allSatisfy({ $0.xAxis == $1.xAxis && $0.panels == $1.panels }),
                   let restored = command.restoringHistoricalMarginalReferences(graphs[0]) {
                    project.runs[index].minitabGraphs = [restored]
                } else {
                    for graphIndex in 0..<(project.runs[index].minitabGraphs?.count ?? 0) {
                        if project.runs[index].minitabGraphs?[graphIndex].marginalHistogram == true {
                            project.runs[index].minitabGraphs?[graphIndex].xy?.marginalReferencesIncomplete = true
                        }
                    }
                }
            } else if !preview.graphs.isEmpty, preview.graphs.count >= (run.minitabGraphs?.count ?? 0) {
                // A missing graph document must not shrink a saved report, even when several titles match.
                var graphs = preview.graphs
                // Linked plots can yield only a title when the original worksheet revision is unavailable.
                if let saved = run.minitabGraphs, saved.count == graphs.count {
                    for i in graphs.indices where graphs[i] == MinitabProjectGraph(title: saved[i].title) {
                        graphs[i] = saved[i]
                    }
                }
                project.runs[index].minitabGraphs = graphs
            }
            if preview.actions.contains(.printForm) { project.runs[index].offersCollectionForm = true }
            if preview.actions.contains(.checklist) { project.runs[index].offersExperimentChecklist = true }
            if preview.actions.contains(.fitScreening) { project.runs[index].offersScreeningModel = true }
            // Missing output groups can leave only part of the original report available.
            if !preview.text.isEmpty, preview.text.count >= (run.minitabOutputText?.count ?? 0) {
                project.runs[index].minitabOutputText = preview.text
            }
            command.previewVersion = MinitabGraphCommand.currentPreviewVersion
            project.runs[index].minitabGraphCommand = command
        }
        if let registry = project.workbook.minitabDOEModelRegistry {
            for index in project.runs.indices {
                let run = project.runs[index]
                if let native = run.nativeCARTClassification,
                   let updated = native.restoringNativeReport(commandID: run.id, read: registry.nativeClassificationTreeData) {
                    project.runs[index].cartArchive = .nativeClassification(updated)
                }
                if let native = run.nativeMARS, native.alternativeIndex == nil,
                   native.alternativeIndices == nil, let data = registry.nativeMARSData(native.objectID),
                   let updated = try? MinitabMARSScoring(data: data, objectID: native.objectID, canSelectAlternative: true),
                   updated.commandID == native.commandID {
                    project.runs[index].nativeMARS = updated
                }
            }
        }
        for run in project.runs {
            if run.isCARTClassification { try run.cartArchive?.validateClassification() }
            if run.storedCARTRegression?.classification != nil {
                throw SigmaError.invalid("Повреждена сохранённая модель регрессии CART.")
            }
            try run.storedCARTRegression?.validate()
            try run.storedTreeNetRegression?.validate()
            try run.storedTreeNetClassification?.validate()
            try run.storedRandomForestClassification?.validate()
            if run.automaticClassificationModel != nil {
                _ = try AutomaticClassification.Forecast(run)
                try run.automaticClassificationModel?.training?.validate()
            }
            if let forest = run.storedRandomForestRegression { try RandomForestRegression.validate(forest) }
            try run.surfacePlot?.validate()
            try run.fittedLine?.validate()
            try run.responseOptimization?.validate()
            try run.predictiveOptimization?.validate()
            try run.storedMixedEffectsModel?.validateStored()
            try run.minitabTables?.forEach { try $0.validate() }
            try run.fittedMARS?.validate()
            try run.nativeMARS?.validate()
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
            try run.oneSampleNonparametric?.validate()
            try run.rankTest?.validate()
            try run.friedman?.validate()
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
