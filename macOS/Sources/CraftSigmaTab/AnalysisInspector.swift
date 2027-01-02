import AppKit
import SigmaCore
import SwiftUI

enum WorkspaceAnalysisMethod: String, CaseIterable, Identifiable {
    case autocorrelation = "Автокорреляция"
    case partialAutocorrelation = "Частичная автокорреляция"
    case crossCorrelation = "Взаимная корреляция рядов"
    case seriesLag = "Лаги"
    case seriesDifferences = "Разности ряда"
    case movingAverage = "Скользящее среднее"
    case trendAnalysis = "Анализ тренда"
    case decomposition = "Сезонная декомпозиция"
    case singleExponential = "Простое экспоненциальное сглаживание"
    case doubleExponential = "Двойное экспоненциальное сглаживание"
    case holtWinters = "Метод Холта — Уинтерса"
    case arima = "ARIMA"
    case automaticARIMA = "Подбор модели ARIMA"
    case dickeyFuller = "Расширенный тест Дики — Фуллера"
    case boxCoxTimeSeries = "Преобразование Бокса — Кокса"
    case timeSeriesPlot = "График временного ряда"
    case multipleCorrespondence = "Множественный анализ соответствий"
    case correspondence = "Простой анализ соответствий"
    case itemAnalysis = "Согласованность шкалы"
    case discriminant = "Дискриминантный анализ"
    case kMeans = "Кластеризация K-средних"
    case clusterObservations = "Кластеризация наблюдений"
    case clusterVariables = "Кластеризация переменных"
    case factorAnalysis = "Факторный анализ"
    case principalComponents = "Метод главных компонент"
    case describe = "Описательная статистика"
    case correlation = "Корреляция"
    case covariance = "Ковариация"
    case transpose = "Транспонирование столбцов"
    case tally = "Таблица частот"
    case stem = "Стебель и листья"
    case histogram = "Гистограмма"
    case empiricalCDF = "Эмпирическая функция распределения"
    case probabilityPlot = "Вероятностный график"
    case distributionPlot = "График распределения вероятностей"
    case marginalPlot = "Рассеяние с распределениями"
    case scatterPlot = "Диаграмма рассеяния"
    case binnedScatterPlot = "Диаграмма рассеяния по интервалам"
    case bubblePlot = "Пузырьковая диаграмма"
    case linePlot = "Линейный график"
    case areaGraph = "Диаграмма с областями"
    case contourPlot = "Контурный график"
    case scatter3D = "Трёхмерная диаграмма рассеяния"
    case surfacePlot3D = "Трёхмерная поверхность"
    case parallelCoordinates = "Параллельные координаты"
    case correlogram = "Коррелограмма"
    case pieChart = "Круговая диаграмма"
    case dotPlot = "Точечная диаграмма"
    case matrixPlot = "Матрица диаграмм рассеяния"
    case intervalPlot = "Интервальный график"
    case boxplot = "Диаграмма размаха"
    case individualPlot = "График отдельных значений"
    case heatmap = "Тепловая карта"
    case barChart = "Столбчатая диаграмма"
    case pareto = "Диаграмма Парето"
    case fishbone = "Диаграмма Исикавы"
    case processRunChart = "Карта последовательности"
    case cusum = "Карта CUSUM"
    case vMask = "Карта CUSUM с V-маской"
    case ewma = "Карта EWMA"
    case movingAverageChart = "Карта скользящего среднего"
    case zoneChart = "Зонная контрольная карта"
    case generalizedVarianceChart = "Карта обобщённой дисперсии"
    case hotellingChart = "Карта T² Хотеллинга"
    case combinedMultivariateChart = "Карты T² и обобщённой дисперсии"
    case multivariateEWMAChart = "Многомерная карта EWMA"
    case regression = "Линейная регрессия"
    case continuousLine = "Линия регрессии"
    case bestSubsets = "Лучшие подмодели"
    case logistic = "Бинарная логистическая регрессия"
    case binaryLine = "Линия бинарной регрессии"
    case poisson = "Регрессия Пуассона"
    case oneWay = "Однофакторная ANOVA"
    case glm = "Общая линейная модель"
    case fullyNested = "Полностью вложенная ANOVA"
    case mixedEffects = "Смешанная модель"
    case oneZ = "Одновыборочный Z-тест"
    case one = "Одновыборочный t-тест"
    case paired = "Парный t-тест"
    case independent = "Двухвыборочный t-тест"
    case oneProportion = "Оценка и проверка одной доли"
    case twoProportions = "Сравнение двух долей"
    case crossTabulation = "Таблица сопряжённости и критерий χ²"
    case oneVariance = "Оценка и проверка одной дисперсии"
    case twoVariances = "Сравнение двух дисперсий"
    case equalVariances = "Проверка равенства дисперсий"
    case normality = "Проверка нормальности"
    case outlierTest = "Проверка на выбросы"
    case onePoissonRate = "Интенсивность событий по Пуассону"
    case twoPoissonRates = "Сравнение пуассоновских интенсивностей"
    case mannWhitney = "Критерий Манна–Уитни"
    case kruskalWallis = "Критерий Краскела–Уоллиса"
    case friedman = "Критерий Фридмана"
    case moodMedian = "Медианный тест Муда"
    case sign = "Критерий знаков"
    case wilcoxon = "Критерий знаковых рангов Уилкоксона"
    case runs = "Критерий серий"
    case pairAverages = "Попарные средние"
    case pairDifferences = "Попарные разности"
    case pairSlopes = "Попарные наклоны"
    case johnson = "Преобразование Джонсона"
    case distributionIdentification = "Подбор распределения"
    case reliabilityDistributionID = "Подбор распределения с цензурированием"
    case intervalDistributionID = "Подбор распределения с интервальным цензурированием"
    case intervalDistributionOverview = "Обзор распределения с интервальным цензурированием"
    case reliabilityDistributionOverview = "Обзор распределения времени до отказа"
    case reliabilityLifeTest = "Анализ времени до отказа"
    case intervalLifeTest = "Анализ времени до отказа с интервальным цензурированием"
    case warrantyPrediction = "Прогноз гарантийных обращений"
    case repairableGrowth = "Непараметрическая кривая роста"
    case parametricGrowth = "Параметрическая кривая роста"
    case probit = "Пробит-анализ"
    case lifeRegression = "Регрессия по данным о сроке службы"
    case acceleratedLife = "Ускоренные испытания на срок службы"
    case coxRegression = "Регрессия Кокса"
    case normalTolerance = "Нормальные толерантные интервалы"
    case nonnormalTolerance = "Ненормальные толерантные интервалы"
    case toleranceSampleSize = "Размер выборки для толерантных интервалов"
    case oneZPower = "Мощность одновыборочного Z-теста"
    case oneTPower = "Мощность одновыборочного t-теста"
    case independentPower = "Мощность двухвыборочного t-теста"
    case pairedPower = "Мощность парного t-теста"
    case oneProportionPower = "Мощность теста одной доли"
    case oneRatePower = "Мощность теста одной интенсивности Пуассона"
    case oneVariancePower = "Мощность теста одной дисперсии"
    case oneWayPower = "Мощность однофакторного ANOVA"
    case twoVariancesPower = "Мощность теста двух дисперсий"
    case twoRatesPower = "Мощность теста двух интенсивностей Пуассона"
    case proportionsPower = "Мощность теста двух долей"
    case demonstrationTestPlan = "Демонстрационный план испытаний"
    case estimationTestPlan = "План испытаний для оценки надёжности"
    case acceleratedTestPlan = "План ускоренных испытаний"
    case acceptanceSampling = "Приёмочный контроль по альтернативному признаку"
    case variableAcceptanceSampling = "Приёмочный контроль по количественному признаку"
    case acceptanceDecision = "Решение о приёмке партии"
    case automatedCapability = "Автоматическая оценка пригодности"
    case twoLevelFactorial = "Двухуровневый факторный план"
    case plackettBurman = "План Плакетта — Бермана"
    case generalFactorialDesign = "Общий полный факторный план"
    case responseSurfaceDesign = "План поверхности отклика"
    case definitiveScreeningDesign = "Определяющий отсеивающий план"
    case factorialAnalysis = "Анализ факторного плана"
    case variabilityPreprocessing = "Подготовка откликов для анализа вариации"
    case variabilityFactorialAnalysis = "Анализ вариации факторного плана"
    case factorialPlots = "Графики факторного плана"
    case responseSurface = "Анализ поверхности отклика"
    case definitiveScreening = "Анализ отсеивающего плана"
    case binaryFactorialAnalysis = "Двоичный отклик в факторном плане"
    case binaryDefinitiveScreening = "Двоичный отклик в отсеивающем плане"
    case gageWorksheet = "Лист измерений Gage R&R"
    case attributeWorksheet = "Лист атрибутивных оценок"
    case gageRR = "Перекрёстное исследование Gage R&R"
    case emp = "Оценка процесса измерений (EMP)"
    case expandedGage = "Расширенное исследование Gage R&R"
    case typeOneGage = "Исследование прибора типа 1"
    case gageLinearity = "Линейность и смещение прибора"
    case gageRunChart = "График повторных измерений"
    case attributeGage = "Атрибутивное исследование прибора"
    case attributeAgreement = "Согласованность оценок экспертов"
    case nestedGageRR = "Вложенное исследование Gage R&R"
    case capability = "Нормальная пригодность"
    case multipleNormalCapability = "Сравнение пригодности · нормальное"
    case betweenWithinCapability = "Пригодность между и внутри подгрупп"
    case betweenWithinSixpack = "Диагностика пригодности подгрупп"
    case normalSixpack = "Диагностика нормальной пригодности"
    case nonnormalCapability = "Пригодность при ненормальном распределении"
    case multipleNonnormalCapability = "Сравнение пригодности · ненормальное"
    case nonnormalSixpack = "Диагностика ненормальной пригодности"
    case nonparametricCapability = "Непараметрическая пригодность"
    case binomialCapability = "Биномиальная пригодность"
    case poissonCapability = "Пуассоновская пригодность"
    case individuals = "Контрольная карта I–MR"
    case individualsOnly = "Контрольная карта I"
    case movingRangeOnly = "Контрольная карта MR"
    case range = "Контрольная карта X̄–R"
    case deviation = "Контрольная карта X̄–S"
    case xbarOnly = "Контрольная карта X̄"
    case rangeOnly = "Контрольная карта R"
    case deviationOnly = "Контрольная карта S"
    case p = "Контрольная карта P"
    case np = "Контрольная карта NP"
    case c = "Контрольная карта C"
    case u = "Контрольная карта U"
    case laneyP = "Карта Лейни P′"
    case laneyU = "Карта Лейни U′"
    case pDiagnostic = "Диагностика карты P"
    case uDiagnostic = "Диагностика карты U"
    case g = "Контрольная карта G"
    case t = "Контрольная карта T"
    var isSeriesPreparation: Bool {
        self == .seriesLag || self == .seriesDifferences || self == .movingAverage || self == .singleExponential || self == .doubleExponential || self == .holtWinters || self == .arima || self == .automaticARIMA || self == .dickeyFuller || self == .boxCoxTimeSeries || self == .trendAnalysis || self == .decomposition || self == .timeSeriesPlot
    }

    var isMultipleCapability: Bool {
        self == .multipleNormalCapability || self == .multipleNonnormalCapability
    }

    var isGageRR: Bool { self == .gageRR || self == .nestedGageRR }
    var isFactorial: Bool {
        switch self {
        case .twoLevelFactorial, .plackettBurman, .generalFactorialDesign, .responseSurfaceDesign, .definitiveScreeningDesign, .factorialAnalysis, .variabilityPreprocessing, .variabilityFactorialAnalysis, .factorialPlots, .binaryFactorialAnalysis, .responseSurface, .definitiveScreening, .binaryDefinitiveScreening: true
        default: false
        }
    }
    var createsWorksheet: Bool {
        self == .twoLevelFactorial || self == .plackettBurman || self == .generalFactorialDesign || self == .responseSurfaceDesign
            || self == .definitiveScreeningDesign || worksheetStudy != nil
    }
    var worksheetStudy: GageWorksheet.Study? {
        switch self {
        case .gageWorksheet: .measurement
        case .attributeWorksheet: .attribute
        default: nil
        }
    }
    var isGageStudy: Bool {
        worksheetStudy != nil || isGageRR || self == .expandedGage || self == .emp || self == .typeOneGage || self == .gageLinearity || self == .gageRunChart
            || self == .attributeGage || self == .attributeAgreement
    }

    var seriesMethod: SeriesCorrelations.Method? {
        switch self {
        case .autocorrelation: .autocorrelation
        case .partialAutocorrelation: .partial
        case .crossCorrelation: .cross
        default: nil
        }
    }

    var clusterMode: HierarchicalClustering.Mode? {
        switch self {
        case .clusterObservations: .observations
        case .clusterVariables: .variables
        default: nil
        }
    }

    var id: Self { self }
    var isTest: Bool { self == .one || self == .paired || self == .independent }
    var powerMethod: TestPower.Method? {
        switch self {
        case .oneZPower: .oneZ
        case .oneTPower: .oneT
        case .independentPower: .independent
        case .pairedPower: .paired
        case .oneProportionPower: .oneProportion
        case .oneRatePower: .oneRate
        case .oneVariancePower: .oneVariance
        case .oneWayPower: .oneWay
        case .twoVariancesPower: .twoVariances
        case .twoRatesPower: .twoRates
        case .proportionsPower: .proportions
        default: nil
        }
    }

    var isRankTest: Bool {
        self == .mannWhitney || self == .kruskalWallis || self == .friedman || self == .moodMedian ||
            isOneSampleNonparametric
    }
    var isMedianTest: Bool { self == .sign || self == .wilcoxon }
    var isOneSampleNonparametric: Bool { isMedianTest || self == .runs }
    var pairwise: PairwiseTransforms.Method? {
        switch self {
        case .pairAverages: .averages
        case .pairDifferences: .differences
        case .pairSlopes: .slopes
        default: nil
        }
    }
    var usesModelInputs: Bool { self == .regression || self == .glm || self == .poisson || usesBinaryResponse }
    var usesBinaryResponse: Bool { self == .logistic || self == .binaryLine }
    var subgroupCommand: String? {
        switch self {
        case .range: "XRCHART"
        case .deviation: "XSCHART"
        case .xbarOnly: "XBARCHART"
        case .rangeOnly: "RCHART"
        case .deviationOnly: "SCHART"
        default: nil
        }
    }

    var individualCommand: String? {
        switch self {
        case .individuals: "IMRCHART"
        case .individualsOnly: "ICHART"
        case .movingRangeOnly: "MRCHART"
        default: nil
        }
    }

    var isSubgroupChart: Bool { subgroupCommand != nil }
    var isDispersionOnly: Bool { self == .rangeOnly || self == .deviationOnly || self == .movingRangeOnly }
    var isRareEventChart: Bool { self == .g || self == .t }
    var timeWeighted: TimeWeightedCharts.Method? {
        switch self {
        case .cusum: .cusum
        case .vMask: .vMask
        case .ewma: .ewma
        case .movingAverageChart: .movingAverage
        case .zoneChart: .zone
        default: nil
        }
    }
    var multivariateControlChart: MultivariateControlChart.Method? {
        switch self {
        case .generalizedVarianceChart: .variance
        case .hotellingChart: .hotelling
        case .combinedMultivariateChart: .combined
        case .multivariateEWMAChart: .mewma
        default: nil
        }
    }
    var isMeasurementChart: Bool { individualCommand != nil || isSubgroupChart }
    var attributeKind: ControlChartKind? {
        switch self {
        case .p: .p
        case .np: .np
        case .c: .c
        case .u: .u
        case .laneyP: .laneyP
        case .laneyU: .laneyU
        default: nil
        }
    }
    var diagnosticModel: AttributeDispersion.Model? {
        switch self {
        case .pDiagnostic: .binomial
        case .uDiagnostic: .poisson
        default: nil
        }
    }
    var capabilityModel: AttributeCapability.Model? {
        switch self {
        case .binomialCapability: .binomial
        case .poissonCapability: .poisson
        default: nil
        }
    }
    var usesAttributeInputs: Bool { attributeKind != nil || diagnosticModel != nil || capabilityModel != nil }
    var usesBinomialInputs: Bool { self == .p || self == .np || self == .laneyP || self == .pDiagnostic || self == .binomialCapability }
    var usesSigmaZ: Bool { self == .laneyP || self == .laneyU }
}

private enum DotIntervalInput: String, CaseIterable, Codable {
    case count = "Число интервалов"
    case boundaries = "Границы интервалов"
    case centers = "Центры интервалов"
}

enum HistogramIntervals: String, CaseIterable, Codable {
    case automatic = "Автоматически"
    case boundaries = "Ввести границы"
    case column = "Границы из столбца"
}

struct HistogramForm: Codable, Equatable {
    var primary: String?
    var multiple = false
    var columns = Set<String>()
    var groups: [String?] = [nil, nil, nil]
    var normalFit = false
    var omitMissingGroups = false
    var intervals: HistogramIntervals = .automatic
    var boundaryText = ""
    var boundaryColumn: String?

    mutating func sanitize(for sheet: Worksheet) {
        let numeric = Set(sheet.columns.filter { $0.kind == .numeric }.map(\.id))
        let all = Set(sheet.columns.map(\.id))
        if let primary, !numeric.contains(primary) { self.primary = nil }
        if let boundaryColumn, !numeric.contains(boundaryColumn) { self.boundaryColumn = nil }
        columns.formIntersection(numeric)
        if groups.count != 3 {
            groups = Array(groups.prefix(3)) + [String?](repeating: nil, count: max(0, 3 - groups.count))
        }
        var seen = Set<String>()
        groups = groups.map { id in
            guard let id, all.contains(id), seen.insert(id).inserted else { return nil }
            return id
        }
    }
}

private enum ClusterCut: String, CaseIterable {
    case all = "Один кластер"
    case count = "Число кластеров"
    case similarity = "Уровень сходства"
}

private enum FactorInput: String, CaseIterable {
    case observations = "Наблюдения"
    case matrix = "Готовая матрица"
    case loadings = "Начальные нагрузки"
}

private enum MixedRole: String, Hashable {
    case excluded = "Не использовать"
    case fixed = "Фиксированный фактор"
    case covariate = "Ковариата"
    case random = "Случайный фактор"
}

enum PairwiseDestination: String, CaseIterable {
    case newSheet = "Новый лист"
    case append = "Новые столбцы текущего листа"
    case replace = "Существующие столбцы"
}

struct AnalysisInspector: View {
    static func canOrderDotVariables(responseCount: Int, groupCount: Int, overlay: Bool, hasPanels: Bool, stack: Bool) -> Bool {
        responseCount > 1 && groupCount > 0 && overlay && !hasPanels && !stack
    }

    nonisolated static func orderedDotPlotGroups(selected: Set<String>, saved: [String]?, columns: [String]) -> [String] {
        let allowed = selected.intersection(columns)
        var used = Set<String>()
        return ((saved ?? []) + columns).filter { allowed.contains($0) && used.insert($0).inserted }
    }

    static func dotPlotSelection(current: Set<String>, visible: Set<String>, responses: Set<String>) -> Set<String> {
        visible.union(current.intersection(responses))
    }

    static func reorderDotPlotGroups(selected: Set<String>, saved: [String]?, columns: [String],
                                     first: String, second: String) -> [String] {
        var groups = orderedDotPlotGroups(selected: selected, saved: saved, columns: columns)
        if let firstIndex = groups.firstIndex(of: first), let secondIndex = groups.firstIndex(of: second) {
            groups.swapAt(firstIndex, secondIndex)
        }
        return groups
    }

    static func validateCategoryGroups(method: WorkspaceAnalysisMethod, responses: [String], groups: [String]) throws {
        let maximum = method == .dotPlot && responses.count > 1 ? 3 : 4
        guard !responses.isEmpty, groups.count <= maximum else {
            let limit = maximum == 3 ? "трёх" : "четырёх"
            throw SigmaError.invalid("Выберите столбцы измерений и до \(limit) группирующих столбцов.")
        }
    }

    static func categoricalChartSelection(in sheet: Worksheet, method: WorkspaceAnalysisMethod,
                                          categoriesID: String?, seriesID: String?, responseID: String?,
                                          statistic: HeatmapAnalysis.Statistic) throws
        -> (categories: Column, series: Column?, response: Column?) {
        let categorical = sheet.columns.filter { $0.kind != .dateSerial }
        guard let categories = categorical.first(where: { $0.id == categoriesID }) else {
            throw SigmaError.invalid("Выберите столбец категорий.")
        }
        let series: Column?
        if let seriesID {
            guard let column = categorical.first(where: { $0.id == seriesID }) else {
                throw SigmaError.invalid(method == .heatmap ? "Выберите столбец для строк тепловой карты." : "Выберите столбец для рядов.")
            }
            guard column.id != categories.id else {
                throw SigmaError.invalid("Выберите разные категориальные столбцы.")
            }
            series = column
        } else {
            if method == .heatmap {
                throw SigmaError.invalid("Выберите столбец для строк тепловой карты.")
            }
            series = nil
        }
        let response: Column?
        if let responseID {
            let candidates = statistic.needsNumeric ? sheet.columns.filter { $0.kind == .numeric } : categorical
            guard let column = candidates.first(where: { $0.id == responseID }) else {
                throw SigmaError.invalid("Выберите столбец для показателя «\(statistic.label)».")
            }
            response = column
        } else {
            guard statistic == .count else {
                throw SigmaError.invalid("Выберите столбец для показателя «\(statistic.label)».")
            }
            response = nil
        }
        return (categories: categories, series: series, response: response)
    }

    static func ecdfHistoricalCommands(values: [Double?], parameters: [CapabilityDistribution.Parameter]) throws -> [String] {
        guard !parameters.isEmpty, values.count == parameters.count else {
            throw SigmaError.invalid("Проверьте исторические параметры распределения.")
        }
        if values.allSatisfy({ $0 == nil }) { return [] }
        guard zip(values, parameters).allSatisfy({ value, parameter in
            guard let value else { return true }
            return value.isFinite && ((parameter != .shape && parameter != .scale) || value > 0)
        }) else {
            throw SigmaError.invalid("Форма и масштаб должны быть положительными, остальные параметры — конечными числами.")
        }
        return ["HPARAMETERS " + values.map { $0.map { String($0) } ?? "'*'" }.joined(separator: " ")]
    }

    static func ecdfHistoricalCommands(mean: Double?, deviation: Double?) throws -> [String] {
        if mean == nil, let deviation, deviation.isFinite, deviation > 0 {
            return ["HPARAMETERS '*' \(deviation)"]
        }
        if mean != nil && deviation == nil {
            throw SigmaError.invalid("При заданном среднем укажите также стандартное отклонение.")
        }
        return try ecdfHistoricalCommands(values: [mean, deviation], parameters: [.location, .scale])
    }

    static func graphBrushCommands(_ mode: String) -> [String] {
        mode.isEmpty ? [] : [mode, "BRUSHED"]
    }

    static func graphBrushSubset(_ mode: String, rows: IndexSet) throws -> TimeSeriesPlot.Subset? {
        if mode.isEmpty { return nil }
        guard !rows.isEmpty else {
            throw SigmaError.invalid("Выделение снято. Выделите строки или выберите все строки.")
        }
        return .init(include: mode == "INCLUDE", rows: Set(rows))
    }

    private struct ThreeDimensionalInputs: Codable, Equatable {
        var x: String?
        var y: String?
        var responses = Set<String>()
        var groups = Set<String>()
        var symbols = true
        var projections = false
        var direction = 3
        var base = ""
        var box = 1
        var legend = true
        var omitMissing = false
        var symbolTypes: String?
        var symbolColors: String?
        var symbolSize: String?
        var wireframe = false
        var surfaceSymbols = false
        var surfaceProjections = false
        var brightness = ""
        var meshX = ""
        var meshY = ""
        var power = ""
        var polynomial = false
        var boundary = ""
        var standardize = true

        mutating func sanitize(for sheet: Worksheet) {
            let numeric = Set(sheet.columns.filter { $0.kind == .numeric }.map(\.id))
            let all = Set(sheet.columns.map(\.id))
            if let x, !numeric.contains(x) { self.x = nil }
            if let y, !numeric.contains(y) { self.y = nil }
            responses.formIntersection(numeric)
            groups.formIntersection(all)
        }
    }

    private struct ContourInputs: Codable, Equatable {
        var x: String?
        var y: String?
        var responses = Set<String>()
        var levels = ""
        var levelCount = ""
        var meshX = ""
        var meshY = ""
        var power = ""
        var polynomial = false
        var boundary = ""
        var standardize = true
        var areas = true
        var lines = false
        var symbols = false
        var legend = true

        mutating func sanitize(for sheet: Worksheet) {
            let allowed = Set(sheet.columns.filter { $0.kind == .numeric }.map(\.id))
            if let x, !allowed.contains(x) { self.x = nil }
            if let y, !allowed.contains(y) { self.y = nil }
            responses.formIntersection(allowed)
        }
    }

    private struct DistributionInputs: Codable, Equatable {
        var primary = DistributionPlotSettings()
        var comparison = DistributionPlotSettings(first: "2")
        var compares = false
        var separates = false

        mutating func sanitize(for sheet: Worksheet) {
            let numeric = Set(sheet.columns.filter { $0.kind == .numeric }.map(\.id))
            if !numeric.contains(primary.valuesColumn) { primary.valuesColumn = "" }
            if !numeric.contains(primary.probabilitiesColumn) { primary.probabilitiesColumn = "" }
            if !numeric.contains(comparison.valuesColumn) { comparison.valuesColumn = "" }
            if !numeric.contains(comparison.probabilitiesColumn) { comparison.probabilitiesColumn = "" }
        }
    }

    static let staleBrushMessage = "Сохранённое выделение изменилось. Выберите строки для графика."

    struct ECDFBrush: Codable, Equatable {
        var mode: String
        var revision: UUID?
        var rows: IndexSet

        func matches(sheet: Worksheet, rows current: IndexSet) -> Bool {
            ["INCLUDE", "EXCLUDE"].contains(mode) && revision == sheet.dataRevision &&
                !rows.isEmpty && rows.first.map { $0 >= 1 } == true &&
                rows.last.map { $0 <= sheet.rowCount } == true && rows == current
        }
    }

    private struct ProbabilityPlotInputs: Codable, Equatable {
        var inputs = Set<String>()
        var groups = Set<String>()
        var frequency: String?
        var frequencies: [String: String] = [:]
        var distribution = GroupedProbabilityPlot.Distribution.normal
        var scale = NormalityTest.Scale.percent
        var position: ReliabilityDistributionID.Position?
        var overlay = false
        var intervals = true
        var adjustsThreshold = true
        var historical: [String: String] = [:]
        var brush: ECDFBrush?
        var rowNumbers: String?
        var rowCondition: String?
        var excludeRows: Bool?

        mutating func sanitize(for sheet: Worksheet) {
            let numeric = Set(sheet.columns.filter { $0.kind == .numeric }.map(\.id))
            inputs.formIntersection(numeric)
            groups.formIntersection(sheet.columns.map(\.id))
            if let frequency, !numeric.contains(frequency) { self.frequency = nil }
            frequencies = frequencies.filter { inputs.contains($0.key) && numeric.contains($0.value) }
        }
    }

    struct PairedPlotInputs: Codable, Equatable {
        var x: String?
        var y: String?
        var frequency: String?
        var groups = Set<String>()
        var regression = false
        var style = MarginalPlot.Style.histogram
        var margins = MarginalPlot.Margins.both
        var brush: ECDFBrush?
        var title: String?
        var subtitle1: String?
        var subtitle2: String?
        var footnote1: String?
        var footnote2: String?
        var xMinimum: String?
        var xMaximum: String?
        var yMinimum: String?
        var yMaximum: String?
        var xTicks: String?
        var yTicks: String?
        var xReferences: String?
        var yReferences: String?
        var xMajorTickCount: String?
        var yMajorTickCount: String?
        var xMinorTickCount: String?
        var yMinorTickCount: String?
        var xGrid: Bool?
        var yGrid: Bool?
        var xMinorGrid: Bool?
        var yMinorGrid: Bool?
        var xLowDisplay: [Bool]?
        var yLowDisplay: [Bool]?
        var xHighDisplay: [Bool]?
        var yHighDisplay: [Bool]?
        var xLabel: String?
        var yLabel: String?
        var rowNumbers: String?
        var rowCondition: String?
        var excludeRowNumbers: Bool?
        var histogramLabels: Bool?
        var symbolType: String?
        var symbolColor: String?
        var symbolSize: String?

        mutating func sanitize(for sheet: Worksheet) {
            if xLowDisplay?.count != 4 { xLowDisplay = nil }
            if yLowDisplay?.count != 4 { yLowDisplay = nil }
            if xHighDisplay?.count != 4 { xHighDisplay = nil }
            if yHighDisplay?.count != 4 { yHighDisplay = nil }
            let axes = Set(sheet.columns.filter { $0.kind != .text }.map(\.id))
            let numeric = Set(sheet.columns.filter { $0.kind == .numeric }.map(\.id))
            if let x, !axes.contains(x) { self.x = nil }
            if let y, !axes.contains(y) { self.y = nil }
            if let frequency, !numeric.contains(frequency) { self.frequency = nil }
            groups.formIntersection(sheet.columns.map(\.id))
            if margins == .none { margins = .both }
        }
    }

    struct BubblePlotInputs: Codable, Equatable {
        var x: String?
        var y: String?
        var size: String?
        var groups = Set<String>()
        var panels = Set<String>()
        var maximum = "20"
        var usesSymbolSizes = false
        var legend = true
        var rowLabels = false
        var logX = false
        var logY = false
        var brush: ECDFBrush?
        var title: String?
        var subtitle: String?
        var footnote: String?
        var xLabel: String?
        var yLabel: String?
        var scale: PairedPlotInputs?

        mutating func sanitize(for sheet: Worksheet) {
            let axes = Set(sheet.columns.filter { $0.kind != .text }.map(\.id))
            if let x, !axes.contains(x) { self.x = nil }
            if let y, !axes.contains(y) { self.y = nil }
            if let size, !axes.contains(size) { self.size = nil }
            let all = Set(sheet.columns.map(\.id))
            groups.formIntersection(all)
            panels.formIntersection(all)
            scale?.sanitize(for: sheet)
        }
    }

    private struct ECDFInputs: Codable, Equatable {
        var inputs = Set<String>()
        var groups = Set<String>()
        var panels: Set<String>?
        var panelVariables: Bool?
        var panelVariablesFirst: Bool?
        var splitPanels: Bool?
        var hideSeparateSubtitle: Bool?
        var panelRows: String?
        var panelColumns: String?
        var panelMargin: String?
        var frequency: String?
        var percent = true
        var overlay = false
        var fit = "NORMAL"
        var historicalMean: String?
        var historicalStDev: String?
        var historicalParameters: [String: String]?
        var title: String?
        var subtitle1: String?
        var subtitle2: String?
        var footnote1: String?
        var footnote2: String?
        var extraSubtitles: [String]?
        var extraFootnotes: [String]?
        var xLabel: String?
        var yLabel: String?
        var xLabelColumn: String?
        var yLabelColumn: String?
        var xReferences: String?
        var yReferences: String?
        var majorGrid: Bool?
        var noFrame: Bool?
        var sameX: Bool?
        var sameY: Bool?
        var xMinimum: String?
        var xMaximum: String?
        var yMinimum: String?
        var yMaximum: String?
        var xTicks: String?
        var yTicks: String?
        var xMajorTickCount: String?
        var yMajorTickCount: String?
        var xMinorTickCount: String?
        var yMinorTickCount: String?
        var xMinorGrid: Bool?
        var yMinorGrid: Bool?
        var xLowDisplay: [Bool]?
        var xHighDisplay: [Bool]?
        var yLowDisplay: [Bool]?
        var yHighDisplay: [Bool]?
        var percentiles = ""
        var referenceValues = ""
        var brush: ECDFBrush?
        var rowNumbers: String?
        var rowCondition: String?
        var excludeRows: Bool?

        mutating func sanitize(for sheet: Worksheet) {
            if xLowDisplay?.count != 4 { xLowDisplay = nil }
            if xHighDisplay?.count != 4 { xHighDisplay = nil }
            if yLowDisplay?.count != 4 { yLowDisplay = nil }
            if yHighDisplay?.count != 4 { yHighDisplay = nil }
            let numeric = Set(sheet.columns.filter { $0.kind == .numeric }.map(\.id))
            let all = Set(sheet.columns.map(\.id))
            inputs.formIntersection(numeric)
            groups.formIntersection(all)
            if let panels { self.panels = panels.intersection(all) }
            if let frequency, !numeric.contains(frequency) { self.frequency = nil }
            let supported = Set(CapabilityDistribution.allCases.filter { $0 != .foldedNormal }.map(\.rawValue))
            if !fit.isEmpty && fit != "NORMAL" && !supported.contains(fit) { fit = "NORMAL" }
        }
    }

    private struct StemInputs: Codable, Equatable {
        var responses = Set<String>()
        var by: String?
        var trim = false
        var increment = ""

        mutating func sanitize(for sheet: Worksheet) {
            let allowed = Set(sheet.columns.filter { $0.kind != .text }.map(\.id))
            responses.formIntersection(allowed)
            if let by, !allowed.contains(by) { self.by = nil }
        }
    }

    private enum TimeChartSplit: String, CaseIterable {
        case none = "Без разбиения"
        case stages = "По стадиям"
        case size = "По числу наблюдений"
    }

    private struct OneZInputs {
        var summarized = false
        var columns = Set<String>()
        var count = ""
        var mean = ""
        var sigma = ""
        var hypothesis = ""
        var confidence = "95"
        var alternative = Alternative.twoSided
        var graphs = Set<TTestPlots.Kind>()
    }

    private struct PoissonRateInputs {
        var summarized = false
        var columns = Set<String>()
        var useFrequencies = false
        var frequencies: [String: String] = [:]
        var count = ""
        var events = ""
        var length = "1"
        var hypothesis = ""
        var confidence = "95"
        var alternative = Alternative.twoSided
        var normalApproximation = false
    }

    private struct VarianceInputs {
        var summarized = false
        var columns = Set<String>()
        var count = ""
        var estimate = ""
        var hypothesis = ""
        var standardDeviation = true
        var confidence = "95"
        var alternative = Alternative.twoSided
    }

    private struct OneProportionInputs {
        var summarized = false
        var columns = Set<String>()
        var event: Cell?
        var trials = ""
        var events = ""
        var hypothesis = ""
        var confidence = "95"
        var alternative = Alternative.twoSided
        var method = OneProportion.Method.blaker
        var correction = false
    }

    private struct TwoSampleInputs {
        enum Layout: String, CaseIterable {
            case separate = "Два столбца"
            case stacked = "Один столбец и группы"
            case summary = "Число событий и испытаний"
        }
        var layout = Layout.separate
        var first: String?
        var second: String?
        var firstTrials = ""
        var firstEvents = ""
        var secondTrials = ""
        var secondEvents = ""
        var confidence = "95"
        var difference = "0"
        var alternative = Alternative.twoSided
        var pooled = false
    }

    private struct VarianceComparisonInputs {
        var layout = TwoSampleInputs.Layout.separate
        var first: String?
        var second: String?
        var firstCount = ""
        var firstSpread = ""
        var secondCount = ""
        var secondSpread = ""
        var standardDeviation = true
        var hypothesis = "1"
        var confidence = "95"
        var alternative = Alternative.twoSided
        var useF = false
        var summaryPlot = true
        var histograms = false
        var individualPlot = false
    }

    struct IntervalPlotInputs: Codable, Equatable {
        enum Layout: String, CaseIterable, Codable {
            case separate = "Отдельные графики"
            case panels = "Панели по переменным"
            case overlay = "Наложение"
        }
        var responses = Set<String>()
        var groups = Set<String>()
        var by = Set<String>()
        var layout = Layout.separate
        var splitBy = false
        var sameY = false
        var panelVariablesFirst = true
        var panelRows = ""
        var panelColumns = ""
        var panelMargin = ""
        var frequency: String?
        var separateFrequencies = false
        var frequenciesByResponse: [String: String] = [:]
        var standardError = false
        var confidence = "95"
        var multiplier = "1"
        var side = Alternative.twoSided
        var pooled = false
        var bonferroni = false
        var jitterPoints = true
        var jitterX = ""
        var jitterY = ""
        var showMean = false
        var connectMeans = false

        mutating func sanitize(for sheet: Worksheet) {
            let measurements = Set(sheet.columns.filter { $0.kind != .text }.map(\.id))
            let columns = Set(sheet.columns.map(\.id))
            let numeric = Set(sheet.columns.filter { $0.kind == .numeric }.map(\.id))
            responses.formIntersection(measurements)
            groups.formIntersection(columns)
            by.formIntersection(columns)
            if let frequency, !numeric.contains(frequency) { self.frequency = nil }
            frequenciesByResponse = frequenciesByResponse.filter {
                responses.contains($0.key) && numeric.contains($0.value)
            }
        }
    }

    private struct DotPlotInputs: Codable, Equatable {
        var category = IntervalPlotInputs(layout: .overlay)
        var groupOrder: [String]?
        var variablesLast: Bool?
        var intervalInput = DotIntervalInput.count
        var intervals = ""
        var boundaries = ""
        var centers = ""
        var stack = false
        var omitMissing: Bool?
        var brush: ECDFBrush?
        var title: String?
        var xLabel: String?
        var yLabel: String?
        var subtitle: String?
        var footnote: String?
        var extraSubtitles: [String]?
        var extraFootnotes: [String]?

        mutating func sanitize(for sheet: Worksheet) {
            category.sanitize(for: sheet)
            if groupOrder != nil {
                groupOrder = AnalysisInspector.orderedDotPlotGroups(selected: category.groups, saved: groupOrder,
                                                                     columns: sheet.columns.map(\.id))
            }
        }
    }

    private struct EqualVarianceInputs {
        var unstacked = false
        var response: String?
        var selected = Set<String>()
        var confidence = "95"
        var normal = false
        var summary = true
        var individual = false
        var box = false
    }

    private struct TwoPoissonRateInputs {
        var samples = TwoSampleInputs()
        var firstLength = "1"
        var secondLength = ""
        var useFrequencies = false
        var firstFrequency: String?
        var secondFrequency: String?
    }

    let workspace: Workspace
    let projectID: UUID
    let sheet: Worksheet
    let brushedRows: IndexSet
    private var hasBrushedRows: Bool { !brushedRows.isEmpty }
    @Binding var analysisRequest: WorkspaceAnalysisRequest?
    let onRun: (AnalysisRun) -> Void
    let onWorksheetCommand: (String, String) -> Void
    let onStorePairs: (String, [Column], PairwiseDestination, [String]) -> Void
    let onRunBoxCox: (AnalysisRun, TimeSeriesBoxCoxFields.Storage) -> Void
    let onStoreRareEvent: (AnalysisRun, [Column]) throws -> Void
    let onCreateGageWorksheet: (GageWorksheet.Study, GageWorksheetFields.Form) -> Void
    let onCreateFactorial: (TwoLevelFactorialFields.Form) -> Void
    let onCreateGeneralFactorial: (GeneralFactorialDesignFields.Form) -> Void
    let onCreateResponseSurface: (ResponseSurfaceDesignFields.Form) -> Void

    @State private var method: WorkspaceAnalysisMethod = .describe
    @State private var firstID: String?
    @State private var secondID: String?
    @State private var oneProportion = OneProportionInputs()
    @State private var proportions = TwoSampleInputs()
    @State private var oneVariance = VarianceInputs()
    @State private var outlierColumns = Set<String>()
    @State private var outlierGroups = Set<String>()
    @State private var outlierMethod = OutlierTest.Method.grubbs
    @State private var outlierAlpha = "0,05"
    @State private var outlierAlternative = Alternative.twoSided
    @State private var outlierGraph = true
    @State private var outlierStorage = ""
    @State private var normalityMethod = NormalityTest.Method.andersonDarling
    @State private var normalityScale = NormalityTest.Scale.percent
    @State private var transposeInputs = Set<String>()
    @State private var transposeNames: String?
    @State private var transposeAppend = false
    @State private var ecdf = ECDFInputs()
    @State private var probabilityPlot = ProbabilityPlotInputs()
    @AppStorage("probabilityPlotPosition") private var probabilityPlotDefaultPosition = ReliabilityDistributionID.Position.medianRank
    private var rememberedProbabilityPlot: Binding<ProbabilityPlotInputs> {
        Binding(get: {
            var form = probabilityPlot
            if form.position == nil { form.position = probabilityPlotDefaultPosition }
            return form
        }, set: { probabilityPlot = $0 })
    }
    private var probabilityPosition: Binding<ReliabilityDistributionID.Position> {
        Binding(get: { probabilityPlot.position ?? probabilityPlotDefaultPosition }, set: {
            probabilityPlot.position = $0
            probabilityPlotDefaultPosition = $0
        })
    }
    @State private var distributionPlot = DistributionInputs()
    @State private var marginalPlotSettings = PairedPlotInputs()
    @State private var scatterPlotSettings = PairedPlotInputs()
    private var pairedPlotBinding: Binding<PairedPlotInputs> {
        Binding(get: { method == .scatterPlot ? scatterPlotSettings : marginalPlotSettings }, set: {
            if method == .scatterPlot { scatterPlotSettings = $0 } else { marginalPlotSettings = $0 }
        })
    }
    private var pairedPlot: PairedPlotInputs { pairedPlotBinding.wrappedValue }
    private struct BinnedPair: Identifiable, Codable, Equatable {
        var id = UUID()
        var x: String?
        var y: String?
    }
    private struct BinnedInputs: Codable, Equatable {
        var pairs = [BinnedPair()]
        var allPairs = false
        var x = Set<String>()
        var y = Set<String>()
        var groups = Set<String>()
        var independent = false
        var mean: String?
        var gradient = BinnedScatterPlot.Gradient.diverging.rawValue
        var center = ""
        var logX = false
        var logY = false
        var sameX = false
        var sameY = false
        var sameGradient = false

        mutating func sanitize(for sheet: Worksheet) {
            let numeric = Set(sheet.columns.filter { $0.kind == .numeric }.map(\.id))
            if pairs.isEmpty { pairs = [BinnedPair()] }
            var ids = Set<UUID>()
            for index in pairs.indices {
                while !ids.insert(pairs[index].id).inserted { pairs[index].id = UUID() }
                if let x = pairs[index].x, !numeric.contains(x) { pairs[index].x = nil }
                if let y = pairs[index].y, !numeric.contains(y) { pairs[index].y = nil }
            }
            x.formIntersection(numeric)
            y.formIntersection(numeric)
            groups.formIntersection(sheet.columns.map(\.id))
            if let mean, !numeric.contains(mean) { self.mean = nil }
            if BinnedScatterPlot.Gradient(rawValue: gradient) == nil { gradient = BinnedScatterPlot.Gradient.diverging.rawValue }
        }
    }
    @State private var binned = BinnedInputs()
    @State private var bubble = BubblePlotInputs()
    @State private var graphBrushFilter = ""
    @State private var pieChartForm = PieChartForm()
    @State private var dotPlot = DotPlotInputs()
    @State private var matrixRows = Set<String>()
    @State private var matrixColumns = Set<String>()
    @State private var separateMatrixAxes = false
    @State private var matrixLayout = "FULL"
    @State private var matrixBoundaryLabels = false
    @State private var correlationInputs = Set<String>()
    @State private var linePlot = LinePlotForm()
    @State private var areaGraph = AreaGraphForm()
    @State private var threeDimensional = ThreeDimensionalInputs()
    @State private var contour = ContourInputs()
    @State private var parallelForm = ParallelCoordinatesForm()
    @State private var correlogramInputs = Set<String>()
    @State private var correlogramGroups = Set<String>()
    @State private var correlogramIndependent = false
    @State private var correlogramGradient: GraphColorGradient?
    @State private var correlogramShowsValues = false
    @State private var useSpearman = false
    @State private var correlationConfidence = "95"
    @State private var correlationPlotLayout = "LL"
    @State private var correlationPlotAnnotation = "RCIS"
    @State private var covarianceInputs = Set<String>()
    @State private var storeCovariance = false
    @State private var tallyInputs = Set<String>()
    @State private var crossTabSummarized = false
    @State private var crossTabCounts = Set<String>()
    @State private var crossTabRow: String?
    @State private var crossTabColumn: String?
    @State private var crossTabLabels: String?
    @State private var crossTabFrequency: String?
    @State private var crossTabExpected = true
    @State private var crossTabContributions = true
    @State private var crossTabResidual = ""
    @State private var tallyCounts = true
    @State private var tallyPercents = false
    @State private var tallyCumCounts = false
    @State private var tallyCumPercents = false
    @State private var stem = StemInputs()
    @State private var normalityPercentiles = ""
    @State private var normalityLabels = false
    @State private var twoVariances = VarianceComparisonInputs()
    @State private var equalVariances = EqualVarianceInputs()
    @State private var intervalPlot = IntervalPlotInputs()
    private var categoryPlotBinding: Binding<IntervalPlotInputs> {
        Binding(get: { method == .dotPlot ? dotPlot.category : intervalPlot }, set: {
            if method == .dotPlot { dotPlot.category = $0 } else { intervalPlot = $0 }
        })
    }
    private var categoryPlot: IntervalPlotInputs { categoryPlotBinding.wrappedValue }
    @State private var oneZ = OneZInputs()
    @State private var onePoissonRate = PoissonRateInputs()
    @State private var twoPoissonRates = TwoPoissonRateInputs()
    @State private var histogram = HistogramForm()
    @State private var chartCategoriesID: String?
    @State private var chartSeriesID: String?
    @State private var chartResponseID: String?
    @State private var chartStatistic: HeatmapAnalysis.Statistic = .mean
    @State private var barChartStacked = false
    @State private var fishbone = FishboneForm()
    @State private var paretoDefectID: String?
    @State private var paretoFrequencyID: String?
    @State private var paretoByID: String?
    @State private var paretoLayout: ParetoAnalysis.Layout = .combined
    @State private var paretoCutoff = "95"
    @State private var paretoShowCumulative = true
    @State private var paretoXAxis = ""
    @State private var paretoYAxis = ""
    @State private var paretoTitle = ""
    @State private var processChartInput: NormalCapabilityFields.Input = .size
    @State private var processChartSize = "1"
    @State private var processChartIdentifier: String?
    @State private var processChartColumns: Set<String> = []
    @State private var processChartSummary: ProcessRunChart.Summary = .mean
    @State private var weightedChartTarget = ""
    @State private var weightedChartSigma = ""
    @State private var ewmaWeight = ""
    @State private var movingAverageChartLength = ""
    @State private var weightedChartWidth = ""
    @State private var cusumWidth = ""
    @State private var cusumAllowance = ""
    @State private var maskOrigin = ""
    @State private var maskSubgroupSize = ""
    @State private var zoneWeights = ""
    @State private var zoneReset = false
    @State private var generalizedVarianceColumns: Set<String> = []
    @State private var generalizedVarianceSize = ""
    @State private var generalizedVarianceGroup: String?
    @State private var generalizedVarianceCovariance = ""
    @State private var mewmaWeight = ""
    @State private var mewmaARL = ""
    @State private var mewmaMeans = ""
    @State private var heatmapCenter = ""
    private struct TSampleSummary {
        var count = ""
        var mean = ""
        var deviation = ""
    }
    @State private var tSampleLayout = TwoSampleInputs.Layout.separate
    @State private var firstTSummary = TSampleSummary()
    @State private var secondTSummary = TSampleSummary()
    @State private var labelID: String?
    @State private var friedmanBlockID: String?
    @State private var groupA: Cell?
    @State private var groupB: Cell?
    @State private var equalVariance = false
    @State private var oneSampleColumns: Set<String> = []
    @State private var testOneSampleMean = false
    @State private var null = "0"
    @State private var confidence = "95"
    @State private var tTestGraphKinds: Set<TTestPlots.Kind> = []
    @State private var alternative: Alternative = .twoSided
    @State private var rankConfidence = "95"
    @State private var medianNull = "0"
    @State private var medianConfidence = "95"
    @State private var medianInterval = false
    @State private var runsUseMean = true
    @State private var runsCutoff = "0"
    @State private var additionalSamples: Set<String> = []
    @State private var pairSecondID: String?
    @State private var pairDestination: PairwiseDestination = .newSheet
    @State private var pairIncludeRows = false
    @State private var pairOutputID: String?
    @State private var pairRowIID: String?
    @State private var pairRowJID: String?
    @State private var normalCapabilityForm = NormalCapabilityFields.Form()
    @State private var multipleCapabilityForm = MultipleCapabilityFields.Form()
    @State private var betweenWithinForm = NormalCapabilityFields.Form()
    @State private var sixpackForm = NormalCapabilityFields.Form()
    @State private var normalSixpackForm = NormalCapabilityFields.Form()
    @State private var johnsonRows = false
    @State private var johnsonInputs: Set<String> = []
    @State private var johnsonCriterion = ""
    @State private var distributionForm = DistributionIdentificationFields.Form()
    @State private var reliabilityDistributionForm = ReliabilityDistributionIDFields.Form()
    @State private var intervalDistributionForm = IntervalReliabilityFields.Form()
    @State private var intervalOverviewForm = IntervalReliabilityOverviewFields.Form()
    @State private var reliabilityOverviewForm = ReliabilityDistributionOverviewFields.Form()
    @State private var reliabilityLifeTestForm = ReliabilityLifeTestFields.Form()
    @State private var intervalLifeTestForm = IntervalLifeTestFields.Form()
    @State private var warrantyPredictionForm = WarrantyPredictionFields.Form()
    @State private var repairableGrowthForm = RepairableGrowthFields.Form()
    @State private var parametricGrowthForm = ParametricGrowthFields.Form()
    @State private var probitForm = ProbitFields.Form()
    @State private var lifeRegressionForm = LifeRegressionFields.Form()
    @State private var acceleratedLifeForm = LifeRegressionFields.Form(accelerated: true)
    @State private var coxRegressionForm = CoxRegressionFields.Form()
    @State private var automatedCapabilityForm = AutomatedCapabilityFields.Form()
    @State private var gageWorksheetForm = GageWorksheetFields.Form()
    @State private var twoLevelFactorialForm = TwoLevelFactorialFields.Form()
    @State private var plackettBurmanForm = TwoLevelFactorialFields.Form(plackettBurman: true)
    @State private var generalFactorialForm = GeneralFactorialDesignFields.Form()
    @State private var responseSurfaceDesignForm = ResponseSurfaceDesignFields.Form()
    @State private var screeningDesignForm = ResponseSurfaceDesignFields.Form(kind: .definitiveScreening, count: 7)
    @State private var factorialAnalysisForm = FactorialAnalysisFields.Form()
    @State private var variabilityFactorialForm = FactorialAnalysisFields.Form()
    @State private var variabilityPreprocessForm = VariabilityPreprocessFields.Form()
    @State private var factorialPlotResponse: String?
    @State private var factorialPlotFactors = Set<String>()
    @State private var factorialPlotMain = true
    @State private var factorialPlotInteractions = true
    @State private var responseSurfaceForm = ResponseSurfaceFields.Form()
    @State private var screeningForm = ResponseSurfaceFields.Form(screening: true)
    @State private var binaryFactorialAnalysisForm = FactorialAnalysisFields.Form()
    @State private var binaryScreeningForm = FactorialAnalysisFields.Form(screening: true)
    @State private var attributeWorksheetForm = GageWorksheetFields.Form()
    @State private var gageRRForm = GageRRFields.Form()
    @State private var empForm = EMPFields.Form()
    @State private var expandedGageForm = ExpandedGageFields.Form()
    @State private var normalToleranceForm = ToleranceForm()
    @State private var nonnormalToleranceForm = ToleranceForm()
    @State private var toleranceSampleSizeForm = ToleranceSampleSizeForm()
    @State private var testPowerForm = TestPowerForm()
    @State private var demonstrationTestPlanForm = DemonstrationTestPlanForm()
    @State private var estimationTestPlanForm = EstimationTestPlanForm()
    @State private var acceleratedTestPlanForm = AcceleratedTestPlanForm()
    @State private var acceptanceSamplingForm = AcceptanceSamplingForm()
    @State private var variableAcceptanceForm = VariableAcceptanceForm()
    @State private var acceptanceDecisionForm = VariableAcceptanceForm()
    @State private var typeOneGageForm = TypeOneGageFields.Form()
    @State private var gageLinearityForm = GageLinearityFields.Form()
    @State private var gageRunChartForm = GageRunChartFields.Form()
    @State private var attributeGageForm = AttributeGageFields.Form()
    @State private var attributeAgreementForm = AttributeAgreementFields.Form()
    @State private var gageLinearityReferenceID: String?
    @State private var gageTrialID: String?
    @State private var gagePartID: String?
    @State private var gageOperatorID: String?
    @State private var lower = ""
    @State private var upper = ""
    @State private var movingSpan = "2"
    @State private var individualEstimator = "AMR"
    @State private var correctIndividualSigma = true
    @State private var processStageID: String?
    @State private var measurementStampID: String?
    @State private var chartSubgroup = "5"
    private enum MeasurementLayout: String, CaseIterable {
        case size = "Фиксированный размер", identifier = "Столбец подгрупп", rows = "Подгруппы по строкам"
    }
    @State private var measurementLayout = MeasurementLayout.size
    @State private var subgroupResponseIDs = Set<String>()
    @State private var extraIndividualResponseIDs = Set<String>()
    @State private var extraSubgroupResponseIDs = Set<String>()
    @State private var pooledChartSigma = false
    @State private var unbiasChartSigma = true
    @State private var xbarSigmaEstimate = "POOLED"
    @State private var xbarSingletonEstimate = "AMR"
    @State private var xbarSpan = "2"
    @State private var chartTests: Set<Int> = [1]
    @State private var measurementSensitivities: [Int: Int] = [:]
    @State private var limitWidth = "3"
    @State private var historicalMean = ""
    @State private var historicalSigma = ""
    @State private var sampleSizeID: String?
    @State private var constantSampleSize = false
    @State private var sampleSize = ""
    @State private var attributeTests: Set<Int> = [1]
    @State private var attributeTestLengths: [Int: Int] = [:]
    @State private var attributeWidth = "3"
    @State private var attributeStampID: String?
    @State private var attributeStageID: String?
    @State private var attributeEstimateClause = ""
    @State private var subgroupEstimateClause = ""
    @State private var subgroupEstimateRows = ""
    @State private var individualEstimateClause = ""
    @State private var individualEstimateRows = ""
    @State private var attributeEstimateRows = ""
    @State private var attributeAssumedSize = ""
    @State private var historicalRate = ""
    @State private var historicalRateColumnID: String?
    @State private var historicalSigmaZ = ""
    @State private var historicalSigmaZColumnID: String?
    @State private var geometricInput: ControlCharts.GeometricInput = .dates
    @State private var timeInput: ControlCharts.EventTimeInput = .dates
    @State private var timeDistribution: ControlCharts.EventTimeDistribution = .weibull
    @State private var geometricTests: Set<Int> = [1, 2]
    @State private var timeTests: Set<Int> = [1, 2]
    @State private var eventStageID: String?
    @State private var eventStageValues = ""
    @State private var eventStorage: Set<RareEventStorage> = []
    @State private var eventPercentiles = ""
    @State private var timeLabelsInside = false
    @State private var timeShowsTestResults = true
    @State private var timeShowsLastObservations = false
    @State private var timeObservationCount = "25"
    @State private var timeSplit = TimeChartSplit.none
    @State private var timeSegmentSize = ""
    @State private var eventLowerBound = ""
    @State private var eventUpperBound = ""
    @State private var eventWidth = "3"
    @State private var eventProbability = ""
    @State private var timeShape = ""
    @State private var timeScale = ""
    @State private var benneyan = true
    @State private var regressionTerms: Set<String> = []
    @State private var categoricalTerms: Set<String> = []
    @State private var regressionConfidence = "95"
    @State private var regressionWeightID: String?
    @State private var poissonFrequencyID: String?
    @State private var poissonLink = PoissonRegression.Link.log
    @State private var poissonTerms: [RegressionTerm] = []
    @State private var logisticGrouped = false
    @State private var logisticEvent: Cell?
    @State private var logisticTrialsID: String?
    @State private var logisticFrequencyID: String?
    @State private var logisticTerms: [RegressionTerm] = []
    @State private var logisticLink = BinaryLogistic.Link.logit
    @State private var linePredictorID: String?
    @State private var lineEventName = ""
    @State private var lineShowData = true
    @State private var lineConfidence = false
    @State private var glmTerms: [RegressionTerm] = []
    @State private var linearTerms: [RegressionTerm] = []
    @State private var linearConstant = true
    @State private var continuousLineOptions = FittedLine.Options()
    @State private var continuousLinePredictor: String?
    @State private var continuousLineTitle = ""
    @State private var continuousLineVariables = Set<String>()
    @State private var subsetPredictors = Set<String>()
    @State private var subsetRequired = Set<String>()
    @State private var subsetMinimum = ""
    @State private var subsetMaximum = ""
    @State private var subsetBest = "2"
    @State private var subsetConstant = true
    @State private var subsetExpanded = false
    @State private var linearSelectionMethod: LinearRegression.Selection.Method?
    @State private var linearAlphaEnter = ""
    @State private var linearAlphaRemove = ""
    @State private var linearBIC = false
    @State private var linearHierarchy = LinearRegression.Selection.Hierarchy.always
    @State private var linearCategoricalHierarchy = false
    @State private var linearAddTogether = false
    @State private var linearSelectionDetails = false
    @State private var linearTermRoles: [RegressionTerm: LinearTermRole] = [:]
    @State private var linearValidationMode = LinearValidationMode.foldsRandom
    @State private var linearValidationColumn: String?
    @State private var linearTestLevel: Cell?
    @State private var linearValidationSize = ""
    @State private var linearValidationSeed = ""
    @State private var linearValidationPlot = true

    private enum LinearTermRole: String, CaseIterable {
        case candidate = "Кандидат", start = "В начальной модели", forced = "Обязательный"
    }

    private enum LinearValidationMode: String, CaseIterable {
        case foldsRandom = "Случайные блоки", foldsColumn = "Блоки из столбца"
        case testRandom = "Случайная тестовая выборка", testColumn = "Тестовая выборка из столбца"

        var usesColumn: Bool { self == .foldsColumn || self == .testColumn }
    }
    @State private var mixedTerms: [RegressionTerm] = []
    @State private var mixedMeans: Set<RegressionTerm> = []
    @State private var mixedRoles: [String: MixedRole] = [:]
    @State private var mixedParents: [String: String] = [:]
    @State private var mixedEstimation: MixedEffectsModel.Estimation = .reml
    @State private var mixedFixedEffectMethod: MixedEffectsModel.FixedEffectMethod = .kenwardRoger
    @State private var mixedConfidence = "95"
    @State private var baseTerm: RegressionTerm?
    @State private var crossedID: String?
    @State private var nesting: [RegressionNesting] = []
    @State private var nestedChildID: String?
    @State private var nestedParentID: String?
    @State private var oneWaySeparate = false
    @State private var oneWayGroupID: String?
    @State private var pcaColumns: Set<String> = []
    @State private var pcaMatrix = PrincipalComponents.Matrix.correlation
    @State private var pcaCount = ""
    @State private var seriesLags = ""
    @State private var lagSpecifications: [String: String] = [:]
    @State private var lagOtherColumns: Set<String> = []
    @State private var lagDestination = PairwiseDestination.append
    @State private var lagIncludeSource = false
    @State private var differenceLag = "1"
    @State private var differenceOutputID: String?
    @State private var averageLength = "2"
    @State private var averageCentered = false
    @State private var averageShowSmoothed = false
    @State private var averageHorizon = ""
    @State private var averageOrigin = ""
    @State private var averageTimeScale = TimeSeriesAxisFields.Form()
    @State private var trend = TrendAnalysisFields.Form()
    @State private var decomposition = SeasonalDecompositionFields.Form()
    @State private var singleExponential = SingleExponentialFields.Form()
    @State private var doubleExponential = SingleExponentialFields.Form()
    @State private var holtWinters = HoltWintersFields.Form()
    @State private var arima = ARIMAFields.Form()
    @State private var automaticARIMA = AutomaticARIMAFields.Form()
    @State private var dickeyFuller = AugmentedDickeyFullerFields.Form()
    @State private var boxCoxTimeSeries = TimeSeriesBoxCoxFields.Form()
    @State private var capabilityTarget = ""
    @State private var capabilityGraphs = true
    @State private var nonnormalPooled = false
    @State private var nonnormalColumns: Set<String> = []
    @State private var nonnormalForm = NonnormalCapabilityFields.Form()
    @State private var nonnormalSixpackForm = NonnormalCapabilityFields.Form()
    @State private var nonparametricPooled = false
    @State private var nonparametricColumns: Set<String> = []
    @State private var nonparametricTarget = ""
    @State private var nonparametricTolerance = ""
    @State private var nonparametricNaming = NonparametricCapability.Naming.sixSigma
    @State private var nonparametricPercent = false
    @State private var nonparametricInterval = NonparametricCapability.ConfidenceInterval.none
    @State private var nonparametricConfidence = ""
    @State private var nonparametricGraph = true
    @State private var nonparametricTitle = ""
    @State private var timeSeriesPlotForm = TimeSeriesPlotFields.Form()
    @State private var averageDiagnostics: Set<MovingAverage.ResidualPlot> = []
    @State private var averageResidualColumns: Set<String> = []
    @State private var seriesTitle = ""
    @State private var multipleCorrespondenceForm = MultipleCorrespondenceForm()
    @State private var correspondenceForm = CorrespondenceForm()
    @State private var itemColumns = Set<String>()
    @State private var itemStandardized = false
    @State private var itemSections: ItemAnalysis.Sections = [.standard, .matrixPlot]
    @State private var discriminantGroupID: String?
    @State private var discriminantColumns = Set<String>()
    @State private var discriminantMethod = DiscriminantAnalysis.Method.linear
    @State private var discriminantPriors = ""
    @State private var discriminantValidation = false
    @State private var discriminantDetail = 2
    @State private var discriminantPredict = false
    @State private var discriminantInputs: [String: String] = [:]
    @State private var kMeansColumns: Set<String> = []
    @State private var kMeansUseInitial = false
    @State private var kMeansInitialID: String?
    @State private var kMeansCount = "2"
    @State private var kMeansStandardized = false
    @State private var clusterColumns: Set<String> = []
    @State private var clusterLinkage = HierarchicalClustering.Linkage.single
    @State private var clusterObservationMetric = HierarchicalClustering.Distance.euclidean
    @State private var clusterVariableMetric = HierarchicalClustering.Distance.correlation
    @State private var clusterStandardized = false
    @State private var clusterFromMatrix = false
    @State private var clusterMatrixID: Int?
    @State private var clusterCaseID: String?
    @State private var clusterCut = ClusterCut.all
    @State private var clusterCount = "2"
    @State private var clusterSimilarity = "70"
    @State private var clusterDisplay = HierarchicalClustering.Display()
    @State private var clusterTitle = ""
    @State private var clusterPerPage = ""
    @State private var factorInput = FactorInput.observations
    @State private var factorOptions = FactorAnalysis.Options()
    @State private var factorColumns: Set<String> = []
    @State private var initialFactorLoadings: Set<String> = []
    @State private var factorCount = ""
    @State private var factorGamma = "0,5"
    @State private var factorIterations = "25"
    @State private var factorConvergence = "0,005"
    @State private var factorPriorID: String?
    @State private var oneWayColumns: Set<String> = []
    @State private var oneWayMethod: OneWayANOVA.Method = .pooled
    @State private var pooledComparison: OneWayANOVA.Comparison = .tukey
    @State private var welchComparison: OneWayANOVA.Comparison = .gamesHowell
    @State private var oneWayConfidence = "95"
    @State private var nestedResponses: Set<String> = []
    @State private var orderedNestedFactors: [String] = []
    @State private var nestedCandidateID: String?
    @State private var analysisTask: Task<Void, Never>?
    @State private var error: String?

    private var numeric: [Column] { sheet.columns.filter { $0.kind == .numeric } }
    private var usesDateInput: Bool {
        (method == .g && geometricInput == .dates) || (method == .t && (timeInput == .dates || timeInput == .elapsedTime))
    }
    private var inputColumns: [Column] {
        if method == .seriesLag || method == .transpose || method == .tally || method == .pieChart { return sheet.columns }
        if method == .timeSeriesPlot || method == .areaGraph || method == .stem || method == .marginalPlot || method == .scatterPlot { return sheet.columns.filter { $0.kind != .text } }
        if usesDateInput { return sheet.columns.filter { $0.kind == .dateSerial } }
        if method.usesBinaryResponse, !logisticGrouped { return sheet.columns.filter { $0.kind != .dateSerial } }
        return numeric
    }
    private var otherNumeric: [Column] { numeric.filter { $0.id != firstID } }
    private var rateLabel: String { method.usesBinomialInputs ? "Историческая доля" : "Историческая частота" }
    private var labels: [Column] { sheet.columns.filter { $0.kind != .dateSerial && $0.id != firstID } }
    private var friedmanBlocks: [Column] { labels.filter { $0.id != labelID } }
    private var useGroups: Bool { method == .independent && tSampleLayout == .stacked }
    private var predictorColumns: [Column] {
        if method == .poisson {
            return sheet.columns.filter { $0.id != firstID && $0.id != poissonFrequencyID && $0.id != regressionWeightID }
        }
        let excluded = method.usesBinaryResponse ? (logisticGrouped ? logisticTrialsID : logisticFrequencyID) : nil
        return sheet.columns.filter { $0.id != firstID && $0.id != excluded }
    }
    private var linePredictors: [Column] { predictorColumns.filter { $0.kind == .numeric } }
    private var regressionPredictors: [Column] { predictorColumns.filter { regressionTerms.contains($0.id) } }
    private var selectedPredictors: [Column] {
        if method == .mixedEffects {
            return sheet.columns.filter { $0.id != firstID && (mixedRoles[$0.id] == .fixed || mixedRoles[$0.id] == .covariate) }
        }
        return regressionPredictors
    }
    private var selectedFactors: [Column] { regressionPredictors.filter { $0.kind != .numeric || categoricalTerms.contains($0.id) } }
    private var additionalTerms: [RegressionTerm] {
        get {
            if method == .mixedEffects { return mixedTerms }
            if method == .logistic { return logisticTerms }
            if method == .poisson { return poissonTerms }
            if method == .regression { return linearTerms }
            return glmTerms
        }
        nonmutating set {
            if method == .mixedEffects { mixedTerms = newValue }
            else if method == .logistic { logisticTerms = newValue }
            else if method == .poisson { poissonTerms = newValue }
            else if method == .regression { linearTerms = newValue }
            else { glmTerms = newValue }
        }
    }
    private var availableParents: [Column] {
        let current = nesting.first { $0.predictorID == nestedChildID }?.parentIDs ?? []
        return selectedFactors.filter { $0.id != nestedChildID && !current.contains($0.id) }
    }
    private var termColumns: [Column] {
        guard method == .mixedEffects else { return selectedPredictors }
        return sheet.columns.filter { $0.id != firstID && mixedRoles[$0.id] != nil && mixedRoles[$0.id] != .excluded }
    }
    private var modelTerms: [RegressionTerm] { termColumns.map { RegressionTerm([$0.id]) } + additionalTerms }
    private var nestedCandidates: [Column] {
        sheet.columns.filter { !nestedResponses.contains($0.id) && !orderedNestedFactors.contains($0.id) }
    }

    private var groupValues: [Cell] {
        guard let label = labels.first(where: { $0.id == labelID }) else { return [] }
        return label.testGroupLevels
    }

    private var methodPicker: some View {
        Picker("Метод", selection: $method) {
            Section("Статистика") {
                methodItems(WorkspaceAnalysisMethod.allCases.filter {
                    $0 != .matrixPlot && $0 != .empiricalCDF && $0 != .probabilityPlot && $0 != .distributionPlot && $0 != .marginalPlot && $0 != .scatterPlot && $0 != .binnedScatterPlot && $0 != .bubblePlot && $0 != .linePlot && $0 != .areaGraph && $0 != .contourPlot && $0 != .scatter3D && $0 != .surfacePlot3D && $0 != .parallelCoordinates && $0 != .correlogram && $0 != .pieChart && $0 != .dotPlot && !$0.isRankTest && $0.pairwise == nil && !$0.isMeasurementChart && $0.timeWeighted == nil &&
                        !$0.usesAttributeInputs && !$0.isRareEventChart && !$0.isMultipleCapability
                        && !$0.isGageStudy && !$0.isFactorial && $0.multivariateControlChart == nil
                        && $0 != .johnson && $0 != .normalTolerance && $0 != .nonnormalTolerance
                        && $0 != .toleranceSampleSize && $0.powerMethod == nil && $0 != .acceptanceSampling && $0 != .demonstrationTestPlan && $0 != .estimationTestPlan
                        && $0 != .acceleratedTestPlan && $0 != .reliabilityDistributionID && $0 != .intervalDistributionID && $0 != .intervalDistributionOverview && $0 != .reliabilityDistributionOverview && $0 != .reliabilityLifeTest && $0 != .intervalLifeTest && $0 != .warrantyPrediction && $0 != .repairableGrowth && $0 != .parametricGrowth && $0 != .probit && $0 != .lifeRegression && $0 != .acceleratedLife && $0 != .coxRegression
                        && $0 != .variableAcceptanceSampling && $0 != .acceptanceDecision
                        && $0 != .distributionIdentification && $0 != .automatedCapability && $0 != .capability && $0 != .betweenWithinCapability && $0 != .betweenWithinSixpack && $0 != .normalSixpack && $0 != .nonparametricCapability && $0 != .nonnormalCapability && $0 != .nonnormalSixpack && $0 != .principalComponents && $0 != .factorAnalysis && $0.clusterMode == nil && $0 != .kMeans && $0 != .discriminant && $0 != .itemAnalysis && $0 != .correspondence && $0 != .multipleCorrespondence && $0.seriesMethod == nil && !$0.isSeriesPreparation
                })
            }
            Section("Графики") {
                methodItems([.scatterPlot, .binnedScatterPlot, .matrixPlot, .correlogram, .bubblePlot, .marginalPlot, .linePlot, .parallelCoordinates, .areaGraph, .contourPlot, .scatter3D, .surfacePlot3D, .pieChart, .dotPlot, .empiricalCDF, .probabilityPlot, .distributionPlot])
            }
            Section("Многомерный анализ") {
                methodItems([.principalComponents, .factorAnalysis, .clusterObservations, .clusterVariables, .kMeans, .discriminant, .itemAnalysis, .correspondence, .multipleCorrespondence])
            }
            Section("Временные ряды") {
                methodItems([.timeSeriesPlot, .seriesLag, .seriesDifferences, .movingAverage, .singleExponential, .doubleExponential, .holtWinters, .arima, .automaticARIMA, .dickeyFuller, .boxCoxTimeSeries, .trendAnalysis, .decomposition, .autocorrelation, .partialAutocorrelation, .crossCorrelation])
            }
            Section("Непараметрические тесты") {
                methodItems(WorkspaceAnalysisMethod.allCases.filter(\.isRankTest))
            }
            Section("Преобразования данных") {
                methodItems(WorkspaceAnalysisMethod.allCases.filter { $0.pairwise != nil })
                methodItems([.johnson])
            }
            Section("Пригодность процесса") {
                methodItems([.automatedCapability, .distributionIdentification, .capability, .multipleNormalCapability, .normalSixpack, .betweenWithinCapability, .betweenWithinSixpack, .nonnormalCapability, .multipleNonnormalCapability, .nonnormalSixpack, .nonparametricCapability,
                             .binomialCapability, .poissonCapability])
            }
            Section("Инструменты качества") {
                methodItems([.fishbone, .normalTolerance, .nonnormalTolerance])
            }
            Section("Приёмочный контроль") {
                methodItems([.acceptanceSampling, .variableAcceptanceSampling, .acceptanceDecision])
            }
            Section("Надёжность") {
                methodItems([.demonstrationTestPlan, .estimationTestPlan, .acceleratedTestPlan,
                             .reliabilityDistributionID, .intervalDistributionID, .intervalDistributionOverview, .reliabilityDistributionOverview, .reliabilityLifeTest, .intervalLifeTest, .warrantyPrediction, .parametricGrowth, .repairableGrowth, .probit, .lifeRegression, .acceleratedLife, .coxRegression])
            }
            Section("Мощность и размер выборки") {
                methodItems([.oneZPower, .oneTPower, .independentPower, .pairedPower, .oneProportionPower, .proportionsPower, .oneRatePower, .twoRatesPower, .oneVariancePower, .twoVariancesPower, .oneWayPower, .toleranceSampleSize])
            }
            Section("Планирование экспериментов") {
                methodItems([.twoLevelFactorial, .plackettBurman, .generalFactorialDesign, .responseSurfaceDesign, .definitiveScreeningDesign,
                             .factorialAnalysis, .variabilityPreprocessing, .variabilityFactorialAnalysis, .factorialPlots, .binaryFactorialAnalysis, .responseSurface, .definitiveScreening, .binaryDefinitiveScreening])
            }
            Section("Измерительные системы") {
                methodItems([.gageWorksheet, .attributeWorksheet, .typeOneGage, .gageRunChart, .gageLinearity, .gageRR, .nestedGageRR, .expandedGage, .emp, .attributeGage,
                             .attributeAgreement])
            }
            Section("Карты измерений") {
                methodItems(WorkspaceAnalysisMethod.allCases.filter { $0.isMeasurementChart || $0.timeWeighted != nil || $0.multivariateControlChart != nil })
            }
            Section("Карты дефектов") {
                methodItems(WorkspaceAnalysisMethod.allCases.filter { $0.usesAttributeInputs && $0.capabilityModel == nil })
            }
            Section("Карты редких событий") {
                methodItems(WorkspaceAnalysisMethod.allCases.filter(\.isRareEventChart))
            }
        }
        .labelsHidden()
        .accessibilityLabel("Метод анализа")
    }

    @ViewBuilder private var reliabilityDataFields: some View {
        switch method {
        case .coxRegression:
            CoxRegressionFields(sheet: sheet, form: $coxRegressionForm)
        case .acceleratedLife:
            LifeRegressionFields(sheet: sheet, form: $acceleratedLifeForm)
        case .lifeRegression:
            LifeRegressionFields(sheet: sheet, form: $lifeRegressionForm)
        case .probit:
            ProbitFields(sheet: sheet, form: $probitForm)
        case .parametricGrowth:
            ParametricGrowthFields(sheet: sheet, form: $parametricGrowthForm)
        case .repairableGrowth:
            RepairableGrowthFields(sheet: sheet, form: $repairableGrowthForm)
        case .warrantyPrediction:
            WarrantyPredictionFields(sheet: sheet, form: $warrantyPredictionForm)
        case .intervalLifeTest:
            IntervalLifeTestFields(sheet: sheet, form: $intervalLifeTestForm)
        case .reliabilityLifeTest:
            ReliabilityLifeTestFields(sheet: sheet, form: $reliabilityLifeTestForm)
        case .reliabilityDistributionOverview:
            ReliabilityDistributionOverviewFields(sheet: sheet, form: $reliabilityOverviewForm)
        case .intervalDistributionOverview:
            IntervalReliabilityOverviewFields(sheet: sheet, form: $intervalOverviewForm)
        case .intervalDistributionID:
            IntervalReliabilityFields(sheet: sheet, form: $intervalDistributionForm)
        default:
            ReliabilityDistributionIDFields(sheet: sheet, form: $reliabilityDistributionForm)
        }
    }

    @ViewBuilder private var factorialFields: some View {
        switch method {
        case .twoLevelFactorial:
            TwoLevelFactorialFields(form: $twoLevelFactorialForm)
        case .plackettBurman:
            TwoLevelFactorialFields(form: $plackettBurmanForm)
        case .generalFactorialDesign:
            GeneralFactorialDesignFields(form: $generalFactorialForm)
        case .responseSurfaceDesign:
            ResponseSurfaceDesignFields(form: $responseSurfaceDesignForm)
        case .definitiveScreeningDesign:
            ResponseSurfaceDesignFields(form: $screeningDesignForm)
        case .factorialAnalysis:
            FactorialAnalysisFields(sheet: sheet, form: $factorialAnalysisForm)
        case .variabilityPreprocessing:
            VariabilityPreprocessFields(sheet: sheet, form: $variabilityPreprocessForm)
        case .variabilityFactorialAnalysis:
            FactorialAnalysisFields(sheet: sheet, form: $variabilityFactorialForm, variability: true)
        case .factorialPlots:
            columnPicker("Отклик сохранённой модели", selection: $factorialPlotResponse, columns: numeric, emptyLabel: "Выберите отклик")
            selectVariables("Факторы", in: $factorialPlotFactors, candidates: sheet.columns.filter { $0.id != factorialPlotResponse })
            Toggle("Главные эффекты", isOn: $factorialPlotMain)
            Toggle("Взаимодействия", isOn: $factorialPlotInteractions).disabled(factorialPlotFactors.count < 2)
        case .binaryFactorialAnalysis:
            FactorialAnalysisFields(sheet: sheet, form: $binaryFactorialAnalysisForm, binary: true)
        case .binaryDefinitiveScreening:
            FactorialAnalysisFields(sheet: sheet, form: $binaryScreeningForm, binary: true)
        case .responseSurface:
            ResponseSurfaceFields(sheet: sheet, form: $responseSurfaceForm)
        case .definitiveScreening:
            ResponseSurfaceFields(sheet: sheet, form: $screeningForm)
        default:
            EmptyView()
        }
    }

    private func distributionRowFields(rows: Binding<String?>, condition: Binding<String?>, exclude: Binding<Bool?>) -> some View {
        DisclosureGroup("Отбор строк") {
            Picker("Отбор строк", selection: Binding(get: { exclude.wrappedValue ?? false },
                                                       set: { exclude.wrappedValue = $0 })) {
                Text("Включить указанные строки").tag(false)
                Text("Исключить указанные строки").tag(true)
            }
            field("Номера строк", text: Binding(get: { rows.wrappedValue ?? "" },
                                                set: { rows.wrappedValue = $0.isEmpty ? nil : $0 }),
                  hint: "Например, 1 3:9/2")
            field("Условие", text: Binding(get: { condition.wrappedValue ?? "" },
                                           set: { condition.wrappedValue = $0.isEmpty ? nil : $0 }),
                  hint: "Например, C1 > 10")
        }
    }

    private var ecdfFields: some View {
        Group {
            selectVariables("Переменные", in: $ecdf.inputs, candidates: sheet.columns.filter { $0.kind != .text })
            if !sheet.columns.isEmpty {
                DisclosureGroup("Группировка") {
                    selectVariables("До трёх столбцов", in: $ecdf.groups, candidates: sheet.columns)
                }
            }
            columnPicker("Частоты", selection: $ecdf.frequency, columns: numeric, emptyLabel: "Каждая строка — одно наблюдение")
            Picker("Шкала Y", selection: $ecdf.percent) {
                Text("Проценты").tag(true)
                Text("Вероятность").tag(false)
            }
            Picker("Распределение", selection: $ecdf.fit) {
                Text("Без подгонки").tag("")
                Text("Нормальное").tag("NORMAL")
                ForEach(CapabilityDistribution.allCases.filter { $0 != .foldedNormal }, id: \.self) { family in
                    Text(family.title).tag(family.rawValue)
                }
            }
            if ecdf.fit == "NORMAL" {
                DisclosureGroup("Исторические параметры") {
                    field("Среднее", text: Binding(get: { ecdf.historicalMean ?? "" },
                        set: { ecdf.historicalMean = $0 }), hint: "Оставьте пустым для оценки по данным")
                    field("Стандартное отклонение", text: Binding(get: { ecdf.historicalStDev ?? "" },
                        set: { ecdf.historicalStDev = $0 }), hint: "Положительное значение; можно указать отдельно")
                }
            }
            if let family = CapabilityDistribution(rawValue: ecdf.fit), family != .foldedNormal {
                DisclosureGroup("Исторические параметры") {
                    ForEach(family.parameters, id: \.rawValue) { parameter in
                        let key = family.rawValue + " " + parameter.rawValue
                        field(parameter.rawValue, text: Binding(get: { ecdf.historicalParameters?[key] ?? "" }, set: { value in
                            var saved = ecdf.historicalParameters ?? [:]
                            saved[key] = value
                            ecdf.historicalParameters = saved
                        }), hint: "Пустое значение — оценка по данным")
                    }
                }
            }
            if !ecdf.fit.isEmpty {
                DisclosureGroup("Процентильные линии") {
                    field("Процентили, %", text: $ecdf.percentiles, hint: "50 90")
                    field("Значения X", text: $ecdf.referenceValues, hint: "1000")
                }
            }
            if ecdf.inputs.count > 1 { Toggle("Совместить переменные", isOn: $ecdf.overlay) }
            DisclosureGroup("Панели") {
                Toggle("Разместить графики в панелях", isOn: Binding(get: { ecdf.panelVariables ?? false }, set: { ecdf.panelVariables = $0 }))
                selectVariables("Панели по столбцам", in: Binding(get: { ecdf.panels ?? [] }, set: { ecdf.panels = $0 }), candidates: sheet.columns)
                if !(ecdf.panels ?? []).isEmpty {
                    Toggle("Отдельный график для каждой группы", isOn: Binding(get: { ecdf.splitPanels ?? false }, set: { ecdf.splitPanels = $0 }))
                    if ecdf.splitPanels == true {
                        Toggle("Скрыть автоматический подзаголовок группы", isOn: Binding(get: { ecdf.hideSeparateSubtitle ?? false }, set: { ecdf.hideSeparateSubtitle = $0 }))
                    }
                }
                if ecdf.inputs.count > 1 && !ecdf.overlay && ecdf.splitPanels != true && !(ecdf.panels ?? []).isEmpty {
                    Picker("Порядок панелей", selection: $ecdf.panelVariablesFirst) {
                        Text("Автоматически").tag(nil as Bool?)
                        Text("Сначала измерение").tag(true as Bool?)
                        Text("Сначала категория").tag(false as Bool?)
                    }
                }
                if ecdf.splitPanels != true || (ecdf.panels ?? []).isEmpty || ecdf.panelVariables == true {
                    field("Строки панелей", text: Binding(get: { ecdf.panelRows ?? "" }, set: { ecdf.panelRows = $0 }), hint: "Автоматически")
                    field("Столбцы панелей", text: Binding(get: { ecdf.panelColumns ?? "" }, set: { ecdf.panelColumns = $0 }), hint: "Автоматически")
                    field("Промежуток между панелями", text: Binding(get: { ecdf.panelMargin ?? "" }, set: { ecdf.panelMargin = $0 }), hint: "От 0 до 0,25")
                }
            }
            DisclosureGroup("Подписи") {
                field("Заголовок графика", text: Binding(get: { ecdf.title ?? "" }, set: { ecdf.title = $0 }), hint: "По умолчанию")
                dotPlotAnnotations("Подзаголовок", add: "Добавить подзаголовок",
                                   first: Binding(get: { ecdf.subtitle1 ?? "" }, set: { ecdf.subtitle1 = $0 }),
                                   extra: Self.ecdfAdditionalAnnotations(second: $ecdf.subtitle2, remaining: $ecdf.extraSubtitles))
                dotPlotAnnotations("Сноска", add: "Добавить сноску",
                                   first: Binding(get: { ecdf.footnote1 ?? "" }, set: { ecdf.footnote1 = $0 }),
                                   extra: Self.ecdfAdditionalAnnotations(second: $ecdf.footnote2, remaining: $ecdf.extraFootnotes))
                ecdfAxisLabelField("X", text: $ecdf.xLabel, column: $ecdf.xLabelColumn)
                ecdfAxisLabelField("Y", text: $ecdf.yLabel, column: $ecdf.yLabelColumn)
                field("Опорные линии X", text: Binding(get: { ecdf.xReferences ?? "" }, set: { ecdf.xReferences = $0 }), hint: "Значения, C3 или 'Имя столбца'")
                field("Опорные линии Y", text: Binding(get: { ecdf.yReferences ?? "" }, set: { ecdf.yReferences = $0 }), hint: ecdf.percent ? "Проценты, C3 или 'Имя столбца'" : "Вероятности, C3 или 'Имя столбца'")
            }
            Toggle("Основная сетка", isOn: Binding(get: { ecdf.majorGrid ?? true }, set: { ecdf.majorGrid = $0 }))
            DisclosureGroup("Шкалы и деления") {
                Toggle("Одинаковая шкала X для всех графиков", isOn: Binding(get: { ecdf.sameX ?? false }, set: { ecdf.sameX = $0 }))
                Toggle("Одинаковая шкала Y для всех графиков", isOn: Binding(get: { ecdf.sameY ?? false }, set: { ecdf.sameY = $0 }))
                Toggle("Скрыть оси, сетку и опорные линии", isOn: Binding(get: { ecdf.noFrame ?? false }, set: { ecdf.noFrame = $0 }))
                field("Ось X: минимум", text: Binding(get: { ecdf.xMinimum ?? "" }, set: { ecdf.xMinimum = $0 }), hint: "Автоматически")
                field("Ось X: максимум", text: Binding(get: { ecdf.xMaximum ?? "" }, set: { ecdf.xMaximum = $0 }), hint: "Автоматически")
                field("Ось Y: минимум", text: Binding(get: { ecdf.yMinimum ?? "" }, set: { ecdf.yMinimum = $0 }), hint: "Автоматически")
                field("Ось Y: максимум", text: Binding(get: { ecdf.yMaximum ?? "" }, set: { ecdf.yMaximum = $0 }), hint: "Автоматически")
                field("Ось X: деления", text: Binding(get: { ecdf.xTicks ?? "" }, set: { ecdf.xTicks = $0 }), hint: "Значения, диапазон, C3 или 'Имя'")
                field("Ось Y: деления", text: Binding(get: { ecdf.yTicks ?? "" }, set: { ecdf.yTicks = $0 }), hint: "Значения, диапазон, C3 или 'Имя'")
                field("Ось X: число делений", text: Binding(get: { ecdf.xMajorTickCount ?? "" }, set: { ecdf.xMajorTickCount = $0 }), hint: "Автоматически")
                field("Ось Y: число делений", text: Binding(get: { ecdf.yMajorTickCount ?? "" }, set: { ecdf.yMajorTickCount = $0 }), hint: "Автоматически")
                field("Ось X: дополнительных делений", text: Binding(get: { ecdf.xMinorTickCount ?? "" }, set: { ecdf.xMinorTickCount = $0 }), hint: "По умолчанию")
                field("Ось Y: дополнительных делений", text: Binding(get: { ecdf.yMinorTickCount ?? "" }, set: { ecdf.yMinorTickCount = $0 }), hint: "По умолчанию")
                Toggle("Дополнительная сетка X", isOn: Binding(get: { ecdf.xMinorGrid ?? false }, set: { ecdf.xMinorGrid = $0 }))
                Toggle("Дополнительная сетка Y", isOn: Binding(get: { ecdf.yMinorGrid ?? false }, set: { ecdf.yMinorGrid = $0 }))
                DisclosureGroup("Нижняя и левая стороны") {
                    ForEach(0..<4) { index in
                        let name = ["Линия оси", "Основные отметки", "Подписи отметок", "Дополнительные отметки"][index]
                        Toggle(name + " X", isOn: lowDisplayBinding($ecdf.xLowDisplay, index: index))
                        Toggle(name + " Y", isOn: lowDisplayBinding($ecdf.yLowDisplay, index: index))
                    }
                }
                DisclosureGroup("Верхняя и правая стороны") {
                    ForEach(0..<4) { index in
                        let name = ["Линия оси", "Основные отметки", "Подписи отметок", "Дополнительные отметки"][index]
                        Toggle(name + " X", isOn: lowDisplayBinding($ecdf.xHighDisplay, index: index, defaults: [true, false, false, false]))
                        Toggle(name + " Y", isOn: lowDisplayBinding($ecdf.yHighDisplay, index: index, defaults: [true, false, false, false]))
                    }
                }
            }
            distributionRowFields(rows: $ecdf.rowNumbers, condition: $ecdf.rowCondition, exclude: $ecdf.excludeRows)
            rememberedBrushPicker($ecdf.brush)
        }
    }

    private func ecdfAxisLabelField(_ axis: String, text: Binding<String?>, column: Binding<String?>) -> some View {
        let columns = sheet.columns.filter { $0.kind == .text }
        return VStack(alignment: .leading, spacing: 5) {
            field("Подпись оси \(axis)", text: Binding(get: { text.wrappedValue ?? "" }, set: { text.wrappedValue = $0 }), hint: "По умолчанию")
                .disabled(column.wrappedValue != nil)
            Picker("Источник подписи оси \(axis)", selection: column) {
                Text("Ввести текст").tag(String?.none)
                if let id = column.wrappedValue, !columns.contains(where: { $0.id == id }) {
                    Text("Недоступен: \(id)").tag(Optional(id))
                }
                ForEach(columns) { item in Text("\(item.id)  \(item.name)").tag(Optional(item.id)) }
            }
        }
    }

    private func applyDesignDefaults(for method: WorkspaceAnalysisMethod) {
        switch method {
        case .responseSurface: responseSurfaceForm.applyDefaults(sheet)
        case .definitiveScreening: screeningForm.applyDefaults(sheet)
        case .factorialAnalysis: factorialAnalysisForm.applyDefaults(in: sheet)
        case .variabilityFactorialAnalysis: variabilityFactorialForm.applyDefaults(in: sheet, variability: true)
        case .factorialPlots:
            if let layout = sheet.factorialLayout, factorialPlotFactors.isEmpty {
                factorialPlotFactors = Set(layout.factors)
            }
        case .binaryFactorialAnalysis: binaryFactorialAnalysisForm.applyDefaults(in: sheet)
        case .binaryDefinitiveScreening: binaryScreeningForm.applyDefaults(in: sheet)
        default: break
        }
    }

    private var distributionPlotFields: some View {
        Group {
            DistributionPlotFields(settings: $distributionPlot.primary, columns: numeric)
            Toggle("Добавить второе распределение", isOn: $distributionPlot.compares)
            if distributionPlot.compares {
                Divider()
                DistributionPlotFields(settings: $distributionPlot.comparison, columns: numeric)
                Toggle("Показать на отдельных графиках", isOn: $distributionPlot.separates)
            }
        }
    }

    private func pairedScaleFields(_ input: Binding<PairedPlotInputs>) -> some View {
        Group {
            field("Ось X: минимум", text: Binding(get: { input.wrappedValue.xMinimum ?? "" }, set: { input.xMinimum.wrappedValue = $0 }), hint: "Автоматически")
            field("Ось X: максимум", text: Binding(get: { input.wrappedValue.xMaximum ?? "" }, set: { input.xMaximum.wrappedValue = $0 }), hint: "Автоматически")
            field("Ось Y: минимум", text: Binding(get: { input.wrappedValue.yMinimum ?? "" }, set: { input.yMinimum.wrappedValue = $0 }), hint: "Автоматически")
            field("Ось Y: максимум", text: Binding(get: { input.wrappedValue.yMaximum ?? "" }, set: { input.yMaximum.wrappedValue = $0 }), hint: "Автоматически")
            field("Основные деления X", text: Binding(get: { input.wrappedValue.xTicks ?? "" }, set: { input.xTicks.wrappedValue = $0 }), hint: "Значения, диапазон, C3 или 'Имя'")
            field("Основные деления Y", text: Binding(get: { input.wrappedValue.yTicks ?? "" }, set: { input.yTicks.wrappedValue = $0 }), hint: "Значения, диапазон, C3 или 'Имя'")
            field("Число основных делений X", text: Binding(get: { input.wrappedValue.xMajorTickCount ?? "" }, set: { input.xMajorTickCount.wrappedValue = $0 }), hint: "Автоматически")
            field("Число основных делений Y", text: Binding(get: { input.wrappedValue.yMajorTickCount ?? "" }, set: { input.yMajorTickCount.wrappedValue = $0 }), hint: "Автоматически")
            field("Дополнительных делений X", text: Binding(get: { input.wrappedValue.xMinorTickCount ?? "" }, set: { input.xMinorTickCount.wrappedValue = $0 }), hint: "Автоматически")
            field("Дополнительных делений Y", text: Binding(get: { input.wrappedValue.yMinorTickCount ?? "" }, set: { input.yMinorTickCount.wrappedValue = $0 }), hint: "Автоматически")
            field("Опорные линии X", text: Binding(get: { input.wrappedValue.xReferences ?? "" }, set: { input.xReferences.wrappedValue = $0 }), hint: "Значения, C3 или 'Имя столбца'")
            field("Опорные линии Y", text: Binding(get: { input.wrappedValue.yReferences ?? "" }, set: { input.yReferences.wrappedValue = $0 }), hint: "Значения, C3 или 'Имя столбца'")
            Toggle("Основная сетка X", isOn: Binding(get: { input.wrappedValue.xGrid ?? true }, set: { input.xGrid.wrappedValue = $0 }))
            Toggle("Основная сетка Y", isOn: Binding(get: { input.wrappedValue.yGrid ?? true }, set: { input.yGrid.wrappedValue = $0 }))
            Toggle("Дополнительная сетка X", isOn: Binding(get: { input.wrappedValue.xMinorGrid ?? false }, set: { input.xMinorGrid.wrappedValue = $0 }))
            Toggle("Дополнительная сетка Y", isOn: Binding(get: { input.wrappedValue.yMinorGrid ?? false }, set: { input.yMinorGrid.wrappedValue = $0 }))
            DisclosureGroup("Отображение нижней и левой шкал") {
                ForEach(0..<4) { index in
                    let name = ["Линия оси", "Основные отметки", "Подписи отметок", "Дополнительные отметки"][index]
                    Toggle(name + " X", isOn: lowDisplayBinding(input.xLowDisplay, index: index))
                    Toggle(name + " Y", isOn: lowDisplayBinding(input.yLowDisplay, index: index))
                }
            }
            DisclosureGroup("Отображение верхней и правой шкал") {
                ForEach(0..<4) { index in
                    let name = ["Линия оси", "Основные отметки", "Подписи отметок", "Дополнительные отметки"][index]
                    Toggle(name + " X", isOn: lowDisplayBinding(input.xHighDisplay, index: index, defaults: [true, false, false, false]))
                    Toggle(name + " Y", isOn: lowDisplayBinding(input.yHighDisplay, index: index, defaults: [true, false, false, false]))
                }
            }
        }
    }

    private var marginalPlotFields: some View {
        Group {
            columnPicker("Ось Y", selection: pairedPlotBinding.y, columns: inputColumns, emptyLabel: "Выберите столбец")
            columnPicker("Ось X", selection: pairedPlotBinding.x, columns: inputColumns, emptyLabel: "Выберите столбец")
            if method == .marginalPlot {
                Picker("Вид распределений", selection: pairedPlotBinding.style) {
                    ForEach(MarginalPlot.Style.allCases, id: \.self) { style in Text(style.title).tag(style) }
                }
                Picker("Распределения по", selection: pairedPlotBinding.margins) {
                    ForEach([MarginalPlot.Margins.both, .x, .y], id: \.self) { axes in Text(axes.title).tag(axes) }
                }
                DisclosureGroup("Символы точек") {
                    Picker("Форма символа", selection: Binding(get: { pairedPlot.symbolType ?? "" }, set: { pairedPlotBinding.symbolType.wrappedValue = $0 })) {
                        Text("По умолчанию").tag("")
                        ForEach(Array(["Круг", "Плюс", "Крест", "Звёздочка", "Точка", "Закрашенный круг", "Круг с точкой", "Круг с плюсом", "Круг с крестом", "Два круга", "Квадрат", "Закрашенный квадрат", "Квадрат с точкой", "Квадрат с крестом", "Ромб", "Закрашенный ромб", "Ромб с точкой", "Ромб с плюсом", "Треугольник вверх", "Закрашенный треугольник вверх", "Треугольник вверх с точкой", "Треугольник вправо", "Закрашенный треугольник вправо", "Треугольник вправо с точкой", "Треугольник влево", "Закрашенный треугольник влево", "Треугольник влево с точкой", "Треугольник вниз", "Закрашенный треугольник вниз", "Треугольник вниз с точкой"].enumerated()), id: \.offset) { index, name in
                            Text(name).tag(String(index + 1))
                        }
                    }
                    Picker("Цвет символа", selection: Binding(get: { pairedPlot.symbolColor ?? "" }, set: { pairedPlotBinding.symbolColor.wrappedValue = $0 })) {
                        Text("По умолчанию").tag("")
                        ForEach(Array(16...87) + Array(112...129), id: \.self) { code in
                            Label("Цвет \(code)", systemImage: "circle.fill").foregroundStyle(GraphSessionColor.color(code) ?? .primary).tag(String(code))
                        }
                    }
                    field("Размер символа", text: Binding(get: { pairedPlot.symbolSize ?? "" }, set: { pairedPlotBinding.symbolSize.wrappedValue = $0 }), hint: "По умолчанию")
                }
            }
            DisclosureGroup("Отбор строк") {
                Picker("Отбор строк", selection: Binding(get: { pairedPlot.excludeRowNumbers ?? false },
                                                            set: { pairedPlotBinding.excludeRowNumbers.wrappedValue = $0 })) {
                    Text("Включить указанные строки").tag(false)
                    Text("Исключить указанные строки").tag(true)
                }
                field("Номера строк", text: Binding(get: { pairedPlot.rowNumbers ?? "" },
                                                    set: { pairedPlotBinding.rowNumbers.wrappedValue = $0.isEmpty ? nil : $0 }),
                      hint: "Например, 1 3:5")
                field("Условие", text: Binding(get: { pairedPlot.rowCondition ?? "" },
                                                set: { pairedPlotBinding.rowCondition.wrappedValue = $0.isEmpty ? nil : $0 }),
                      hint: "Например, C1 > 10")
            }
            DisclosureGroup("Подписи") {
                if method == .marginalPlot && pairedPlot.style == .histogram {
                    Toggle("Подписывать частоты столбцов", isOn: Binding(get: { pairedPlot.histogramLabels ?? false },
                                                                         set: { pairedPlotBinding.histogramLabels.wrappedValue = $0 }))
                }
                field("Заголовок графика", text: Binding(get: { pairedPlot.title ?? "" }, set: { pairedPlotBinding.title.wrappedValue = $0 }), hint: "По умолчанию")
                field("Подзаголовок 1", text: Binding(get: { pairedPlot.subtitle1 ?? "" }, set: { pairedPlotBinding.subtitle1.wrappedValue = $0 }), hint: "Необязательно")
                field("Подзаголовок 2", text: Binding(get: { pairedPlot.subtitle2 ?? "" }, set: { pairedPlotBinding.subtitle2.wrappedValue = $0 }), hint: "Необязательно")
                field("Сноска 1", text: Binding(get: { pairedPlot.footnote1 ?? "" }, set: { pairedPlotBinding.footnote1.wrappedValue = $0 }), hint: "Необязательно")
                field("Сноска 2", text: Binding(get: { pairedPlot.footnote2 ?? "" }, set: { pairedPlotBinding.footnote2.wrappedValue = $0 }), hint: "Необязательно")
                field("Подпись оси X", text: Binding(get: { pairedPlot.xLabel ?? "" }, set: { pairedPlotBinding.xLabel.wrappedValue = $0 }), hint: "Имя столбца")
                field("Подпись оси Y", text: Binding(get: { pairedPlot.yLabel ?? "" }, set: { pairedPlotBinding.yLabel.wrappedValue = $0 }), hint: "Имя столбца")
            }
            DisclosureGroup("Шкала") { pairedScaleFields(pairedPlotBinding) }
            if method == .scatterPlot {
                Toggle("Линия регрессии", isOn: pairedPlotBinding.regression)
                DisclosureGroup("Группы") {
                    selectVariables("Столбцы группировки", in: pairedPlotBinding.groups,
                                    candidates: sheet.columns.filter { $0.id != pairedPlot.x && $0.id != pairedPlot.y })
                }
                DisclosureGroup("Символы точек") {
                    field("Формы символов (коды)", text: Binding(get: { pairedPlot.symbolType ?? "" }, set: { pairedPlotBinding.symbolType.wrappedValue = $0.isEmpty ? nil : $0 }), hint: "Например, 2 3 или C5")
                    field("Цвета символов (коды)", text: Binding(get: { pairedPlot.symbolColor ?? "" }, set: { pairedPlotBinding.symbolColor.wrappedValue = $0.isEmpty ? nil : $0 }), hint: "Например, 25 74 или C6")
                    field("Размеры символов", text: Binding(get: { pairedPlot.symbolSize ?? "" }, set: { pairedPlotBinding.symbolSize.wrappedValue = $0.isEmpty ? nil : $0 }), hint: "Например, 1 2 или C7")
                    Text("Одно значение применяется ко всем точкам; несколько — к строкам или группам по порядку.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            columnPicker("Столбец частот", selection: pairedPlotBinding.frequency, columns: numeric, emptyLabel: "Без частот")
            rememberedBrushPicker(pairedPlotBinding.brush)
        }
    }

    @ViewBuilder private var graphBrushPicker: some View {
        if hasBrushedRows || !graphBrushFilter.isEmpty {
            Picker("Строки графика", selection: $graphBrushFilter) {
                Text("Все строки").tag("")
                Text("Только выделенные").tag("INCLUDE")
                Text("Кроме выделенных").tag("EXCLUDE")
            }
            if !hasBrushedRows && !graphBrushFilter.isEmpty {
                Text("Выделение снято. Выделите строки или выберите все строки.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func rememberedBrushPicker(_ selection: Binding<ECDFBrush?>) -> some View {
        if hasBrushedRows || selection.wrappedValue != nil {
            Picker("Строки графика", selection: Binding(get: { selection.wrappedValue?.mode ?? "" }, set: { mode in
                if mode.isEmpty {
                    selection.wrappedValue = nil
                    clearStaleBrushError()
                }
                else {
                    let current = workspace.brushedRows(for: sheet)
                    if !current.isEmpty {
                        selection.wrappedValue = .init(mode: mode, revision: sheet.dataRevision, rows: current)
                        clearStaleBrushError()
                    }
                }
            })) {
                Text("Все строки").tag("")
                Text("Только выделенные").tag("INCLUDE")
                Text("Кроме выделенных").tag("EXCLUDE")
            }
            .onChange(of: brushedRows) { _, rows in
                error = Self.clearedBrushErrorAfterSelectionChange(error, brush: selection.wrappedValue, sheet: sheet, rows: rows)
            }
            if let brush = selection.wrappedValue, !brush.matches(sheet: sheet, rows: brushedRows) {
                Text(Self.staleBrushMessage)
                    .foregroundStyle(.secondary)
                if brush.matches(sheet: sheet, rows: brush.rows) {
                    Button("Восстановить сохранённое выделение") {
                        if Self.restoreSavedBrush(brush, projectID: projectID, sheetID: sheet.id, workspace: workspace) {
                            clearStaleBrushError()
                        }
                    }
                }
                if hasBrushedRows && ["INCLUDE", "EXCLUDE"].contains(brush.mode) {
                    Button("Использовать текущее выделение") {
                        let current = workspace.brushedRows(for: sheet)
                        if !current.isEmpty {
                            selection.wrappedValue = .init(mode: brush.mode, revision: sheet.dataRevision, rows: current)
                            clearStaleBrushError()
                        }
                    }
                }
            }
        }
    }

    private func clearStaleBrushError() {
        if error == Self.staleBrushMessage { error = nil }
    }

    static func restoreSavedBrush(_ brush: ECDFBrush, projectID: UUID, sheetID: Int, workspace: Workspace) -> Bool {
        guard workspace.projectID == projectID, let sheet = workspace.activeSheet, sheet.id == sheetID,
              brush.matches(sheet: sheet, rows: brush.rows) else { return false }
        workspace.brushRows(brush.rows, of: sheet, add: false)
        guard workspace.projectID == projectID, let current = workspace.activeSheet, current.id == sheetID else { return false }
        return brush.matches(sheet: current, rows: workspace.brushedRows(for: current))
    }

    static func clearedBrushErrorAfterSelectionChange(_ error: String?, brush: ECDFBrush?,
                                                      sheet: Worksheet, rows: IndexSet) -> String? {
        guard error == staleBrushMessage, let brush, brush.matches(sheet: sheet, rows: rows) else { return error }
        return nil
    }

    static func marginalRowCommands(_ input: String, exclude: Bool, hasBrush: Bool, condition: String? = nil) throws -> [String] {
        let rows = input.replacingOccurrences(of: ",", with: " ").trimmingCharacters(in: .whitespaces)
        let formula = (condition ?? "").trimmingCharacters(in: .whitespaces)
        guard !rows.isEmpty || !formula.isEmpty else { return [] }
        guard !hasBrush, rows.isEmpty || formula.isEmpty else {
            throw SigmaError.invalid("Выберите один способ отбора: номера строк, условие или выделение.")
        }
        let selection = exclude ? "EXCLUDE" : "INCLUDE"
        if !formula.isEmpty {
            guard !formula.unicodeScalars.contains(where: CharacterSet.newlines.contains) else {
                throw SigmaError.invalid("Условие должно занимать одну строку.")
            }
            return [selection, "WHERE \"" + formula.replacingOccurrences(of: "\"", with: "\"\"") + "\""]
        }
        guard rows.wholeMatch(of: #/[0-9]+(?::[0-9]+(?:/[0-9]+)?)?(?:[ \t]+[0-9]+(?::[0-9]+(?:/[0-9]+)?)?)*/#) != nil else {
            throw SigmaError.invalid("Введите номера или диапазоны строк, например 1 3:5.")
        }
        return [selection, "ROWS " + rows]
    }

    static func marginalLabelCommands(title: String?, x: String?, y: String?, subtitles: [String?] = [], footnotes: [String?] = []) throws -> [String] {
        let values = [("TITLE", title)] + subtitles.map { ("SUBTITLE", $0) } + footnotes.map { ("FOOTNOTE", $0) } + [("AXLABEL 1", x), ("AXLABEL 2", y)]
        return try values.compactMap { command, value in
            guard let value, !value.isEmpty else { return nil }
            guard !value.unicodeScalars.contains(where: CharacterSet.newlines.contains) else {
                throw SigmaError.invalid("Подписи графика должны занимать одну строку.")
            }
            return command + " \"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
    }

    static func ecdfAxisLabelCommands(axis: Int, text: String?, column: String?, sheet: Worksheet) throws -> [String] {
        guard let column else {
            return try marginalLabelCommands(title: nil, x: axis == 1 ? text : nil, y: axis == 2 ? text : nil)
        }
        guard (1...2).contains(axis), column.wholeMatch(of: #/C[1-9][0-9]*/#) != nil,
              sheet.columns.contains(where: { $0.id == column && $0.kind == .text }) else {
            throw SigmaError.invalid("Для подписи оси выберите доступный текстовый столбец.")
        }
        return ["AXLABEL \(axis) \(column)"]
    }

    static func marginalScaleCommands(_ values: [String?]) throws -> [String] {
        guard values.count == 4 else { throw SigmaError.invalid("Проверьте границы шкал.") }
        let parsed = try values.map { value -> Double? in
            let text = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            guard let number = Double(text), number.isFinite else { throw SigmaError.invalid("Введите числовую границу шкалы с точкой в качестве десятичного разделителя.") }
            return number
        }
        var commands: [String] = []
        for axis in 0...1 {
            let lower = parsed[axis * 2], upper = parsed[axis * 2 + 1]
            if let lower, let upper, lower >= upper { throw SigmaError.invalid("Минимум шкалы должен быть меньше максимума.") }
            if lower != nil || upper != nil {
                commands.append("SCALE \(axis + 1)")
                if let lower { commands.append("MIN \(lower)") }
                if let upper { commands.append("MAX \(upper)") }
            }
        }
        return commands
    }

    static func marginalTickCommands(_ inputs: [String?]) throws -> [String] {
        guard inputs.count == 2 else { throw SigmaError.invalid("Проверьте деления шкал.") }
        var commands: [String] = []
        for (index, input) in inputs.enumerated() {
            let tokens = (input ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
            if tokens.isEmpty { continue }
            let values = try ToleranceSampleSize.expandList(tokens) { value in
                guard let number = Double(value), number.isFinite else { throw SigmaError.invalid("Введите числовые деления шкалы.") }
                return number
            }
            guard values.count <= 2048 else { throw SigmaError.invalid("Слишком много делений шкалы.") }
            commands += ["SCALE \(index + 1)", "TICK " + values.map { String($0) }.joined(separator: " ")]
        }
        return commands
    }

    static func ecdfTickCommands(_ inputs: [String?]) throws -> [String] {
        guard inputs.count == 2 else { throw SigmaError.invalid("Проверьте деления шкал.") }
        var lines: [String] = []
        for (index, value) in inputs.enumerated() {
            let input = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let column = input.uppercased()
            if input.wholeMatch(of: #/'(?:[^'\r\n]|'')+'/#) != nil {
                lines += ["SCALE \(index + 1)", "TICK " + input]
            } else if column.wholeMatch(of: #/C[1-9][0-9]*/#) != nil {
                lines += ["SCALE \(index + 1)", "TICK " + column]
            } else {
                lines += try marginalTickCommands(index == 0 ? [input, nil] : [nil, input])
            }
        }
        return lines
    }

    static func pairedPlotOptionCommands(_ input: PairedPlotInputs) throws -> [String] {
        var lines = try marginalLabelCommands(title: input.title, x: input.xLabel, y: input.yLabel,
                                              subtitles: [input.subtitle1, input.subtitle2], footnotes: [input.footnote1, input.footnote2])
        lines += try marginalScaleCommands([input.xMinimum, input.xMaximum, input.yMinimum, input.yMaximum])
        lines += try marginalReferenceCommands([input.xReferences, input.yReferences])
        lines += try ecdfTickCommands([input.xTicks, input.yTicks])
        lines += try marginalMajorTickCommands([input.xMajorTickCount, input.yMajorTickCount], ticks: [input.xTicks, input.yTicks])
        lines += try marginalMajorGridCommands([input.xGrid ?? true, input.yGrid ?? true])
        lines += try marginalMinorTickCommands([input.xMinorTickCount, input.yMinorTickCount], grid: [input.xMinorGrid ?? false, input.yMinorGrid ?? false])
        lines += try marginalLowDisplayCommands([input.xLowDisplay ?? [true, true, true, false], input.yLowDisplay ?? [true, true, true, false]])
        lines += try marginalHighDisplayCommands([input.xHighDisplay ?? [true, false, false, false], input.yHighDisplay ?? [true, false, false, false]])
        return lines
    }

    static func marginalReferenceCommands(_ inputs: [String?]) throws -> [String] {
        guard inputs.count == 2 else { throw SigmaError.invalid("Проверьте опорные линии.") }
        var commands: [String] = []
        for (index, input) in inputs.enumerated() {
            let source = input ?? ""
            let invalid = SigmaError.invalid("Введите числа, номера C или имена столбцов в одинарных кавычках через пробел.")
            var tokens: [String] = []
            var cursor = source.startIndex
            for match in source.matches(of: #/'(?:[^'\r\n]|'')+'|[^\s]+/#) {
                let separator = source[cursor..<match.range.lowerBound]
                guard (tokens.isEmpty || !separator.isEmpty), separator.allSatisfy(\.isWhitespace) else { throw invalid }
                tokens.append(String(source[match.range]))
                cursor = match.range.upperBound
            }
            guard source[cursor...].allSatisfy(\.isWhitespace) else { throw invalid }
            if tokens.isEmpty { continue }
            guard tokens.count <= 2048 else { throw SigmaError.invalid("Слишком много опорных линий.") }
            let values = try tokens.map { token in
                if let value = Double(token), value.isFinite { return String(value) }
                if token.wholeMatch(of: #/'(?:[^'\r\n]|'')+'/#) != nil { return token }
                let column = token.uppercased()
                guard column.wholeMatch(of: #/C[1-9][0-9]*/#) != nil else { throw invalid }
                return column
            }
            commands.append("REFERENCE \(index + 1) " + values.joined(separator: " "))
        }
        return commands
    }

    static func marginalMajorTickCommands(_ inputs: [String?], ticks: [String?]) throws -> [String] {
        guard inputs.count == 2, ticks.count == 2 else { throw SigmaError.invalid("Проверьте основные деления шкал.") }
        var commands: [String] = []
        for (index, input) in inputs.enumerated() {
            let value = (input ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty { continue }
            guard (ticks[index] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw SigmaError.invalid("Укажите число основных делений или их положения, но не оба значения для одной оси.")
            }
            guard let count = Int(value), (2...2048).contains(count) else {
                throw SigmaError.invalid("Введите целое число основных делений от 2 до 2048.")
            }
            commands += ["SCALE \(index + 1)", "NMAJOR \(count)"]
        }
        return commands
    }

    static func marginalMajorGridCommands(_ enabled: [Bool]) throws -> [String] {
        guard enabled.count == 2 else { throw SigmaError.invalid("Проверьте основную сетку.") }
        return enabled.enumerated().compactMap { $0.element ? nil : "NOGRID \($0.offset + 1)" }
    }

    static func marginalMinorTickCommands(_ inputs: [String?], grid: [Bool]) throws -> [String] {
        guard inputs.count == 2, grid.count == 2 else { throw SigmaError.invalid("Проверьте дополнительные деления шкал.") }
        var commands: [String] = []
        for (index, input) in inputs.enumerated() {
            let value = (input ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty {
                guard let count = Int(value), count >= 0 else {
                    throw SigmaError.invalid("Введите неотрицательное целое число дополнительных делений.")
                }
                commands += ["SCALE \(index + 1)", "NMINOR \(count)"]
            }
            if grid[index] { commands.append("MGRID \(index + 1)") }
        }
        return commands
    }

    private func lowDisplayBinding(_ input: Binding<[Bool]?>, index: Int, defaults: [Bool] = [true, true, true, false]) -> Binding<Bool> {
        return Binding(get: {
            let values = input.wrappedValue ?? defaults
            return values.indices.contains(index) ? values[index] : defaults[index]
        }, set: { value in
            var values = input.wrappedValue ?? defaults
            if values.count != 4 { values = defaults }
            values[index] = value
            input.wrappedValue = values
        })
    }

    static func marginalLowDisplayCommands(_ inputs: [[Bool]]) throws -> [String] {
        guard inputs.count == 2, inputs.allSatisfy({ $0.count == 4 }) else {
            throw SigmaError.invalid("Проверьте отображение шкал.")
        }
        var commands: [String] = []
        for (index, values) in inputs.enumerated() where values != [true, true, true, false] {
            commands += ["SCALE \(index + 1)", "LDISPLAY " + values.map { $0 ? "1" : "0" }.joined(separator: " ")]
        }
        return commands
    }

    static func marginalHighDisplayCommands(_ inputs: [[Bool]]) throws -> [String] {
        guard inputs.count == 2, inputs.allSatisfy({ $0.count == 4 }) else {
            throw SigmaError.invalid("Проверьте отображение шкал.")
        }
        var commands: [String] = []
        for (index, values) in inputs.enumerated() where values != [true, false, false, false] {
            commands += ["SCALE \(index + 1)", "HDISPLAY " + values.map { $0 ? "1" : "0" }.joined(separator: " ")]
        }
        return commands
    }

    private var pieChartFields: some View {
        Group {
            columnPicker("Категории", selection: $pieChartForm.category, columns: sheet.columns, emptyLabel: "Выберите столбец")
            columnPicker("Значения", selection: $pieChartForm.summary, columns: sheet.columns.filter { $0.kind != .text },
                         emptyLabel: "Подсчитать строки")
            selectVariables("Панели по группам", in: $pieChartForm.groups, candidates: sheet.columns)
            if !pieChartForm.groups.isSubset(of: sheet.columns.map(\.id)) {
                Button("Убрать отсутствующие столбцы группировки") {
                    pieChartForm.groups.formIntersection(sheet.columns.map(\.id))
                }
            }
            columnPicker("Столбец частот", selection: $pieChartForm.frequency, columns: numeric, emptyLabel: "Без частот")
            PieChartOptionsFields(form: $pieChartForm)
        }
    }

    private var binnedScatterFields: some View {
        Group {
            Picker("Сопоставление осей", selection: $binned.allPairs) {
                Text("Заданные пары").tag(false)
                Text("Все сочетания X и Y").tag(true)
            }
            if binned.allPairs {
                selectVariables("Столбцы Y", in: $binned.y, candidates: numeric)
                selectVariables("Столбцы X", in: $binned.x, candidates: numeric)
            } else {
                ForEach($binned.pairs) { $pair in
                    columnPicker("Ось Y", selection: $pair.y, columns: numeric, emptyLabel: "Выберите столбец")
                    columnPicker("Ось X", selection: $pair.x, columns: numeric, emptyLabel: "Выберите столбец")
                    if binned.pairs.count > 1 {
                        Button("Удалить пару", systemImage: "minus.circle") {
                            binned.pairs.removeAll { $0.id == pair.id }
                        }.buttonStyle(.borderless)
                    }
                }
                Button("Добавить пару", systemImage: "plus.circle") { binned.pairs.append(.init()) }
                    .buttonStyle(.borderless)
            }
            columnPicker("Цвет ячейки", selection: $binned.mean, columns: numeric, emptyLabel: "По частоте")
            Picker("Цветовая шкала", selection: Binding(get: { BinnedScatterPlot.Gradient(rawValue: binned.gradient) ?? .diverging },
                                                        set: { binned.gradient = $0.rawValue })) {
                ForEach(BinnedScatterPlot.Gradient.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            if binned.gradient == BinnedScatterPlot.Gradient.diverging.rawValue { field("Центр шкалы", text: $binned.center, hint: "Автоматически") }
            DisclosureGroup("Группы") {
                selectVariables("Столбцы группировки", in: $binned.groups, candidates: sheet.columns)
                if binned.groups.count > 1 { Toggle("Группировать по каждому столбцу отдельно", isOn: $binned.independent) }
            }
            DisclosureGroup("Шкалы") {
                Toggle("Логарифмическая ось X", isOn: $binned.logX)
                Toggle("Логарифмическая ось Y", isOn: $binned.logY)
                Toggle("Общая ось X", isOn: $binned.sameX)
                Toggle("Общая ось Y", isOn: $binned.sameY)
                Toggle("Общая цветовая шкала", isOn: $binned.sameGradient)
            }
        }
    }

    private var bubbleFields: some View {
        let columns = sheet.columns.filter { $0.kind != .text }
        let scale = Binding<PairedPlotInputs>(get: { bubble.scale ?? .init() }, set: { bubble.scale = $0 })
        return Group {
            columnPicker("Ось Y", selection: $bubble.y, columns: columns, emptyLabel: "Выберите столбец")
            columnPicker("Ось X", selection: $bubble.x, columns: columns, emptyLabel: "Выберите столбец")
            columnPicker("Размер пузырька", selection: $bubble.size, columns: columns, emptyLabel: "Выберите столбец")
            DisclosureGroup("Группы и панели") {
                selectVariables("Цвет по группам", in: $bubble.groups, candidates: sheet.columns)
                selectVariables("Разделить по панелям", in: $bubble.panels, candidates: sheet.columns)
                if !bubble.groups.isEmpty { Toggle("Показывать легенду", isOn: $bubble.legend) }
            }
            DisclosureGroup("Размеры и шкалы") {
                Toggle("Использовать заданные размеры символов", isOn: $bubble.usesSymbolSizes)
                if !bubble.usesSymbolSizes {
                    field("Максимальный размер", text: $bubble.maximum, hint: "20")
                }
                Toggle("Логарифмическая ось X", isOn: $bubble.logX)
                Toggle("Логарифмическая ось Y", isOn: $bubble.logY)
                Toggle("Подписывать номера строк", isOn: $bubble.rowLabels)
            }
            DisclosureGroup("Шкала") { pairedScaleFields(scale) }
            DisclosureGroup("Подписи") {
                field("Заголовок графика", text: Binding(get: { bubble.title ?? "" }, set: { bubble.title = $0 }), hint: "По умолчанию")
                field("Подзаголовок", text: Binding(get: { bubble.subtitle ?? "" }, set: { bubble.subtitle = $0 }), hint: "Необязательно")
                field("Сноска", text: Binding(get: { bubble.footnote ?? "" }, set: { bubble.footnote = $0 }), hint: "Необязательно")
                field("Подпись оси X", text: Binding(get: { bubble.xLabel ?? "" }, set: { bubble.xLabel = $0 }), hint: "Имя столбца")
                field("Подпись оси Y", text: Binding(get: { bubble.yLabel ?? "" }, set: { bubble.yLabel = $0 }), hint: "Имя столбца")
            }
            rememberedBrushPicker($bubble.brush)
        }
    }

    private var linePlotFields: some View {
        Group {
            Picker("Данные графика", selection: $linePlot.layout) {
                ForEach(LinePlotForm.Layout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if linePlot.layout == .summary {
                Picker("Показатель", selection: $linePlot.statistic) {
                    ForEach(ColumnStatistic.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
                    Text("Процентиль").tag("PERCENTILE")
                    Text("Процент в диапазоне").tag("PBETWEEN")
                    Text("Процент выбранных значений").tag("PEQUAL")
                }
                if linePlot.statistic == "PERCENTILE" {
                    field("Процентиль", text: $linePlot.first, hint: "0–100")
                } else if linePlot.statistic == "PBETWEEN" {
                    field("Нижнее значение", text: $linePlot.first, hint: "")
                    field("Верхнее значение", text: $linePlot.second, hint: "")
                } else if linePlot.statistic == "PEQUAL" {
                    field("Значения", text: $linePlot.first, hint: "Через запятую")
                }
                columnPicker("Категории X", selection: $linePlot.x, columns: sheet.columns, emptyLabel: "Выберите столбец")
                columnPicker("Ряды по группам", selection: $linePlot.group, columns: sheet.columns, emptyLabel: "Без группировки")
            } else {
                columnPicker(linePlot.layout == .rows ? "Метки рядов" : "Метки X",
                             selection: $linePlot.x, columns: sheet.columns, emptyLabel: "По номеру строки")
            }
            selectVariables("Столбцы графика", in: $linePlot.responses, candidates: linePlot.candidates(in: sheet))
            Toggle("Показывать символы", isOn: $linePlot.symbols)
            DisclosureGroup("Группы и отображение") {
                columnPicker("Панели по столбцу", selection: $linePlot.panel, columns: sheet.columns, emptyLabel: "Без панелей")
                if linePlot.layout == .summary {
                    columnPicker("Частоты", selection: $linePlot.frequency, columns: numeric, emptyLabel: "Без частот")
                    if linePlot.responses.count > 1 { Toggle("Объединить показатели", isOn: $linePlot.overlay) }
                    Picker("Шкала Y", selection: $linePlot.percent) {
                        ForEach(LinePlotForm.Percent.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("Исключить пустые категории", isOn: $linePlot.omitEmpty)
                }
                Toggle("Соединять точки", isOn: $linePlot.connect)
                Toggle("Исключить пропуски в группах", isOn: $linePlot.omitMissing)
                Toggle("Показывать легенду", isOn: $linePlot.legend)
            }
        }
    }

    private var scatter3DFields: some View {
        let surface = method == .surfacePlot3D
        return Group {
            columnPicker("Ось X", selection: $threeDimensional.x, columns: numeric, emptyLabel: "Выберите X")
            columnPicker("Ось Y", selection: $threeDimensional.y, columns: numeric, emptyLabel: "Выберите Y")
            let responses = numeric.filter { $0.id != threeDimensional.x && $0.id != threeDimensional.y }
            selectVariables("Отклики Z", in: $threeDimensional.responses, candidates: responses)
            if surface {
                Picker("Тип графика", selection: $threeDimensional.wireframe) {
                    Text("Поверхность").tag(false)
                    Text("Каркас").tag(true)
                }
                DisclosureGroup("Сетка и освещение") {
                    field("Узлы X", text: $threeDimensional.meshX, hint: "Автоматически")
                    field("Узлы Y", text: $threeDimensional.meshY, hint: "Автоматически")
                    Picker("Интерполяция", selection: $threeDimensional.polynomial) {
                        Text("Метод расстояний").tag(false)
                        Text("Метод Акимы").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    if threeDimensional.polynomial {
                        field("За границей сетки", text: $threeDimensional.boundary, hint: "Минимальный Z")
                    } else {
                        field("Степень веса", text: $threeDimensional.power, hint: "2")
                        Toggle("Стандартизовать X и Y", isOn: $threeDimensional.standardize)
                    }
                    if !threeDimensional.wireframe { field("Яркость", text: $threeDimensional.brightness, hint: "0–100") }
                }
            }
            DisclosureGroup(surface ? "Отображение" : "Группы и отображение") {
                let groups = sheet.columns.filter {
                    $0.id != threeDimensional.x && $0.id != threeDimensional.y && !threeDimensional.responses.contains($0.id)
                }
                if !surface { selectVariables("Группировка (до 3 столбцов)", in: $threeDimensional.groups, candidates: groups) }
                Toggle("Показывать точки", isOn: surface ? $threeDimensional.surfaceSymbols : $threeDimensional.symbols)
                if surface ? threeDimensional.surfaceSymbols : threeDimensional.symbols {
                    DisclosureGroup("Символы точек") {
                        field("Формы символов (коды)", text: Binding(get: { threeDimensional.symbolTypes ?? "" }, set: { threeDimensional.symbolTypes = $0.isEmpty ? nil : $0 }), hint: surface ? "Например, 2" : "Например, 2 3 или C5")
                        field("Цвета символов (коды)", text: Binding(get: { threeDimensional.symbolColors ?? "" }, set: { threeDimensional.symbolColors = $0.isEmpty ? nil : $0 }), hint: surface ? "Например, 25" : "Например, 25 74 или C6")
                        field("Размер символов", text: Binding(get: { threeDimensional.symbolSize ?? "" }, set: { threeDimensional.symbolSize = $0.isEmpty ? nil : $0 }), hint: "По умолчанию")
                        Text("Одно значение применяется ко всем точкам.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Toggle("Показывать линии проекции", isOn: surface ? $threeDimensional.surfaceProjections : $threeDimensional.projections)
                if surface ? threeDimensional.surfaceProjections : threeDimensional.projections {
                    Picker("Плоскость проекции", selection: $threeDimensional.direction) {
                        Text("XY").tag(3)
                        Text("XZ").tag(2)
                        Text("YZ").tag(1)
                    }
                    field("База проекции", text: $threeDimensional.base, hint: "Нижняя граница шкалы")
                }
                Picker("Грани", selection: $threeDimensional.box) {
                    Text("Скрыть").tag(0)
                    Text("Задние").tag(1)
                    Text("Все").tag(2)
                }
                if !surface {
                    Toggle("Показывать легенду", isOn: $threeDimensional.legend)
                    Toggle("Исключить пропуски в группах", isOn: $threeDimensional.omitMissing)
                }
            }
        }
    }

    private var contourPlotFields: some View {
        Group {
            columnPicker("Ось X", selection: $contour.x, columns: numeric, emptyLabel: "Выберите X")
            columnPicker("Ось Y", selection: $contour.y, columns: numeric, emptyLabel: "Выберите Y")
            selectVariables("Отклики Z", in: $contour.responses,
                            candidates: numeric.filter { $0.id != contour.x && $0.id != contour.y })
            DisclosureGroup("Уровни и отображение") {
                field("Уровни Z", text: $contour.levels, hint: "Например, 0 2 4 6 8")
                if contour.levels.trimmingCharacters(in: .whitespaces).isEmpty {
                    field("Число уровней", text: $contour.levelCount, hint: "Автоматически")
                }
                Toggle("Закрашивать зоны", isOn: $contour.areas)
                Toggle("Показывать контурные линии", isOn: $contour.lines)
                Toggle("Показывать исходные точки", isOn: $contour.symbols)
                Toggle("Показывать шкалу уровней", isOn: $contour.legend)
            }
            DisclosureGroup("Нерегулярная сетка") {
                field("Узлы X", text: $contour.meshX, hint: "15")
                field("Узлы Y", text: $contour.meshY, hint: "15")
                Picker("Интерполяция", selection: $contour.polynomial) {
                    Text("Метод расстояний").tag(false)
                    Text("Метод Акимы").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if contour.polynomial {
                    field("За границей сетки", text: $contour.boundary, hint: "Минимальный Z")
                } else {
                    field("Степень веса", text: $contour.power, hint: "2")
                    Toggle("Стандартизовать X и Y", isOn: $contour.standardize)
                }
            }
        }
    }

    private var areaGraphFields: some View {
        let columns = inputColumns
        let selected = Binding(get: { Set(areaGraph.series) }, set: { (ids: Set<String>) in
            areaGraph.series.removeAll { !ids.contains($0) }
            let previous = Set(areaGraph.series)
            areaGraph.series += columns.map(\.id).filter { ids.contains($0) && !previous.contains($0) }
        })
        return Group {
            selectVariables("Ряды", in: selected, candidates: columns)
            if areaGraph.series.count > 1 {
                Toggle("Сортировать слои по вариации", isOn: $areaGraph.options.orderByVariation)
                if !areaGraph.options.orderByVariation {
                    Text("Сверху вниз · " + areaGraph.series.compactMap { id in columns.first { $0.id == id }?.name }.joined(separator: " → "))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            TimeSeriesAxisFields(sheet: sheet, form: $areaGraph.axis)
            DisclosureGroup("Группы и шкала Y") {
                selectVariables("Разделить по группам", in: $areaGraph.panels, candidates: sheet.columns)
                if !areaGraph.panels.isEmpty { Toggle("Отдельные графики", isOn: $areaGraph.options.separatePanels) }
                Toggle("Показывать легенду", isOn: $areaGraph.legend)
                field("Нижняя граница Y", text: $areaGraph.lower, hint: "Автоматически")
                field("Верхняя граница Y", text: $areaGraph.upper, hint: "Автоматически")
            }
        }
    }

    private var parallelCoordinatesFields: some View {
        let axes = Binding(get: { Set(parallelForm.axes) }, set: { (selected: Set<String>) in
            parallelForm.axes.removeAll { !selected.contains($0) }
            parallelForm.axes += numeric.map(\.id).filter { selected.contains($0) && !parallelForm.axes.contains($0) }
        })
        let categories = sheet.columns.filter { $0.kind != .dateSerial }
        return Group {
            selectVariables("Переменные", in: axes, candidates: numeric)
            if !Set(parallelForm.axes).isSubset(of: numeric.map(\.id)) {
                Button("Убрать недоступные оси") {
                    let allowed = Set(numeric.map(\.id))
                    parallelForm.axes.removeAll { !allowed.contains($0) }
                }
            }
            if parallelForm.axes.count > 1 {
                Text("Оси · " + parallelForm.axes.compactMap { id in numeric.first { $0.id == id }?.name }.joined(separator: " → "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            columnPicker("Цвет по группам", selection: $parallelForm.group, columns: categories, emptyLabel: "Без группировки")
            if parallelForm.group != nil { Toggle("Показывать средние групп", isOn: $parallelForm.mean) }
            if parallelForm.group == nil || !parallelForm.mean {
                columnPicker("Подписи строк", selection: $parallelForm.labels, columns: categories, emptyLabel: "По номеру строки")
            }
            Picker("Шкала Y", selection: $parallelForm.scale) {
                ForEach(ParallelCoordinates.Scale.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            if parallelForm.scale != .minmax { Toggle("Сортировать оси по вариации", isOn: $parallelForm.sort) }
            DisclosureGroup("Отдельные графики") {
                selectVariables("Панели по группам", in: $parallelForm.panels, candidates: categories)
                if !parallelForm.panels.isSubset(of: categories.map(\.id)) {
                    Button("Убрать недоступные столбцы панелей") {
                        parallelForm.panels.formIntersection(categories.map(\.id))
                    }
                }
                if parallelForm.panels.count > 1 {
                    Toggle("По каждому столбцу отдельно", isOn: $parallelForm.independent)
                }
            }
        }
    }

    private var correlogramFields: some View {
        Group {
            selectVariables("Числовые столбцы", in: $correlogramInputs, candidates: numeric)
            Picker("Цветовая шкала", selection: $correlogramGradient) {
                Text("Автоматически").tag(GraphColorGradient?.none)
                ForEach(GraphColorGradient.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
            }
            Toggle("Показывать коэффициенты", isOn: $correlogramShowsValues)
            DisclosureGroup("Группы") {
                selectVariables("Столбцы группировки", in: $correlogramGroups,
                                candidates: sheet.columns.filter { $0.kind != .dateSerial })
                if correlogramGroups.count > 1 {
                    Toggle("Группировать по каждому столбцу отдельно", isOn: $correlogramIndependent)
                }
            }
        }
    }

    @ViewBuilder private var primaryInputFields: some View {
        if method.isRareEventChart { rareEventInput }
        if method == .oneZ {
            oneZFields
        } else if method == .twoPoissonRates {
            twoPoissonRateFields
        } else if method == .onePoissonRate {
            onePoissonRateFields
        } else if method == .oneVariance {
            oneVarianceFields
        } else if method == .twoVariances {
            twoVariancesFields
        } else if method == .equalVariances {
            equalVariancesFields
        } else if method == .transpose {
            selectVariables("Исходные столбцы", in: $transposeInputs, candidates: sheet.columns)
            columnPicker("Имена новых столбцов из", selection: $transposeNames, columns: sheet.columns, emptyLabel: "Номера строк")
            Picker("Назначение", selection: $transposeAppend) {
                Text("Новый лист").tag(false)
                Text("После последнего столбца").tag(true)
            }
        } else if method == .empiricalCDF {
            ecdfFields
        } else if method == .probabilityPlot {
            selectVariables("Измерения", in: $probabilityPlot.inputs, candidates: numeric)
            selectVariables("Столбцы группировки", in: $probabilityPlot.groups,
                            candidates: sheet.columns.filter { !probabilityPlot.inputs.contains($0.id) })
            DisclosureGroup("Частоты") {
                columnPicker("Общий столбец частот", selection: $probabilityPlot.frequency, columns: numeric,
                             emptyLabel: "Без общего столбца")
                if probabilityPlot.frequency == nil, probabilityPlot.inputs.count > 1 {
                    ForEach(numeric.filter { probabilityPlot.inputs.contains($0.id) }) { column in
                        columnPicker("Частоты · " + column.name, selection: Binding(
                            get: { probabilityPlot.frequencies[column.id] },
                            set: { probabilityPlot.frequencies[column.id] = $0 }
                        ), columns: numeric, emptyLabel: "Без частот")
                    }
                }
            }
            Picker("Распределение", selection: $probabilityPlot.distribution) {
                ForEach(GroupedProbabilityPlot.Distribution.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            DisclosureGroup("Исторические параметры") {
                ForEach(probabilityPlot.distribution.parameterHeaders, id: \.self) { parameter in
                    let key = probabilityPlot.distribution.rawValue + " " + parameter
                    field(parameter, text: Binding(get: { probabilityPlot.historical[key, default: ""] },
                        set: { probabilityPlot.historical[key] = $0 }), hint: "Оценить по данным")
                }
            }
            Picker("Шкала Y", selection: $probabilityPlot.scale) {
                ForEach(NormalityTest.Scale.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Picker("Позиции точек", selection: probabilityPosition) {
                ForEach(ReliabilityDistributionID.Position.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if probabilityPlot.distribution.hasThreshold {
                Toggle("Вычитать порог на шкале X", isOn: $probabilityPlot.adjustsThreshold)
            }
            if probabilityPlot.inputs.count > 1 { Toggle("Совместить измерения", isOn: $probabilityPlot.overlay) }
            Toggle("Доверительные границы 95%", isOn: $probabilityPlot.intervals)
            distributionRowFields(rows: $probabilityPlot.rowNumbers, condition: $probabilityPlot.rowCondition, exclude: $probabilityPlot.excludeRows)
            rememberedBrushPicker($probabilityPlot.brush)
        } else if method == .distributionPlot {
            distributionPlotFields
        } else if method == .marginalPlot || method == .scatterPlot {
            marginalPlotFields
        } else if method == .binnedScatterPlot {
            binnedScatterFields
        } else if method == .bubblePlot {
            bubbleFields
        } else if method == .linePlot {
            linePlotFields
        } else if method == .areaGraph {
            areaGraphFields
        } else if method == .scatter3D || method == .surfacePlot3D {
            scatter3DFields
        } else if method == .contourPlot {
            contourPlotFields
        } else if method == .parallelCoordinates {
            parallelCoordinatesFields
        } else if method == .correlogram {
            correlogramFields
        } else if method == .pieChart {
            pieChartFields
        } else if method == .matrixPlot {
            Picker("Оси", selection: $separateMatrixAxes) {
                Text("Один список").tag(false)
                Text("Отдельные X и Y").tag(true)
            }
            selectVariables(separateMatrixAxes ? "Переменные Y" : "Переменные", in: $matrixRows, candidates: numeric)
            if separateMatrixAxes {
                selectVariables("Переменные X", in: $matrixColumns, candidates: numeric)
            } else {
                Picker("Вид матрицы", selection: $matrixLayout) {
                    Text("Полная").tag("FULL")
                    Text("Нижняя").tag("LL")
                    Text("Верхняя").tag("UR")
                }
                Toggle("Подписи по краям", isOn: $matrixBoundaryLabels)
            }
        } else if method == .correlation {
            selectVariables("Переменные", in: $correlationInputs, candidates: numeric)
            Picker("Коэффициент", selection: $useSpearman) {
                Text("Пирсона").tag(false)
                Text("Спирмена").tag(true)
            }
            field("Уровень доверия, %", text: $correlationConfidence, hint: "95")
            if numeric.lazy.filter({ correlationInputs.contains($0.id) }).prefix(21).count <= 20 {
                Picker("Матрица диаграмм", selection: $correlationPlotLayout) {
                    Text("Нижняя").tag("LL")
                    Text("Верхняя").tag("UR")
                    Text("Полная").tag("FULL")
                    Text("Скрыть").tag("")
                }
                if !correlationPlotLayout.isEmpty {
                    Picker("Подписи диаграмм", selection: $correlationPlotAnnotation) {
                        Text("Корреляция и интервал").tag("RCIS")
                        Text("Корреляция и p-value").tag("RPVALUES")
                        Text("Корреляция").tag("R")
                        Text("Скрыть").tag("NOSTATS")
                    }
                }
            }
        } else if method == .covariance {
            selectVariables("Переменные", in: $covarianceInputs, candidates: numeric)
            Toggle("Сохранить матрицу на лист", isOn: $storeCovariance)
        } else if method == .tally {
            selectVariables("Переменные", in: $tallyInputs, candidates: sheet.columns)
            Toggle("Частоты", isOn: $tallyCounts)
            Toggle("Проценты", isOn: $tallyPercents)
            Toggle("Накопленные частоты", isOn: $tallyCumCounts)
            Toggle("Накопленные проценты", isOn: $tallyCumPercents)
        } else if method == .stem {
            selectVariables("Измерения", in: $stem.responses, candidates: inputColumns)
            columnPicker("По группам", selection: $stem.by, columns: inputColumns, emptyLabel: "Без группировки")
            if stem.by == nil { Toggle("Вынести выбросы в строки LO и HI", isOn: $stem.trim) }
            field("Шаг между строками", text: $stem.increment, hint: "Автоматически")
        } else if method == .normality {
            normalityFields
        } else if method == .outlierTest {
            outlierFields
        } else if method == .oneProportion {
            oneProportionFields
        } else if method == .twoProportions {
            proportionFields
        } else if method == .crossTabulation {
            Picker("Исходные данные", selection: $crossTabSummarized) {
                Text("Столбцы наблюдений").tag(false)
                Text("Сводная таблица частот").tag(true)
            }
            if crossTabSummarized {
                selectVariables("Столбцы частот", in: $crossTabCounts, candidates: numeric)
                columnPicker("Метки строк", selection: $crossTabLabels,
                             columns: sheet.columns.filter { $0.kind == .text }, emptyLabel: "Номера строк")
            } else {
                columnPicker("Категории строк", selection: $crossTabRow, columns: sheet.columns)
                columnPicker("Категории столбцов", selection: $crossTabColumn, columns: sheet.columns)
                columnPicker("Частоты", selection: $crossTabFrequency, columns: numeric, emptyLabel: "По одному наблюдению")
            }
            Toggle("Ожидаемые частоты", isOn: $crossTabExpected)
            Toggle("Вклады ячеек в χ²", isOn: $crossTabContributions)
            Picker("Остатки", selection: $crossTabResidual) {
                Text("Скрыть").tag("")
                Text("Обычные").tag("RESIDUALS")
                Text("Стандартизованные").tag("SRESIDUALS")
                Text("Скорректированные").tag("ARESIDUALS")
            }
        } else if method.usesBinaryResponse {
            logisticResponseFields
        } else if usesSummaryChartFields {
            summaryChartFields
        } else if method == .oneWay {
            oneWayFields
        } else if method == .fullyNested {
            fullyNestedFields
        } else if method == .principalComponents {
            pcaFields
        } else if method == .factorAnalysis {
            factorFields
        } else if method == .multipleCorrespondence {
            MultipleCorrespondenceFields(sheet: sheet, form: $multipleCorrespondenceForm)
        } else if method == .correspondence {
            CorrespondenceFields(sheet: sheet, form: $correspondenceForm)
        } else if method == .itemAnalysis {
            itemAnalysisFields
        } else if method == .nonparametricCapability {
            nonparametricCapabilityFields
        } else if method == .attributeGage {
            AttributeGageFields(form: $attributeGageForm, columns: sheet.columns)
        } else if method == .attributeAgreement {
            AttributeAgreementFields(form: $attributeAgreementForm, columns: sheet.columns)
        } else if method.isFactorial {
            factorialFields
        } else if let study = method.worksheetStudy {
            GageWorksheetFields(form: study == .measurement ? $gageWorksheetForm : $attributeWorksheetForm,
                                study: study, columns: sheet.columns)
        } else if method.isGageStudy {
            gageStudyFields
        } else if method == .automatedCapability {
            subgroupFields(input: $automatedCapabilityForm.input, size: $automatedCapabilityForm.size,
                           identifier: $automatedCapabilityForm.identifier, columns: $automatedCapabilityForm.columns)
            AutomatedCapabilityFields(form: $automatedCapabilityForm)
        } else if method == .normalTolerance || method == .nonnormalTolerance {
            toleranceFields(nonnormal: method == .nonnormalTolerance)
        } else if method == .variableAcceptanceSampling {
            variableAcceptanceFields
        } else if method == .acceptanceDecision {
            acceptanceDecisionFields
        } else if method == .acceptanceSampling {
            acceptanceSamplingFields
        } else if method == .acceleratedTestPlan {
            acceleratedTestPlanFields
        } else if method == .estimationTestPlan {
            estimationTestPlanFields
        } else if method == .demonstrationTestPlan {
            demonstrationTestPlanFields
        } else if method == .toleranceSampleSize {
            toleranceSampleSizeFields
        } else if let power = method.powerMethod {
            TestPowerFields(method: power, form: $testPowerForm)
        } else if [.reliabilityLifeTest, .intervalLifeTest, .reliabilityDistributionOverview, .warrantyPrediction, .repairableGrowth, .parametricGrowth, .probit, .lifeRegression, .acceleratedLife, .coxRegression,
                   .intervalDistributionID, .intervalDistributionOverview, .reliabilityDistributionID].contains(method) {
            reliabilityDataFields
        } else if method == .distributionIdentification {
            subgroupFields(input: $distributionForm.input, size: $distributionForm.size,
                           identifier: $distributionForm.identifier, columns: $distributionForm.columns)
            DistributionIdentificationFields(form: $distributionForm)
        } else if method == .johnson {
            Picker("Данные", selection: $johnsonRows) {
                Text("Один столбец").tag(false)
                Text("Подгруппы по строкам").tag(true)
            }
            if johnsonRows { selectVariables("Столбцы измерений", in: $johnsonInputs) }
            else { columnPicker("Столбец измерений", selection: $firstID, columns: numeric) }
            field("Порог p", text: $johnsonCriterion, hint: "0,10")
        } else if method.isMultipleCapability {
            Picker("Разбить данные", selection: $multipleCapabilityForm.byGroup) {
                Text("По столбцам").tag(false)
                Text("По группам").tag(true)
            }
            if multipleCapabilityForm.byGroup {
                columnPicker("Измерения", selection: $firstID, columns: numeric)
                selectVariables("Метки групп", in: $multipleCapabilityForm.groups,
                                candidates: sheet.columns.filter { $0.id != firstID })
            } else {
                selectVariables("Измерения", in: $multipleCapabilityForm.measurements)
            }
            MultipleCapabilityFields(form: $multipleCapabilityForm, nonnormal: method == .multipleNonnormalCapability)
        } else if method == .capability {
            capabilityFields(form: $normalCapabilityForm, betweenWithin: false)
        } else if method == .betweenWithinCapability {
            capabilityFields(form: $betweenWithinForm, betweenWithin: true)
        } else if method == .betweenWithinSixpack {
            capabilityFields(form: $sixpackForm, betweenWithin: true, sixpack: true)
        } else if method == .normalSixpack {
            capabilityFields(form: $normalSixpackForm, betweenWithin: false, sixpack: true)
        } else if method == .nonnormalSixpack {
            subgroupFields(input: $nonnormalSixpackForm.input, size: $nonnormalSixpackForm.size,
                           identifier: $nonnormalSixpackForm.identifier, columns: $nonnormalSixpackForm.columns)
            NonnormalCapabilityFields(form: $nonnormalSixpackForm, sixpack: true)
        } else if method == .nonnormalCapability {
            Picker("Данные", selection: $nonnormalPooled) {
                Text("Один столбец").tag(false)
                Text("Несколько столбцов").tag(true)
            }
            if nonnormalPooled { selectVariables("Столбцы измерений", in: $nonnormalColumns) }
            else { columnPicker("Столбец измерений", selection: $firstID, columns: numeric) }
            NonnormalCapabilityFields(form: $nonnormalForm)
        } else if method == .discriminant {
            discriminantFields
        } else if method.isSeriesPreparation {
            seriesPreparationFields
        } else if let series = method.seriesMethod {
            columnPicker(series == .cross ? "Первый ряд" : "Ряд", selection: $firstID, columns: numeric)
            if series == .cross { columnPicker("Второй ряд", selection: $secondID, columns: otherNumeric) }
            field("Число лагов", text: $seriesLags, hint: "Авто")
            field("Заголовок графика", text: $seriesTitle, hint: "По умолчанию")
        } else if method == .kMeans {
            kMeansFields
        } else if let mode = method.clusterMode {
            clusterFields(mode)
        } else {
            defaultInputFields
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Анализ")
                    .font(.system(size: 18, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Label(sheet.name, systemImage: "tablecells")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(17)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    methodPicker
                    if method.isTest {
                        Picker("Входные данные", selection: $tSampleLayout) {
                            Text(method == .one ? "Один или несколько столбцов" : "Два столбца").tag(TwoSampleInputs.Layout.separate)
                            if method == .independent {
                                Text("Один столбец и группы").tag(TwoSampleInputs.Layout.stacked)
                            }
                            Text("Сводные данные").tag(TwoSampleInputs.Layout.summary)
                        }
                    }
                    if usesTSummary {
                        tSummaryFields($firstTSummary, title: method == .paired ? "Парные разности" : (method == .one ? "Выборка" : "Первая выборка"))
                        if method == .independent { tSummaryFields($secondTSummary, title: "Вторая выборка") }
                    } else if method == .one {
                        selectVariables("Выборки", in: $oneSampleColumns)
                    } else {
                        primaryInputFields
                        if method == .paired || method == .mannWhitney || (method == .independent && !useGroups) {
                            columnPicker("Второй столбец", selection: $secondID, columns: otherNumeric)
                        }
                    }
                    if method == .kruskalWallis || method == .moodMedian {
                        columnPicker("Столбец групп", selection: $labelID, columns: labels)
                    }
                    if method == .friedman {
                        columnPicker("Воздействие", selection: $labelID, columns: labels)
                        columnPicker("Блок", selection: $friedmanBlockID, columns: friedmanBlocks)
                    }
                    if method.isOneSampleNonparametric {
                        oneSampleNonparametricFields
                    }
                    if method.pairwise != nil { pairwiseFields }
                    if useGroups {
                        columnPicker("Столбец групп", selection: $labelID, columns: labels)
                        groupPicker("Первая группа", selection: $groupA)
                        groupPicker("Вторая группа", selection: $groupB)
                    }
                    if method == .independent { Toggle("Равные дисперсии", isOn: $equalVariance) }
                    if method == .one { Toggle("Проверять гипотезу", isOn: $testOneSampleMean) }
                    if method.isTest && testsMean {
                        field(method == .one ? "Среднее при H₀" : "Разность при H₀", text: $null, hint: "0")
                    }
                    if method.isTest || method == .mannWhitney || (method.isMedianTest && !medianInterval) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Альтернатива").font(.callout)
                            Picker("Альтернатива", selection: $alternative) {
                                Text("Двусторонняя (≠)").tag(Alternative.twoSided)
                                Text("Меньше (<)").tag(Alternative.less)
                                Text("Больше (>)").tag(Alternative.greater)
                            }
                            .labelsHidden()
                        }
                        if !method.isMedianTest {
                            field("Уровень доверия, %", text: method == .mannWhitney ? $rankConfidence : $confidence, hint: "95")
                        }
                    }
                    if method.isTest && !usesTSummary {
                        GroupBox("Графики") {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(TTestPlots.Kind.allCases.filter { method != .independent || $0 != .histogram }, id: \.self) { kind in
                                    Toggle(kind.title, isOn: Binding(
                                        get: { tTestGraphKinds.contains(kind) },
                                        set: { if $0 { tTestGraphKinds.insert(kind) } else { tTestGraphKinds.remove(kind) } }
                                    ))
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    if method == .binaryLine { fittedLineFields }
                    else if method == .continuousLine { continuousLineFields }
                    else if method == .bestSubsets { bestSubsetsFields }
                    else if method.usesModelInputs { regressionFields }
                    if method == .mixedEffects { mixedFields }
                    if method.isMeasurementChart { chartFields }
                    if method.usesAttributeInputs { attributeFields }
                    if method.isRareEventChart { rareEventOptions }
                    if let error {
                        Label(error, systemImage: "exclamationmark.circle")
                            .font(.callout)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if method.worksheetStudy == nil && !allowsNoInputColumn && inputColumns.isEmpty && !(method.clusterMode != nil && clusterFromMatrix) {
                        Text(usesDateInput ? "Для расчёта нужен столбец даты или времени." : "Для расчёта нужен числовой столбец.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(17)
                .disabled(analysisTask != nil)
            }
            Divider()
            Button(action: run) {
                if analysisTask == nil {
                    Label(method.createsWorksheet ? "Создать лист" : "Выполнить",
                          systemImage: method.worksheetStudy == nil ? "play.fill" : "tablecells.badge.plus")
                        .frame(maxWidth: .infinity)
                } else {
                    Label("Отменить расчёт", systemImage: "xmark").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!method.createsWorksheet && !allowsNoInputColumn && inputColumns.isEmpty && analysisTask == nil && !(method.clusterMode != nil && activeClusterMatrix != nil && clusterFromMatrix))
            .padding(16)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            updateColumns()
            applyDesignDefaults(for: method)
        }
        .rememberDialog("analysis-histogram", workspace: workspace, form: $histogram) { form, sheet in
            form.sanitize(for: sheet)
        }
        .rememberDialog("analysis-probability", workspace: workspace, form: rememberedProbabilityPlot) { form, sheet in
            form.sanitize(for: sheet)
        }
        .rememberDialog("analysis-marginal", workspace: workspace, form: $marginalPlotSettings) { form, sheet in
            form.sanitize(for: sheet)
        }
        .rememberDialog("analysis-scatter", workspace: workspace, form: $scatterPlotSettings) { form, sheet in
            form.sanitize(for: sheet)
        }
        .rememberDialog("analysis-binned", workspace: workspace, form: $binned) { form, sheet in
            form.sanitize(for: sheet)
        }
        .rememberDialog("analysis-bubble", workspace: workspace, form: $bubble) { form, sheet in
            form.sanitize(for: sheet)
        }
        .rememberDialog("analysis-dotplot", workspace: workspace, form: $dotPlot) { form, sheet in
            form.sanitize(for: sheet)
        }
        .rememberDialog("analysis-stem", workspace: workspace, form: $stem) { form, sheet in
            form.sanitize(for: sheet)
        }
        .rememberDialog("analysis-ecdf", workspace: workspace, form: $ecdf) { form, sheet in
            form.sanitize(for: sheet)
        }
        .rememberDialog("analysis-distribution-plot", workspace: workspace, form: $distributionPlot) { form, sheet in
            form.sanitize(for: sheet)
        }
        .rememberDialog("analysis-3d", workspace: workspace, form: $threeDimensional) { form, sheet in
            form.sanitize(for: sheet)
        }
        .rememberDialog("analysis-contour", workspace: workspace, form: $contour) { form, sheet in
            form.sanitize(for: sheet)
        }
        .rememberDialog("analysis-parallel", workspace: workspace, form: $parallelForm) { form, sheet in
            form.sanitize(for: sheet)
        }
        .rememberDialog("analysis-timeseries", workspace: workspace, form: $timeSeriesPlotForm) { form, sheet in
            form.sanitize(for: sheet)
        }
        .rememberDialog("analysis-area", workspace: workspace, form: $areaGraph) { form, sheet in
            form.sanitize(for: sheet)
        }
        .onChange(of: analysisRequest, initial: true) { _, requested in
            guard let requested, requested.sheetID == sheet.id else { return }
            method = requested.method
            analysisRequest = nil
        }
        .onDisappear { analysisTask?.cancel() }
        .onChange(of: sheet.dataRevision) { _, _ in updateColumns() }
        .onChange(of: firstID) { _, _ in logisticEvent = nil; updateColumns() }
        .onChange(of: labelID) { _, _ in updateGroups() }
        .onChange(of: method) { _, value in
            if value != .independent && tSampleLayout == .stacked { tSampleLayout = .separate }
            if value != .individualsOnly && individualEstimator == "SRMSSD" { individualEstimator = "AMR" }
            error = nil
            updateColumns()
            if value == .one, oneSampleColumns.isEmpty, let firstID { oneSampleColumns.insert(firstID) }
            if value == .outlierTest, outlierColumns.isEmpty, let firstID { outlierColumns.insert(firstID) }
            applyDesignDefaults(for: value)
            if value == .fullyNested, nestedResponses.isEmpty,
               let first = numeric.first(where: { !orderedNestedFactors.contains($0.id) }) {
                nestedResponses.insert(first.id)
            }
        }
        .onChange(of: nestedResponses) { _, _ in updateNestedCandidate() }
        .onChange(of: regressionTerms) { _, _ in updateModelTerms() }
        .onChange(of: categoricalTerms) { _, _ in updateModelTerms() }
        .onChange(of: mixedRoles) { _, _ in
            mixedParents = mixedParents.filter { id, parent in
                mixedRoles[id] == .random && (mixedRoles[parent] == .random || mixedRoles[parent] == .fixed)
            }
            if method == .mixedEffects { updateModelTerms() }
        }
        .onChange(of: nestedChildID) { _, _ in updateNestingSelection() }
        .onChange(of: usesDateInput) { _, _ in updateColumns() }
        .onChange(of: logisticGrouped) { _, _ in updateColumns() }
        .onChange(of: logisticTrialsID) { _, _ in updateLogisticInputs() }
        .onChange(of: logisticFrequencyID) { _, _ in updateLogisticInputs() }
        .onChange(of: poissonFrequencyID) { _, id in
            if method == .poisson, id != nil, regressionWeightID == id { regressionWeightID = nil }
            updateModelTerms()
        }
        .onChange(of: regressionWeightID) { _, _ in
            if method == .poisson { updateModelTerms() }
        }
    }

    private var inputLabel: String {
        if method == .pairSlopes { return "Отклик Y" }
        if method == .pairDifferences { return "Уменьшаемое" }
        if method == .paired || method == .mannWhitney { return "Первый столбец" }
        if method.usesModelInputs || method == .continuousLine || method == .bestSubsets || method == .mixedEffects || method.isRankTest { return "Отклик" }
        if method.usesAttributeInputs { return method.usesBinomialInputs ? "Число дефектных изделий" : "Число дефектов" }
        if method.isRareEventChart {
            if !usesDateInput { return method == .g ? "Столбец возможностей" : "Столбец интервалов" }
            return method == .t && timeInput == .elapsedTime ? "Продолжительность" : "Дата события"
        }
        return "Столбец данных"
    }

    private var pairwiseFields: some View {
        Group {
            if method != .pairAverages {
                columnPicker(method == .pairSlopes ? "Предиктор X" : "Вычитаемое",
                             selection: $pairSecondID, columns: numeric)
            }
            Picker("Сохранить в", selection: $pairDestination) {
                ForEach(PairwiseDestination.allCases, id: \.self) { destination in
                    Text(destination.rawValue).tag(destination)
                }
            }
            .accessibilityLabel("Сохранить в")
            Toggle("Добавить номера исходных строк", isOn: $pairIncludeRows)
            if pairDestination == .replace {
                destinationPicker("Столбец результата", selection: $pairOutputID)
                if pairIncludeRows {
                    destinationPicker("Столбец для i", selection: $pairRowIID)
                    destinationPicker("Столбец для j", selection: $pairRowJID)
                }
            }
        }
    }

    private func destinationPicker(_ title: String, selection: Binding<String?>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.callout)
            Picker(title, selection: selection) {
                Text("Выберите столбец").tag(String?.none)
                ForEach(sheet.columns) { column in
                    Text("\(column.id)  \(column.name)").tag(Optional(column.id))
                }
            }
            .labelsHidden()
        }
    }

    @ViewBuilder
    private var oneSampleNonparametricFields: some View {
        if !otherNumeric.isEmpty {
            DisclosureGroup("Дополнительные столбцы") {
                ForEach(otherNumeric) { column in
                    Toggle("\(column.id)  \(column.name)", isOn: selection(column.id, in: $additionalSamples))
                }
            }
        }
        if method.isMedianTest {
            Picker("Задача", selection: $medianInterval) {
                Text("Проверка гипотезы").tag(false)
                Text("Доверительный интервал").tag(true)
            }
            .accessibilityLabel("Задача")
            if medianInterval {
                field("Уровень доверия, %", text: $medianConfidence, hint: "95")
            } else {
                field("Медиана при H₀", text: $medianNull, hint: "0")
            }
        } else {
            Toggle("Сравнивать со средним", isOn: $runsUseMean)
            if !runsUseMean {
                field("Порог сравнения", text: $runsCutoff, hint: "0")
            }
        }
    }

    private func methodItems(_ methods: [WorkspaceAnalysisMethod]) -> some View {
        ForEach(methods) { item in Text(item.rawValue).tag(item) }
    }

    private var pcaFields: some View {
        Group {
            Picker("Матрица", selection: $pcaMatrix) {
                ForEach(PrincipalComponents.Matrix.allCases, id: \.self) { matrix in
                    Text(matrix.title).tag(matrix)
                }
            }
            field("Число компонент", text: $pcaCount, hint: "Все")
            selectVariables("Переменные", in: $pcaColumns)
        }
    }

    private func selectVariables(_ title: String, in selected: Binding<Set<String>>, candidates: [Column]? = nil) -> some View {
        let columns = candidates ?? numeric
        let ids = Set(columns.map(\.id))
        let allSelected = !columns.isEmpty && ids.isSubset(of: selected.wrappedValue)
        return Group {
            HStack {
                Text(title).font(.callout.weight(.medium))
                Spacer()
                Button(allSelected ? "Снять выбор" : "Выбрать все") {
                    selected.wrappedValue = allSelected ? [] : ids
                }
                .disabled(columns.isEmpty)
            }
            ForEach(columns) { column in
                Toggle("\(column.id)  \(column.name)", isOn: selection(column.id, in: selected))
            }
        }
    }

    private var nonparametricCapabilityFields: some View {
        Group {
            Picker("Данные", selection: $nonparametricPooled) {
                Text("Один столбец").tag(false)
                Text("Несколько столбцов").tag(true)
            }
            if nonparametricPooled {
                selectVariables("Столбцы измерений", in: $nonparametricColumns)
            } else {
                columnPicker("Столбец измерений", selection: $firstID, columns: numeric)
            }
            field("Нижняя граница (LSL)", text: $lower, hint: "Не задана")
            field("Верхняя граница (USL)", text: $upper, hint: "Не задана")
            DisclosureGroup("Параметры") {
                field("Цель", text: $nonparametricTarget, hint: "Не задана")
                field("Допуск, σ", text: $nonparametricTolerance, hint: "6")
                Picker("Индексы", selection: $nonparametricNaming) {
                    ForEach(NonparametricCapability.Naming.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("Единицы", selection: $nonparametricPercent) {
                    Text("PPM").tag(false)
                    Text("Проценты").tag(true)
                }
                Picker("Доверительный интервал", selection: $nonparametricInterval) {
                    ForEach(NonparametricCapability.ConfidenceInterval.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                if nonparametricInterval != .none {
                    field("Уровень доверия, %", text: $nonparametricConfidence, hint: "95")
                }
                Toggle("Показать гистограмму", isOn: $nonparametricGraph)
                if nonparametricGraph { field("Заголовок графика", text: $nonparametricTitle, hint: "По умолчанию") }
            }
        }
    }

    private var itemAnalysisFields: some View {
        Group {
            selectVariables("Пункты шкалы", in: $itemColumns)
            Toggle("Стандартизовать пункты", isOn: $itemStandardized)
            DisclosureGroup("Результаты") {
                itemOutput("Корреляционная матрица", .correlation)
                itemOutput("Ковариационная матрица", .covariance)
                itemOutput("Пункты и сумма", .summary)
                itemOutput("Альфа Кронбаха", .alpha)
                itemOutput("Исключение одного пункта", .omitted)
                itemOutput("Матрица диаграмм с LOWESS", .matrixPlot)
            }
        }
    }

    private func itemOutput(_ title: String, _ section: ItemAnalysis.Sections) -> some View {
        Toggle(title, isOn: Binding(
            get: { itemSections.contains(section) },
            set: { enabled in
                if enabled { itemSections.insert(section) }
                else { itemSections.remove(section) }
            }))
    }

    private var discriminantPredictors: [Column] {
        numeric.filter { $0.id != discriminantGroupID && discriminantColumns.contains($0.id) }
    }

    private var discriminantFields: some View {
        Group {
            Picker("Группы", selection: $discriminantGroupID) {
                Text("Выберите столбец").tag(String?.none)
                ForEach(sheet.columns) { column in Text("\(column.id)  \(column.name)").tag(Optional(column.id)) }
            }
            Text("Предикторы").font(.callout.weight(.medium))
            ForEach(numeric.filter { $0.id != discriminantGroupID }) { column in
                Toggle("\(column.id)  \(column.name)", isOn: selection(column.id, in: $discriminantColumns))
            }
            Picker("Дискриминантная функция", selection: $discriminantMethod) {
                Text("Линейная").tag(DiscriminantAnalysis.Method.linear)
                Text("Квадратичная").tag(DiscriminantAnalysis.Method.quadratic)
            }
            Toggle("Перекрёстная проверка", isOn: $discriminantValidation)
            field("Априорные веса групп", text: $discriminantPriors, hint: "Равные")
            if !discriminantPriors.isEmpty {
                Text("Разделяйте веса пробелами. Для числовых кодов задайте веса по возрастанию кодов, для текста — по порядку появления.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Picker("Детализация", selection: $discriminantDetail) {
                Text("Матрица классификации").tag(1)
                Text("Модель и ошибки").tag(2)
                Text("Средние и ковариации").tag(3)
                Text("Все наблюдения").tag(4)
            }
            Toggle("Классифицировать новые наблюдения", isOn: $discriminantPredict)
            if discriminantPredict {
                ForEach(discriminantPredictors) { column in
                    field(column.name, text: Binding(
                        get: { discriminantInputs[column.id, default: ""] },
                        set: { discriminantInputs[column.id] = $0 }), hint: "Число или C1")
                }
            }
        }
    }

    private var kMeansFields: some View {
        Group {
            Picker("Начальное разбиение", selection: $kMeansUseInitial) {
                Text("Число кластеров").tag(false)
                Text("Столбец с кодами").tag(true)
            }
            .accessibilityLabel("Начальное разбиение K-средних")
            if kMeansUseInitial {
                Picker("Коды кластеров", selection: $kMeansInitialID) {
                    Text("Выберите столбец").tag(String?.none)
                    ForEach(numeric) { column in Text("\(column.id)  \(column.name)").tag(Optional(column.id)) }
                }
                Text("Используйте коды 1, 2, … для начальных кластеров и 0 для строк без назначения.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                field("Число кластеров", text: $kMeansCount, hint: "2")
                Text("Начальные центры берутся из первых строк листа.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Toggle("Стандартизовать переменные", isOn: $kMeansStandardized)
            selectVariables("Переменные", in: $kMeansColumns)
        }
    }

    private var activeClusterMatrix: Int? {
        if let clusterMatrixID, sheet.storedMatrixIDs.contains(clusterMatrixID) { return clusterMatrixID }
        return sheet.storedMatrixIDs.first
    }

    private func clusterFields(_ mode: HierarchicalClustering.Mode) -> some View {
        Group {
            Picker("Вход", selection: $clusterFromMatrix) {
                Text("Столбцы листа").tag(false)
                Text("Матрица расстояний").tag(true)
            }
            .accessibilityLabel("Источник кластеризации")
            if clusterFromMatrix {
                Picker("Матрица", selection: Binding(get: { activeClusterMatrix }, set: { clusterMatrixID = $0 })) {
                    if sheet.storedMatrixIDs.isEmpty { Text("Нет сохранённых матриц").tag(Int?.none) }
                    ForEach(sheet.storedMatrixIDs, id: \.self) { id in Text("M\(id)").tag(Optional(id)) }
                }
                .disabled(sheet.storedMatrixIDs.isEmpty)
            } else {
                Picker("Расстояние", selection: mode == .observations ? $clusterObservationMetric : $clusterVariableMetric) {
                    ForEach(mode.distances, id: \.self) { metric in Text(metric.rawValue).tag(metric) }
                }
                .accessibilityLabel("Мера расстояния")
                if mode == .observations { Toggle("Стандартизовать переменные", isOn: $clusterStandardized) }
            }
            Picker("Объединение", selection: $clusterLinkage) {
                ForEach(HierarchicalClustering.Linkage.allCases, id: \.self) { link in Text(link.rawValue).tag(link) }
            }
            .accessibilityLabel("Метод объединения")
            Picker("Разбиение", selection: $clusterCut) {
                ForEach(ClusterCut.allCases, id: \.self) { cut in Text(cut.rawValue).tag(cut) }
            }
            .accessibilityLabel("Итоговое разбиение")
            switch clusterCut {
            case .all: EmptyView()
            case .count: field("Число кластеров", text: $clusterCount, hint: "2")
            case .similarity: field("Уровень сходства, %", text: $clusterSimilarity, hint: "70")
            }
            Toggle("Показать дендрограмму", isOn: $clusterDisplay.dendrogram)
            if clusterDisplay.dendrogram {
                DisclosureGroup("Настройки дендрограммы") {
                    Picker("Ось Y", selection: $clusterDisplay.axis) {
                        ForEach(HierarchicalClustering.Axis.allCases, id: \.self) { axis in Text(axis.rawValue).tag(axis) }
                    }
                    field("Заголовок", text: $clusterTitle, hint: "Дендрограмма")
                    field("Элементов на странице", text: $clusterPerPage, hint: "Все")
                    if mode == .observations {
                        Picker("Метки строк", selection: $clusterCaseID) {
                            Text("Номера строк").tag(String?.none)
                            ForEach(sheet.columns) { column in Text(column.name).tag(Optional(column.id)) }
                        }
                    }
                }
            }
            if !clusterFromMatrix { selectVariables("Переменные", in: $clusterColumns) }
        }
    }

    private var factorFields: some View {
        Group {
            Picker("Вход", selection: $factorInput) {
                ForEach(FactorInput.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
            }
            Picker("Извлечение", selection: $factorOptions.extraction) {
                ForEach(FactorAnalysis.Extraction.allCases, id: \.self) { method in Text(method.rawValue).tag(method) }
            }
            .accessibilityLabel("Извлечение факторов")
            if factorOptions.extraction == .principalComponents {
                Picker("Матрица", selection: $factorOptions.matrix) {
                    ForEach(PrincipalComponents.Matrix.allCases, id: \.self) { matrix in Text(matrix.title).tag(matrix) }
                }
            }
            if factorInput != .loadings {
                field("Число факторов", text: $factorCount,
                      hint: factorOptions.extraction == .maximumLikelihood ? "Укажите число" : "Все")
            }
            Picker("Вращение", selection: $factorOptions.rotation) {
                ForEach(FactorAnalysis.Rotation.allCases, id: \.self) { rotation in Text(rotation.rawValue).tag(rotation) }
            }
            .accessibilityLabel("Вращение факторов")
            if factorOptions.rotation == .orthomax { field("Гамма", text: $factorGamma, hint: "0,5") }
            if factorOptions.extraction == .maximumLikelihood && factorInput != .loadings {
                DisclosureGroup("Настройки правдоподобия") {
                    field("Максимум итераций", text: $factorIterations, hint: "25")
                    field("Критерий сходимости", text: $factorConvergence, hint: "0,005")
                    Picker("Начальные общности", selection: $factorPriorID) {
                        Text("Автоматически").tag(String?.none)
                        ForEach(numeric) { column in Text(column.name).tag(Optional(column.id)) }
                    }
                }
            }
            if factorInput == .loadings {
                DisclosureGroup("Наблюдения для оценок") {
                    selectVariables("Переменные", in: $factorColumns)
                }
                selectVariables("Столбцы нагрузок", in: $initialFactorLoadings)
            } else {
                selectVariables(factorInput == .matrix ? "Столбцы матрицы" : "Переменные", in: $factorColumns)
            }
        }
    }

    private var oneWayFields: some View {
        Group {
            Picker("Формат ANOVA", selection: $oneWaySeparate) {
                Text("Отклик и группы").tag(false)
                Text("Раздельные столбцы").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Формат ANOVA")
            if oneWaySeparate {
                Text("Столбцы групп").font(.callout)
                ForEach(numeric) { column in
                    Toggle("\(column.id)  \(column.name)", isOn: selection(column.id, in: $oneWayColumns))
                }
            } else {
                columnPicker("Отклик", selection: $firstID, columns: numeric)
                columnPicker("Столбец групп", selection: $oneWayGroupID, columns: sheet.columns.filter { $0.id != firstID })
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Метод проверки").font(.callout)
                Picker("Метод ANOVA", selection: $oneWayMethod) {
                    Text("Равные дисперсии").tag(OneWayANOVA.Method.pooled)
                    Text("Уэлч").tag(OneWayANOVA.Method.welch)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Метод ANOVA")
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Попарные сравнения").font(.callout)
                Picker("Попарные сравнения", selection: oneWayMethod == .pooled ? $pooledComparison : $welchComparison) {
                    Text("Без сравнений").tag(OneWayANOVA.Comparison.none)
                    if oneWayMethod == .pooled {
                        Text("Тьюки").tag(OneWayANOVA.Comparison.tukey)
                        Text("Фишер").tag(OneWayANOVA.Comparison.fisher)
                    } else {
                        Text("Геймс–Хауэлл").tag(OneWayANOVA.Comparison.gamesHowell)
                    }
                }
                .labelsHidden()
            }
            field("Доверие для ANOVA, %", text: $oneWayConfidence, hint: "95")
        }
    }

    private var fullyNestedFields: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Отклики").font(.callout)
            ForEach(numeric.filter { !orderedNestedFactors.contains($0.id) }) { column in
                Toggle("\(column.id)  \(column.name)", isOn: selection(column.id, in: $nestedResponses))
            }
            Text("Факторы от внешнего к внутреннему").font(.callout.weight(.semibold))
            ForEach(Array(orderedNestedFactors.enumerated()), id: \.element) { index, id in
                let name = sheet.columns.first { $0.id == id }?.name ?? id
                HStack(spacing: 8) {
                    Text(name)
                    Spacer()
                    Button { orderedNestedFactors.swapAt(index, index - 1) } label: { Image(systemName: "chevron.up") }
                        .disabled(index == 0)
                        .accessibilityLabel("Выше \(name)")
                    Button { orderedNestedFactors.swapAt(index, index + 1) } label: { Image(systemName: "chevron.down") }
                        .disabled(index == orderedNestedFactors.count - 1)
                        .accessibilityLabel("Ниже \(name)")
                    Button {
                        orderedNestedFactors.remove(at: index)
                        updateNestedCandidate()
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .accessibilityLabel("Удалить фактор \(name)")
                }
                .buttonStyle(.borderless)
            }
            columnPicker("Следующий фактор", selection: $nestedCandidateID, columns: nestedCandidates)
            Button("Добавить фактор") {
                if let factor = nestedCandidates.first(where: { $0.id == nestedCandidateID }) {
                    orderedNestedFactors.append(factor.id)
                }
                updateNestedCandidate()
            }
            .disabled(nestedCandidateID == nil || orderedNestedFactors.count >= FullyNestedANOVA.maximumFactors)
        }
    }

    private func updateNestedCandidate() {
        if !nestedCandidates.contains(where: { $0.id == nestedCandidateID }) { nestedCandidateID = nestedCandidates.first?.id }
    }

    private var logisticResponseFields: some View {
        Group {
            Picker("Формат отклика", selection: $logisticGrouped) {
                Text("Двоичный отклик").tag(false)
                Text("События / испытания").tag(true)
            }
            columnPicker(logisticGrouped ? "Число событий" : "Отклик", selection: $firstID, columns: inputColumns)
            if logisticGrouped {
                columnPicker("Число испытаний", selection: $logisticTrialsID, columns: otherNumeric)
                if method == .binaryLine { field("Название события", text: $lineEventName, hint: "Название столбца") }
            } else {
                if let response = inputColumns.first(where: { $0.id == firstID }) {
                    let levels = BinaryLogistic.levels(in: response)
                    if !levels.isEmpty {
                        Picker("Событие", selection: Binding(get: { logisticEvent ?? levels.last }, set: { logisticEvent = $0 })) {
                            ForEach(levels, id: \.self) { level in Text(level.text).tag(Optional(level)) }
                        }
                    }
                }
                Picker("Частота строки", selection: $logisticFrequencyID) {
                    Text("Одно испытание").tag(String?.none)
                    ForEach(otherNumeric) { column in Text("\(column.id)  \(column.name)").tag(Optional(column.id)) }
                }
            }
            Picker("Функция связи", selection: $logisticLink) {
                ForEach(BinaryLogistic.Link.allCases, id: \.self) { link in Text(link.rawValue).tag(link) }
            }
            .accessibilityLabel("Функция связи")
        }
    }

    private var fittedLineFields: some View {
        Group {
            columnPicker("Предиктор", selection: $linePredictorID, columns: linePredictors)
            Toggle("Показать наблюдаемые доли", isOn: $lineShowData)
            Toggle("Показать доверительные границы", isOn: $lineConfidence)
            field("Доверие для регрессии, %", text: $regressionConfidence, hint: "95")
        }
    }

    private var continuousLineFields: some View {
        VStack(alignment: .leading, spacing: 9) {
            columnPicker("Предиктор", selection: $continuousLinePredictor, columns: otherNumeric)
            Picker("Вид модели", selection: $continuousLineOptions.degree) {
                ForEach(FittedLine.Degree.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Toggle("Показать доверительную полосу", isOn: $continuousLineOptions.showConfidence)
            Toggle("Показать предиктивную полосу", isOn: $continuousLineOptions.showPrediction)
            field("Доверие для регрессии, %", text: $regressionConfidence, hint: "95")
            DisclosureGroup("Шкалы и подписи") {
                Toggle("Подгонять по log₁₀ X", isOn: $continuousLineOptions.logX)
                if continuousLineOptions.logX { Toggle("Логарифмическая ось X", isOn: $continuousLineOptions.logXScale) }
                Toggle("Подгонять по log₁₀ Y", isOn: $continuousLineOptions.logY)
                if continuousLineOptions.logY { Toggle("Логарифмическая ось Y", isOn: $continuousLineOptions.logYScale) }
                field("Заголовок графика", text: $continuousLineTitle, hint: "По умолчанию")
            }
            DisclosureGroup("Остатки") {
                Picker("Тип остатков", selection: $continuousLineOptions.residual) {
                    ForEach(FittedLine.Residual.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle("Четыре графика", isOn: $continuousLineOptions.fourPack)
                if !continuousLineOptions.fourPack {
                    ForEach(FittedLine.Diagnostic.allCases, id: \.self) { diagnostic in
                        Toggle(diagnostic.title, isOn: Binding(get: {
                            continuousLineOptions.diagnostics.contains(diagnostic)
                        }, set: { visible in
                            if visible { continuousLineOptions.diagnostics.insert(diagnostic) }
                            else { continuousLineOptions.diagnostics.remove(diagnostic) }
                        }))
                    }
                }
                DisclosureGroup("Остатки по столбцам") {
                    ForEach(otherNumeric) { column in
                        Toggle(column.name, isOn: selection(column.id, in: $continuousLineVariables))
                    }
                }
            }
        }
    }

    private var bestSubsetsFields: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Предикторы").font(.callout)
            ForEach(sheet.columns.filter { $0.kind != .text && $0.id != firstID }) { column in
                Toggle("\(column.id)  \(column.name)", isOn: selection(column.id, in: $subsetPredictors))
                if subsetPredictors.contains(column.id) {
                    Toggle("Включать во все модели", isOn: selection(column.id, in: $subsetRequired))
                        .accessibilityLabel("Включать \(column.name) во все модели")
                        .padding(.leading, 20)
                }
            }
            field("Минимум свободных предикторов", text: $subsetMinimum, hint: "По умолчанию")
            field("Максимум свободных предикторов", text: $subsetMaximum, hint: "Все")
            field("Моделей каждого размера", text: $subsetBest, hint: "2")
            Toggle("Включить константу", isOn: $subsetConstant)
            Toggle("Расширенная таблица", isOn: $subsetExpanded)
        }
    }

    private var regressionFields: some View {
        VStack(alignment: .leading, spacing: 9) {
            if method == .poisson {
                Picker("Функция связи", selection: $poissonLink) {
                    ForEach(PoissonRegression.Link.allCases, id: \.self) { link in Text(link.rawValue).tag(link) }
                }
                .accessibilityLabel("Функция связи")
                Picker("Частота строки", selection: $poissonFrequencyID) {
                    Text("Без частот").tag(String?.none)
                    ForEach(otherNumeric) { column in Text("\(column.id)  \(column.name)").tag(Optional(column.id)) }
                }
            }
            Text(method == .glm ? "Факторы и ковариаты" : "Предикторы").font(.callout)
            ForEach(predictorColumns) { column in
                Toggle("\(column.id)  \(column.name)", isOn: selection(column.id, in: $regressionTerms))
                if regressionTerms.contains(column.id), column.kind == .numeric {
                    Toggle(method == .glm ? "Фактор" : "Категориальный", isOn: selection(column.id, in: $categoricalTerms))
                        .accessibilityLabel(method == .glm ? "Фактор \(column.name)" : "Категориальный предиктор \(column.name)")
                        .padding(.leading, 20)
                }
            }
            if method == .glm, selectedFactors.count > 1 { nestingFields }
            if (method == .regression || method == .glm || method == .logistic || method == .poisson),
               !selectedPredictors.isEmpty { termBuilder }
            if method == .regression {
                Toggle("Включить константу", isOn: $linearConstant)
                linearSelectionFields
            }
            if method != .logistic, !numeric.isEmpty {
                Text("Веса наблюдений").font(.callout)
                Picker("Веса наблюдений", selection: $regressionWeightID) {
                    Text("Без весов").tag(String?.none)
                    ForEach(method == .poisson ? otherNumeric.filter { $0.id != poissonFrequencyID } : numeric) { column in
                        Text("\(column.id)  \(column.name)").tag(Optional(column.id))
                    }
                }
                .labelsHidden()
            }
            field(method == .glm ? "Доверие для модели, %" : "Доверие для регрессии, %", text: $regressionConfidence, hint: "95")
        }
    }

    private var linearSelectionFields: some View {
        DisclosureGroup("Отбор членов модели") {
            VStack(alignment: .leading, spacing: 9) {
                Picker("Метод отбора", selection: $linearSelectionMethod) {
                    Text("Все члены модели").tag(LinearRegression.Selection.Method?.none)
                    ForEach(LinearRegression.Selection.Method.allCases, id: \.self) { method in
                        Text(method.title).tag(Optional(method))
                    }
                }
                .onChange(of: linearSelectionMethod) { _, method in
                    if (method == .information || method == .validation), linearHierarchy == .atEnd {
                        linearHierarchy = .always
                    }
                }
                if let method = linearSelectionMethod {
                    if method == .forward || method == .stepwise {
                        field("α для включения", text: $linearAlphaEnter, hint: method == .forward ? "0,25" : "0,15")
                    }
                    if method == .backward || method == .stepwise {
                        field("α для исключения", text: $linearAlphaRemove, hint: method == .backward ? "0,10" : "0,15")
                    }
                    if method == .information {
                        Picker("Информационный критерий", selection: $linearBIC) {
                            Text("AICc").tag(false)
                            Text("BIC").tag(true)
                        }
                    }
                    if method == .validation { linearValidationFields }
                    if !linearTerms.isEmpty {
                        Picker("Иерархия", selection: $linearHierarchy) {
                            Text("На каждом шаге").tag(LinearRegression.Selection.Hierarchy.always)
                            if method != .information, method != .validation {
                                Text("Только в итоговой модели").tag(LinearRegression.Selection.Hierarchy.atEnd)
                            }
                            Text("Без ограничений").tag(LinearRegression.Selection.Hierarchy.none)
                        }
                        if linearHierarchy != .none {
                            Toggle("Только для членов с категориальными предикторами", isOn: $linearCategoricalHierarchy)
                        }
                        if linearHierarchy == .always, method != .backward {
                            Toggle("Добавлять члены вместе с членами меньшего порядка", isOn: $linearAddTogether)
                        }
                    }
                    Toggle("Показать коэффициенты и p-значения по шагам", isOn: $linearSelectionDetails)
                    DisclosureGroup("Начальные и обязательные члены") {
                        ForEach(modelTerms, id: \.self) { term in
                            Picker(termName(term), selection: Binding(get: {
                                let role = linearTermRoles[term] ?? .candidate
                                return role == .start && method != .stepwise ? .candidate : role
                            }, set: { linearTermRoles[term] = $0 })) {
                                ForEach(LinearTermRole.allCases.filter { $0 != .start || method == .stepwise }, id: \.self) {
                                    Text($0.rawValue).tag($0)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 5)
        }
    }

    private var linearValidationFields: some View {
        Group {
            Picker("Выборка для проверки", selection: $linearValidationMode) {
                ForEach(LinearValidationMode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
            }
            .onChange(of: linearValidationMode) { _, _ in linearValidationSize = "" }
            if linearValidationMode.usesColumn {
                columnPicker("Столбец разделения", selection: $linearValidationColumn, columns: sheet.columns)
                    .onChange(of: linearValidationColumn) { _, _ in linearTestLevel = nil }
                if linearValidationMode == .testColumn,
                   let column = sheet.columns.first(where: { $0.id == linearValidationColumn }) {
                    let levels = Set(column.values.filter { $0 != .missing })
                    Picker("Значение для тестовой выборки", selection: $linearTestLevel) {
                        Text("Выберите значение").tag(Cell?.none)
                        if levels.count == 2 {
                            ForEach(levels.sorted { $0.text < $1.text }, id: \.self) { value in
                                Text(value.text).tag(Optional(value))
                            }
                        }
                    }
                    if levels.count != 2 { Text("Выберите столбец с двумя значениями.").font(.caption) }
                }
            } else {
                if linearValidationMode == .testRandom {
                    field("Доля тестовой выборки, %", text: $linearValidationSize, hint: "30")
                } else {
                    field("Число блоков", text: $linearValidationSize, hint: "10")
                }
                field("База генератора", text: $linearValidationSeed, hint: "Случайная")
            }
            Toggle("Показать график R² по шагам", isOn: $linearValidationPlot)
        }
    }

    private func linearValidation() throws -> LinearRegression.Validation {
        if linearValidationMode.usesColumn {
            guard let source = sheet.columns.first(where: { $0.id == linearValidationColumn }) else {
                throw SigmaError.invalid("Выберите столбец разделения.")
            }
            if linearValidationMode == .foldsColumn { return .foldsColumn(source) }
            guard let linearTestLevel else { throw SigmaError.invalid("Выберите значение для тестовой выборки.") }
            return .testColumn(source, testLevel: linearTestLevel)
        }
        let seed: Int?
        if linearValidationSeed.trimmingCharacters(in: .whitespaces).isEmpty {
            seed = nil
        } else {
            guard let base = Int(exactly: try number(linearValidationSeed, name: "База генератора")) else {
                throw SigmaError.invalid("База генератора должна быть целым числом.")
            }
            seed = base
        }
        let usesTest = linearValidationMode == .testRandom
        let size = linearValidationSize.trimmingCharacters(in: .whitespaces).isEmpty ? (usesTest ? 30.0 : 10.0)
            : try number(linearValidationSize, name: usesTest ? "Доля тестовой выборки" : "Число блоков")
        if usesTest { return .testRandom(fraction: size / 100, seed: seed) }
        guard let count = Int(exactly: size), count >= 2 else { throw SigmaError.invalid("Укажите хотя бы два блока.") }
        return .foldsRandom(count: count, seed: seed)
    }

    private var mixedFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(sheet.columns.filter { $0.id != firstID }) { column in
                VStack(alignment: .leading, spacing: 5) {
                    Text("\(column.id)  \(column.name)").font(.callout)
                    Picker("Роль \(column.name)", selection: Binding(get: { mixedRoles[column.id] ?? .excluded }, set: {
                        mixedRoles[column.id] = $0 == .excluded ? nil : $0
                    })) {
                        Text(MixedRole.excluded.rawValue).tag(MixedRole.excluded)
                        Text(MixedRole.fixed.rawValue).tag(MixedRole.fixed)
                        if column.kind == .numeric { Text(MixedRole.covariate.rawValue).tag(MixedRole.covariate) }
                        Text(MixedRole.random.rawValue).tag(MixedRole.random)
                    }
                    .labelsHidden()
                    if mixedRoles[column.id] == .random {
                        let parents = sheet.columns.filter { parent in
                            parent.id != column.id && parent.id != firstID && (mixedRoles[parent.id] == .fixed || mixedRoles[parent.id] == .random)
                        }
                        if !parents.isEmpty {
                            Picker("Вложение \(column.name)", selection: Binding(get: { mixedParents[column.id] }, set: { mixedParents[column.id] = $0 })) {
                                Text("Без вложения").tag(String?.none)
                                ForEach(parents) { parent in Text("Вложить в \(parent.name)").tag(Optional(parent.id)) }
                            }
                            .labelsHidden()
                        }
                    }
                }
            }
            if !termColumns.isEmpty { termBuilder }
            if !modelTerms.isEmpty {
                DisclosureGroup("Скорректированные средние") {
                    ForEach(modelTerms, id: \.self) { term in
                        Toggle(termName(term), isOn: Binding(get: { mixedMeans.contains(term) }, set: { selected in
                            if selected { mixedMeans.insert(term) } else { mixedMeans.remove(term) }
                        }))
                    }
                }
            }
            Picker("Метод оценки", selection: $mixedEstimation) {
                ForEach(MixedEffectsModel.Estimation.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
            }
            .pickerStyle(.segmented)
            Picker("Тест фиксированных эффектов", selection: $mixedFixedEffectMethod) {
                ForEach(MixedEffectsModel.FixedEffectMethod.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
            }
            field("Доверие для модели, %", text: $mixedConfidence, hint: "95")
        }
    }

    private var nestingFields: some View {
        DisclosureGroup("Вложенные факторы") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(nesting, id: \.predictorID) { item in
                    let name = termName(RegressionTerm([item.predictorID]))
                    HStack {
                        Text(name).font(.callout)
                        Spacer()
                        Button {
                            nesting.removeAll { $0.predictorID == item.predictorID }
                            updateNestingSelection()
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Удалить вложение \(name)")
                    }
                }
                columnPicker("Вложенный фактор", selection: $nestedChildID, columns: selectedFactors)
                columnPicker("Родительский фактор", selection: $nestedParentID, columns: availableParents)
                Button("Добавить вложение", action: addNesting)
                    .disabled(nestedParentID == nil || nestedChildID == nil)
            }
            .padding(.top, 6)
        }
    }

    private func addNesting() {
        guard let child = nestedChildID, let parent = nestedParentID, availableParents.contains(where: { $0.id == parent }) else { return }
        if let index = nesting.firstIndex(where: { $0.predictorID == child }) {
            nesting[index] = RegressionNesting(child, within: nesting[index].parentIDs + [parent])
        } else {
            nesting.append(RegressionNesting(child, within: [parent]))
        }
        updateNestingSelection()
    }

    private func updateNestingSelection() {
        let factors = selectedFactors.map(\.id)
        nesting = nesting.compactMap { item in
            let parents = item.parentIDs.filter { factors.contains($0) }
            guard factors.contains(item.predictorID), !parents.isEmpty else { return nil }
            return RegressionNesting(item.predictorID, within: parents)
        }
        if !factors.contains(where: { $0 == nestedChildID }) { nestedChildID = factors.dropFirst().first }
        if !availableParents.contains(where: { $0.id == nestedParentID }) { nestedParentID = availableParents.first?.id }
    }

    private var termBuilder: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Взаимодействия и степени").font(.callout.weight(.semibold))
            ForEach(additionalTerms, id: \.self) { term in
                HStack {
                    Text(termName(term)).font(.callout)
                    Spacer()
                    Button {
                        removeModelTerm(term)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Удалить \(termName(term))")
                }
            }
            Text("Базовый член").font(.callout)
            Picker("Базовый член", selection: $baseTerm) {
                ForEach(modelTerms, id: \.self) { term in Text(termName(term)).tag(Optional(term)) }
            }
            .labelsHidden()
            columnPicker("Умножить на", selection: $crossedID, columns: termColumns)
            Button("Добавить член") {
                if let proposedTerm { additionalTerms.append(proposedTerm) }
            }
            .disabled(proposedTerm == nil)
        }
    }

    private var proposedTerm: RegressionTerm? {
        guard let baseTerm, let crossedID, modelTerms.contains(baseTerm) else { return nil }
        let inputs = baseTerm.predictorIDs + [crossedID]
        let sorted = termColumns.flatMap { column in inputs.filter { $0 == column.id } }
        let term = RegressionTerm(sorted)
        guard sorted.count == inputs.count, isValidModelTerm(term), !additionalTerms.contains(term) else { return nil }
        return term
    }

    private func termName(_ term: RegressionTerm) -> String {
        term.predictorIDs.compactMap { id -> String? in
            guard let name = sheet.columns.first(where: { $0.id == id })?.name else { return nil }
            let parents = method == .glm ? nesting.first(where: { $0.predictorID == id })?.parentIDs ?? [] : []
            let labels = sheet.columns.filter { parents.contains($0.id) }.map(\.name)
            return labels.isEmpty ? name : "\(name) (\(labels.joined(separator: ", ")))"
        }.joined(separator: " × ")
    }

    private func isValidModelTerm(_ term: RegressionTerm) -> Bool {
        term.predictorIDs.allSatisfy { id in
            guard let column = termColumns.first(where: { $0.id == id }) else { return false }
            let covariate = method == .mixedEffects ? mixedRoles[id] == .covariate
                : column.kind == .numeric && !categoricalTerms.contains(id)
            return covariate || term.predictorIDs.filter { $0 == id }.count == 1
        }
    }

    private func removeModelTerm(_ term: RegressionTerm) {
        let multiplicities = Dictionary(grouping: term.predictorIDs, by: { $0 }).mapValues(\.count)
        additionalTerms.removeAll { candidate in
            multiplicities.allSatisfy { id, count in candidate.predictorIDs.filter { $0 == id }.count >= count }
        }
        updateModelTerms()
    }

    private func updateModelTerms() {
        guard method != .binaryLine else { return }
        updateNestingSelection()
        additionalTerms = additionalTerms.filter(isValidModelTerm)
        if !modelTerms.contains(where: { $0 == baseTerm }) { baseTerm = modelTerms.first }
        if !termColumns.contains(where: { $0.id == crossedID }) { crossedID = termColumns.first?.id }
    }

    private func selection(_ id: String, in selection: Binding<Set<String>>) -> Binding<Bool> {
        Binding(get: { selection.wrappedValue.contains(id) }, set: { selected in
            if selected { selection.wrappedValue.insert(id) } else { selection.wrappedValue.remove(id) }
        })
    }

    private var rareEventInput: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Формат данных").font(.callout)
            if method == .g {
                Picker("Формат данных", selection: $geometricInput) {
                    Text("Даты событий").tag(ControlCharts.GeometricInput.dates)
                    Text("Возможности между событиями").tag(ControlCharts.GeometricInput.between)
                    Text("Возможности до события включительно").tag(ControlCharts.GeometricInput.until)
                }
                .labelsHidden()
            } else {
                Picker("Формат данных", selection: $timeInput) {
                    Text("Дата и время событий").tag(ControlCharts.EventTimeInput.dates)
                    Text("Продолжительность (ч:мин:с)").tag(ControlCharts.EventTimeInput.elapsedTime)
                    Text("Интервалы в днях").tag(ControlCharts.EventTimeInput.days)
                    Text("Интервалы в часах").tag(ControlCharts.EventTimeInput.hours)
                }
                .labelsHidden()
            }
        }
    }

    private var rareEventOptions: some View {
        Group {
            if method == .t {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Распределение").font(.callout)
                    Picker("Распределение", selection: $timeDistribution) {
                        Text("Вейбулла").tag(ControlCharts.EventTimeDistribution.weibull)
                        Text("Экспоненциальное").tag(ControlCharts.EventTimeDistribution.exponential)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }
            columnPicker("Стадии по столбцу", selection: $eventStageID, columns: sheet.columns, emptyLabel: "Одна стадия")
                .onChange(of: eventStageID) { _, _ in eventStageValues = "" }
            if eventStageID != nil {
                field("Начало стадии", text: $eventStageValues, hint: "При каждой смене значения")
                    .help("Укажите значения начала стадий через пробел или ссылку на столбец. Для текста и дат используйте кавычки.")
            }
            if method == .t {
                DisclosureGroup("Отображение") {
                    Toggle("Показывать только последние наблюдения", isOn: $timeShowsLastObservations)
                    if timeShowsLastObservations {
                        field("Число наблюдений", text: $timeObservationCount, hint: "25")
                    }
                    Picker("Разбиение карты", selection: $timeSplit) {
                        ForEach(TimeChartSplit.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
                    }
                    if timeSplit == .size {
                        field("Наблюдений в сегменте", text: $timeSegmentSize, hint: "Например, 25")
                    }
                    Toggle("Показывать результаты тестов в отчёте", isOn: $timeShowsTestResults)
                    Toggle("Подписи границ и центра для всех стадий", isOn: $timeLabelsInside)
                        .help("Помещает значения внутри каждой стадии. По умолчанию подписана последняя стадия справа.")
                }
            }
            DisclosureGroup("Границы и сигналы") {
                VStack(alignment: .leading, spacing: 9) {
                    field("Ширина границ, σ", text: $eventWidth, hint: "3")
                    field("Дополнительные процентили", text: $eventPercentiles, hint: "Например, 25 75")
                        .help("Добавляет линии на карту. Укажите процентили через пробел или числовой столбец.")
                    field("Нижний ограничитель", text: $eventLowerBound, hint: "Без ограничителя")
                    field("Верхний ограничитель", text: $eventUpperBound, hint: "Без ограничителя")
                    if method == .g {
                        field("Историческая вероятность", text: $eventProbability, hint: "По данным")
                        Toggle("Тест Benneyan", isOn: $benneyan)
                        ruleToggles(1...4, selection: $geometricTests)
                    } else {
                        if timeDistribution == .weibull {
                            field("Историческая форма", text: $timeShape, hint: "По данным")
                        }
                        field("Исторический масштаб", text: $timeScale, hint: "По данным")
                        ruleToggles(1...8, selection: $timeTests)
                    }
                }
                .padding(.top, 8)
            }
            DisclosureGroup("Запись на лист") {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(RareEventStorage.options(geometric: method == .g), id: \.self) { kind in
                        Toggle(rareEventStorageLabel(kind), isOn: Binding(
                            get: { eventStorage.contains(kind) && availableRareEventStorage.contains(kind) },
                            set: { if $0 { eventStorage.insert(kind) } else { eventStorage.remove(kind) } }
                        ))
                        .disabled(!availableRareEventStorage.contains(kind))
                    }
                }
                .padding(.top, 8)
            }
        }
    }

    private var availableRareEventStorage: [RareEventStorage] {
        let geometric = method == .g
        return RareEventStorage.options(geometric: geometric).filter { kind in
            switch kind {
            case .stages: eventStageID != nil
            case .tests: geometric ? benneyan || !geometricTests.isEmpty : !timeTests.isEmpty
            default: true
            }
        }
    }

    private func rareEventStorageLabel(_ kind: RareEventStorage) -> String {
        switch kind {
        case .probability: "Вероятность события"
        case .shape: "Параметр формы"
        case .scale: "Параметр масштаба"
        case .points: "Значения точек"
        case .center: "Центральная линия"
        case .limits: "Контрольные границы"
        case .stages: "Метки стадий"
        case .tests: "Результаты тестов"
        }
    }

    private func estimationFields(clause: Binding<String>, rows: Binding<String>) -> some View {
        DisclosureGroup("Оценка параметров") {
            VStack(alignment: .leading, spacing: 9) {
                Picker("Выборки для оценки", selection: clause) {
                    Text("Все выборки").tag("")
                    Text("Исключить указанные").tag("OMIT")
                    Text("Использовать указанные").tag("ESTIMATE")
                }
                .labelsHidden()
                .accessibilityLabel("Выборки для оценки")
                if !clause.wrappedValue.isEmpty {
                    field("Номера выборок", text: rows, hint: "3 12:15")
                }
            }
            .padding(.top, 8)
        }
    }

    private var attributeFields: some View {
        Group {
            if method != .c {
                Picker("Размер выборки", selection: $constantSampleSize) {
                    Text("Из столбца").tag(false)
                    Text("Постоянный").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Источник размера выборки")
                if constantSampleSize {
                    field("Размер каждой выборки", text: $sampleSize, hint: "Введите размер")
                } else {
                    columnPicker("Столбец размеров выборки", selection: $sampleSizeID, columns: otherNumeric)
                }
            }
            if method.attributeKind?.attributeCommand != nil {
                columnPicker("Метки выборок", selection: $attributeStampID, columns: sheet.columns, emptyLabel: "По номеру")
                columnPicker("Стадии по столбцу", selection: $attributeStageID, columns: sheet.columns, emptyLabel: "Одна стадия")
                estimationFields(clause: $attributeEstimateClause, rows: $attributeEstimateRows)
            }
            if method.diagnosticModel == nil {
                if let model = method.capabilityModel {
                    field("Цель · \(model.rateLabel)", text: $capabilityTarget, hint: "0")
                    Toggle("Показать диагностические графики", isOn: $capabilityGraphs)
                }
                DisclosureGroup("Границы и сигналы") {
                    VStack(alignment: .leading, spacing: 9) {
                        if method.capabilityModel == nil { field("Ширина границ, σ", text: $attributeWidth, hint: "3") }
                        if method != .c, method.attributeKind?.attributeCommand != nil {
                            field("Размер для расчёта границ", text: $attributeAssumedSize, hint: "По фактическому размеру")
                        }
                        if method.attributeKind?.attributeCommand != nil {
                            columnPicker(rateLabel + " по столбцу", selection: $historicalRateColumnID,
                                         columns: numeric, emptyLabel: "По данным или ввод значений")
                            if historicalRateColumnID == nil {
                                field(rateLabel, text: $historicalRate, hint: "Одно значение или по одному на стадию")
                            }
                        } else {
                            field(rateLabel, text: $historicalRate, hint: method.usesBinomialInputs ? "От 0 до 1 или по данным" : "По данным")
                        }
                        if method.usesSigmaZ {
                            columnPicker("Источник исторического σZ", selection: $historicalSigmaZColumnID,
                                         columns: numeric, emptyLabel: "Оценка по данным или одно значение")
                            if historicalSigmaZColumnID == nil {
                                field("Историческое σZ", text: $historicalSigmaZ, hint: "По данным")
                            }
                        }
                        ruleToggles(1...4, selection: $attributeTests,
                                    lengths: method.attributeKind?.attributeCommand == nil ? nil : $attributeTestLengths)
                    }
                    .padding(.top, 8)
                }
            }
        }
    }

    private var chartFields: some View {
        Group {
            if method.isSubgroupChart {
                estimationFields(clause: $subgroupEstimateClause, rows: $subgroupEstimateRows)
                switch measurementLayout {
                case .identifier:
                    columnPicker("Идентификатор подгруппы", selection: $labelID, columns: labels)
                case .size:
                    field("Строк в подгруппе", text: $chartSubgroup, hint: "5")
                case .rows:
                    EmptyView()
                }
            } else {
                estimationFields(clause: $individualEstimateClause, rows: $individualEstimateRows)
                Picker("Оценка σ", selection: $individualEstimator) {
                    Text("Средний скользящий размах").tag("AMR")
                    Text("Медиана скользящих размахов").tag("MMR")
                    if method == .individualsOnly { Text("Корень из среднего квадрата последовательных разностей").tag("SRMSSD") }
                }
                .disabled(!historicalSigma.trimmingCharacters(in: .whitespaces).isEmpty)
                if individualEstimator == "SRMSSD" {
                    Toggle("Поправка на смещение σ", isOn: $correctIndividualSigma)
                        .disabled(!historicalSigma.trimmingCharacters(in: .whitespaces).isEmpty)
                } else {
                    field("Длина скользящего окна", text: $movingSpan, hint: "2–99")
                }
                columnPicker("Стадии по столбцу", selection: $processStageID, columns: measurementAnnotations, emptyLabel: "Одна стадия")
            }
            columnPicker(method.isSubgroupChart ? "Метки подгрупп" : "Метки наблюдений", selection: $measurementStampID,
                         columns: measurementAnnotations,
                         emptyLabel: method.isSubgroupChart ? "Номера подгрупп" : "Номера строк")
            DisclosureGroup("Границы и сигналы") {
                VStack(alignment: .leading, spacing: 9) {
                    field("Ширина границ, σ", text: $limitWidth, hint: "3")
                    if !method.isDispersionOnly { field("Историческое среднее", text: $historicalMean, hint: "По данным") }
                    field("Историческое σ", text: $historicalSigma, hint: "По данным")
                    if method == .xbarOnly {
                        Picker("Оценка σ для подгрупп больше одного", selection: $xbarSigmaEstimate) {
                            Text("Объединённая").tag("POOLED")
                            Text("По среднему размаху").tag("RBAR")
                            Text("По среднему стандартному отклонению").tag("SBAR")
                        }
                        .disabled(!historicalSigma.trimmingCharacters(in: .whitespaces).isEmpty)
                        Picker("Оценка σ для подгрупп размера один", selection: $xbarSingletonEstimate) {
                            Text("Средний скользящий размах").tag("AMR")
                            Text("Медиана скользящих размахов").tag("MMR")
                            Text("Корень из среднего квадрата последовательных разностей").tag("SRMSSD")
                        }
                        .disabled(!historicalSigma.trimmingCharacters(in: .whitespaces).isEmpty)
                        if xbarSingletonEstimate != "SRMSSD" {
                            field("Длина скользящего размаха", text: $xbarSpan, hint: "2–99")
                                .disabled(!historicalSigma.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    } else if method.isSubgroupChart {
                        Toggle("Объединённая оценка σ", isOn: $pooledChartSigma)
                            .disabled(!historicalSigma.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if method.isSubgroupChart {
                        Toggle("Поправка на смещение σ", isOn: $unbiasChartSigma)
                    }
                    ruleToggles(1...(method.isDispersionOnly ? 4 : 8), selection: $chartTests,
                                lengths: $measurementSensitivities, ranges: ControlCharts.measurementSensitivityRanges)
                    if !method.isDispersionOnly {
                        Text("Правила 5–8 применяются к I и X̄.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 8)
            }
        }
    }

    private func ruleToggles(_ rules: ClosedRange<Int>, selection: Binding<Set<Int>>,
                             lengths: Binding<[Int: Int]>? = nil, ranges: [Int: ClosedRange<Int>] = ControlCharts.attributeTestLengthRanges) -> some View {
        ForEach(rules, id: \.self) { rule in
            let defaultLength = ControlCharts.defaultTestLengths[rule - 1] - ([5, 6].contains(rule) ? 1 : 0)
            let length = lengths?.wrappedValue[rule] ?? defaultLength
            let range = ranges[rule]
            let name = chartRuleNames[rule - 1]
            let description: String = switch rule {
            case 5 where range != nil, 6 where range != nil: "\(length) из \(length + 1) дальше \(rule == 5 ? 2 : 1)σ по одну сторону"
            case 7 where range != nil: "\(length) точек внутри ±1σ"
            case 8 where range != nil: "\(length) точек за пределами ±1σ"
            default: range == nil ? name : "\(length) \(name)"
            }
            Toggle("\(rule). \(description)", isOn: Binding(
                get: { selection.wrappedValue.contains(rule) },
                set: { enabled in
                    if enabled { selection.wrappedValue.insert(rule) } else { selection.wrappedValue.remove(rule) }
                }))
            if let lengths, let range, selection.wrappedValue.contains(rule) {
                let label = [5, 6].contains(rule) ? "Число точек за порогом для теста \(rule)" : "Длина серии для теста \(rule)"
                Picker(label, selection: Binding(
                    get: { lengths.wrappedValue[rule] ?? defaultLength },
                    set: { lengths.wrappedValue[rule] = $0 }
                )) {
                    ForEach(range, id: \.self) { value in
                        Text(String(value)).tag(value)
                    }
                }
                .accessibilityLabel(label)
            }
        }
    }

    private let chartRuleNames = [
        "Точка за границей", "точек по одну сторону", "точек подряд растут или падают",
        "точек с чередованием подъёмов и спадов", "2 из 3 дальше 2σ по одну сторону",
        "4 из 5 дальше 1σ по одну сторону", "15 точек внутри ±1σ", "8 точек за пределами ±1σ"
    ]

    @ViewBuilder private var gageStudyFields: some View {
        columnPicker("Измерения", selection: $firstID, columns: numeric)
        switch method {
        case .typeOneGage:
            TypeOneGageFields(form: $typeOneGageForm, columns: numeric)
        case .gageLinearity:
            columnPicker("Эталоны", selection: $gageLinearityReferenceID,
                         columns: numeric.filter { $0.id != firstID }, emptyLabel: "Выберите столбец")
            columnPicker("Детали", selection: $gagePartID, columns: sheet.columns.filter {
                $0.id != firstID && $0.id != gageLinearityReferenceID && $0.kind != .dateSerial
            }, emptyLabel: "Выберите столбец")
            GageLinearityFields(form: $gageLinearityForm)
        case .gageRunChart:
            let factors = sheet.columns.filter { $0.id != firstID && $0.kind != .dateSerial }
            columnPicker("Детали", selection: $gagePartID, columns: factors, emptyLabel: "Выберите столбец")
            columnPicker("Операторы", selection: $gageOperatorID, columns: factors.filter { $0.id != gagePartID },
                         emptyLabel: "Выберите столбец")
            columnPicker("Номера повторов", selection: $gageTrialID, columns: numeric.filter {
                $0.id != firstID && $0.id != gagePartID && $0.id != gageOperatorID
            }, emptyLabel: "По порядку строк")
            GageRunChartFields(form: $gageRunChartForm)
        case .expandedGage:
            let factors = sheet.columns.filter { $0.id != firstID && $0.kind != .dateSerial }
            columnPicker("Детали", selection: $gagePartID, columns: factors, emptyLabel: "Выберите столбец")
            columnPicker("Операторы", selection: $gageOperatorID, columns: factors.filter { $0.id != gagePartID },
                         emptyLabel: "Без операторов")
            ExpandedGageFields(form: $expandedGageForm, factors: factors, numeric: numeric, partID: gagePartID)
        case .emp:
            let factors = sheet.columns.filter { $0.id != firstID && $0.kind != .dateSerial }
            columnPicker("Детали", selection: $gagePartID, columns: factors, emptyLabel: "Выберите столбец")
            columnPicker("Операторы", selection: $gageOperatorID, columns: factors.filter { $0.id != gagePartID },
                         emptyLabel: empForm.options.method == .ranges ? "Выберите столбец" : "Без операторов")
            EMPFields(form: $empForm, hasOperators: gageOperatorID != nil)
        default:
            columnPicker("Детали", selection: $gagePartID, columns: sheet.columns.filter { $0.id != firstID },
                         emptyLabel: "Выберите столбец")
            columnPicker("Операторы", selection: $gageOperatorID,
                         columns: sheet.columns.filter { $0.id != firstID && $0.id != gagePartID },
                         emptyLabel: method == .nestedGageRR ? "Выберите столбец" : "Без операторов")
            GageRRFields(form: $gageRRForm, nested: method == .nestedGageRR, columns: numeric)
        }
    }

    private func columnPicker(_ title: String, selection: Binding<String?>, columns: [Column], emptyLabel: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.callout)
            Picker(title, selection: selection) {
                if let emptyLabel { Text(emptyLabel).tag(String?.none) }
                else if columns.isEmpty { Text("Нет подходящих столбцов").tag(String?.none) }
                ForEach(columns) { column in Text("\(column.id)  \(column.name)").tag(Optional(column.id)) }
            }
            .labelsHidden()
        }
    }

    private func groupPicker(_ title: String, selection: Binding<Cell?>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.callout)
            Picker(title, selection: selection) {
                if groupValues.isEmpty { Text("Нет групп").tag(Cell?.none) }
                ForEach(groupValues, id: \.self) { group in
                    Text(group.text.isEmpty ? "Пустая строка" : group.text).tag(Optional(group))
                }
            }
            .labelsHidden()
        }
    }

    private func field(_ title: String, text: Binding<String>, hint: String) -> some View {
        AnalysisTextField.labeled(title, text: text, hint: hint)
    }

    static func ecdfAdditionalAnnotations(second: Binding<String?>, remaining: Binding<[String]?>) -> Binding<[String]> {
        Binding(get: { (second.wrappedValue.map { [$0] } ?? []) + (remaining.wrappedValue ?? []) }, set: { values in
            second.wrappedValue = values.first
            remaining.wrappedValue = values.count > 1 ? Array(values.dropFirst()) : nil
        })
    }

    static func moveDotAnnotation(first: inout String, extra: inout [String], index: Int, offset: Int) {
        guard extra.indices.contains(index), offset == -1 || offset == 1 else { return }
        if index == 0 && offset == -1 { swap(&first, &extra[0]); return }
        let destination = index + offset
        guard extra.indices.contains(destination) else { return }
        extra.swapAt(index, destination)
    }

    private func dotPlotAnnotations(_ title: String, add: String, first: Binding<String>, extra: Binding<[String]>) -> some View {
        let snapshot = extra.wrappedValue, firstSnapshot = first.wrappedValue
        return VStack(alignment: .leading, spacing: 7) {
            field(title, text: first, hint: "Необязательно")
            ForEach(Array(snapshot.indices), id: \.self) { index in
                HStack(alignment: .bottom) {
                    field("\(title) \(index + 2)", text: Binding(get: {
                        extra.wrappedValue.indices.contains(index) ? extra.wrappedValue[index] : ""
                    }, set: { value in
                        var values = extra.wrappedValue
                        guard values.indices.contains(index) else { return }
                        values[index] = value
                        extra.wrappedValue = values
                    }), hint: "Необязательно")
                    HStack {
                        Button("Выше", systemImage: "arrow.up") {
                            guard extra.wrappedValue == snapshot, index != 0 || first.wrappedValue == firstSnapshot else { return }
                            var primary = first.wrappedValue, values = extra.wrappedValue
                            Self.moveDotAnnotation(first: &primary, extra: &values, index: index, offset: -1)
                            first.wrappedValue = primary
                            extra.wrappedValue = values
                        }.accessibilityLabel("Переместить \(title.lowercased()) \(index + 2) выше")
                        Button("Ниже", systemImage: "arrow.down") {
                            guard extra.wrappedValue == snapshot else { return }
                            var primary = first.wrappedValue, values = extra.wrappedValue
                            Self.moveDotAnnotation(first: &primary, extra: &values, index: index, offset: 1)
                            first.wrappedValue = primary
                            extra.wrappedValue = values
                        }.disabled(index + 1 >= snapshot.count)
                            .accessibilityLabel("Переместить \(title.lowercased()) \(index + 2) ниже")
                        Button("Удалить", systemImage: "minus.circle") {
                            var values = extra.wrappedValue
                            guard values == snapshot, values.indices.contains(index) else { return }
                            values.remove(at: index)
                            extra.wrappedValue = values
                        }.accessibilityLabel("Удалить \(title.lowercased()) \(index + 2)")
                    }.labelStyle(.iconOnly)
                }
            }
            Button(add, systemImage: "plus.circle") {
                var values = extra.wrappedValue
                values.append("")
                extra.wrappedValue = values
            }
        }
    }

    private func updateColumns() {
        probabilityPlot.sanitize(for: sheet)
        dotPlot.sanitize(for: sheet)
        intervalPlot.sanitize(for: sheet)
        linePlot.sanitize(for: sheet)
        stem.sanitize(for: sheet)
        ecdf.sanitize(for: sheet)
        distributionPlot.sanitize(for: sheet)
        contour.sanitize(for: sheet)
        threeDimensional.sanitize(for: sheet)
        parallelForm.sanitize(for: sheet)
        timeSeriesPlotForm.sanitize(for: sheet)
        areaGraph.sanitize(for: sheet)
        if !inputColumns.contains(where: { $0.id == firstID }) { firstID = inputColumns.first?.id }
        if !numeric.contains(where: { $0.id == pairSecondID }) {
            pairSecondID = otherNumeric.first?.id ?? numeric.first?.id
        }
        if !sheet.columns.contains(where: { $0.id == differenceOutputID }) { differenceOutputID = nil }
        if !sheet.columns.contains(where: { $0.id == pairOutputID }) { pairOutputID = nil }
        if !sheet.columns.contains(where: { $0.id == pairRowIID }) { pairRowIID = nil }
        if !sheet.columns.contains(where: { $0.id == pairRowJID }) { pairRowJID = nil }
        if let firstID, method != .binaryLine { regressionTerms.remove(firstID) }
        mixedRoles = mixedRoles.filter { id, role in
            sheet.columns.contains { $0.id == id && $0.id != firstID && (role != .covariate || $0.kind == .numeric) }
        }
        regressionTerms.formIntersection(sheet.columns.map(\.id))
        if !numeric.contains(where: { $0.id == regressionWeightID }) { regressionWeightID = nil }
        if !otherNumeric.contains(where: { $0.id == poissonFrequencyID }) { poissonFrequencyID = nil }
        if method == .poisson, regressionWeightID == firstID || regressionWeightID == poissonFrequencyID { regressionWeightID = nil }
        if !otherNumeric.contains(where: { $0.id == logisticTrialsID }) { logisticTrialsID = otherNumeric.first?.id }
        if !otherNumeric.contains(where: { $0.id == logisticFrequencyID }) { logisticFrequencyID = nil }
        updateLogisticInputs()
        oneSampleColumns.formIntersection(numeric.map(\.id))
        marginalPlotSettings.sanitize(for: sheet)
        scatterPlotSettings.sanitize(for: sheet)
        binned.sanitize(for: sheet)
        bubble.sanitize(for: sheet)
        outlierGroups.formIntersection(sheet.columns.map(\.id))
        outlierColumns.formIntersection(numeric.map(\.id))
        histogram.sanitize(for: sheet)
        pcaColumns.formIntersection(numeric.map(\.id))
        factorColumns.formIntersection(numeric.map(\.id))
        clusterColumns.formIntersection(numeric.map(\.id))
        itemColumns.formIntersection(numeric.map(\.id))
        nonparametricColumns.formIntersection(numeric.map(\.id))
        nonnormalColumns.formIntersection(numeric.map(\.id))
        nonnormalSixpackForm.columns.formIntersection(numeric.map(\.id))
        distributionForm.columns.formIntersection(numeric.map(\.id))
        reliabilityDistributionForm.selected.formIntersection(numeric.map(\.id))
        intervalDistributionForm.warrantyColumns.formIntersection(numeric.map(\.id))
        intervalOverviewForm.input.warrantyColumns.formIntersection(numeric.map(\.id))
        reliabilityOverviewForm.input.selected.formIntersection(numeric.map(\.id))
        reliabilityLifeTestForm.overview.input.selected.formIntersection(numeric.map(\.id))
        intervalLifeTestForm.overview.input.warrantyColumns.formIntersection(numeric.map(\.id))
        let warrantyColumns = [\WarrantyPredictionFields.Form.start, \.end, \.frequency, \.estimates, \.production]
        for key in warrantyColumns where !numeric.contains(where: { $0.id == warrantyPredictionForm[keyPath: key] }) {
            warrantyPredictionForm[keyPath: key] = nil
        }
        automatedCapabilityForm.columns.formIntersection(numeric.map(\.id))
        normalCapabilityForm.columns.formIntersection(numeric.map(\.id))
        betweenWithinForm.columns.formIntersection(numeric.map(\.id))
        sixpackForm.columns.formIntersection(numeric.map(\.id))
        normalSixpackForm.columns.formIntersection(numeric.map(\.id))
        johnsonInputs.formIntersection(numeric.map(\.id))
        if normalCapabilityForm.identifier == firstID || !sheet.columns.contains(where: { $0.id == normalCapabilityForm.identifier }) {
            normalCapabilityForm.identifier = sheet.columns.first { ($0.kind == .numeric || $0.kind == .text) && $0.id != firstID }?.id
        }
        if betweenWithinForm.identifier == firstID || !sheet.columns.contains(where: { $0.id == betweenWithinForm.identifier }) {
            betweenWithinForm.identifier = normalCapabilityForm.identifier
        }
        if sixpackForm.identifier == firstID || !sheet.columns.contains(where: { $0.id == sixpackForm.identifier }) {
            sixpackForm.identifier = normalCapabilityForm.identifier
        }
        if normalSixpackForm.identifier == firstID || !sheet.columns.contains(where: { $0.id == normalSixpackForm.identifier }) {
            normalSixpackForm.identifier = normalCapabilityForm.identifier
        }
        if nonnormalSixpackForm.identifier == firstID || !sheet.columns.contains(where: { $0.id == nonnormalSixpackForm.identifier }) {
            nonnormalSixpackForm.identifier = normalCapabilityForm.identifier
        }
        if distributionForm.identifier == firstID || !sheet.columns.contains(where: { $0.id == distributionForm.identifier }) {
            distributionForm.identifier = normalCapabilityForm.identifier
        }
        if automatedCapabilityForm.identifier == firstID || !sheet.columns.contains(where: { $0.id == automatedCapabilityForm.identifier }) {
            automatedCapabilityForm.identifier = normalCapabilityForm.identifier
        }
        discriminantColumns.formIntersection(numeric.map(\.id))
        if !sheet.columns.contains(where: { $0.id == discriminantGroupID }) { discriminantGroupID = nil }
        kMeansColumns.formIntersection(numeric.map(\.id))
        if !numeric.contains(where: { $0.id == kMeansInitialID }) { kMeansInitialID = nil }
        initialFactorLoadings.formIntersection(numeric.map(\.id))
        if !numeric.contains(where: { $0.id == factorPriorID }) { factorPriorID = nil }
        oneWayColumns.formIntersection(numeric.map(\.id))
        additionalSamples.formIntersection(numeric.map(\.id))
        nestedResponses.formIntersection(numeric.map(\.id))
        orderedNestedFactors.removeAll { id in !sheet.columns.contains(where: { $0.id == id }) || nestedResponses.contains(id) }
        updateNestedCandidate()
        if !sheet.columns.contains(where: { $0.id == oneWayGroupID && $0.id != firstID }) {
            oneWayGroupID = sheet.columns.first(where: { $0.id != firstID })?.id
        }
        if secondID == firstID || !numeric.contains(where: { $0.id == secondID }) {
            secondID = numeric.first(where: { $0.id != firstID })?.id
        }
        if !otherNumeric.contains(where: { $0.id == sampleSizeID }) { sampleSizeID = otherNumeric.first?.id }
        if !labels.contains(where: { $0.id == labelID }) { labelID = labels.first?.id }
        updateGroups()
    }

    private func updateLogisticInputs() {
        if method == .binaryLine, !linePredictors.contains(where: { $0.id == linePredictorID }) {
            linePredictorID = linePredictors.first?.id
        }
        updateModelTerms()
    }

    private func updateGroups() {
        let values = groupValues
        groupA = values.first
        groupB = values.dropFirst().first
        if !friedmanBlocks.contains(where: { $0.id == friedmanBlockID }) { friedmanBlockID = friedmanBlocks.first?.id }
    }

    private var testsMean: Bool { method != .one || testOneSampleMean }
    private var usesTSummary: Bool { method.isTest && tSampleLayout == .summary }

    private var allowsNoInputColumn: Bool {
        usesTSummary || method == .heatmap || method == .barChart || method == .pareto || method == .fishbone || categoryPlotVerb != nil || method == .acceptanceSampling || method == .variableAcceptanceSampling || method == .toleranceSampleSize
            || method == .demonstrationTestPlan || method == .estimationTestPlan || method == .acceleratedTestPlan
            || method == .oneProportion || method == .twoProportions || method == .oneVariance || method == .twoVariances
            || method == .onePoissonRate || method == .twoPoissonRates || method == .oneZ
            || method == .distributionPlot || method.powerMethod != nil || (method == .normalTolerance && normalToleranceForm.input == .summary)
    }

    private func tSummaryFields(_ sample: Binding<TSampleSummary>, title: String) -> some View {
        GroupBox(title) {
            VStack(alignment: .leading, spacing: 8) {
                field("Объём выборки", text: sample.count, hint: "20")
                field("Среднее", text: sample.mean, hint: "3,5")
                field("Стандартное отклонение", text: sample.deviation, hint: "1,2")
            }
        }
    }

    private var oneZFields: some View {
        Group {
            Picker("Входные данные", selection: $oneZ.summarized) {
                Text("Числовые столбцы").tag(false)
                Text("Объём и выборочное среднее").tag(true)
            }
            if oneZ.summarized {
                field("Объём выборки", text: $oneZ.count, hint: "20")
                field("Выборочное среднее", text: $oneZ.mean, hint: "16,46")
            } else {
                selectVariables("Выборки", in: $oneZ.columns)
            }
            field("Известное стандартное отклонение σ", text: $oneZ.sigma, hint: "2,6")
            field("Среднее при H₀", text: $oneZ.hypothesis, hint: "Необязательно")
            field("Уровень доверия, %", text: $oneZ.confidence, hint: "95")
            Picker("Альтернатива", selection: $oneZ.alternative) {
                Text("Двусторонняя (≠)").tag(Alternative.twoSided)
                Text("Меньше (<)").tag(Alternative.less)
                Text("Больше (>)").tag(Alternative.greater)
            }
            if !oneZ.summarized {
                ForEach(TTestPlots.Kind.allCases, id: \.self) { kind in
                    Toggle(kind.title, isOn: Binding(
                        get: { oneZ.graphs.contains(kind) },
                        set: { active in
                            if active { oneZ.graphs.insert(kind) } else { oneZ.graphs.remove(kind) }
                        }
                    ))
                }
            }
        }
    }

    private var onePoissonRateFields: some View {
        Group {
            Picker("Входные данные", selection: $onePoissonRate.summarized) {
                Text("Столбцы подсчётов").tag(false)
                Text("Объём и число событий").tag(true)
            }
            if onePoissonRate.summarized {
                field("Объём выборки", text: $onePoissonRate.count, hint: "30")
                field("Всего событий", text: $onePoissonRate.events, hint: "598")
            } else {
                selectVariables("Выборки", in: $onePoissonRate.columns)
                Toggle("Использовать столбцы частот", isOn: $onePoissonRate.useFrequencies)
                if onePoissonRate.useFrequencies {
                    ForEach(numeric.filter { onePoissonRate.columns.contains($0.id) }) { sample in
                        columnPicker("Частоты для \(sample.name)", selection: Binding(
                            get: { onePoissonRate.frequencies[sample.id] },
                            set: { onePoissonRate.frequencies[sample.id] = $0 }
                        ), columns: numeric, emptyLabel: "Выберите столбец")
                    }
                }
            }
            field("Длительность наблюдения", text: $onePoissonRate.length, hint: "1 или по одному числу через пробел")
            field("Интенсивность при H₀", text: $onePoissonRate.hypothesis, hint: "Необязательно")
            field("Уровень доверия, %", text: $onePoissonRate.confidence, hint: "95")
            Picker("Альтернатива", selection: $onePoissonRate.alternative) {
                Text("Двусторонняя (≠)").tag(Alternative.twoSided)
                Text("Меньше (<)").tag(Alternative.less)
                Text("Больше (>)").tag(Alternative.greater)
            }
            Picker("Метод расчёта", selection: $onePoissonRate.normalApproximation) {
                Text("Точный").tag(false)
                Text("Нормальное приближение").tag(true)
            }
        }
    }

    private var outlierFields: some View {
        Group {
            selectVariables("Переменные", in: $outlierColumns)
            DisclosureGroup("Группы") {
                selectVariables("Группировать по", in: $outlierGroups,
                                candidates: sheet.columns.filter { !outlierColumns.contains($0.id) })
            }
            Picker("Критерий", selection: $outlierMethod) {
                ForEach(OutlierTest.Method.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            field("Уровень значимости", text: $outlierAlpha, hint: "0,05")
            Picker("Проверяемый выброс", selection: $outlierAlternative) {
                Text("Наименьшее или наибольшее значение").tag(Alternative.twoSided)
                Text("Наименьшее значение").tag(Alternative.less)
                Text("Наибольшее значение").tag(Alternative.greater)
            }
            Toggle("График выбросов", isOn: $outlierGraph)
            DisclosureGroup("Сохранение индикаторов") {
                field("Выходные столбцы", text: $outlierStorage, hint: "C4 C5")
            }
        }
    }

    private var normalityFields: some View {
        Group {
            columnPicker("Переменная", selection: $firstID, columns: numeric, emptyLabel: "Выберите столбец")
            Picker("Критерий", selection: $normalityMethod) {
                ForEach(NormalityTest.Method.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            DisclosureGroup("Вероятностный график") {
                Picker("Шкала Y", selection: $normalityScale) {
                    ForEach(NormalityTest.Scale.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                field("Опорные процентили через пробел", text: $normalityPercentiles,
                      hint: normalityScale == .probability ? "0,1 0,5 0,9" : "10 50 90")
                if !normalityPercentiles.isEmpty {
                    Toggle("Подписать процентили на оси X", isOn: $normalityLabels)
                }
            }
        }
    }

    private var oneVarianceFields: some View {
        Group {
            Picker("Входные данные", selection: $oneVariance.summarized) {
                Text("Столбцы").tag(false)
                Text("Объём и оценка разброса").tag(true)
            }
            Picker("Показатель", selection: $oneVariance.standardDeviation) {
                Text("Стандартное отклонение").tag(true)
                Text("Дисперсия").tag(false)
            }
            if oneVariance.summarized {
                field("Объём выборки", text: $oneVariance.count, hint: "50")
                field(oneVariance.standardDeviation ? "Выборочное стандартное отклонение" : "Выборочная дисперсия",
                      text: $oneVariance.estimate, hint: "0,9")
            } else {
                selectVariables("Выборки", in: $oneVariance.columns)
            }
            field("Значение при H₀", text: $oneVariance.hypothesis, hint: "Необязательно")
            field("Уровень доверия, %", text: $oneVariance.confidence, hint: "95")
            Picker("Альтернатива", selection: $oneVariance.alternative) {
                Text("Двусторонняя (≠)").tag(Alternative.twoSided)
                Text("Меньше (<)").tag(Alternative.less)
                Text("Больше (>)").tag(Alternative.greater)
            }
        }
    }

    private var oneProportionFields: some View {
        Group {
            Picker("Входные данные", selection: $oneProportion.summarized) {
                Text("Столбцы").tag(false)
                Text("Число событий и испытаний").tag(true)
            }
            if oneProportion.summarized {
                field("Число испытаний", text: $oneProportion.trials, hint: "1000")
                field("Число событий", text: $oneProportion.events, hint: "87")
            } else {
                let candidates = sheet.columns.filter { $0.kind != .dateSerial }
                selectVariables("Выборки", in: $oneProportion.columns, candidates: candidates)
                    .onChange(of: oneProportion.columns) { _, _ in oneProportion.event = nil }
                let levels = candidates.filter { oneProportion.columns.contains($0.id) }.map {
                    Set($0.values).subtracting([.missing])
                }
                let common = levels.first.map { first in levels.dropFirst().reduce(first) { $0.intersection($1) } } ?? []
                let events = common.sorted { $0.text.localizedStandardCompare($1.text) == .orderedAscending }
                Picker("Событие", selection: $oneProportion.event) {
                    Text("Последний уровень столбца").tag(Cell?.none)
                    ForEach(events, id: \.self) { Text($0.text).tag(Optional($0)) }
                }
            }
            field("Доля при H₀", text: $oneProportion.hypothesis, hint: "Необязательно")
            field("Уровень доверия, %", text: $oneProportion.confidence, hint: "95")
            Picker("Альтернатива", selection: $oneProportion.alternative) {
                Text("Двусторонняя (≠)").tag(Alternative.twoSided)
                Text("Меньше (<)").tag(Alternative.less)
                Text("Больше (>)").tag(Alternative.greater)
            }
            Picker("Метод расчёта", selection: $oneProportion.method) {
                ForEach(OneProportion.Method.allCases, id: \.self) { method in
                    Text(method == .blaker && oneProportion.alternative != .twoSided
                         ? OneProportion.Method.clopperPearson.title + " (по умолчанию)" : method.title).tag(method)
                }
            }
            if oneProportion.method == .wilson {
                Toggle("Поправка на непрерывность", isOn: $oneProportion.correction)
            }
        }
    }

    private var proportionFields: some View {
        twoSampleFields($proportions)
    }

    private var twoPoissonRateFields: some View {
        Group {
            twoSampleFields($twoPoissonRates.samples, counts: true)
            if twoPoissonRates.samples.layout != .summary {
                Toggle("Использовать столбцы частот", isOn: $twoPoissonRates.useFrequencies)
                if twoPoissonRates.useFrequencies {
                    let stacked = twoPoissonRates.samples.layout == .stacked
                    columnPicker(stacked ? "Частоты" : "Частоты первой выборки",
                                 selection: $twoPoissonRates.firstFrequency, columns: numeric, emptyLabel: "Выберите столбец")
                    if !stacked {
                        columnPicker("Частоты второй выборки", selection: $twoPoissonRates.secondFrequency,
                                     columns: numeric, emptyLabel: "Выберите столбец")
                    }
                }
            }
            field("Длительность в первой выборке", text: $twoPoissonRates.firstLength, hint: "1")
            field("Длительность во второй выборке", text: $twoPoissonRates.secondLength, hint: "Как в первой")
        }
    }

    private var twoVariancesFields: some View {
        let layout = twoVariances.layout
        return Group {
            Picker("Входные данные", selection: $twoVariances.layout) {
                ForEach(TwoSampleInputs.Layout.allCases, id: \.self) { layout in
                    Text(layout == .summary ? "Сводные данные" : layout.rawValue).tag(layout)
                }
            }
            Picker("Показатель", selection: $twoVariances.standardDeviation) {
                Text("Стандартное отклонение").tag(true)
                Text("Дисперсия").tag(false)
            }
            if layout == .summary {
                let spread = twoVariances.standardDeviation ? "Стандартное отклонение" : "Дисперсия"
                field("Объём первой выборки", text: $twoVariances.firstCount, hint: "20")
                field("\(spread) первой выборки", text: $twoVariances.firstSpread, hint: "8,2")
                field("Объём второй выборки", text: $twoVariances.secondCount, hint: "20")
                field("\(spread) второй выборки", text: $twoVariances.secondSpread, hint: "12,4")
            } else {
                let stacked = layout == .stacked
                columnPicker(stacked ? "Значения" : "Первая выборка", selection: $twoVariances.first, columns: numeric)
                columnPicker(stacked ? "Группы" : "Вторая выборка", selection: $twoVariances.second,
                             columns: (stacked ? sheet.columns : numeric).filter { $0.id != twoVariances.first })
                Toggle("Использовать F-тест", isOn: $twoVariances.useF)
            }
            field("Отношение при H₀", text: $twoVariances.hypothesis, hint: "1")
            field("Уровень доверия, %", text: $twoVariances.confidence, hint: "95")
            Picker("Альтернатива", selection: $twoVariances.alternative) {
                Text("Двусторонняя (≠)").tag(Alternative.twoSided)
                Text("Меньше (<)").tag(Alternative.less)
                Text("Больше (>)").tag(Alternative.greater)
            }
            Toggle("Сводный график", isOn: $twoVariances.summaryPlot)
            if layout != .summary {
                Toggle("Гистограммы выборок", isOn: $twoVariances.histograms)
                Toggle("График отдельных значений", isOn: $twoVariances.individualPlot)
            }
        }
    }

    private var equalVariancesFields: some View {
        Group {
            Picker("Входные данные", selection: $equalVariances.unstacked) {
                Text("Отклик и факторы").tag(false)
                Text("Выборки в отдельных столбцах").tag(true)
            }
            if equalVariances.unstacked {
                selectVariables("Выборки", in: $equalVariances.selected)
            } else {
                columnPicker("Отклик", selection: $equalVariances.response, columns: numeric)
                selectVariables("Факторы", in: $equalVariances.selected,
                                candidates: sheet.columns.filter { $0.id != equalVariances.response })
            }
            field("Уровень доверия, %", text: $equalVariances.confidence, hint: "95")
            Toggle("Критерий для нормального распределения", isOn: $equalVariances.normal)
            Toggle("Сводный график", isOn: $equalVariances.summary)
            Toggle("График отдельных наблюдений", isOn: $equalVariances.individual)
            Toggle("Диаграмма размаха", isOn: $equalVariances.box)
        }
    }

    private func twoSampleFields(_ inputs: Binding<TwoSampleInputs>, counts: Bool = false) -> some View {
        let data = inputs.wrappedValue
        let units = counts ? "Наблюдений" : "Испытаний"
        return Group {
            Picker("Входные данные", selection: inputs.layout) {
                ForEach(TwoSampleInputs.Layout.allCases, id: \.self) {
                    Text(counts && $0 == .summary ? "Число наблюдений и событий" : $0.rawValue).tag($0)
                }
            }
            if data.layout == .summary {
                field("\(units) в первой выборке", text: inputs.firstTrials, hint: counts ? "40" : "80")
                field("Событий в первой выборке", text: inputs.firstEvents, hint: counts ? "9983" : "72")
                field("\(units) во второй выборке", text: inputs.secondTrials, hint: counts ? "40" : "100")
                field("Событий во второй выборке", text: inputs.secondEvents, hint: counts ? "10291" : "79")
            } else {
                let separate = data.layout == .separate
                let columns = separate ? sheet.columns.filter { $0.kind != .dateSerial } : sheet.columns
                columnPicker(separate ? "Первая выборка" : "Значения",
                             selection: inputs.first, columns: counts ? numeric : columns)
                columnPicker(separate ? "Вторая выборка" : "Группы", selection: inputs.second,
                             columns: (counts && separate ? numeric : columns).filter { $0.id != data.first })
            }
            field("Разность при H₀", text: inputs.difference, hint: "0")
            field("Уровень доверия, %", text: inputs.confidence, hint: "95")
            Picker("Альтернатива", selection: inputs.alternative) {
                Text("Двусторонняя (≠)").tag(Alternative.twoSided)
                Text("Меньше (<)").tag(Alternative.less)
                Text("Больше (>)").tag(Alternative.greater)
            }
            Toggle(counts ? "Общая оценка интенсивности для Z" : "Общая оценка доли для Z", isOn: inputs.pooled)
        }
    }

    private var variableAcceptanceFields: some View {
        Group {
            Picker("Действие", selection: $variableAcceptanceForm.creates) {
                Text("Рассчитать план").tag(true)
                Text("Сравнить планы").tag(false)
            }
            specificationFields($variableAcceptanceForm)
            if !variableAcceptanceForm.creates {
                field("Объёмы выборок", text: $variableAcceptanceForm.sizes, hint: "104 120")
                field("Критические расстояния k", text: $variableAcceptanceForm.distances, hint: "3,55750")
            }
            Picker("Единицы качества", selection: $variableAcceptanceForm.unit) {
                ForEach(AcceptanceSampling.Unit.allCases, id: \.self) { unit in
                    Text(unit.title(for: .binomial)).tag(unit)
                }
            }
            let scale = variableAcceptanceForm.unit.scale
            field("Приемлемый уровень (AQL)", text: $variableAcceptanceForm.aql, hint: (0.0001 * scale).formatted())
            field("Браковочный уровень (RQL)", text: $variableAcceptanceForm.rql, hint: (0.0003 * scale).formatted())
            if variableAcceptanceForm.creates {
                field("Риск поставщика, %", text: $variableAcceptanceForm.alpha, hint: "5")
                field("Риск потребителя, %", text: $variableAcceptanceForm.beta, hint: "10")
            }
            field("Объём партии", text: $variableAcceptanceForm.lot, hint: "Необязательно")
            field("Дополнительные уровни", text: $variableAcceptanceForm.additional, hint: "Через пробел")
            Toggle("Кривая приёмки (OC)", isOn: $variableAcceptanceForm.oc)
            Toggle("Кривая выходного качества (AOQ)", isOn: $variableAcceptanceForm.aoq)
            Toggle("Кривая объёма контроля (ATI)", isOn: $variableAcceptanceForm.ati)
            if variableAcceptanceForm.allowsRegion {
                Toggle("Область приёмки", isOn: $variableAcceptanceForm.region)
            }
            Toggle("Кривые в одном отчёте", isOn: $variableAcceptanceForm.oneGraph)
        }
    }

    private var acceptanceDecisionFields: some View {
        Group {
            columnPicker("Столбец измерений", selection: $firstID, columns: numeric)
            field("Критическое расстояние k", text: $acceptanceDecisionForm.k, hint: "3,44914")
            specificationFields($acceptanceDecisionForm)
        }
    }

    private func specificationFields(_ form: Binding<VariableAcceptanceForm>) -> some View {
        Group {
            field("Нижняя граница допуска", text: form.lower, hint: "Необязательно")
            field("Верхняя граница допуска", text: form.upper, hint: "Необязательно")
            field("Историческая сигма", text: form.sigma, hint: "Необязательно")
            if form.wrappedValue.allowsRegion { Toggle("Метод Уоллиса", isOn: form.wallis) }
        }
    }

    private var acceptanceSamplingFields: some View {
        Group {
            Picker("Действие", selection: $acceptanceSamplingForm.creates) {
                Text("Рассчитать план").tag(true)
                Text("Сравнить планы").tag(false)
            }
            Picker("Распределение", selection: $acceptanceSamplingForm.model) {
                ForEach(AcceptanceSampling.Model.allCases, id: \.self) { model in
                    Text(model.title).tag(model)
                }
            }
            Picker("Единицы качества", selection: $acceptanceSamplingForm.unit) {
                ForEach(AcceptanceSampling.Unit.allCases, id: \.self) { unit in
                    Text(unit.title(for: acceptanceSamplingForm.model)).tag(unit)
                }
            }
            if !acceptanceSamplingForm.creates {
                field("Объёмы выборок", text: $acceptanceSamplingForm.sizes, hint: "52 25")
                field("Приёмочные числа", text: $acceptanceSamplingForm.counts, hint: "2 1")
            }
            let scale = acceptanceSamplingForm.unit.scale
            field("Приемлемый уровень (AQL)", text: $acceptanceSamplingForm.aql, hint: (0.015 * scale).formatted())
            field("Браковочный уровень (RQL)", text: $acceptanceSamplingForm.rql, hint: (0.10 * scale).formatted())
            if acceptanceSamplingForm.creates {
                field("Риск поставщика, %", text: $acceptanceSamplingForm.alpha, hint: "5")
                field("Риск потребителя, %", text: $acceptanceSamplingForm.beta, hint: "10")
                field("Верхний предел риска поставщика, %", text: $acceptanceSamplingForm.upperAlpha, hint: "Необязательно")
                field("Верхний предел риска потребителя, %", text: $acceptanceSamplingForm.upperBeta, hint: "Необязательно")
            }
            field("Объём партии", text: $acceptanceSamplingForm.lot,
                  hint: acceptanceSamplingForm.model == .hypergeometric ? "Обязательно" : "5000")
            field("Дополнительные уровни", text: $acceptanceSamplingForm.levels, hint: "Через пробел")
            Toggle("Кривая приёмки (OC)", isOn: $acceptanceSamplingForm.oc)
            Toggle("Кривая выходного качества (AOQ)", isOn: $acceptanceSamplingForm.aoq)
            Toggle("Кривая объёма контроля (ATI)", isOn: $acceptanceSamplingForm.ati)
            Toggle("Кривые в одном отчёте", isOn: $acceptanceSamplingForm.oneGraph)
        }
    }

    private var acceleratedTestPlanFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Распределение", selection: $acceleratedTestPlanForm.distribution) {
                ForEach(AcceleratedTestPlan.Distribution.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("Связь с нагрузкой", selection: $acceleratedTestPlanForm.relationship) {
                ForEach(AcceleratedTestPlan.Relationship.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("Оценить", selection: $acceleratedTestPlanForm.reliability) {
                Text("Надёжность к заданному времени").tag(true)
                Text("Процентиль времени до отказа").tag(false)
            }
            let reliability = acceleratedTestPlanForm.reliability
            field(reliability ? "Время для оценки надёжности" : "Оцениваемый процентиль, %",
                  text: $acceleratedTestPlanForm.target, hint: reliability ? "360" : "10")
            Picker("Рассчитать", selection: $acceleratedTestPlanForm.findsSampleSize) {
                Text("Стандартные ошибки").tag(false)
                Text("Объёмы выборок").tag(true)
            }
            if acceleratedTestPlanForm.findsSampleSize {
                field(reliability ? "Точность, п. п." : "Точность", text: $acceleratedTestPlanForm.values, hint: reliability ? "10" : "20")
                Picker("Граница точности", selection: $acceleratedTestPlanForm.bound) {
                    ForEach(AcceleratedTestPlan.Bound.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                field("Уровень доверия, %", text: $acceleratedTestPlanForm.confidence, hint: "95")
                Toggle("Двусторонний интервал", isOn: $acceleratedTestPlanForm.twoSided)
            } else {
                field("Доступно изделий", text: $acceleratedTestPlanForm.values, hint: "100")
            }
            Divider()
            acceleratedModelFields
            Divider()
            acceleratedStressFields
        }
    }

    private var acceleratedModelFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            if acceleratedTestPlanForm.distribution != .exponential {
                let shape = acceleratedTestPlanForm.distribution == .weibull
                field(shape ? "Параметр формы" : "Параметр масштаба", text: $acceleratedTestPlanForm.shape, hint: "3,5")
                Toggle("Параметр известен", isOn: $acceleratedTestPlanForm.knownShape)
            }
            Picker("Коэффициенты модели", selection: $acceleratedTestPlanForm.coefficientInput) {
                ForEach(AcceleratedTestPlanForm.CoefficientInput.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if acceleratedTestPlanForm.usesIntercept {
                field("Константа", text: $acceleratedTestPlanForm.intercept, hint: "−2,30114")
            }
            if acceleratedTestPlanForm.usesSlope {
                field("Наклон", text: $acceleratedTestPlanForm.slope, hint: "0,231511")
            }
            if acceleratedTestPlanForm.coefficientInput != .coefficients {
                field("Первый процентиль, %", text: $acceleratedTestPlanForm.firstPercent, hint: "0,5")
                field("Время первого процентиля", text: $acceleratedTestPlanForm.firstTime, hint: "90")
                field("Нагрузка первого процентиля", text: $acceleratedTestPlanForm.firstStress, hint: "50")
            }
            if acceleratedTestPlanForm.coefficientInput == .twoPoints {
                field("Второй процентиль, %", text: $acceleratedTestPlanForm.secondPercent, hint: "70")
                field("Время второго процентиля", text: $acceleratedTestPlanForm.secondTime, hint: "90")
                field("Нагрузка второго процентиля", text: $acceleratedTestPlanForm.secondStress, hint: "125")
            }
        }
    }

    private var acceleratedStressFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            field("Рабочая нагрузка", text: $acceleratedTestPlanForm.designStress, hint: "45")
            field("Испытательные нагрузки", text: $acceleratedTestPlanForm.testStresses, hint: "85 105 125")
            Picker("Доли изделий", selection: $acceleratedTestPlanForm.allocationInput) {
                ForEach(AcceleratedTestPlanForm.AllocationInput.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if acceleratedTestPlanForm.allocationInput != .search {
                field("Доли по нагрузкам, %", text: $acceleratedTestPlanForm.allocations, hint: "60 10 30")
            }
            if acceleratedTestPlanForm.allocationInput != .fixed {
                field("Шаг поиска", text: $acceleratedTestPlanForm.step, hint: "0,05")
                field("Число лучших планов", text: $acceleratedTestPlanForm.bestCount, hint: "3")
            }
            Picker("Цензурирование", selection: $acceleratedTestPlanForm.censoring) {
                ForEach(EstimationTestPlanForm.CensoringMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            let mode = acceleratedTestPlanForm.censoring
            if mode != .none {
                if !mode.right {
                    field("Число инспекций по нагрузкам", text: $acceleratedTestPlanForm.inspectionCounts, hint: "3")
                }
                if mode == .equalLogTime {
                    field("Первые инспекции по нагрузкам", text: $acceleratedTestPlanForm.firstTimes, hint: "30 30 30")
                }
                let failures = mode == .rightFailures || mode == .equalFailures
                field(failures ? "Доли отказов по нагрузкам, %" : "Сроки по нагрузкам",
                      text: $acceleratedTestPlanForm.censorValues, hint: failures ? "10 30 70" : "90 90 90")
            }
        }
    }

    private var estimationTestPlanFields: some View {
        Group {
            Picker("Распределение", selection: $estimationTestPlanForm.distribution) {
                ForEach(EstimationTestPlan.Distribution.allCases, id: \.self) { distribution in
                    Text(distribution.title).tag(distribution)
                }
            }
            estimationPlanningFields
            Picker("Оценить", selection: $estimationTestPlanForm.estimatesReliability) {
                Text("Процентиль времени до отказа").tag(false)
                Text("Вероятность безотказной работы").tag(true)
            }
            let reliability = estimationTestPlanForm.estimatesReliability
            field(reliability ? "Контрольное время" : "Оцениваемый процентиль, %",
                  text: $estimationTestPlanForm.target, hint: reliability ? "1000" : "10")
            Picker("Граница точности", selection: $estimationTestPlanForm.bound) {
                ForEach(EstimationTestPlan.Bound.allCases, id: \.self) { bound in
                    Text(bound.title).tag(bound)
                }
            }
            field(reliability ? "Точность, процентные пункты" : "Точность",
                  text: $estimationTestPlanForm.precisions, hint: reliability ? "5" : "100 200 300")
            field("Уровень доверия, %", text: $estimationTestPlanForm.confidence, hint: "95")
            Toggle("Двусторонний интервал", isOn: $estimationTestPlanForm.twoSided)
            estimationCensoringFields
        }
    }

    private var estimationPlanningFields: some View {
        Group {
            if estimationTestPlanForm.distribution == .exponential {
                Picker("Исходные значения", selection: $estimationTestPlanForm.exponentialPlanningMode) {
                    Text("Параметр масштаба").tag(EstimationTestPlanForm.PlanningMode.parameters)
                    Text("Один процентиль").tag(EstimationTestPlanForm.PlanningMode.percentile)
                }
            } else {
                Picker("Исходные значения", selection: $estimationTestPlanForm.planningMode) {
                    ForEach(EstimationTestPlanForm.PlanningMode.allCases.filter { $0 != .percentile }, id: \.self) { mode in
                        Text(estimationPlanningTitle(mode)).tag(mode)
                    }
                }
            }
            if estimationTestPlanForm.usesLocation {
                field(estimationTestPlanForm.distribution.parameterTitle, text: $estimationTestPlanForm.location, hint: "1000")
            }
            if estimationTestPlanForm.usesShape {
                field(estimationTestPlanForm.distribution == .weibull ? "Параметр формы" : "Параметр масштаба",
                      text: $estimationTestPlanForm.shape, hint: "1,3")
                Toggle("Параметр известен", isOn: $estimationTestPlanForm.knownShape)
            }
            if estimationTestPlanForm.activePlanning != .parameters {
                field("Первый процентиль, %", text: $estimationTestPlanForm.firstPercent, hint: "12")
                field("Время первого процентиля", text: $estimationTestPlanForm.firstTime, hint: "500")
            }
            if estimationTestPlanForm.activePlanning == .twoPercentiles {
                field("Второй процентиль, %", text: $estimationTestPlanForm.secondPercent, hint: "20")
                field("Время второго процентиля", text: $estimationTestPlanForm.secondTime, hint: "1000")
            }
        }
    }

    private func estimationPlanningTitle(_ mode: EstimationTestPlanForm.PlanningMode) -> String {
        let distribution = estimationTestPlanForm.distribution
        if mode == .shapeAndPercentile { return distribution == .weibull ? "Форма и процентиль" : "Масштаб и процентиль" }
        if mode == .locationAndPercentile { return distribution.parameterTitle + " и процентиль" }
        return mode.rawValue
    }

    private var estimationCensoringFields: some View {
        Group {
            Picker("Цензурирование", selection: $estimationTestPlanForm.censoring) {
                ForEach(EstimationTestPlanForm.CensoringMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            let mode = estimationTestPlanForm.censoring
            if mode.right {
                Toggle("Группы из столбцов", isOn: $estimationTestPlanForm.usesColumns)
                if estimationTestPlanForm.usesColumns {
                    selectVariables("Столбцы цензурирования", in: $estimationTestPlanForm.censorColumns, candidates: numeric)
                    selectVariables("Столбцы долей групп, %", in: $estimationTestPlanForm.weightColumns, candidates: numeric)
                } else {
                    field(mode == .rightTime ? "Время цензурирования" : "Доля отказов, %",
                          text: $estimationTestPlanForm.rightValues, hint: mode == .rightTime ? "1000" : "20")
                }
            } else if mode != .none {
                field("Число инспекций", text: $estimationTestPlanForm.inspections, hint: "3")
                if mode == .equalFailures {
                    field("Всего отказов, %", text: $estimationTestPlanForm.totalFailures, hint: "60")
                } else {
                    if mode == .equalLogTime {
                        field("Первая инспекция", text: $estimationTestPlanForm.firstInspection, hint: "250")
                    }
                    field("Последняя инспекция", text: $estimationTestPlanForm.lastInspection, hint: "1000")
                }
            }
        }
    }

    private var demonstrationTestPlanFields: some View {
        Group {
            Picker("Найти", selection: $demonstrationTestPlanForm.hasSampleSizes) {
                Text("Время испытания").tag(true)
                Text("Объём выборки").tag(false)
            }
            if demonstrationTestPlanForm.hasSampleSizes {
                field("Объёмы выборок", text: $demonstrationTestPlanForm.sizes, hint: "3 5")
            } else {
                field("Время на изделие", text: $demonstrationTestPlanForm.times, hint: "2000")
            }
            field("Допустимо отказов", text: $demonstrationTestPlanForm.failures, hint: "0 1")
            Picker("Распределение", selection: $demonstrationTestPlanForm.distribution) {
                ForEach(DemonstrationTestPlan.Distribution.allCases, id: \.self) { distribution in
                    Text(distribution.title).tag(distribution)
                }
            }
            if demonstrationTestPlanForm.distribution != .exponential {
                field(demonstrationTestPlanForm.distribution == .weibull ? "Параметр формы" : "Параметр масштаба",
                      text: $demonstrationTestPlanForm.assumed, hint: "1,3")
            }
            Picker("Цель испытания", selection: $demonstrationTestPlanForm.criterion) {
                ForEach(DemonstrationTestPlanForm.Criterion.allCases, id: \.self) { criterion in
                    Text(criterion.title(for: demonstrationTestPlanForm.distribution)).tag(criterion)
                }
            }
            let criterion = demonstrationTestPlanForm.criterion
            let goalLabel = criterion == .percentile ? "Процентиль, %" : "Целевое значение"
            let goalHint = criterion == .percentile ? "1" : criterion == .reliability ? "0,99" : "1000"
            field(goalLabel, text: $demonstrationTestPlanForm.goal, hint: goalHint)
            if criterion == .reliability || criterion == .percentile {
                field("Контрольное время", text: $demonstrationTestPlanForm.goalTime, hint: "2000")
            }
            field("Уровень доверия, %", text: $demonstrationTestPlanForm.confidence, hint: "95")
            Toggle("График вероятности прохождения", isOn: $demonstrationTestPlanForm.showGraph)
            if demonstrationTestPlanForm.showGraph {
                Toggle("Совместить кривые для разного числа отказов", isOn: $demonstrationTestPlanForm.overlay)
                field("Минимум оси улучшения", text: $demonstrationTestPlanForm.xMinimum, hint: "Автоматически")
                field("Максимум оси улучшения", text: $demonstrationTestPlanForm.xMaximum, hint: "Автоматически")
            }
        }
    }

    private var toleranceSampleSizeFields: some View {
        Group {
            Picker("Найти", selection: $toleranceSampleSizeForm.findsSampleSize) {
                Text("Размер выборки").tag(true)
                Text("Максимальное покрытие").tag(false)
            }
            if toleranceSampleSizeForm.findsSampleSize {
                field("Макс. покрытие, %", text: $toleranceSampleSizeForm.coverages, hint: "96 97")
            } else {
                field("Размеры выборки", text: $toleranceSampleSizeForm.sizes, hint: "50 100")
            }
            field("Мин. покрытие, %", text: $toleranceSampleSizeForm.minimum, hint: "95")
            field("Уровень доверия, %", text: $toleranceSampleSizeForm.confidence, hint: "95")
            field("Вероятность превышения, %", text: $toleranceSampleSizeForm.errorProbability, hint: "5")
            Picker("Границы", selection: $toleranceSampleSizeForm.side) {
                ForEach(ToleranceIntervals.Side.allCases) { side in Text(side.title).tag(side) }
            }
        }
    }

    @ViewBuilder private func toleranceFields(nonnormal: Bool) -> some View {
        let form = nonnormal ? $nonnormalToleranceForm : $normalToleranceForm
        Picker("Данные", selection: form.input) {
            ForEach(ToleranceForm.Input.allCases.filter { !nonnormal || $0 != .summary }) { input in
                Text(input.rawValue).tag(input)
            }
        }
        switch form.wrappedValue.input {
        case .one:
            columnPicker("Столбец измерений", selection: $firstID, columns: numeric)
        case .many:
            selectVariables("Столбцы измерений", in: form.columns)
        case .summary:
            field("Размер выборки", text: form.sampleSize, hint: "")
            field("Среднее", text: form.mean, hint: "")
            field("Стандартное отклонение", text: form.sigma, hint: "")
        }
        if nonnormal {
            Picker("Распределение", selection: form.distribution) {
                ForEach(ToleranceIntervals.distributions, id: \.self) { distribution in
                    Text(distribution.title).tag(Optional(distribution))
                }
                Text("Непараметрический метод").tag(CapabilityDistribution?.none)
            }
        }
        field("Покрытие, %", text: form.coverage, hint: "95")
        field("Уровень доверия, %", text: form.confidence, hint: "95")
        Picker("Границы", selection: form.side) {
            ForEach(ToleranceIntervals.Side.allCases) { side in Text(side.title).tag(side) }
        }
        if form.wrappedValue.input != .summary { Toggle("Показать графики", isOn: form.plot) }
    }

    private func runTolerance(nonnormal: Bool) {
        let form = nonnormal ? nonnormalToleranceForm : normalToleranceForm
        let source = sheet
        do {
            let options = try form.options(nonnormal: nonnormal)
            if form.input == .summary {
                let input = try form.summary()
                startAnalysis {
                    try ToleranceIntervals.fit(count: input.count, mean: input.mean, sigma: input.sigma, options: options,
                                                cancellation: Task.checkCancellation).report(in: source)
                }
                return
            }
            let columns = numeric.filter { form.input == .many ? form.columns.contains($0.id) : $0.id == firstID }
            guard !columns.isEmpty else { throw SigmaError.invalid("Выберите хотя бы один числовой столбец.") }
            startAnalyses {
                try columns.map { try ToleranceIntervals.fit($0, options: options, cancellation: Task.checkCancellation).report(in: source) }
            }
        } catch { self.error = error.localizedDescription }
    }

    private var categoricalChartFields: some View {
        let categories = sheet.columns.filter { $0.kind != .dateSerial }
        let heatmap = method == .heatmap
        return Group {
            columnPicker(heatmap ? "Столбцы" : "Категории", selection: $chartCategoriesID,
                         columns: categories.filter { $0.id != chartSeriesID },
                         emptyLabel: "Выберите столбец")
            columnPicker(heatmap ? "Строки" : "Ряды", selection: $chartSeriesID,
                         columns: categories.filter { $0.id != chartCategoriesID },
                         emptyLabel: heatmap ? "Выберите столбец" : "Без разбиения")
            Picker("Показатель", selection: $chartStatistic) {
                ForEach(HeatmapAnalysis.Statistic.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            columnPicker("Измерения", selection: $chartResponseID, columns: chartStatistic.needsNumeric ? numeric : categories,
                         emptyLabel: chartStatistic == .count ? "Количество строк" : "Выберите столбец")
            if heatmap {
                field("Центр шкалы", text: $heatmapCenter, hint: "Автоматически")
            } else if chartSeriesID != nil {
                Picker("Расположение рядов", selection: $barChartStacked) {
                    Text("Рядом").tag(false)
                    Text("С накоплением").tag(true)
                }
                .pickerStyle(.segmented)
            }
        }
    }

    private var usesSummaryChartFields: Bool {
        method == .heatmap || method == .barChart || method == .pareto || method == .fishbone || method == .processRunChart || method.timeWeighted != nil || method.multivariateControlChart != nil
    }

    @ViewBuilder private var summaryChartFields: some View {
        if method == .pareto { paretoFields }
        else if method == .fishbone { FishboneFields(columns: sheet.columns.filter { $0.kind == .text }, form: $fishbone) }
        else if method == .processRunChart || method.timeWeighted != nil { processChartFields }
        else if method.multivariateControlChart != nil { multivariateControlFields }
        else { categoricalChartFields }
    }

    private var multivariateControlFields: some View {
        Group {
            selectVariables("Переменные", in: $generalizedVarianceColumns,
                            candidates: numeric.filter { $0.id != generalizedVarianceGroup })
            columnPicker("Метки подгрупп", selection: $generalizedVarianceGroup,
                         columns: sheet.columns.filter { !generalizedVarianceColumns.contains($0.id) },
                         emptyLabel: "Одинаковый размер")
            if generalizedVarianceGroup == nil {
                field("Строк в подгруппе", text: $generalizedVarianceSize,
                      hint: method == .hotellingChart || method == .multivariateEWMAChart
                          ? "1 для отдельных наблюдений" : "Укажите размер")
            }
            if method == .generalizedVarianceChart || method == .multivariateEWMAChart {
                field("Номер исторической матрицы", text: $generalizedVarianceCovariance, hint: "Оценить по данным")
            }
            if method == .multivariateEWMAChart {
                field("Вес", text: $mewmaWeight, hint: "0,1")
                field("Средняя длина серии (ARL)", text: $mewmaARL, hint: "200")
                field("Исторические средние", text: $mewmaMeans, hint: "По порядку переменных")
            }
        }
    }

    private func runMultivariateControlChart(_ chart: MultivariateControlChart.Method) {
        do {
            let columns = numeric.filter { generalizedVarianceColumns.contains($0.id) }
            let grouping: MultivariateControlChart.Grouping
            if let group = sheet.columns.first(where: { $0.id == generalizedVarianceGroup }) {
                grouping = .identifiers(group)
            } else {
                grouping = .size(try integer(generalizedVarianceSize, name: "Размер подгруппы"))
            }
            let raw = generalizedVarianceCovariance.trimmingCharacters(in: .whitespacesAndNewlines)
            let useMatrix = !raw.isEmpty && (chart == .variance || chart == .mewma)
            let matrixID = useMatrix ? try integer(raw, name: "Номер исторической матрицы") : nil
            var options = MultivariateControlChart.EWMAOptions()
            if chart == .mewma {
                options.weight = try optionalNumber(mewmaWeight, name: "Вес") ?? options.weight
                options.averageRunLength = try optionalNumber(mewmaARL, name: "Средняя длина серии") ?? options.averageRunLength
                let means = mewmaMeans.split(whereSeparator: \.isWhitespace)
                if !means.isEmpty { options.historicalMeans = try means.map { try number(String($0), name: "Среднее") } }
            }
            let source = sheet, configuration = options
            startAnalysis {
                try MultivariateControlChart.report(in: source, columns: columns, grouping: grouping, method: chart,
                                                    historicalCovariance: matrixID, ewma: configuration,
                                                    cancellation: Task.checkCancellation)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private var processChartFields: some View {
        Group {
            subgroupFields(input: $processChartInput, size: $processChartSize, identifier: $processChartIdentifier,
                           columns: $processChartColumns)
            if let weighted = method.timeWeighted {
                field(weighted.usesCusumPlan ? "Цель" : "Историческое среднее", text: $weightedChartTarget,
                      hint: weighted.usesCusumPlan ? "0" : "Оценить")
                field("Историческое σ", text: $weightedChartSigma, hint: "Оценить")
                if weighted.usesCusumPlan {
                    field("Порог h", text: $cusumWidth, hint: "4")
                    field(weighted == .vMask ? "Наклон k" : "Поправка k", text: $cusumAllowance, hint: "0,5")
                    if weighted == .vMask {
                        field("Центр маски", text: $maskOrigin, hint: "Последняя подгруппа")
                        field("Условный размер подгруппы", text: $maskSubgroupSize, hint: "Фактический")
                    }
                } else if weighted == .zone {
                    field("Веса зон 1–4", text: $zoneWeights, hint: "0 2 4 8")
                    Toggle("Сбрасывать сумму после сигнала", isOn: $zoneReset)
                } else {
                    if weighted == .ewma {
                        field("Вес", text: $ewmaWeight, hint: "0,2")
                    } else {
                        field("Длина окна", text: $movingAverageChartLength, hint: "3")
                    }
                    field("Множитель контрольных границ", text: $weightedChartWidth, hint: "3")
                }
            } else {
                Picker("Показатель подгруппы", selection: $processChartSummary) {
                    ForEach(ProcessRunChart.Summary.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            }
        }
    }

    private func runProcessChart() {
        do {
            let input = try capabilityGrouping(processChartInput, size: processChartSize, identifier: processChartIdentifier)
            let columns = processChartInput == .acrossRows ? numeric.filter { processChartColumns.contains($0.id) }
                : numeric.filter { $0.id == firstID }
            let source = sheet
            if let weighted = method.timeWeighted {
                var options = TimeWeightedCharts.Options()
                options.target = try optionalNumber(weightedChartTarget, name: "Цель")
                options.sigma = try optionalNumber(weightedChartSigma, name: "Историческое σ")
                if weighted.usesCusumPlan {
                    options.width = try optionalNumber(cusumWidth, name: "Порог h")
                    options.allowance = try optionalNumber(cusumAllowance, name: "Параметр k") ?? options.allowance
                    if weighted == .vMask {
                        if !maskOrigin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            options.maskOrigin = try integer(maskOrigin, name: "Центр маски")
                        }
                        if !maskSubgroupSize.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            options.maskSubgroupSize = try integer(maskSubgroupSize, name: "Условный размер подгруппы")
                        }
                    }
                } else if weighted == .zone {
                    options.zoneReset = zoneReset
                    let weights = zoneWeights.split(whereSeparator: \.isWhitespace)
                    if !weights.isEmpty {
                        options.zoneWeights = try weights.map { try number(String($0), name: "Вес зоны") }
                    }
                } else {
                    options.width = try optionalNumber(weightedChartWidth, name: "Множитель контрольных границ")
                    if weighted == .ewma {
                        options.weight = try optionalNumber(ewmaWeight, name: "Вес") ?? options.weight
                    } else if !movingAverageChartLength.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        options.length = try integer(movingAverageChartLength, name: "Длина окна")
                    }
                }
                let configuration = options
                startAnalysis {
                    try TimeWeightedCharts.report(in: source, columns: columns, grouping: input, method: weighted,
                                                  options: configuration, cancellation: Task.checkCancellation)
                }
                return
            }
            let grouping: ProcessRunChart.Subgroups
            switch input {
            case .size(let size): grouping = .blocks(size)
            case .identifiers(let column): grouping = .identifiers(column)
            case .acrossRows: grouping = .rows
            }
            let summary = processChartSummary
            startAnalysis {
                try ProcessRunChart.report(in: source, columns: columns, subgroups: grouping, summary: summary,
                                           cancellation: Task.checkCancellation)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private var extraMeasurementResponses: Binding<Set<String>> {
        method.isSubgroupChart ? $extraSubgroupResponseIDs : $extraIndividualResponseIDs
    }

    private var measurementAnnotations: [Column] {
        if method.isSubgroupChart && measurementLayout == .rows {
            return sheet.columns.filter { !subgroupResponseIDs.contains($0.id) }
        }
        return sheet.columns.filter { $0.id != firstID && !extraMeasurementResponses.wrappedValue.contains($0.id) }
    }

    @ViewBuilder private var defaultInputFields: some View {
        if method == .histogram { histogramFields }
        else if categoryPlotVerb != nil { categoryPlotFields }
        else if method.isMeasurementChart {
            if method.isSubgroupChart {
                Picker("Расположение данных", selection: $measurementLayout) {
                    ForEach(MeasurementLayout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
            if method.isSubgroupChart && measurementLayout == .rows {
                selectVariables("Столбцы измерений", in: $subgroupResponseIDs, candidates: inputColumns)
            } else {
                columnPicker(inputLabel, selection: $firstID, columns: inputColumns)
                if inputColumns.count > 1 {
                    DisclosureGroup("Дополнительные карты") {
                        selectVariables("Измерения для отдельных карт", in: extraMeasurementResponses,
                                        candidates: inputColumns.filter { $0.id != firstID })
                    }
                }
            }
        }
        else { columnPicker(inputLabel, selection: $firstID, columns: inputColumns) }
    }

    private var categoryPlotVerb: String? {
        switch method {
        case .intervalPlot: "INTPLOT"
        case .boxplot: "BOXPLOT"
        case .individualPlot: "INDPLOT"
        case .dotPlot: "DOTPLOT"
        default: nil
        }
    }

    private var categoryPlotFields: some View {
        Group {
            selectVariables("Измерения", in: categoryPlotBinding.responses, candidates: sheet.columns.filter { $0.kind != .text })
            selectVariables("Группировка", in: method == .dotPlot ? dotPlotGroupSelection : categoryPlotBinding.groups,
                            candidates: sheet.columns.filter { !categoryPlot.responses.contains($0.id) })
            if method == .dotPlot && orderedDotGroups.count > 1 {
                Text("Порядок групп: от внешней к внутренней").font(.callout.weight(.medium)).accessibilityAddTraits(.isHeader)
                ForEach(Array(orderedDotGroups.enumerated()), id: \.element) { index, id in
                    let name = sheet.columns.first(where: { $0.id == id }).map { "\($0.id)  \($0.name)" } ?? id
                    HStack {
                        Text(name)
                        Spacer()
                        Button("Выше", systemImage: "arrow.up") { moveDotGroup(at: index, offset: -1) }
                            .disabled(index == 0)
                            .accessibilityLabel("Переместить \(name) выше, позиция \(index + 1) из \(orderedDotGroups.count)")
                        Button("Ниже", systemImage: "arrow.down") { moveDotGroup(at: index, offset: 1) }
                            .disabled(index == orderedDotGroups.count - 1)
                            .accessibilityLabel("Переместить \(name) ниже, позиция \(index + 1) из \(orderedDotGroups.count)")
                    }
                }
            }
            if categoryPlot.responses.count > 1 {
                Picker("Переменные", selection: categoryPlotBinding.layout) {
                    ForEach(IntervalPlotInputs.Layout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
            if method == .dotPlot && Self.canOrderDotVariables(responseCount: categoryPlot.responses.count,
                groupCount: orderedDotGroups.count, overlay: categoryPlot.layout == .overlay,
                hasPanels: !categoryPlot.by.isEmpty, stack: dotPlot.stack) {
                VStack(alignment: .leading) {
                    Text("Уровень переменных на шкале").font(.callout.weight(.medium))
                    Picker("Уровень переменных на шкале", selection: Binding(
                        get: { dotPlot.variablesLast ?? false }, set: { dotPlot.variablesLast = $0 })) {
                        Text("Внешний").tag(false)
                        Text("Внутренний").tag(true)
                    }.pickerStyle(.radioGroup).labelsHidden()
                }
            }
            selectVariables("Панели по категориям", in: categoryPlotBinding.by, candidates: sheet.columns.filter {
                !categoryPlot.responses.contains($0.id) && !categoryPlot.groups.contains($0.id)
            })
            if !categoryPlot.by.isEmpty {
                Toggle("Отдельный график на категорию", isOn: categoryPlotBinding.splitBy)
            }
            categoryPanelArrangementFields
            if method == .dotPlot || sheet.columns.filter({ categoryPlot.responses.contains($0.id) }).allSatisfy({ $0.kind == .numeric }),
               categoryPlot.responses.count > 1 || !categoryPlot.by.isEmpty {
                Toggle("Общая шкала значений", isOn: categoryPlotBinding.sameY)
            }
            if categoryPlot.responses.count > 1 {
                Toggle("Отдельные частоты для каждой переменной", isOn: categoryPlotBinding.separateFrequencies)
            }
            if categoryPlot.responses.count > 1 && categoryPlot.separateFrequencies {
                ForEach(sheet.columns.filter { categoryPlot.responses.contains($0.id) }) { response in
                    columnPicker("Частоты для «" + response.name + "»", selection: Binding(
                        get: { categoryPlot.frequenciesByResponse[response.id] },
                        set: { categoryPlotBinding.frequenciesByResponse.wrappedValue[response.id] = $0 }
                    ), columns: numeric, emptyLabel: "Выберите столбец")
                }
            } else {
                columnPicker("Частоты", selection: categoryPlotBinding.frequency, columns: numeric, emptyLabel: "Без частот")
            }
            if method == .intervalPlot {
                intervalBarFields
            } else if method == .dotPlot {
                Picker("Задать интервалы", selection: $dotPlot.intervalInput) {
                    ForEach(DotIntervalInput.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                switch dotPlot.intervalInput {
                case .count:
                    field(dotPlot.intervalInput.rawValue, text: $dotPlot.intervals, hint: "Авто, число или диапазон: 3 7")
                case .boundaries:
                    field(dotPlot.intervalInput.rawValue, text: $dotPlot.boundaries, hint: "3,1:15,1/0,2")
                case .centers:
                    field(dotPlot.intervalInput.rawValue, text: $dotPlot.centers, hint: "3,2:15/0,2")
                }
                if !categoryPlot.groups.isEmpty {
                    Toggle("Наложить группы", isOn: $dotPlot.stack)
                    Toggle("Исключить группы с пропусками", isOn: Binding(
                        get: { dotPlot.omitMissing ?? false }, set: { dotPlot.omitMissing = $0 }))
                }
                rememberedBrushPicker($dotPlot.brush)
                field("Заголовок графика", text: Binding(get: { dotPlot.title ?? "" }, set: { dotPlot.title = $0 }), hint: "По умолчанию")
                dotPlotAnnotations("Подзаголовок", add: "Добавить подзаголовок",
                                   first: Binding(get: { dotPlot.subtitle ?? "" }, set: { dotPlot.subtitle = $0 }),
                                   extra: Binding(get: { dotPlot.extraSubtitles ?? [] }, set: { dotPlot.extraSubtitles = $0.isEmpty ? nil : $0 }))
                dotPlotAnnotations("Сноска", add: "Добавить сноску",
                                   first: Binding(get: { dotPlot.footnote ?? "" }, set: { dotPlot.footnote = $0 }),
                                   extra: Binding(get: { dotPlot.extraFootnotes ?? [] }, set: { dotPlot.extraFootnotes = $0.isEmpty ? nil : $0 }))
                field("Подпись оси X", text: Binding(get: { dotPlot.xLabel ?? "" }, set: { dotPlot.xLabel = $0 }), hint: "Имя переменной")
                field("Подпись оси Y", text: Binding(get: { dotPlot.yLabel ?? "" }, set: { dotPlot.yLabel = $0 }), hint: "Имя группы")
            } else {
                if method == .individualPlot {
                    graphBrushPicker
                    Toggle("Смещать точки", isOn: categoryPlotBinding.jitterPoints)
                    if categoryPlot.jitterPoints {
                        field("Смещение по X", text: categoryPlotBinding.jitterX, hint: "Доля ширины от 0 до 1")
                        field("Смещение по Y", text: categoryPlotBinding.jitterY, hint: "Доля высоты от 0 до 1")
                    }
                }
                Toggle("Показывать средние", isOn: categoryPlotBinding.showMean)
                Toggle("Соединять средние", isOn: categoryPlotBinding.connectMeans)
            }
        }
    }

    private var orderedDotGroups: [String] {
        let columns = sheet.columns.filter { !dotPlot.category.responses.contains($0.id) }.map(\.id)
        return Self.orderedDotPlotGroups(selected: dotPlot.category.groups, saved: dotPlot.groupOrder, columns: columns)
    }

    private var dotPlotGroupSelection: Binding<Set<String>> {
        Binding(get: { dotPlot.category.groups.subtracting(dotPlot.category.responses) }, set: { visible in
            let groups = Self.dotPlotSelection(current: dotPlot.category.groups, visible: visible,
                                               responses: dotPlot.category.responses)
            dotPlot.groupOrder = Self.orderedDotPlotGroups(selected: groups, saved: dotPlot.groupOrder,
                                                           columns: sheet.columns.map(\.id))
            dotPlot.category.groups = groups
        })
    }

    private func moveDotGroup(at index: Int, offset: Int) {
        let groups = orderedDotGroups
        let destination = index + offset
        guard groups.indices.contains(index), groups.indices.contains(destination) else { return }
        dotPlot.groupOrder = Self.reorderDotPlotGroups(selected: dotPlot.category.groups, saved: dotPlot.groupOrder,
                                                      columns: sheet.columns.map(\.id), first: groups[index],
                                                      second: groups[destination])
    }

    private var intervalBarFields: some View {
        Group {
            Picker("Вид интервала", selection: categoryPlotBinding.standardError) {
                Text("Доверительный интервал").tag(false)
                Text("Стандартная ошибка").tag(true)
            }
            if categoryPlot.standardError {
                field("Множитель стандартной ошибки", text: categoryPlotBinding.multiplier, hint: "1")
            } else {
                field("Уровень доверия, %", text: categoryPlotBinding.confidence, hint: "95")
                Toggle("Поправка Бонферрони", isOn: categoryPlotBinding.bonferroni)
            }
            Picker("Сторона интервала", selection: categoryPlotBinding.side) {
                Text("Двусторонний").tag(Alternative.twoSided)
                Text("От среднего вниз").tag(Alternative.less)
                Text("От среднего вверх").tag(Alternative.greater)
            }
            Toggle("Объединять дисперсии групп", isOn: categoryPlotBinding.pooled)
        }
    }

    @ViewBuilder
    private var categoryPanelArrangementFields: some View {
        let byVariable = categoryPlot.responses.count > 1 && categoryPlot.layout == .panels
        let byCategory = !categoryPlot.by.isEmpty && !categoryPlot.splitBy
        if byVariable && byCategory {
            Picker("Порядок панелей", selection: categoryPlotBinding.panelVariablesFirst) {
                Text("Сначала измерение").tag(true)
                Text("Сначала категория").tag(false)
            }
        }
        if byVariable || byCategory {
            field("Строки панелей", text: categoryPlotBinding.panelRows, hint: "Авто")
            field("Столбцы панелей", text: categoryPlotBinding.panelColumns, hint: "Авто")
            field("Промежуток между панелями", text: categoryPlotBinding.panelMargin, hint: "От 0 до 0,25")
        }
    }

    private var histogramPrimary: Binding<String?> {
        Binding(get: { histogram.primary ?? numeric.first?.id }, set: { histogram.primary = $0 })
    }

    private var histogramFields: some View {
        Group {
            Picker("Измерения", selection: $histogram.multiple) {
                Text("Один столбец").tag(false)
                Text("Несколько столбцов").tag(true)
            }
            if histogram.multiple {
                selectVariables("Столбцы данных", in: $histogram.columns)
            } else {
                columnPicker("Столбец данных", selection: histogramPrimary, columns: numeric)
            }

            Toggle("Нормальные кривые на общей шкале плотности", isOn: $histogram.normalFit)
            Picker("Интервалы", selection: $histogram.intervals) {
                ForEach(HistogramIntervals.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if histogram.intervals == .boundaries {
                field("Границы интервалов", text: $histogram.boundaryText, hint: "0 10 20 30")
            } else if histogram.intervals == .column {
                columnPicker("Столбец границ", selection: $histogram.boundaryColumn, columns: numeric,
                             emptyLabel: "Выберите столбец")
            }

            DisclosureGroup("Группировка") {
                ForEach(histogram.groups.indices, id: \.self) { index in
                    let chosen = histogram.groups.enumerated().filter { $0.offset != index }.compactMap(\.element)
                    let candidates = sheet.columns.filter { !chosen.contains($0.id) }
                    columnPicker("Группа \(index + 1)", selection: $histogram.groups[index], columns: candidates,
                                 emptyLabel: "Не задана")
                }
                if histogram.groups.contains(where: { $0 != nil }) {
                    Toggle("Исключить группы с пропусками", isOn: $histogram.omitMissingGroups)
                }
            }
        }
        .onChange(of: histogram.multiple) { _, multiple in
            if multiple, histogram.columns.isEmpty, let id = histogramPrimary.wrappedValue { histogram.columns.insert(id) }
        }
    }

    private func runHistogram() {
        let source = sheet
        let primary = histogramPrimary.wrappedValue
        let columns = numeric.filter { histogram.multiple ? histogram.columns.contains($0.id) : $0.id == primary }
        let groups = histogram.groups.compactMap { id in source.columns.first { $0.id == id } }
        let omitMissing = histogram.omitMissingGroups && !groups.isEmpty
        let fit: HistogramAnalysis.NormalFit? = histogram.normalFit ? .init() : nil
        do {
            let binning: HistogramAnalysis.Binning
            switch histogram.intervals {
            case .automatic:
                binning = .automatic
            case .boundaries:
                let tokens = histogram.boundaryText.split { $0.isWhitespace || $0 == ";" }
                binning = .boundaries(try tokens.map { try number(String($0), name: "Границы интервалов") })
            case .column:
                guard let column = numeric.first(where: { $0.id == histogram.boundaryColumn }) else {
                    throw SigmaError.invalid("Выберите столбец границ.")
                }
                binning = .column(column)
            }
            startAnalyses {
                try HistogramAnalysis.reports(in: source, columns: columns, groups: groups, binning: binning,
                                              omitMissingGroups: omitMissing, normalFit: fit, includeSummary: true,
                                              cancellation: Task.checkCancellation)
            }
        } catch { self.error = error.localizedDescription }
    }

    private var paretoFields: some View {
        let categories = sheet.columns.filter { $0.kind != .dateSerial }
        return Group {
            columnPicker("Дефекты", selection: $paretoDefectID, columns: categories, emptyLabel: "Выберите столбец")
            columnPicker("Частоты", selection: $paretoFrequencyID, columns: numeric.filter { $0.id != paretoDefectID },
                         emptyLabel: "Подсчитать наблюдения")
            columnPicker("Группы", selection: $paretoByID, columns: categories.filter {
                $0.id != paretoDefectID && $0.id != paretoFrequencyID
            }, emptyLabel: "Без разбиения")
            if paretoByID != nil {
                Picker("Размещение", selection: $paretoLayout) {
                    ForEach(ParetoAnalysis.Layout.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            }
            field("Объединить после, %", text: $paretoCutoff, hint: "Показать все")
            Toggle("Накопленная доля", isOn: $paretoShowCumulative)
            DisclosureGroup("Подписи диаграммы") {
                field("Заголовок", text: $paretoTitle, hint: "Диаграмма Парето")
                field("Ось X", text: $paretoXAxis, hint: "Дефект")
                field("Ось Y", text: $paretoYAxis, hint: "Частота")
            }
        }
    }

    private func run() {
        if let task = analysisTask { task.cancel(); return }
        if usesTSummary || method == .one { runTCommand(); return }
        if method == .oneZ { runOneZ(); return }
        if method == .twoPoissonRates { runTwoPoissonRates(); return }
        if method == .onePoissonRate { runOnePoissonRate(); return }
        if method == .oneVariance { runOneVariance(); return }
        if method == .twoVariances { runTwoVariances(); return }
        if method == .equalVariances { runEqualVariances(); return }
        if method == .transpose {
            let ids = sheet.columns.filter { transposeInputs.contains($0.id) }.map(\.id)
            guard !ids.isEmpty else { error = "Выберите исходные столбцы."; return }
            var lines = ["TRANSPOSE " + ids.joined(separator: " ")]
            if let transposeNames { lines.append("VARNAMES " + transposeNames) }
            if transposeAppend { lines.append("AFTER") }
            onWorksheetCommand(lines.joined(separator: ";\n") + ".", method.rawValue)
            return
        }
        if method == .probabilityPlot {
            let inputs = numeric.filter { probabilityPlot.inputs.contains($0.id) }.map(\.id)
            let groups = sheet.columns.filter { probabilityPlot.groups.contains($0.id) && !inputs.contains($0.id) }.map(\.id)
            guard !inputs.isEmpty, groups.count <= 3 else {
                error = "Выберите измерения и до трёх столбцов группировки."
                return
            }
            var lines = ["PPLOT " + inputs.joined(separator: " "), probabilityPlot.distribution.rawValue,
                         probabilityPlot.scale.rawValue]
            if probabilityPosition.wrappedValue != .medianRank { lines.append(probabilityPosition.wrappedValue.command) }
            let frequencies = probabilityPlot.frequency.map { [$0] }
                ?? (inputs.count > 1 ? inputs.compactMap { probabilityPlot.frequencies[$0] } : [])
            guard probabilityPlot.frequency != nil || frequencies.isEmpty || frequencies.count == inputs.count else {
                error = "Выберите частоты для каждого измерения или укажите один общий столбец."
                return
            }
            if !frequencies.isEmpty { lines.append("FREQUENCY " + frequencies.joined(separator: " ")) }
            if !groups.isEmpty {
                let columns = groups.joined(separator: " ")
                lines += ["SYMBOL " + columns, "FITD " + columns]
            }
            if probabilityPlot.overlay && inputs.count > 1 { lines.append("OVERLAY") }
            if !probabilityPlot.intervals { lines.append("NOCI") }
            if probabilityPlot.distribution.hasThreshold && !probabilityPlot.adjustsThreshold {
                lines.append("UATHRESHOLD")
            }
            do {
                let supplied = try probabilityPlot.distribution.parameterHeaders.map { parameter in
                    let key = probabilityPlot.distribution.rawValue + " " + parameter
                    return try optionalNumber(probabilityPlot.historical[key, default: ""], name: parameter)
                }
                if supplied.contains(where: { $0 != nil }) {
                    let arguments = supplied.map { $0.map { String($0) } ?? "*" }
                    lines.append("HPARAMETERS " + arguments.joined(separator: " "))
                }
            } catch {
                self.error = error.localizedDescription
                return
            }
            let selectedRows = workspace.brushedRows(for: sheet)
            do {
                lines += try Self.marginalRowCommands(probabilityPlot.rowNumbers ?? "", exclude: probabilityPlot.excludeRows ?? false,
                                                      hasBrush: probabilityPlot.brush != nil, condition: probabilityPlot.rowCondition)
            } catch { self.error = error.localizedDescription; return }
            if let brush = probabilityPlot.brush {
                guard brush.matches(sheet: sheet, rows: selectedRows) else {
                    error = Self.staleBrushMessage
                    return
                }
                lines += [brush.mode, "BRUSHED"]
            }
            runAnalysisCommand(lines, brushedRows: selectedRows)
            return
        }
        if method == .empiricalCDF {
            let ids = sheet.columns.filter { $0.kind != .text && ecdf.inputs.contains($0.id) }.map(\.id)
            let groups = sheet.columns.filter { ecdf.groups.contains($0.id) }.map(\.id)
            guard !ids.isEmpty, groups.count <= 3 else { error = "Выберите переменные и до трёх столбцов группировки."; return }
            let selectedRows = workspace.brushedRows(for: sheet)
            if let brush = ecdf.brush, !brush.matches(sheet: sheet, rows: selectedRows) {
                error = Self.staleBrushMessage
                return
            }
            var lines = ["ECDF " + ids.joined(separator: " "), ecdf.percent ? "PERCENT" : "PROBABILITY"]
            if !groups.isEmpty || ecdf.fit.isEmpty { lines.append((["CONNECT"] + groups).joined(separator: " ")) }
            if let frequency = ecdf.frequency { lines.append("FREQUENCY " + frequency) }
            if ecdf.overlay { lines.append("OVERLAY") }
            do {
                let panels = sheet.columns.filter { ecdf.panels?.contains($0.id) == true }.map(\.id)
                if ecdf.panelVariables == true || !panels.isEmpty {
                    let split = ecdf.splitPanels == true && !panels.isEmpty
                    if split {
                        if ecdf.panelVariables == true { lines.append("PANEL") }
                        lines.append((["SEPARATE"] + panels).joined(separator: " "))
                        if ecdf.hideSeparateSubtitle == true { lines.append("NOSEPSUBTITLE") }
                    } else {
                        lines.append((["PANEL"] + panels).joined(separator: " "))
                    }
                    if !split && ids.count > 1 && !ecdf.overlay && !panels.isEmpty, let first = ecdf.panelVariablesFirst {
                        lines.append(first ? "VFIRST" : "VLAST")
                    }
                    if (!split || ecdf.panelVariables == true) && (!(ecdf.panelRows ?? "").isEmpty || !(ecdf.panelColumns ?? "").isEmpty) {
                        let rows = try integer(ecdf.panelRows ?? "", name: "Строки панелей")
                        let columns = try integer(ecdf.panelColumns ?? "", name: "Столбцы панелей")
                        lines.append("RC \(rows) \(columns)")
                    }
                    if (!split || ecdf.panelVariables == true) && !(ecdf.panelMargin ?? "").isEmpty {
                        lines.append("MARGIN \(try number(ecdf.panelMargin ?? "", name: "Промежуток между панелями"))")
                    }
                }
                lines += try Self.marginalLabelCommands(title: ecdf.title, x: nil, y: nil,
                                                        subtitles: [ecdf.subtitle1, ecdf.subtitle2] + (ecdf.extraSubtitles ?? []).map(Optional.some),
                                                        footnotes: [ecdf.footnote1, ecdf.footnote2] + (ecdf.extraFootnotes ?? []).map(Optional.some))
                lines += try Self.ecdfAxisLabelCommands(axis: 1, text: ecdf.xLabel, column: ecdf.xLabelColumn, sheet: sheet)
                lines += try Self.ecdfAxisLabelCommands(axis: 2, text: ecdf.yLabel, column: ecdf.yLabelColumn, sheet: sheet)
                lines += try Self.marginalReferenceCommands([ecdf.xReferences, ecdf.yReferences])
                if ecdf.majorGrid == false { lines.append("NOGRID") }
                if ecdf.noFrame == true { lines.append("NOFRAME") }
                let sameAxes = [(1, ecdf.sameX), (2, ecdf.sameY)].compactMap { $0.1 == true ? String($0.0) : nil }
                if !sameAxes.isEmpty { lines.append("SAME " + sameAxes.joined(separator: " ")) }
                lines += try Self.marginalScaleCommands([ecdf.xMinimum, ecdf.xMaximum, ecdf.yMinimum, ecdf.yMaximum])
                lines += try Self.ecdfTickCommands([ecdf.xTicks, ecdf.yTicks])
                lines += try Self.marginalMajorTickCommands([ecdf.xMajorTickCount, ecdf.yMajorTickCount], ticks: [ecdf.xTicks, ecdf.yTicks])
                lines += try Self.marginalMinorTickCommands([ecdf.xMinorTickCount, ecdf.yMinorTickCount], grid: [ecdf.xMinorGrid ?? false, ecdf.yMinorGrid ?? false])
                lines += try Self.marginalLowDisplayCommands([ecdf.xLowDisplay ?? [true, true, true, false], ecdf.yLowDisplay ?? [true, true, true, false]])
                lines += try Self.marginalHighDisplayCommands([ecdf.xHighDisplay ?? [true, false, false, false], ecdf.yHighDisplay ?? [true, false, false, false]])
                lines += try Self.marginalRowCommands(ecdf.rowNumbers ?? "", exclude: ecdf.excludeRows ?? false,
                                                      hasBrush: ecdf.brush != nil, condition: ecdf.rowCondition)
            } catch { self.error = error.localizedDescription; return }
            if !ecdf.fit.isEmpty {
                lines += ["DISTRIBUTION", ecdf.fit]
                do {
                    if ecdf.fit == "NORMAL" {
                        let mean = try optionalNumber(ecdf.historicalMean ?? "", name: "Среднее")
                        let deviation = try optionalNumber(ecdf.historicalStDev ?? "", name: "Стандартное отклонение")
                        lines += try Self.ecdfHistoricalCommands(mean: mean, deviation: deviation)
                    } else if let family = CapabilityDistribution(rawValue: ecdf.fit), family != .foldedNormal {
                        let values = try family.parameters.map { parameter in
                            let key = family.rawValue + " " + parameter.rawValue
                            return try optionalNumber(ecdf.historicalParameters?[key] ?? "", name: parameter.rawValue)
                        }
                        lines += try Self.ecdfHistoricalCommands(values: values, parameters: family.parameters)
                    }
                    let percentages = try ecdf.percentiles.split(whereSeparator: \.isWhitespace).map {
                        try number(String($0), name: "Процентили")
                    }
                    let values = try ecdf.referenceValues.split(whereSeparator: \.isWhitespace).map {
                        try number(String($0), name: "Значения X")
                    }
                    if !percentages.isEmpty { lines.append("PTILES " + percentages.map { String($0) }.joined(separator: " ")) }
                    if !values.isEmpty { lines += ["PTILES " + values.map { String($0) }.joined(separator: " "), "DVALUE"] }
                } catch { self.error = error.localizedDescription; return }
            }
            if let brush = ecdf.brush { lines += [brush.mode, "BRUSHED"] }
            runAnalysisCommand(lines, brushedRows: selectedRows)
            return
        }
        if method == .distributionPlot {
            do {
                var lines = ["DPLOT"] + (try distributionPlot.primary.commands(number: number))
                if distributionPlot.compares {
                    lines += try distributionPlot.comparison.commands(number: number)
                    if distributionPlot.separates { lines.append("SEPARATE") }
                }
                runAnalysisCommand(lines)
            } catch { self.error = error.localizedDescription }
            return
        }
        if method == .binnedScatterPlot {
            runBinnedScatter()
            return
        }
        if method == .bubblePlot {
            runBubblePlot()
            return
        }
        if method == .linePlot {
            do { runAnalysisCommand(try linePlot.command(in: sheet)) }
            catch { self.error = error.localizedDescription }
            return
        }
        if method == .areaGraph {
            runAreaGraph()
            return
        }
        if method == .scatter3D || method == .surfacePlot3D {
            runScatter3D(surface: method == .surfacePlot3D)
            return
        }
        if method == .contourPlot {
            runContourPlot()
            return
        }
        if method == .parallelCoordinates {
            runParallelCoordinates()
            return
        }
        if method == .correlogram {
            runCorrelogram()
            return
        }
        if method == .marginalPlot || method == .scatterPlot {
            guard let y = pairedPlot.y, let x = pairedPlot.x,
                  inputColumns.contains(where: { $0.id == y }), inputColumns.contains(where: { $0.id == x }) else {
                error = "Выберите столбцы для осей X и Y."
                return
            }
            let command = method == .scatterPlot ? "PLOT" : "MARGPLOT"
            var lines = ["\(command) \(y) * \(x)"]
            if method == .marginalPlot {
                lines.append("OPTION \(pairedPlot.style.rawValue)")
                if pairedPlot.style == .histogram && pairedPlot.histogramLabels == true { lines.append("HLABEL") }
                if pairedPlot.margins != .both { lines.append("MARGIN \(pairedPlot.margins.rawValue)") }
            } else {
                let groups = sheet.columns.filter { pairedPlot.groups.contains($0.id) && $0.id != x && $0.id != y }
                guard groups.count <= 3 else {
                    error = "Выберите не более трёх столбцов группировки."
                    return
                }
                do { lines += try GraphBuilder.scatterDisplayCommands(groups: groups.map(\.id), fittedLine: pairedPlot.regression,
                    types: pairedPlot.symbolType, colors: pairedPlot.symbolColor, sizes: pairedPlot.symbolSize, sheet: sheet) }
                catch { self.error = error.localizedDescription; return }
            }
            do {
                if method == .marginalPlot && [pairedPlot.symbolType, pairedPlot.symbolColor, pairedPlot.symbolSize].contains(where: { !($0 ?? "").isEmpty }) {
                    lines.append("SYMBOL")
                    if let type = pairedPlot.symbolType, !type.isEmpty { lines.append("TYPE \(try integer(type, name: "Форма символа"))") }
                    if let color = pairedPlot.symbolColor, !color.isEmpty { lines.append("COLOR \(try integer(color, name: "Цвет символа"))") }
                    if let size = pairedPlot.symbolSize, !size.isEmpty { lines.append("SIZE \(try number(size, name: "Размер символа"))") }
                }
                lines += try Self.pairedPlotOptionCommands(pairedPlot)
            } catch {
                self.error = error.localizedDescription
                return
            }
            if let frequency = pairedPlot.frequency { lines.append("FREQUENCY \(frequency)") }
            let selectedRows = workspace.brushedRows(for: sheet)
            do {
                lines += try Self.marginalRowCommands(pairedPlot.rowNumbers ?? "", exclude: pairedPlot.excludeRowNumbers ?? false,
                                                      hasBrush: pairedPlot.brush != nil, condition: pairedPlot.rowCondition)
            } catch { self.error = error.localizedDescription; return }
            if let brush = pairedPlot.brush {
                guard brush.matches(sheet: sheet, rows: selectedRows) else {
                    error = Self.staleBrushMessage
                    return
                }
                lines += [brush.mode, "BRUSHED"]
            }
            runAnalysisCommand(lines, brushedRows: selectedRows)
            return
        }
        if method == .pieChart {
            do {
                runAnalysisCommand(try pieChartForm.commands(columns: sheet.columns, number: number))
            } catch { self.error = error.localizedDescription }
            return
        }
        if method == .matrixPlot {
            let ys = numeric.filter { matrixRows.contains($0.id) }.map(\.id)
            let xs = numeric.filter { matrixColumns.contains($0.id) }.map(\.id)
            let yList = ys.joined(separator: " ")
            if separateMatrixAxes {
                guard (1...20).contains(ys.count), (1...20).contains(xs.count) else {
                    error = "Выберите от одной до 20 переменных для каждой оси."
                    return
                }
                runAnalysisCommand(["MATRIXPLOT (" + yList + ") * (" + xs.joined(separator: " ") + ")"])
            } else {
                guard (2...20).contains(ys.count) else { error = "Выберите от двух до 20 переменных."; return }
                runAnalysisCommand(["MATRIXPLOT " + yList, matrixLayout, matrixBoundaryLabels ? "BOUNDARY" : "DIAGONAL"])
            }
            return
        }
        if method == .correlation {
            do {
                let ids = numeric.filter { correlationInputs.contains($0.id) }.map(\.id)
                guard ids.count >= 2 else { throw SigmaError.invalid("Выберите не менее двух числовых столбцов.") }
                let level = try number(correlationConfidence, name: "Уровень доверия")
                guard level > 0, level < 100 else { throw SigmaError.invalid("Уровень доверия должен быть между 0 и 100%.") }
                var lines = ["CORRELATION " + ids.joined(separator: " "), useSpearman ? "SPEARMAN" : "PEARSON",
                             "CONFIDENCE " + String(level), "TPCORRELATION"]
                if correlationPlotLayout.isEmpty {
                    lines += ["NODEFAULT", "TMETHOD", "TCORRELATION"]
                } else if ids.count <= 20 {
                    lines += ["GMPLOT", correlationPlotLayout, correlationPlotAnnotation]
                }
                runAnalysisCommand(lines)
            } catch { self.error = error.localizedDescription }
            return
        }
        if method == .covariance {
            let ids = numeric.filter { covarianceInputs.contains($0.id) }.map(\.id)
            guard ids.count >= 2 else { error = "Выберите не менее двух числовых столбцов."; return }
            let command = "COVARIANCE " + ids.joined(separator: " ")
            if storeCovariance {
                let usedIDs = Set(sheet.storedMatrixIDs)
                let names = Set(sheet.displayVariables.map { $0.name.uppercased() })
                let id = (1...(usedIDs.count + 1)).first { !usedIDs.contains($0) }!
                let suffix = (1...(names.count + 1)).first { !names.contains("COVA\($0)") }!
                onWorksheetCommand(command + " M\(id).\nNAME M\(id) 'COVA\(suffix)'.", method.rawValue)
            } else {
                runAnalysisCommand([command])
            }
            return
        }
        if method == .tally {
            let ids = sheet.columns.filter { tallyInputs.contains($0.id) }.map(\.id)
            guard !ids.isEmpty else { error = "Выберите хотя бы одну переменную."; return }
            var lines = ["TALLY " + ids.joined(separator: " ")]
            if tallyCounts { lines.append("COUNTS") }
            if tallyPercents { lines.append("PERCENTS") }
            if tallyCumCounts { lines.append("CUMCOUNTS") }
            if tallyCumPercents { lines.append("CUMPERCENTS") }
            guard lines.count > 1 else { error = "Выберите хотя бы одну статистику."; return }
            runAnalysisCommand(lines)
            return
        }
        if method == .crossTabulation {
            var lines: [String]
            if crossTabSummarized {
                let counts = numeric.filter { crossTabCounts.contains($0.id) }.map(\.id)
                guard counts.count >= 2 else { error = "Выберите как минимум два столбца частот."; return }
                lines = ["XTABS", "UNSTACKED " + counts.joined(separator: " ")]
                if let labels = crossTabLabels { lines.append("RLEVELS " + labels) }
            } else {
                guard let row = crossTabRow, let column = crossTabColumn, row != column else {
                    error = "Выберите разные столбцы для категорий строк и столбцов."
                    return
                }
                lines = ["XTABS \(row) \(column)"]
                if let frequency = crossTabFrequency { lines.append("FREQUENCIES " + frequency) }
            }
            lines += ["COUNTS", "CHISQUARE"]
            if crossTabExpected { lines.append("EXPECTED") }
            if crossTabContributions { lines.append("XRESIDUALS") }
            if !crossTabResidual.isEmpty { lines.append(crossTabResidual) }
            runAnalysisCommand(lines)
            return
        }
        if method == .stem {
            do {
                let ids = inputColumns.filter { stem.responses.contains($0.id) }.map(\.id)
                guard !ids.isEmpty else { throw SigmaError.invalid("Выберите столбец измерений.") }
                var lines = ["STEM " + ids.joined(separator: " ")]
                if let by = stem.by { lines.append("BY " + by) }
                else if stem.trim { lines.append("TRIM") }
                if let step = try optionalNumber(stem.increment, name: "Шаг между строками") { lines.append("INCREMENT " + String(step)) }
                runAnalysisCommand(lines)
            } catch { self.error = error.localizedDescription }
            return
        }
        if method == .normality { runNormality(); return }
        if method == .outlierTest { runOutlierTest(); return }
        if method == .oneProportion { runOneProportion(); return }
        if method == .twoProportions { runTwoProportions(); return }
        if method == .histogram { runHistogram(); return }
        if let verb = categoryPlotVerb { runCategoryPlot(verb); return }
        if method.isMeasurementChart { runMeasurementChart(); return }
        if let verb = method.attributeKind?.attributeCommand { runAttributeChart(verb); return }
        if method == .processRunChart || method.timeWeighted != nil { runProcessChart(); return }
        if let chart = method.multivariateControlChart { runMultivariateControlChart(chart); return }
        if method == .fishbone { runAnalysisCommand(fishbone.commands); return }
        if method == .pareto {
            guard let defects = sheet.columns.first(where: { $0.id == paretoDefectID }) else {
                error = "Выберите столбец дефектов."
                return
            }
            do {
                let source = sheet
                let frequencies = numeric.first { $0.id == paretoFrequencyID }
                let by = sheet.columns.first { $0.id == paretoByID }
                var options = ParetoAnalysis.Options()
                options.combineAfter = try optionalNumber(paretoCutoff, name: "Порог объединения")
                options.layout = paretoLayout
                options.showCumulative = paretoShowCumulative
                options.xLabel = paretoXAxis.isEmpty ? nil : paretoXAxis
                options.yLabel = paretoYAxis.isEmpty ? nil : paretoYAxis
                options.title = paretoTitle.isEmpty ? nil : paretoTitle
                let settings = options
                startAnalysis {
                    try ParetoAnalysis.report(in: source, defects: defects, frequencies: frequencies, by: by,
                                              options: settings, cancellation: Task.checkCancellation)
                }
            } catch {
                self.error = error.localizedDescription
            }
            return
        }
        if method == .heatmap || method == .barChart {
            do {
                let selection = try Self.categoricalChartSelection(in: sheet, method: method,
                    categoriesID: chartCategoriesID, seriesID: chartSeriesID, responseID: chartResponseID,
                    statistic: chartStatistic)
                let source = sheet, statistic = chartStatistic
                let categories = selection.categories, series = selection.series, response = selection.response
                if method == .barChart {
                    let stacked = barChartStacked
                    startAnalysis {
                        try BarChartAnalysis.report(in: source, categories: categories, series: series, response: response,
                                                     statistic: statistic, stacked: stacked, cancellation: Task.checkCancellation)
                    }
                    return
                }
                guard let rows = series else {
                    throw SigmaError.invalid("Выберите столбец для строк тепловой карты.")
                }
                let center = try optionalNumber(heatmapCenter, name: "Центр шкалы")
                startAnalysis {
                    try HeatmapAnalysis.report(in: source, rows: rows, columns: categories, response: response,
                                               statistic: statistic, center: center, cancellation: Task.checkCancellation)
                }
            } catch {
                self.error = error.localizedDescription
            }
            return
        }
        if method == .twoLevelFactorial || method == .plackettBurman {
            onCreateFactorial(method == .plackettBurman ? plackettBurmanForm : twoLevelFactorialForm)
            return
        }
        if method == .generalFactorialDesign {
            onCreateGeneralFactorial(generalFactorialForm)
            return
        }
        if method == .responseSurfaceDesign || method == .definitiveScreeningDesign {
            onCreateResponseSurface(method == .definitiveScreeningDesign ? screeningDesignForm : responseSurfaceDesignForm)
            return
        }
        if method == .factorialAnalysis {
            let form = factorialAnalysisForm, source = sheet
            startAnalysis {
                try form.outcome(in: source, cancellation: Task.checkCancellation).result.report(in: source)
            }
            return
        }
        if method == .variabilityPreprocessing {
            do {
                onWorksheetCommand(try variabilityPreprocessForm.command(in: sheet), method.rawValue)
            } catch {
                self.error = error.localizedDescription
            }
            return
        }
        if method == .variabilityFactorialAnalysis {
            let form = variabilityFactorialForm, source = sheet
            startAnalysis {
                try form.variabilityOutcome(in: source, cancellation: Task.checkCancellation).result.report(in: source)
            }
            return
        }
        if method == .factorialPlots {
            let ids = sheet.columns.map(\.id).filter { factorialPlotFactors.contains($0) && $0 != factorialPlotResponse }
            let interactions = factorialPlotInteractions && ids.count >= 2
            guard let response = factorialPlotResponse, !ids.isEmpty, factorialPlotMain || interactions else {
                self.error = "Выберите отклик сохранённой модели, факторы и хотя бы один тип графика."
                return
            }
            var lines = ["FACPLOT \(response)", "  FACTORS \(ids.joined(separator: " "))"]
            if factorialPlotMain { lines.append("  GMAIN") }
            if interactions { lines += ["  GINT", "  LOWER"] }
            lines.append("  GMODEL")
            onWorksheetCommand(lines.joined(separator: ";\n") + ".", method.rawValue)
            return
        }
        if method == .binaryFactorialAnalysis || method == .binaryDefinitiveScreening {
            let form = method == .binaryDefinitiveScreening ? binaryScreeningForm : binaryFactorialAnalysisForm
            let source = sheet
            startAnalysis {
                try form.binaryOutcome(in: source, cancellation: Task.checkCancellation).result.report(in: source)
            }
            return
        }
        if method == .responseSurface || method == .definitiveScreening {
            let form = method == .definitiveScreening ? screeningForm : responseSurfaceForm, source = sheet
            startAnalysis { try form.result(in: source, cancellation: Task.checkCancellation) }
            return
        }
        if let study = method.worksheetStudy {
            onCreateGageWorksheet(study, study == .measurement ? gageWorksheetForm : attributeWorksheetForm)
            return
        }
        if method == .normalTolerance || method == .nonnormalTolerance {
            runTolerance(nonnormal: method == .nonnormalTolerance)
            return
        }
        if method == .variableAcceptanceSampling {
            do {
                let (request, options) = try variableAcceptanceForm.input()
                let source = sheet
                startAnalysis {
                    try VariableAcceptanceSampling.run(request, options: options, cancellation: Task.checkCancellation).report(in: source)
                }
            } catch { self.error = error.localizedDescription }
            return
        }
        if method == .acceptanceDecision {
            do {
                guard let column = numeric.first(where: { $0.id == firstID }) else {
                    throw SigmaError.invalid("Выберите столбец измерений.")
                }
                let source = sheet, form = acceptanceDecisionForm
                startAnalysis { try form.decision(in: column).report(in: source) }
            } catch { self.error = error.localizedDescription }
            return
        }
        if method == .acceptanceSampling {
            do {
                let (request, options) = try acceptanceSamplingForm.input()
                let source = sheet
                startAnalysis {
                    try AcceptanceSampling.run(request, options: options, cancellation: Task.checkCancellation).report(in: source)
                }
            } catch { self.error = error.localizedDescription }
            return
        }
        if method == .acceleratedTestPlan {
            let source = sheet, form = acceleratedTestPlanForm
            startAnalysis { try form.run(in: source, cancellation: Task.checkCancellation) }
            return
        }
        if method == .estimationTestPlan {
            do {
                let source = sheet
                let (target, precision, censoring, options, inputs) = try estimationTestPlanForm.input(in: source)
                startAnalysis {
                    try EstimationTestPlan.run(target: target, precisions: precision, censoring: censoring, options: options,
                                               inputColumns: inputs, cancellation: Task.checkCancellation).report(in: source)
                }
            } catch { self.error = error.localizedDescription }
            return
        }
        if method == .demonstrationTestPlan {
            do {
                let (goal, failures, request, options) = try demonstrationTestPlanForm.input()
                let source = sheet
                startAnalysis {
                    try DemonstrationTestPlan.run(goal: goal, maxFailures: failures, request: request, options: options,
                                                  cancellation: Task.checkCancellation).report(in: source)
                }
            } catch { self.error = error.localizedDescription }
            return
        }
        if let power = method.powerMethod {
            do {
                runAnalysisCommand(try testPowerForm.commands(for: power, number: number))
            } catch { self.error = error.localizedDescription }
            return
        }
        if method == .toleranceSampleSize {
            do {
                let (request, options) = try toleranceSampleSizeForm.input()
                let source = sheet
                startAnalysis {
                    try ToleranceSampleSize.plan(request, options: options, cancellation: Task.checkCancellation).report(in: source)
                }
            } catch { self.error = error.localizedDescription }
            return
        }
        if let model = method.capabilityModel { runAttributeCapability(model); return }
        if method == .attributeAgreement {
            do {
                let source = sheet
                let (input, standard, options) = try attributeAgreementForm.study(in: source)
                startAnalysis {
                    try AttributeAgreement.fit(input, standard: standard, options: options,
                                               cancellation: Task.checkCancellation).report(in: source)
                }
            } catch { self.error = error.localizedDescription }
            return
        }
        if method == .attributeGage {
            do {
                let source = sheet
                guard let parts = source.columns.first(where: { $0.id == attributeGageForm.partsID }),
                      let reference = numeric.first(where: { $0.id == attributeGageForm.referenceID }),
                      let response = source.columns.first(where: { $0.id == attributeGageForm.responseID }) else {
                    throw SigmaError.invalid("Выберите столбцы деталей, эталонов и результатов испытаний.")
                }
                let options = try attributeGageForm.options(response: response)
                let trials = try attributeGageForm.trialSource(in: source)
                startAnalysis {
                    try AttributeGage.fit(parts: parts, reference: reference, response: response, trials: trials,
                                          options: options, cancellation: Task.checkCancellation).report(in: source)
                }
            } catch { self.error = error.localizedDescription }
            return
        }
        if method == .gageRunChart {
            do {
                let source = sheet
                guard let measurements = numeric.first(where: { $0.id == firstID }),
                      let parts = source.columns.first(where: { $0.id == gagePartID }),
                      let operators = source.columns.first(where: { $0.id == gageOperatorID }) else {
                    throw SigmaError.invalid("Выберите столбцы измерений, деталей и операторов.")
                }
                let trials = source.columns.first { $0.id == gageTrialID }
                let options = try gageRunChartForm.options()
                startAnalysis {
                    try GageRunChart.fit(parts: parts, operators: operators, measurements: measurements,
                                         trials: trials, options: options, cancellation: Task.checkCancellation)
                        .report(in: source, sourceColumns: [parts.id, operators.id, measurements.id] + [trials?.id].compactMap { $0 })
                }
            } catch { self.error = error.localizedDescription }
            return
        }
        if method == .gageLinearity {
            do {
                let source = sheet
                guard let response = numeric.first(where: { $0.id == firstID }),
                      let reference = numeric.first(where: { $0.id == gageLinearityReferenceID }),
                      let parts = source.columns.first(where: { $0.id == gagePartID }) else {
                    throw SigmaError.invalid("Выберите столбцы измерений, эталонов и деталей.")
                }
                let options = try gageLinearityForm.options()
                startAnalysis {
                    try GageLinearity.fit(parts: parts, reference: reference, response: response, options: options,
                                          cancellation: Task.checkCancellation)
                        .report(in: source, sourceColumns: [parts.id, reference.id, response.id])
                }
            } catch { self.error = error.localizedDescription }
            return
        }
        if method == .typeOneGage {
            do {
                let source = sheet
                guard let column = numeric.first(where: { $0.id == firstID }) else {
                    throw SigmaError.invalid("Выберите числовой столбец измерений.")
                }
                let options = try typeOneGageForm.options(columns: numeric)
                startAnalysis {
                    try TypeOneGage.fit(column, options: options, cancellation: Task.checkCancellation).report(in: source)
                }
            } catch { self.error = error.localizedDescription }
            return
        }
        if method == .expandedGage {
            do {
                let source = sheet
                guard let response = numeric.first(where: { $0.id == firstID }), let part = gagePartID else {
                    throw SigmaError.invalid("Выберите столбцы измерений и деталей.")
                }
                let form = expandedGageForm, operatorID = gageOperatorID
                startAnalysis { try form.analysis(in: source, response: response, part: part, operatorID: operatorID) }
            } catch { self.error = error.localizedDescription }
            return
        }
        if method == .emp {
            do {
                let source = sheet
                guard let measurements = numeric.first(where: { $0.id == firstID }),
                      let parts = source.columns.first(where: { $0.id == gagePartID }) else {
                    throw SigmaError.invalid("Выберите столбцы измерений и деталей.")
                }
                let operators = source.columns.first { $0.id == gageOperatorID }
                let options = try empForm.settings()
                startAnalysis {
                    try EMP.fit(parts: parts, operators: operators, measurements: measurements, options: options,
                                cancellation: Task.checkCancellation).report(in: source)
                }
            } catch { self.error = error.localizedDescription }
            return
        }
        if method.isGageRR {
            do {
                let source = sheet
                guard let measurements = numeric.first(where: { $0.id == firstID }),
                      let parts = source.columns.first(where: { $0.id == gagePartID }) else {
                    throw SigmaError.invalid("Выберите столбцы измерений и деталей.")
                }
                let operators = source.columns.first { $0.id == gageOperatorID }
                let options = try gageRRForm.options(nested: method == .nestedGageRR, columns: numeric)
                startAnalysis {
                    try GageRR.fit(parts: parts, operators: operators, measurements: measurements, options: options,
                                   cancellation: Task.checkCancellation).report(in: source)
                }
            } catch { self.error = error.localizedDescription }
            return
        }
        if method == .nonparametricCapability { runNonparametricCapability(); return }
        if method.isMultipleCapability {
            let form = multipleCapabilityForm, source = sheet, measurement = firstID
            let nonnormal = method == .multipleNonnormalCapability
            startAnalyses {
                try await form.run(on: source, measurement: measurement, nonnormal: nonnormal)
            }
            return
        }
        if [.capability, .betweenWithinCapability, .betweenWithinSixpack, .normalSixpack].contains(method) {
            runNormalCapability(betweenWithin: method == .betweenWithinCapability || method == .betweenWithinSixpack,
                                sixpack: method == .betweenWithinSixpack || method == .normalSixpack)
            return
        }
        if method == .automatedCapability {
            do {
                let form = automatedCapabilityForm, source = sheet
                let grouping = try capabilityGrouping(form.input, size: form.size, identifier: form.identifier)
                let columns = numeric.filter { form.input == .acrossRows ? form.columns.contains($0.id) : $0.id == firstID }
                let options = try form.options()
                startAnalysis {
                    try AutomatedCapability.fit(columns, grouping: grouping, options: options,
                                                cancellation: Task.checkCancellation).report(in: source)
                }
            } catch { self.error = error.localizedDescription }
            return
        }
        if method == .coxRegression {
            let source = sheet, form = coxRegressionForm
            startAnalysis {
                try form.result(in: source, cancellation: Task.checkCancellation).report(in: source)
            }
            return
        }
        if method == .lifeRegression || method == .acceleratedLife {
            let source = sheet, form = method == .acceleratedLife ? acceleratedLifeForm : lifeRegressionForm
            startAnalysis {
                try form.result(in: source, cancellation: Task.checkCancellation).report(in: source)
            }
            return
        }
        if method == .probit {
            let source = sheet, form = probitForm
            startAnalysis {
                try form.result(in: source, cancellation: Task.checkCancellation).report(in: source)
            }
            return
        }
        if method == .parametricGrowth {
            let source = sheet, form = parametricGrowthForm
            startAnalysis {
                try form.result(in: source, cancellation: Task.checkCancellation).report(in: source)
            }
            return
        }
        if method == .repairableGrowth {
            let source = sheet, form = repairableGrowthForm
            startAnalysis {
                try form.result(in: source, cancellation: Task.checkCancellation).report(in: source)
            }
            return
        }
        if method == .warrantyPrediction {
            let source = sheet, form = warrantyPredictionForm
            startAnalysis {
                try form.result(in: source, cancellation: Task.checkCancellation).report(in: source)
            }
            return
        }
        if method == .intervalLifeTest {
            let source = sheet, form = intervalLifeTestForm
            startAnalysis {
                try form.result(in: source, cancellation: Task.checkCancellation).report(in: source)
            }
            return
        }
        if method == .reliabilityLifeTest {
            let source = sheet, form = reliabilityLifeTestForm
            startAnalysis {
                try form.result(in: source, cancellation: Task.checkCancellation).report(in: source)
            }
            return
        }
        if method == .reliabilityDistributionOverview {
            let source = sheet, form = reliabilityOverviewForm
            startAnalysis {
                try form.result(in: source, cancellation: Task.checkCancellation).report(in: source)
            }
            return
        }
        if method == .intervalDistributionOverview {
            let source = sheet, form = intervalOverviewForm
            startAnalysis {
                try form.result(in: source, cancellation: Task.checkCancellation).report(in: source)
            }
            return
        }
        if method == .intervalDistributionID {
            let source = sheet, form = intervalDistributionForm
            startAnalysis {
                try form.result(in: source, cancellation: Task.checkCancellation).report(in: source)
            }
            return
        }
        if method == .reliabilityDistributionID {
            let source = sheet, form = reliabilityDistributionForm
            startAnalysis {
                try form.result(in: source, cancellation: Task.checkCancellation).report(in: source)
            }
            return
        }
        if method == .distributionIdentification {
            do {
                let form = distributionForm, source = sheet
                let grouping = try capabilityGrouping(form.input, size: form.size, identifier: form.identifier)
                let columns = numeric.filter { form.input == .acrossRows ? form.columns.contains($0.id) : $0.id == firstID }
                let options = try form.options()
                startAnalysis {
                    try DistributionIdentification.fit(columns, grouping: grouping, options: options,
                                                       cancellation: Task.checkCancellation).report(in: source)
                }
            } catch { self.error = error.localizedDescription }
            return
        }
        if method == .johnson {
            do {
                let source = sheet
                let columns = numeric.filter { johnsonRows ? johnsonInputs.contains($0.id) : $0.id == firstID }
                let criterion = try optionalNumber(johnsonCriterion, name: "Порог p") ?? JohnsonTransformation.defaultCriterion
                startAnalysis {
                    try JohnsonTransformation.fit(columns, criterion: criterion, cancellation: Task.checkCancellation).report(in: source)
                }
            } catch { self.error = error.localizedDescription }
            return
        }
        if method == .nonnormalCapability || method == .nonnormalSixpack {
            do {
                let sixpack = method == .nonnormalSixpack, source = sheet
                let form = sixpack ? nonnormalSixpackForm : nonnormalForm
                let acrossRows = form.input == .acrossRows
                let multiple = sixpack ? acrossRows : nonnormalPooled
                let selected = sixpack ? form.columns : nonnormalColumns
                let columns = numeric.filter { multiple ? selected.contains($0.id) : $0.id == firstID }
                let grouping = sixpack ? try capabilityGrouping(form.input, size: form.size, identifier: form.identifier) : nil
                let options = try form.options(sixpack: sixpack)
                startAnalysis {
                    try NonnormalCapability.fit(columns, grouping: grouping, options: options,
                                                cancellation: Task.checkCancellation).report(in: source)
                }
            } catch { self.error = error.localizedDescription }
            return
        }
        if method.isSeriesPreparation { runSeriesPreparation(); return }
        if let series = method.seriesMethod { runSeriesCorrelations(series); return }
        if let transform = method.pairwise { runPairwise(transform); return }
        if method == .continuousLine { runContinuousLine(); return }
        if method == .bestSubsets { runBestSubsets(); return }
        if method.usesModelInputs { runRegression(); return }
        if method == .oneWay { runOneWay(); return }
        if method == .principalComponents { runPrincipalComponents(); return }
        if method == .factorAnalysis { runFactorAnalysis(); return }
        if let mode = method.clusterMode { runClustering(mode); return }
        if method == .kMeans { runKMeans(); return }
        if method == .multipleCorrespondence {
            let source = sheet, form = multipleCorrespondenceForm
            startAnalysis { try form.run(in: source) { try Task.checkCancellation() } }
            return
        }
        if method == .correspondence {
            let source = sheet, form = correspondenceForm
            startAnalysis { try form.run(in: source) { try Task.checkCancellation() } }
            return
        }
        if method == .itemAnalysis {
            let columns = numeric.filter { itemColumns.contains($0.id) }
            let source = sheet, standardized = itemStandardized, sections = itemSections
            startAnalysis {
                try ItemAnalysis.fit(columns, standardized: standardized, sections: sections) { try Task.checkCancellation() }
                    .report(in: source)
            }
            return
        }
        if method == .discriminant { runDiscriminant(); return }
        if method == .fullyNested { runFullyNested(); return }
        if method == .mixedEffects { runMixedEffects(); return }
        if method.isOneSampleNonparametric { runOneSampleNonparametric(); return }
        if method == .friedman || method == .moodMedian { runBlockOrMedianTest(); return }
        if method.isRankTest { runRankTest(); return }
        if method.isRareEventChart { runRareEvent(); return }
        do {
            onRun(try makeResult())
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func runOneZ() {
        do {
            let arguments: String
            if oneZ.summarized {
                let count = try integer(oneZ.count, name: "Объём выборки")
                let mean = try number(oneZ.mean, name: "Выборочное среднее")
                arguments = "\(count) \(mean)"
            } else {
                let columns = numeric.filter { oneZ.columns.contains($0.id) }
                guard !columns.isEmpty else { throw SigmaError.invalid("Выберите хотя бы один числовой столбец.") }
                arguments = columns.map(\.id).joined(separator: " ")
            }
            let sigma = try number(oneZ.sigma, name: "Известное стандартное отклонение")
            let confidence = try number(oneZ.confidence, name: "Уровень доверия")
            let direction = oneZ.alternative == .twoSided ? 0 : (oneZ.alternative == .less ? -1 : 1)
            var lines = ["ONEZ \(arguments)", "SIGMA \(sigma)", "CONFIDENCE \(confidence)", "ALTERNATIVE \(direction)"]
            if let hypothesis = try optionalNumber(oneZ.hypothesis, name: "Среднее при H₀") {
                lines.append("TEST \(hypothesis)")
            }
            if !oneZ.summarized { lines += TTestPlots.Kind.allCases.filter(oneZ.graphs.contains).map(\.rawValue) }
            runAnalysisCommand(lines)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func runOnePoissonRate() {
        do {
            let arguments: String
            var frequencies: [String] = []
            if onePoissonRate.summarized {
                let count = try integer(onePoissonRate.count, name: "Объём выборки")
                let events = try integer(onePoissonRate.events, name: "Всего событий")
                arguments = "\(count) \(events)"
            } else {
                let columns = numeric.filter { onePoissonRate.columns.contains($0.id) }
                guard !columns.isEmpty else { throw SigmaError.invalid("Выберите хотя бы один числовой столбец.") }
                arguments = columns.map(\.id).joined(separator: " ")
                if onePoissonRate.useFrequencies {
                    frequencies = try columns.map { sample in
                        guard let id = onePoissonRate.frequencies[sample.id], numeric.contains(where: { $0.id == id }) else {
                            throw SigmaError.invalid("Выберите столбец частот для «\(sample.name)».")
                        }
                        return id
                    }
                }
            }
            let confidence = try number(onePoissonRate.confidence, name: "Уровень доверия")
            let direction = onePoissonRate.alternative == .twoSided ? 0 : (onePoissonRate.alternative == .less ? -1 : 1)
            let lengths = try onePoissonRate.length.split(whereSeparator: \.isWhitespace).map {
                String(try number(String($0), name: "Длительность наблюдения"))
            }
            var lines = ["ONERATE \(arguments)", "CONFIDENCE \(confidence)", "ALTERNATIVE \(direction)"]
            if !lengths.isEmpty { lines.append("LENGTH " + lengths.joined(separator: " ")) }
            if !frequencies.isEmpty { lines.append("FREQ " + frequencies.joined(separator: " ")) }
            if onePoissonRate.normalApproximation { lines.append("USEZ") }
            if let hypothesis = try optionalNumber(onePoissonRate.hypothesis, name: "Интенсивность при H₀") {
                lines.append("TEST \(hypothesis)")
            }
            runAnalysisCommand(lines)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func runOneVariance() {
        do {
            let arguments: String
            if oneVariance.summarized {
                let count = try integer(oneVariance.count, name: "Объём выборки")
                let value = try number(oneVariance.estimate, name: "Выборочный разброс")
                arguments = "\(count) \(value)"
            } else {
                let columns = numeric.filter { oneVariance.columns.contains($0.id) }
                guard !columns.isEmpty else { throw SigmaError.invalid("Выберите хотя бы один числовой столбец.") }
                arguments = columns.map(\.id).joined(separator: " ")
            }
            let confidence = try number(oneVariance.confidence, name: "Уровень доверия")
            let direction = oneVariance.alternative == .twoSided ? 0 : (oneVariance.alternative == .less ? -1 : 1)
            var lines = ["ONEV \(arguments)", "CONFIDENCE \(confidence)", "ALTERNATIVE \(direction)"]
            if oneVariance.standardDeviation { lines.append("STDEV") }
            if let hypothesis = try optionalNumber(oneVariance.hypothesis, name: "Значение при H₀") {
                lines.append("\(oneVariance.standardDeviation ? "STEST" : "VTEST") \(hypothesis)")
            }
            runAnalysisCommand(lines)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func runOneProportion() {
        do {
            let arguments: String
            var event: String?
            if oneProportion.summarized {
                let trials = try integer(oneProportion.trials, name: "Число испытаний")
                let events = try integer(oneProportion.events, name: "Число событий")
                arguments = "\(trials) \(events)"
            } else {
                let columns = sheet.columns.filter { oneProportion.columns.contains($0.id) && $0.kind != .dateSerial }
                guard !columns.isEmpty else { throw SigmaError.invalid("Выберите хотя бы один столбец.") }
                arguments = columns.map(\.id).joined(separator: " ")
                switch oneProportion.event {
                case .number(let value): event = String(value)
                case .text(let value): event = "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
                default: break
                }
            }
            let confidence = try number(oneProportion.confidence, name: "Уровень доверия")
            let direction = oneProportion.alternative == .twoSided ? 0 : (oneProportion.alternative == .less ? -1 : 1)
            var lines = ["PONE \(arguments)", "CONFIDENCE \(confidence)", "ALTERNATIVE \(direction)", oneProportion.method.rawValue]
            if oneProportion.method == .wilson && oneProportion.correction { lines.append("CCORRECTION") }
            if let event { lines.append("EVENT \(event)") }
            if let hypothesis = try optionalNumber(oneProportion.hypothesis, name: "Доля при H₀") {
                lines.append("TEST \(hypothesis)")
            }
            runAnalysisCommand(lines)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func runTwoVariances() {
        do {
            let input = twoVariances
            let arguments: String
            if input.layout == .summary {
                let n1 = try integer(input.firstCount, name: "Объём первой выборки")
                let s1 = try number(input.firstSpread, name: "Разброс первой выборки")
                let n2 = try integer(input.secondCount, name: "Объём второй выборки")
                let s2 = try number(input.secondSpread, name: "Разброс второй выборки")
                arguments = "\(n1) \(s1) \(n2) \(s2)"
            } else {
                let choices = input.layout == .stacked ? sheet.columns : numeric
                guard let first = input.first, let second = input.second, first != second,
                      numeric.contains(where: { $0.id == first }), choices.contains(where: { $0.id == second }) else {
                    throw SigmaError.invalid("Выберите два разных столбца.")
                }
                arguments = "\(first) \(second)"
            }
            let confidence = try number(input.confidence, name: "Уровень доверия")
            let hypothesis = try number(input.hypothesis, name: "Отношение при H₀")
            let direction = input.alternative == .twoSided ? 0 : (input.alternative == .less ? -1 : 1)
            let test = input.standardDeviation ? "STEST" : "VTEST"
            var lines = ["TWOVARIANCES \(arguments)", "\(test) \(hypothesis)",
                         "CONFIDENCE \(confidence)", "ALTERNATIVE \(direction)"]
            if input.standardDeviation { lines.append("STDEV") }
            if input.layout == .stacked { lines.append("STACKED") }
            if input.useF && input.layout != .summary { lines.append("USEF") }
            if input.summaryPlot { lines.append("GINTERVAL") }
            if input.histograms && input.layout != .summary { lines.append("GHISTOGRAM") }
            if input.individualPlot && input.layout != .summary { lines.append("GINDPLOT") }
            runAnalysisCommand(lines)
        } catch { self.error = error.localizedDescription }
    }

    private func runOutlierTest() {
        do {
            let responses = numeric.filter { outlierColumns.contains($0.id) }.map(\.id)
            guard !responses.isEmpty else { throw SigmaError.invalid("Выберите числовые столбцы.") }
            let by = sheet.columns.filter { outlierGroups.contains($0.id) && !outlierColumns.contains($0.id) }.map(\.id)
            let alpha = try number(outlierAlpha, name: "Уровень значимости")
            let direction = outlierAlternative == .twoSided ? 0 : (outlierAlternative == .less ? -1 : 1)
            var command = ["OUTLIER " + responses.joined(separator: " "), "ALPHA \(alpha)", "ALTERNATIVE \(direction)"]
            if outlierMethod != .grubbs { command.append(outlierMethod.sessionClause) }
            if !by.isEmpty { command.append("BY " + by.joined(separator: " ")) }
            if outlierGraph { command.append("GOUTLIERPLOT") }
            let destinations = outlierStorage.uppercased().split(whereSeparator: \.isWhitespace)
            if destinations.isEmpty {
                runAnalysisCommand(command)
            } else {
                guard destinations.count == responses.count, Set(destinations).count == destinations.count,
                      destinations.allSatisfy({ $0.first == "C" && Int($0.dropFirst()).map { (1...2048).contains($0) } == true }) else {
                    throw SigmaError.invalid("Укажите по одному номеру выходного столбца C на каждую переменную.")
                }
                command.append("SINDICATOR " + destinations.joined(separator: " "))
                onWorksheetCommand(command.joined(separator: ";\n") + ".", OutlierTest.title)
            }
        } catch { self.error = error.localizedDescription }
    }

    private func runNormality() {
        do {
            guard let id = firstID, numeric.contains(where: { $0.id == id }) else {
                throw SigmaError.invalid("Выберите числовой столбец.")
            }
            var lines = ["NORMTEST \(id)", normalityScale.rawValue]
            switch normalityMethod {
            case .andersonDarling: break
            case .ryanJoiner: lines.append("RJTEST")
            case .kolmogorovSmirnov: lines.append("KSTEST")
            }
            let percentiles = try normalityPercentiles.split(whereSeparator: \.isWhitespace).map {
                try number(String($0), name: "Опорные процентили")
            }
            if !percentiles.isEmpty {
                lines.append("PTILES " + percentiles.map { String($0) }.joined(separator: " "))
                if normalityLabels { lines.append("DVALUE") }
            }
            runAnalysisCommand(lines)
        } catch { self.error = error.localizedDescription }
    }

    private func runCategoryPlot(_ verb: String) {
        do {
            let selectedRows = method == .dotPlot ? workspace.brushedRows(for: sheet) : nil
            let input = categoryPlot
            let responses = sheet.columns.filter { input.responses.contains($0.id) && $0.kind != .text }.map(\.id)
            let groups = method == .dotPlot ? orderedDotGroups :
                sheet.columns.filter { input.groups.contains($0.id) && !input.responses.contains($0.id) }.map(\.id)
            let by = sheet.columns.filter {
                input.by.contains($0.id) && !input.responses.contains($0.id) && !groups.contains($0.id)
            }.map(\.id)
            try Self.validateCategoryGroups(method: method, responses: responses, groups: groups)
            let grouping = groups.isEmpty ? "" : " * " + groups.joined(separator: " ")
            var lines = [verb + " " + responses.joined(separator: " ") + grouping]
            if method == .intervalPlot {
                lines.append("INTBAR")
                if input.standardError {
                    let multiplier = try number(input.multiplier, name: "Множитель стандартной ошибки")
                    lines.append("ERRBAR \(multiplier)")
                } else {
                    let confidence = try number(input.confidence, name: "Уровень доверия")
                    guard confidence >= 1, confidence < 100 else {
                        throw SigmaError.invalid("Введите уровень доверия в процентах от 1 до 100.")
                    }
                    lines.append("CIBAR \(confidence)")
                    if input.bonferroni { lines.append("BONFERRONI") }
                }
                if input.pooled { lines.append("POOL") }
                if input.side != .twoSided { lines.append(input.side == .less ? "SIDE -1" : "SIDE 1") }
            } else if method == .dotPlot {
                lines += try Self.marginalLabelCommands(title: dotPlot.title, x: dotPlot.xLabel, y: dotPlot.yLabel,
                                                        subtitles: [dotPlot.subtitle] + (dotPlot.extraSubtitles ?? []).map(Optional.some),
                                                        footnotes: [dotPlot.footnote] + (dotPlot.extraFootnotes ?? []).map(Optional.some))
                if let brush = dotPlot.brush {
                    guard brush.matches(sheet: sheet, rows: selectedRows ?? []) else {
                        throw SigmaError.invalid(Self.staleBrushMessage)
                    }
                    lines += [brush.mode, "BRUSHED"]
                }
                switch dotPlot.intervalInput {
                case .count:
                    let tokens = dotPlot.intervals.split(whereSeparator: { $0.isWhitespace })
                    if !tokens.isEmpty {
                        let counts = try tokens.map { try integer(String($0), name: "Число интервалов") }
                        guard counts.count <= 2, let low = counts.first, let high = counts.last,
                              (2...1000).contains(low), (low...1000).contains(high) else {
                            throw SigmaError.invalid("Укажите число от 2 до 1000 или два предела в возрастающем порядке.")
                        }
                        lines.append("NINTERVAL " + counts.map(String.init).joined(separator: " "))
                    }
                case .boundaries, .centers:
                    let boundaries = dotPlot.intervalInput == .boundaries
                    let input = boundaries ? dotPlot.boundaries : dotPlot.centers
                    let tokens = input.replacingOccurrences(of: ",", with: ".").split { $0.isWhitespace || $0 == ";" }
                    guard !tokens.isEmpty, tokens.allSatisfy({ token in
                        token.contains(where: { $0.isNumber }) && token.allSatisfy { "0123456789+-.eE:/".contains($0) }
                    }) else { throw SigmaError.invalid("Введите числа через пробел или диапазон в формате начало:конец/шаг.") }
                    lines.append((boundaries ? "CUTPOINT " : "MIDPOINT ") + tokens.joined(separator: " "))
                }
                if dotPlot.stack, !groups.isEmpty { lines.append("STACK 1") }
                if dotPlot.omitMissing == true, !groups.isEmpty { lines.append("NOMISS") }
            } else {
                if method == .individualPlot {
                    lines += Self.graphBrushCommands(graphBrushFilter)
                    if input.jitterPoints {
                        let x = try optionalNumber(input.jitterX, name: "Смещение по X")
                        let y = try optionalNumber(input.jitterY, name: "Смещение по Y")
                        if x != nil || y != nil {
                            let horizontal = x ?? 0, vertical = y ?? 0
                            guard (0...1).contains(horizontal), (0...1).contains(vertical) else {
                                throw SigmaError.invalid("Смещение по каждой оси должно быть от 0 до 1.")
                            }
                            lines.append("JITTER \(horizontal) \(vertical)")
                        }
                    } else {
                        lines.append("NOJITTER")
                    }
                }
                if input.showMean { lines.append("MEAN") }
                if input.connectMeans { lines.append("CMEAN") }
            }
            if responses.count > 1 && input.separateFrequencies {
                let frequencies = responses.compactMap { input.frequenciesByResponse[$0] }
                guard frequencies.count == responses.count else {
                    throw SigmaError.invalid("Выберите столбец частот для каждой переменной.")
                }
                lines.append("FREQUENCY " + frequencies.joined(separator: " "))
            } else if let frequency = input.frequency {
                lines.append("FREQUENCY " + frequency)
            }
            if responses.count > 1 {
                switch input.layout {
                case .separate: break
                case .panels: lines.append("PANEL")
                case .overlay: lines.append("OVERLAY")
                }
            }
            if !by.isEmpty {
                let mode = input.splitBy ? "SEPARATE" : "PANEL"
                lines.append("\(mode) " + by.joined(separator: " "))
            }
            if method == .dotPlot && dotPlot.variablesLast == true &&
                Self.canOrderDotVariables(responseCount: responses.count, groupCount: groups.count,
                                          overlay: input.layout == .overlay, hasPanels: !by.isEmpty, stack: dotPlot.stack) {
                lines.append("VLAST")
            }
            let byVariable = responses.count > 1 && input.layout == .panels
            let byCategory = !by.isEmpty && !input.splitBy
            if byVariable && byCategory { lines.append(input.panelVariablesFirst ? "VFIRST" : "VLAST") }
            if byVariable || byCategory {
                if !input.panelRows.isEmpty || !input.panelColumns.isEmpty {
                    let rows = try integer(input.panelRows, name: "Строки панелей")
                    let columns = try integer(input.panelColumns, name: "Столбцы панелей")
                    lines.append("RC \(rows) \(columns)")
                }
                if !input.panelMargin.isEmpty {
                    let margin = try number(input.panelMargin, name: "Промежуток между панелями")
                    lines.append("MARGIN \(margin)")
                }
            }
            if input.sameY, method == .dotPlot || sheet.columns.filter({ input.responses.contains($0.id) }).allSatisfy({ $0.kind == .numeric }) {
                lines.append(method == .dotPlot ? "SAME 1" : "SAME 2")
            }
            runAnalysisCommand(lines, brushedRows: selectedRows)
        } catch { self.error = error.localizedDescription }
    }

    private func runEqualVariances() {
        do {
            let input = equalVariances
            let ids: [String]
            if input.unstacked {
                ids = numeric.filter { input.selected.contains($0.id) }.map(\.id)
            } else {
                guard let response = input.response, numeric.contains(where: { $0.id == response }) else {
                    throw SigmaError.invalid("Выберите числовой столбец отклика.")
                }
                ids = [response] + sheet.columns.filter { $0.id != response && input.selected.contains($0.id) }.map(\.id)
            }
            guard ids.count >= 2 else { throw SigmaError.invalid("Выберите факторы или как минимум два столбца выборок.") }
            let confidence = try number(input.confidence, name: "Уровень доверия")
            var lines = ["VARTEST " + ids.joined(separator: " "), "CONFIDENCE \(confidence)"]
            if input.unstacked { lines.append("UNSTACKED") }
            if input.normal { lines.append("USEBARTLETT") }
            if input.summary { lines.append("GINTERVAL") }
            if input.individual { lines.append("GINDPLOT") }
            if input.box { lines.append("GBOXPLOT") }
            runAnalysisCommand(lines)
        } catch { self.error = error.localizedDescription }
    }

    private func runTwoProportions() {
        do {
            runAnalysisCommand(try twoSampleCommand("PTWO", inputs: proportions))
        } catch { self.error = error.localizedDescription }
    }

    private func runTwoPoissonRates() {
        do {
            let input = twoPoissonRates
            var lines = try twoSampleCommand("TWORATE", inputs: input.samples, counts: true)
            let first = try number(input.firstLength, name: "Длительность в первой выборке")
            let second = try optionalNumber(input.secondLength, name: "Длительность во второй выборке")
            lines.append(second.map { "LENGTH \(first) \($0)" } ?? "LENGTH \(first)")
            if input.useFrequencies && input.samples.layout != .summary {
                guard let first = input.firstFrequency, numeric.contains(where: { $0.id == first }) else {
                    throw SigmaError.invalid("Выберите столбец частот для первой выборки.")
                }
                var frequencies = "FREQ \(first)"
                if input.samples.layout == .separate {
                    guard let second = input.secondFrequency, numeric.contains(where: { $0.id == second }) else {
                        throw SigmaError.invalid("Выберите столбец частот для второй выборки.")
                    }
                    frequencies += " \(second)"
                }
                lines.append(frequencies)
            }
            runAnalysisCommand(lines)
        } catch { self.error = error.localizedDescription }
    }

    private func twoSampleCommand(_ command: String, inputs: TwoSampleInputs, counts: Bool = false) throws -> [String] {
        let arguments: String
        if inputs.layout == .summary {
            let units = counts ? "Наблюдений" : "Испытаний"
            let n1 = try integer(inputs.firstTrials, name: "\(units) в первой выборке")
            let e1 = try integer(inputs.firstEvents, name: "Событий в первой выборке")
            let n2 = try integer(inputs.secondTrials, name: "\(units) во второй выборке")
            let e2 = try integer(inputs.secondEvents, name: "Событий во второй выборке")
            arguments = "\(n1) \(e1) \(n2) \(e2)"
        } else {
            guard let first = inputs.first, let second = inputs.second, first != second,
                  sheet.columns.contains(where: { $0.id == first }),
                  sheet.columns.contains(where: { $0.id == second }) else {
                throw SigmaError.invalid("Выберите два разных столбца.")
            }
            arguments = "\(first) \(second)"
        }
        let confidence = try number(inputs.confidence, name: "Уровень доверия")
        let difference = try number(inputs.difference, name: "Разность при H₀")
        let direction = inputs.alternative == .twoSided ? 0 : (inputs.alternative == .less ? -1 : 1)
        var lines = ["\(command) \(arguments)", "CONFIDENCE \(confidence)", "TEST \(difference)", "ALTERNATIVE \(direction)"]
        if inputs.layout == .stacked { lines.append("STACKED") }
        if inputs.pooled { lines.append("POOLED") }
        return lines
    }

    private func runAttributeChart(_ verb: String) {
        do {
            guard let first = inputColumns.first(where: { $0.id == firstID }) else {
                throw SigmaError.invalid("Выберите входной столбец.")
            }
            var line = "\(verb) \(first.id)"
            if method != .c {
                if constantSampleSize {
                    line += " \(try number(sampleSize, name: "Размер каждой выборки"))"
                } else {
                    guard let size = otherNumeric.first(where: { $0.id == sampleSizeID }) else {
                        throw SigmaError.invalid("Укажите размер выборки или числовой столбец размеров.")
                    }
                    line += " \(size.id)"
                }
            }
            var lines = [line]
            if let stamp = sheet.columns.first(where: { $0.id == attributeStampID }) {
                lines.append("STAMP \(stamp.id)")
            }
            if let stage = sheet.columns.first(where: { $0.id == attributeStageID }) {
                lines.append("HPROCESS \(stage.id)")
            }
            if let selection = try estimationClause(attributeEstimateClause, rows: attributeEstimateRows) { lines.append(selection) }
            if method != .c, let size = try optionalNumber(attributeAssumedSize, name: "Размер для расчёта границ") {
                lines.append("SUBGROUP \(size)")
            }
            let rateCommand = method.usesBinomialInputs ? "P" : "MU"
            if let id = historicalRateColumnID {
                guard numeric.contains(where: { $0.id == id }) else {
                    throw SigmaError.invalid("Выберите числовой столбец исторических параметров.")
                }
                lines.append("\(rateCommand) \(id)")
            } else {
                let values = try historicalRate.split(whereSeparator: \.isWhitespace).map { token in
                    token == "*" ? "*" : String(try number(String(token), name: rateLabel))
                }
                if !values.isEmpty { lines.append(([rateCommand] + values).joined(separator: " ")) }
            }
            if method.usesSigmaZ {
                if let id = historicalSigmaZColumnID {
                    guard numeric.contains(where: { $0.id == id }) else {
                        throw SigmaError.invalid("Выберите числовой столбец для исторического σZ.")
                    }
                    lines.append("ZSIGMA \(id)")
                } else if let sigmaZ = try optionalNumber(historicalSigmaZ, name: "Историческое σZ") {
                    lines.append("ZSIGMA \(sigmaZ)")
                }
            }
            let tests = attributeTests.sorted()
            lines.append("TEST " + (tests.isEmpty ? "0" : tests.map(String.init).joined(separator: " ")))
            let width = try number(attributeWidth, name: "Ширина границ")
            let lengths = tests.compactMap { rule in attributeTestLengths[rule].map { "\(rule) \($0)" } }
            lines.append((["DEFTEST 1 \(width)"] + lengths).joined(separator: " "))
            runAnalysisCommand(lines)
        } catch { self.error = error.localizedDescription }
    }

    private func estimationClause(_ clause: String, rows input: String) throws -> String? {
        guard !clause.isEmpty else { return nil }
        let rows = input.split(whereSeparator: \.isWhitespace)
        guard !rows.isEmpty, rows.allSatisfy({ $0.wholeMatch(of: #/[0-9]+(?::[0-9]+)?/#) != nil }) else {
            throw SigmaError.invalid("Введите номера выборок или диапазоны вида 12:15 через пробел.")
        }
        return clause + " " + rows.joined(separator: " ")
    }

    private func runMeasurementChart() {
        do {
            let isRows = method.isSubgroupChart && measurementLayout == .rows
            var responses = inputColumns.filter { isRows ? subgroupResponseIDs.contains($0.id) : $0.id == firstID }
            if !isRows, !responses.isEmpty {
                responses += inputColumns.filter { $0.id != firstID && extraMeasurementResponses.wrappedValue.contains($0.id) }
            }
            guard responses.count >= (isRows ? 2 : 1) else {
                throw SigmaError.invalid(isRows ? "Выберите минимум два столбца измерений." : "Выберите столбец измерений.")
            }
            let inputs = responses.map(\.id).joined(separator: " ")
            var lines: [String]
            if let verb = method.subgroupCommand {
                switch measurementLayout {
                case .rows:
                    lines = [verb, "RSUB " + inputs]
                case .size:
                    lines = ["\(verb) \(inputs) \(try integer(chartSubgroup, name: "Строк в подгруппе"))"]
                case .identifier:
                    guard let id = labels.first(where: { $0.id == labelID })?.id else {
                        throw SigmaError.invalid("Выберите столбец идентификаторов подгрупп.")
                    }
                    lines = ["\(verb) \(inputs) \(id)"]
                }
                if let selection = try estimationClause(subgroupEstimateClause, rows: subgroupEstimateRows) { lines.append(selection) }
            } else if let verb = method.individualCommand {
                lines = ["\(verb) \(inputs)"]
                if let selection = try estimationClause(individualEstimateClause, rows: individualEstimateRows) { lines.append(selection) }
                if individualEstimator != "SRMSSD" {
                    lines.append("RSPAN \(try integer(movingSpan, name: "Длина скользящего окна"))")
                }
                if historicalSigma.trimmingCharacters(in: .whitespaces).isEmpty {
                    lines.append(individualEstimator)
                    if individualEstimator == "SRMSSD" && !correctIndividualSigma { lines.append("BIASED") }
                }
                if let id = processStageID, measurementAnnotations.contains(where: { $0.id == id }) {
                    lines.append("HPROCESS " + id)
                }
            } else { throw SigmaError.invalid("Выберите измерительную контрольную карту.") }
            if let id = measurementStampID, !responses.contains(where: { $0.id == id }), sheet.columns.contains(where: { $0.id == id }) {
                lines.append("STAMP " + id)
            }
            if !method.isDispersionOnly, let mean = try optionalNumber(historicalMean, name: "Историческое среднее") { lines.append("MU \(mean)") }
            if let sigma = try optionalNumber(historicalSigma, name: "Историческое σ") { lines.append("SIGMA \(sigma)") }
            else if method == .xbarOnly {
                lines.append(xbarSigmaEstimate)
                lines.append(xbarSingletonEstimate)
                if xbarSingletonEstimate != "SRMSSD" {
                    let span = try integer(xbarSpan, name: "Длина скользящего размаха")
                    lines.append("RSPAN " + String(span))
                }
            }
            else if method.isSubgroupChart && pooledChartSigma { lines.append("POOLED") }
            if method.isSubgroupChart && !unbiasChartSigma { lines.append("BIASED") }
            let activeTests = chartTests.filter { !method.isDispersionOnly || $0 <= 4 }
            let tests = activeTests.isEmpty ? "0" : activeTests.sorted().map(String.init).joined(separator: " ")
            lines.append("TEST " + tests)
            let width = try number(limitWidth, name: "Ширина границ")
            let sensitivities = activeTests.sorted().compactMap { rule in measurementSensitivities[rule].map { "\(rule) \($0)" } }
            lines.append((["DEFTEST 1 \(width)"] + sensitivities).joined(separator: " "))
            runAnalysisCommand(lines)
        } catch { self.error = error.localizedDescription }
    }

    private func runTCommand() {
        do {
            func arguments(_ sample: TSampleSummary) throws -> String {
                let n = try integer(sample.count, name: "Объём выборки")
                let mean = try number(sample.mean, name: "Среднее")
                let deviation = try number(sample.deviation, name: "Стандартное отклонение")
                return "\(n) \(mean) \(deviation)"
            }
            let verb = method == .paired ? "PAIR" : (method == .independent ? "TWOT" : "ONET")
            var samples: String
            if usesTSummary {
                samples = try arguments(firstTSummary)
                if method == .independent { samples += " " + (try arguments(secondTSummary)) }
            } else {
                let columns = numeric.filter { oneSampleColumns.contains($0.id) }
                guard !columns.isEmpty else { throw SigmaError.invalid("Выберите столбцы для t-теста.") }
                samples = columns.map(\.id).joined(separator: " ")
            }
            let direction = alternative == .twoSided ? 0 : (alternative == .less ? -1 : 1)
            let level = try number(confidence, name: "Уровень доверия")
            var lines = ["\(verb) \(samples)", "CONFIDENCE \(level)", "ALTERNATIVE \(direction)"]
            if testsMean { lines.append("TEST " + String(try number(null, name: "H₀"))) }
            if method == .independent && equalVariance { lines.append("POOLED") }
            if !usesTSummary {
                lines += TTestPlots.Kind.allCases.filter(tTestGraphKinds.contains).map(\.rawValue)
            }
            runAnalysisCommand(lines)
        } catch { self.error = error.localizedDescription }
    }

    private func runAnalysisCommand(_ lines: [String], brushedRows selectedRows: IndexSet? = nil) {
        let command = lines.joined(separator: ";\n") + "."
        let source = sheet
        let rows = selectedRows ?? workspace.brushedRows(for: source)
        let selections = !rows.isEmpty
            ? [source.id: SessionCommands.BrushedSelection(revision: source.dataRevision, rows: rows)] : [:]
        startAnalyses {
            let output = try await SessionCommands.executeInBackground(
                command, workbook: Workbook(name: source.name, sheets: [source]), sheetID: source.id, brushedSelections: selections)
            if let issue = output.issue { throw SigmaError.invalid(issue) }
            return output.reports
        }
    }

    static func bubbleBrushCommands(_ brush: ECDFBrush?, sheet: Worksheet, rows: IndexSet) throws -> [String] {
        guard let brush else { return [] }
        guard brush.matches(sheet: sheet, rows: rows) else { throw SigmaError.invalid(staleBrushMessage) }
        return graphBrushCommands(brush.mode)
    }

    private func runBubblePlot() {
        do {
            let inputs = Set(sheet.columns.filter { $0.kind != .text }.map(\.id))
            guard let x = bubble.x, let y = bubble.y, let size = bubble.size,
                  inputs.contains(x), inputs.contains(y), inputs.contains(size) else {
                throw SigmaError.invalid("Выберите столбцы X, Y и размеров пузырьков.")
            }
            let groups = sheet.columns.filter { bubble.groups.contains($0.id) }.map(\.id)
            let panels = sheet.columns.filter { bubble.panels.contains($0.id) }.map(\.id)
            guard groups.count <= 3, panels.count <= 2 else {
                throw SigmaError.invalid("Выберите не более трёх столбцов группировки и двух столбцов для панелей.")
            }
            var lines = ["BUBBLEPLOT \(y) * \(x)", "BSIZE \(size)"]
            if !groups.isEmpty { lines.append("BSYMBOL " + groups.joined(separator: " ")) }
            if bubble.usesSymbolSizes { lines.append("NOSCALE") }
            else if let limit = try optionalNumber(bubble.maximum, name: "Максимальный размер"), limit != 20 {
                lines.append("BSCALE \(limit)")
            }
            if !panels.isEmpty { lines.append("PANEL " + panels.joined(separator: " ")) }
            if !bubble.legend { lines.append("NOLEGEND") }
            if bubble.logX { lines += ["SCALE 1", "LOGS 10"] }
            if bubble.logY { lines += ["SCALE 2", "LOGS 10"] }
            if bubble.rowLabels { lines += ["DATLAB", "ROWNUM"] }
            lines += try Self.marginalLabelCommands(title: bubble.title, x: bubble.xLabel, y: bubble.yLabel,
                                                     subtitles: [bubble.subtitle], footnotes: [bubble.footnote])
            if let scale = bubble.scale { lines += try Self.pairedPlotOptionCommands(scale) }
            let rows = workspace.brushedRows(for: sheet)
            lines += try Self.bubbleBrushCommands(bubble.brush, sheet: sheet, rows: rows)
            runAnalysisCommand(lines, brushedRows: rows)
        } catch { self.error = error.localizedDescription }
    }

    private func runScatter3D(surface: Bool) {
        do {
            let ids = Set(numeric.map(\.id))
            guard let x = threeDimensional.x, let y = threeDimensional.y, x != y, ids.contains(x), ids.contains(y) else {
                throw SigmaError.invalid("Выберите разные числовые столбцы X и Y.")
            }
            let z = numeric.filter { threeDimensional.responses.contains($0.id) && $0.id != x && $0.id != y }.map(\.id)
            guard !z.isEmpty, surface || threeDimensional.symbols || threeDimensional.projections else {
                throw SigmaError.invalid("Выберите отклики Z и способ отображения.")
            }
            let groups = surface ? [] : sheet.columns.map(\.id).filter {
                threeDimensional.groups.contains($0) && $0 != x && $0 != y && !z.contains($0)
            }
            guard groups.count <= 3 else { throw SigmaError.invalid("Выберите до трёх столбцов группировки.") }
            let responses = z.joined(separator: " ")
            let suffix = groups.isEmpty ? "" : " " + groups.joined(separator: " ")
            let verb = surface ? "SURFACEPLOT" : "PLTX"
            var lines = ["\(verb) (\(responses)) * \(y) * \(x)"]
            if surface {
                if threeDimensional.wireframe { lines.append("WIREFRAME") }
                if let xMesh = try optionalNumber(threeDimensional.meshX, name: "Узлы X") { lines.append("NMESH 1 \(xMesh)") }
                if let yMesh = try optionalNumber(threeDimensional.meshY, name: "Узлы Y") { lines.append("NMESH 2 \(yMesh)") }
                if threeDimensional.polynomial {
                    lines.append("APOLYNOMIAL")
                    if let value = try optionalNumber(threeDimensional.boundary, name: "За границей сетки") { lines.append("BOUNDARY \(value)") }
                } else {
                    if let power = try optionalNumber(threeDimensional.power, name: "Степень веса") { lines.append("POWER \(power)") }
                    if !threeDimensional.standardize { lines.append("NOSTANDARDIZE") }
                }
                if !threeDimensional.wireframe, let value = try optionalNumber(threeDimensional.brightness, name: "Яркость") {
                    lines.append("LBRIGHT \(value)")
                }
                lines.append("SFIT")
            }
            if surface ? threeDimensional.surfaceSymbols : threeDimensional.symbols {
                lines.append("SYMBOL" + suffix)
                lines += try Self.threeDimensionalSymbolCommands(types: threeDimensional.symbolTypes, colors: threeDimensional.symbolColors, sheet: sheet)
                if let size = try optionalNumber(threeDimensional.symbolSize ?? "", name: "Размер символов") { lines.append("SIZE \(size)") }
            }
            if surface ? threeDimensional.surfaceProjections : threeDimensional.projections {
                lines += ["PROJECT" + suffix, "DIRECTION \(threeDimensional.direction)"]
                if let base = try optionalNumber(threeDimensional.base, name: "База проекции") { lines.append("BASE \(base)") }
            }
            if threeDimensional.box != 1 { lines.append("VBOX \(threeDimensional.box)") }
            if !surface, !threeDimensional.legend { lines.append("NOLEGEND") }
            if !surface, threeDimensional.omitMissing { lines.append("NOMISS") }
            runAnalysisCommand(lines)
        } catch { self.error = error.localizedDescription }
    }

    static func threeDimensionalSymbolCommands(types: String?, colors: String?, sheet: Worksheet) throws -> [String] {
        try GraphBuilder.symbolCommands(types: types, colors: colors, sizes: nil, sheet: sheet)
    }

    private func runContourPlot() {
        do {
            let ids = Set(numeric.map(\.id))
            guard let x = contour.x, let y = contour.y, x != y, ids.contains(x), ids.contains(y) else {
                throw SigmaError.invalid("Выберите разные числовые столбцы X и Y.")
            }
            let responses = numeric.filter { $0.id != x && $0.id != y && contour.responses.contains($0.id) }
            guard !responses.isEmpty, contour.areas || contour.lines || contour.symbols else {
                throw SigmaError.invalid("Выберите отклики Z и хотя бы один способ отображения.")
            }
            let responseIDs = responses.map(\.id).joined(separator: " ")
            var lines = ["CONTOURPLOT (\(responseIDs)) * \(y) * \(x)"]
            let levels = try contour.levels.split(whereSeparator: \.isWhitespace).map { token -> String in
                guard let value = try optionalNumber(String(token), name: "Уровень Z") else {
                    throw SigmaError.invalid("Укажите числовые уровни Z через пробел.")
                }
                return String(value)
            }
            if !levels.isEmpty {
                lines.append("LEVELS " + levels.joined(separator: " "))
            } else if let count = try optionalNumber(contour.levelCount, name: "Число уровней") {
                lines.append("NLEVELS \(count)")
            }
            if let count = try optionalNumber(contour.meshX, name: "Узлы X") { lines.append("NMESH 1 \(count)") }
            if let count = try optionalNumber(contour.meshY, name: "Узлы Y") { lines.append("NMESH 2 \(count)") }
            if contour.polynomial {
                lines.append("APOLYNOMIAL")
                if let value = try optionalNumber(contour.boundary, name: "За границей сетки") { lines.append("BOUNDARY \(value)") }
            } else {
                if let power = try optionalNumber(contour.power, name: "Степень веса") { lines.append("POWER \(power)") }
                if !contour.standardize { lines.append("NOSTANDARDIZE") }
            }
            if contour.areas { lines.append("AREA") }
            if contour.lines { lines.append("CONNECT") }
            if contour.symbols { lines.append("SYMBOL") }
            if !contour.legend { lines.append("NOLEGEND") }
            runAnalysisCommand(lines)
        } catch { self.error = error.localizedDescription }
    }

    private func runAreaGraph() {
        do {
            let source = sheet
            let form = areaGraph
            let lower = try optionalNumber(form.lower, name: "Нижняя граница Y")
            let upper = try optionalNumber(form.upper, name: "Верхняя граница Y")
            startAnalysis {
                try form.run(in: source, lowerY: lower, upperY: upper, cancellation: Task.checkCancellation)
            }
        } catch { self.error = error.localizedDescription }
    }

    private func runParallelCoordinates() {
        do {
            runAnalysisCommand(try parallelForm.commands(columns: sheet.columns))
        } catch { self.error = error.localizedDescription }
    }

    private func runCorrelogram() {
        let inputs = numeric.filter { correlogramInputs.contains($0.id) }
        guard inputs.count >= 2 else {
            error = "Выберите не менее двух числовых столбцов."
            return
        }
        var lines = ["GCORRELATION " + inputs.map(\.id).joined(separator: " ")]
        let groups = sheet.columns.filter { correlogramGroups.contains($0.id) && $0.kind != .dateSerial }
        if !groups.isEmpty {
            lines.append("MULTIPLE " + groups.map(\.id).joined(separator: " "))
            if groups.count > 1, correlogramIndependent { lines.append("INDEPENDENT") }
        }
        if let gradient = correlogramGradient {
            lines += ["GRADIENT", gradient == .diverging ? "DIVERGING" : "SEQUENTIAL \(gradient.rawValue)"]
        }
        if correlogramShowsValues { lines.append("R") }
        runAnalysisCommand(lines)
    }

    private func runBinnedScatter() {
        do {
            let valid = Set(numeric.map(\.id))
            let invalid = SigmaError.invalid("Выберите числовые столбцы для осей X и Y.")
            let arguments: String
            if binned.allPairs {
                let xs = numeric.filter { binned.x.contains($0.id) }.map(\.id)
                let ys = numeric.filter { binned.y.contains($0.id) }.map(\.id)
                guard !xs.isEmpty, !ys.isEmpty else { throw invalid }
                arguments = "(\(ys.joined(separator: " "))) * (\(xs.joined(separator: " ")))"
            } else {
                arguments = try binned.pairs.map { pair in
                    guard let x = pair.x, let y = pair.y, valid.contains(x), valid.contains(y) else { throw invalid }
                    return "\(y) * \(x)"
                }.joined(separator: " ")
            }
            var lines = ["NPLOT " + arguments, "BINNED"]
            if let mean = binned.mean, valid.contains(mean) { lines.append("MEAN " + mean) }
            let groups = sheet.columns.filter { binned.groups.contains($0.id) }.map(\.id)
            if !groups.isEmpty {
                lines.append("MULTIPLE " + groups.joined(separator: " "))
                if groups.count > 1, binned.independent { lines.append("INDEPENDENT") }
            }
            if binned.logX { lines += ["SCALE 1", "LOGSK 10"] }
            if binned.logY { lines += ["SCALE 2", "LOGSK 10"] }
            lines.append("GRADIENT")
            if binned.gradient == BinnedScatterPlot.Gradient.diverging.rawValue {
                if let center = try optionalNumber(binned.center, name: "Центр шкалы") {
                    lines.append("DIVERGING \(center)")
                }
            } else { lines.append("SEQUENTIAL \(binned.gradient)") }
            let shared = zip([binned.sameX, binned.sameY, binned.sameGradient], [1, 2, 3]).compactMap { enabled, axis in
                enabled ? String(axis) : nil
            }
            if !shared.isEmpty { lines.append("SAME " + shared.joined(separator: " ")) }
            runAnalysisCommand(lines)
        } catch { self.error = error.localizedDescription }
    }

    private func runPrincipalComponents() {
        do {
            let selected = numeric.filter { pcaColumns.contains($0.id) }
            let amount = pcaCount.trimmingCharacters(in: .whitespaces).isEmpty ? nil
                : try integer(pcaCount, name: "Число компонент")
            let matrix = pcaMatrix, source = sheet
            startAnalysis {
                try PrincipalComponents.fit(selected, matrix: matrix, count: amount) { try Task.checkCancellation() }
                    .report(in: source)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private var seriesSelection: Binding<String?> {
        guard method == .timeSeriesPlot else { return $firstID }
        return Binding(get: { timeSeriesPlotForm.primaryID ?? inputColumns.first?.id },
                       set: { timeSeriesPlotForm.primaryID = $0 })
    }

    private var seriesPreparationFields: some View {
        Group {
            columnPicker("Ряд", selection: seriesSelection, columns: inputColumns)
            switch method {
            case .timeSeriesPlot:
                graphBrushPicker
                if hasBrushedRows, !graphBrushFilter.isEmpty {
                    Toggle("Сохранить промежутки по времени", isOn: $timeSeriesPlotForm.options.preserveGaps)
                }
                TimeSeriesPlotFields(sheet: sheet, primaryID: seriesSelection.wrappedValue, form: $timeSeriesPlotForm)
            case .seriesLag:
                let others = sheet.columns.filter { $0.id != firstID }
                if !others.isEmpty {
                    let selected = others.count(where: { lagOtherColumns.contains($0.id) })
                    Menu(selected == 0 ? "Добавить ряды" : "Дополнительные ряды: \(selected)") {
                        ForEach(others) { column in
                            Toggle(column.name, isOn: Binding(
                                get: { lagOtherColumns.contains(column.id) },
                                set: { enabled in
                                    if enabled { lagOtherColumns.insert(column.id) }
                                    else { lagOtherColumns.remove(column.id) }
                                }
                            ))
                        }
                    }
                }
                if let firstID { lagField("Лаги", for: firstID) }
                ForEach(others.filter { lagOtherColumns.contains($0.id) }) { column in
                    lagField("Лаги · \(column.name)", for: column.id)
                }
                Picker("Записать лаги", selection: $lagDestination) {
                    Text(PairwiseDestination.append.rawValue).tag(PairwiseDestination.append)
                    Text(PairwiseDestination.newSheet.rawValue).tag(PairwiseDestination.newSheet)
                }
                if lagDestination == .newSheet { Toggle("Включить исходные ряды", isOn: $lagIncludeSource) }
            case .seriesDifferences:
                field("Лаг разности", text: $differenceLag, hint: "1")
                Picker("Записать разности", selection: $differenceOutputID) {
                    Text("Новый столбец").tag(String?.none)
                    ForEach(sheet.columns) { column in
                        Text("\(column.id)  \(column.name)").tag(Optional(column.id))
                    }
                }
            case .movingAverage:
                field("Длина окна", text: $averageLength, hint: "2")
                Toggle("Центрировать среднее", isOn: $averageCentered)
                Toggle("Показать среднее на графике", isOn: $averageShowSmoothed)
                field("Периоды прогноза", text: $averageHorizon, hint: "0")
                if !averageHorizon.trimmingCharacters(in: .whitespaces).isEmpty {
                    field("Первый период прогноза", text: $averageOrigin, hint: "После последнего наблюдения")
                }
                TimeSeriesAxisFields(sheet: sheet, form: $averageTimeScale)
                SeriesResidualFields(sheet: sheet, plots: $averageDiagnostics, columns: $averageResidualColumns)
            case .singleExponential:
                SingleExponentialFields(sheet: sheet, form: $singleExponential)
            case .doubleExponential:
                SingleExponentialFields(sheet: sheet, form: $doubleExponential, double: true)
            case .holtWinters:
                HoltWintersFields(sheet: sheet, form: $holtWinters)
            case .arima:
                ARIMAFields(sheet: sheet, form: $arima)
            case .automaticARIMA:
                AutomaticARIMAFields(sheet: sheet, form: $automaticARIMA)
            case .dickeyFuller:
                AugmentedDickeyFullerFields(form: $dickeyFuller)
            case .boxCoxTimeSeries:
                TimeSeriesBoxCoxFields(sheet: sheet, form: $boxCoxTimeSeries)
            case .trendAnalysis:
                TrendAnalysisFields(sheet: sheet, form: $trend)
            case .decomposition:
                SeasonalDecompositionFields(sheet: sheet, form: $decomposition)
            default: EmptyView()
            }
        }
    }

    private func lagField(_ title: String, for columnID: String) -> some View {
        field(title, text: Binding(
            get: { lagSpecifications[columnID, default: "1"] },
            set: { lagSpecifications[columnID] = $0 }
        ), hint: "Например, 1 2 5:10")
    }

    private func runSeriesPreparation() {
        do {
            guard let first = inputColumns.first(where: { $0.id == seriesSelection.wrappedValue }) else { throw SigmaError.invalid("Выберите ряд.") }
            let title = method.rawValue
            switch method {
            case .timeSeriesPlot:
                let form = timeSeriesPlotForm, source = sheet
                let rows = workspace.brushedRows(for: source)
                let subset = try Self.graphBrushSubset(graphBrushFilter, rows: rows)
                startAnalysis { try form.run(primary: first, in: source, subset: subset, cancellation: Task.checkCancellation) }
            case .seriesLag:
                let columns = [first] + sheet.columns.filter { $0.id != first.id && lagOtherColumns.contains($0.id) }
                let specifications = lagSpecifications
                let destination = lagDestination
                let includeSource = destination == .newSheet && lagIncludeSource
                let existing = destination == .append ? sheet.columns.count : 0
                startWork {
                    let groups = try columns.map { column in
                        let lags = specifications[column.id, default: "1"].split(whereSeparator: \.isWhitespace).map(String.init)
                        return (column, try SeriesTransforms.lagCounts(lags, for: column))
                    }
                    return try SeriesTransforms.lagColumns(groups, includeSource: includeSource, existingColumns: existing,
                                                           cancellation: Task.checkCancellation)
                } apply: { columns in
                    onStorePairs(title, columns, destination, [])
                }
            case .seriesDifferences:
                let lag = try integer(differenceLag, name: "Лаг разности")
                let ids = differenceOutputID.map { [$0] } ?? []
                let destination: PairwiseDestination = ids.isEmpty ? .append : .replace
                startWork {
                    [try SeriesTransforms.differences(first, by: lag, cancellation: Task.checkCancellation)]
                } apply: { columns in
                    onStorePairs(title, columns, destination, ids)
                }
            case .movingAverage:
                var settings = MovingAverage.Options(length: try integer(averageLength, name: "Длина окна"))
                settings.centered = averageCentered
                settings.plotSmoothed = averageShowSmoothed
                if !averageHorizon.trimmingCharacters(in: .whitespaces).isEmpty {
                    settings.horizon = try integer(averageHorizon, name: "Периоды прогноза")
                }
                if settings.horizon > 0, !averageOrigin.trimmingCharacters(in: .whitespaces).isEmpty {
                    let firstForecast = try integer(averageOrigin, name: "Первый период прогноза")
                    guard firstForecast > 1 else {
                        throw SigmaError.invalid("Первый период прогноза должен быть больше 1.")
                    }
                    settings.origin = firstForecast - 1
                }
                try averageTimeScale.apply(to: &settings, in: sheet)
                let options = settings, source = sheet, diagnostics = averageDiagnostics
                let variables = sheet.columns.filter { $0.kind != .text && averageResidualColumns.contains($0.id) }
                startAnalysis {
                    try MovingAverage.fit(first, options: options, residualPlots: diagnostics,
                                          residualVariables: variables, cancellation: Task.checkCancellation)
                        .report(in: source, sourceColumn: first.id, residualColumns: variables.map(\.id))
                }
            case .singleExponential:
                let settings = try singleExponential.options(in: sheet), source = sheet, plots = singleExponential.plots
                let variables = sheet.columns.filter { $0.kind != .text && singleExponential.residualColumns.contains($0.id) }
                startAnalysis {
                    try SingleExponential.fit(first, options: settings, residualPlots: plots,
                                              residualVariables: variables, cancellation: Task.checkCancellation)
                        .report(in: source, sourceColumn: first.id, residualColumns: variables.map(\.id))
                }
            case .doubleExponential:
                let settings = try doubleExponential.doubleOptions(in: sheet), source = sheet, plots = doubleExponential.plots
                let variables = sheet.columns.filter { $0.kind != .text && doubleExponential.residualColumns.contains($0.id) }
                startAnalysis {
                    try DoubleExponential.fit(first, options: settings, residualPlots: plots,
                                              residualVariables: variables, cancellation: Task.checkCancellation)
                        .report(in: source, sourceColumn: first.id, residualColumns: variables.map(\.id))
                }
            case .holtWinters:
                let settings = try holtWinters.options(in: sheet), source = sheet, plots = holtWinters.report.plots
                let variables = sheet.columns.filter { $0.kind != .text && holtWinters.report.residualColumns.contains($0.id) }
                startAnalysis {
                    try HoltWinters.fit(first, options: settings, residualPlots: plots,
                                        residualVariables: variables, cancellation: Task.checkCancellation)
                        .report(in: source, sourceColumn: first.id, residualColumns: variables.map(\.id))
                }
            case .arima:
                let settings = try arima.options(in: sheet), source = sheet, plots = arima.plots
                let variables = sheet.columns.filter { $0.kind != .text && arima.residualColumns.contains($0.id) }
                let dependencies = [arima.startingColumn].compactMap { $0 } + variables.map(\.id)
                startAnalysis {
                    try ARIMA.fit(first, options: settings, residualPlots: plots,
                                  residualVariables: variables, cancellation: Task.checkCancellation)
                        .report(in: source, sourceColumn: first.id, auxiliaryColumns: dependencies)
                }
            case .automaticARIMA:
                let settings = try automaticARIMA.options(in: sheet), source = sheet, plots = automaticARIMA.residualPlots
                let variables = sheet.columns.filter { $0.kind != .text && automaticARIMA.residualVariables.contains($0.id) }
                startAnalysis {
                    try AutomaticARIMA.search(first, options: settings, residualPlots: plots,
                                              residualVariables: variables, cancellation: Task.checkCancellation)
                        .report(in: source, sourceColumn: first.id, auxiliaryColumns: variables.map(\.id))
                }
            case .dickeyFuller:
                let settings = try dickeyFuller.options(), source = sheet
                startAnalysis {
                    try AugmentedDickeyFuller.test(first, options: settings, cancellation: Task.checkCancellation).report(in: source)
                }
            case .boxCoxTimeSeries:
                let (settings, stamp) = try boxCoxTimeSeries.settings(in: sheet)
                let source = sheet, storage = boxCoxTimeSeries.storage
                startWork {
                    try TimeSeriesBoxCox.fit(first, options: settings, stamp: stamp,
                                             cancellation: Task.checkCancellation).report(in: source)
                } apply: { report in
                    onRunBoxCox(report, storage)
                }
            case .trendAnalysis:
                let settings = try trend.options(in: sheet), source = sheet, plots = trend.plots
                let variables = sheet.columns.filter { $0.kind != .text && trend.residualColumns.contains($0.id) }
                startAnalysis {
                    try TrendAnalysis.fit(first, options: settings, residualPlots: plots,
                                          residualVariables: variables, cancellation: Task.checkCancellation)
                        .report(in: source, sourceColumn: first.id, residualColumns: variables.map(\.id))
                }
            case .decomposition:
                let settings = try decomposition.options(in: sheet), source = sheet, plots = decomposition.plots
                let variables = sheet.columns.filter { $0.kind != .text && decomposition.residualColumns.contains($0.id) }
                startAnalysis {
                    try SeasonalDecomposition.fit(first, options: settings, residualPlots: plots,
                                                    residualVariables: variables, cancellation: Task.checkCancellation)
                        .report(in: source, sourceColumn: first.id, residualColumns: variables.map(\.id))
                }
            default: break
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func runSeriesCorrelations(_ method: SeriesCorrelations.Method) {
        do {
            guard let first = numeric.first(where: { $0.id == firstID }) else {
                throw SigmaError.invalid("Выберите числовой временной ряд.")
            }
            let second = method == .cross ? otherNumeric.first(where: { $0.id == secondID }) : nil
            guard method != .cross || second != nil else {
                throw SigmaError.invalid("Выберите второй числовой ряд.")
            }
            let text = seriesLags.trimmingCharacters(in: .whitespaces)
            let lags = text.isEmpty ? nil : try integer(text, name: "Число лагов")
            let title = seriesTitle, source = sheet
            startAnalysis {
                try SeriesCorrelations.fit(method, first: first, second: second, lags: lags, title: title) {
                    try Task.checkCancellation()
                }.report(in: source)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func runDiscriminant() {
        do {
            guard let grouping = sheet.columns.first(where: { $0.id == discriminantGroupID }) else {
                throw SigmaError.invalid("Выберите столбец групп.")
            }
            let predictors = discriminantPredictors
            let weights = try discriminantPriors.split(whereSeparator: { $0.isWhitespace || $0 == ";" })
                .map { try number(String($0), name: "Априорный вес") }
            let inputs: [DiscriminantAnalysis.PredictionInput] = try discriminantPredict ? predictors.map { predictor in
                let value = discriminantInputs[predictor.id, default: ""].trimmingCharacters(in: .whitespaces)
                if let column = numeric.first(where: { $0.id.caseInsensitiveCompare(value) == .orderedSame }) {
                    return .column(column.sampleNumbers)
                }
                return .constant(try number(value, name: predictor.name))
            } : []
            let source = sheet, method = discriminantMethod, validation = discriminantValidation, detail = discriminantDetail
            startAnalysis {
                var result = try DiscriminantAnalysis.fit(grouping: grouping, predictors: predictors, method: method,
                                                          priorWeights: weights.isEmpty ? nil : weights,
                                                          crossValidation: validation, detail: detail) { try Task.checkCancellation() }
                if !inputs.isEmpty { try result.addPredictions(inputs) { try Task.checkCancellation() } }
                return result.report(in: source)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func runKMeans() {
        do {
            let initial: KMeans.InitialPartition
            if kMeansUseInitial {
                guard let column = numeric.first(where: { $0.id == kMeansInitialID }) else {
                    throw SigmaError.invalid("Выберите столбец начального разбиения.")
                }
                initial = .column(column)
            } else {
                initial = .count(try integer(kMeansCount, name: "Число кластеров"))
            }
            let data = numeric.filter { kMeansColumns.contains($0.id) }
            let source = sheet, standardized = kMeansStandardized
            startAnalysis {
                try KMeans.fit(data, initial: initial, standardized: standardized) { try Task.checkCancellation() }.report(in: source)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func runClustering(_ mode: HierarchicalClustering.Mode) {
        do {
            let partition: HierarchicalClustering.Partition
            switch clusterCut {
            case .all: partition = .all
            case .count: partition = .count(try integer(clusterCount, name: "Число кластеров"))
            case .similarity: partition = .similarity(try number(clusterSimilarity, name: "Уровень сходства"))
            }
            var display = clusterDisplay
            let title = clusterTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            display.title = title.isEmpty ? nil : title
            if display.dendrogram, !clusterPerPage.trimmingCharacters(in: .whitespaces).isEmpty {
                display.perPage = try integer(clusterPerPage, name: "Элементов на странице")
            }
            let usingMatrix = clusterFromMatrix
            let columns: [Column]
            if usingMatrix {
                guard let id = activeClusterMatrix else { throw SigmaError.invalid("Выберите матрицу расстояний.") }
                columns = try sheet.matrixColumns(id)
            } else {
                columns = numeric.filter { clusterColumns.contains($0.id) }
            }
            let labels = mode == .observations && display.dendrogram ? sheet.columns.first { $0.id == clusterCaseID } : nil
            let source = sheet, link = clusterLinkage, presentation = display
            let metric = mode == .observations ? clusterObservationMetric : clusterVariableMetric
            let standardized = mode == .observations && clusterStandardized
            startAnalysis {
                if usingMatrix {
                    return try HierarchicalClustering.fitMatrix(columns, mode: mode, linkage: link, partition: partition,
                                                                caseLabels: labels, display: presentation) { try Task.checkCancellation() }.report(in: source)
                }
                return try HierarchicalClustering.fit(columns, mode: mode, linkage: link, metric: metric, standardized: standardized,
                                                      partition: partition, caseLabels: labels, display: presentation) { try Task.checkCancellation() }.report(in: source)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func runFactorAnalysis() {
        do {
            var options = factorOptions
            if factorInput != .loadings, !factorCount.trimmingCharacters(in: .whitespaces).isEmpty {
                options.count = try integer(factorCount, name: "Число факторов")
            }
            if options.rotation == .orthomax { options.gamma = try number(factorGamma, name: "Гамма") }
            if options.extraction == .maximumLikelihood {
                options.matrix = .correlation
                if factorInput != .loadings {
                    options.maxIterations = try integer(factorIterations, name: "Максимум итераций")
                    options.convergence = try number(factorConvergence, name: "Критерий сходимости")
                    if let prior = numeric.first(where: { $0.id == factorPriorID }) {
                        options.priorCommunalities = prior.sampleNumbers.map { $0 ?? .nan }
                    }
                }
            }
            let selected = numeric.filter { factorColumns.contains($0.id) }
            guard !selected.isEmpty || factorInput == .loadings else {
                throw SigmaError.invalid("Выберите исходные столбцы для факторного анализа.")
            }
            let weights = factorInput == .loadings ? numeric.filter { initialFactorLoadings.contains($0.id) } : []
            guard !weights.isEmpty || factorInput != .loadings else {
                throw SigmaError.invalid("Укажите столбцы начальных нагрузок.")
            }
            let matrix = factorInput == .matrix ? selected : []
            let observations = factorInput == .matrix ? [] : selected
            let settings = options, source = sheet
            startAnalysis {
                try FactorAnalysis.fit(observations, options: settings, matrixColumns: matrix, initialLoadings: weights) {
                    try Task.checkCancellation()
                }.report(in: source)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func runAttributeCapability(_ model: AttributeCapability.Model) {
        do {
            guard let series = numeric.first(where: { $0.id == firstID }) else {
                throw SigmaError.invalid("Выберите столбец числа дефектов.")
            }
            let sizes: AttributeCapability.Sizes
            if constantSampleSize { sizes = .constant(try number(sampleSize, name: "Размер выборки")) }
            else {
                guard let column = otherNumeric.first(where: { $0.id == sampleSizeID }) else {
                    throw SigmaError.invalid("Выберите столбец размеров выборки.")
                }
                sizes = .column(column)
            }
            let options = AttributeCapability.Options(historicalRate: try optionalNumber(historicalRate, name: rateLabel),
                                                      target: try optionalNumber(capabilityTarget, name: "Цель") ?? 0,
                                                      tests: attributeTests, showGraphs: capabilityGraphs)
            let source = sheet
            startAnalysis {
                try AttributeCapability.fit(model, series: series, sizes: sizes, options: options,
                                            cancellation: Task.checkCancellation).report(in: source)
            }
        } catch { self.error = error.localizedDescription }
    }

    private func runNonparametricCapability() {
        let columns = numeric.filter { nonparametricPooled ? nonparametricColumns.contains($0.id) : $0.id == firstID }
        do {
            let title = nonparametricTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let options = NonparametricCapability.Options(
                lower: try optionalNumber(lower, name: "Нижняя граница"),
                upper: try optionalNumber(upper, name: "Верхняя граница"),
                target: try optionalNumber(nonparametricTarget, name: "Цель"),
                tolerance: try optionalNumber(nonparametricTolerance, name: "Допуск") ?? 6,
                naming: nonparametricNaming, percent: nonparametricPercent, interval: nonparametricInterval,
                confidence: (try optionalNumber(nonparametricConfidence, name: "Уровень доверия") ?? 95) / 100,
                showGraph: nonparametricGraph, graphTitle: title.isEmpty ? nil : title)
            let source = sheet
            startAnalysis {
                try NonparametricCapability.fit(columns, options: options, cancellation: Task.checkCancellation)
                    .report(in: source)
            }
        } catch { self.error = error.localizedDescription }
    }

    @ViewBuilder private func capabilityFields(form: Binding<NormalCapabilityFields.Form>, betweenWithin: Bool,
                                               sixpack: Bool = false) -> some View {
        subgroupFields(input: form.input, size: form.size, identifier: form.identifier, columns: form.columns,
                       defaultSize: betweenWithin ? 2 : 1)
        NormalCapabilityFields(form: form, betweenWithin: betweenWithin, sixpack: sixpack)
    }

    @ViewBuilder private func subgroupFields(input: Binding<NormalCapabilityFields.Input>, size: Binding<String>,
                                             identifier: Binding<String?>, columns: Binding<Set<String>>,
                                             defaultSize: Int = 1) -> some View {
        Picker("Подгруппы", selection: input) {
            ForEach(NormalCapabilityFields.Input.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        if input.wrappedValue == .acrossRows {
            selectVariables("Столбцы измерений", in: columns)
        } else {
            columnPicker("Столбец измерений", selection: $firstID, columns: numeric)
            if input.wrappedValue == .size {
                field("Строк в подгруппе", text: size, hint: String(defaultSize))
            } else {
                columnPicker("Метки подгрупп", selection: identifier,
                             columns: sheet.columns.filter { $0.id != firstID })
            }
        }
    }

    private func capabilityGrouping(_ input: NormalCapabilityFields.Input, size rawSize: String, identifier: String?,
                                    defaultSize: Int = 1) throws -> NormalCapability.Grouping {
        switch input {
        case .size:
            let size = rawSize.trimmingCharacters(in: .whitespacesAndNewlines)
            return .size(size.isEmpty ? defaultSize : try integer(size, name: "Размер подгруппы"))
        case .identifiers:
            guard let column = sheet.columns.first(where: { $0.id == identifier }) else {
                throw SigmaError.invalid("Выберите метки подгрупп.")
            }
            return .identifiers(column)
        case .acrossRows:
            return .acrossRows
        }
    }

    private func runNormalCapability(betweenWithin: Bool, sixpack: Bool) {
        do {
            let form: NormalCapabilityFields.Form
            switch (betweenWithin, sixpack) {
            case (true, true): form = sixpackForm
            case (true, false): form = betweenWithinForm
            case (false, true): form = normalSixpackForm
            case (false, false): form = normalCapabilityForm
            }
            let source = sheet
            let grouping = try capabilityGrouping(form.input, size: form.size, identifier: form.identifier,
                                                  defaultSize: betweenWithin ? 2 : 1)
            let selected = numeric.filter { form.input == .acrossRows ? form.columns.contains($0.id) : $0.id == firstID }
            let options = try form.settings(betweenWithin: betweenWithin, sixpack: sixpack)
            startAnalysis {
                try NormalCapability.fit(selected, grouping: grouping, options: options,
                                         cancellation: Task.checkCancellation).report(in: source)
            }
        } catch { self.error = error.localizedDescription }
    }

    private func startAnalysis(_ calculate: @escaping @Sendable () throws -> AnalysisRun) {
        startAnalyses { [try calculate()] }
    }

    private func runPairwise(_ transform: PairwiseTransforms.Method) {
        guard let first = numeric.first(where: { $0.id == firstID }) else {
            error = "Выберите числовой столбец."
            return
        }
        let second = numeric.first(where: { $0.id == pairSecondID })
        let includeRows = pairIncludeRows
        let destination = pairDestination
        let title = method.rawValue
        let selected = includeRows ? [pairOutputID, pairRowIID, pairRowJID] : [pairOutputID]
        let ids = selected.compactMap { $0 }
        if destination == .replace, ids.count != selected.count || Set(ids).count != ids.count {
            error = "Укажите разные столбцы для всех результатов."
            return
        }
        startWork {
            try PairwiseTransforms.calculate(transform, first: first, second: second,
                                             includeRows: includeRows, cancellation: Task.checkCancellation)
        } apply: { columns in
            onStorePairs(title, columns, destination, ids)
        }
    }

    private func runOneSampleNonparametric() {
        do {
            let columns = numeric.filter { $0.id == firstID || additionalSamples.contains($0.id) }
            guard !columns.isEmpty else { throw SigmaError.invalid("Выберите числовой столбец.") }
            let title = method.rawValue
            let source = sheet
            let parameters: [String]
            let inputSummary: String
            let calculate: @Sendable (Column) throws -> OneSampleNonparametrics.Report
            if method == .runs {
                let cutoff = try runsUseMean ? nil : number(runsCutoff, name: "Порог сравнения")
                inputSummary = cutoff.map { "Порог \($0.formatted())" } ?? "Порог по среднему"
                parameters = ["H₀ порядок наблюдений случаен", "H₁ порядок наблюдений отличается от случайного"]
                calculate = { .runs(try OneSampleNonparametrics.runs($0.sampleNumbers, cutoff: cutoff, cancellation: Task.checkCancellation)) }
            } else {
                let mode: OneSampleNonparametrics.MedianMode
                if medianInterval {
                    let level = try number(medianConfidence, name: "Уровень доверия")
                    mode = .confidence(level / 100)
                    inputSummary = "Доверие \(level.formatted())%"
                    parameters = []
                } else {
                    let target = try number(medianNull, name: "Медиана при H₀")
                    mode = .hypothesis(null: target, alternative: alternative)
                    inputSummary = "Проверяемая медиана \(target.formatted())"
                    parameters = ["H₀ η = \(target.formatted())", "H₁ η \(alternative.symbol) \(target.formatted())"]
                }
                let kind: OneSampleNonparametrics.MedianMethod = method == .sign ? .sign : .wilcoxon
                calculate = {
                    .median(try OneSampleNonparametrics.median($0.sampleNumbers, method: kind, mode: mode,
                                                              cancellation: Task.checkCancellation))
                }
            }
            startAnalyses {
                try columns.map { column in
                    try Task.checkCancellation()
                    return AnalysisRun(title: title, worksheet: source.name, worksheetID: source.id,
                                       worksheetRevision: source.dataRevision, inputs: [column.name, inputSummary],
                                       parameters: parameters, metrics: [], oneSampleNonparametric: try calculate(column))
                }
            }
        } catch { self.error = error.localizedDescription }
    }

    private func runBlockOrMedianTest() {
        guard let response = numeric.first(where: { $0.id == firstID }),
              let factor = labels.first(where: { $0.id == labelID }) else {
            error = "Укажите числовой отклик и столбец групп."
            return
        }
        let source = sheet
        let title = method.rawValue
        if method == .friedman {
            guard let block = friedmanBlocks.first(where: { $0.id == friedmanBlockID }) else {
                error = "Выберите отдельный столбец блоков."
                return
            }
            startAnalysis {
                let result = try FriedmanTest.fit(response: response, treatment: factor, block: block,
                                                  cancellation: Task.checkCancellation)
                return AnalysisRun(title: title, worksheet: source.name, worksheetID: source.id,
                                   worksheetRevision: source.dataRevision,
                                   inputs: [response.name, "Воздействие \(factor.name)", "Блок \(block.name)"],
                                   parameters: ["H₀ все эффекты воздействий равны нулю",
                                                "H₁ хотя бы один эффект отличается от нуля"],
                                   metrics: [], friedman: result)
            }
        } else {
            runAnalysisCommand(["MOOD \(response.id) \(factor.id)"])
        }
    }

    private func runRankTest() {
        do {
            guard let first = numeric.first(where: { $0.id == firstID }) else {
                throw SigmaError.invalid("Выберите входной числовой столбец.")
            }
            let source = sheet
            let title = method.rawValue
            let inputs: [String]
            let parameters: [String]
            let calculate: @Sendable () throws -> RankTests.Result
            if method == .mannWhitney {
                guard let second = otherNumeric.first(where: { $0.id == secondID }) else {
                    throw SigmaError.invalid("Выберите второй числовой столбец.")
                }
                let level = try number(rankConfidence, name: "Уровень доверия")
                let direction = alternative
                inputs = ["\(first.name) − \(second.name)"]
                parameters = ["H₀ η₁ − η₂ = 0", "H₁ η₁ − η₂ \(direction.symbol) 0", "Доверие \(level.formatted())%"]
                calculate = { try RankTests.mannWhitney(first, second, confidence: level / 100,
                                                         alternative: direction, cancellation: Task.checkCancellation) }
            } else {
                guard let factor = labels.first(where: { $0.id == labelID }) else {
                    throw SigmaError.invalid("Укажите столбец групп.")
                }
                inputs = [first.name, "Группы по \(factor.name)"]
                parameters = ["H₀ все медианы равны", "H₁ хотя бы одна медиана отличается"]
                calculate = { try RankTests.kruskalWallis(first, factor: factor, cancellation: Task.checkCancellation) }
            }
            startAnalysis {
                AnalysisRun(title: title, worksheet: source.name, worksheetID: source.id,
                            worksheetRevision: source.dataRevision, inputs: inputs, parameters: parameters,
                            metrics: [], rankTest: try calculate())
            }
        } catch { self.error = error.localizedDescription }
    }

    private func startAnalyses(_ calculate: @escaping @Sendable () async throws -> [AnalysisRun]) {
        startWork(calculate) { results in
            for result in results { onRun(result) }
        }
    }

    private func startWork<Result: Sendable>(_ calculate: @escaping @Sendable () async throws -> Result,
                                             apply: @escaping (Result) -> Void) {
        error = nil
        let work = Task.detached(priority: .userInitiated) { try await calculate() }
        analysisTask = Task {
            defer { analysisTask = nil }
            do {
                let results = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                try Task.checkCancellation()
                apply(results)
            } catch is CancellationError {
                return
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func runFullyNested() {
        let responses = numeric.filter { nestedResponses.contains($0.id) }
        let factors = orderedNestedFactors.compactMap { id in sheet.columns.first { $0.id == id } }
        guard (1...FullyNestedANOVA.maximumResponses).contains(responses.count), !factors.isEmpty else {
            error = "Выберите от 1 до \(FullyNestedANOVA.maximumResponses) откликов и хотя бы один фактор."
            return
        }
        let source = sheet
        startAnalyses {
            try responses.map { response in
                try FullyNestedANOVA.analysis(response: response, factors: factors, sheet: source,
                                             cancellation: { try Task.checkCancellation() })
            }
        }
    }

    private func runOneWay() {
        do {
            let input: OneWayANOVA.Input
            let sourceColumns: [Column]
            if oneWaySeparate {
                let selected = numeric.filter { oneWayColumns.contains($0.id) }
                guard selected.count >= 2 else { throw SigmaError.invalid("Выберите минимум два столбца групп.") }
                input = .separate(selected)
                sourceColumns = selected
            } else {
                guard let response = numeric.first(where: { $0.id == firstID }),
                      let factor = sheet.columns.first(where: { $0.id == oneWayGroupID && $0.id != response.id }) else {
                    throw SigmaError.invalid("Укажите отклик и столбец групп.")
                }
                input = .stacked(response: response, factor: factor)
                sourceColumns = [response, factor]
            }
            let source = sheet
            let confidence = try number(oneWayConfidence, name: "Доверие для ANOVA") / 100
            let varianceMethod = oneWayMethod
            let comparison = varianceMethod == .pooled ? pooledComparison : welchComparison
            startAnalysis {
                let result = try OneWayANOVA.fit(input, method: varianceMethod, comparison: comparison,
                                               confidence: confidence, cancellation: { try Task.checkCancellation() })
                return result.report(in: source, sourceColumns: sourceColumns)
            }
        } catch { self.error = error.localizedDescription }
    }

    private func runContinuousLine() {
        do {
            guard let response = numeric.first(where: { $0.id == firstID }),
                  let predictor = otherNumeric.first(where: { $0.id == continuousLinePredictor }) else {
                throw SigmaError.invalid("Выберите отклик и предиктор.")
            }
            var options = continuousLineOptions
            options.confidence = try number(regressionConfidence, name: "Уровень доверия") / 100
            let title = continuousLineTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            options.graphTitle = title.isEmpty ? nil : title
            let variables = otherNumeric.filter { continuousLineVariables.contains($0.id) }
            let source = sheet, settings = options
            startAnalysis {
                try FittedLine.fit(response: response, predictor: predictor, options: settings, residualVariables: variables,
                                   cancellation: Task.checkCancellation)
                    .report(in: source, sourceColumns: [response.id, predictor.id] + variables.map(\.id))
            }
        } catch { self.error = error.localizedDescription }
    }

    private func runBestSubsets() {
        do {
            guard let response = numeric.first(where: { $0.id == firstID }) else {
                throw SigmaError.invalid("Выберите числовой отклик.")
            }
            let predictors = sheet.columns.filter { subsetPredictors.contains($0.id) && $0.id != response.id && $0.kind != .text }
            func integer(_ text: String, name: String) throws -> Int? {
                guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
                guard let result = Int(exactly: try number(text, name: name)) else {
                    throw SigmaError.invalid("Укажите целое число для поля «\(name)».")
                }
                return result
            }
            var options = BestSubsetsRegression.Options()
            options.required = subsetRequired.intersection(predictors.map(\.id))
            options.minimum = try integer(subsetMinimum, name: "Минимум свободных предикторов")
            options.maximum = try integer(subsetMaximum, name: "Максимум свободных предикторов")
            options.best = try integer(subsetBest, name: "Моделей каждого размера") ?? 2
            options.includeConstant = subsetConstant
            options.expanded = subsetExpanded
            let source = sheet, settings = options
            startAnalysis {
                try BestSubsetsRegression.fit(response: response, predictors: predictors, options: settings,
                                              cancellation: Task.checkCancellation).report(in: source)
            }
        } catch { self.error = error.localizedDescription }
    }

    private func runRegression() {
        do {
            if method.usesBinaryResponse { try runBinaryLogistic(); return }
            if method == .poisson { try runPoisson(); return }
            guard let response = numeric.first(where: { $0.id == firstID }) else { throw SigmaError.invalid("Выберите отклик.") }
            let predictors = selectedPredictors
            guard !predictors.isEmpty else { throw SigmaError.invalid("Выберите хотя бы один предиктор.") }
            let confidence = try number(regressionConfidence, name: "Уровень доверия") / 100
            let categorical = categoricalTerms
            let glm = method == .glm
            let extra = additionalTerms
            let includeConstant = glm || linearConstant
            let nesting = glm ? self.nesting : []
            let weights = numeric.first { $0.id == regressionWeightID }
            let source = sheet
            let selection = try (!glm ? linearSelectionMethod : nil).map { method in
                var options = LinearRegression.Selection(method: method)
                if method == .forward || method == .stepwise, !linearAlphaEnter.trimmingCharacters(in: .whitespaces).isEmpty {
                    options.alphaEnter = try number(linearAlphaEnter, name: "α для включения")
                }
                if method == .backward || method == .stepwise, !linearAlphaRemove.trimmingCharacters(in: .whitespaces).isEmpty {
                    options.alphaRemove = try number(linearAlphaRemove, name: "α для исключения")
                }
                options.hierarchy = linearHierarchy
                options.categoricalOnly = linearCategoricalHierarchy
                options.addTogether = linearAddTogether && method != .backward
                options.useBIC = linearBIC && method == .information
                options.showDetails = linearSelectionDetails
                if method == .validation { options.showValidationPlot = linearValidationPlot }
                if method == .stepwise { options.enter = modelTerms.filter { linearTermRoles[$0] == .start } }
                options.force = modelTerms.filter { linearTermRoles[$0] == .forced }
                return options
            }
            let validation = selection?.method == .validation ? try linearValidation() : nil
            startAnalysis {
                let result = try LinearRegression.fit(response: response, predictors: predictors, categorical: categorical,
                                                      factorCoding: glm ? .effects : .reference, additionalTerms: extra,
                                                      nesting: nesting, weights: weights, confidence: confidence,
                                                      includeConstant: includeConstant, selection: selection, validation: validation,
                                                      cancellation: { try Task.checkCancellation() })
                return result.report(in: source, generalLinear: glm)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func runPoisson() throws {
        guard let response = numeric.first(where: { $0.id == firstID }) else { throw SigmaError.invalid("Выберите число событий.") }
        let predictors = selectedPredictors
        guard !predictors.isEmpty else { throw SigmaError.invalid("Выберите хотя бы один предиктор.") }
        let source = sheet
        let frequency = otherNumeric.first { $0.id == poissonFrequencyID }
        let weights = otherNumeric.first { $0.id == regressionWeightID }
        let categorical = categoricalTerms
        let terms = poissonTerms
        let confidence = try number(regressionConfidence, name: "Уровень доверия") / 100
        let link = poissonLink
        startAnalysis {
            let result = try PoissonRegression.fit(response: response, predictors: predictors, categorical: categorical,
                additionalTerms: terms, frequency: frequency, weights: weights, confidence: confidence, link: link,
                cancellation: { try Task.checkCancellation() })
            return result.report(in: source, frequency: frequency, weights: weights)
        }
    }

    private func runBinaryLogistic() throws {
        guard let response = inputColumns.first(where: { $0.id == firstID }) else { throw SigmaError.invalid("Выберите отклик.") }
        let fittedLine = method == .binaryLine
        let predictors = fittedLine ? linePredictors.filter { $0.id == linePredictorID } : selectedPredictors
        guard !predictors.isEmpty else { throw SigmaError.invalid("Выберите хотя бы один предиктор.") }
        let confidence = try number(regressionConfidence, name: "Уровень доверия") / 100
        let trials = logisticGrouped ? otherNumeric.first { $0.id == logisticTrialsID } : nil
        guard !logisticGrouped || trials != nil else { throw SigmaError.invalid("Укажите столбец с числом испытаний.") }
        let frequency = logisticGrouped ? nil : otherNumeric.first { $0.id == logisticFrequencyID }
        let event = logisticEvent
        let categorical = fittedLine ? [] : categoricalTerms
        let terms = fittedLine ? [] : additionalTerms
        let link = logisticLink
        let line = fittedLine ? BinaryLogistic.LineOptions(showData: lineShowData, showConfidence: lineConfidence) : nil
        let label = lineEventName.trimmingCharacters(in: .whitespacesAndNewlines)
        let eventName = fittedLine && trials != nil && !label.isEmpty ? label : nil
        let source = sheet
        startAnalysis {
            let result = try BinaryLogistic.fit(response: response, event: event, trials: trials, frequency: frequency,
                predictors: predictors, categorical: categorical, additionalTerms: terms,
                confidence: confidence, link: link, line: line, cancellation: { try Task.checkCancellation() })
            return result.report(in: source, trials: trials, frequency: frequency, eventName: eventName)
        }
    }

    private func runMixedEffects() {
        do {
            guard let response = numeric.first(where: { $0.id == firstID }) else { throw SigmaError.invalid("Выберите отклик.") }
            let fixed = selectedPredictors
            let categorical = Set(fixed.filter { mixedRoles[$0.id] == .fixed }.map(\.id))
            let random = sheet.columns.filter { $0.id != response.id && mixedRoles[$0.id] == .random }.map { column in
                let parents = sheet.columns.filter { $0.id == mixedParents[column.id] && $0.id != response.id }
                return MixedEffectsModel.RandomIntercept(column, within: parents)
            }
            guard !random.isEmpty else { throw SigmaError.invalid("Выберите хотя бы один случайный фактор.") }
            let randomIDs = Set(random.map { $0.factor.id })
            let extra = mixedTerms.filter { randomIDs.isDisjoint(with: $0.predictorIDs) }
            let randomTerms = random.map { RegressionTerm([$0.factor.id]) } + mixedTerms.filter { !randomIDs.isDisjoint(with: $0.predictorIDs) }
            let meanTerms = modelTerms.filter { mixedMeans.contains($0) }
            let confidence = try number(mixedConfidence, name: "Уровень доверия") / 100
            let estimation = mixedEstimation
            let fixedEffectMethod = mixedFixedEffectMethod
            let source = sheet
            let fixedNames = fixed.map(\.name) + extra.map(termName)
            startAnalysis {
                let result = try MixedEffectsModel.fit(response: response, fixed: fixed, categorical: categorical, terms: extra,
                                                       random: random, estimation: estimation, confidence: confidence,
                                                       fixedEffectMethod: fixedEffectMethod,
                                                       randomTerms: randomTerms, meanTerms: meanTerms,
                                                       cancellation: { try Task.checkCancellation() })
                return result.report(in: source, response: response.name, fixed: fixedNames)
            }
        } catch { self.error = error.localizedDescription }
    }

    private func runRareEvent() {
        do {
            guard let source = inputColumns.first(where: { $0.id == firstID }) else {
                throw SigmaError.invalid("Выберите входной столбец.")
            }
            let selection = try rareEventStages()
            let geometric = method == .g
            let rules = (geometric ? geometricTests : timeTests).sorted()
            let options = try ControlChartOptions(tests: Set(rules), limitWidth: number(eventWidth, name: "Ширина границ"))
            let dateInput = geometric ? geometricInput == .dates : timeInput == .dates
            let percentiles = try SessionCommands.rareEventPercentiles(eventPercentiles, in: sheet)
            let display = RareEventDisplaySettings(percentiles: percentiles.values,
                lower: try optionalNumber(eventLowerBound, name: "Нижний ограничитель"),
                upper: try optionalNumber(eventUpperBound, name: "Верхний ограничитель"))
            var parameters: [String]
            let fit: RareEventStageFit
            if geometric {
                let probability = try optionalNumber(eventProbability, name: "Историческая вероятность")
                fit = try ControlCharts.fitRareEventStages(source.numbers, stage: selection.column, starts: selection.starts,
                                                           chronological: dateInput) { values, _ in
                    try ControlCharts.geometric(values, input: geometricInput, probability: probability, benneyan: benneyan,
                                                options: options, display: display).stageStatistics
                }
                let input: String = switch geometricInput {
                case .dates: "Даты событий"
                case .between: "Возможности между событиями"
                case .until: "Возможности до события включительно"
                }
                parameters = [input] + chartParameters(options)
                if benneyan { parameters.append("Тест Benneyan") }
                if let probability { parameters.append("Историческая вероятность \(probability.formatted())") }
            } else {
                let shape = try timeDistribution == .weibull ? optionalNumber(timeShape, name: "Историческая форма") : nil
                let scale = try optionalNumber(timeScale, name: "Исторический масштаб")
                fit = try ControlCharts.fitRareEventStages(source.numbers, stage: selection.column, starts: selection.starts,
                                                           chronological: dateInput) { values, _ in
                    try ControlCharts.eventTime(values, input: timeInput, distribution: timeDistribution, shape: shape,
                                                 scale: scale, options: options, display: display).stageStatistics
                }
                let input: String = switch timeInput {
                case .dates: "Дата и время событий"
                case .elapsedTime: "Продолжительность"
                case .days: "Интервалы в днях"
                case .hours: "Интервалы в часах"
                }
                parameters = [input, timeDistribution == .weibull ? "Вейбулла" : "Экспоненциальное"] + chartParameters(options)
                if let shape { parameters.append("Историческая форма \(shape.formatted())") }
                if let scale { parameters.append("Исторический масштаб \(scale.formatted())") }
            }
            var displayCount: Int?
            if !geometric, timeShowsLastObservations {
                let count = try integer(timeObservationCount, name: "Число наблюдений")
                guard count > 0 else { throw SigmaError.invalid("Число наблюдений должно быть больше нуля.") }
                displayCount = count
            }
            var split: RareEventSplit?
            if !geometric {
                switch timeSplit {
                case .none: break
                case .stages: split = .stages
                case .size:
                    let size = try integer(timeSegmentSize, name: "Наблюдений в сегменте")
                    guard size > 0 else { throw SigmaError.invalid("Размер сегмента должен быть больше нуля.") }
                    split = .size(size)
                }
            }
            let ids = [source.id, selection.column?.id, selection.valuesSource, percentiles.source].compactMap { $0 }
            let report = fit.report(in: sheet, source: source, title: method.rawValue, parameters: parameters,
                                    stage: selection.column, sourceIDs: ids, labelsInside: !geometric && timeLabelsInside,
                                    displayCount: displayCount, split: split, showTestResults: timeShowsTestResults)
            let outputs = fit.columns(for: availableRareEventStorage.filter(eventStorage.contains), rules: rules, benneyan: benneyan)
            if outputs.isEmpty { onRun(report) }
            else { try onStoreRareEvent(report, outputs) }
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func rareEventStages() throws -> (column: Column?, starts: Set<Cell>?, valuesSource: String?) {
        guard let id = eventStageID else { return (nil, nil, nil) }
        guard let column = sheet.columns.first(where: { $0.id == id }) else {
            throw SigmaError.invalid("Выберите существующий столбец стадий.")
        }
        guard !eventStageValues.trimmingCharacters(in: .whitespaces).isEmpty else { return (column, nil, nil) }
        let selection = try SessionCommands.stageStartValues(eventStageValues, stage: column, in: sheet)
        return (column, selection.values, selection.source)
    }

    private func makeResult() throws -> AnalysisRun {
        guard let first = inputColumns.first(where: { $0.id == firstID }) else {
            throw SigmaError.invalid("Выберите входной столбец.")
        }
        var metrics: [AnalysisMetric] = []
        var inputs = [first.name]
        var parameters: [String] = []
        var dispersionDiagnostic: AttributeDispersion?
        var tTestTables: [MinitabProjectTable]?
        var tTestPlots: TTestPlots?

        switch method {
        case .one, .oneZ, .oneProportion, .twoProportions, .crossTabulation, .oneVariance, .twoVariances, .onePoissonRate, .twoPoissonRates, .normality, .outlierTest, .autocorrelation, .partialAutocorrelation, .crossCorrelation, .seriesLag, .seriesDifferences, .movingAverage, .singleExponential, .doubleExponential, .holtWinters, .arima, .automaticARIMA, .dickeyFuller, .boxCoxTimeSeries, .trendAnalysis, .decomposition, .timeSeriesPlot, .binomialCapability, .poissonCapability, .nonparametricCapability, .nonnormalCapability, .nonnormalSixpack, .normalTolerance, .nonnormalTolerance, .toleranceSampleSize, .demonstrationTestPlan, .estimationTestPlan, .acceleratedTestPlan, .acceptanceSampling, .variableAcceptanceSampling, .acceptanceDecision,
             .multipleCorrespondence, .correspondence, .itemAnalysis, .discriminant, .kMeans, .clusterObservations, .clusterVariables, .factorAnalysis, .principalComponents, .regression, .continuousLine, .bestSubsets, .logistic, .binaryLine, .poisson, .oneWay, .equalVariances, .glm, .fullyNested, .mixedEffects, .mannWhitney, .kruskalWallis, .friedman, .moodMedian,
             .sign, .wilcoxon, .runs, .pairAverages, .pairDifferences, .pairSlopes, .johnson, .distributionIdentification, .reliabilityDistributionID, .intervalDistributionID, .intervalDistributionOverview, .reliabilityDistributionOverview, .reliabilityLifeTest, .intervalLifeTest, .warrantyPrediction, .repairableGrowth, .parametricGrowth, .probit, .lifeRegression, .acceleratedLife, .coxRegression, .automatedCapability, .twoLevelFactorial, .plackettBurman, .generalFactorialDesign, .responseSurfaceDesign, .definitiveScreeningDesign, .factorialAnalysis, .variabilityPreprocessing, .variabilityFactorialAnalysis, .factorialPlots, .binaryFactorialAnalysis, .responseSurface, .definitiveScreening, .binaryDefinitiveScreening, .gageWorksheet, .attributeWorksheet, .typeOneGage, .gageLinearity, .gageRunChart, .attributeGage, .attributeAgreement, .gageRR, .nestedGageRR, .expandedGage, .emp, .betweenWithinCapability, .betweenWithinSixpack, .normalSixpack, .multipleNormalCapability, .multipleNonnormalCapability:
            throw SigmaError.invalid("Запустите расчёт из формы анализа.")
        case .oneZPower, .oneTPower, .independentPower, .pairedPower, .oneProportionPower, .proportionsPower, .oneRatePower, .twoRatesPower, .oneVariancePower, .twoVariancesPower, .oneWayPower, .empiricalCDF, .probabilityPlot, .distributionPlot, .marginalPlot, .scatterPlot, .binnedScatterPlot, .bubblePlot, .linePlot, .areaGraph, .contourPlot, .scatter3D, .surfacePlot3D, .parallelCoordinates, .pieChart, .dotPlot, .matrixPlot, .correlogram, .correlation, .covariance, .transpose, .tally, .stem, .histogram, .intervalPlot, .boxplot, .individualPlot, .heatmap, .barChart, .pareto, .fishbone, .processRunChart, .cusum, .vMask, .ewma, .movingAverageChart, .zoneChart, .generalizedVarianceChart, .hotellingChart, .combinedMultivariateChart, .multivariateEWMAChart:
            throw SigmaError.invalid("Выберите данные диаграммы.")
        case .describe:
            metrics = try Statistics.describe(first.numbers).metrics
        case .capability:
            throw SigmaError.invalid("Выберите данные нормальной пригодности.")
        case .individuals, .individualsOnly, .movingRangeOnly, .range, .deviation, .xbarOnly, .rangeOnly, .deviationOnly, .p, .np, .c, .u, .laneyP, .laneyU:
            throw SigmaError.invalid("Запустите расчёт из формы контрольной карты.")
        case .g, .t:
            throw SigmaError.invalid("Запустите расчёт из формы карты редких событий.")
        case .pDiagnostic, .uDiagnostic:
            let data = first.numbers
            let sizes = try attributeSizes(count: data.count)
            guard let model = method.diagnosticModel, let values = sizes.values else {
                throw SigmaError.invalid("Укажите модель и размеры выборок.")
            }
            if let label = sizes.label { parameters = [label] }
            let result = try ControlCharts.diagnoseDispersion(model, counts: data, sizes: values)
            dispersionDiagnostic = result
            metrics = result.metrics
        case .paired, .independent:
            let target = try number(null, name: "H₀")
            let level = try number(confidence, name: "Уровень доверия")
            parameters = ["H₀ Δ = \(target)", "H₁ Δ \(alternative.symbol) \(target)"]
            parameters.append("Доверие \(level.formatted())%")
            let result: TTestResult
            var sampleLabels: [String] = []
            let samples: [(label: String, values: [Double?])]
            if useGroups {
                guard let label = labels.first(where: { $0.id == labelID }),
                      let groupA, let groupB, groupA != groupB else {
                    throw SigmaError.invalid("Укажите две разные группы.")
                }
                let observations = zip(first.numbers, label.values)
                let a = observations.filter { $0.1 == groupA }.map(\.0)
                let b = observations.filter { $0.1 == groupB }.map(\.0)
                inputs.append("\(label.name): \(groupA.text) − \(groupB.text)")
                parameters.append(equalVariance ? "Равные дисперсии" : "Метод Уэлча")
                result = try Statistics.twoSample(a, b, null: target, equalVariance: equalVariance,
                                                  confidence: level / 100, alternative: alternative)
                samples = [(groupA.text, a), (groupB.text, b)]
            } else {
                guard let second = numeric.first(where: { $0.id == secondID && $0.id != first.id }) else {
                    throw SigmaError.invalid("Укажите второй числовой столбец.")
                }
                inputs = ["\(first.name) − \(second.name)"]
                if method == .paired {
                    let (a, b) = first.pairedSampleNumbers(with: second)
                    let analysis = try Statistics.pairedAnalysis(a, b, null: target,
                                                                 confidence: level / 100, alternative: alternative)
                    result = analysis.result
                    samples = [(inputs[0], analysis.differences)]
                    sampleLabels = [first.name, second.name]
                } else {
                    parameters.append(equalVariance ? "Равные дисперсии" : "Метод Уэлча")
                    let a = first.sampleNumbers, b = second.sampleNumbers
                    result = try Statistics.twoSample(a, b, null: target,
                                                      equalVariance: equalVariance, confidence: level / 100, alternative: alternative)
                    samples = [(first.name, a), (second.name, b)]
                }
            }
            if method == .independent { sampleLabels = samples.map(\.label) }
            tTestTables = result.reportTables(sampleLabels: sampleLabels, paired: method == .paired, confidence: level / 100)
            metrics = result.metrics(paired: method == .paired)
            var graphs = tTestGraphKinds
            if method == .independent { graphs.remove(.histogram) }
            tTestPlots = try TTestPlots.make(kinds: graphs, samples: samples, confidence: level / 100,
                                             alternative: alternative, result: result, reference: target)
        }
        var run = AnalysisRun(title: method.rawValue, worksheet: sheet.name, worksheetID: sheet.id,
                              worksheetRevision: sheet.dataRevision, inputs: inputs, parameters: parameters,
                              metrics: metrics,
                              dispersionDiagnostic: dispersionDiagnostic)
        run.minitabTables = tTestTables
        run.tTestPlots = tTestPlots
        return run
    }

    private func attributeSizes(count: Int) throws -> (values: [Double?]?, label: String?) {
        if method == .c { return (nil, nil) }
        if constantSampleSize {
            let size = try number(sampleSize, name: "Размер каждой выборки")
            return (Array(repeating: size, count: count), "Размер каждой выборки \(size.formatted())")
        }
        guard let column = otherNumeric.first(where: { $0.id == sampleSizeID }) else {
            throw SigmaError.invalid("Укажите размер выборки или числовой столбец размеров.")
        }
        return (column.numbers, "Размеры из \(column.name)")
    }

    private func chartParameters(_ options: ControlChartOptions) -> [String] {
        let rules = options.tests.sorted().map(String.init).joined(separator: ", ")
        return ["Границы \(options.limitWidth.formatted())σ", rules.isEmpty ? "Правила выключены" : "Правила \(rules)"]
    }

    private func integer(_ input: String, name: String) throws -> Int {
        guard let value = Int(input.trimmingCharacters(in: .whitespaces)) else {
            throw SigmaError.invalid("Введите целое число в поле «\(name)».")
        }
        return value
    }

    private func optionalNumber(_ input: String, name: String) throws -> Double? {
        try input.trimmingCharacters(in: .whitespaces).isEmpty ? nil : number(input, name: name)
    }

    private func number(_ input: String, name: String) throws -> Double {
        let token = input.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(token), value.isFinite else {
            throw SigmaError.invalid("Введите число в поле «\(name)».")
        }
        return value
    }
}

struct AnalysisTextField: NSViewRepresentable {
    static func labeled(_ title: String, text: Binding<String>, hint: String = "") -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.callout)
            AnalysisTextField(title: title, hint: hint, text: text)
                .frame(height: 24)
        }
    }

    let title: String
    let hint: String
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.bezelStyle = .roundedBezel
        field.isBezeled = true
        field.isEditable = true
        field.isSelectable = true
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.input = self
        field.setAccessibilityLabel(title)
        field.placeholderString = hint
        if field.stringValue != text { field.stringValue = text }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var input: AnalysisTextField
        init(_ input: AnalysisTextField) { self.input = input }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { input.text = field.stringValue }
        }
    }
}
